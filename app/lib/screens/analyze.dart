import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/analyze_controller.dart';
import '../core/models.dart';
import '../core/naver_map.dart';
import '../tactile/snapping_sheet.dart';
import '../ui/theme.dart';
import 'results.dart';

/// 앱 안에서 분석 시트를 연다. 저장한 가게 수를 돌려주고, 저장하지 않고 닫으면 null.
Future<int?> openAnalyze(BuildContext context, String url, {String? jobId}) =>
    Navigator.of(context).push<int>(PageRouteBuilder<int>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 1),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      pageBuilder: (context, _, _) => AnalyzeFlow(
        url: url,
        jobId: jobId,
        onClose: (saved) => Navigator.of(context).pop(saved),
      ),
    ));

/// 03 분석 → 04 결과 저장 / 10 못 찾음. 앱 안과 인스타그램 공유 시트가 같이 쓴다.
class AnalyzeFlow extends StatefulWidget {
  const AnalyzeFlow({
    super.key,
    required this.url,
    this.jobId,
    required this.onClose,
    this.fromShare = false,
  });

  final String url;
  final String? jobId;
  final void Function(int? saved) onClose;

  /// 다른 앱에서 공유로 열렸다. 저장한 뒤 확인을 보여 주고 원래 앱으로 돌아간다.
  final bool fromShare;

  @override
  State<AnalyzeFlow> createState() => _AnalyzeFlowState();
}

class _AnalyzeFlowState extends State<AnalyzeFlow> {
  late final App _app = AppScope.of(context);
  late final AnalyzeController _c = AnalyzeController(
    api: _app.api,
    url: widget.url,
    jobId: widget.jobId,
    locate: _app.device.location,
    onJobStarted: (id) => _app.store.keepPending(widget.url, jobId: id),
  );
  bool _started = false;
  bool _closed = false;
  List<Place>? _saved;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    unawaited(_c.start());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _finish(int? saved) {
    if (_closed) return;
    _closed = true;
    widget.onClose(saved);
  }

  /// 결론이 난 릴스는 잊고, 아직 모르는 릴스는 홈에서 이어 볼 수 있게 남긴다.
  Future<void> _dismiss() async {
    if (_saved case final saved?) return _finish(saved.length);
    final settled = _c.phase == AnalyzePhase.done ||
        _c.phase == AnalyzePhase.failed && const {'not_found', 'invalid_url'}.contains(_c.error?.code);
    await (settled ? _app.store.dropPending(widget.url) : _keep());
    _finish(null);
  }

  Future<void> _keep() => _app.store.keepPending(widget.url, jobId: _c.job?.id);

  Future<void> _keepLink() async {
    await _app.store.keepPending(widget.url);
    _finish(null);
  }

  Future<void> _save(List<Place> places, String? listName) async {
    await _app.store.saveAll(places, listName: listName);
    await _app.store.dropPending(widget.url);
    unawaited(HapticFeedback.heavyImpact());
    if (!mounted) return;
    if (widget.fromShare) {
      setState(() => _saved = places);
    } else {
      _finish(places.length);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_dismiss());
      },
      child: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final showResults = _c.phase == AnalyzePhase.done && _saved == null;
          return AnimatedSwitcher(
            duration: Duration(milliseconds: MediaQuery.disableAnimationsOf(context) ? 0 : 260),
            switchInCurve: Curves.easeOutCubic,
            child: showResults
                ? ResultsView(
                    key: const ValueKey('results'),
                    places: _c.places,
                    reelUrl: widget.url,
                    onSave: _save,
                    onClose: _dismiss,
                  )
                : _sheet(),
          );
        },
      ),
    );
  }

  Widget _sheet() {
    final Widget content;
    if (_saved case final saved?) {
      content = _SavedBody(places: saved, onDone: () => _finish(saved.length));
    } else {
      content = switch (_c.phase) {
        AnalyzePhase.running || AnalyzePhase.done =>
          _RunningBody(job: _c.job, fromShare: widget.fromShare, onClose: _dismiss),
        AnalyzePhase.waiting => _WaitingBody(
            message: _c.error?.message ?? '',
            seconds: _c.waitSeconds,
            onStop: _c.stopWaiting,
            onClose: _dismiss,
          ),
        AnalyzePhase.failed =>
          _FailedBody(controller: _c, onKeepLink: _keepLink, onClose: _dismiss),
      };
    }
    return Scaffold(
      key: const ValueKey('sheet'),
      backgroundColor: Colors.transparent,
      body: SnappingSheet(
        detents: const [0.74],
        animateIn: true,
        onDismiss: _dismiss,
        body: const ColoredBox(color: Color(0x66000000)),
        sheet: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight - 26),
                child: IntrinsicHeight(child: content),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.title, this.note, {this.icon = Icons.movie_outlined});

  final String title;
  final String note;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
          width: 52,
          height: 68,
          decoration: BoxDecoration(color: Tone.accentSoft, borderRadius: BorderRadius.circular(12)),
          child: Icon(icon, color: Tone.accent),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              header: true,
              liveRegion: true,
              child: Text(title, style: Type.heading.copyWith(fontSize: 20)),
            ),
            const SizedBox(height: 2),
            Text(note, style: Type.small),
          ]),
        ),
      ]);
}

