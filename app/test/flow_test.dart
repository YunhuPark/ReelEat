import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reeleat/app.dart';
import 'package:reeleat/core/device.dart';
import 'package:reeleat/core/models.dart';
import 'package:reeleat/core/store.dart';
import 'package:reeleat/main.dart';

import 'fakes.dart';

Future<App> open(
  WidgetTester t, {
  required FakeApi api,
  Device device = const FakeDevice(),
  bool onboarded = true,
  List<Place> saved = const [],
  String route = '/',
  KeyValue? stored,
  double textScale = 1,
}) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  final app = App(api: api, store: PlaceStore(stored ?? MemoryKeyValue()), device: device);
  if (onboarded) await app.store.finishOnboarding();
  if (saved.isNotEmpty) await app.store.saveAll(saved);
  await t.pumpWidget(const SizedBox()); // 한 테스트에서 두 번 열 때 앞의 앱이 남지 않게
  await t.pumpWidget(ReelEatApp(app: app, route: route));
  await settle(t);
  return app;
}

/// 도는 표시가 있으면 pumpAndSettle 이 끝나지 않으므로 정해진 만큼만 흘린다.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> tapText(WidgetTester t, String text) async {
  await t.ensureVisible(find.text(text));
  await t.tap(find.text(text));
  await settle(t);
}

Future<void> submitLink(WidgetTester t, String text) async {
  await t.enterText(find.byType(TextField), text);
  await t.testTextInput.receiveAction(TextInputAction.go);
  await settle(t);
}

