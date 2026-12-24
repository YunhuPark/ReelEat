// Tactile · Undo Snackbar (지운 뒤 되돌리기)
// Flutter 3.47+ (material_ui) · zero 3rd-party deps — 3.24–3.46 은 첫 import 를 package:flutter/material.dart 로
// MOBILE_ANTI_SLOP 규칙 3·4 — "정말 지울까요?" 확인 창 대신 바로 지우고, 잠깐 되돌릴 기회를 준다.
// 아래에서 스프링으로 올라와 남은 시간을 줄로 보여 주고 사라진다. 아래로 쓸어내리면 바로 닫힌다.
// 스크린리더를 쓰는 동안에는 세 배 오래 떠 있다.
//
// final _undo = UndoSnackbarController();
// UndoSnackbarHost(controller: _undo, child: list)
// _undo.show('한 줄을 지웠어요', onUndo: () => setState(() => rows.insert(at, row)));
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

class UndoSnackbarController extends ChangeNotifier {
  String? _message;
  VoidCallback? _onUndo;
  int _shows = 0;

  String? get message => _message;
  bool get visible => _message != null;

  /// 이미 떠 있으면 새 내용으로 바꾸고 시간을 처음부터 다시 잰다.
  void show(String message, {required VoidCallback onUndo}) {
    _message = message;
    _onUndo = onUndo;
    _shows++;
    notifyListeners();
  }

  void undo() {
    final action = _onUndo;
    if (action == null) return;
    HapticFeedback.mediumImpact();
    hide();
    action();
  }

  void hide() {
    if (_message == null) return;
    _message = null;
    _onUndo = null;
    notifyListeners();
  }
}

class UndoSnackbarHost extends StatefulWidget {
  const UndoSnackbarHost({
    super.key,
    required this.controller,
    required this.child,
    this.undoLabel = '되돌리기',
    this.duration = const Duration(seconds: 4),
    this.color = const Color(0xFF90C2FF),
    this.margin = const EdgeInsets.all(12),
    this.spring = const SpringDescription(mass: 1, stiffness: 320, damping: 30),
  });

  final UndoSnackbarController controller;
  final Widget child;
  final String undoLabel;
  final Duration duration;

  /// 되돌리기 글자와 남은 시간 줄의 색. 바탕이 어두우니 밝은 색을 쓴다.
  final Color color;
  final EdgeInsets margin;
  final SpringDescription spring;

  @override
  State<UndoSnackbarHost> createState() => _UndoSnackbarHostState();
}

class _UndoSnackbarHostState extends State<UndoSnackbarHost> with TickerProviderStateMixin {
  static const _height = 56.0;

  // 0 = 화면 아래에 숨음, 1 = 떠 있음.
  late final AnimationController _in = AnimationController.unbounded(vsync: this);
  // 남은 시간 줄을 그리는 데만 쓴다. 시간을 재는 일은 Timer 가 한다.
  late final AnimationController _spent = AnimationController(vsync: this);
  Timer? _timer;
  String? _shown; // 내려가는 동안에도 글자를 그린다
  int _seen = 0;

  UndoSnackbarController get _c => widget.controller;
  double get _travel => _height + widget.margin.bottom + 16;

  @override
  void initState() {
    super.initState();
    _c.addListener(_sync);
  }

  @override
  void didUpdateWidget(UndoSnackbarHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_sync);
      widget.controller.addListener(_sync);
    }
  }

  void _settled() {
    if (mounted && !_c.visible && _shown != null) setState(() => _shown = null);
  }

  void _springTo(double target, [double velocity = 0]) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _in.value = target;
      _settled();
      return;
    }
    _in.animateWith(SpringSimulation(widget.spring, _in.value, target, velocity)).whenComplete(_settled);
  }

  void _sync() {
    if (!_c.visible) {
      _timer?.cancel();
      _spent.stop();
      _springTo(0);
      return;
    }
    if (_seen == _c._shows) return;
    _seen = _c._shows;
    setState(() => _shown = _c.message);
    _springTo(1);
    final stay = widget.duration * (MediaQuery.accessibleNavigationOf(context) ? 3 : 1);
    _timer?.cancel();
    _timer = Timer(stay, _c.hide);
    _spent.duration = stay;
    if (MediaQuery.disableAnimationsOf(context)) {
      _spent.value = 0;
    } else {
      _spent.forward(from: 0);
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_c.visible) return _springTo(0); // 잡고 있는 동안 시간이 다 됐다
    final v = (d.primaryVelocity ?? 0) / _travel; // 아래쪽이 +
    if (v > 3 || _in.value < 0.6) {
      _c.hide();
    } else {
      _springTo(1, -v);
    }
  }

  @override
  void dispose() {
    _c.removeListener(_sync);
    _timer?.cancel();
    _in.dispose();
    _spent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shown = _shown;
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        if (shown != null)
          Positioned(
            left: widget.margin.left,
            right: widget.margin.right,
            bottom: widget.margin.bottom,
            child: AnimatedBuilder(
              animation: _in,
              builder: (context, child) => Transform.translate(offset: Offset(0, (1 - _in.value) * _travel), child: child),
              child: GestureDetector(
                excludeFromSemantics: true,
                onVerticalDragUpdate: (d) => _in.value = (_in.value - d.primaryDelta! / _travel).clamp(0.0, 1.04),
                onVerticalDragEnd: _onDragEnd,
                child: _bar(shown),
              ),
            ),
          ),
      ],
    );
  }

  Widget _bar(String message) => Material(
        color: const Color(0xFF191F28),
        elevation: 6,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: _height,
          child: Stack(
            children: [
              Positioned.fill(
                child: Row(
                  children: [
                    const SizedBox(width: 18),
                    Expanded(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          message,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: _c.undo,
                      style: TextButton.styleFrom(
                        foregroundColor: widget.color,
                        minimumSize: const Size(72, 48),
                        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      child: Text(widget.undoLabel),
                    ),
                    const SizedBox(width: 6),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 3,
                child: AnimatedBuilder(
                  animation: _spent,
                  builder: (context, child) => FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: 1 - _spent.value,
                    child: child,
                  ),
                  child: ColoredBox(color: widget.color),
                ),
              ),
            ],
          ),
        ),
      );
}
