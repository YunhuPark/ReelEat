// Tactile · Multi-Detent Snapping Bottom Sheet
// Flutter 3.47+ (material_ui) · zero 3rd-party deps — 3.24–3.46 은 첫 import 를 package:flutter/material.dart 로
// MOBILE_ANTI_SLOP 규칙 2 — 30/60/90% 스냅, 손 뗄 때의 속도로 다음 스냅 결정, 도착 시 selectionClick.
//
// 상시 시트:  SnappingSheet(body: MapView(), sheet: OrderList())
// 모달 시트:  showTactileSheet(context, builder: (_) => SendForm())
import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

class SnappingSheet extends StatefulWidget {
  const SnappingSheet({
    super.key,
    required this.body,
    required this.sheet,
    this.detents = const [0.3, 0.6, 0.9],
    this.initialDetent = 0,
    this.animateIn = false,
    this.flingVelocity = 700,
    this.spring = const SpringDescription(mass: 1, stiffness: 320, damping: 30),
    this.onDetentChanged,
    this.onDismiss,
    this.backgroundColor,
  }) : assert(detents.length > 0);

  final Widget body;
  final Widget sheet;

  /// 화면 높이 대비 비율, 오름차순.
  final List<double> detents;
  final int initialDetent;

  /// true면 0에서 initialDetent까지 스프링으로 올라온다.
  final bool animateIn;

  /// px/s. 이보다 빠르게 던지면 위치와 상관없이 그 방향의 다음 스냅으로 간다.
  final double flingVelocity;
  final SpringDescription spring;
  final ValueChanged<int>? onDetentChanged;

  /// 지정하면 가장 낮은 스냅에서 아래로 던졌을 때 내려가며 닫힌다.
  final VoidCallback? onDismiss;
  final Color? backgroundColor;

  @override
  State<SnappingSheet> createState() => SnappingSheetState();
}

class SnappingSheetState extends State<SnappingSheet> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController.unbounded(
    vsync: this,
    value: widget.animateIn ? 0 : widget.detents[widget.initialDetent],
  );
  late int _index = widget.initialDetent;
  double _maxH = 1;

  List<double> get _d => widget.detents;
  int get index => _index;

  @override
  void initState() {
    super.initState();
    if (widget.animateIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _animateTo(_d[widget.initialDetent], 0);
      });
    }
  }

  TickerFuture _animateTo(double target, double velocity) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = target;
      return TickerFuture.complete();
    }
    return _c.animateWith(SpringSimulation(widget.spring, _c.value, target, velocity));
  }

  void snapTo(int index, {double velocity = 0}) {
    final changed = index != _index;
    _index = index;
    if (changed) widget.onDetentChanged?.call(index);
    _animateTo(_d[index], velocity).then((_) {
      if (changed) HapticFeedback.selectionClick();
    });
  }

  Future<void> dismiss({double velocity = 0}) async {
    await _animateTo(0, velocity);
    widget.onDismiss?.call();
  }

  void _onUpdate(DragUpdateDetails d) {
    _c.stop();
    final delta = -d.primaryDelta! / _maxH;
    final v = _c.value;
    final outside = (v > _d.last && delta > 0) || (v < _d.first && delta < 0);
    // 경계 밖은 고무줄 저항.
    _c.value = v + (outside ? delta * 0.35 : delta);
  }

  void _onEnd(DragEndDetails d) {
    final vel = -(d.primaryVelocity ?? 0); // 위쪽이 +
    final v = _c.value;
    int target;
    if (vel > widget.flingVelocity) {
      target = _d.indexWhere((x) => x > v + 0.02);
      if (target < 0) target = _d.length - 1;
    } else if (vel < -widget.flingVelocity) {
      target = _d.lastIndexWhere((x) => x < v - 0.02);
      if (target < 0) {
        if (widget.onDismiss != null) {
          dismiss(velocity: vel / _maxH);
          return;
        }
        target = 0;
      }
    } else {
      target = 0;
      for (var i = 1; i < _d.length; i++) {
        if ((_d[i] - v).abs() < (_d[target] - v).abs()) target = i;
      }
    }
    snapTo(target, velocity: vel / _maxH);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, constraints) {
      _maxH = constraints.maxHeight;
      final sheetH = _maxH * _d.last;
      return Stack(
        children: [
          Positioned.fill(child: widget.body),
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                // 60% 위로 올라갈 때만 배경을 어둡게.
                final t = ((_c.value - 0.6) / 0.3).clamp(0.0, 1.0);
                return IgnorePointer(
                  ignoring: t == 0,
                  child: GestureDetector(
                    // ReelEat: 스냅이 하나뿐인 시트는 바깥을 누르면 닫는다.
                    onTap: () => _d.length == 1 && widget.onDismiss != null ? dismiss() : snapTo(0),
                    child: ColoredBox(color: Colors.black.withValues(alpha: 0.4 * t)),
                  ),
                );
              },
            ),
          ),
          AnimatedBuilder(
            animation: _c,
            builder: (context, child) {
              final visible = _c.value * _maxH;
              return Positioned(
                left: 0,
                right: 0,
                top: _maxH - visible,
                height: visible > sheetH ? visible : sheetH,
                child: child!,
              );
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragUpdate: _onUpdate,
              onVerticalDragEnd: _onEnd,
              child: Material(
                color: widget.backgroundColor ?? scheme.surface,
                elevation: 12,
                shadowColor: Colors.black.withValues(alpha: 0.3),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Container(
                        width: 36,
                        height: 5,
                        decoration: BoxDecoration(
                          color: scheme.onSurface.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    Expanded(child: widget.sheet),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    });
  }
}

/// `showModalBottomSheet` 대체. 아래로 던지거나 바깥을 탭하면 닫힌다.
Future<T?> showTactileSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  List<double> detents = const [0.6, 0.9],
  int initialDetent = 0,
  SpringDescription spring = const SpringDescription(mass: 1, stiffness: 320, damping: 30),
}) {
  HapticFeedback.lightImpact();
  // 라우트가 다시 빌드돼도(키보드 등) 시트 상태가 유지되도록 키는 바깥에서 한 번만 만든다.
  final key = GlobalKey<SnappingSheetState>();
  return Navigator.of(context).push<T>(PageRouteBuilder<T>(
    opaque: false,
    barrierColor: Colors.black26,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 1),
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (ctx, animation, secondaryAnimation) {
      // 글자판이 올라오면 그만큼 위에서 시트 높이를 다시 잰다.
      return Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SnappingSheet(
          key: key,
          detents: detents,
          initialDetent: initialDetent,
          spring: spring,
          animateIn: true,
          onDismiss: () => Navigator.of(ctx).maybePop(),
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => key.currentState?.dismiss(),
          ),
          sheet: Builder(builder: builder),
        ),
      );
    },
  ));
}
