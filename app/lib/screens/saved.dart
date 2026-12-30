import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/models.dart';
import '../tactile/filter_chips.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';
import 'detail.dart';

typedef _Filter = ({String label, bool Function(Place) test});

/// 저장함. 릴스에서 본 장면으로 기억하기 쉽게 사진으로 보여 준다.
class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  String? _picked;

  /// 지금 저장한 가게로 고를 수 있는 것만. 누르면 빈 화면이 나오는 단추는 만들지 않는다.
  static List<_Filter> _filters(List<Place> places, List<String> lists) {
    final kinds = {for (final p in places) ?p.category};
    return [
      for (final n in lists) (label: n, test: (p) => p.listName == n),
      if (kinds.length > 1)
        for (final c in kinds)
          if (!lists.contains(c)) (label: c, test: (p) => p.category == c),
      if (places.any((p) => p.visited)) ...[
        (label: '아직 안 가본 곳', test: (p) => !p.visited),
        (label: '가봤어요', test: (p) => p.visited),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final filters = _filters(store.places, store.listNames);
          final at = filters.indexWhere((f) => f.label == _picked); // 마지막 가게를 지우면 사라질 수 있다
          final hits = at < 0 ? store.places : store.places.where(filters[at].test);
          // 다녀온 곳은 뒤로 보낸다.
          final shown = [...hits.where((p) => !p.visited), ...hits.where((p) => p.visited)];
          return CustomScrollView(slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Semantics(
                  header: true,
                  child: Text(store.places.isEmpty ? '저장함' : '저장한 맛집 ${store.places.length}곳', style: Type.title),
                ),
              ),
            ),
            if (filters.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 12),
                sliver: SliverToBoxAdapter(
                  child: FilterChips(
                    labels: [for (final f in filters) f.label],
                    selected: {if (at >= 0) at},
                    color: Tone.ink,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    // 하나만 고른다. 새로 켠 것이 있으면 그것, 없으면 전체.
                    onChanged: (v) {
                      final next = v.where((i) => i != at).firstOrNull;
                      setState(() => _picked = next == null ? null : filters[next].label);
                    },
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, shown.isEmpty ? 32 : 8),
              sliver: shown.isEmpty
                  ? const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.symmetric(vertical: 64),
                        child: Column(spacing: 12, children: [
                          Icon(Icons.bookmark_outline, size: 40, color: Tone.muted),
                          Text('릴스를 공유해 가고 싶은 곳을 모아보세요.', textAlign: TextAlign.center, style: Type.text),
                        ]),
                      ),
                    )
                  : FilterFade.sliver(
                      trigger: _picked ?? '',
                      sliver: SliverGrid.builder(
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 240,
                          mainAxisSpacing: 20,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.76,
                        ),
                        itemCount: shown.length,
                        itemBuilder: (context, i) => PlaceCard(
                          shown[i],
                          heroTag: 'saved-${shown[i].id}',
                          onTap: () => openDetail(context, shown[i], from: 'saved'),
                        ),
                      ),
                    ),
            ),
            if (shown.isNotEmpty)
              const SliverPadding(
                padding: EdgeInsets.fromLTRB(20, 0, 20, 32),
                sliver: SliverToBoxAdapter(child: NaverSource(center: true)),
              ),
          ]);
        },
      ),
    );
  }
}
