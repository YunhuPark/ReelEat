// Tactile · Filter Chips (골라 보는 필터 버튼)
// Flutter 3.47+ (material_ui) · zero 3rd-party deps — 3.24–3.46 은 첫 import 를 package:flutter/material.dart 로
// MOBILE_ANTI_SLOP 규칙 1·3·4 — 켜면 체크가 스프링으로 밀고 들어오며 이웃 버튼이 비켜선다(selectionClick).
// 여러 개를 함께 켤 수 있고, 모두 끄면 '전체'. 결과 목록은 FilterFade 로 감싸면 새 결과가 떠오르며 자리 잡는다.
//
// FilterChips(labels: const ['새로운', '저장한'], selected: picked, onChanged: (v) => setState(() => picked = v))
// FilterFade(trigger: picked.join(','), child: list)            // 목록이 sliver 면 FilterFade.sliver(sliver: …)
import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

class FilterChips extends StatelessWidget {
  const FilterChips({
    super.key,
    required this.labels,
    required this.selected,
    required this.onChanged,
    this.allLabel = '전체',
    this.color,
    this.squash = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.spring = const SpringDescription(mass: 1, stiffness: 320, damping: 30),
  });

  final List<String> labels;

  /// 켜진 버튼의 번호. 비어 있으면 '전체'.
  final Set<int> selected;
  final ValueChanged<Set<int>> onChanged;
  final String allLabel;

  /// 켜진 버튼의 바탕색.
  final Color? color;

  /// Bouncy 페르소나의 부피 보존 눌림: scaleY 0.95, scaleX 1/0.95. 감속 설정에서는 끈다.
  final bool squash;

  /// 줄 양끝 여백.
  final EdgeInsets padding;
  final SpringDescription spring;

  void _toggle(int i) => onChanged(selected.contains(i) ? ({...selected}..remove(i)) : {...selected, i});

  @override
  Widget build(BuildContext context) {
    final active = color ?? Theme.of(context).colorScheme.primary;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      primary: false,
      padding: padding - const EdgeInsets.symmetric(horizontal: 4),
      child: Row(
        children: [
          _Chip(
            label: allLabel,
            on: selected.isEmpty,
            check: false,
            color: active,
            squash: squash,
            spring: spring,
            onTap: () {
              if (selected.isNotEmpty) onChanged(const {});
            },
          ),
          for (var i = 0; i < labels.length; i++)
            _Chip(
              label: labels[i],
              on: selected.contains(i),
              check: true,
              color: active,
              squash: squash,
              spring: spring,
              onTap: () => _toggle(i),
            ),
        ],
      ),
    );
  }
}

class _Chip extends StatefulWidget {
  const _Chip({
    required this.label,
    required this.on,
    required this.check,
    required this.color,
    required this.squash,
    required this.spring,
    required this.onTap,
  });

  final String label;
  final bool on;
  final bool check;
  final Color color;
  final bool squash;
  final SpringDescription spring;
  final VoidCallback onTap;

  @override
  State<_Chip> createState() => _ChipState();
}

class _ChipState extends State<_Chip> with SingleTickerProviderStateMixin {
  // 0 = 체크가 접힘, 1 = 펼쳐짐. 스프링이라 잠깐 1을 넘을 수 있다.
  late final AnimationController _open = AnimationController.unbounded(vsync: this, value: widget.on ? 1 : 0);
  bool _down = false;

  @override
  void didUpdateWidget(_Chip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.on == widget.on) return;
    final target = widget.on ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _open.value = target;
    } else {
      _open.animateWith(SpringSimulation(widget.spring, _open.value, target, _open.velocity));
    }
  }

  void _press(bool v) {
    if (_down != v) setState(() => _down = v);
  }

  void _tap() {
    HapticFeedback.selectionClick();
    widget.onTap();
  }

  Widget _pressed({required Widget child}) {
    if (!widget.squash) {
      return AnimatedScale(scale: _down ? 0.95 : 1, duration: const Duration(milliseconds: 120), child: child);
    }
    final down = _down && !MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: down ? 1 : 0),
      duration: const Duration(milliseconds: 120),
      builder: (context, t, child) {
        final sy = 1 + (0.95 - 1) * t;
        return Transform(alignment: Alignment.center, transform: Matrix4.diagonal3Values(1 / sy, sy, 1), child: child);
      },
      child: child,
    );
  }

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.on ? Colors.white : const Color(0xFF4E5968);
    return Semantics(
      container: true,
      button: true,
      selected: widget.on,
      label: widget.label,
      onTap: _tap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _press(true),
          onTapUp: (_) => _press(false),
          onTapCancel: () => _press(false),
          onTap: _tap,
          child: Padding(
            // 보이는 높이는 36, 손가락이 닿는 높이는 44
            padding: const EdgeInsets.all(4),
            child: _pressed(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                constraints: const BoxConstraints(minHeight: 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: widget.on ? widget.color : Colors.white,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.check)
                      AnimatedBuilder(
                        animation: _open,
                        builder: (context, child) {
                          final t = _open.value.clamp(0.0, 1.3);
                          return ClipRect(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              widthFactor: t,
                              child: Transform.scale(scale: 0.3 + 0.7 * t, child: child),
                            ),
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(Icons.check_rounded, size: 16, color: text),
                        ),
                      ),
                    Text(
                      widget.label,
                      style: TextStyle(color: text, fontSize: 14, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 고른 필터(trigger)가 바뀔 때마다 새 결과가 떠오르며 자리 잡는다.
class FilterFade extends StatefulWidget {
  const FilterFade({
    super.key,
    required this.trigger,
    required Widget this.child,
    this.spring = const SpringDescription(mass: 1, stiffness: 320, damping: 30),
  }) : sliver = null;

  /// CustomScrollView 안의 목록에 쓴다. 자리는 그대로 두고 서서히 나타나기만 한다.
  const FilterFade.sliver({
    super.key,
    required this.trigger,
    required Widget this.sliver,
    this.spring = const SpringDescription(mass: 1, stiffness: 320, damping: 30),
  }) : child = null;

  final String trigger;
  final Widget? child;
  final Widget? sliver;
  final SpringDescription spring;

  @override
  State<FilterFade> createState() => _FilterFadeState();
}

class _FilterFadeState extends State<FilterFade> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, value: 1);

  @override
  void didUpdateWidget(FilterFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trigger == widget.trigger) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _in.value = 1;
      return;
    }
    _in.value = 0;
    _in.animateWith(SpringSimulation(widget.spring, 0, 1, 0));
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sliver = widget.sliver;
    if (sliver != null) return SliverFadeTransition(opacity: _in, sliver: sliver);
    return FadeTransition(
      opacity: _in,
      child: AnimatedBuilder(
        animation: _in,
        builder: (context, child) => Transform.translate(offset: Offset(0, (1 - _in.value) * 14), child: child),
        child: widget.child,
      ),
    );
  }
}
