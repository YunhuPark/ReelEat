# ReelEat 🍽️

인스타그램 릴스 URL을 분석해 맛집 정보(위치, 메뉴, 리뷰)를 자동으로 추출하는 서비스입니다.

## 주요 기능

- 인스타그램 릴스 URL 입력 → 식당 이름, 위치, 메뉴 자동 추출
- 네이버 지도 연동으로 실제 메뉴 및 리뷰 요약 제공
- GPS 기반 가장 가까운 지점 매칭 (프랜차이즈 대응)
- 캡션 없는 릴스도 영상 프레임 분석으로 위치 추정

## 기술 스택

| 항목 | 내용 |
|------|------|
| Backend | FastAPI (Python) |
| AI 분석 | Google Gemini API |
| 영상 추출 | yt-dlp |
| 맛집 검색 | 네이버 지역 검색 API |
| 배포 | Railway |
| 앱 클라이언트 | Flutter (Android) |

## API 엔드포인트

### `POST /analyze`
릴스 URL 분석 후 식당 정보 반환

**Request**
```json
{
  "url": "https://www.instagram.com/reel/XXXXX/",
  "user_lat": 37.123,
  "user_lng": 127.456
}
```

**Response**
```json
{
  "success": true,
  "name": "태연반점",
  "category": "중식",
  "address": "경기 포천시 소흘읍 이동교리 406",
  "menu": ["짬짜면 13,000원", "볶짜면 15,000원"],
  "lat": 37.89,
  "lng": 127.12,
  "place_id": "12345678",
  "thumbnail_url": "https://..."
}
```

### `POST /review_summary`
네이버 블로그 리뷰 AI 요약

**Request**
```json
{ "place_id": "12345678", "name": "태연반점" }
```

### `GET /health`
서버 상태 확인. 쿠키 만료일 같은 상세 정보는 반환하지 않고 `ok` / `degraded` 만 노출합니다.

### 실패 응답과 에러 코드
실패하면 모든 엔드포인트가 같은 모양으로 응답합니다. 앱은 `code` 로 분기하고, `message` 는 사용자에게 그대로 보여줘도 되는 문구입니다. 쿠키 만료·API 키 오류 같은 운영자용 원인은 서버 로그에만 남기고 응답에는 싣지 않습니다.

```json
{ "success": false, "code": "ai_unavailable", "message": "AI 분석 서버가 잠시 바빠요. 잠시 후 다시 시도해주세요.", "retryable": true, "retry_after": 60 }
```

| code | HTTP | retryable | retry_after | 언제 |
|------|------|-----------|-------------|------|
| `invalid_request` | 422 | 아니오 | – | 요청 본문 형식 오류 |
| `unauthorized` | 401 | 아니오 | – | `X-API-Token` 누락·불일치 |
| `rate_limited` | 429 | 예 | 60 | IP·전체 호출 한도 초과 (`Retry-After` 헤더 포함) |
| `invalid_url` | 200 | 아니오 | – | 인스타그램 reel/p/tv 링크가 아님 |
| `server_busy` | 200 | 예 | 15 | 동시 분석 슬롯이 모두 사용 중 |
| `source_unavailable` | 200 | 예 | – | 릴스를 불러오지 못함 (대개 Instagram 쿠키 만료) |
| `not_found` | 200 | 아니오 | – | 캡션·영상 장면 모두에서 가게를 못 찾음 |
| `reviews_not_found` | 200 | 아니오 | – | 리뷰 요약에 쓸 후기가 없음 |
| `ai_unavailable` | 200 | 예 | 30–60 | Gemini 과부하·연결 실패 |
| `service_unavailable` | 200 | 아니오 | – | Gemini 키 누락·거부 등 서버 설정 문제 |
| `internal_error` | 500 | 예 | – | 처리하지 못한 예외 |

`success: false` 응답이 HTTP 200으로 오는 것은 기존 앱과의 호환을 위해서입니다. 문구는 `main.py` 의 `ERROR_CODES` 한 곳에서 관리합니다.

### 인증·레이트리밋
`/analyze`, `/review_summary` 는 IP당 분당 20회, 서버 전체 분당 120회로 제한됩니다(429 + `Retry-After`).
`API_TOKEN` 을 설정하면 두 엔드포인트와 `/debug_*` 는 `X-API-Token` 헤더가 필요합니다.
디버그 라우트(`/debug_search`, `/debug_menu/{place_id}`)는 `ENABLE_DEBUG_ROUTES=1` 일 때만 등록됩니다.

## 환경 변수

Railway Variables 탭에서 설정:

| 키 | 설명 |
|----|------|
| `GEMINI_API_KEY` | Google Gemini API 키 |
| `NAVER_CLIENT_ID` | 네이버 검색 API Client ID |
| `NAVER_CLIENT_SECRET` | 네이버 검색 API Secret |
| `INSTAGRAM_COOKIES_B64` | Instagram 쿠키 (Base64 인코딩) |
| `API_TOKEN` | (선택) 앱 전용 호출 토큰. 설정 시 `X-API-Token` 헤더 검증 |
| `ENABLE_DEBUG_ROUTES` | (선택) `1` 일 때만 디버그 라우트 등록 |
| `RATE_LIMIT_PER_MINUTE` | (선택) IP당 분당 호출 수 (기본 20) |
| `RATE_LIMIT_GLOBAL_PER_MINUTE` | (선택) 전체 분당 호출 수 (기본 120) |

### 쿠키 갱신 방법 (주기적으로 필요)

Instagram 쿠키는 수개월 주기로 만료됩니다. 만료 시 아래 절차로 갱신하세요.

1. Chrome에서 Instagram 로그인 후 완전히 종료
2. 아래 명령어로 쿠키 추출 및 Base64 인코딩:
```powershell
yt-dlp --cookies-from-browser chrome --cookies cookies.txt "https://www.instagram.com/reel/any/"
$b64 = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes("cookies.txt"))
Write-Output $b64
```
3. 출력된 값을 Railway → Variables → `INSTAGRAM_COOKIES_B64` 에 업데이트

## 로컬 실행

```bash
pip install -r requirements.txt
# .env 파일에 환경변수 설정 후
uvicorn main:app --reload
```