class _RunningBody extends StatelessWidget {
  const _RunningBody({required this.job, required this.fromShare, required this.onClose});

  final AnalyzeJob? job;
  final bool fromShare;
  final VoidCallback onClose;

  // 첫 응답이 오기 전에도 같은 자리에 같은 모양을 그린다.
  static const _initial = [
    JobStage('fetch', '릴스 불러오기', StageState.active),
    JobStage('caption', '캡션에서 가게 찾기', StageState.pending),
    JobStage('match', '네이버 지도에서 위치 맞추기', StageState.pending),
  ];

  @override
  Widget build(BuildContext context) {
    final queued = job?.status == 'queued';
    final all = job == null || job!.stages.isEmpty ? _initial : job!.stages;
    // 영상 장면 단계는 실제로 거칠 때만 보인다.
    final stages = [
      for (final s in all)
        if (s.key != 'frames' || s.state == StageState.active || s.state == StageState.done) s,
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Head('릴스에서 맛집 찾는 중', queued ? '앞선 분석이 끝나면 바로 시작해요' : '영상에 따라 시간이 조금 걸려요'),
      const SizedBox(height: 20),
      for (final s in stages)
        _StageRow(s, note: s.key == 'caption' && job?.found != null ? '${job!.found}곳 발견' : null),
      const Spacer(),
      const SizedBox(height: 20),
      OutlinedButton(
        onPressed: onClose,
        child: Text(fromShare ? '닫고 인스타 계속 보기' : '닫아두기'),
      ),
      const SizedBox(height: 8),
      const Text('닫아도 분석은 계속돼요. 결과는 홈에서 볼 수 있어요.',
          textAlign: TextAlign.center, style: Type.small),
    ]);
  }
}

class _StageRow extends StatelessWidget {
  const _StageRow(this.stage, {this.note});

