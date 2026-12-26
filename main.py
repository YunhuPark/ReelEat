from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import HTMLResponse, JSONResponse
from pydantic import BaseModel, Field
from dotenv import load_dotenv
import uvicorn
import os
import re
import secrets
from collections import deque

load_dotenv()
import json
from copy import deepcopy
import glob
import shutil
import tempfile
import subprocess
import time
import threading
from concurrent.futures import ThreadPoolExecutor
import requests
from datetime import datetime, timedelta
from difflib import SequenceMatcher
from google import genai
from google.genai import types

api_key = os.environ.get("GEMINI_API_KEY")
client = None
if api_key:
    client = genai.Client(api_key=api_key)
elif os.environ.get("GEMINI_VERTEX_PROJECT"):
    # Google Cloud 위에서는 키 대신 서버 서비스 계정의 권한으로 부른다
    client = genai.Client(vertexai=True, project=os.environ["GEMINI_VERTEX_PROJECT"], location="global")

# 앞에서부터 시도한다. 모델은 1년쯤 지나면 없어지므로(404) 환경변수로도 바꿀 수 있게 둔다.
GEMINI_MODELS = [m.strip() for m in os.environ.get(
    "GEMINI_MODELS", "gemini-3.5-flash-lite,gemini-3.5-flash").split(",") if m.strip()]

def _header_safe_env(name: str) -> str:
    """HTTP 헤더에 못 쓰는 값(한글, 공백 등)은 빈 값으로 본다. 그대로 두면 모든 가게 검색이 예외로 끝난다."""
    value = os.environ.get(name, "").strip()
    if not re.fullmatch(r"[\x21-\x7e]*", value):
        print(f"{name} 에 쓸 수 없는 글자가 있어 무시합니다")
        return ""
    return value


NAVER_SEARCH_CLIENT_ID = _header_safe_env("NAVER_CLIENT_ID")
NAVER_SEARCH_CLIENT_SECRET = _header_safe_env("NAVER_CLIENT_SECRET")

app = FastAPI()

# ── 에러 코드 ─────────────────────────────────────────────────────────────────
# 모든 실패 응답은 같은 모양이다:
#   {"success": false, "code": "...", "message": "...", "retryable": bool, "retry_after": int | null}
# 앱은 code 로 분기하고, message 는 그대로 보여줘도 되는 사용자용 문구다.
# 운영자용 원인(쿠키 만료, API 키 오류 등)은 로그에만 남기고 응답에 싣지 않는다.
# code -> (기본 문구, 재시도해볼 만한가, 기본 retry_after 초)
ERROR_CODES: dict[str, tuple[str, bool, int | None]] = {
    "invalid_request": ("요청 형식이 올바르지 않아요.", False, None),
    "unauthorized": ("인증이 필요해요.", False, None),
    "rate_limited": ("요청이 너무 많아요. 잠시 후 다시 시도해주세요.", True, 60),
    "invalid_url": ("인스타그램 릴스 링크가 아니에요. reel·p·tv 링크를 넣어주세요.", False, None),
    "server_busy": ("지금 분석 요청이 몰렸어요. 잠시 후 다시 시도해주세요.", True, 15),
    "source_unavailable": ("지금은 이 릴스를 불러올 수 없어요. 잠시 후 다시 시도해주세요.", True, None),
    "not_found": ("릴스에서 가게 정보를 찾지 못했어요.", False, None),
    "place_not_found": ("그 이름의 가게를 찾지 못했어요. 동네 이름을 같이 적어보세요.", False, None),
    "reviews_not_found": ("참고할 방문 후기를 찾지 못했어요.", False, None),
    "ai_unavailable": ("AI 분석 서버가 잠시 바빠요. 잠시 후 다시 시도해주세요.", True, 30),
    "service_unavailable": ("서비스 점검 중이에요. 잠시 후 다시 이용해주세요.", False, None),
    "job_not_found": ("분석 작업을 찾을 수 없어요. 처음부터 다시 시도해주세요.", False, None),
    "internal_error": ("알 수 없는 오류가 났어요. 잠시 후 다시 시도해주세요.", True, None),
}


def error_body(code: str, retry_after: int | None = None) -> dict:
    """표준 실패 응답 본문. 모르는 code 는 internal_error 로 바꾼다."""
    if code not in ERROR_CODES:
        print(f"Unknown error code: {code!r}")
        code = "internal_error"
    message, retryable, default_retry = ERROR_CODES[code]
    return {
        "success": False,
        "code": code,
        "message": message,
        "retryable": retryable,
        "retry_after": retry_after if retry_after is not None else default_retry,
    }


def error_response(code: str, status_code: int, retry_after: int | None = None) -> JSONResponse:
    body = error_body(code, retry_after)
    headers = {"Retry-After": str(body["retry_after"])} if body["retry_after"] else None
    return JSONResponse(body, status_code=status_code, headers=headers)


@app.exception_handler(RequestValidationError)
async def _validation_error_handler(request: Request, exc: RequestValidationError):
    return error_response("invalid_request", 422)


@app.exception_handler(Exception)
async def _unhandled_error_handler(request: Request, exc: Exception):
    print(f"Unhandled error on {request.url.path}: {exc!r}")
    return error_response("internal_error", 500)

# ── 보안 설정 ──────────────────────────────────────────────────────────────────
# 디버그 라우트는 운영(기본)에서 비활성. 필요할 때만 ENABLE_DEBUG_ROUTES=1.
ENABLE_DEBUG_ROUTES = os.environ.get("ENABLE_DEBUG_ROUTES") == "1"

# API_TOKEN 을 설정하면 /analyze, /review_summary, /debug_* 는 X-API-Token 헤더가 필요.
API_TOKEN = os.environ.get("API_TOKEN", "")


def _env_int(name: str, default: int) -> int:
    try:
        return max(1, int(os.environ.get(name, "") or default))
    except ValueError:
        return default


# 비용이 발생하는 엔드포인트 (인증·레이트리밋 대상)
PROTECTED_PATHS = {"/analyze", "/analyze/jobs", "/places/lookup", "/places/details", "/review_summary"}
# 작업 조회는 토큰만 확인하고 레이트리밋은 걸지 않는다(1초 간격 폴링이 한도를 넘기므로).
TOKEN_ONLY_PREFIXES = ("/debug", "/analyze/jobs/")
RATE_LIMIT_PER_MINUTE = _env_int("RATE_LIMIT_PER_MINUTE", 20)          # IP당 분당 호출 수
RATE_LIMIT_GLOBAL_PER_MINUTE = _env_int("RATE_LIMIT_GLOBAL_PER_MINUTE", 120)  # 전체 분당 호출 수

_rate_buckets: dict[str, deque] = {}
_rate_lock = threading.Lock()


def _client_ip(request: Request) -> str:
    """Railway 같은 리버스 프록시 뒤에서 실제 클라이언트 IP 를 얻는다."""
    forwarded = request.headers.get("x-forwarded-for", "")
    if forwarded:
        return forwarded.split(",")[0].strip() or "unknown"
    return request.client.host if request.client else "unknown"


def _rate_limit_exceeded(ip: str) -> bool:
    """IP당·전체 분당 호출 수를 함께 제한한다.

    X-Forwarded-For 는 위조할 수 있으므로 IP 버킷만으로는 우회가 가능하다.
    전체 버킷을 함께 두어 우회하더라도 총 처리량은 제한되게 한다.
    """
    now = time.time()
    window = 60.0
    keys = ((ip, RATE_LIMIT_PER_MINUTE), ("__global__", RATE_LIMIT_GLOBAL_PER_MINUTE))
    with _rate_lock:
        for key, limit in keys:
            bucket = _rate_buckets.setdefault(key, deque())
            while bucket and now - bucket[0] > window:
                bucket.popleft()
            if len(bucket) >= limit:
                return True
        for key, _ in keys:
            _rate_buckets[key].append(now)
        if len(_rate_buckets) > 5000:  # 오래된 IP 버킷 정리
            for key in [k for k, v in _rate_buckets.items() if not v or now - v[-1] > window]:
                _rate_buckets.pop(key, None)
    return False


@app.middleware("http")
async def _security_middleware(request: Request, call_next):
    path = request.url.path
    if path != "/" and path.endswith("/"):
        path = path.rstrip("/")
    guarded = path in PROTECTED_PATHS or path.startswith(TOKEN_ONLY_PREFIXES)

    if guarded and API_TOKEN:
        provided = request.headers.get("x-api-token", "")
        if not secrets.compare_digest(provided, API_TOKEN):
            return error_response("unauthorized", 401)

    if path in PROTECTED_PATHS and _rate_limit_exceeded(_client_ip(request)):
        return error_response("rate_limited", 429)

    return await call_next(request)


# ── 동시 요청 제한 (영상 분석 최대 3개 동시) ──────────────────────────────────────
_analyze_semaphore = threading.Semaphore(3)

# ── URL 결과 캐시 (24시간 TTL, 최대 100개) ────────────────────────────────────────
_analyze_cache: dict[str, tuple[dict, datetime]] = {}
_CACHE_TTL = timedelta(hours=24)
_cache_lock = threading.Lock()

def _get_cache(url: str) -> dict | None:
    with _cache_lock:
        entry = _analyze_cache.get(url)
        if entry:
            result, ts = entry
            if datetime.now() - ts < _CACHE_TTL:
                return deepcopy(result)
            del _analyze_cache[url]
    return None

def _set_cache(url: str, result: dict):
    with _cache_lock:
        if len(_analyze_cache) >= 100:
            oldest = min(_analyze_cache, key=lambda k: _analyze_cache[k][1])
            del _analyze_cache[oldest]
        _analyze_cache[url] = (deepcopy(result), datetime.now())

# ── Instagram URL 검증 ────────────────────────────────────────────────────────
_INSTAGRAM_URL_RE = re.compile(
    r'https?://(?:www\.)?instagram\.com/(?:reel|p|tv)/[A-Za-z0-9_-]+'
)

def _is_valid_instagram_url(url: str) -> bool:
    return bool(_INSTAGRAM_URL_RE.match(url.strip()))

class AnalysisRequest(BaseModel):
    url: str
    user_lat: float | None = None
    user_lng: float | None = None

class ReviewRequest(BaseModel):
    name: str
    address: str | None = None
    place_id: str | None = None

