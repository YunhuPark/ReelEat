import importlib
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

with patch.dict("os.environ", {"GEMINI_API_KEY": "", "INSTAGRAM_COOKIES_B64": ""}):
    main = importlib.import_module("main")

BUSAN = {"user_lat": 35.16, "user_lng": 129.16}


def item(title, address, road="", lat=37.56, lng=126.92, category="음식점>일식"):
    return {"title": title, "address": address, "roadAddress": road, "category": category,
            "mapy": str(int(lat * 1e7)), "mapx": str(int(lng * 1e7)), "link": ""}


YEONNAM = item("<b>가나돈카츠</b> 연남점", "서울특별시 마포구 연남동 1", "서울특별시 마포구 동교로 1")
HONGDAE = item("<b>가나돈카츠</b> 홍대점", "서울특별시 마포구 서교동 2", "서울특별시 마포구 와우산로 2")
HAEUNDAE = item("<b>가나돈카츠</b> 해운대점", "부산광역시 해운대구 우동 3", "부산광역시 해운대구 해운대로 3",
                lat=35.163, lng=129.163)


@pytest.fixture(autouse=True)
def _isolate(monkeypatch):
    def no_network(*a, **k):
        raise AssertionError("테스트에서 외부로 요청하면 안 된다")
    monkeypatch.setattr(main.requests, "get", no_network)
    monkeypatch.setattr(main, "get_city_from_gps", lambda lat, lng: None)
    monkeypatch.setattr(main, "get_naver_place_id_by_search", lambda *a, **k: None)
    monkeypatch.setattr(main, "nominatim_search", lambda q: None)
    monkeypatch.setattr(main, "get_naver_place_page", lambda pid: {"rating": 4.5, "review_count": 9, "phone": "02-000-0000",
                        "menu_items": [{"name": "로스카츠", "price": "12,000원"}]})
    monkeypatch.setattr(main, "API_TOKEN", "")
    monkeypatch.setattr(main, "RATE_LIMIT_PER_MINUTE", 1000)
    main._rate_buckets.clear()
    yield
    main._rate_buckets.clear()


@pytest.fixture
def search(monkeypatch):
    """검색어별 결과를 정한다. 정하지 않은 검색어는 결과가 없다."""
    def setup(by_query):
        monkeypatch.setattr(main, "_naver_search_items", lambda q, display=5: by_query.get(q, []))
    return setup


def match(name, location=None, **where):
    restaurant = {"name": name, "location": location, "menu": []}
    coords, info = main._match_place(restaurant, where.get("user_lat"), where.get("user_lng"))
    return coords, info


def test_area_in_reel_beats_nearest_branch(search):
    """부산에서 연남동 맛집 릴스를 봐도 연남점이어야 한다."""
    search({"가나돈카츠 서울 연남동": [HAEUNDAE, HONGDAE, YEONNAM]})
    coords, info = match("가나돈카츠", "서울 연남동", **BUSAN)
    assert coords["name"] == "가나돈카츠 연남점"
    assert (info["confidence"], info["reason"]) == ("high", None)
    assert [c["location_match"] for c in info["candidates"]] == [True, False, False]
    assert info["query"] == {"name": "가나돈카츠", "location": "서울 연남동"}


def test_asks_when_area_does_not_single_out_a_branch(search):
    search({"가나돈카츠 마포구": [YEONNAM, HONGDAE], "가나돈카츠": [YEONNAM, HONGDAE, HAEUNDAE]})
    _, info = match("가나돈카츠", "마포구")
    assert (info["confidence"], info["reason"]) == ("low", "branches")
    # 지역을 모르면 가까운 곳부터 보여주되 확인을 받는다
    coords, info = match("가나돈카츠", None, **BUSAN)
    assert coords["name"] == "가나돈카츠 해운대점"
    assert (info["confidence"], len(info["candidates"])) == ("low", 3)


def test_nationwide_chain_takes_nearest_without_asking(search):
    search({"가나돈카츠": [YEONNAM, HAEUNDAE]})
    coords, info = match("가나돈카츠", "전국 매장... 전국각지", **BUSAN)
    assert coords["name"] == "가나돈카츠 해운대점"
    assert info["confidence"] == "high"


def test_single_result_is_trusted_unless_it_is_elsewhere(search):
    search({"가나돈카츠 홍대": [YEONNAM], "가나돈카츠": [HAEUNDAE]})
    assert match("가나돈카츠", "홍대")[1]["confidence"] == "high"  # 지역을 넣은 검색에 나왔다
    _, info = match("가나돈카츠", "강릉")
    assert (info["confidence"], info["reason"]) == ("low", "other_area")


def test_similar_name_is_confirmed_and_duplicates_and_non_food_are_dropped(search):
    search({"가나다라마바돈까스": [item("가나다라마바돈카스", "서울 마포구")],
            "태연": [item("태연미용실", "서울 1", category="미용>헤어"),
                   item("태연반점", "경기 포천시", category="음식점>중식"),
                   item("태연반점", "경기 포천시", category="음식점>중식")]})
    assert match("가나다라마바돈까스")[1]["reason"] == "similar_name"
    _, info = match("태연")
    assert [c["name"] for c in info["candidates"]] == ["태연반점"]
    assert info["confidence"] == "high"


