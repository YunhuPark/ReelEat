# ReelEat 서버 API

## `POST /analyze`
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
  "restaurants": [
    {
      "data": { "name": "가나돈카츠 연남점", "location": "연남동", "menu": ["로스카츠 12,000원"], "category": "일식",
                "menu_items": [{ "name": "로스카츠", "price": "12,000원", "note": "두툼한 등심", "image": "https://…",
                                 "signature": true, "sizes": [] }] },
      "coordinates": { "name": "가나돈카츠 연남점", "full_address": "서울특별시 마포구 …", "lat": 37.56, "lng": 126.92,
                       "place_id": "12345678", "rating": 4.5, "review_count": 812, "phone": "02-000-0000" },
      "match": { "confidence": "high", "reason": null, "candidates": [] }
    }
  ]
}
```

## 매칭 정보 (`restaurants[].match`)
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

## `POST /analyze/jobs` · `GET /analyze/jobs/{job_id}` (비동기 분석)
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

## `POST /review_summary`
네이버 블로그 리뷰 AI 요약

**Request**
```json
{ "place_id": "12345678", "name": "태연반점" }
```

## `POST /places/lookup`
릴스에서 가게를 못 찾았을 때 사용자가 적은 이름으로 네이버 지도에서 찾습니다. AI 는 쓰지 않습니다.

**Request**
```json
{ "name": "태연반점 포천", "location": null, "user_lat": 37.123, "user_lng": 127.456 }
```

응답의 `restaurants` 항목은 분석 결과와 같은 모양이고, 없으면 `place_not_found` 입니다.
`"가나돈카츠 연남"`, `"연남 가나돈카츠"` 처럼 동네를 붙여 적어 통째로 안 나오면, 끝이나 앞 단어를 지역으로 보고 다시 찾습니다.

## `POST /places/details`
사용자가 고른 후보의 메뉴·별점을 채웁니다. `match.candidates` 항목을 그대로 보내면 됩니다. 응답은 `/places/lookup` 과 같은 모양입니다.

## `GET /privacy`
개인정보처리방침 페이지. 토큰 없이 열립니다. 서버가 다루는 정보가 바뀌면 `main.py` 의 `PRIVACY_HTML` 도 고칩니다.

## `GET /health`
서버 상태 확인. 쿠키 만료일 같은 상세 정보는 반환하지 않고 `ok` / `degraded` 만 노출합니다.

## 실패 응답과 에러 코드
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

## 인증·레이트리밋
`/analyze`, `POST /analyze/jobs`, `/places/lookup`, `/places/details`, `/review_summary` 는 기본값으로 IP당 분당 20회, 서버 전체 분당 120회로 제한됩니다(429 + `Retry-After`).
`API_TOKEN` 을 설정하면 이 엔드포인트들과 `GET /analyze/jobs/{job_id}`, `/debug_*` 는 `X-API-Token` 헤더가 필요합니다.
디버그 라우트(`/debug_search`, `/debug_menu/{place_id}`)는 `ENABLE_DEBUG_ROUTES=1` 일 때만 등록됩니다.
