# ReelEat

인스타그램 릴스에서 본 맛집을 **공유 한 번으로** 저장하는 안드로이드 앱입니다.
릴스의 글과 영상 장면에서 가게를 찾고, 네이버 지도에서 위치·메뉴·별점을 붙여 줍니다.

<p>
<img src="store/screenshots/2-analyzing.png" width="180" alt="릴스를 분석하는 화면">
<img src="store/screenshots/3-results.png" width="180" alt="릴스에서 찾은 가게 목록">
<img src="store/screenshots/4-confirm.png" width="180" alt="지점이 여러 곳일 때 고르는 화면">
<img src="store/screenshots/5-home.png" width="180" alt="저장한 맛집이 보이는 홈">
</p>

*화면 속 가게는 모두 지어낸 예시입니다.*

## 할 수 있는 것

- 인스타그램에서 **공유 → ReelEat** 을 누르면 바로 분석 (링크 붙여넣기도 가능)
- 릴스 하나에 가게가 여러 곳이면 모두 찾아서 골라 저장
- 글에 가게 이름이 없으면 영상 장면의 간판·자막을 읽음
- 같은 이름의 지점이 여러 곳이면 릴스에 나온 지역을 먼저 보고, 애매하면 직접 고르게 함
- 메뉴와 가격, 대표 메뉴, 별점, 전화번호까지 한 화면에
- 저장한 곳을 사진으로 모아 보기. 종류·리스트·가봤어요로 거르고, 가까운 순으로 보기
- 회원 가입 없음. 저장한 가게는 휴대폰에만 있음

## 상태

| | |
|---|---|
| 서버 | Google Cloud Run (서울) 에서 운영 중 |
| 앱 | Google Play 등록 준비 중 |
| 다음 | 지도 화면, 리뷰 요약 화면 |

## 구조

```
인스타그램 ─공유→ 앱 (Flutter) ─→ 서버 (FastAPI) ─→ yt-dlp      릴스의 글·영상
                                               ├→ Gemini      가게 이름 읽기
                                               └→ 네이버 지역 검색  위치·지점 맞추기
```

| 폴더 | 내용 |
|---|---|
| `app/` | 안드로이드 앱 |
| `main.py`, `tests/` | 서버와 테스트 |
| `deploy/` | 배포·빌드 스크립트 |
| `store/` | Play 스토어 등록용 문구와 이미지 |
| [`docs/API.md`](docs/API.md) | 서버 API, 에러 코드 |

## 로컬 실행

**앱** (Flutter 3.50.2)

```bash
cd app
flutter pub get
flutter run -d chrome --dart-define=DEMO=true                  # 서버 없이 예시 데이터로 화면만 보기
flutter run --dart-define=API_BASE_URL=https://내-서버-주소      # 안드로이드 기기에서
flutter test
```

| `--dart-define` | 설명 |
|----|------|
| `API_BASE_URL` | 서버 주소. 기본값 `http://10.0.2.2:8000` (안드로이드 에뮬레이터에서 본 내 PC) |
| `API_TOKEN` | 서버에 `API_TOKEN` 을 설정했을 때만 |
| `DEMO` | `true` 면 서버를 부르지 않고 지어낸 가게로 동작 |

- http 주소는 디버그 빌드에서만 붙습니다. 릴리스 빌드는 https 가 필요합니다.
- 서버에 CORS 설정이 없어 웹에서는 `DEMO` 로만 볼 수 있습니다.
- Windows 에서는 `C:\dev\ReelEat` 처럼 짧은 경로에 두세요. 경로가 길면 260자 제한에 걸려 빌드가 실패합니다.

**서버** (Python, ffmpeg)

```bash
pip install -r requirements.txt
uvicorn main:app --reload       # 아래 환경 변수를 먼저 설정
pip install pytest httpx && python -m pytest -q
```

## 환경 변수

