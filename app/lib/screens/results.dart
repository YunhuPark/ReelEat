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
  // 지도에서 위치를 찾은 곳만 미리 고른다. 한 곳뿐이면 그대로 고른다.
  late final Set<String> _picked = {
    for (final p in widget.places)
      if (p.located || widget.places.length == 1) p.id,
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

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.onSave([
      for (final p in widget.places)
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
          Text('이 릴스에서 ${widget.places.length}곳을 찾았어요', style: Type.title),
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
          for (final p in widget.places)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _ResultCard(
                place: p,
                km: kmBetween(_here, p),
                picked: _picked.contains(p.id),
                already: store.contains(p.id),
                onTap: () => _toggle(p.id),
              ),
            ),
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
  });

  final Place place;
  final double? km;
  final bool picked;
  final bool already;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final facts = [?ratingText(place), if (place.menu.isNotEmpty) place.menu.first].join(' · ');
    return Semantics(
      checked: picked,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: picked ? Tone.accent : Tone.line, width: picked ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(picked ? Icons.check_circle : Icons.circle_outlined,
                  color: picked ? Tone.accent : Tone.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(place.name, style: Type.name),
                  const SizedBox(height: 2),
                  Text(placeMeta(place, km: km), style: Type.small),
                  if (facts.isNotEmpty) Text(facts, style: Type.small.copyWith(color: Tone.body)),
                  if (!place.located)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('지도에서 위치를 못 찾았어요',
                          style: Type.small.copyWith(color: Tone.accentInk, fontWeight: FontWeight.w700)),
                    ),
                  if (already)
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
