import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app.dart';
import '../core/api.dart';
import '../core/device.dart';
import '../core/models.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';
import 'confirm.dart';

/// 04 결과 선택·저장.
class ResultsView extends StatefulWidget {
  const ResultsView({
    super.key,
    required this.places,
    required this.reelUrl,
    required this.onSave,
    required this.onClose,
  });

  final List<Place> places;
  final String reelUrl;
  final Future<void> Function(List<Place> places, String? listName) onSave;
  final VoidCallback onClose;

  @override
  State<ResultsView> createState() => _ResultsViewState();
}

class _ResultsViewState extends State<ResultsView> {
  late List<Place> _places = widget.places;

  // 확실히 찾은 곳만 미리 고른다. 한 곳뿐이면 위치를 몰라도 고르지만, 확인이 필요하면 고르지 않는다.
  late final Set<String> _picked = {
    for (final p in _places)
      if (!p.needsCheck && (p.located || _places.length == 1)) p.id,
  };
  String? _list;
  LatLng? _here;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    unawaited(_locate());
  }

  Future<void> _locate() async {
    final here = await AppScope.of(context).device.location();
    if (mounted && here != null) setState(() => _here = here);
  }

  void _toggle(String id) {
    HapticFeedback.selectionClick();
    setState(() => _picked.contains(id) ? _picked.remove(id) : _picked.add(id));
  }

  Future<void> _check(Place place) async {
    final chosen = await openConfirm(context, place, here: _here);
    if (chosen == null || !mounted) return;
    setState(() {
      _places = [
        for (final p in _places)
          if (p.id == place.id) chosen else if (p.id != chosen.id) p,
      ];
      _picked
        ..remove(place.id)
        ..add(chosen.id);
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.onSave([
      for (final p in _places)
        if (_picked.contains(p.id)) p,
    ], _list);
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    final n = _picked.length;
    return Scaffold(
      backgroundColor: Tone.mist,
      appBar: AppBar(
        backgroundColor: Tone.mist,
        scrolledUnderElevation: 0,
        leading: IconButton(tooltip: '닫기', icon: const Icon(Icons.close), onPressed: widget.onClose),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Text('이 릴스에서 ${_places.length}곳을 찾았어요', style: Type.title),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => launchUrl(Uri.parse(widget.reelUrl), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.play_circle_outline, size: 20),
              label: const Text('원본 릴스 다시 보기'),
            ),
          ),
          const SizedBox(height: 8),
          for (final p in _places)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ResultCard(
                place: p,
                km: kmBetween(_here, p),
                picked: _picked.contains(p.id),
                already: store.contains(p.id),
                onTap: () => p.needsCheck ? unawaited(_check(p)) : _toggle(p.id),
                onCheck: () => unawaited(_check(p)),
              ),
            ),
          const NaverSource(),
        ],
      ),
      bottomNavigationBar: Material(
        color: Colors.white,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 20),
                child: Text('저장할 리스트', style: Type.small),
              ),
              const SizedBox(height: 4),
              ListPicker(names: store.listNames, value: _list, onChanged: (v) => setState(() => _list = v)),
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: FilledButton(
                  onPressed: n == 0 || _saving ? null : _save,
                  child: Text(n == 0 ? '저장할 곳을 골라주세요' : '$n곳 저장하기'),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.place,
    required this.km,
    required this.picked,
    required this.already,
    required this.onTap,
    required this.onCheck,
  });

  final Place place;
  final double? km;
  final bool picked;
  final bool already;
  final VoidCallback onTap;
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    final match = place.match;
    final check = place.needsCheck;
    // 아직 어느 지점인지 모르면 한 지점의 주소를 사실처럼 보여 주지 않는다.
    final name = check ? match?.name ?? place.name : place.name;
    final meta = check ? [?place.category, '위치 확인 필요'].join(' · ') : placeMeta(place, km: km);
    return Semantics(
      checked: check ? null : picked,
      button: check ? true : null,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
              color: picked ? Tone.accent : (check ? Tone.accentLine : Tone.line), width: picked ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(
                check ? Icons.help_outline : (picked ? Icons.check_circle : Icons.circle_outlined),
                color: check ? Tone.accentInk : (picked ? Tone.accent : Tone.muted),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Text(name, style: Type.name)),
                    const SizedBox(width: 8),
                    // 카드마다 원본으로 가는 링크를 이름 줄에 작게 둔다.
                    NaverSource(place: place, linkOnly: true),
                  ]),
                  const SizedBox(height: 2),
                  Text(meta, style: Type.small),
                  if (check)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Notice(
                        warm: true,
                        child: Text(
                          '${switch (match?.reason) {
                            'similar_name' => '이름이 조금 다른 가게를 찾았어요',
                            'other_area' => '릴스에 나온 지역과 위치가 달라요',
                            _ => '같은 이름 지점이 여러 곳이에요',
                          }}\n확인하기 →',
                          style: Type.small.copyWith(color: Tone.accentInk, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  if (!check && !place.located)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('지도에서 위치를 못 찾았어요',
                          style: Type.small.copyWith(color: Tone.accentInk, fontWeight: FontWeight.w700)),
                    ),
                  if (!check && match != null && (match.level == MatchLevel.none || match.candidates.length > 1))
                    TextButton(
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: Tone.accent),
                      onPressed: onCheck,
                      child: Text(match.level == MatchLevel.none ? '이름으로 직접 찾기' : '다른 지점으로 바꾸기'),
                    ),
                  if (already && !check)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('이미 저장한 곳이에요',
                          style: Type.small.copyWith(color: Tone.ok, fontWeight: FontWeight.w700)),
                    ),
                ]),
              ),
              const SizedBox(width: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox.square(dimension: 52, child: PlaceThumb(place)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