import math
import base64
import yt_dlp

COOKIE_FILE = os.path.join(os.path.dirname(__file__), "cookies.txt")

# Railway 배포 시 환경변수에서 쿠키 복원
_cookies_b64 = os.environ.get("INSTAGRAM_COOKIES_B64")
if _cookies_b64 and not os.path.exists(COOKIE_FILE):
    try:
        with open(COOKIE_FILE, "w", encoding="utf-8") as _f:
            _f.write(base64.b64decode(_cookies_b64).decode("utf-8"))
        print("cookies.txt restored from env var")
    except Exception as _e:
        print(f"cookies.txt restore error: {_e}")

CATEGORY_MAP = {
    "한식": "한식", "분식": "분식", "국밥": "한식", "삼겹살": "한식", "치킨": "한식",
    "일식": "일식", "초밥": "일식", "라멘": "일식", "스시": "일식", "돈카츠": "일식",
    "중식": "중식", "중국": "중식",
    "양식": "양식", "이탈리안": "양식", "파스타": "양식", "피자": "양식",
    "스테이크": "양식", "멕시칸": "양식", "햄버거": "양식",
    "카페": "카페/디저트", "디저트": "카페/디저트", "베이커리": "카페/디저트", "빵집": "카페/디저트",
    "술집": "술집/바", "주점": "술집/바", "이자카야": "술집/바", "포차": "술집/바",
    "패스트푸드": "패스트푸드",
}

def map_naver_category(raw: str) -> str | None:
    if not raw:
        return None
    for key, val in CATEGORY_MAP.items():
        if key in raw:
            return val
    return None

def extract_place_id(link: str) -> str | None:
    if not link:
        return None
    match = re.search(r'/(?:place|restaurant|cafe|hotel|beauty|hospital)/(\d{7,15})', link)
    return match.group(1) if match else None

def _yt_dlp_attempts() -> list[dict]:
    attempts = []
    if os.path.exists(COOKIE_FILE):
        attempts.append({"cookiefile": COOKIE_FILE, "_label": "cookies.txt"})
    attempts.append({"cookiesfrombrowser": ("chrome",), "_label": "chrome"})
    attempts.append({"cookiesfrombrowser": ("edge",), "_label": "edge"})
    # 서버에는 브라우저가 없다. 쿠키가 없거나 만료됐어도 공개 릴스는 열릴 수 있다.
    attempts.append({"_label": "no cookies"})
    return attempts


# ── 1. 캡션 + 위치 태그 + 썸네일 추출 ────────────────────────────────────────────

def get_reel_info(url: str) -> tuple[str | None, str | None, str | None]:
    """Returns (text_content, location_tag, thumbnail_url)"""
    for attempt in _yt_dlp_attempts():
        label = attempt.pop("_label")
        try:
            print(f"Info extraction: {url} (via {label})")
            ydl_opts = {"quiet": True, "no_warnings": True, **attempt}
            with yt_dlp.YoutubeDL(ydl_opts) as ydl:
                info = ydl.extract_info(url, download=False)
                description = info.get('description', '')
                title = info.get('title', '')
                text = f"Title: {title}\nDescription: {description}"

                location_tag = info.get('location')
                if isinstance(location_tag, dict):
                    location_tag = location_tag.get('name')

                thumbnail_url = info.get('thumbnail')
                if not thumbnail_url:
                    thumbs = info.get('thumbnails', [])
                    if thumbs:
                        thumbnail_url = thumbs[-1].get('url')

                print(f"Text len={len(text)}, geotag={location_tag}, thumb={'yes' if thumbnail_url else 'no'}")
                return text, location_tag or None, thumbnail_url or None
        except Exception as e:
            print(f"yt-dlp error ({label}): {e}")
            continue
    return None, None, None


# ── 2. 캡션 → Gemini 분석 (카테고리 포함) ────────────────────────────────────────

def _extract_location_from_hashtags(text: str) -> str | None:
    """#연남동맛집, #홍대카페 등 위치 해시태그에서 동네명 추출"""
    # 위치 + 맛집/카페/식당 패턴: #연남동맛집 → 연남동
    matches = re.findall(r'#([가-힣]{2,8})(?:맛집|카페|레스토랑|식당|맛스타그램|먹스타그램|음식|핫플)', text)
    if matches:
        return matches[0]
    # 단독 동네 해시태그: #연남동, #성수동, #강남구 등
    matches2 = re.findall(r'#([가-힣]{2,6}[동구로])\b', text)
    if matches2:
        return matches2[0]
    return None


def analyze_text_with_gemini(text: str, location_hint: str = None) -> dict:
    if not client:
        print("Gemini API key not set")
        return {"error": "service_unavailable"}

    hint_line = (f'\nLOCATION HINT (from hashtags): "{location_hint}" — '
                 f'use as location for any restaurant if no explicit address is found'
                 if location_hint else "")
    prompt = f"""
ACT AS A DATA EXTRACTION TOOL. DO NOT USE YOUR OWN KNOWLEDGE.
EXTRACT INFORMATION ONLY FROM THE TEXT BELOW. DO NOT INFER OR GUESS.

TEXT:
"{text}"{hint_line}

STRICT RULES:
- ONLY include a restaurant if its NAME is EXPLICITLY written in the text (e.g., after "매장명:", "식당:", or as a clearly identified store name)
- Location hashtags like #연남동맛집 or #홍대맛집 are NOT restaurant names — ignore them
- If the text shows "매장명: X", extract ONLY that restaurant (unless text also explicitly names others separately)
- DO NOT use your own knowledge to add restaurants that are not named in the text
- When uncertain whether something is a restaurant name, leave it out
- EXCLUDE any restaurant mentioned as CLOSED or no longer existing: phrases like "없어졌다", "폐업", "없어진", "사라졌다", "문 닫았다", "없어졌습니다", "폐점", "사라진", "없어짐" indicate the place no longer exists — do NOT extract it

For each EXPLICITLY NAMED restaurant:
1. name: exact name as written (from "매장명:", store sign text, or explicit naming)
2. location: Korean street address if stated; use LOCATION HINT if no address given; district/landmark otherwise
3. menu: food/drink items and prices ONLY if explicitly listed in the text
4. category: ONE of [한식, 일식, 중식, 양식, 카페/디저트, 술집/바, 분식, 패스트푸드, 기타]
   - 양식: 피자, 파스타, 스테이크, 버거, 샌드위치, 브런치, 이탈리안, 멕시칸, 양식 요리
   - 한식: 삼겹살, 갈비, 비빔밥, 된장찌개, 순두부, 한정식, 치킨, 삼계탕
   - 카페/디저트: 카페, 커피숍, 케이크, 빵집, 베이커리, 아이스크림, 디저트 카페
   - 분식: 떡볶이, 순대, 튀김, 김밥, 라볶이
   - 기타: 위 어느 카테고리에도 해당하지 않는 경우만

Return JSON:
{{ "restaurants": [ {{ "name": "...", "location": "...", "menu": [...], "category": "..." }}, ... ] }}

- Use null if info is missing
- JSON only, no markdown
"""
    hit_rate_limit = False
    for model in GEMINI_MODELS:
        for attempt in range(2):
            try:
                response = client.models.generate_content(model=model, contents=prompt)
                print(f"Gemini ({model}): {response.text[:200]}")
                return _parse_gemini_json(response.text)
            except Exception as e:
                err = str(e)
                print(f"Gemini error ({model} attempt {attempt+1}): {err[:300]}")
                is_key_error = ("403" in err or "permission_denied" in err.lower()
                                or "leaked" in err.lower() or "api key" in err.lower())
                is_rate = ("429" in err or "resource_exhausted" in err.lower()
                           or "quota" in err.lower() or "rate limit" in err.lower())
                is_unavail = ("503" in err or "unavailable" in err.lower()
                              or "overloaded" in err.lower())
                if is_key_error:
                    # API 키 문제 - 재시도해도 소용없음, 즉시 실패
                    print("Gemini API key rejected - rotate GEMINI_API_KEY")
                    return {"error": "service_unavailable"}
                elif is_rate:
                    hit_rate_limit = True
                    if attempt == 0:
                        time.sleep(5)
                        continue
                elif is_unavail and attempt == 0:
                    time.sleep(3)
                    continue
                break  # 이 모델 실패 → 다음 모델 시도
    if hit_rate_limit:
        return {"error": "ai_unavailable", "retry_after": 60}
    return {"error": "ai_unavailable", "retry_after": 30}

def _parse_gemini_json(text: str) -> dict:
    content = text.replace("```json", "").replace("```", "").strip()
    start = content.find('{')
    end = content.rfind('}')
    if start == -1 or end == -1 or end <= start:
        raise ValueError("No JSON object")
    parsed = json.loads(content[start:end+1])
    if "restaurants" not in parsed and ("name" in parsed or "location" in parsed):
        parsed = {"restaurants": [parsed]}
    return parsed


# ── 3. 영상 프레임 분석 (폴백) ────────────────────────────────────────────────────

def extract_frames_from_video(url: str, n: int = 6) -> list[bytes]:
    tmpdir = tempfile.mkdtemp(prefix="instaeat_")
    frames = []
    try:
        video_file = None
        for attempt in _yt_dlp_attempts():
            label = attempt.pop("_label")
            try:
                ydl_opts = {
                    "quiet": True, "no_warnings": True,
                    "outtmpl": os.path.join(tmpdir, "video.%(ext)s"),
                    "format": "worstvideo[ext=mp4]/worst[ext=mp4]/worst",
                    **attempt
                }
                with yt_dlp.YoutubeDL(ydl_opts) as ydl:
                    ydl.download([url])
                files = glob.glob(os.path.join(tmpdir, "video.*"))
                if files:
                    video_file = files[0]
                    print(f"Video downloaded ({label}): {os.path.getsize(video_file):,} bytes")
                    break
            except Exception as e:
                print(f"Video download failed ({label}): {e}")

        if not video_file:
            return []

        for i in range(n):
            frame_path = os.path.join(tmpdir, f"frame_{i}.jpg")
            try:
                subprocess.run(
                    ["ffmpeg", "-ss", str(i * 3), "-i", video_file,
                     "-vframes", "1", "-q:v", "3", frame_path, "-y"],
                    capture_output=True, timeout=20
                )
                if os.path.exists(frame_path) and os.path.getsize(frame_path) > 0:
                    with open(frame_path, "rb") as f:
                        frames.append(f.read())
            except FileNotFoundError:
                print("ffmpeg not found")
                break
            except subprocess.TimeoutExpired:
                print(f"ffmpeg timeout at frame {i}")
    except Exception as e:
        print(f"Frame extraction error: {e}")
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)
    return frames


