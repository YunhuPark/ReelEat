import importlib
import json
import re
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import pytest

from fastapi.testclient import TestClient

with patch.dict("os.environ", {"GEMINI_API_KEY": "", "INSTAGRAM_COOKIES_B64": ""}):
    main = importlib.import_module("main")


def _client():
    return TestClient(main.app)


def test_debug_routes_disabled_by_default():
    paths = {getattr(route, "path", "") for route in main.app.routes}
    assert "/debug_search" not in paths
    response = _client().post("/debug_search", json={"name": "x"})
    assert response.status_code == 404


def test_health_does_not_expose_cookie_details(monkeypatch):
    monkeypatch.setattr(main, "_check_cookie_status", lambda: {
        "status": "expired", "days_left": -12})
    body = _client().get("/health").json()
    assert body["instagram_cookies"] == "degraded"
    assert body["status"] == "degraded"
    assert "expires_at" not in body and "days_left" not in str(body)


def test_api_token_required_when_configured(monkeypatch):
    monkeypatch.setattr(main, "API_TOKEN", "test-token")
    client = _client()
    body = {"url": "https://www.instagram.com/reel/abc/"}
    assert client.post("/analyze", json=body).status_code == 401
    assert client.post(
        "/analyze", json=body, headers={"X-API-Token": "wrong"}).status_code == 401
    assert client.post(
        "/places/lookup", json={"name": "x"}).status_code == 401


def test_rate_limit_per_ip(monkeypatch):
    monkeypatch.setattr(main, "API_TOKEN", "")
    monkeypatch.setattr(main, "RATE_LIMIT_PER_MINUTE", 2)
    monkeypatch.setattr(main, "RATE_LIMIT_GLOBAL_PER_MINUTE", 1000)
    monkeypatch.setattr(main, "get_reel_info", lambda url: (None, None, None))
    main._rate_buckets.clear()
    client = _client()
    body = {"url": "https://www.instagram.com/reel/abc/"}
    statuses = [client.post("/analyze", json=body).status_code for _ in range(4)]
    assert statuses[:2] == [200, 200]
    assert statuses[2:] == [429, 429]
    main._rate_buckets.clear()


def test_location_is_blurred_and_never_logged(monkeypatch, capsys):
    """/privacy 에 적은 약속: 도시를 찾을 때는 뭉갠 위치만 보내고, 좌표는 기록하지 않는다."""
    sent = {}

    def fail(url, params, **kwargs):
        sent.update(params)
        raise RuntimeError(f"timeout for {url}?lat={params['lat']}")

    monkeypatch.setattr(main.requests, "get", fail)
    assert main.get_city_from_gps(37.55634, 126.92361) is None
    assert (sent["lat"], sent["lon"]) == (37.56, 126.92)
    assert "37.5" not in capsys.readouterr().out


def test_privacy_page_is_public(monkeypatch):
    monkeypatch.setattr(main, "API_TOKEN", "secret")
    response = TestClient(main.app).get("/privacy")
    assert response.status_code == 200
    assert "개인정보처리방침" in response.text


def test_naver_is_only_asked_through_the_official_api():
    """네이버 지도·플레이스·검색 페이지를 읽지 않는다. (store/README.md 의 출시 조건)"""
    source = Path(main.__file__).read_text(encoding="utf-8")
    assert set(re.findall(r"https?://([\w.-]*(?:naver|pstatic)[\w.-]*)", source)) == {"openapi.naver.com"}


@pytest.mark.parametrize("naver", ["finds", "refuses", "breaks"])
@pytest.mark.parametrize("in_caption", [True, False])
def test_place_details_are_never_logged(monkeypatch, capsys, naver, in_caption):
    """/privacy 에 적은 약속: 가게 이름·지역·업종은 서버 기록에 남기지 않는다."""
    shop = {"name": "비밀식당", "location": "비밀동", "menu": ["비밀국수"], "category": "비밀업종"}
    answers = [{"restaurants": [shop] if in_caption else []}, shop]
    monkeypatch.setattr(main, "client", SimpleNamespace(models=SimpleNamespace(
        generate_content=lambda **kw: SimpleNamespace(text=json.dumps(answers.pop(0), ensure_ascii=False)))))
    monkeypatch.setattr(main, "extract_frames_from_video", lambda url: [b"frame"])

    class FakeYoutube:
        def __init__(self, opts): pass
        def __enter__(self): return self
        def __exit__(self, *args): return False
        def extract_info(self, url, download):
            return {"title": "비밀식당", "description": "비밀식당 #비밀동맛집", "location": "비밀동", "thumbnail": None}

    def fake_get(url, params, **kwargs):
        if naver == "breaks" or "nominatim" in url:
            raise RuntimeError(f"timeout for {url}?query={params.get('query') or params.get('q')}")
        items = [{"title": "비밀식당", "category": "음식점>비밀업종", "roadAddress": "서울 비밀동 1",
                  "mapx": "1269236100", "mapy": "375563400"}]
        return SimpleNamespace(status_code=200 if naver == "finds" else 500, json=lambda: {"items": items}, text="x")

    monkeypatch.setattr(main.yt_dlp, "YoutubeDL", FakeYoutube)
    monkeypatch.setattr(main.requests, "get", fake_get)
    monkeypatch.setattr(main, "NAVER_SEARCH_CLIENT_ID", "id")
    monkeypatch.setattr(main, "NAVER_SEARCH_CLIENT_SECRET", "secret")
    monkeypatch.setattr(main, "_analyze_cache", {})

    result = main._analyze_reel_inner(main.AnalysisRequest(url="https://www.instagram.com/reel/abc/"))
    assert result["restaurants"][0]["data"]["name"] == "비밀식당"
    assert (result["restaurants"][0]["coordinates"] is not None) == (naver == "finds")
    main.lookup_place(main.PlaceLookupRequest(name="비밀식당 비밀동"))

    logged = capsys.readouterr().out
    assert "Naver" in logged and "Gemini" in logged
    assert "비밀" not in logged and "%EB%B9%84" not in logged
