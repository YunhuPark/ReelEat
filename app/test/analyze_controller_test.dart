import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:reeleat/core/analyze_controller.dart';
import 'package:reeleat/core/models.dart';

import 'fakes.dart';

const busy = ApiError('server_busy', '바빠요', retryable: true, retryAfter: Duration(seconds: 3));
const lost = ApiError('job_not_found', '없어요');

void main() {
  AnalyzeController make(FakeApi api, {String? jobId, void Function(String)? onJob}) {
    final c = AnalyzeController(api: api, url: reel, jobId: jobId, onJobStarted: onJob);
    addTearDown(c.dispose);
    return c;
  }

  // testWidgets 는 시간을 가짜로 흘려 준다.
  testWidgets('작업을 만들고 끝날 때까지 물어본다', (t) async {
    final api = FakeApi(starts: [running('a')], polls: [running('a'), done('a', [noodle])]);
    final jobs = <String>[];
    final c = make(api, onJob: jobs.add);
    unawaited(c.start());
    await t.pump();
    expect(c.phase, AnalyzePhase.running);
    await t.pump(const Duration(seconds: 1));
    expect(c.phase, AnalyzePhase.running);
    await t.pump(const Duration(seconds: 1));
    expect((c.phase, c.places.single.name, jobs.single, api.startCalls), (AnalyzePhase.done, '가나국수', 'a', 1));
  });

  testWidgets('잠깐 끊긴 연결은 견디고, 계속 끊기면 알린다', (t) async {
    final ok = make(FakeApi(starts: [running('a')], polls: [ApiError.network, ApiError.network, ApiError.network, done('a', [noodle])]));
    final bad = make(FakeApi(starts: [running('a')], polls: [ApiError.network]));
    unawaited(ok.start());
    unawaited(bad.start());
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(ok.phase, AnalyzePhase.done);
    expect((bad.phase, bad.error!.code), (AnalyzePhase.failed, 'network'));
  });

  testWidgets('서버가 작업을 잊으면 한 번만 새로 만든다', (t) async {
    final api = FakeApi(starts: [running('a'), running('b')], polls: [lost, lost]);
    final c = make(api);
    unawaited(c.start());
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect((api.startCalls, c.phase, c.error!.code), (2, AnalyzePhase.failed, 'job_not_found'));
  });

  testWidgets('바쁘다고 하면 초를 세고 두 번까지 스스로 다시 한다', (t) async {
    final api = FakeApi(starts: [busy]);
    final c = make(api);
    unawaited(c.start());
    await t.pump();
    expect((c.phase, c.waitSeconds), (AnalyzePhase.waiting, 3));
    await t.pump(const Duration(seconds: 1));
    expect(c.waitSeconds, 2);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect((api.startCalls, c.phase), (3, AnalyzePhase.failed));
  });

  testWidgets('자동 재시도를 멈추면 더 부르지 않는다', (t) async {
    final api = FakeApi(starts: [busy]);
    final c = make(api);
    unawaited(c.start());
    await t.pump();
    c.stopWaiting();
    await t.pump(const Duration(seconds: 10));
    expect((api.startCalls, c.phase), (1, AnalyzePhase.failed));
  });

  testWidgets('닫아 둔 작업은 이어서 보고, 실패했던 작업은 새로 만든다', (t) async {
    final live = FakeApi(polls: [done('old', [noodle])]);
    final c = make(live, jobId: 'old');
    await c.start();
    expect((live.startCalls, live.polledIds.single, c.phase), (0, 'old', AnalyzePhase.done));

    final dead = FakeApi(starts: [done('new', [noodle])], polls: [failed('old', ApiError.unexpected)]);
    final d = make(dead, jobId: 'old');
    await d.start();
    expect((dead.startCalls, d.phase), (1, AnalyzePhase.done));
  });

  testWidgets('못 찾으면 이름으로 찾아 결과로 넘어간다', (t) async {
    const none = ApiError('place_not_found', '못 찾았어요');
    final api = FakeApi(
      starts: [failed('a', const ApiError('not_found', '없음'))],
      lookups: [none, [noodle]],
    );
    final c = make(api);
    await c.start();
    expect(c.error!.code, 'not_found');
    await c.lookup('가나');
    expect((c.phase, c.lookupError!.code), (AnalyzePhase.failed, 'place_not_found'));
    await c.lookup('가나국수');
    expect((c.phase, c.places.single.name), (AnalyzePhase.done, '가나국수'));
  });

  testWidgets('화면을 닫으면 더 묻지 않는다', (t) async {
    final api = FakeApi(starts: [running('a')], polls: [running('a')]);
    final c = AnalyzeController(api: api, url: reel);
    unawaited(c.start());
    await t.pump();
    c.dispose();
    await t.pump(const Duration(seconds: 5));
    expect(api.pollCalls, 0);
  });
}