def analyze_frames_with_gemini(frames: list[bytes]) -> dict:
    if not client or not frames:
        return {}
    try:
        contents = []
        for frame_bytes in frames[:6]:
            contents.append(types.Part(
                inline_data=types.Blob(mime_type="image/jpeg", data=frame_bytes)
            ))
        contents.append(types.Part(text="""이 이미지들은 인스타그램 음식 릴스의 프레임입니다.
다음을 꼼꼼히 찾아주세요:
- 간판, 로고, 상호명 텍스트
- 자막/텍스트 오버레이에 나오는 주소, 위치, 매장명
- 메뉴판, 영수증에 표시된 음식 이름과 가격
- 지역명이 들어간 텍스트

추출 규칙:
- name: 식당/카페 이름 (한글 또는 영문 상호명)
- location: 도로명 주소 우선, 없으면 동/구/시 단위 위치
- menu: 음식 이름과 가격 목록 (명확히 보이는 것만)
- category: [한식/일식/중식/양식/카페/디저트/술집/바/분식/패스트푸드/기타] 중 하나 (피자·파스타·버거·스테이크→양식)

JSON만 반환: {"name":"...","location":"...","menu":[...],"category":"..."}
확실하지 않으면 null 사용."""))

        for model in GEMINI_MODELS:
            try:
                response = client.models.generate_content(model=model, contents=contents)
                print(f"Frame analysis ({model}): {response.text[:200]}")
                content = response.text.replace("```json", "").replace("```", "").strip()
                start = content.find('{')
                end = content.rfind('}')
                if start != -1 and end != -1:
                    return json.loads(content[start:end+1])
                break
            except Exception as e:
                print(f"Frame Gemini error ({model}): {e}")
    except Exception as e:
        print(f"Frame analysis error: {e}")
    return {}


# ── Geocoding ─────────────────────────────────────────────────────────────────


def _naver_search_items(query: str, display: int = 5) -> list:
    """Naver local search. API 1회 최대 5건 → display>5이면 페이지네이션."""
    _PER_PAGE = 5
    all_items: list = []
    pages = math.ceil(display / _PER_PAGE)
    for page in range(pages):
        start = page * _PER_PAGE + 1
        try:
            res = requests.get(
                "https://openapi.naver.com/v1/search/local.json",
                headers={
                    "X-Naver-Client-Id": NAVER_SEARCH_CLIENT_ID,
                    "X-Naver-Client-Secret": NAVER_SEARCH_CLIENT_SECRET,
                },
                params={"query": query, "display": _PER_PAGE, "start": start},
                timeout=10
            )
            if res.status_code == 200:
                items = res.json().get("items", [])
                all_items.extend(items)
                if len(items) < _PER_PAGE:
                    break
            elif res.status_code == 429:
                print(f"Naver API 할당량 초과 (429). 잠시 대기 후 재시도.")
                time.sleep(2)
                break
            else:
                print(f"Naver search HTTP {res.status_code} ({query})")
                break
        except Exception as e:
            print(f"Naver search error ({query}, start={start}): {e}")
            break
    return all_items


def get_city_from_gps(lat: float, lng: float) -> str | None:
    """GPS → 시/군/구 이름 (OSM Nominatim, 무료·무키)

    도시만 알면 되므로 약 2km 간격으로 뭉갠 위치를 보내고, 좌표는 로그에 남기지 않는다. (/privacy 에 적은 약속)
    """
    lat, lng = round(lat * 50) / 50, round(lng * 50) / 50
    try:
        res = requests.get(
            "https://nominatim.openstreetmap.org/reverse",
            params={"lat": lat, "lon": lng, "format": "json", "accept-language": "ko"},
            headers={"User-Agent": "InstaEat-App/1.0"},
            timeout=5
        )
        if res.status_code == 200:
            addr = res.json().get("address", {})
            city = (addr.get("city") or addr.get("county") or
                    addr.get("town") or addr.get("village") or "")
            city = re.sub(r'(특별자치시|특별시|광역시|[시군구])$', '', city).strip()
            print("City from GPS: found" if city else "City from GPS: none")
            return city or None
    except Exception as e:
        print(f"Reverse geocoding error: {type(e).__name__}")  # 오류 문구의 주소에 좌표가 들어 있다
    return None


def _name_similarity(a: str, b: str) -> float:
    return SequenceMatcher(None, a, b).ratio()


VAGUE_LOCATION_KEYWORDS = {"전국", "방방곡곡", "전지점", "전매장", "전국각지", "어디서나", "전국방방"}

def is_vague_location(location: str | None) -> bool:
    if not location:
        return True
    loc = location.replace(" ", "")
    return any(kw in loc for kw in VAGUE_LOCATION_KEYWORDS)


def haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    dlat = math.radians(lat2 - lat1)
    dlng = math.radians(lng2 - lng1)
    a = (math.sin(dlat/2)**2 +
         math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) *
         math.sin(dlng/2)**2)
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(a)))


def _plain(text: str | None) -> str:
    return re.sub(r'<[^>]+>', '', text or '').strip()


def _name_key(text: str | None) -> str:
    """이름 비교용: 태그·공백·기호를 빼고 소문자로."""
    return re.sub(r'[^가-힣a-zA-Z0-9]', '', _plain(text)).lower()


def _looks_like_food(item: dict) -> bool:
    raw = item.get("category", "")
    return "음식" in raw or map_naver_category(raw) is not None


def _same_name_items(items: list, name: str) -> tuple[list, bool]:
    """이름이 맞는 검색 결과와, 이름이 그대로 들어 있는지. 그런 것이 없으면 아주 비슷한 하나만 준다."""
    key = _name_key(name)
    if not key:
        return [], False
    seen: set = set()
    exact: list = []
    best_item, best_score = None, 0.0
    for item in items:
        item_key = _name_key(item.get("title"))
        where = (item_key, _plain(item.get("roadAddress") or item.get("address")))
        if not item_key or where in seen:
            continue
        seen.add(where)
        if key in item_key:
            exact.append(item)
        elif item_key in key:
            continue  # 검색어 일부만 맞은 결과 → 키워드 오매칭 차단
        else:
            score = _name_similarity(key, item_key)
            if score > best_score:
                best_item, best_score = item, score
    if exact:
        # 이름이 겹치는 미용실 같은 곳은, 음식점이 하나라도 있으면 뺀다
        return [it for it in exact if _looks_like_food(it)] or exact, True
    if best_item and best_score >= 0.85:
        return [best_item], False
    return [], False


_PROVINCES = {"충북": "충청북", "충남": "충청남", "전북": "전라북", "전남": "전라남",
              "경북": "경상북", "경남": "경상남"}
_COUNTRY_WORDS = {"한국", "대한민국", "korea", "south"}


def _location_tokens(location: str | None) -> list[str]:
    """'서울 마포구 연남동' → ['서울', '마포', '연남']. 전국처럼 모호하면 빈 목록."""
    if is_vague_location(location):
        return []
    tokens = []
    for word in re.findall(r'[가-힣a-zA-Z0-9]+', location.lower()):
        if word.isdigit() or word in _COUNTRY_WORDS:
            continue
        short = re.sub(r'(특별자치도|특별자치시|특별시|광역시|[시도군구읍면동리역])$', '', word)
        tokens.append(short if len(short) >= 2 else word)
    return tokens


def _location_hits(item: dict, tokens: list[str]) -> int:
    """지역 단어 중 지점 이름·주소(도로명·지번)에 들어 있는 개수."""
    text = "".join(_plain(item.get(k)) for k in ("title", "address", "roadAddress"))
    text = re.sub(r'\s', '', text).lower()
    return sum(1 for t in tokens if t in text or _PROVINCES.get(t, t) in text)


MAX_CANDIDATES = 5
_CANDIDATE_KEYS = ("name", "full_address", "lat", "lng", "place_id", "category")


def _match_info(reason: str | None = None, candidates: list | None = None) -> dict:
    """매칭을 얼마나 믿을 수 있는지. 앱은 low 면 사용자에게 확인을 받는다.

    reason: branches(같은 이름 여러 곳) · similar_name(이름이 조금 다름) · other_area(릴스와 다른 지역)
            · area_only(가게는 못 찾고 동네 좌표만) · not_found
    """
    confidence = "high" if reason is None else (
        "none" if reason in ("area_only", "not_found") else "low")
    return {"confidence": confidence, "reason": reason, "candidates": candidates or []}


def naver_local_search_best(name: str, location: str = None,
                            user_lat: float = None, user_lng: float = None,
                            only_with_area: bool = False) -> dict | None:
    """이름이 맞는 지점 가운데 가장 그럴듯한 곳. 확실한 정도와 다른 후보는 match 에 담는다.

    릴스에 나온 지역이 먼저, 그다음이 사용자와의 거리다.
    only_with_area: 지역을 넣은 검색에서 나온 것만 믿는다. (이름만으로 다시 찾지 않는다)
    """
    if not name:
        return None
    has_gps = user_lat is not None and user_lng is not None
    vague = is_vague_location(location)

    queries = [name]
    if not vague:
        queries.insert(0, f"{name} {location}")
        if only_with_area:
            queries = queries[:1]
    elif has_gps:
        city = get_city_from_gps(user_lat, user_lng)
        if city:
            queries.insert(0, f"{name} {city}")

    found, exact, query = [], False, name
    for query in queries:
        found, exact = _same_name_items(_naver_search_items(query, display=10), name)
        if found:
            break
    if not found:
        return None

    tokens = _location_tokens(location)

    def order(item):
        distance = 0.0  # 내 위치를 모르면 네이버가 준 순서를 지킨다
        if has_gps:
            try:
                distance = haversine_km(user_lat, user_lng,
                                        int(item["mapy"]) / 1e7, int(item["mapx"]) / 1e7)
            except (KeyError, TypeError, ValueError):
                distance = 9999.0
        return -_location_hits(item, tokens), distance

    ranked = sorted(found, key=order)
    in_area = [bool(tokens) and _location_hits(it, tokens) == len(tokens) for it in ranked]

    reason = None
    if not exact:
        reason = "similar_name"
    elif len(ranked) == 1:
        # 지역을 넣은 검색에는 없고 이름만으로 나왔는데, 그 지역도 아니다
        if tokens and query == name and _location_hits(ranked[0], tokens) == 0:
            reason = "other_area"
    elif sum(in_area) != 1 and not (location and vague and has_gps):
        # "전국 매장"이라고 적힌 릴스는 가까운 지점이면 된다. 그 밖에는 어느 지점인지 모른다.
        reason = "branches"

    spots = [_item_to_dict(it) for it in ranked[:MAX_CANDIDATES]]
    best = dict(spots[0])
    best["match"] = _match_info(reason, [
        {**{k: spot[k] for k in _CANDIDATE_KEYS}, "location_match": hit}
        for spot, hit in zip(spots, in_area)
    ])
    print(f"Naver match: {best['name']} ({len(ranked)} found, {reason or 'sure'})")
    return best


