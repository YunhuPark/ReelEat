import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/api.dart';
import '../core/device.dart';
import '../core/models.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';

/// 05 어느 지점인지 고르기. 고른 가게를 돌려주고, 그냥 닫으면 null.
Future<Place?> openConfirm(BuildContext context, Place place, {LatLng? here}) =>
    Navigator.of(context).push<Place>(
        MaterialPageRoute(builder: (_) => ConfirmScreen(place: place, here: here)));

class ConfirmScreen extends StatefulWidget {
  const ConfirmScreen({super.key, required this.place, this.here});

  final Place place;
  final LatLng? here;

  @override
  State<ConfirmScreen> createState() => _ConfirmScreenState();
}

class _ConfirmScreenState extends State<ConfirmScreen> {
  final _name = TextEditingController();
  final _searchBox = GlobalKey();

  late List<Candidate> _candidates = _options(widget.place);
  late String? _picked = _candidates.isEmpty ? null : _candidates.first.place.id;
  late bool _searching = _candidates.isEmpty;

  /// 메뉴·별점까지 이미 아는 가게. 고르면 서버에 다시 묻지 않는다.
  late final Map<String, Place> _known = {widget.place.id: widget.place};

  bool _lookingUp = false;
  bool _confirming = false;
  String? _lookupError;

  static List<Candidate> _options(Place p) {
    final m = p.match;
    if (m == null || m.level == MatchLevel.none) return const [];
    return m.candidates.isEmpty ? [Candidate(p)] : m.candidates;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _pick(String id) {
    unawaited(HapticFeedback.selectionClick());
    setState(() => _picked = id);
  }

  void _openSearch() {
    setState(() => _searching = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _searchBox.currentContext;
      if (box != null) unawaited(Scrollable.ensureVisible(box, duration: const Duration(milliseconds: 200)));
    });
  }

  Future<void> _lookup() async {
    final name = _name.text.trim();
    if (name.isEmpty || _lookingUp) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _lookingUp = true;
      _lookupError = null;
    });
    var found = const <Place>[];
    String? failure;
    try {
      found = await AppScope.of(context).api.lookup(name, at: widget.here, reelUrl: widget.place.reelUrl);
      if (found.isEmpty) failure = '그 이름의 가게를 찾지 못했어요.';
    } on ApiError catch (e) {
      failure = e.message;
    }
    if (!mounted) return;
    setState(() {
      _lookingUp = false;
      _lookupError = failure;
      if (failure != null) return;
      final place = found.first;
      final options = _options(place);
      _known[place.id] = place;
      _candidates = options.isEmpty ? [Candidate(place)] : options;
      _picked = _candidates.first.place.id;
      _searching = false;
    });
  }

  Future<void> _confirm() async {
    final picked = _candidates.firstWhere((c) => c.place.id == _picked).place;
    setState(() => _confirming = true);
    Place? full = _known[picked.id];
    if (full == null) {
      try {
        full = await AppScope.of(context).api.details(picked);
      } on ApiError {
        full = null; // 메뉴·별점은 없어도 저장할 수 있다
      }
    }
    if (!mounted) return;
    Navigator.of(context).pop((full ?? picked).inReel(
      widget.place,
      match: PlaceMatch(
        level: MatchLevel.sure,
        name: widget.place.match?.name,
        area: widget.place.match?.area,
        candidates: _candidates,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final busy = _lookingUp || _confirming;
    final readName = widget.place.match?.name ?? widget.place.name;
    final area = widget.place.match?.area;
    return PopScope(
      canPop: !_confirming,
      child: Scaffold(
        backgroundColor: Tone.mist,
        appBar: AppBar(backgroundColor: Tone.mist, scrolledUnderElevation: 0),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            Semantics(
              header: true,
              child: Text(
                switch (_candidates.length) {
                  0 => '어떤 가게인가요?',
                  1 => '이 가게가 맞나요?',
                  _ => '어느 지점인가요?',
                },
                style: Type.title,
              ),
            ),
            const SizedBox(height: 14),
            Notice(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('릴스에서 읽은 정보', style: Type.small.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text([readName, area ?? '지역은 안 나와요'].join(' · '),
                    style: Type.text.copyWith(color: Tone.ink)),
              ]),
            ),
            const SizedBox(height: 14),
            for (final c in _candidates)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _CandidateCard(
                  candidate: c,
                  km: kmBetween(widget.here, c.place),
                  picked: c.place.id == _picked,
                  onTap: busy ? null : () => _pick(c.place.id),
                ),
              ),
            if (!_searching)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: busy ? null : _openSearch,
                  child: const Text('목록에 없어요 · 직접 검색하기'),
                ),
              )
            else
              Column(key: _searchBox, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const SizedBox(height: 8),
                const Text('가게 이름으로 찾기', style: Type.name),
                const SizedBox(height: 8),
                TextField(
                  controller: _name,
                  enabled: !busy,
                  maxLength: 80,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _lookup(),
                  decoration: InputDecoration(
                    hintText: '예: 가나돈카츠 연남',
                    counterText: '',
                    helperText: '동네를 같이 적으면 더 정확해요',
                    errorText: _lookupError,
                  ),
                ),
                const SizedBox(height: 10),
                ListenableBuilder(
                  listenable: _name,
                  builder: (context, _) => OutlinedButton(
                    onPressed: busy || _name.text.trim().isEmpty ? null : _lookup,
                    child: Text(_lookingUp ? '지도에서 찾는 중…' : '이 이름으로 찾기'),
                  ),
                ),
              ]),
          ],
        ),
        bottomNavigationBar: _candidates.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                  child: FilledButton(
                    onPressed: busy ? null : _confirm,
                    child: Text(_confirming ? '메뉴·별점 확인 중…' : '이 가게로 고르기'),
                  ),
                ),
              ),
      ),
    );
  }
}

class _CandidateCard extends StatelessWidget {
  const _CandidateCard({
    required this.candidate,
    required this.km,
    required this.picked,
    required this.onTap,
  });

  final Candidate candidate;
  final double? km;
  final bool picked;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        inMutuallyExclusiveGroup: true,
        checked: picked,
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: picked ? Tone.accent : Tone.edge, width: picked ? 2 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(picked ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: picked ? Tone.accent : Tone.muted),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(candidate.place.name, style: Type.name),
                    Text(placeMeta(candidate.place), style: Type.small),
                    if (candidate.inArea)
                      Text('릴스에 나온 지역이에요',
                          style: Type.small.copyWith(color: Tone.ok, fontWeight: FontWeight.w700)),
                  ]),
                ),
                if (km case final km?) ...[
                  const SizedBox(width: 8),
                  Text(kmLabel(km), style: Type.small.copyWith(fontWeight: FontWeight.w600)),
                ],
              ]),
            ),
          ),
        ),
      );
}
