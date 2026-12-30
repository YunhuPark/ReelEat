import importlib
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

with patch.dict("os.environ", {"GEMINI_API_KEY": "", "INSTAGRAM_COOKIES_B64": ""}):
    main = importlib.import_module("main")

BUSAN = {"user_lat": 35.16, "user_lng": 129.16}


def item(title, address, road="", lat=37.56, lng=126.92, category="음식점>일식", link=""):
    return {"title": title, "address": address, "roadAddress": road, "category": category,
            "mapy": str(int(lat * 1e7)), "mapx": str(int(lng * 1e7)), "link": link}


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
    monkeypatch.setattr(main, "nominatim_search", lambda q: None)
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


# 지도에는 지점 이름 없이 올라 있고, 검색어가 길면 네이버가 아무것도 주지 않는 가게
GIMHAE = item("<b>백산식당</b>", "경상남도 김해시 장유동 834-1 1층", "경상남도 김해시 율하뜰천길 12 1층")
GIMHAE_AREA = "경남 김해시 율하뜰천길 12"


def test_branch_name_missing_on_the_map_is_found_by_address(search):
    search({"백산식당 김해": [GIMHAE]})
    coords, info = match("백산식당 장유율하점", GIMHAE_AREA)
    assert coords["name"] == "백산식당"
    assert (info["confidence"], info["reason"]) == ("high", None)


def test_other_branch_is_confirmed_when_the_address_differs(search):
    search({"백산식당 김해": [GIMHAE]})
    _, info = match("백산식당 장유율하점", "경남 김해시 율하뜰천길 120")
    assert (info["confidence"], info["reason"]) == ("low", "similar_name")


def test_shop_from_another_area_is_only_a_question(search):
    search({"가나돈카츠 김해": [HAEUNDAE]})
    _, info = match("가나돈카츠", GIMHAE_AREA)
    assert (info["confidence"], info["reason"]) == ("low", "other_area")


@pytest.mark.parametrize("typed", ["백산식당", "백산식당 장유율하점"])
def test_lookup_uses_the_area_read_from_the_reel(search, typed):
    search({"백산식당 김해": [GIMHAE]})
    body = TestClient(main.app).post("/places/lookup", json={"name": typed, "location": GIMHAE_AREA}).json()
    assert body["restaurants"][0]["coordinates"]["name"] == "백산식당"


def test_lookup_accepts_a_neighbourhood_typed_after_the_name(search):
    search({"백산식당 장유": [GIMHAE]})
    body = TestClient(main.app).post("/places/lookup", json={"name": "백산식당 장유", "location": "부산"}).json()
    assert body["success"] is True


@pytest.mark.parametrize("location, areas", [
    (GIMHAE_AREA, ["김해"]), ("서울 마포구 연남동 1-2", ["연남", "마포"]), ("서울 연남", ["연남", "서울"]),
    ("전국", []), (None, []), ("율하뜰천길 12", [])])
def test_search_areas(location, areas):
    assert main._search_areas(location) == areas


@pytest.mark.parametrize("text, road", [
    ("경상남도 김해시 율하뜰천길 12 1층", "율하뜰천길12"), ("서울 마포구 동교로23길 4-1", "동교로23길4-1"),
    ("연남동", None), (None, None)])
def test_road_address(text, road):
    assert main._road_address(text) == road


HAMAN = item("<b>백산식당</b>", "경상남도 함안군 법수면 백산리 1", "경상남도 함안군 법수면 백산길 50", lat=35.33, lng=128.36)
GWANAK = item("<b>백산식당</b>", "서울특별시 관악구 신림동 1", "서울특별시 관악구 관악로14길 60", lat=37.47, lng=126.95)
TAEBAEK = item("<b>태백산식당</b>", "강원특별자치도 태백시 1", "강원특별자치도 태백시 백산길 1")
JUNK = item("박대정가든", "강원특별자치도 태백시 백산동 1", "강원특별자치도 태백시 동태백로 823")
EVERYWHERE = {"백산식당": [JUNK], "백산식당 강원": [TAEBAEK], "백산식당 서울": [GWANAK], "백산식당 경남": [GIMHAE, HAMAN]}


