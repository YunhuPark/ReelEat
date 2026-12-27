"""네이버 플레이스 페이지 읽기. 상태값 모양은 2026-12 의 실제 페이지에서 가져왔다."""
import importlib
import json
from unittest.mock import patch

import pytest

with patch.dict("os.environ", {"GEMINI_API_KEY": "", "INSTAGRAM_COOKIES_B64": ""}):
    main = importlib.import_module("main")

PHOTO = "https://ldb-phinf.pstatic.net/2026/a%B0.jpg"


@pytest.fixture(autouse=True)
def photos_on(monkeypatch):
    monkeypatch.setattr(main, "MENU_PHOTOS", True)


def menu(id, name, price, **more):
    return {f"PlaceMenuItem:{id}": {"id": id, "name": name, "badges": [], "images": [], "thumbnailUrl": None,
                                    "price": {"priceType": "fixed", "displayText": price}, **more}}


def page(*menus, base=None):
    state = {"PlaceDetailBase:123": {"visitorReviewsScore": 4.9, "visitorReviewsTotal": 481,
                                     "virtualPhone": "0507-1", "phone": "02-1", **(base or {})}}
    for m in menus:
        state.update(m)
    return f'<script>window.__APOLLO_STATE__ = {json.dumps(state)};\nwindow.x = {{}}</script>'


def test_reads_rating_phone_and_menu():
    got = main._place_page(page(menu("a", "[HIT] 평양냉면", "18,000원", thumbnailUrl=PHOTO, description=" 차가워요 ")), "123")
    assert (got["rating"], got["review_count"], got["phone"]) == (4.9, 481, "0507-1")
    item = got["menu_items"][0]
    assert (item["name"], item["price"], item["note"], item["sizes"]) == ("평양냉면", "18,000원", "차가워요", [])
    assert item["image"].startswith("https://search.pstatic.net/common/?") and "%25B0" in item["image"]
    assert main._menu_line(item) == "평양냉면 18,000원"


def test_groups_sizes_and_puts_signature_first():
    items = main._place_page(page(
        menu("a", "모듬회(小)", "48,000원"), menu("b", "모듬회(中)", "66,000원", thumbnailUrl=PHOTO),
        menu("c", "기본제공 반찬", "0"), menu("d", "매운탕", ""), menu("e", "우동(大)", "9,000원"),
        menu("f", "고등어회", "55,000원", badges=["repr"])), "123")["menu_items"]
    assert [m["name"] for m in items] == ["고등어회", "모듬회", "우동", "매운탕"]
    assert items[1]["sizes"] == [{"label": "소", "price": "48,000원"}, {"label": "중", "price": "66,000원"}]
    assert items[1]["price"] == "48,000원" and items[1]["image"]
    assert items[2]["sizes"] == [] and items[3]["price"] is None


def test_old_shape_and_broken_pages():
    old = {"Menu:123_0": {"name": "국수", "price": "9000", "images": ["http://evil.example/x.jpg"]}}
    item = main._place_page(page(old), "123")["menu_items"][0]
    assert (item["price"], item["image"]) == ("9,000원", None)
    assert main._place_page("<html></html>", "123") == {}
    assert main._place_page("__APOLLO_STATE__ = {깨짐", "123") == {}
    assert main._place_page(page(), "999") == {}
    empty = main._place_page(page(base={"visitorReviewsScore": 0, "visitorReviewsTotal": None, "virtualPhone": None}), "123")
    assert empty == {"rating": None, "review_count": None, "phone": "02-1", "menu_items": []}


def test_photos_are_off_by_default(monkeypatch):
    monkeypatch.undo()
    assert main.MENU_PHOTOS is False
    assert main._place_page(page(menu("a", "국수", "9,000원", thumbnailUrl=PHOTO)), "123")["menu_items"][0]["image"] is None
