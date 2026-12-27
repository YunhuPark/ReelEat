import importlib
import threading
import time
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

with patch.dict("os.environ", {"GEMINI_API_KEY": "", "INSTAGRAM_COOKIES_B64": ""}):
    main = importlib.import_module("main")

REEL = "https://www.instagram.com/reel/job123/"


class InlineExecutor:
    """작업을 제출 즉시 같은 스레드에서 실행한다(결정적인 테스트용)."""
    def submit(self, fn, *args):
        fn(*args)


@pytest.fixture(autouse=True)
def _isolate(monkeypatch):
    monkeypatch.setattr(main, "API_TOKEN", "")
    monkeypatch.setattr(main, "RATE_LIMIT_PER_MINUTE", 1000)
    monkeypatch.setattr(main, "RATE_LIMIT_GLOBAL_PER_MINUTE", 1000)
    monkeypatch.setattr(main, "_job_executor", InlineExecutor())
    main._rate_buckets.clear()
    main._analyze_cache.clear()
    main._jobs.clear()
    yield
    main._rate_buckets.clear()
    main._analyze_cache.clear()
    main._jobs.clear()


def _stub_pipeline(monkeypatch, restaurants=None, caption="매장명: 태연반점"):
    restaurants = restaurants if restaurants is not None else [
        {"name": "태연반점", "location": "포천", "menu": []}]
    monkeypatch.setattr(main, "get_reel_info", lambda url: (caption, None, "thumb"))
    monkeypatch.setattr(main, "analyze_text_with_gemini",
                        lambda *a, **k: {"restaurants": [dict(r) for r in restaurants]})
    monkeypatch.setattr(main, "extract_frames_from_video", lambda url: [])
    monkeypatch.setattr(main, "get_coordinates", lambda *a, **k: {
        "lat": 37.9, "lng": 127.1, "name": "태연반점", "place_id": "123"})
    monkeypatch.setattr(main, "get_naver_place_page", lambda pid: {"rating": 4.4, "review_count": 10, "phone": "02-000-0000",
                        "menu_items": [{"name": "짬짜면", "price": "13,000원"}]})


def _states(view):
    return {s["key"]: s["state"] for s in view["stages"]}


def test_create_returns_job_immediately_then_done(monkeypatch):
    _stub_pipeline(monkeypatch)
    client = TestClient(main.app)
    created = client.post("/analyze/jobs", json={"url": REEL})
    assert created.status_code == 202
    job_id = created.json()["job_id"]

    view = client.get(f"/analyze/jobs/{job_id}").json()
    assert view["status"] == "done"
    assert view["poll_after_ms"] is None
    assert view["found"] == 1
    assert view["error"] is None
    assert view["result"]["restaurants"][0]["data"]["menu"] == ["짬짜면 13,000원"]
    assert _states(view) == {"fetch": "done", "caption": "done", "frames": "skipped",
                             "match": "done", "details": "done"}


def test_job_result_matches_sync_analyze(monkeypatch):
    _stub_pipeline(monkeypatch)
    client = TestClient(main.app)
    job_id = client.post("/analyze/jobs", json={"url": REEL}).json()["job_id"]
    job_result = client.get(f"/analyze/jobs/{job_id}").json()["result"]
    main._analyze_cache.clear()
    assert client.post("/analyze", json={"url": REEL}).json() == job_result


def test_frames_stage_used_when_caption_has_no_restaurant(monkeypatch):
    _stub_pipeline(monkeypatch, restaurants=[])
    monkeypatch.setattr(main, "extract_frames_from_video", lambda url: [b"jpg"])
    monkeypatch.setattr(main, "analyze_frames_with_gemini",
                        lambda frames: {"name": "간판집", "location": "연남동", "menu": []})
    client = TestClient(main.app)
    job_id = client.post("/analyze/jobs", json={"url": REEL}).json()["job_id"]
    view = client.get(f"/analyze/jobs/{job_id}").json()
    assert view["status"] == "done"
    assert _states(view)["frames"] == "done"


def test_failed_job_carries_error_code(monkeypatch):
    monkeypatch.setattr(main, "get_reel_info", lambda url: (None, None, None))
    client = TestClient(main.app)
    job_id = client.post("/analyze/jobs", json={"url": REEL}).json()["job_id"]
    view = client.get(f"/analyze/jobs/{job_id}").json()
    assert view["status"] == "failed"
    assert view["result"] is None
    assert view["error"]["code"] == "source_unavailable"
    assert _states(view)["fetch"] == "failed"
    assert _states(view)["details"] == "skipped"


