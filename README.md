# ReelEat 🍽️

인스타그램 릴스 URL을 분석해 맛집 정보(위치, 메뉴, 리뷰)를 자동으로 추출하는 서비스입니다.

## 주요 기능

- 인스타그램 릴스 URL 입력 → 식당 이름, 위치, 메뉴 자동 추출
- 네이버 지도 연동으로 실제 메뉴 및 리뷰 요약 제공
- 릴스에 나온 지역 → 내 위치 순으로 지점 매칭, 애매하면 후보를 주고 확인 (프랜차이즈 대응)
- 캡션 없는 릴스도 영상 프레임 분석으로 위치 추정

## 기술 스택

| 항목 | 내용 |
|------|------|
| Backend | FastAPI (Python) |
| AI 분석 | Google Gemini API |
| 영상 추출 | yt-dlp |
| 맛집 검색 | 네이버 지역 검색 API |
| 배포 | Google Cloud Run (서울) |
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

#### 매칭 정보 (`restaurants[].match`)
찾은 가게를 얼마나 믿을 수 있는지와 다른 후보를 함께 돌려줍니다. 분석·작업·`/places/lookup` 응답이 모두 같습니다.

```json
"match": {
  "confidence": "low",
  "reason": "branches",
  "query": { "name": "가나돈카츠", "location": "마포구" },
  "candidates": [
    { "name": "가나돈카츠 연남점", "full_address": "서울특별시 마포구 …", "lat": 37.56, "lng": 126.92,
      "place_id": "12345678", "category": "일식", "location_match": true }
  ]
}
```

| confidence | reason | 뜻 | 앱 |
|----|----|----|----|
| `high` | `null` | 한 곳으로 좁혀짐 | 미리 선택 |
| `low` | `branches` | 같은 이름이 여러 곳인데 지역으로 가려지지 않음 | 사용자에게 확인 |
| `low` | `similar_name` | 이름이 조금 다른 가게 | 사용자에게 확인 |
| `low` | `other_area` | 릴스에 나온 지역이 아닌 곳에서 찾음 | 사용자에게 확인 |
| `none` | `area_only` | 가게는 못 찾음. `coordinates` 는 동네 위치일 뿐 | 위치 모름으로 표시 |
| `none` | `not_found` | 지도에 없음 | 위치 모름으로 표시 |

- `candidates` 는 그럴듯한 순서로 최대 5곳이고, 첫 번째가 `coordinates` 의 가게입니다. 네이버 지역 검색에서 나온 경우에만 있습니다.
- 지역이 "전국"처럼 적힌 릴스는 내 위치에서 가장 가까운 지점을 `high` 로 고릅니다.

### `POST /analyze/jobs` · `GET /analyze/jobs/{job_id}` (비동기 분석)
`/analyze` 는 끝날 때까지 응답이 없습니다. 진행 상황을 보여주려면 작업으로 돌립니다.

1. `POST /analyze/jobs` — 본문은 `/analyze` 와 같고, 바로 **202** 와 `job_id` 를 돌려줍니다.
2. `GET /analyze/jobs/{job_id}` — `poll_after_ms` 간격(기본 1000ms)으로 조회합니다. `poll_after_ms` 가 `null` 이면 끝난 것입니다.

```json
{
  "success": true,
  "job_id": "Qm9x…",
  "status": "running",
  "stage": "match",
  "stages": [
    { "key": "fetch",   "label": "릴스 불러오기",            "state": "done" },
    { "key": "caption", "label": "캡션에서 가게 찾기",        "state": "done" },
    { "key": "frames",  "label": "영상 장면에서 간판 읽기",   "state": "skipped" },
    { "key": "match",   "label": "네이버 지도에서 위치 맞추기", "state": "active" },
    { "key": "details", "label": "메뉴·별점 정리",           "state": "pending" }
  ],
  "found": 3,
  "result": null,
  "error": null,
  "poll_after_ms": 1000
}
```

