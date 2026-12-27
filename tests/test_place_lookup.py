import importlib
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

with patch.dict("os.environ", {"GEMINI_API_KEY": "", "INSTAGRAM_COOKIES_B64": ""}):
    main = importlib.import_module("main")


@pytest.fixture(autouse=True)
def _isolate(monkeypatch):
    monkeypatch.setattr(main, "API_TOKEN", "")
    monkeypatch.setattr(main, "RATE_LIMIT_PER_MINUTE", 1000)
    main._rate_buckets.clear()
    yield
    main._rate_buckets.clear()


def test_lookup_returns_same_item_shape_as_analyze(monkeypatch):
    seen = {}
    def coordinates(location, name=None, user_lat=None, user_lng=None):
        seen.update(location=location, name=name, user_lat=user_lat, user_lng=user_lng)
        return {"lat": 37.5, "lng": 126.9, "name": "가나돈카츠 연남점", "category": "일식",
                "full_address": "서울 마포구", "place_id": None}
    monkeypatch.setattr(main, "get_coordinates", coordinates)
    monkeypatch.setattr(main, "get_naver_place_id_by_search", lambda *a, **k: "77")
    monkeypatch.setattr(main, "get_naver_place_page", lambda pid: {"rating": 4.5, "review_count": 9, "phone": "02-000-0000",
                        "menu_items": [{"name": "로스카츠", "price": "12,000원"}]})
    body = TestClient(main.app).post("/places/lookup", json={
        "name": " 가나돈카츠 ", "location": "연남", "user_lat": 37.56, "user_lng": 126.92}).json()
    assert seen == {"location": "연남", "name": "가나돈카츠", "user_lat": 37.56, "user_lng": 126.92}
    assert body["success"] is True
    item = body["restaurants"][0]
    assert item["data"] == {"name": "가나돈카츠 연남점", "location": "연남",
                            "menu": ["로스카츠 12,000원"], "category": "일식",
                            "menu_items": [{"name": "로스카츠", "price": "12,000원"}]}
    assert item["coordinates"]["place_id"] == "77"
    assert item["coordinates"]["rating"] == 4.5
    assert item["coordinates"]["phone"] == "02-000-0000"


def test_lookup_miss_has_its_own_code(monkeypatch):
    monkeypatch.setattr(main, "get_coordinates", lambda *a, **k: None)
    client = TestClient(main.app)
    assert client.post("/places/lookup", json={"name": "없는집"}).json()["code"] == "place_not_found"
    assert client.post("/places/lookup", json={"name": "  "}).json()["code"] == "place_not_found"


def test_lookup_validates_and_is_guarded(monkeypatch):
    client = TestClient(main.app)
    response = client.post("/places/lookup", json={"name": "x" * 81})
    assert response.status_code == 422 and response.json()["code"] == "invalid_request"
    monkeypatch.setattr(main, "API_TOKEN", "t")
    assert client.post("/places/lookup", json={"name": "x"}).status_code == 401