def _item_to_dict(item: dict) -> dict:
    lat = int(item.get("mapy", 0) or 0) / 1e7
    lng = int(item.get("mapx", 0) or 0) / 1e7
    address = re.sub(r'<[^>]+>', '', item.get("roadAddress") or item.get("address", ""))
    matched_name = re.sub(r'<[^>]+>', '', item.get("title", ""))
    link = item.get("link", "")
    naver_cat_raw = item.get("category", "")
    place_id = extract_place_id(link)
    category = map_naver_category(naver_cat_raw)
    return {
        "lat": lat, "lng": lng,
        "full_address": address,
        "name": matched_name,
        "link": link,
        "place_id": place_id,
        "naver_category": naver_cat_raw,
        "category": category,
        "rating": None,
        "review_count": None,
    }


def nominatim_search(query: str) -> dict | None:
    try:
        res = requests.get(
            "https://nominatim.openstreetmap.org/search",
            headers={"User-Agent": "InstaEat-App/1.0"},
            params={"q": query, "format": "json", "countrycodes": "kr", "limit": 1},
            timeout=10
        )
        if res.status_code == 200 and res.text.strip():
            data = res.json()
            if data:
                return {
                    "lat": float(data[0]["lat"]), "lng": float(data[0]["lon"]),
                    "full_address": data[0].get("display_name", query),
                    "name": None, "link": None, "place_id": None,
                    "naver_category": None, "category": None,
                    "rating": None, "review_count": None,
                }
    except Exception as e:
        print(f"Nominatim error: {e}")
    return None


def get_place_details_by_id(place_id: str) -> dict | None:
    """Place ID → 좌표·이름·주소 조회 (summary API 또는 모바일 홈 페이지)"""
    hdrs = {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
        "Referer": "https://map.naver.com/",
    }
    # 1) summary API (x=경도, y=위도)
    try:
        res = requests.get(f"https://map.naver.com/v5/api/sites/summary/{place_id}",
                           headers=hdrs, timeout=8)
        if res.status_code == 200:
            d = res.json()
            lat = d.get("y") or d.get("lat")
            lng = d.get("x") or d.get("lng")
            if lat and lng:
                name = d.get("name", "")
                addr = d.get("roadAddress") or d.get("address", "")
                cat_raw = d.get("category", "")
                print(f"PlaceDetails from summary: {name} ({lat},{lng})")
                return {
                    "lat": float(lat), "lng": float(lng),
                    "full_address": addr, "name": name,
                    "place_id": place_id,
                    "naver_category": cat_raw,
                    "category": map_naver_category(cat_raw),
                    "link": f"https://map.naver.com/v5/entry/place/{place_id}",
                    "rating": None, "review_count": None,
                }
    except Exception as e:
        print(f"PlaceDetails summary error: {e}")

    # 2) 모바일 홈 페이지에서 좌표 파싱 (/restaurant/, /place/ 둘 다 시도)
    for path in [f"restaurant/{place_id}", f"place/{place_id}"]:
        try:
            res = requests.get(
                f"https://m.place.naver.com/{path}/home",
                headers={"User-Agent": "Mozilla/5.0 (Linux; Android 13; SM-S908N) AppleWebKit/537.36"},
                timeout=8)
            if res.status_code != 200:
                continue
            res.encoding = 'utf-8'
            # __APOLLO_STATE__에서 좌표 추출
            apollo_idx = res.text.find('__APOLLO_STATE__')
            if apollo_idx >= 0:
                try:
                    start = res.text.index('{', apollo_idx)
                    depth = 0
                    for ci, ch in enumerate(res.text[start:], start):
                        if ch == '{': depth += 1
                        elif ch == '}':
                            depth -= 1
                            if depth == 0: break
                    apollo = json.loads(res.text[start:ci+1])
                    detail = apollo.get(f"PlaceDetailBase:{place_id}", {})
                    lat_s = detail.get("y") or detail.get("lat")
                    lng_s = detail.get("x") or detail.get("lng")
                    name_s = detail.get("name", "")
                    addr_s = detail.get("roadAddress", "")
                    cat_s = detail.get("category", "")
                    if lat_s and lng_s:
                        print(f"PlaceDetails from Apollo ({path}): {name_s}")
                        return {
                            "lat": float(lat_s), "lng": float(lng_s),
                            "full_address": addr_s, "name": name_s,
                            "place_id": place_id,
                            "naver_category": cat_s,
                            "category": map_naver_category(cat_s),
                            "link": f"https://map.naver.com/v5/entry/place/{place_id}",
                            "rating": None, "review_count": None,
                        }
                except Exception as ae:
                    print(f"Apollo parse error: {ae}")
            # 폴백: 정규식
            lat_m = re.search(r'"(?:lat|y)"\s*:\s*"?(3[3-9]\.\d+)"?', res.text)
            lng_m = re.search(r'"(?:lng|x)"\s*:\s*"?(12[6-9]\.\d+)"?', res.text)
            name_m = re.search(r'"name"\s*:\s*"([^"]{1,60})"', res.text)
            addr_m = re.search(r'"roadAddress"\s*:\s*"([^"]{1,100})"', res.text)
            if lat_m and lng_m:
                name_s = name_m.group(1) if name_m else ""
                addr_s = addr_m.group(1) if addr_m else ""
                print(f"PlaceDetails from regex ({path}): {name_s}")
                return {
                    "lat": float(lat_m.group(1)), "lng": float(lng_m.group(1)),
                    "full_address": addr_s, "name": name_s,
                    "place_id": place_id,
                    "naver_category": "", "category": "",
                    "link": f"https://map.naver.com/v5/entry/place/{place_id}",
                    "rating": None, "review_count": None,
                }
        except Exception as e:
            print(f"PlaceDetails mobile error ({path}): {e}")
    return None


def _shorten_address(address: str) -> str:
    """주소에서 시/도 + 시/군/구만 추출 (검색 쿼리용)"""
    if not address:
        return ''
    parts = address.split()
    keep = []
    for p in parts:
        if re.search(r'[시도군구]$', p):
            keep.append(p)
        if len(keep) >= 2:
            break
    return ' '.join(keep)


def get_naver_place_id_by_search(name: str, lat: float = None, lng: float = None,
                                  address: str = None) -> str | None:
    """모바일 Naver 검색(where=nexearch)으로 PlaceID 조회. 이름 유사도 검증 포함."""
    short_addr = _shorten_address(address) if address else ''
    query = f"{name} {short_addr}" if short_addr else name
    name_ns = re.sub(r'[^가-힣a-zA-Z0-9]', '', name).lower()

    try:
        res = requests.get(
            "https://search.naver.com/search.naver",
            params={"query": query, "sm": "tab_hty.top", "where": "nexearch"},
            headers={
                "User-Agent": "Mozilla/5.0 (Linux; Android 13; SM-S908N) AppleWebKit/537.36 "
                              "(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36",
                "Accept-Language": "ko-KR,ko;q=0.9",
                "Referer": "https://www.naver.com/",
            },
            timeout=10
        )
        if res.status_code != 200:
            print(f"NaverMobileSearch HTTP {res.status_code}")
            return None
        res.encoding = 'utf-8'
        html = res.text

        def _verify_and_return(pid: str, ctx: str) -> str | None:
            """place_id 후보가 이름과 일치하면 반환, 아니면 None."""
            # 1단계: HTML 컨텍스트에서 이름 추출 (빠른 체크)
            pname_m = re.search(
                r'<(?:span|a|strong|h[1-6]|p)[^>]*>\s*([가-힣][가-힣0-9\s·]{1,40})\s*</(?:span|a|strong|h[1-6]|p)>',
                ctx[:500]
            )
            if pname_m:
                pname = pname_m.group(1).strip()
                pname_ns = re.sub(r'[^가-힣a-zA-Z0-9]', '', pname).lower()
                if name_ns in pname_ns or _name_similarity(name_ns, pname_ns) >= 0.80:
                    print(f"NaverMobileSearch: {pid} ({pname})")
                    return pid
                # 컨텍스트 이름이 짧거나 UI 텍스트이면 Apollo로 재확인
                if len(pname_ns) >= 4:
                    print(f"NaverMobileSearch: ctx mismatch {pid} ({pname}), trying Apollo")
            # 2단계: Apollo 호출로 직접 확인 (이름 추출 실패 or 컨텍스트 불일치)
            try:
                r2 = requests.get(
                    f"https://m.place.naver.com/restaurant/{pid}/home",
                    headers={"User-Agent": "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36"},
                    timeout=5
                )
                if r2.status_code == 200:
                    r2.encoding = 'utf-8'
                    a_idx = r2.text.find(f'"PlaceDetailBase:{pid}"')
                    if a_idx >= 0:
                        nm = re.search(r'"name"\s*:\s*"([^"]{1,60})"', r2.text[a_idx:a_idx+200])
                        if nm:
                            pname = nm.group(1)
                            pname_ns = re.sub(r'[^가-힣a-zA-Z0-9]', '', pname).lower()
                            if name_ns in pname_ns or _name_similarity(name_ns, pname_ns) >= 0.80:
                                print(f"NaverMobileSearch (Apollo verify): {pid} ({pname})")
                                return pid
                            print(f"NaverMobileSearch: Apollo skip {pid} ({pname})")
            except Exception:
                pass
            return None

        # 방법 1: data-loc_plc-doc-id="ID" 패턴 (검색 결과 목록형)
        segments = re.split(r'data-loc_plc-doc-id="(\d+)"', html)
        if len(segments) > 1:
            for i in range(1, len(segments), 2):
                pid = segments[i]
                ctx = segments[i + 1] if i + 1 < len(segments) else ""
                result = _verify_and_return(pid, ctx)
                if result:
                    return result

        # 방법 2: place.naver.com/restaurant(cafe 등)/ID 패턴 (단일 결과 패널형)
        place_segs = re.split(r'place\.naver\.com/(?:restaurant|cafe|hotel|beauty|hospital|[a-z]+)/(\d{7,15})', html)
        seen: set = set()
        if len(place_segs) > 1:
            for i in range(1, len(place_segs), 2):
                pid = place_segs[i]
                if pid in seen:
                    continue
                seen.add(pid)
                ctx = place_segs[i + 1] if i + 1 < len(place_segs) else ""
                result = _verify_and_return(pid, ctx)
                if result:
                    return result

    except Exception as e:
        print(f"NaverMobileSearch error: {e}")
    return None