로컬에서는 `.env`, 배포에서는 아래 [배포](#배포) 스크립트로 넣습니다. (키를 저장소에 커밋하지 마세요)

| 키 | 설명 |
|----|------|
| `GEMINI_API_KEY` | Google Gemini API 키. 없으면 `GEMINI_VERTEX_PROJECT` 를 씁니다 |
| `GEMINI_VERTEX_PROJECT` | Google Cloud 프로젝트 ID. 키 없이 실행 계정의 권한으로 Gemini 를 부릅니다 |
| `GEMINI_MODELS` | (선택) 쉼표로 나눈 모델 이름. 앞에서부터 시도합니다. 모델이 없어지면(404) 여기서 바꿉니다 |
| `NAVER_CLIENT_ID` | 네이버 검색 API Client ID |
| `NAVER_CLIENT_SECRET` | 네이버 검색 API Secret |
| `INSTAGRAM_COOKIES_B64` | (선택) Instagram 쿠키 (Base64 인코딩). 없으면 로그인 없이 열리는 공개 릴스만 분석합니다 |
| `MENU_PHOTOS` | (선택) `on` 으로 두면 네이버 메뉴 사진을 응답에 넣음. 사진의 권리가 가게나 네이버에 있어 기본은 뺌 |
| `API_TOKEN` | (선택) 앱 전용 호출 토큰. 설정 시 `X-API-Token` 헤더 검증 |
| `ENABLE_DEBUG_ROUTES` | (선택) `1` 일 때만 디버그 라우트 등록 |
| `RATE_LIMIT_PER_MINUTE` | (선택) IP당 분당 호출 수 (기본 20) |
| `RATE_LIMIT_GLOBAL_PER_MINUTE` | (선택) 전체 분당 호출 수 (기본 120) |
| `MAX_PENDING_JOBS` | (선택) 대기·실행 중 분석 작업 최대 수 (기본 20) |

### Instagram 쿠키 (선택)

공개 릴스는 쿠키 없이도 열립니다. 로그인해야 보이는 릴스까지 분석하려면 넣고, 몇 달 뒤 만료되면 다시 넣습니다.

1. Chrome에서 Instagram 로그인 후 완전히 종료
2. 아래 명령어로 쿠키 추출:
```powershell
yt-dlp --cookies-from-browser chrome --cookies cookies.txt "https://www.instagram.com/reel/any/"
```
3. `deploy\set-secrets.ps1` 을 다시 실행해 마지막 칸에 `cookies.txt` 경로를 넣고, `deploy\deploy.ps1` 로 다시 배포

## 배포

`gcloud` 로그인과 결제가 연결된 프로젝트가 필요합니다.

```powershell
powershell -ExecutionPolicy Bypass -File deploy\set-secrets.ps1 -Project <프로젝트 ID>  # 키를 Secret Manager 에
powershell -ExecutionPolicy Bypass -File deploy\deploy.ps1 -Project <프로젝트 ID>       # 서버를 Cloud Run 에
powershell -ExecutionPolicy Bypass -File deploy\build-app.ps1 -Project <프로젝트 ID>    # 스토어용 AAB 와 시험용 APK
```

- 작업 상태·캐시·호출 제한이 메모리에 있어 인스턴스를 1개로 고정합니다(`--max-instances 1`). 안 쓰면 꺼지고, 그때 진행 중이던 작업도 사라집니다.
- 분석이 응답을 보낸 뒤에도 돌기 때문에 CPU 를 계속 씁니다(`--no-cpu-throttling`).
- AAB 와 APK 에는 앱 토큰이 들어 있어 공개 CI 가 아니라 비공개 버킷에 만듭니다. 앱을 뜯으면 꺼낼 수 있는 값이라, 비용은 서버의 호출 제한으로 막습니다.
- 스토어에 올리는 순서는 [`store/README.md`](store/README.md) 에 있습니다.

<details>
<summary>프로젝트에 처음 한 번 필요한 준비</summary>

- API 켜기: `run cloudbuild artifactregistry secretmanager iam aiplatform`
- 서비스 계정: `reeleat-run`(Secret Manager 접근자, Vertex AI 사용자), `reeleat-build`(Cloud Run 빌더)
- Secret Manager: `api-token`(무작위 앱 토큰), `upload-keystore-b64`·`upload-keystore-password`(스토어 업로드 키, 별칭 `upload`). `reeleat-build` 가 세 값을 읽을 수 있어야 합니다.
- 비공개 버킷 `<프로젝트 ID>-apk`: `reeleat-build` 에 저장소 객체 관리자 권한

</details>

## 라이선스

[MIT](LICENSE)
