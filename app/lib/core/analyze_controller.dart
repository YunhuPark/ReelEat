import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';

enum AnalyzePhase {
  running,

  /// 서버가 바쁘다. [AnalyzeController.waitSeconds] 뒤에 스스로 다시 시도한다.
  waiting,
  failed,
  done,
}

/// 릴스 하나를 분석하는 동안의 상태. 작업을 만들고, 끝날 때까지 물어보고, 필요하면 다시 시도한다.
class AnalyzeController extends ChangeNotifier {
  AnalyzeController({
    required this.api,
    required this.url,
    this._jobId,
    this.locate,
    this.onJobStarted,
    this.maxAutoRetries = 2,
  });

  final ReelApi api;
  final String url;

  /// 가까운 지점을 고르는 데 쓴다. 권한이 없으면 null 을 준다.
  final Future<LatLng?> Function()? locate;
  final void Function(String jobId)? onJobStarted;
  final int maxAutoRetries;

  static const _maxMisses = 3;

  AnalyzePhase phase = AnalyzePhase.running;
  AnalyzeJob? job;
  ApiError? error;
  List<Place> places = const [];
  int waitSeconds = 0;

  bool lookingUp = false;
  ApiError? lookupError;

  String? _jobId;
  int _autoRetries = 0;
  int _run = 0;
  bool _disposed = false;
  Timer? _timer;
  Completer<void>? _sleeping;

  bool _stale(int run) => _disposed || run != _run;

  void _update(void Function() change) {
    if (_disposed) return;
    change();
    notifyListeners();
  }

  Future<void> _sleep(Duration d) {
    _wake();
    final c = _sleeping = Completer<void>();
    _timer = Timer(d, _wake);
    return c.future;
  }

  void _wake() {
    _timer?.cancel();
    final c = _sleeping;
    _sleeping = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// 처음 시작하거나, 사용자가 다시 시도를 눌렀을 때.
  Future<void> start() {
    _autoRetries = 0;
    return _attempt();
  }

  Future<void> _attempt() async {
    final run = ++_run;
    _wake();
    _update(() {
      phase = AnalyzePhase.running;
      job = null;
      error = null;
      lookupError = null;
    });
    try {
      var view = await _resume();
      if (_stale(run)) return;
      view ??= await _create(run);
      if (view == null) return;

      var misses = 0;
      var recreated = false;
      while (!view!.done && !view.failed) {
        final current = view;
        _update(() => job = current);
        await _sleep(current.pollAfter);
        if (_stale(run)) return;
        try {
          view = await api.getJob(current.id, url: url);
          misses = 0;
        } on ApiError catch (e) {
          if (e.code == 'network' && ++misses <= _maxMisses) continue;
          if (e.code != 'job_not_found' || recreated) rethrow;
          recreated = true; // 서버가 다시 켜지며 작업이 사라졌다. 한 번만 새로 만든다.
          view = await _create(run);
          if (view == null) return;
        }
        if (_stale(run)) return;
      }
      final last = view;
      if (last.failed) throw last.error ?? ApiError.unexpected;
      if (last.places.isEmpty) {
        throw const ApiError('not_found', '릴스에서 가게 정보를 찾지 못했어요.');
      }
      _update(() {
        job = last;
        places = last.places;
        phase = AnalyzePhase.done;
      });
    } on ApiError catch (e) {
      if (!_stale(run)) await _onError(run, e);
    }
  }

  /// 닫아 둔 작업이 아직 서버에 있으면 이어서 본다. 실패로 끝난 작업은 새로 한다.
  Future<AnalyzeJob?> _resume() async {
    final id = _jobId;
    if (id == null) return null;
    _jobId = null;
    try {
      final view = await api.getJob(id, url: url);
      return view.failed ? null : view;
    } on ApiError catch (e) {
      if (e.code == 'job_not_found') return null;
      _jobId = id;
      rethrow;
    }
  }

  Future<AnalyzeJob?> _create(int run) async {
    final at = await locate?.call();
    if (_stale(run)) return null;
    final view = await api.startJob(url, at: at);
    // 화면을 막 닫았더라도 서버에서는 돌고 있으니 알려 둔다.
    _jobId = view.id;
    onJobStarted?.call(view.id);
    return _stale(run) ? null : view;
  }

  Future<void> _onError(int run, ApiError e) async {
    final wait = e.retryAfter;
    if (!e.retryable || wait == null || _autoRetries >= maxAutoRetries) {
      _update(() {
        error = e;
        phase = AnalyzePhase.failed;
      });
      return;
    }
    _autoRetries++;
    for (var left = wait.inSeconds; left > 0; left--) {
      _update(() {
        error = e;
        waitSeconds = left;
        phase = AnalyzePhase.waiting;
      });
      await _sleep(const Duration(seconds: 1));
      if (_stale(run)) return;
    }
    await _attempt();
  }

  /// 자동 재시도를 그만둔다.
  void stopWaiting() {
    if (phase != AnalyzePhase.waiting) return;
    _run++;
    _wake();
    _update(() => phase = AnalyzePhase.failed);
  }

  Future<void> lookup(String name) async {
    if (lookingUp) return;
    final run = _run;
    _update(() {
      lookingUp = true;
      lookupError = null;
    });
    ApiError? failure;
    var found = const <Place>[];
    try {
      found = await api.lookup(name, at: await locate?.call(), reelUrl: url);
      if (found.isEmpty) {
        failure = const ApiError('place_not_found', '그 이름의 가게를 찾지 못했어요. 동네 이름을 같이 적어보세요.');
      }
    } on ApiError catch (e) {
      failure = e;
    }
    _update(() {
      lookingUp = false;
      if (run != _run) return;
      lookupError = failure;
      if (failure == null) {
        places = found;
        phase = AnalyzePhase.done;
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _wake();
    super.dispose();
  }
}