def get_coordinates(address: str, name: str = None,
                    user_lat: float = None, user_lng: float = None) -> dict | None:
    # 1) Naver Local Search API
    if name:
        result = naver_local_search_best(name, address, user_lat, user_lng)
        if result:
            return result

    # 2) Naver 검색 웹 스크래핑 → Place ID → 좌표
    #    Local API에서 못 찾는 소규모 식당 대응
    if name:
        city = None
        if user_lat and user_lng:
            city = get_city_from_gps(user_lat, user_lng)
        search_addr = address if (address and address != "null" and not is_vague_location(address)) else (city or "")
        pid = get_naver_place_id_by_search(name, lat=user_lat, lng=user_lng, address=search_addr)
        if pid:
            details = get_place_details_by_id(pid)
            if details:
                print(f"Coordinates via web scrape: {details['name']}")
                tokens = _location_tokens(address if address != "null" else None)
                spot = {"title": details.get("name"), "address": details.get("full_address")}
                elsewhere = bool(tokens) and _location_hits(spot, tokens) == 0
                details["match"] = _match_info("other_area" if elsewhere else None)
                return details

    # 3) 주소 지오코딩 (이름 못 찾았을 때 위치만 반환)
    if address and address != "null":
        area = nominatim_search(address)
        if area:
            area["match"] = _match_info("area_only")
        return area
    return None


def get_naver_place_rating(place_id: str) -> dict:
    if not place_id:
        return {}
    try:
        res = requests.get(
            f"https://map.naver.com/v5/api/sites/summary/{place_id}",
            headers={
                "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
                "Referer": "https://map.naver.com/",
            },
            timeout=8
        )
        if res.status_code == 200:
            data = res.json()
            visitor = data.get("visitorReview") or {}
            rating = visitor.get("avgRating")
            count = visitor.get("count")
            rating_float = float(rating) if rating else None
            if rating_float is not None and rating_float <= 0:
                rating_float = None
            if rating_float or count:
                print(f"Rating from API: {rating_float} ({count} reviews)")
                return {"rating": rating_float,
                        "review_count": int(count) if count else None}
    except Exception as e:
        print(f"Naver Place API error: {e}")

    try:
        res = requests.get(
            f"https://m.place.naver.com/place/{place_id}/home",
            headers={"User-Agent": "Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36"},
            timeout=8
        )
        if res.status_code == 200:
            res.encoding = 'utf-8'
            text = res.text
            # 별점: 0보다 큰 값만 채택
            rating_match = re.search(r'"avgRating"\s*:\s*"?([\d.]+)"?', text)
            count_match = re.search(r'"visitorReviewCount"\s*:\s*(\d+)', text)
            if not count_match:
                count_match = re.search(r'"totalCount"\s*:\s*(\d+)', text)
            if not count_match:
                count_match = re.search(r'"count"\s*:\s*(\d+)', text)
            rating = float(rating_match.group(1)) if rating_match else None
            if rating is not None and rating <= 0:
                rating = None
            count = int(count_match.group(1)) if count_match else None
            if rating or count:
                print(f"Rating scraped: {rating} ({count} reviews)")
                return {"rating": rating, "review_count": count}
    except Exception as e:
        print(f"Naver Place scrape error: {e}")
    return {}


_MENU_SKIP = {"서비스", "무료", "기본제공", "기본찬", "무료제공", "서비스제공", "기본서비스"}

def _is_real_menu(name: str) -> bool:
    n = name.replace(" ", "")
    return bool(n) and not any(kw in n for kw in _MENU_SKIP)

def _clean_menu_name(name: str) -> str:
    """[HIT], [강추], 강추! 등 마케팅 태그 제거"""
    # 대괄호 태그 제거: [HIT], [불향가득], [대표] 등
    name = re.sub(r'\[[^\]]{1,20}\]\s*', '', name)
    # 끝의 감탄 태그 제거: 강추!, 추천!, BEST!, NEW! 등
    name = re.sub(r'\s*(강추|추천|인기|BEST|NEW|신메뉴|대표|히트|HOT|스페셜|특선)!?\s*$', '', name, flags=re.IGNORECASE)
    return name.strip()

def _fmt_menu(name: str, price) -> str:
    name = _clean_menu_name(name)
    if price:
        try:
            return f"{name} {int(price):,}원"
        except (ValueError, TypeError):
            pass
    return name


def _extract_menus_from_obj(obj) -> list[str]:
    """JSON 객체(dict/list)에서 메뉴명+가격 리스트 추출. 카테고리 구조 자동 처리."""
    results: list[str] = []

    def _collect(o, depth=0):
        if depth > 12 or len(results) >= 4:
            return
        if isinstance(o, list):
            for item in o:
                _collect(item, depth + 1)
                if len(results) >= 4:
                    return
        elif isinstance(o, dict):
            name = (o.get('name') or o.get('menuName') or '').strip()
            if name and _is_real_menu(name):
                price_raw = o.get('price') or o.get('priceStr') or o.get('priceContent') or ''
                p_num = re.search(r'\d+', str(price_raw).replace(',', ''))
                results.append(_fmt_menu(name, p_num.group() if p_num else None))
                return  # 이름 있는 항목은 더 안 파고듦
            # 이름 없으면 하위 목록 탐색 (카테고리 노드)
            for key in ('menus', 'menuList', 'items', 'menuInfo'):
                sub = o.get(key)
                if isinstance(sub, (list, dict)):
                    _collect(sub, depth + 1)
                    if len(results) >= 4:
                        return

    _collect(obj)
    return results


