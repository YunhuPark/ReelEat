import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/api.dart';
import '../core/device.dart';
import '../core/models.dart';
import '../tactile/hero_card.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';

void openDetail(BuildContext context, Place place, {required String from, LatLng? here}) =>
    Navigator.of(context).push(TactilePageRoute<void>(
      builder: (_) => DetailScreen(id: place.id, heroTag: '$from-${place.id}', here: here),
    ));

/// 06 가게 상세 가운데 지금 가진 정보로 되는 만큼.
class DetailScreen extends StatelessWidget {
  const DetailScreen({super.key, required this.id, required this.heroTag, this.here});

  final String id;
  final String heroTag;
  final LatLng? here;

  static Uri mapUri(Place p) => p.placeId != null
      ? Uri.https('map.naver.com', '/p/entry/place/${p.placeId}')
      : Uri.https('map.naver.com', '/p/search/${[p.name, ?p.address].join(' ')}');

  Future<void> _launch(BuildContext context, Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      ok = false;
    }
    if (!ok) messenger.showSnackBar(const SnackBar(content: Text('링크를 열지 못했어요')));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListenableBuilder(
      listenable: app.store,
      builder: (context, _) {
        final p = app.store.byId(id);
        // 지운 직후 화면이 닫히는 동안.
        if (p == null) return const Scaffold();
        return Scaffold(
          body: CustomScrollView(slivers: [
            SliverAppBar(
              pinned: true,
              expandedHeight: 220,
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              leading: Padding(
                padding: const EdgeInsets.all(4),
                child: IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Tone.ink),
                  tooltip: '뒤로',
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.arrow_back),
                ),
              ),
              flexibleSpace: FlexibleSpaceBar(
                background: HeroSurface(
                  tag: heroTag,
                  radius: 0,
                  child: PlaceThumb(p, iconSize: 72),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
              sliver: SliverList.list(children: _body(context, app, p)),
            ),
          ]),
          bottomNavigationBar: Material(
            color: Colors.white,
            shape: const Border(top: BorderSide(color: Tone.line)),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                child: p.visited
                    ? OutlinedButton.icon(
                        onPressed: () => _visit(app, p, false),
                        icon: const Icon(Icons.check_circle, color: Tone.ok),
                        label: const Text('가봤어요 · 취소하기'),
                      )
                    : FilledButton(
                        onPressed: () => _visit(app, p, true),
                        child: const Text('가봤어요'),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _visit(App app, Place p, bool visited) {
    HapticFeedback.mediumImpact();
    unawaited(app.store.setVisited(p.id, visited));
  }

  void _remove(BuildContext context, App app, Place p) {
    unawaited(app.store.remove(p.id));
    Navigator.pop(context);
    app.undo.show('${p.name} 삭제함', onUndo: () => app.store.restore(p));
  }

  List<Widget> _body(BuildContext context, App app, Place p) {
    final km = kmBetween(here, p);
    final facts = [?ratingText(p), if (km != null) '여기서 ${kmLabel(km)}'].join(' · ');
    return [
      Text([?p.category, p.listName ?? (p.visited ? '가봤어요' : '가고싶어요')].join(' · '),
          style: Type.small.copyWith(color: Tone.accent, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Semantics(header: true, child: Text(p.name, style: Type.title)),
      if (facts.isNotEmpty) Text(facts, style: Type.text),
      if (p.address != null) Text(p.address!, style: Type.small),
      const SizedBox(height: 20),
      OutlinedButton.icon(
        onPressed: () => _launch(context, mapUri(p)),
        icon: const Icon(Icons.map_outlined, color: Tone.accent),
        label: const Text('네이버지도에서 보기'),
      ),
      if (p.reelUrl != null) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: () => _launch(context, Uri.parse(p.reelUrl!)),
          icon: const Icon(Icons.play_circle_outline, color: Tone.accent),
          label: const Text('저장한 릴스 다시 보기'),
        ),
      ],
      if (p.menu.isNotEmpty) ...[
        const SizedBox(height: 28),
        const Text('대표 메뉴', style: Type.heading),
        const SizedBox(height: 4),
        for (final (name, price) in p.menu.map(splitMenu))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: Text(name, style: Type.text)),
              if (price != null) ...[
                const SizedBox(width: 12),
                Text(price, style: Type.text.copyWith(fontWeight: FontWeight.w700, color: Tone.ink)),
              ],
            ]),
          ),
      ],
      const SizedBox(height: 20),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => _remove(context, app, p),
          icon: const Icon(Icons.delete_outline, size: 20),
          label: const Text('저장함에서 지우기'),
        ),
      ),
    ];
  }
}