  final JobStage stage;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final state = stage.state;
    final active = state == StageState.active;
    final waiting = state == StageState.pending || state == StageState.skipped;
    return Semantics(
      label: '${stage.label}, ${switch (state) {
        StageState.done => '완료',
        StageState.active => '진행 중',
        StageState.failed => '실패',
        _ => '대기',
      }}${note == null ? '' : ', $note'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(children: [
          SizedBox.square(
            dimension: 26,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutBack,
              transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
              child: switch (state) {
                StageState.done => const CircleAvatar(
                    key: ValueKey('done'),
                    backgroundColor: Tone.ok,
                    child: Icon(Icons.check, size: 16, color: Colors.white),
                  ),
                StageState.active => const Padding(
                    key: ValueKey('active'),
                    padding: EdgeInsets.all(2),
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: Tone.accent,
                      backgroundColor: Color(0xFFFED7AA),
                    ),
                  ),
                StageState.failed => const CircleAvatar(
                    key: ValueKey('failed'),
                    backgroundColor: Tone.accentInk,
                    child: Icon(Icons.close, size: 16, color: Colors.white),
                  ),
                _ => Container(
                    key: const ValueKey('pending'),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Tone.edge, width: 2),
                    ),
                  ),
              },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              stage.label,
              style: Type.text.copyWith(
                color: waiting ? Tone.muted : Tone.ink,
                fontWeight: active ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          if (note != null)
            Text(note!, style: Type.small.copyWith(color: Tone.ok, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }
}

class _WaitingBody extends StatelessWidget {
  const _WaitingBody({
    required this.message,
    required this.seconds,
    required this.onStop,
    required this.onClose,
  });

  final String message;
  final int seconds;
  final VoidCallback onStop;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Head('잠시 기다리는 중', message, icon: Icons.hourglass_top),
        const SizedBox(height: 28),
        Text(
          '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}',
          textAlign: TextAlign.center,
          semanticsLabel: '$seconds초 남음',
          style: const TextStyle(
            fontSize: 44,
            fontWeight: FontWeight.w700,
            color: Tone.ink,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 4),
        const Text('시간이 지나면 자동으로 다시 시도해요', textAlign: TextAlign.center, style: Type.small),
        const Spacer(),
        const SizedBox(height: 20),
        OutlinedButton(onPressed: onClose, child: const Text('나중에 확인할게요')),
        TextButton(onPressed: onStop, child: const Text('자동 재시도 멈추기')),
      ]);
}

class _FailedBody extends StatefulWidget {
  const _FailedBody({required this.controller, required this.onKeepLink, required this.onClose});

  final AnalyzeController controller;
  final VoidCallback onKeepLink;
  final VoidCallback onClose;

  @override
  State<_FailedBody> createState() => _FailedBodyState();
}

class _FailedBodyState extends State<_FailedBody> {
  final _name = TextEditingController();

  AnalyzeController get _c => widget.controller;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _lookup() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    FocusScope.of(context).unfocus();
    unawaited(_c.lookup(name));
  }

  @override
  Widget build(BuildContext context) {
    final e = _c.error ?? ApiError.unexpected;
    final notFound = e.code == 'not_found';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Head(
        notFound ? '가게를 못 찾았어요' : '분석하지 못했어요',
        notFound ? '캡션에도, 영상 속 간판에도 가게 이름이 안 보여요' : e.message,
        icon: notFound ? Icons.search_off : Icons.cloud_off,
      ),
      const SizedBox(height: 24),
      if (!notFound && e.retryable) ...[
        FilledButton(onPressed: () => unawaited(_c.start()), child: const Text('다시 시도')),
        const SizedBox(height: 24),
      ],
      const Text('가게 이름을 알면 적어주세요', style: Type.name),
      const SizedBox(height: 8),
      TextField(
        controller: _name,
        enabled: !_c.lookingUp,
        maxLength: 80,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _lookup(),
        decoration: InputDecoration(
          hintText: '예: 가나돈카츠 연남',
          counterText: '',
          helperText: '동네를 같이 적으면 더 정확해요',
          errorText: _c.lookupError?.message,
        ),
      ),
      const SizedBox(height: 12),
      ListenableBuilder(
        listenable: _name,
        builder: (context, _) {
          final onPressed = _c.lookingUp || _name.text.trim().isEmpty ? null : _lookup;
          final label = Text(_c.lookingUp ? '지도에서 찾는 중…' : '이 이름으로 찾기');
          return notFound
              ? FilledButton(onPressed: onPressed, child: label)
              : OutlinedButton(onPressed: onPressed, child: label);
        },
      ),
      const Spacer(),
      const SizedBox(height: 20),
      TextButton(onPressed: widget.onKeepLink, child: const Text('링크만 저장해두기')),
    ]);
  }
}

class _SavedBody extends StatelessWidget {
  const _SavedBody({required this.places, required this.onDone});

  final List<Place> places;
  final VoidCallback onDone;

  Future<void> _openMap(BuildContext context, Place p) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!await NaverMap.open(p)) messenger.showSnackBar(const SnackBar(content: Text('네이버 지도를 열지 못했어요')));
  }

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Spacer(),
        Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0.6, end: 1),
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutBack,
            builder: (_, v, child) => Transform.scale(scale: v, child: child),
            child: const CircleAvatar(
              radius: 36,
              backgroundColor: Tone.ok,
              child: Icon(Icons.check, size: 38, color: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Semantics(
          liveRegion: true,
          child: Text('${places.length}곳을 저장했어요', textAlign: TextAlign.center, style: Type.title),
        ),
        const SizedBox(height: 6),
        const Text('ReelEat 앱을 열면 볼 수 있어요', textAlign: TextAlign.center, style: Type.small),
        const Spacer(),
        const SizedBox(height: 20),
        const Text('네이버 지도에도 저장하려면, 열린 가게에서 저장을 눌러주세요',
            textAlign: TextAlign.center, style: Type.small),
        const SizedBox(height: 8),
        for (final p in places)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FilledButton.icon(
              onPressed: () => unawaited(_openMap(context, p)),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text(places.length == 1 ? '네이버 지도에도 저장' : '${p.name} 네이버 지도에 저장',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        OutlinedButton(onPressed: onDone, child: const Text('인스타로 돌아가기')),
      ]);
}
