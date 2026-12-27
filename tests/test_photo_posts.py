"""사진 게시물(/p/)에는 영상이 없다. 그래도 캡션과 사진으로 가게를 찾아야 한다."""
from types import SimpleNamespace

import pytest

import main

POST = "https://www.instagram.com/p/abc/"
CDN = "https://scontent-ssn1-1.cdninstagram.com/{}.jpg"


def _use_post(monkeypatch, info):
    """사진뿐인 게시물에서 진짜 yt-dlp 가 하는 대로, 허락하지 않으면 영상이 없다고 실패한다."""
    class FakeYoutube:
        def __init__(self, opts): self.opts = opts
        def __enter__(self): return self
        def __exit__(self, *args): return False
        def extract_info(self, url, download):
            if not self.opts.get("ignore_no_formats_error"):
                raise RuntimeError("No video formats found!")
            return info
        def download(self, urls): raise RuntimeError("No video formats found!")

    monkeypatch.setattr(main.yt_dlp, "YoutubeDL", FakeYoutube)
    monkeypatch.setattr(main, "_yt_dlp_attempts", lambda: [{"_label": "no cookies"}])


def _photo(name, **extra):
    return {"id": name, "formats": [], "thumbnail": CDN.format(name), **extra}


def test_carousel_caption_is_read(monkeypatch):
    _use_post(monkeypatch, {"title": "Post", "description": "📌삼대식당", "entries": [
        _photo("a", location="김해"), {"id": "b", "formats": [{}]}]})
    text, location, thumbnail = main.get_reel_info(POST)
    assert "삼대식당" in text
    assert location == "김해"
    assert thumbnail == CDN.format("a")


def test_caption_only_on_the_first_photo(monkeypatch):
    _use_post(monkeypatch, {"title": None, "entries": [None, _photo("a", description="📌삼대식당")]})
    assert "삼대식당" in main.get_reel_info(POST)[0]


def test_single_photo_is_read(monkeypatch):
    _use_post(monkeypatch, _photo("a", title="Post", description="📌삼대식당"))
    assert main.get_reel_info(POST)[2] == CDN.format("a")


def test_empty_post_is_still_a_failure(monkeypatch):
    _use_post(monkeypatch, {"title": "Post", "description": "", "formats": []})
    assert main.get_reel_info(POST) == (None, None, None)


def test_photos_replace_video_frames(monkeypatch):
    _use_post(monkeypatch, {"entries": [_photo("a"), _photo("b"), _photo("c")]})
    asked = []

    def fake_get(url, **kwargs):
        asked.append(url)
        assert kwargs["allow_redirects"] is False
        return SimpleNamespace(status_code=404 if "/b." in url else 200, content=url.encode())

    monkeypatch.setattr(main.requests, "get", fake_get)
    assert main.extract_frames_from_video(POST, n=2) == [CDN.format("a").encode()]
    assert asked == [CDN.format("a"), CDN.format("b")]


@pytest.mark.parametrize("url", [
    "http://scontent.cdninstagram.com/a.jpg", "https://evilcdninstagram.com/a.jpg",
    "https://169.254.169.254/x", "https://cdninstagram.com.evil.kr/a.jpg", ""])
def test_only_instagram_images_are_fetched(monkeypatch, url):
    _use_post(monkeypatch, {"entries": [{"id": "a", "formats": [], "thumbnail": url}]})
    monkeypatch.setattr(main.requests, "get", lambda *a, **k: pytest.fail("fetched"))
    assert main.extract_post_photos(POST) == []
