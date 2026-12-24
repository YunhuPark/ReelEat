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
            'coordinates': {'lat': 37.5, 'lng': 126.9, 'full_address': '서울 마포구', 'place_id': '77', 'rating': '4.5', 'review_count': 10},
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
    expect(job.places.last.located, isFalse);
    expect(Place.fromJson(jsonDecode(jsonEncode(p.toJson())))!.toJson(), p.toJson());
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
    expect(splitMenu('비빔 국수 13,000원'), ('비빔 국수', '13,000원'));
    expect(splitMenu('오늘의 메뉴'), ('오늘의 메뉴', null));
    expect(thousands(1234567), '1,234,567');
  });
}
