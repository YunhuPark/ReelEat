"""Malformed model output must not break a reel analysis or reach place lookup."""
import json
from types import SimpleNamespace
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

import main


@pytest.mark.parametrize('payload', [[], [dict(name='example')], None, True, 12,
    {}, {'restaurants': 'example'}, {'restaurants': {}}, {'restaurants': 3}])
def test_caption_rejects_invalid_structure(payload):
    with pytest.raises(ValueError):
        main._parse_gemini_json(json.dumps(payload))


@pytest.mark.parametrize('entry', [None, [], 'example', 3, True, {},
    {'name': None}, {'name': 12}, {'name': []}, {'name': {}}, {'name': '   '}])
def test_invalid_restaurant_entries_are_omitted(entry):
    result = main._parse_gemini_json(json.dumps({'restaurants': [entry, {'name': '가상식당'}]}))
    assert [r['name'] for r in result['restaurants']] == ['가상식당']


@pytest.mark.parametrize('bad', [True, 12, [], {}])
def test_optional_fields_are_text_or_null(bad):
    result = main._parse_gemini_json(json.dumps({'name': ' 가상식당 ', 'location': bad, 'category': bad}))
    assert result['restaurants'] == [{'name': '가상식당', 'location': None, 'category': None, 'menu': []}]


@pytest.mark.parametrize('menu', ['국수', {}, 12, True, None])
def test_menu_container_does_not_become_characters_or_keys(menu):
    assert main._parse_gemini_json(json.dumps({'name': '가상식당', 'menu': menu}))['restaurants'][0]['menu'] == []


def test_valid_menu_formats_and_zero_price_survive():
    result = main._parse_gemini_json(json.dumps({'name': '가상식당', 'menu': [
        ' 국수 8000원 ', {'name': '물', 'price': 0}, {'item': '차', 'price': '3000원'},
        {'name': '밥'}, None, True, 12, [], {'name': ['bad']}, {'price': 100},
        {'name': '커피', 'price': float('nan')}, {'name': '우유', 'price': float('inf')},
        {'name': '주스', 'price': False}]}))
    assert result['restaurants'][0]['menu'] == ['국수 8000원', '물 0', '차 3000원', '밥', '커피', '우유', '주스']


def test_fenced_legacy_single_restaurant_and_null_collection():
    assert main._parse_gemini_json('```json\n{"name":"가상식당"}\n```')['restaurants'][0]['name'] == '가상식당'
    assert main._parse_gemini_json('{"restaurants":null}') == {'restaurants': []}


@pytest.fixture
def model(monkeypatch):
    generate = SimpleNamespace(generate_content=None)
    monkeypatch.setattr(main, 'client', SimpleNamespace(models=generate))
    monkeypatch.setattr(main, 'GEMINI_MODELS', ['first', 'second'])
    return generate


def test_frame_retries_bad_structure_and_preserves_location_only(model):
    with patch.object(model, 'generate_content', side_effect=[
        SimpleNamespace(text='[{"name":"wrong"}]'),
        SimpleNamespace(text='{"name":null,"location":"연남동","menu":"국수"}')]) as generate:
        assert main.analyze_frames_with_gemini([b'jpg']) == {
            'name': None, 'location': '연남동', 'category': None, 'menu': []}
        assert generate.call_count == 2


@pytest.mark.parametrize('payload', [{}, {'unrelated': 'text'},
    {'name': None, 'location': None}, {'name': ' ', 'location': '\t'},
    {'name': [], 'location': 123}, {'category': '카페', 'menu': ['차']}])
def test_frame_retries_objects_without_a_name_or_location(model, payload):
    with patch.object(model, 'generate_content', side_effect=[
        SimpleNamespace(text=json.dumps(payload)),
        SimpleNamespace(text='{"name":null,"location":"연남동"}')]) as generate:
        result = main.analyze_frames_with_gemini([b'jpg'])
    assert result['location'] == '연남동'
    assert result['name'] is None
    assert generate.call_count == 2


def test_all_empty_frame_responses_remain_unavailable(model):
    with patch.object(model, 'generate_content', return_value=SimpleNamespace(text='{}')) as generate:
        assert main.analyze_frames_with_gemini([b'jpg']) == {}
    assert generate.call_count == 2


def test_caption_fallback_can_recover_after_an_empty_frame_object(monkeypatch, model):
    monkeypatch.setattr(main, 'get_reel_info', lambda url: ('합성 캡션', None, None))
    monkeypatch.setattr(main, 'analyze_text_with_gemini', lambda *args, **kwargs: {'restaurants': []})
    monkeypatch.setattr(main, 'extract_frames_from_video', lambda url: [b'jpg'])
    with patch.object(model, 'generate_content', side_effect=[
        SimpleNamespace(text='{}'),
        SimpleNamespace(text='{"name":"가상식당","location":"연남동"}')]):
        result = main._extract_reel_restaurants(main.AnalysisRequest(url='https://www.instagram.com/reel/validation/'))
    assert result['success'] is True
    assert [r['name'] for r in result['restaurants_raw']] == ['가상식당']


@pytest.mark.parametrize('endpoint', ['/analyze', '/analyze/jobs'])
def test_mixed_model_records_work_for_sync_and_jobs(monkeypatch, model, endpoint):
    monkeypatch.setattr(model, 'generate_content', lambda **k: SimpleNamespace(text=json.dumps({
        'restaurants': [None, 'bad', {'name': ['bad']},
                        {'name': '가상식당', 'location': '연남동', 'menu': {'bad': 'menu'}}]})))
    monkeypatch.setattr(main, 'get_reel_info', lambda url: ('매장명: 가상식당', None, None))
    monkeypatch.setattr(main, 'extract_frames_from_video', lambda url: pytest.fail('unnecessary frames'))
    looked_up = []
    def coordinates(address, name=None, **kwargs):
        looked_up.append((name, address))
        return None
    monkeypatch.setattr(main, 'get_coordinates', coordinates)
    monkeypatch.setattr(main.requests, 'get', lambda *a, **k: pytest.fail('external network'))
    monkeypatch.setattr(main, 'API_TOKEN', '')
    monkeypatch.setattr(main, 'RATE_LIMIT_PER_MINUTE', 1000)
    monkeypatch.setattr(main, 'RATE_LIMIT_GLOBAL_PER_MINUTE', 1000)
    monkeypatch.setattr(main, '_job_executor', SimpleNamespace(submit=lambda fn, *a: fn(*a)))
    main._analyze_cache.clear()
    main._jobs.clear()
    main._rate_buckets.clear()
    try:
        client = TestClient(main.app)
        response = client.post(endpoint, json={'url': 'https://www.instagram.com/reel/validation/'})
        if endpoint.endswith('/jobs'):
            assert response.status_code == 202
            job = client.get('/analyze/jobs/' + response.json()['job_id']).json()
            assert job['status'] == 'done'
            body = job['result']
        else:
            assert response.status_code == 200
            body = response.json()
        assert body['success'] is True
        assert len(body['restaurants']) == 1
        assert body['restaurants'][0]['data']['menu'] == []
        assert looked_up == [('가상식당', '연남동')]
    finally:
        main._analyze_cache.clear()
        main._jobs.clear()
        main._rate_buckets.clear()
