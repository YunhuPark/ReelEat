// Tactile · Gooey Segmented Control (끈적하게 늘어나는 선택 탭)
// Flutter 3.47+ (material_ui) · zero 3rd-party deps — 3.24–3.46 은 첫 import 를 package:flutter/material.dart 로
// MOBILE_ANTI_SLOP 규칙 1·3·4 — 인디케이터의 앞쪽 가장자리는 빠르게, 뒤쪽은 늦게 따라와
// 이동 중에 늘어나고 가운데 목이 가늘어졌다가 끊어지듯 안착한다(탭 전환 selectionClick 한 번).
// SVG gooey 필터 없이 두 가장자리 스프링 + 커스텀 페인터의 오목한 목으로 근사한다.
//
// GooeySegmentedControl(labels: const ['오늘', '이번 주', '이번 달'], selected: tab, onChanged: (i) => setState(() => tab = i))
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

class GooeySegmentedControl extends StatefulWidget {
  const GooeySegmentedControl({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.color,
    this.trackColor = const Color(0xFFEFF1F4),
    this.height = 48,
    this.spring = const SpringDescription(mass: 1, stiffness: 320, damping: 30),
    this.segmentKeys,
  }) : assert(labels.length >= 2, 'labels 는 두 개 이상이어야 합니다');

  final List<String> labels;

  /// 선택된 칸 번호.
  final int selected;
  final ValueChanged<int> onChanged;

  /// 인디케이터 바탕색. 기본은 테마 primary.
  final Color? color;

  /// 트랙(바탕 줄) 색.
  final Color trackColor;

  /// 전체 높이. 손가락이 닿는 높이라 44 아래로 내리지 않는다.
  final double height;
  final SpringDescription spring;

  /// 칸마다 짚을 때 쓰는 칸별 키(labels 와 같은 순서). 안내 말풍선(CoachStep.target)처럼
  /// 칸 위치를 재야 할 때 단다. 안 주면 칸에 키가 붙지 않는다.
  final List<GlobalKey?>? segmentKeys;

  @override
  State<GooeySegmentedControl> createState() => _GooeySegmentedControlState();
}

class _GooeySegmentedControlState extends State<GooeySegmentedControl> with TickerProviderStateMixin {
  // 인디케이터의 두 가장자리 위치(칸 단위). 쉴 때는 오른쪽 - 왼쪽 = 1.
  // 이동 방향의 앞쪽 가장자리가 먼저 달려 나가고 뒤쪽이 늦게 따라와 늘어난다.
  late final AnimationController _left = AnimationController.unbounded(vsync: this, value: widget.selected.toDouble());
  late final AnimationController _right = AnimationController.unbounded(vsync: this, value: widget.selected + 1.0);