- `status`: `queued` → `running` → `done` 또는 `failed`
- `state`: `pending` · `active` · `done` · `skipped` · `failed`. `frames` 는 캡션에서 가게를 못 찾았거나 위치가 비었을 때만 거칩니다.
- `done` 이면 `result` 에 `/analyze` 성공 응답과 같은 본문이, `failed` 면 `error` 에 표준 실패 응답(아래 표)이 들어갑니다.
- 작업은 서버 메모리에만 있어 재시작하면 사라집니다(`job_not_found`). 끝난 작업은 1시간 뒤 정리됩니다.
- 동기 `/analyze` 와 분석 슬롯 3개를 나눠 씁니다. 대기·실행 중인 작업이 `MAX_PENDING_JOBS`(기본 20)개를 넘으면 `server_busy`.
- 작업 생성은 `/analyze` 와 같은 레이트리밋을 받고, 조회는 토큰만 확인합니다(폴링이 한도를 넘지 않게).

### `POST /review_summary`
네이버 블로그 리뷰 AI 요약

**Request**
```json
{ "place_id": "12345678", "name": "태연반점" }
```

### `POST /places/lookup`
릴스에서 가게를 못 찾았을 때 사용자가 적은 이름으로 네이버 지도에서 찾습니다. AI 는 쓰지 않습니다.

**Request**
```json
{ "name": "태연반점 포천", "location": null, "user_lat": 37.123, "user_lng": 127.456 }
```

응답의 `restaurants` 항목은 분석 결과와 같은 모양이고, 없으면 `place_not_found` 입니다.
`"가나돈카츠 연남"` 처럼 동네를 붙여 적어 통째로 안 나오면, 끝 단어를 지역으로 보고 다시 찾습니다.

### `POST /places/details`
사용자가 고른 후보의 메뉴·별점을 채웁니다. `match.candidates` 항목을 그대로 보내면 됩니다. 응답은 `/places/lookup` 과 같은 모양입니다.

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
| `place_not_found` | 200 | 아니오 | – | 직접 적은 이름으로도 가게를 못 찾음 |
| `reviews_not_found` | 200 | 아니오 | – | 리뷰 요약에 쓸 후기가 없음 |
| `ai_unavailable` | 200 | 예 | 30–60 | Gemini 과부하·연결 실패 |
| `service_unavailable` | 200 | 아니오 | – | Gemini 키 누락·거부 등 서버 설정 문제 |
| `job_not_found` | 404 | 아니오 | – | 없는 작업 id, 만료됐거나 서버 재시작으로 사라짐 |
| `internal_error` | 500 | 예 | – | 처리하지 못한 예외 |

`success: false` 응답이 HTTP 200으로 오는 것은 기존 앱과의 호환을 위해서입니다. 문구는 `main.py` 의 `ERROR_CODES` 한 곳에서 관리합니다.

### 인증·레이트리밋
`/analyze`, `POST /analyze/jobs`, `/places/lookup`, `/places/details`, `/review_summary` 는 IP당 분당 20회, 서버 전체 분당 120회로 제한됩니다(429 + `Retry-After`).
`API_TOKEN` 을 설정하면 이 엔드포인트들과 `GET /analyze/jobs/{job_id}`, `/debug_*` 는 `X-API-Token` 헤더가 필요합니다.
디버그 라우트(`/debug_search`, `/debug_menu/{place_id}`)는 `ENABLE_DEBUG_ROUTES=1` 일 때만 등록됩니다.

## 환경 변수

