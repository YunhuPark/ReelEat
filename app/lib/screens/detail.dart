import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/api.dart' show LatLng;
import '../core/device.dart';
import '../core/models.dart';
import '../tactile/hero_card.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';

void openDetail(BuildContext context, Place place, {required String from, LatLng? here}) =>
    Navigator.of(context).push(TactilePageRoute<void>(
      builder: (_) => DetailScreen(id: place.id, heroTag: '$from-${place.id}', here: here),
    ));

/// 06 가게 상세.
class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.id, required this.heroTag, this.here});

  final String id;
  final String heroTag;
  final LatLng? here;

  /// 층과 건물 이름까지 넣으면 지도 검색이 못 찾을 수 있어, 길 번호까지만 쓴다.
  static Uri mapUri(Place p) {
    final address = p.address;
    final road = address == null ? null : RegExp(r'^.*?(?:로|길)\s+\d+(?:-\d+)?').stringMatch(address);
    return Uri(
        scheme: 'https', host: 'map.naver.com', pathSegments: ['p', 'search', [p.name, ?road ?? address].join(' ')]);
  }

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  late final App _app = AppScope.of(context);

  Future<void> _launch(Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      ok = false;
    }
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text('링크를 열지 못했어요')));
  }

  Future<void> _copyAddress(String address) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: address));
    unawaited(HapticFeedback.selectionClick());
    messenger.showSnackBar(const SnackBar(content: Text('주소를 복사했어요')));
  }

  void _visit(Place p) {
    HapticFeedback.mediumImpact();
    unawaited(_app.store.setVisited(p.id, !p.visited));
  }

  void _remove(Place p) {
    unawaited(_app.store.remove(p.id));
    Navigator.pop(context);
    _app.undo.show('${p.name} 삭제함', onUndo: () => _app.store.restore(p));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _app.store,
        builder: (context, _) {
          final p = _app.store.byId(widget.id);
          // 지운 직후 화면이 닫히는 동안.
          if (p == null) return const Scaffold();
          return Scaffold(
            body: CustomScrollView(slivers: [
              _Header(
                place: p,
                heroTag: widget.heroTag,
                onReel: p.reelUrl == null ? null : () => _launch(Uri.parse(p.reelUrl!)),
                onRemove: () => _remove(p),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
                sliver: SliverList.list(children: _body(p)),
              ),
            ]),
            bottomNavigationBar: Material(
              color: Colors.white,
              shape: const Border(top: BorderSide(color: Tone.line)),
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: FilledButton.icon(
                    onPressed: () => _launch(DetailScreen.mapUri(p)),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('네이버지도에서 위치·메뉴 보기'),
                  ),
                ),
              ),
            ),
          );
        },
      );

  List<Widget> _body(Place p) {
    final km = kmBetween(widget.here, p);
    return [
      Text([?p.kind ?? p.category, ?p.listName].join(' · '),
          style: Type.small.copyWith(color: Tone.accent, fontWeight: FontWeight.w700)),
      const SizedBox(height: 2),
      Semantics(header: true, child: Text(p.name, style: Type.title.copyWith(fontSize: 26))),
      if (km != null) Text('여기서 ${kmLabel(km)}', style: Type.text),
      if (p.address != null) ...[
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: [
          const Icon(Icons.place_outlined, size: 20, color: Tone.muted),
          Expanded(child: Text(p.address!, style: Type.text)),
        ]),
      ],
      const SizedBox(height: 20),
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [
          if (p.address != null)
            _Action(icon: Icons.copy_outlined, label: '주소 복사', onTap: () => _copyAddress(p.address!)),
          _Action(
            icon: p.visited ? Icons.check_circle : Icons.check_circle_outline,
            label: p.visited ? '가봤어요' : '가봤나요?',
            on: p.visited,
            onTap: () => _visit(p),
          ),
        ]),
      ),
    ];
  }
}

/// 사진 위로 흰 종이가 올라오는 모양. 다 접히면 가게 이름이 위에 남는다.
class _Header extends StatelessWidget {
  const _Header({required this.place, required this.heroTag, required this.onReel, required this.onRemove});

  final Place place;
  final String heroTag;
  final VoidCallback? onReel;
  final VoidCallback onRemove;

  static const _lip = 24.0;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final height = (MediaQuery.sizeOf(context).height * 0.48).clamp(260.0, 440.0);
    final round = IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Tone.ink);
    return SliverAppBar(
      pinned: true,
      expandedHeight: height,
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      leading: Center(
        child: IconButton.filled(
          style: round,
          tooltip: '뒤로',
          onPressed: () => Navigator.maybePop(context),
          icon: const Icon(Icons.arrow_back),
        ),
      ),
      actions: [
        PopupMenuButton<void>(
          tooltip: '더 보기',
          style: round,
          color: Colors.white,
          icon: const Icon(Icons.more_horiz),
          itemBuilder: (_) => [
            PopupMenuItem(
              onTap: onRemove,
              child: const Row(spacing: 10, children: [
                Icon(Icons.delete_outline, size: 20, color: Tone.muted),
                Text('저장함에서 지우기'),
              ]),
            ),
          ],
        ),
        const SizedBox(width: 8),
      ],
      flexibleSpace: LayoutBuilder(builder: (context, box) {
        final least = top + kToolbarHeight;
        final open = ((box.maxHeight - least) / (height - kToolbarHeight)).clamp(0.0, 1.0);
        final shut = (1 - open * 4).clamp(0.0, 1.0);
        return Stack(fit: StackFit.expand, children: [
          HeroSurface(tag: heroTag, radius: 0, child: PlaceThumb(place, iconSize: 72)),
          ColoredBox(color: Colors.white.withValues(alpha: shut)),
          const Positioned(
              left: 0,
              right: 0,
              bottom: -1,
              height: _lip,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(_lip)),
                ),
              ),
            ),
          if (onReel != null && shut == 0)
            Positioned(
              right: 16,
              bottom: _lip + 8,
              child: FilledButton.icon(
                onPressed: onReel,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.fromLTRB(12, 0, 16, 0),
                  backgroundColor: const Color(0xB3000000),
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                icon: const Icon(Icons.play_arrow_rounded, size: 22),
                label: const Text('릴스 보기'),
              ),
            ),
          if (shut > 0)
            Positioned(
              left: 64,
              right: 64,
              top: top,
              height: kToolbarHeight,
              child: ExcludeSemantics(
                child: Opacity(
                  opacity: shut,
                  child: Center(
                    child: Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.name),
                  ),
                ),
              ),
            ),
        ]);
      }),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, required this.onTap, this.on});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  /// 켜고 끄는 단추일 때만 준다.
  final bool? on;

  @override
  Widget build(BuildContext context) {
    final color = on == true ? Tone.ok : Tone.ink;
    return Expanded(
      child: Semantics(
        button: true,
        toggled: on,
        child: TactilePressable(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            constraints: const BoxConstraints(minHeight: 68),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: BoxDecoration(
              color: on == true ? Tone.okSoft : Tone.mist,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, spacing: 4, children: [
              Icon(icon, size: 24, color: color),
              Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color)),
            ]),
          ),
        ),
      ),
    );
  }
}