def _parse_next_data_menu(html: str) -> list[str]:
    """__NEXT_DATA__ JSON에서 대표 메뉴 추출"""
    m = re.search(r'<script[^>]+id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.DOTALL)
    if not m:
        print("Menu: __NEXT_DATA__ script tag not found")
        return []
    try:
        data = json.loads(m.group(1))

        # 재귀적으로 menus/menuList 배열 노드 찾기
        def find_menu_root(obj, depth=0):
            if depth > 12:
                return None
            if isinstance(obj, dict):
                for key in ('menuList', 'menus', 'menuInfo'):
                    val = obj.get(key)
                    if isinstance(val, list) and val:
                        # 직접 메뉴 항목이거나 카테고리 컨테이너
                        first = val[0] if isinstance(val[0], dict) else {}
                        if ('name' in first or 'menuName' in first or
                                'menus' in first or 'menuList' in first):
                            return val
                for val in obj.values():
                    if isinstance(val, (dict, list)):
                        r = find_menu_root(val, depth + 1)
                        if r is not None:
                            return r
            elif isinstance(obj, list):
                for item in obj:
                    if isinstance(item, (dict, list)):
                        r = find_menu_root(item, depth + 1)
                        if r is not None:
                            return r
            return None

        root = find_menu_root(data)
        if root is not None:
            result = _extract_menus_from_obj(root)
            if result:
                print(f"Menu from __NEXT_DATA__: {result}")
                return result
            print(f"Menu: found menu root but extracted 0 items (root length={len(root)})")
        else:
            print("Menu: no menu root found in __NEXT_DATA__")
    except Exception as e:
        print(f"NEXT_DATA menu error: {e}")
    return []


def get_naver_place_menu(place_id: str) -> list[str]:
    """네이버 플레이스 메뉴탭 상위 4개 (서비스/무료 제외, 가격 포맷 00,000원)"""
    if not place_id:
        return []

    mobile_headers = {
        "User-Agent": "Mozilla/5.0 (Linux; Android 13; SM-S908N) AppleWebKit/537.36 "
                      "(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36",
        "Referer": "https://map.naver.com/",
        "Accept-Language": "ko-KR,ko;q=0.9",
    }
    pc_headers = {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
                      "(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
        "Referer": "https://map.naver.com/",
        "Accept-Language": "ko-KR,ko;q=0.9",
    }

    def _parse_apollo_menus(html: str) -> list[str]:
        """__APOLLO_STATE__에서 Menu:{place_id}_{n} 키로 메뉴 추출"""
        apollo_idx = html.find('__APOLLO_STATE__')
        if apollo_idx < 0:
            return []
        try:
            start = html.index('{', apollo_idx)
            depth = 0
            for ci, ch in enumerate(html[start:], start):
                if ch == '{': depth += 1
                elif ch == '}':
                    depth -= 1
                    if depth == 0: break
            apollo = json.loads(html[start:ci+1])
        except Exception as e:
            print(f"Apollo parse error: {e}")
            return []
        prefix = f'Menu:{place_id}_'
        entries = []
        for k, v in apollo.items():
            if k.startswith(prefix):
                try:
                    entries.append((int(k[len(prefix):]), v))
                except ValueError:
                    pass
        entries.sort(key=lambda x: x[0])
        with_price: list[str] = []
        without_price: list[str] = []
        for _, m in entries:
            n = (m.get('name') or '').strip()
            if n and _is_real_menu(n):
                formatted = _fmt_menu(n, m.get('price'))
                if m.get('price'):
                    with_price.append(formatted)
                else:
                    without_price.append(formatted)
        combined = with_price + without_price
        return combined[:5]

    # 1. 모바일 메뉴 페이지 → __APOLLO_STATE__ 파싱
    pages = [
        (f"https://m.place.naver.com/restaurant/{place_id}/menu/foods", mobile_headers),
        (f"https://pcmap.place.naver.com/restaurant/{place_id}/menu/foods", pc_headers),
        (f"https://m.place.naver.com/place/{place_id}/menu", mobile_headers),
    ]
    for url, hdrs in pages:
        try:
            res = requests.get(url, headers=hdrs, timeout=8)
            print(f"Menu page {url}: HTTP {res.status_code}")
            if res.status_code != 200:
                continue
            res.encoding = 'utf-8'
            menus = _parse_apollo_menus(res.text)
            if menus:
                print(f"Menu from Apollo ({url}): {menus}")
                return menus
            # 정규식 폴백: "name":"메뉴명" + "price":"가격" 패턴
            pairs = re.findall(
                r'"(?:name|menuName)"\s*:\s*"([^"]{1,40})"(?:(?!"name")[^}]){0,300}'
                r'"price(?:Str|Content)?"\s*:\s*"?(\d[\d,]*)"?',
                res.text)
            if pairs:
                menus = [_fmt_menu(n, p.replace(',', '')) for n, p in pairs
                         if _is_real_menu(n)][:4]
                if menus:
                    print(f"Menu from regex ({url}): {menus}")
                    return menus
        except Exception as e:
            print(f"Menu page error ({url}): {e}")

    # 2. summary API (카테고리 구조 포함 처리)
    try:
        res = requests.get(
            f"https://map.naver.com/v5/api/sites/summary/{place_id}",
            headers=pc_headers, timeout=8
        )
        print(f"Summary API: HTTP {res.status_code}")
        if res.status_code == 200:
            data = res.json()
            raw = data.get("menus", [])
            menus: list[str] = []
            for item in raw:
                if not isinstance(item, dict):
                    continue
                n = item.get("name", "").strip()
                if n and _is_real_menu(n):
                    menus.append(_fmt_menu(n, item.get("price")))
                elif "menus" in item:  # 카테고리 → 하위 메뉴
                    for sub in item.get("menus", []):
                        if not isinstance(sub, dict):
                            continue
                        sn = sub.get("name", "").strip()
                        if sn and _is_real_menu(sn):
                            menus.append(_fmt_menu(sn, sub.get("price")))
                if len(menus) >= 4:
                    break
            if menus:
                result = menus[:4]
                print(f"Menu from summary API: {result}")
                return result
    except Exception as e:
        print(f"Menu summary error: {e}")
    return []


# ── 블로그 리뷰 AI 요약 ───────────────────────────────────────────────────────────

def fetch_naver_place_reviews(place_id: str) -> list[str]:
    """네이버 지도 place_id로 해당 맛집의 방문자 리뷰를 직접 가져옴."""
    snippets = []
    mobile_headers = {
        "User-Agent": "Mozilla/5.0 (Linux; Android 12; SM-S906N) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/112.0.0.0 Mobile Safari/537.36",
        "Accept-Language": "ko-KR,ko;q=0.9",
        "Referer": f"https://m.place.naver.com/place/{place_id}/review/visitor",
    }
    # 한 경로만 시도 (타임아웃 3초 — 실패하면 즉시 블로그 검색으로 폴백)
    try:
        url = f"https://m.place.naver.com/place/{place_id}/review/visitor"
        res = requests.get(url, headers=mobile_headers, timeout=3)
        if res.status_code == 200:
            text = res.text
            bodies = re.findall(r'"body"\s*:\s*"((?:[^"\\]|\\.){20,400})"', text)
            for body in bodies:
                decoded = body.replace('\\n', ' ').replace('\\"', '"').replace('\\\\', '\\').strip()
                if decoded and decoded not in snippets:
                    snippets.append(decoded)
                if len(snippets) >= 8:
                    break
            if snippets:
                print(f"Got {len(snippets)} Naver place reviews for {place_id}")
    except Exception as e:
        print(f"Naver place review error: {e}")
    return snippets


def fetch_blog_review_snippets(name: str, address: str = None, place_id: str = None) -> list[str]:
    # place_id가 있으면 네이버 지도 방문자 리뷰를 우선 사용
    if place_id:
        snippets = fetch_naver_place_reviews(place_id)
        if snippets:
            return snippets
        print(f"No place reviews found for {place_id}, falling back to blog search")

    # 일반 블로그 검색으로 폴백
    query = f"{name} 맛집 후기"
    if address:
        district_match = re.search(r'(\S+[구동시])\b', address)
        if district_match:
            query = f"{name} {district_match.group(1)} 후기"
    print(f"Blog query: {query}")
    try:
        res = requests.get(
            "https://openapi.naver.com/v1/search/blog.json",
            headers={
                "X-Naver-Client-Id": NAVER_SEARCH_CLIENT_ID,
                "X-Naver-Client-Secret": NAVER_SEARCH_CLIENT_SECRET,
            },
            params={"query": query, "display": 10, "sort": "date"},
            timeout=10
        )
        if res.status_code == 200:
            items = res.json().get("items", [])
            snippets = []
            name_words = re.findall(r'[가-힣]{2,}|[a-zA-Z]{3,}', name)
            for item in items:
                title = re.sub(r'<[^>]+>', '', item.get("title", "")).strip()
                desc = re.sub(r'<[^>]+>', '', item.get("description", "")).strip()
                combined = (title + " " + desc).lower()
                # 식당명의 주요 단어가 하나라도 포함된 블로그만 채택
                if name_words and not any(w.lower() in combined for w in name_words):
                    continue
                if desc and len(desc) > 20:
                    snippets.append(desc)
                if len(snippets) >= 5:
                    break
            return snippets
    except Exception as e:
        print(f"Blog search error: {e}")
    return []


# ── API ───────────────────────────────────────────────────────────────────────

@app.get("/")
def read_root():
    return {"message": "InstaEat Backend is running!"}


PRIVACY_HTML = """<!doctype html>
<html lang="ko"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ReelEat 개인정보처리방침</title>
<style>body{max-width:680px;margin:0 auto;padding:32px 20px 64px;font:16px/1.7 system-ui,sans-serif;color:#1c1917}
h1{font-size:26px;line-height:1.3}h2{font-size:19px;margin-top:36px}a{color:#9a3412}
table{border-collapse:collapse;width:100%}th,td{border:1px solid #d6d3ce;padding:8px 10px;text-align:left;vertical-align:top}</style>
</head><body>
<h1>ReelEat 개인정보처리방침</h1>
<p>시행일: 2026년 12월 26일</p>
<p>ReelEat은 인스타그램 릴스에 나온 가게를 찾아 휴대폰에 저장하는 앱입니다. 회원 가입이 없고, 광고나 이용 분석 도구를 쓰지 않으며, 개인정보를 팔지 않습니다.</p>
<h2>서버로 보내는 정보</h2>
<table>
<tr><th>정보</th><th>언제, 왜</th><th>보관</th></tr>
<tr><td>릴스 주소</td><td>분석을 누르거나 공유했을 때, 릴스에서 가게를 찾으려고</td><td>찾은 결과는 서버 메모리에 최대 24시간, 주소는 서버 기록에 최대 30일</td></tr>
<tr><td>직접 적은 가게 이름</td><td>이름으로 찾기를 눌렀을 때, 지도에서 찾으려고</td><td>서버 기록에 최대 30일</td></tr>
<tr><td>위치 (허용한 경우만)</td><td>분석하거나 이름으로 찾을 때, 가까운 지점을 먼저 보여주려고</td><td>저장하지 않음</td></tr>
<tr><td>IP 주소, 앱·기기 종류</td><td>서버에 연결할 때 자동으로, 과도한 호출을 막고 오류를 고치려고</td><td>서버 기록에 최대 30일</td></tr>
</table>
<p>모든 통신은 암호화(HTTPS)됩니다. 위치는 앱을 쓰는 동안에만 읽고, 허용하지 않아도 앱을 쓸 수 있습니다.</p>
<h2>휴대폰에만 있는 정보</h2>
<p>저장한 가게와 리스트는 휴대폰에만 있습니다. 휴대폰의 백업을 켜 두었다면 본인의 구글 백업에 포함될 수 있습니다. 앱을 열면 복사해 둔 글에 릴스 주소가 있는지 휴대폰 안에서 확인하며, 분석하기를 누르기 전에는 보내지 않습니다.</p>
<h2>다른 회사에 전달하는 정보</h2>
<ul>
<li><b>Google Cloud</b>: 서버 운영, 릴스의 글과 장면에서 가게 이름을 읽는 AI(Gemini)</li>
<li><b>네이버</b>: 찾을 가게의 이름과 지역</li>
<li><b>OpenStreetMap(Nominatim)</b>: 어느 도시인지 알아내기 위한, 약 2km 단위로 뭉갠 위치. 가게를 못 찾았을 때는 가게의 이름과 지역</li>
<li><b>Instagram</b>: 서버가 해당 릴스를 불러올 때의 릴스 주소</li>
</ul>
<p>네이버, OpenStreetMap, Instagram에는 이용자의 IP 주소를 보내지 않습니다. 앱에서 지도나 릴스를 열면 그때부터는 해당 서비스의 방침을 따릅니다.</p>
<h2>삭제</h2>
<p>저장함에서 가게를 지우거나 앱을 삭제하면 휴대폰의 정보가 지워집니다. 서버 기록은 30일이 지나면 자동으로 지워집니다.</p>
<h2>문의</h2>
<p><a href="https://github.com/YunhuPark/ReelEat/issues">GitHub 이슈</a>로 남겨주세요. 누구나 볼 수 있는 곳이니 개인정보는 적지 마세요. 방침이 바뀌면 이 페이지에 알립니다.</p>
</body></html>"""


@app.get("/privacy", response_class=HTMLResponse)
def privacy_policy():
    return PRIVACY_HTML


def _check_cookie_status() -> dict:
    if not os.path.exists(COOKIE_FILE):
        return {"status": "missing"}
    now_ts = int(time.time())
    earliest_expiry = None
    try:
        with open(COOKIE_FILE, "r", encoding="utf-8") as f:
            for line in f:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                parts = line.split("\t")
                if len(parts) >= 5:
                    try:
                        exp = int(parts[4])
                        if exp > 0:
                            if earliest_expiry is None or exp < earliest_expiry:
                                earliest_expiry = exp
                    except ValueError:
                        pass
    except Exception:
        return {"status": "unreadable"}
    if earliest_expiry is None:
        return {"status": "ok", "expires_at": "unknown"}
    days_left = (earliest_expiry - now_ts) // 86400
    if days_left < 0:
        return {"status": "expired", "days_left": days_left}
    if days_left < 14:
        return {"status": "expiring_soon", "days_left": days_left}
    return {"status": "ok", "days_left": days_left}


@app.get("/health")
def health_check():
    """서비스 상태 확인.

    쿠키 만료일·남은 일수 같은 상세 정보는 외부에 노출하지 않고 ok / degraded 만 반환한다.
    """
    cookie_ok = _check_cookie_status().get("status") in ("ok", "expiring_soon")
    # Liveness is local; configured does not claim provider credentials are valid.
    gemini_status = "configured" if client else "missing_key"
    status = {
        "status": "ok" if cookie_ok else "degraded",
        "gemini": gemini_status,
        "naver": "ok" if NAVER_SEARCH_CLIENT_ID and NAVER_SEARCH_CLIENT_SECRET else "missing_key",
        "instagram_cookies": "ok" if cookie_ok else "degraded",
        "cache_entries": len(_analyze_cache),
        "analyze_slots_available": _analyze_semaphore._value,
    }
    return status


class DebugSearchRequest(BaseModel):
    name: str
    location: str | None = None
    user_lat: float | None = None
    user_lng: float | None = None

def debug_search(req: DebugSearchRequest):
    """식당 이름+위치 → 좌표+place_id+메뉴 전체 플로우 디버그"""
    result = get_coordinates(
        req.location or "",
        name=req.name,
        user_lat=req.user_lat,
        user_lng=req.user_lng,
    )
    if result and not result.get("place_id") and result.get("lat"):
        pid = get_naver_place_id_by_search(
            result.get("name") or req.name,
            lat=result["lat"], lng=result["lng"],
            address=result.get("full_address"),
        )
        if pid:
            result["place_id"] = pid
    menus = get_naver_place_menu(result["place_id"]) if result and result.get("place_id") else []
    return {"input": req.model_dump(), "result": result, "menus": menus}


@app.post("/review_summary")
def get_review_summary(request: ReviewRequest):
    print(f"Review summary request: {request.name} / {request.address}")
    snippets = fetch_blog_review_snippets(request.name, request.address, request.place_id)
    print(f"Snippets found: {len(snippets)}")
    if not snippets:
        return error_body("reviews_not_found")
    if not client:
        print("Gemini API key not set")
        return error_body("service_unavailable")

    review_text = "\n".join(f"- {s}" for s in snippets)
    prompt = f"""
다음은 식당 "{request.name}"에 대한 네이버 블로그 방문 후기 발췌입니다:
{review_text}

위 내용만을 바탕으로, 방문 전 꼭 알아야 할 실용적인 제약사항과 핵심 정보를 한 줄로 요약하세요.
아래 항목이 언급된 경우 우선적으로 포함하세요:
- 주차 가능/불가
- 아기의자/유아시설 유무
- 웨이팅/예약 필요 여부
- 포장 가능 여부
- 반려동물 동반 가능 여부
- 영업시간 주의사항 (브레이크타임, 조기마감 등)
- 현금 전용 여부

30자 이내 한국어로. 없는 정보는 언급하지 마세요.
예시: "주차 가능, 주말 웨이팅 1시간, 아기의자 있음"
요약만 출력:
"""
    hit_rate_limit = False
    for model in GEMINI_MODELS:
        try:
            response = client.models.generate_content(model=model, contents=prompt)
            summary = response.text.strip().strip('"')
            return {"success": True, "summary": summary}
        except Exception as e:
            err = str(e)
            print(f"Review Gemini error ({model}): {err[:300]}")
            is_rate = ("429" in err or "resource_exhausted" in err.lower()
                       or "quota" in err.lower() or "rate limit" in err.lower())
            if is_rate:
                hit_rate_limit = True
                time.sleep(5)
            elif "503" in err or "unavailable" in err.lower() or "overloaded" in err.lower():
                time.sleep(3)
            continue
    if hit_rate_limit:
        return error_body("ai_unavailable", retry_after=60)
    return error_body("ai_unavailable")


def debug_menu(place_id: str):
    """메뉴 파싱 디버그용"""
    menus = get_naver_place_menu(place_id)
    return {"place_id": place_id, "menus": menus}


@app.post("/analyze")
def analyze_reel(request: AnalysisRequest):
    url = request.url.strip()

    # URL 검증
    if not _is_valid_instagram_url(url):
        return error_body("invalid_url")

    # 동시 요청 제한 (슬롯 없으면 즉시 거절)
    if not _analyze_semaphore.acquire(blocking=False):
        return error_body("server_busy")

    try:
        result = _analyze_reel_inner(request)
    finally:
        _analyze_semaphore.release()

    return result


def _no_progress(stage: str, **info):
    pass


def _extract_reel_restaurants(request: AnalysisRequest, progress=_no_progress) -> dict:
    print(f"\n{'='*50}\nAnalyzing: {request.url}")

    progress("fetch")
    text_content, location_tag, thumbnail_url = get_reel_info(request.url)
    if not text_content:
        # 운영자용 원인은 로그에만: 대개 Instagram 쿠키 만료 (README의 Instagram 쿠키 참고)
        print("Reel fetch failed - Instagram cookies may be expired (see README)")
        return error_body("source_unavailable")

    hashtag_location = _extract_location_from_hashtags(text_content)
    if hashtag_location:
        print(f"Hashtag location hint: {hashtag_location}")
    progress("caption")
    analysis_result = analyze_text_with_gemini(text_content, location_hint=hashtag_location)
    if not isinstance(analysis_result, dict):
        return error_body("ai_unavailable")
    if "error" in analysis_result:
        return error_body(analysis_result["error"], retry_after=analysis_result.get("retry_after"))

    restaurants_raw = analysis_result.get("restaurants", [])
    if restaurants_raw:
        progress("caption", found=len(restaurants_raw))

    # 텍스트에서 식당 못 찾으면 프레임 분석으로 폴백
    frame_info = {}
    if not restaurants_raw:
        print("No restaurants in caption — falling back to frame analysis...")
        progress("frames")
        frames = extract_frames_from_video(request.url)
        if frames:
            frame_info = analyze_frames_with_gemini(frames)
        if frame_info.get("name"):
            restaurants_raw = [frame_info]
            frame_info = {}  # 이미 사용됨
        else:
            return error_body("not_found")

    # Normalize menu items (Gemini sometimes returns dicts instead of strings)
    for restaurant in restaurants_raw:
        raw_menu = restaurant.get('menu') or []
        normalized = []
        for item in raw_menu:
            if isinstance(item, dict):
                name = str(item.get('name') or item.get('item') or '').strip()
                price = str(item.get('price') or '').strip()
                entry = f"{name} {price}".strip() if price else name
                if entry:
                    normalized.append(entry)
            elif item:
                normalized.append(str(item).strip())
        restaurant['menu'] = normalized

    needs_fallback = any(not r.get("location") for r in restaurants_raw)
    if needs_fallback and not location_tag and not hashtag_location and not frame_info:
        print("Fallback: analyzing video frames for location...")
        progress("frames")
        frames = extract_frames_from_video(request.url)
        if frames:
            frame_info = analyze_frames_with_gemini(frames)

    for restaurant in restaurants_raw:
        if not restaurant.get("location"):
            if location_tag:
                restaurant["location"] = location_tag
            elif frame_info.get("location"):
                restaurant["location"] = frame_info["location"]
            elif hashtag_location:
                restaurant["location"] = hashtag_location
        if not restaurant.get("name") and frame_info.get("name"):
            restaurant["name"] = frame_info["name"]
        if not restaurant.get("category") and frame_info.get("category"):
            restaurant["category"] = frame_info["category"]

    return {"success": True, "thumbnail_url": thumbnail_url, "restaurants_raw": restaurants_raw}


def _fill_place_id(name: str, coords: dict):
    """PlaceID가 없으면 이름+주소로 정확한 지점 검색"""
    if not coords.get("place_id") and coords.get("lat") and coords.get("lng"):
        pid = get_naver_place_id_by_search(
            name, coords["lat"], coords["lng"], address=coords.get("full_address"))
        if pid:
            coords["place_id"] = pid


def _match_place(restaurant: dict, user_lat: float | None, user_lng: float | None,
                 coords: dict | None = None) -> tuple[dict | None, dict]:
    """이름·위치로 실제 지점을 찾아 (좌표, 매칭 정보)를 준다. 이미 찾아 뒀으면 coords 로 넘긴다.
    찾으면 restaurant 의 이름·카테고리를 지도 기준으로 고친다."""
    query = {"name": restaurant.get("name"), "location": restaurant.get("location")}
    if coords is None:
        coords = get_coordinates(
            restaurant.get("location") or "",
            name=restaurant.get("name"),
            user_lat=user_lat,
            user_lng=user_lng,
        )
    if not coords:
        return None, {**_match_info("not_found"), "query": query}
    match = {**(coords.pop("match", None) or _match_info()), "query": query}
    if coords.get("name"):
        restaurant["name"] = coords["name"]
    if coords.get("category"):
        restaurant["category"] = coords["category"]
    _fill_place_id(restaurant.get("name") or "", coords)
    if match["candidates"]:  # 첫 후보가 바로 이 가게다
        match["candidates"][0]["place_id"] = coords.get("place_id")
    return coords, match


def _with_details(restaurant: dict, coords: dict | None, match: dict) -> dict:
    """별점과 대표메뉴를 채워 응답 항목 하나를 만든다."""
    if coords and coords.get("place_id"):
        coords.update(get_naver_place_rating(coords["place_id"]))
        # 네이버 대표메뉴 항상 우선 사용 (캡션 메뉴 덮어씀)
        naver_menu = get_naver_place_menu(coords["place_id"])
        if naver_menu:
            restaurant["menu"] = naver_menu
    print(f"  {restaurant.get('name')} → match={match['confidence']}, cat={restaurant.get('category')}, menu={len(restaurant.get('menu', []))}")
    return {"data": restaurant, "coordinates": coords, "match": match}


def _analyze_reel_inner(request: AnalysisRequest, progress=_no_progress) -> dict:
    # Only caption/frame extraction is shared. Branch selection is request-specific.
    extracted = _get_cache(request.url)
    if extracted is None:
        extracted = _extract_reel_restaurants(request, progress)
        if not extracted.get("success"):
            return extracted
        _set_cache(request.url, extracted)
    else:
        progress("fetch")
        progress("caption", found=len(extracted["restaurants_raw"]))
    thumbnail_url = extracted["thumbnail_url"]

    # 1) 지점 매칭: 좌표·place_id
    progress("match", found=len(extracted["restaurants_raw"]))
    matched = [(r, _match_place(r, request.user_lat, request.user_lng))
               for r in extracted["restaurants_raw"]]

    # 2) 상세: 별점·대표메뉴
    progress("details")
    restaurants = [_with_details(r, coords, match) for r, (coords, match) in matched]

    return {
        "success": True,
        "original_url": request.url,
        "thumbnail_url": thumbnail_url,
        "restaurants": restaurants,
    }


# ── 이름으로 가게 찾기 (릴스에서 못 찾았을 때 직접 입력) ──────────────────────────
class PlaceLookupRequest(BaseModel):
    name: str = Field(min_length=1, max_length=80)
    location: str | None = Field(default=None, max_length=80)
    user_lat: float | None = None
    user_lng: float | None = None


@app.post("/places/lookup")
def lookup_place(request: PlaceLookupRequest):
    name = request.name.strip()
    if not name:
        return error_body("place_not_found")
    location = (request.location or "").strip() or None
    lat, lng = request.user_lat, request.user_lng
    coords = None
    words = name.split()
    if not location and len(words) > 1:
        # "가나돈카츠 연남", "연남 가나돈카츠"처럼 동네를 붙여 적었을 수 있다. 통째로 안 나오면 끝이나 앞 단어를 지역으로 본다.
        # 어느 쪽이 동네인지 모르니 둘을 함께 넣은 검색부터 본다. 이름만으로 찾으면 "을지로 우래옥"이 아무 을지로 가게나 된다.
        area_last = (" ".join(words[:-1]), words[-1])
        area_first = (" ".join(words[1:]), words[0])
        for guess, only_with_area in (((name, None), False), (area_last, True), (area_first, True), (area_last, False)):
            coords = naver_local_search_best(*guess, lat, lng, only_with_area=only_with_area)
            if coords:
                name, location = guess
                break
    restaurant = {"name": name, "location": location, "menu": [], "category": None}
    coords, match = _match_place(restaurant, lat, lng, coords)
    if match["confidence"] == "none":
        return error_body("place_not_found")
    return {"success": True, "restaurants": [_with_details(restaurant, coords, match)]}


# ── 후보에서 고른 지점의 상세 ────────────────────────────────────────────────────
class PlaceDetailsRequest(BaseModel):
    """match.candidates 항목을 그대로 보낸다."""
    name: str = Field(min_length=1, max_length=80)
    full_address: str | None = Field(default=None, max_length=200)
    lat: float | None = Field(default=None, ge=-90, le=90)
    lng: float | None = Field(default=None, ge=-180, le=180)
    place_id: str | None = Field(default=None, pattern=r"^[0-9]{5,15}$")
    category: str | None = Field(default=None, max_length=40)


@app.post("/places/details")
def place_details(request: PlaceDetailsRequest):
    coords = {**request.model_dump(), "rating": None, "review_count": None}
    restaurant = {"name": request.name, "location": request.full_address,
                  "menu": [], "category": request.category}
    _fill_place_id(request.name, coords)
    match = {**_match_info(), "query": {"name": request.name, "location": None}}
    return {"success": True, "restaurants": [_with_details(restaurant, coords, match)]}


# ── 비동기 분석 작업 ──────────────────────────────────────────────────────────
# POST /analyze/jobs 는 job_id 를 바로 돌려주고, 분석은 백그라운드에서 돈다.
# 앱은 GET /analyze/jobs/{job_id} 를 poll_after_ms 간격으로 조회해 단계를 보여준다.
# 작업은 메모리에만 있다(서버 재시작 시 사라짐). 끝난 작업은 JOB_TTL 뒤 정리된다.
JOB_STAGES = (
    ("fetch", "릴스 불러오기"),
    ("caption", "캡션에서 가게 찾기"),
    ("frames", "영상 장면에서 간판 읽기"),
    ("match", "네이버 지도에서 위치 맞추기"),
    ("details", "메뉴·별점 정리"),
)
_STAGE_KEYS = [key for key, _ in JOB_STAGES]
JOB_TTL = timedelta(hours=1)
MAX_JOBS = 500
MAX_PENDING_JOBS = _env_int("MAX_PENDING_JOBS", 20)
JOB_POLL_MS = 1000

_jobs: dict[str, dict] = {}
_jobs_lock = threading.Lock()
_job_executor = ThreadPoolExecutor(max_workers=3, thread_name_prefix="analyze-job")


def _prune_jobs(now: float):
    """끝난 지 JOB_TTL 이 지난 작업을 지우고, 그래도 많으면 오래된 끝난 작업부터 지운다."""
    ttl = JOB_TTL.total_seconds()
    finished = [jid for jid, j in _jobs.items() if j["status"] in ("done", "failed")]
    for jid in finished:
        if now - _jobs[jid]["updated_at"] > ttl:
            del _jobs[jid]
    if len(_jobs) >= MAX_JOBS:
        for jid in sorted((j for j in finished if j in _jobs), key=lambda j: _jobs[j]["updated_at"]):
            del _jobs[jid]
            if len(_jobs) < MAX_JOBS:
                break


def _create_job() -> str | None:
    """새 작업을 등록한다. 대기·실행 중인 작업이 너무 많으면 None."""
    now = time.time()
    with _jobs_lock:
        _prune_jobs(now)
        pending = sum(1 for j in _jobs.values() if j["status"] in ("queued", "running"))
        if pending >= MAX_PENDING_JOBS or len(_jobs) >= MAX_JOBS:
            return None
        job_id = secrets.token_urlsafe(16)
        _jobs[job_id] = {
            "job_id": job_id,
            "status": "queued",
            "stage": None,
            "stages": {key: "pending" for key in _STAGE_KEYS},
            "found": None,
            "result": None,
            "error": None,
            "created_at": now,
            "updated_at": now,
        }
    return job_id


def _job_progress(job_id: str, stage: str, **info):
    """stage 를 진행 중으로 표시한다. 앞 단계 중 진행 중이던 것은 완료, 거치지 않은 것은 건너뜀."""
    with _jobs_lock:
        job = _jobs.get(job_id)
        if not job or stage not in job["stages"]:
            return
        stages = job["stages"]
        for key in _STAGE_KEYS[:_STAGE_KEYS.index(stage)]:
            if stages[key] == "active":
                stages[key] = "done"
            elif stages[key] == "pending":
                stages[key] = "skipped"
        if stages[stage] == "pending":
            stages[stage] = "active"
        job["status"] = "running"
        job["stage"] = stage
        if "found" in info:
            job["found"] = info["found"]
        job["updated_at"] = time.time()


def _job_finish(job_id: str, result: dict):
    with _jobs_lock:
        job = _jobs.get(job_id)
        if not job:
            return
        stages = job["stages"]
        ok = bool(result.get("success"))
        for key in _STAGE_KEYS:
            if stages[key] == "active":
                stages[key] = "done" if ok else "failed"
            elif stages[key] == "pending":
                stages[key] = "skipped"
        job["status"] = "done" if ok else "failed"
        job["stage"] = None
        if ok:
            job["result"] = result
            job["found"] = len(result.get("restaurants", []))
        else:
            job["error"] = result
        job["updated_at"] = time.time()


def _run_job(job_id: str, request: AnalysisRequest):
    # 동기 /analyze 와 같은 슬롯을 나눠 쓴다. 슬롯이 빌 때까지 queued 로 기다린다.
    _analyze_semaphore.acquire()
    try:
        result = _analyze_reel_inner(
            request, progress=lambda stage, **info: _job_progress(job_id, stage, **info))
    except Exception as e:
        print(f"Analyze job {job_id} crashed: {e!r}")
        result = error_body("internal_error")
    finally:
        _analyze_semaphore.release()
    _job_finish(job_id, result)


def _job_view(job: dict) -> dict:
    labels = dict(JOB_STAGES)
    finished = job["status"] in ("done", "failed")
    return {
        "success": True,
        "job_id": job["job_id"],
        "status": job["status"],
        "stage": job["stage"],
        "stages": [{"key": k, "label": labels[k], "state": job["stages"][k]} for k in _STAGE_KEYS],
        "found": job["found"],
        "result": deepcopy(job["result"]),
        "error": deepcopy(job["error"]),
        "poll_after_ms": None if finished else JOB_POLL_MS,
    }


@app.post("/analyze/jobs")
def create_analyze_job(request: AnalysisRequest):
    url = request.url.strip()
    if not _is_valid_instagram_url(url):
        return error_body("invalid_url")
    job_id = _create_job()
    if job_id is None:
        return error_body("server_busy")
    _job_executor.submit(_run_job, job_id, request.model_copy(update={"url": url}))
    with _jobs_lock:
        view = _job_view(_jobs[job_id])
    return JSONResponse(view, status_code=202)


@app.get("/analyze/jobs/{job_id}")
def get_analyze_job(job_id: str):
    with _jobs_lock:
        job = _jobs.get(job_id)
        view = _job_view(job) if job else None
    if view is None:
        return error_response("job_not_found", 404)
    return view


# ── 디버그 라우트 등록 (ENABLE_DEBUG_ROUTES=1 일 때만) ──────────────────────────
if ENABLE_DEBUG_ROUTES:
    app.post("/debug_search")(debug_search)
    app.get("/debug_menu/{place_id}")(debug_menu)


if __name__ == "__main__":
    port = int(os.environ.get("PORT", 8000))
    uvicorn.run(app, host="127.0.0.1", port=port)
