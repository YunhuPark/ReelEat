import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reeleat/core/api.dart';
import 'package:reeleat/core/models.dart';
import 'package:reeleat/core/naver_map.dart';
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
            'coordinates': {'lat': 37.5, 'lng': 126.9, 'full_address': '서울 마포구', 'place_id': '77', 'rating': 4.5, 'naver_category': '한식>국수'},
          },
          {'data': {'name': '가나국수'}, 'coordinates': {'full_address': '서울 마포구', 'lat': 37.5, 'lng': 126.9}},
          {'data': {'name': '바사식당', 'location': '연남동'}, 'coordinates': null},
          {'data': {'name': ' '}, 'coordinates': null},
        ],
      },
    }, reelUrl: reel);
    expect(job.places.map((p) => p.name), ['가나국수', '바사식당']); // 같은 곳과 이름 없는 것은 뺀다
    final p = job.places.first;
    expect((p.id, p.address, p.kind), ('가나국수|서울 마포구', '서울 마포구', '국수'));
    expect((p.reelUrl, p.thumbnailUrl), (reel, 'https://img/x.jpg'));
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
    expect(m.candidates.map((c) => (c.place.id, c.inArea)), [('사아돈카츠 연남점|서울 마포구', true), ('사아돈카츠 홍대점|서울 마포구 서교동', false)]);
    expect(m.candidates.first.place.id, places.first.id);
    expect((places.last.located, places.last.address, places.last.needsCheck), (false, '연남동', false));
    expect(places.first.copyWith(visited: true).match, isNull);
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

  test('이름으로 찾을 때 릴스에서 읽은 지역도 보낸다', () async {
    final sent = <Object?>[];
    final api = HttpReelApi('http://server', client: MockClient((r) async {
      sent.add((jsonDecode(r.body) as Map)..removeWhere((k, v) => v == null));
      return json({'success': true, 'restaurants': <Object>[]}, 200);
    }));
    await api.lookup('백산식당', area: '경남 김해시');
    await api.lookup('백산식당', area: '가' * 90);
    await api.lookup('백산식당');
    expect(sent, [
      {'name': '백산식당', 'location': '경남 김해시'},
      {'name': '백산식당', 'location': '가' * 80},
      {'name': '백산식당'},
    ]);
  });

  test('연결 실패와 JSON 이 아닌 답도 ApiError 로 바꾼다', () async {
    ReelApi api(MockClientHandler h) => HttpReelApi('http://server', client: MockClient(h));
    await expectLater(api((_) async => throw http.ClientException('x')).getJob('j', url: reel),
        throwsA(ApiError.network));
    await expectLater(api((_) async => http.Response('<html>', 502)).getJob('j', url: reel),
        throwsA(ApiError.unexpected));
  });

  test('주소를 카드에 적을 만큼 줄인다', () {
    expect(areaOf('경상남도 김해시 장유로334번길 30'), '경남 김해시');
    expect(areaOf('서울특별시 중구 창경궁로 62-29'), '서울 중구');
    expect((areaOf('연남동'), areaOf(null)), ('연남동', null));
  });

  test('네이버지도는 이름과 길 번호까지로 찾는다', () {
    String query(String? address) =>
        NaverMap.webUri(Place(name: '풍덩', address: address)).pathSegments.last;
    expect(query('경상남도 김해시 장유로334번길 30 1층 (대청동)'), '풍덩 경상남도 김해시 장유로334번길 30');
    expect(query('서울특별시 중구 창경궁로 62-29 우래옥'), '풍덩 서울특별시 중구 창경궁로 62-29');
    expect(query('서울 구로구 디지털로 300'), '풍덩 서울 구로구 디지털로 300');
    expect((query('연남동'), query(null)), ('풍덩 연남동', '풍덩'));
    final app = NaverMap.appUri(const Place(name: '풍덩 & 국수', address: '연남동'));
    expect(app.toString(), startsWith('nmap://search?query=%ED'));
    expect(app.toString(), isNot(contains('+')));
    expect(app.queryParameters, {'query': '풍덩 & 국수 연남동', 'appname': 'com.reeleat.reeleat'});
  });

  test('예전에 저장한 가게를 읽고, 네이버에서 받은 메뉴와 별점은 버린다', () {
    final p = Place.fromJson({'name': '가나국수', 'address': '서울 마포구', 'placeId': '1', 'rating': 4.5, 'phone': '02-1',
      'menu': [{'name': '국수', 'image': 'https://img/a.jpg'}], 'visited': true})!;
    expect((p.id, p.visited), (noodle.id, true));
    expect(p.toJson().keys, isNot(anyOf(contains('menu'), contains('rating'), contains('phone'), contains('placeId'))));
  });

  test('서버가 준 원본 링크와 받은 시각을 가게에 담고, 링크가 없으면 지도 검색으로 연다', () {
    final at = DateTime(2026, 1, 1, 9);
    final p = Place.fromApi({
      'data': {'name': '가나국수', 'category': '한식'},
      'coordinates': {'name': '가나국수', 'full_address': '서울 마포구', 'lat': 37.56, 'lng': 126.92,
        'naver_category': '한식>국수', 'link': 'https://naver.me/abc'},
    }, now: at)!;
    expect((p.link, p.naverFetchedAt), ('https://naver.me/abc', at));
    final again = Place.fromJson(jsonDecode(jsonEncode(p.toJson())))!;
    expect((again.link, again.naverFetchedAt), (p.link, p.naverFetchedAt));
    expect(NaverSource(place: p).originalUri, Uri.parse('https://naver.me/abc'));
    expect(NaverSource(place: const Place(name: '가나국수')).originalUri,
        NaverMap.webUri(const Place(name: '가나국수')));
  });

  test('상세는 24시간이 지나면 만료되고, 이름·원본 링크·릴스 주소는 남긴다', () {
    final at = DateTime(2026, 1, 1, 9);
    final p = Place.fromApi({
      'data': {'name': '가나국수'},
      'coordinates': {'name': '가나국수', 'full_address': '서울 마포구', 'lat': 37.56, 'lng': 126.92,
        'naver_category': '한식>국수', 'link': 'https://naver.me/abc'},
    }, now: at, reelUrl: reel)!;
    expect(p.naverDetailsExpired(at.add(const Duration(hours: 23))), isFalse);
    expect(p.naverDetailsExpired(at.add(const Duration(hours: 24))), isTrue);
    final cleared = p.withoutNaverDetails();
    expect((cleared.name, cleared.link, cleared.reelUrl), ('가나국수', 'https://naver.me/abc', reel));
    expect((cleared.address, cleared.lat, cleared.lng, cleared.category, cleared.kind),
        (null, null, null, null, null));
    expect(cleared.needsNaverRefresh, isTrue);
  });
}