def test_area_only_and_not_found_are_marked(search, monkeypatch):
    search({})
    assert match("없는집")[1]["reason"] == "not_found"
    monkeypatch.setattr(main, "nominatim_search", lambda q: {"lat": 37.5, "lng": 126.9, "name": None})
    coords, info = match("없는집", "연남동")
    assert coords["lat"] == 37.5
    assert (info["confidence"], info["reason"]) == ("none", "area_only")
    body = TestClient(main.app).post("/places/lookup", json={"name": "없는집", "location": "연남동"}).json()
    assert body["code"] == "place_not_found"


@pytest.mark.parametrize("location, tokens", [
    ("서울특별시 마포구 연남동", ["서울", "마포", "연남"]),
    ("경기 포천시 소흘읍 이동교리 406", ["경기", "포천", "소흘", "이동교"]),
    ("대구", ["대구"]), ("Korea", []), ("전국", []), (None, []),
])
def test_location_tokens(location, tokens):
    assert main._location_tokens(location) == tokens


def test_province_abbreviation_matches_full_name():
    assert main._location_hits(item("가", "경상남도 통영시"), ["경남", "통영"]) == 2


def test_lookup_reads_trailing_word_as_area(search):
    plain = item("가나국수", "서울특별시 마포구 연남동 9")
    search({"가나국수 연남": [plain], "가나국수": [plain]})
    body = TestClient(main.app).post("/places/lookup", json={"name": "가나국수 연남"}).json()
    entry = body["restaurants"][0]
    assert entry["data"]["name"] == "가나국수"
    assert entry["match"]["query"] == {"name": "가나국수", "location": "연남"}
    assert "match" not in entry["coordinates"]


def test_details_accepts_a_candidate_as_is(search, monkeypatch):
    search({"가나돈카츠": [YEONNAM, HONGDAE]})
    client = TestClient(main.app)
    second = client.post("/places/lookup", json={"name": "가나돈카츠"}).json()["restaurants"][0]["match"]["candidates"][1]
    monkeypatch.setattr(main, "get_naver_place_id_by_search", lambda *a, **k: "7777777")
    entry = client.post("/places/details", json=second).json()["restaurants"][0]
    assert entry["data"]["name"] == "가나돈카츠 홍대점"
    assert entry["data"]["menu"] == ["로스카츠 12,000원"]
    assert (entry["coordinates"]["place_id"], entry["coordinates"]["rating"]) == ("7777777", 4.5)
    assert entry["match"]["confidence"] == "high"


def test_details_validates_and_is_guarded(monkeypatch):
    client = TestClient(main.app)
    bad = client.post("/places/details", json={"name": "x", "place_id": "../admin"})
    assert bad.status_code == 422 and bad.json()["code"] == "invalid_request"
    monkeypatch.setattr(main, "API_TOKEN", "t")
    assert client.post("/places/details", json={"name": "x"}).status_code == 401


@pytest.mark.parametrize("raw, city", [("서울특별시", "서울"), ("부산광역시", "부산"), ("포천시", "포천"), ("양평군", "양평")])
def test_city_name_is_trimmed_for_search(monkeypatch, raw, city):
    monkeypatch.undo()  # _isolate 가 바꿔 둔 함수를 되돌린다
    response = type("R", (), {"status_code": 200, "json": lambda self: {"address": {"city": raw}}})()
    monkeypatch.setattr(main.requests, "get", lambda *a, **k: response)
    assert main.get_city_from_gps(37.5, 127.0) == city


@pytest.mark.parametrize("raw, value", [("abc_123\n", "abc_123"), ("키가 아닌 글", ""), ("two words", "")])
def test_naver_key_that_cannot_be_a_header_is_ignored(monkeypatch, raw, value):
    monkeypatch.setenv("NAVER_CLIENT_SECRET", raw)
    assert main._header_safe_env("NAVER_CLIENT_SECRET") == value


def test_lookup_reads_leading_word_as_area(search):
    """"을지로 우래옥": 이름이 을지로인 다른 가게가 아니라 우래옥이어야 한다."""
    wanted = item("<b>나래옥</b>", "서울특별시 중구 주교동 1", "서울특별시 중구 창경궁로 1")
    other = item("<b>을지로</b>포차", "서울특별시 중구 을지로3가 2")
    search({"을지로 나래옥": [wanted], "나래옥 을지로": [wanted], "을지로": [other]})
    body = TestClient(main.app).post("/places/lookup", json={"name": "을지로 나래옥"}).json()
    assert body["restaurants"][0]["coordinates"]["name"] == "나래옥"
    assert body["restaurants"][0]["match"]["confidence"] == "high"