def lookup(**body):
    body = TestClient(main.app).post("/places/lookup", json=body).json()
    entry = body["restaurants"][0]
    return entry["match"], [c["full_address"].split()[1] for c in entry["match"]["candidates"]]


def test_name_alone_lists_every_shop_with_that_name(search):
    search(EVERYWHERE)
    info, towns = lookup(name="백산식당")
    assert info["reason"] == "branches"
    assert towns == ["관악구", "김해시", "함안군", "태백시"]  # 이름이 똑같은 곳이 먼저


def test_shop_in_the_reel_area_comes_first(search):
    search(EVERYWHERE)
    info, towns = lookup(name="백산식당", location=GIMHAE_AREA)
    assert towns[0] == "김해시" and len(towns) == 4
    assert [c["location_match"] for c in info["candidates"]] == [True, False, False, False]


def test_nearest_comes_first_without_an_area(search):
    search(EVERYWHERE)
    assert lookup(name="백산식당", user_lat=35.33, user_lng=128.36)[1][0] == "함안군"


def test_typed_area_still_picks_one(search):
    search({**EVERYWHERE, "백산식당 함안": [HAMAN]})
    info, towns = lookup(name="백산식당 함안", location=GIMHAE_AREA)
    assert (info["confidence"], towns) == ("high", ["함안군"])


def test_reel_without_an_area_offers_shops_instead_of_failing(search):
    search(EVERYWHERE)
    _, info = match("백산식당")
    assert (info["confidence"], len(info["candidates"])) == ("low", 4)


def test_long_lists_are_cut(search):
    search({f"가나돈카츠 {area}": [item("가나돈카츠", f"{area} {i}") for i in range(5)] for area in main._NATIONWIDE})
    assert len(lookup(name="가나돈카츠")[1]) == main.MAX_LISTED


def test_candidates_keep_the_original_naver_link(search):
    """원본으로 이동하는 링크(약관 2.2)가 후보 목록에도 있어야 한다."""
    linked = item("<b>가나국수</b>", "서울특별시 마포구 연남동 9", link="https://naver.me/abc123")
    search({"가나국수": [linked]})
    body = TestClient(main.app).post("/places/lookup", json={"name": "가나국수"}).json()
    entry = body["restaurants"][0]
    assert entry["coordinates"]["link"] == "https://naver.me/abc123"
    assert entry["match"]["candidates"][0]["link"] == "https://naver.me/abc123"


def test_empty_link_stays_empty_in_candidates(search):
    """네이버 지역 검색은 link 가 빈 값인 결과가 흔하다. 그때는 빈 문자열 그대로 둔다."""
    search({"가나국수": [item("가나국수", "서울특별시 마포구 연남동 9")]})
    body = TestClient(main.app).post("/places/lookup", json={"name": "가나국수"}).json()
    assert body["restaurants"][0]["match"]["candidates"][0]["link"] == ""


def test_local_search_makes_one_request_of_at_most_five(monkeypatch):
    """지역 검색은 한 번에 5건·start=1 이라 display=10 이어도 두 번 부르지 않는다."""
    calls = []

    class Response:
        status_code = 200

        def json(self):
            return {"items": [{"title": "가나국수"}] * 5}

    def fake_get(url, headers=None, params=None, timeout=None):
        calls.append((url, headers, params))
        return Response()

    monkeypatch.setattr(main.requests, "get", fake_get)
    items = main._naver_search_items("가나국수", display=10)
    assert len(items) == 5
    assert len(calls) == 1
    assert calls[0][2]["display"] == 5
    assert calls[0][2]["start"] == 1
    assert calls[0][0] == "https://openapi.naver.com/v1/search/local.json"


def test_local_search_failure_returns_no_items(monkeypatch):
    class Response:
        status_code = 500

        def json(self):
            return {"items": []}

    monkeypatch.setattr(main.requests, "get", lambda *a, **k: Response())
    assert main._naver_search_items("가나국수") == []