def test_crashing_job_becomes_internal_error(monkeypatch):
    def boom(url):
        raise RuntimeError("secret detail")
    monkeypatch.setattr(main, "get_reel_info", boom)
    client = TestClient(main.app)
    job_id = client.post("/analyze/jobs", json={"url": REEL}).json()["job_id"]
    response = client.get(f"/analyze/jobs/{job_id}")
    assert response.json()["error"]["code"] == "internal_error"
    assert "secret detail" not in response.text
    # 슬롯이 반환되었는지 확인
    assert main._analyze_semaphore.acquire(blocking=False)
    main._analyze_semaphore.release()


def test_invalid_url_creates_no_job():
    body = TestClient(main.app).post("/analyze/jobs", json={"url": "https://example.com"}).json()
    assert body["code"] == "invalid_url"
    assert main._jobs == {}


def test_unknown_job_is_404():
    response = TestClient(main.app).get("/analyze/jobs/nope")
    assert response.status_code == 404
    assert response.json()["code"] == "job_not_found"


def test_too_many_pending_jobs_is_server_busy(monkeypatch):
    class HoldExecutor:
        def submit(self, fn, *args):
            pass  # 실행하지 않아 queued 로 남긴다
    monkeypatch.setattr(main, "_job_executor", HoldExecutor())
    monkeypatch.setattr(main, "MAX_PENDING_JOBS", 2)
    client = TestClient(main.app)
    first = client.post("/analyze/jobs", json={"url": REEL}).json()
    assert first["status"] == "queued" and first["poll_after_ms"] == 1000
    client.post("/analyze/jobs", json={"url": REEL})
    assert client.post("/analyze/jobs", json={"url": REEL}).json()["code"] == "server_busy"


def test_finished_jobs_expire(monkeypatch):
    _stub_pipeline(monkeypatch)
    client = TestClient(main.app)
    job_id = client.post("/analyze/jobs", json={"url": REEL}).json()["job_id"]
    main._jobs[job_id]["updated_at"] -= main.JOB_TTL.total_seconds() + 1
    client.post("/analyze/jobs", json={"url": REEL})  # 생성 시 정리됨
    assert client.get(f"/analyze/jobs/{job_id}").status_code == 404


def test_polling_needs_token_but_is_not_rate_limited(monkeypatch):
    _stub_pipeline(monkeypatch)
    monkeypatch.setattr(main, "API_TOKEN", "t")
    monkeypatch.setattr(main, "RATE_LIMIT_PER_MINUTE", 1)
    client = TestClient(main.app)
    headers = {"X-API-Token": "t"}
    job_id = client.post("/analyze/jobs", json={"url": REEL}, headers=headers).json()["job_id"]
    assert client.get(f"/analyze/jobs/{job_id}").status_code == 401
    statuses = {client.get(f"/analyze/jobs/{job_id}", headers=headers).status_code for _ in range(5)}
    assert statuses == {200}
    assert client.post("/analyze/jobs", json={"url": REEL}, headers=headers).status_code == 429


def test_background_thread_reports_progress(monkeypatch):
    """실제 스레드 풀에서 돌며, 도중에 조회하면 진행 중 단계가 보인다."""
    _stub_pipeline(monkeypatch)
    gate = threading.Event()
    def slow_coordinates(*a, **k):
        gate.wait(5)
        return {"lat": 37.9, "lng": 127.1, "name": "태연반점", "place_id": "123"}
    monkeypatch.setattr(main, "get_coordinates", slow_coordinates)
    monkeypatch.setattr(main, "_job_executor", main.ThreadPoolExecutor(max_workers=1))
    client = TestClient(main.app)
    job_id = client.post("/analyze/jobs", json={"url": REEL}).json()["job_id"]

    deadline = time.time() + 5
    view = client.get(f"/analyze/jobs/{job_id}").json()
    while view["stage"] != "match" and time.time() < deadline:
        time.sleep(0.02)
        view = client.get(f"/analyze/jobs/{job_id}").json()
    assert view["status"] == "running"
    assert view["found"] == 1
    assert _states(view)["caption"] == "done" and _states(view)["match"] == "active"

    gate.set()
    while view["status"] == "running" and time.time() < deadline:
        time.sleep(0.02)
        view = client.get(f"/analyze/jobs/{job_id}").json()
    assert view["status"] == "done"