void main() {
  testWidgets('온보딩을 마치면 홈으로 간다', (t) async {
    final app = await open(t, api: FakeApi(), onboarded: false);
    await tapText(t, '위치 없이 시작하기');
    expect(app.store.onboarded, isTrue);
    expect(find.text('아직 저장한 맛집이 없어요'), findsOneWidget);
  });

  testWidgets('링크 → 분석 → 골라 저장 → 상세 → 가봤어요', (t) async {
    final api = FakeApi(starts: [running('a')], polls: [running('a'), running('a'), done('a', [noodle, bakery, unknown])]);
    final app = await open(t, api: api);
    await submitLink(t, '아무 글');
    expect(find.text('인스타그램 릴스 링크를 붙여넣어 주세요'), findsOneWidget);
    expect(api.startCalls, 0);

    await submitLink(t, '$reel?igsh=1');
    expect(find.text('릴스에서 맛집 찾는 중'), findsOneWidget);
    expect(find.text('영상 장면에서 간판 읽기'), findsNothing);
    expect(app.store.pending.single.jobId, 'a');
    await settle(t);
    await settle(t);
    expect(find.text('이 릴스에서 3곳을 찾았어요'), findsOneWidget);
    expect(find.text('지도에서 위치를 못 찾았어요'), findsOneWidget);
    final chip = t.renderObject<RenderParagraph>(find.text('가고싶어요'));
    expect(chip.text.style!.color, Colors.white); // 고른 칩은 검은 바탕에 흰 글자
    await tapText(t, '다라빵집');
    await tapText(t, '1곳 저장하기');
    expect(app.store.places.single.name, '가나국수');
    expect(app.store.pending, isEmpty);

    await tapText(t, '가나국수');
    expect(find.text('네이버지도에서 보기'), findsOneWidget);
    expect(find.text('9,000원'), findsOneWidget);
    await tapText(t, '가봤나요?');
    expect(find.text('가봤어요'), findsOneWidget);
    expect(app.store.places.single.visited, isTrue);
  });

  testWidgets('분석 중에 닫으면 홈에 남고, 누르면 이어서 본다', (t) async {
    final api = FakeApi(starts: [running('a')], polls: [running('a')]);
    final app = await open(t, api: api);
    await submitLink(t, reel);
    await tapText(t, '닫아두기');
    expect(find.text('분석을 맡긴 릴스'), findsOneWidget);
    await tapText(t, '분석을 맡긴 릴스');
    expect((api.startCalls, api.polledIds.toSet().single), (1, 'a'));
    await t.tapAt(const Offset(195, 60)); // 시트 바깥
    await settle(t);
    expect(find.text('닫아두기'), findsNothing);
    await t.tap(find.byTooltip('목록에서 지우기'));
    await settle(t);
    expect(app.store.pending, isEmpty);
  });

  testWidgets('못 찾으면 이름으로 찾고, 링크만 남길 수도 있다', (t) async {
    final api = FakeApi(starts: [failed('a', const ApiError('not_found', '없음'))], lookups: [[noodle]]);
    final app = await open(t, api: api);
    await submitLink(t, reel);
    expect(find.text('가게를 못 찾았어요'), findsOneWidget);
    await tapText(t, '링크만 저장해두기');
    expect(app.store.pending.single.jobId, isNull);
    await tapText(t, '링크만 저장한 릴스');
    await t.enterText(find.byType(TextField).last, '가나국수');
    await settle(t);
    await tapText(t, '이 이름으로 찾기');
    expect(find.text('이 릴스에서 1곳을 찾았어요'), findsOneWidget);
  });

  testWidgets('지점이 여럿이면 확인을 받고, 고른 지점을 저장한다', (t) async {
    const full = Place(name: '사아돈카츠 홍대점', address: '서울 마포구 서교동', lat: 37.55, lng: 126.92, placeId: '32', menu: [MenuItem('우동', price: '8,000원')]);
    final api = FakeApi(starts: [done('a', [branches])], detail: [full]);
    final app = await open(t, api: api);
    await submitLink(t, reel);
    expect(find.text('사아돈카츠'), findsOneWidget); // 지점 이름을 단정하지 않는다
    expect(find.textContaining('12,000원'), findsNothing);
    expect(find.text('저장할 곳을 골라주세요'), findsOneWidget);

    await tapText(t, '사아돈카츠');
    expect(find.text('어느 지점인가요?'), findsOneWidget);
    expect(find.text('릴스에 나온 지역이에요'), findsOneWidget);
    await t.pageBack();
    await settle(t);
    expect(find.text('저장할 곳을 골라주세요'), findsOneWidget); // 그냥 닫으면 그대로

    await tapText(t, '사아돈카츠');
    await tapText(t, '사아돈카츠 홍대점');
    await tapText(t, '이 가게로 고르기');
    expect(api.asked.single.name, '사아돈카츠 홍대점');
    expect(find.textContaining('우동 8,000원'), findsOneWidget);

    await tapText(t, '다른 지점으로 바꾸기'); // 마음이 바뀌어도 다시 고를 수 있다
    await tapText(t, '사아돈카츠 연남점');
    await t.pageBack();
    await settle(t);
    await tapText(t, '1곳 저장하기');
    expect((app.store.places.single.id, app.store.places.single.reelUrl), ('n:32', branches.reelUrl));
  });

  testWidgets('첫 후보는 다시 묻지 않고, 상세를 못 받아도 고를 수 있다', (t) async {
    final api = FakeApi(starts: [done('a', [branches])], detail: [ApiError.network]);
    final app = await open(t, api: api);
    await submitLink(t, reel);
    await tapText(t, '사아돈카츠');
    await tapText(t, '이 가게로 고르기');
    expect(api.asked, isEmpty);
    expect(find.textContaining('로스카츠 12,000원'), findsOneWidget);
    await tapText(t, '다른 지점으로 바꾸기');
    await tapText(t, '사아돈카츠 홍대점');
    await tapText(t, '이 가게로 고르기');
    await tapText(t, '1곳 저장하기');
    expect(app.store.places.single.name, '사아돈카츠 홍대점');
  });

  testWidgets('지도에 없으면 이름으로 직접 찾아 바꾼다', (t) async {
    const lost = Place(name: '바사식당', address: '연남동', match: PlaceMatch(level: MatchLevel.none, name: '바사식당', area: '연남동'));
    final api = FakeApi(starts: [done('a', [noodle, lost])],
        lookups: [const ApiError('place_not_found', '그런 가게가 없어요'), [branches]]);
    final app = await open(t, api: api, textScale: 1.6);
    await submitLink(t, reel);
    await tapText(t, '이름으로 직접 찾기');
    expect(find.text('어떤 가게인가요?'), findsOneWidget);
    expect(find.text('이 가게로 고르기'), findsNothing);
    await t.enterText(find.byType(TextField).last, '사아돈카츠');
    await settle(t);
    await tapText(t, '이 이름으로 찾기');
    expect(find.text('그런 가게가 없어요'), findsOneWidget);
    await tapText(t, '이 이름으로 찾기');
    expect(find.text('어느 지점인가요?'), findsOneWidget);
    await tapText(t, '이 가게로 고르기');
    await tapText(t, '2곳 저장하기');
    expect(app.store.places.map((p) => p.name), ['가나국수', '사아돈카츠 연남점']);
  });

  testWidgets('저장함에서 지우고 되돌린다', (t) async {
    final app = await open(t, api: FakeApi(), saved: [noodle, bakery]);
    await tapText(t, '저장함');
    expect(find.text('저장한 맛집 2곳'), findsOneWidget);
    await tapText(t, '다라빵집');
    await t.tap(find.byTooltip('더 보기'));
    await settle(t);
    await tapText(t, '저장함에서 지우기');
    expect(app.store.places, hasLength(1));
    await tapText(t, '되돌리기');
    expect(app.store.places, hasLength(2));
  });

  testWidgets('저장함에서 골라 보고, 다녀온 곳은 뒤로 간다', (t) async {
    final app = await open(t, api: FakeApi(), saved: [noodle, bakery]);
    await tapText(t, '저장함');
    expect(find.text('가봤어요'), findsNothing); // 다녀온 곳이 없으면 고를 단추도 없다
    await app.store.setVisited(noodle.id, true);
    await settle(t);
    double x(String name) => t.getTopLeft(find.text(name)).dx;
    expect(x('다라빵집') < x('가나국수'), isTrue);
    await tapText(t, '한식');
    expect((find.text('가나국수').evaluate().length, find.text('다라빵집').evaluate().length), (1, 0));
    await tapText(t, '카페/디저트');
    expect(find.text('다라빵집'), findsOneWidget);
    await tapText(t, '카페/디저트'); // 다시 누르면 전체
    expect(find.text('가나국수'), findsOneWidget);
  });

  testWidgets('예전에 저장한 가게는 열 때 메뉴를 새로 받는다', (t) async {
    const fresh = Place(name: '가나국수', placeId: '1', phone: '02-1', menu: [
      MenuItem('물국수', price: '8,000원', signature: true),
      MenuItem('모둠', price: '1원', sizes: [(label: '소', price: '10,000원'), (label: '대', price: '20,000원')]),
      MenuItem('셋'), MenuItem('넷'), MenuItem('다섯'),
    ]);
    final api = FakeApi(detail: [fresh]);
    final kv = MemoryKeyValue()
      ..values[PlaceStore.placesKey] = '[{"name":"가나국수","placeId":"1","menu":["비빔국수"],"visited":true}]';
    final app = await open(t, api: api, stored: kv);
    await tapText(t, '가나국수');
    expect(find.text('물국수'), findsOneWidget);
    expect(find.text('대표'), findsOneWidget);
    expect(find.text('대 20,000원'), findsOneWidget);
    expect(find.text('전화'), findsOneWidget);
    expect(find.text('다섯'), findsNothing);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await settle(t);
    await t.tap(find.text('메뉴 1개 더 보기'));
    await settle(t);
    expect(find.text('다섯'), findsOneWidget);
    expect((app.store.places.single.visited, api.asked.length), (true, 1));
    await t.tap(find.byTooltip('뒤로'));
    await settle(t);
    await tapText(t, '가나국수');
    expect(api.asked, hasLength(1)); // 방금 받았으면 다시 묻지 않는다
  });

  testWidgets('복사한 릴스를 권하고, 거절하면 다시 묻지 않는다', (t) async {
    final app = await open(t, api: FakeApi(), device: const FakeDevice(clip: reel, here: (lat: 37.5, lng: 126.9)), saved: [noodle]);
    expect(find.text('복사한 릴스 링크가 있어요'), findsOneWidget);
    expect(find.textContaining('km'), findsOneWidget);
    await tapText(t, '괜찮아요');
    expect(app.store.freshClip(reel), isNull);
  });

  testWidgets('공유로 열면 바로 분석하고 저장한 뒤 닫힌다', (t) async {
    final calls = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      calls.add(c.method);
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final api = FakeApi(starts: [running('a')], polls: [done('a', [noodle])]);
    final app = await open(t, api: api, route: '/share?text=${Uri.encodeComponent('이거 봐 $reel?igsh=x&y=1')}');
    await settle(t);
    await tapText(t, '1곳 저장하기');
    expect(find.text('1곳을 저장했어요'), findsOneWidget);
    expect(app.store.places, hasLength(1));
    expect(calls, isNot(contains('SystemNavigator.pop')));
    await tapText(t, '인스타로 돌아가기');
    expect(calls, contains('SystemNavigator.pop'));
  });

  testWidgets('릴스가 아닌 글을 공유하면 알려 준다', (t) async {
    final api = FakeApi();
    await open(t, api: api, route: '/share?text=hello');
    expect(find.text('릴스 링크가 아니에요'), findsOneWidget);
    expect(api.startCalls, 0);
  });

  testWidgets('글자를 크게 해도 넘치지 않는다', (t) async {
    await open(t, api: FakeApi(), onboarded: false, textScale: 1.6);
    await tapText(t, '위치 없이 시작하기');
    final api = FakeApi(starts: [running('a')], polls: [done('a', [noodle, unknown])]);
    await open(t, api: api, saved: [bakery], textScale: 1.6);
    await submitLink(t, reel);
    await settle(t);
    await tapText(t, '1곳 저장하기');
    await tapText(t, '저장함');
    await tapText(t, '다라빵집');
    expect(find.text('네이버지도에서 보기'), findsOneWidget);
  });
}
