import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeleat/core/models.dart';
import 'package:reeleat/core/store.dart';

import 'fakes.dart';

void main() {
  late MemoryKeyValue kv;
  late PlaceStore store;
  var clock = DateTime(2026, 1, 1);
  setUp(() {
    kv = MemoryKeyValue();
    clock = DateTime(2026, 1, 1);
    store = PlaceStore(kv, now: () => clock = clock.add(const Duration(minutes: 1)));
  });

  test('저장하고 다시 켜도 순서와 내용이 남는다', () async {
    await store.saveAll([noodle, bakery], listName: '서울');
    final again = PlaceStore(kv);
    await again.load();
    expect(again.places.map((p) => p.name), ['가나국수', '다라빵집']);
    expect(again.listNames, ['서울']);
  });

  test('다시 저장해도 두 번 들어가지 않고 가봤어요와 리스트가 남는다', () async {
    await store.saveAll([noodle], listName: '서울');
    await store.setVisited(noodle.id, true);
    await store.saveAll([noodle, bakery]);
    expect(store.places, hasLength(2));
    final p = store.byId(noodle.id)!;
    expect((p.visited, p.listName), (true, '서울'));
  });

  test('지웠다 되돌리면 제자리로 온다', () async {
    await store.saveAll([noodle]);
    await store.saveAll([bakery]);
    await store.saveAll([unknown]);
    final p = store.byId(bakery.id)!;
    await store.remove(p.id);
    expect(store.places, hasLength(2));
    await store.restore(p);
    await store.restore(p);
    expect(store.places.map((p) => p.name), ['바사식당', '다라빵집', '가나국수']);
  });

  test('공유 시트가 따로 저장한 것을 앱이 덮어쓰지 않는다', () async {
    await store.load();
    final share = PlaceStore(kv);
    await share.saveAll([noodle]);
    await store.saveAll([bakery]);
    expect(store.places, hasLength(2));
  });

  test('동시에 여러 번 저장해도 하나도 잃지 않는다', () async {
    await Future.wait([
      store.saveAll([noodle]), store.saveAll([bakery]), store.saveAll([unknown]), store.keepPending(reel),
    ]);
    final again = PlaceStore(kv);
    await again.load();
    expect((again.places.length, again.pending.length), (3, 1));
  });

  test('깨진 값은 따로 남기고 빈 목록으로 시작한다', () async {
    kv.values[PlaceStore.placesKey] = '{깨짐';
    await store.saveAll([noodle]);
    expect(store.places, hasLength(1));
    expect(kv.values['${PlaceStore.placesKey}.broken'], '{깨짐');
  });

  test('같은 릴스는 한 번만 기다리고, 본 클립보드는 다시 권하지 않는다', () async {
    await store.keepPending(reel);
    await store.keepPending(reel, jobId: 'j');
    expect(store.pending.single.jobId, 'j');
    expect(store.freshClip(reel), isNull);
    await store.dropPending(reel);
    expect(store.freshClip(reel), reel);
    await store.markClipSeen(reel);
    expect(store.freshClip(reel), isNull);
  });

  test('24시간이 지난 네이버 상세는 지우고 이름과 원본 링크는 남긴다', () async {
    final fetched = DateTime(2026, 1, 1, 9);
    final p = Place(
      name: '가나국수', category: '한식', kind: '국수', address: '서울 마포구',
      lat: 37.56, lng: 126.92, link: 'https://naver.me/x', reelUrl: reel, naverFetchedAt: fetched,
    );
    kv.values[PlaceStore.placesKey] = jsonEncode([p.toJson()]);

    final before = PlaceStore(kv, now: () => fetched.add(const Duration(hours: 23)));
    await before.load();
    expect(before.places.single.located, isTrue);
    expect(before.places.single.address, '서울 마포구');

    final after = PlaceStore(kv, now: () => fetched.add(const Duration(hours: 24)));
    await after.load();
    final kept = after.places.single;
    expect((kept.name, kept.link, kept.reelUrl), ('가나국수', 'https://naver.me/x', reel));
    expect((kept.address, kept.category, kept.kind, kept.lat, kept.lng), (null, null, null, null, null));
    expect(kept.needsNaverRefresh, isTrue);
    // 기기에도 지운 모양으로 다시 쓴다
    expect(kv.values[PlaceStore.placesKey], isNot(contains('서울 마포구')));
  });

  test('다시 불러온 상세로 채우고 이름·리스트·가봤어요·원본 링크는 그대로 둔다', () async {
    final old = Place(
      name: '가나국수', link: 'https://naver.me/x', reelUrl: reel, listName: '서울', visited: true,
      savedAt: DateTime(2026, 1, 1), naverFetchedAt: DateTime(2026, 1, 2),
    );
    kv.values[PlaceStore.placesKey] = jsonEncode([old.toJson()]);
    await store.load();
    final fresh = Place.fromApi({
      'data': {'name': '가나국수'},
      'coordinates': {'name': '가나국수', 'full_address': '서울 마포구', 'lat': 37.56, 'lng': 126.92,
        'category': '한식', 'naver_category': '한식>국수', 'link': 'https://naver.me/y'},
    }, reelUrl: reel, now: DateTime(2026, 1, 2, 1))!;
    final updated = await store.refreshDetails(store.places.single, fresh);
    expect(updated, isNotNull);
    expect((updated!.name, updated.address, updated.kind, updated.located), ('가나국수', '서울 마포구', '국수', true));
    expect((updated.listName, updated.visited, updated.link, updated.reelUrl),
        ('서울', true, 'https://naver.me/x', reel));
    expect(store.places, hasLength(1));
    expect(store.places.single.address, '서울 마포구');
  });
}