로컬에서는 `.env`, 배포에서는 아래 [배포](#배포-google-cloud-run) 스크립트로 넣습니다.

| 키 | 설명 |
|----|------|
| `GEMINI_API_KEY` | Google Gemini API 키. 없으면 `GEMINI_VERTEX_PROJECT` 를 씁니다 |
| `GEMINI_VERTEX_PROJECT` | Google Cloud 프로젝트 ID. 키 없이 실행 계정의 권한으로 Gemini 를 부릅니다 |
| `GEMINI_MODELS` | (선택) 쉼표로 나눈 모델 이름. 앞에서부터 시도합니다. 모델이 없어지면(404) 여기서 바꿉니다 |
| `NAVER_CLIENT_ID` | 네이버 검색 API Client ID |
| `NAVER_CLIENT_SECRET` | 네이버 검색 API Secret |
| `INSTAGRAM_COOKIES_B64` | (선택) Instagram 쿠키 (Base64 인코딩). 없으면 로그인 없이 열리는 공개 릴스만 분석합니다 |
| `API_TOKEN` | (선택) 앱 전용 호출 토큰. 설정 시 `X-API-Token` 헤더 검증 |
| `ENABLE_DEBUG_ROUTES` | (선택) `1` 일 때만 디버그 라우트 등록 |
| `RATE_LIMIT_PER_MINUTE` | (선택) IP당 분당 호출 수 (기본 20) |
| `RATE_LIMIT_GLOBAL_PER_MINUTE` | (선택) 전체 분당 호출 수 (기본 120) |
| `MAX_PENDING_JOBS` | (선택) 대기·실행 중 분석 작업 최대 수 (기본 20) |

### 쿠키 갱신 방법 (주기적으로 필요)

Instagram 쿠키는 수개월 주기로 만료됩니다. 만료 시 아래 절차로 갱신하세요.

1. Chrome에서 Instagram 로그인 후 완전히 종료
2. 아래 명령어로 쿠키 추출:
```powershell
yt-dlp --cookies-from-browser chrome --cookies cookies.txt "https://www.instagram.com/reel/any/"
```
3. `deploy\set-secrets.ps1` 을 다시 실행해 마지막 칸에 `cookies.txt` 경로를 넣고, `deploy\deploy.ps1` 로 다시 배포

## 로컬 실행

```bash
pip install -r requirements.txt
# .env 파일에 환경변수 설정 후
uvicorn main:app --reload
```

## 배포 (Google Cloud Run)

`gcloud` 로그인과 결제가 연결된 프로젝트가 필요합니다.

```powershell
powershell -ExecutionPolicy Bypass -File deploy\set-secrets.ps1 -Project <프로젝트 ID>  # 키를 Secret Manager 에
powershell -ExecutionPolicy Bypass -File deploy\deploy.ps1 -Project <프로젝트 ID>       # 서버 배포
powershell -ExecutionPolicy Bypass -File deploy\build-apk.ps1 -Project <프로젝트 ID>    # 폰에 설치할 APK
```

- 작업 상태·캐시·호출 제한이 메모리에 있어 인스턴스를 1개로 고정합니다(`--max-instances 1`). 안 쓰면 꺼지고, 그때 진행 중이던 작업도 사라집니다.
- 분석이 응답을 보낸 뒤에도 돌기 때문에 CPU 를 계속 씁니다(`--no-cpu-throttling`).
- 처음 한 번 필요한 준비: API `run cloudbuild artifactregistry secretmanager iam aiplatform` 켜기, 서비스 계정 `reeleat-run`(Secret Manager 접근자, Vertex AI 사용자)과 `reeleat-build`(Cloud Run 빌더), 비밀 `api-token`(무작위 앱 토큰)과 `apk-debug-keystore-b64`(APK 서명 키), 비공개 버킷 `<프로젝트 ID>-apk`.
- APK 에는 앱 토큰이 들어 있으니 공개된 곳에 올리지 마세요.

## 앱 (`app/`)

인스타그램에서 공유 → ReelEat 을 고르면 분석하고, 찾은 가게를 골라 기기에 저장하는 Flutter 앱입니다.

```bash
cd app
flutter pub get
flutter run --dart-define=API_BASE_URL=https://내-서버-주소
flutter run -d chrome --dart-define=DEMO=true   # 서버 없이 예시 데이터로 화면만 보기
flutter test
```

| `--dart-define` | 설명 |
|----|------|
| `API_BASE_URL` | 백엔드 주소. 기본값 `http://10.0.2.2:8000` (안드로이드 에뮬레이터에서 본 내 PC) |
| `API_TOKEN` | 서버에 `API_TOKEN` 을 설정했을 때만 |
| `DEMO` | `true` 면 서버를 부르지 않고 지어낸 가게로 동작 |

- http 주소는 디버그 빌드에서만 붙습니다. 릴리스 빌드는 https 가 필요합니다.
- 서버에 CORS 설정이 없어 웹에서는 `DEMO` 로만 볼 수 있습니다.
- Windows 에서는 `C:\dev\ReelEat` 처럼 짧은 경로에 두세요. 경로가 길면 260자 제한에 걸려 빌드가 실패합니다.
- 안드로이드 디버그 APK 는 CI 의 `app` 작업이 만들어 실행 결과에 첨부합니다.

