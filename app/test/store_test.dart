import 'package:flutter_test/flutter_test.dart';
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
}
