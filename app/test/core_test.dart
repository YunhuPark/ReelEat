import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reeleat/core/api.dart';
import 'package:reeleat/core/models.dart';
import 'package:reeleat/core/reel_link.dart';
import 'package:reeleat/ui/parts.dart';

import 'fakes.dart';

http.Response json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

void main() {
  test('공유 문구에서 릴스 주소를 찾아 같은 모양으로 맞춘다', () {
    const want = 'https://www.instagram.com/reel/Ab_1-x/';
    for (final text in [
      'https://www.instagram.com/reel/Ab_1-x/?igsh=abc==',
      '이거 봐 https://instagram.com/reels/Ab_1-x 맛있겠다',
      'https://www.instagram.com/some.user/reel/Ab_1-x/',
      'instagram.com/reel/Ab_1-x',
    ]) {
      expect(findReelUrl(text), want, reason: text);
    }
    expect(findReelUrl('https://www.instagram.com/p/XYZ/'), 'https://www.instagram.com/p/XYZ/');
    for (final text in [
      null, '', '그냥 글', 'https://youtube.com/shorts/abc',
      'https://www.instagram.com/some.user/', 'https://www.instagram.com/share/reel/Zz9/',
    ]) {
      expect(findReelUrl(text), isNull, reason: '$text');
    }
  });

  test('서버 결과를 가게로 바꾼다', () {
    final job = AnalyzeJob.fromJson({
      'success': true, 'job_id': 'j', 'status': 'done', 'poll_after_ms': null,
      'result': {
        'thumbnail_url': 'https://img/x.jpg',
        'restaurants': [
          {
            'data': {'name': '가나국수', 'location': '연남', 'menu': ['국수 9,000원', null], 'category': '한식'},
            'coordinates': {'lat': 37.5, 'lng': 126.9, 'full_address': '서울 마포구', 'place_id': '77', 'rating': '4.5', 'review_count': 10, 'phone': '02-1', 'naver_category': '한식>국수'},
          },
          {'data': {'name': '가나국수'}, 'coordinates': {'place_id': '77', 'lat': 37.5, 'lng': 126.9}},
          {'data': {'name': '바사식당', 'location': '연남동'}, 'coordinates': null},
          {'data': {'name': ' '}, 'coordinates': null},
        ],
      },
    }, reelUrl: reel);
    expect(job.places.map((p) => p.name), ['가나국수', '바사식당']); // 같은 곳과 이름 없는 것은 뺀다
    final p = job.places.first;
    expect((p.id, p.address, p.rating, p.reviewCount, p.menu.length), ('n:77', '서울 마포구', 4.5, 10, 1));
    expect((p.reelUrl, p.thumbnailUrl), (reel, 'https://img/x.jpg'));
    expect((p.phone, p.kind), ('02-1', '국수'));
    expect(job.places.last.located, isFalse);
    expect(Place.fromJson(jsonDecode(jsonEncode(p.toJson())))!.toJson(), p.toJson());
  });

  test('매칭 정보를 읽고, 동네 좌표만 온 가게는 위치를 모르는 것으로 본다', () {
    final places = placesFrom([
      {
        'data': {'name': '사아돈카츠 연남점'},
        'coordinates': {'lat': 37.5, 'lng': 126.9, 'full_address': '서울 마포구', 'place_id': '31'},
        'match': {
          'confidence': 'low', 'reason': 'branches', 'query': {'name': '사아돈카츠', 'location': null},
          'candidates': [
            {'name': '사아돈카츠 연남점', 'full_address': '서울 마포구', 'lat': 37.5, 'lng': 126.9, 'place_id': '31', 'location_match': true},
            {'name': '사아돈카츠 홍대점', 'full_address': '서울 마포구 서교동', 'lat': 37.6, 'lng': 126.9, 'place_id': null, 'location_match': false},
            '이상한 값',
          ],
        },
      },
      {
        'data': {'name': '바사식당', 'location': '연남동'},
        'coordinates': {'lat': 37.5, 'lng': 126.9, 'full_address': '긴 동네 주소'},
        'match': {'confidence': 'none', 'reason': 'area_only', 'query': {'name': '바사식당', 'location': '연남동'}, 'candidates': []},
      },
    ]);
    final m = places.first.match!;
    expect((places.first.needsCheck, m.name, m.area), (true, '사아돈카츠', null));
    expect(m.candidates.map((c) => (c.place.id, c.inArea)), [('n:31', true), ('t:사아돈카츠 홍대점|서울 마포구 서교동', false)]);
    expect(m.candidates.first.place.id, places.first.id);
    expect((places.last.located, places.last.address, places.last.needsCheck), (false, '연남동', false));
    expect(places.first.copyWith(visited: true).match, isNull);
  });

  test('고른 후보를 서버가 받는 모양으로 보낸다', () async {
    late http.Request seen;
    final api = HttpReelApi('http://server', client: MockClient((r) async {
      seen = r;
      return json({'success': true, 'restaurants': [
        {'data': {'name': hongdae.name, 'menu': ['우동 8,000원']}, 'coordinates': {'place_id': '32', 'rating': 4.2}},
      ]});
    }));
    final p = await api.details(hongdae);
    expect((p.placeId, p.rating, p.menu.single.name, p.menu.single.price), ('32', 4.2, '우동', '8,000원'));
    expect(seen.url.path, '/places/details');
    expect(jsonDecode(seen.body), {
      'name': hongdae.name, 'full_address': hongdae.address, 'lat': 37.55, 'lng': 126.92, 'place_id': null, 'category': '일식',
    });
  });

  test('서버가 모르는 단계 상태를 보내도 죽지 않는다', () {
    final job = AnalyzeJob.fromJson({
      'job_id': 'j', 'status': 'running',
      'stages': [{'key': 'fetch', 'label': '가', 'state': 'later'}],
    }, reelUrl: reel);
    expect(job.stages.single.state, StageState.pending);
  });

  test('요청에 토큰과 위치를 싣고, 표준 실패를 ApiError 로 던진다', () async {
    late http.Request seen;
    final api = HttpReelApi('http://server/', token: 't', client: MockClient((r) async {
      seen = r;
      return json({'success': false, 'code': 'server_busy', 'message': '바빠요', 'retryable': true, 'retry_after': 15}, 429);
    }));
    await expectLater(
      api.startJob(reel, at: (lat: 1, lng: 2)),
      throwsA(isA<ApiError>()
          .having((e) => e.code, 'code', 'server_busy')
          .having((e) => e.message, 'message', '바빠요')
          .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 15))),
    );
    expect(seen.url.toString(), 'http://server/analyze/jobs');
    expect(seen.headers['X-API-Token'], 't');
    expect(jsonDecode(seen.body), {'url': reel, 'user_lat': 1, 'user_lng': 2});
  });

  test('연결 실패와 JSON 이 아닌 답도 ApiError 로 바꾼다', () async {
    ReelApi api(MockClientHandler h) => HttpReelApi('http://server', client: MockClient(h));
    await expectLater(api((_) async => throw http.ClientException('x')).getJob('j', url: reel),
        throwsA(ApiError.network));
    await expectLater(api((_) async => http.Response('<html>', 502)).getJob('j', url: reel),
        throwsA(ApiError.unexpected));
  });

  test('메뉴와 값을 나눈다', () {
    final line = MenuItem.line('비빔 국수 13,000원');
    expect((line.name, line.price), ('비빔 국수', '13,000원'));
    expect(MenuItem.line('오늘의 메뉴').price, isNull);
    expect(areaOf('경상남도 김해시 장유로334번길 30'), '경남 김해시');
    expect(areaOf('서울특별시 중구 창경궁로 62-29'), '서울 중구');
    expect((areaOf('연남동'), areaOf(null)), ('연남동', null));
    expect(ratingText(const Place(name: '가', reviewCount: 10350)), '리뷰 10,350');
    expect(thousands(1234567), '1,234,567');
  });

  test('메뉴는 예전 글자와 새 구조를 모두 읽는다', () {
    final p = Place.fromApi({
      'data': {'name': '가', 'menu': ['회 1원'], 'menu_items': [
        {'name': '모둠회', 'price': '48,000원', 'image': 'https://img/a.jpg', 'signature': true, 'note': null,
          'sizes': [{'label': '소', 'price': '48,000원'}, {'label': '대', 'price': null}]},
        {'price': '이름 없음'},
      ]},
    })!;
    final m = p.menu.single;
    expect((m.name, m.image, m.signature, m.sizes.single), ('모둠회', 'https://img/a.jpg', true, (label: '소', price: '48,000원')));
    expect(Place.fromJson({'name': '가', 'menu': ['국수 9,000원', '물회']})!.menu.map((m) => m.price), ['9,000원', null]);
  });
}
