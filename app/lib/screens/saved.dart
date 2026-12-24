import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../tactile/gooey_segmented.dart';
import '../ui/theme.dart';
import 'detail.dart';
import 'home.dart';

/// 저장함. 08 리스트 가운데 두 상태와 리스트별 보기까지.
class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  int _tab = 0;
  String? _list;

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final names = store.listNames;
          final list = names.contains(_list) ? _list : null; // 마지막 가게를 지워 리스트가 사라졌을 때
          final want = store.places.where((p) => !p.visited).length;
          final shown = [
            for (final p in store.places)
              if (p.visited == (_tab == 1) && (list == null || p.listName == list)) p,
          ];
          return CustomScrollView(slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              sliver: SliverList.list(children: [
                Semantics(header: true, child: const Text('저장함', style: Type.title)),
                const SizedBox(height: 16),
                GooeySegmentedControl(
                  labels: ['가고싶어요 $want', '가봤어요 ${store.places.length - want}'],
                  selected: _tab,
                  trackColor: Tone.mist,
                  onChanged: (i) => setState(() => _tab = i),
                ),
              ]),
            ),
            if (names.isNotEmpty)
              SliverToBoxAdapter(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                  child: Row(spacing: 8, children: [
                    for (final n in <String?>[null, ...names])
                      ChoiceChip(
                        label: Text(n ?? '전체'),
                        selected: list == n,
                        onSelected: (_) {
                          HapticFeedback.selectionClick();
                          setState(() => _list = n);
                        },
                      ),
                  ]),
                ),
              ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              sliver: shown.isEmpty
                  ? SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Text(
                          _tab == 1
                              ? '다녀온 가게에서 ‘가봤어요’를 누르면 여기에 모여요.'
                              : '릴스를 공유해 가고 싶은 곳을 모아보세요.',
                          textAlign: TextAlign.center,
                          style: Type.text,
                        ),
                      ),
                    )
                  : SliverList.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) => PlaceRow(
                        shown[i],
                        onTap: () => openDetail(context, shown[i], from: 'saved'),
                      ),
                    ),
            ),
          ]);
        },
      ),
    );
  }
}