  @override
  void didUpdateWidget(GooeySegmentedControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected) return;
    final target = widget.selected.toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _left.value = target;
      _right.value = target + 1;
      return;
    }
    final base = widget.spring;
    // 앞쪽은 뻣뻣하게(빠르게), 뒤쪽은 느슨하게(늦게). 질량은 그대로 둔다.
    final lead = SpringDescription(mass: base.mass, stiffness: base.stiffness * 1.8, damping: base.damping * 0.95);
    final trail = SpringDescription(mass: base.mass, stiffness: base.stiffness * 0.5, damping: base.damping * 0.85);
    final movingRight = target + 0.5 >= (_left.value + _right.value) / 2;
    _left.animateWith(SpringSimulation(movingRight ? trail : lead, _left.value, target, _left.velocity));
    _right.animateWith(SpringSimulation(movingRight ? lead : trail, _right.value, target + 1, _right.velocity));
  }

  void _select(int i) {
    if (i == widget.selected) return; // 같은 탭 다시 누름: 콜백도 햅틱도 없다
    HapticFeedback.selectionClick();
    widget.onChanged(i);
  }

  @override
  void dispose() {
    _left.dispose();
    _right.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.color ?? Theme.of(context).colorScheme.primary;
    const pad = 4.0;
    return Container(
      height: widget.height,
      padding: const EdgeInsets.all(pad),
      decoration: BoxDecoration(color: widget.trackColor, borderRadius: BorderRadius.circular(widget.height / 2)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final segW = constraints.maxWidth / widget.labels.length;
          final segH = constraints.maxHeight;
          return AnimatedBuilder(
            animation: Listenable.merge([_left, _right]),
            builder: (context, _) {
              // 빠르게 방향을 바꾸면 두 가장자리가 겹칠 수 있어 최소 폭을 지킨다.
              var left = _left.value;
              var right = _right.value;
              if (right - left < 0.6) {
                final center = (left + right) / 2;
                left = center - 0.3;
                right = center + 0.3;
              }
              final center = (left + right) / 2;
              return Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _GooeyPainter(
                        left: left * segW,
                        right: right * segW,
                        segmentWidth: segW,
                        color: active,
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < widget.labels.length; i++)
                        Expanded(
                          child: Semantics(
                            container: true,
                            button: true,
                            selected: i == widget.selected,
                            label: widget.labels[i],
                            onTap: () => _select(i),
                            child: ExcludeSemantics(
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _select(i),
                                child: SizedBox(
                                  key: widget.segmentKeys != null && i < widget.segmentKeys!.length ? widget.segmentKeys![i] : null,
                                  height: segH,
                                  child: Center(
                                    child: Text(
                                      widget.labels[i],
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        // 인디케이터가 덮은 만큼만 흰 글자로 — 이동 중에도 읽힌다.
                                        // 선택 상태는 굵기로도 구분해 색만으로 알리지 않는다.
                                        color: _gooeyLabelColor(center, i),
                                        fontSize: 14,
                                        fontWeight: i == widget.selected ? FontWeight.w700 : FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// 인디케이터 중심이 라벨에 가까울수록 흰 글자로 섞는다.
/// 스프링은 안착 지점 근처에서 멈출 수 있어, 혼합 비율 0.85 이상(중심 거리
/// 약 0.1칸 이내)은 순백으로, 0.1 이하는 기본색으로 스냅한다. 구간을 다시
/// 펴서 맞추므로 이동 중 중간 색은 끊기지 않고 이어진다.
Color _gooeyLabelColor(double center, int index) {
  final raw = ((1 - (center - (index + 0.5)).abs()) - 0.35).clamp(0.0, 0.65) / 0.65;
  final snapped = ((raw - 0.1) / 0.75).clamp(0.0, 1.0);
  return Color.lerp(const Color(0xFF4E5968), Colors.white, snapped)!;
}

/// 늘어난 만큼 가운데 목이 오목하게 가늘어지는 인디케이터.
/// 둥근 사각형에서 위·아래 가운데 타원을 빼서 gooey 한 허리를 만든다.
class _GooeyPainter extends CustomPainter {
  const _GooeyPainter({required this.left, required this.right, required this.segmentWidth, required this.color});

  final double left;
  final double right;
  final double segmentWidth;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final width = right - left;
    // 0 = 쉴 때(한 칸), 1 이상 = 한 칸 넘게 늘어남
    final stretch = math.max(0.0, width / segmentWidth - 1).clamp(0.0, 1.0);
    final insetY = stretch * 3; // 늘어나면 세로로도 살짝 얇아진다
    final rect = Rect.fromLTWH(left, insetY, width, size.height - insetY * 2);
    var path = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)));
    if (stretch > 0.01) {
      final neck = stretch * size.height * 0.3; // 목이 파이는 깊이
      final cx = rect.center.dx;
      final cuts = Path()
        ..addOval(Rect.fromCenter(center: Offset(cx, rect.top), width: width * 0.62, height: neck * 2))
        ..addOval(Rect.fromCenter(center: Offset(cx, rect.bottom), width: width * 0.62, height: neck * 2));
      path = Path.combine(PathOperation.difference, path, cuts);
    }
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_GooeyPainter old) =>
      left != old.left || right != old.right || segmentWidth != old.segmentWidth || color != old.color;
}
