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
  double textScale = 1,
}) async {
  t.view.physicalSize = const Size(390, 844);
  t.view.devicePixelRatio = 1;
  t.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearAllTestValues);
  final app = App(api: api, store: PlaceStore(MemoryKeyValue()), device: device);
  if (onboarded) await app.store.finishOnboarding();
  if (saved.isNotEmpty) await app.store.saveAll(saved);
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
    await tapText(t, '가봤어요');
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

  testWidgets('저장함에서 지우고 되돌린다', (t) async {
    final app = await open(t, api: FakeApi(), saved: [noodle, bakery]);
    await tapText(t, '저장함');
    expect(find.text('가고싶어요 2'), findsOneWidget);
    await tapText(t, '다라빵집');
    await tapText(t, '저장함에서 지우기');
    expect(app.store.places, hasLength(1));
    await tapText(t, '되돌리기');
    expect(app.store.places, hasLength(2));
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
  });
}
