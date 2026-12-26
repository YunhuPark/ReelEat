import importlib
import threading
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

with patch.dict("os.environ", {"GEMINI_API_KEY": "", "INSTAGRAM_COOKIES_B64": ""}):
    main = importlib.import_module("main")

REEL = "https://www.instagram.com/reel/abc123/"
KEYS = {"success", "code", "message", "retryable", "retry_after"}


@pytest.fixture(autouse=True)
def _isolate(monkeypatch):
    monkeypatch.setattr(main, "API_TOKEN", "")
    monkeypatch.setattr(main, "RATE_LIMIT_PER_MINUTE", 1000)
    monkeypatch.setattr(main, "RATE_LIMIT_GLOBAL_PER_MINUTE", 1000)
    main._rate_buckets.clear()
    main._analyze_cache.clear()
    yield
    main._rate_buckets.clear()
    main._analyze_cache.clear()


def _client(**kwargs):
    return TestClient(main.app, **kwargs)


def _assert_error(body, code):
    assert set(body) == KEYS
    assert body["success"] is False
    assert body["code"] == code
    assert body["message"] == main.ERROR_CODES[code][0]


def test_every_code_has_user_message_and_shape():
    for code in main.ERROR_CODES:
        body = main.error_body(code)
        _assert_error(body, code)
        assert body["message"]


def test_unknown_code_becomes_internal_error():
    _assert_error(main.error_body("something_new"), "internal_error")


def test_invalid_url():
    body = _client().post("/analyze", json={"url": "https://example.com/x"}).json()
    _assert_error(body, "invalid_url")
    assert body["retryable"] is False


def test_reel_fetch_failure_hides_operator_details(monkeypatch):
    monkeypatch.setattr(main, "get_reel_info", lambda url: (None, None, None))
    body = _client().post("/analyze", json={"url": REEL}).json()
    _assert_error(body, "source_unavailable")
    assert "cookie" not in body["message"].lower()
    assert "쿠키" not in body["message"]


def test_no_restaurant_is_not_found(monkeypatch):
    monkeypatch.setattr(main, "get_reel_info", lambda url: ("오늘 점심", None, None))
    monkeypatch.setattr(main, "analyze_text_with_gemini", lambda *a, **k: {"restaurants": []})
    monkeypatch.setattr(main, "extract_frames_from_video", lambda url: [])
    body = _client().post("/analyze", json={"url": REEL}).json()
    _assert_error(body, "not_found")


def test_ai_overload_keeps_retry_after(monkeypatch):
    monkeypatch.setattr(main, "get_reel_info", lambda url: ("캡션", None, None))
    monkeypatch.setattr(main, "analyze_text_with_gemini",
                        lambda *a, **k: {"error": "ai_unavailable", "retry_after": 60})
    body = _client().post("/analyze", json={"url": REEL}).json()
    _assert_error(body, "ai_unavailable")
    assert body["retryable"] is True and body["retry_after"] == 60


def test_missing_gemini_key_is_service_unavailable(monkeypatch):
    monkeypatch.setattr(main, "client", None)
    monkeypatch.setattr(main, "get_reel_info", lambda url: ("캡션", None, None))
    body = _client().post("/analyze", json={"url": REEL}).json()
    _assert_error(body, "service_unavailable")


def test_failures_are_not_cached(monkeypatch):
    monkeypatch.setattr(main, "get_reel_info", lambda url: (None, None, None))
    _client().post("/analyze", json={"url": REEL})
    assert main._analyze_cache == {}


def test_concurrency_limit_is_server_busy(monkeypatch):
    monkeypatch.setattr(main, "_analyze_semaphore", threading.Semaphore(0))
    body = _client().post("/analyze", json={"url": REEL}).json()
    _assert_error(body, "server_busy")
    assert body["retryable"] is True and body["retry_after"] == 15


def test_unauthorized_has_code(monkeypatch):
    monkeypatch.setattr(main, "API_TOKEN", "test-token")
    response = _client().post("/analyze", json={"url": REEL})
    assert response.status_code == 401
    _assert_error(response.json(), "unauthorized")


def test_rate_limited_has_code_and_header(monkeypatch):
    monkeypatch.setattr(main, "RATE_LIMIT_PER_MINUTE", 1)
    monkeypatch.setattr(main, "get_reel_info", lambda url: (None, None, None))
    client = _client()
    client.post("/analyze", json={"url": REEL})
    response = client.post("/analyze", json={"url": REEL})
    assert response.status_code == 429
    assert response.headers["Retry-After"] == "60"
    _assert_error(response.json(), "rate_limited")


def test_bad_request_body_is_invalid_request():
    response = _client().post("/analyze", json={"link": REEL})
    assert response.status_code == 422
    _assert_error(response.json(), "invalid_request")


def test_reviews_not_found(monkeypatch):
    monkeypatch.setattr(main, "fetch_blog_review_snippets", lambda *a, **k: [])
    body = _client().post("/review_summary", json={"name": "x"}).json()
    _assert_error(body, "reviews_not_found")


def test_unhandled_exception_is_internal_error(monkeypatch):
    def boom(url):
        raise RuntimeError("secret detail")
    monkeypatch.setattr(main, "get_reel_info", boom)
    response = _client(raise_server_exceptions=False).post("/analyze", json={"url": REEL})
    assert response.status_code == 500
    _assert_error(response.json(), "internal_error")
    assert "secret detail" not in response.text


def test_retired_model_falls_through_to_next_without_waiting(monkeypatch):
    """없어진 모델의 404 문구에는 generateContent 가 들어 있다. 이걸 rate limit 으로 읽으면 안 된다."""
    tried = []

    class Models:
        def generate_content(self, model, contents):
            tried.append(model)
            if model == "old":
                raise RuntimeError("404 NOT_FOUND: old is not supported for generateContent")
            return type("R", (), {"text": '{"restaurants": []}'})()

    monkeypatch.setattr(main, "client", type("C", (), {"models": Models()})())
    monkeypatch.setattr(main, "GEMINI_MODELS", ["old", "new"])
    monkeypatch.setattr(main.time, "sleep", lambda s: pytest.fail("기다리면 안 된다"))
    assert main.analyze_text_with_gemini("캡션") == {"restaurants": []}
    assert tried == ["old", "new"]
