import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/api.dart';
import '../core/device.dart';
import '../core/models.dart';
import '../core/reel_link.dart';
import '../tactile/hero_card.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';
import 'analyze.dart';
import 'detail.dart';

/// 02 홈.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.linkFocus, required this.onShowSaved});

  /// 하단 + 버튼이 링크 칸으로 바로 데려올 때 쓴다.
  final FocusNode linkFocus;
  final VoidCallback onShowSaved;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final App _app = AppScope.of(context);
  final _link = TextEditingController();
  late final AppLifecycleListener _life;
  String? _linkError;
  String? _clip;
  LatLng? _here;
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onResume: _refresh);
    // 클립보드는 화면이 초점을 얻은 뒤에만 읽을 수 있다.
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  @override
  void dispose() {
    _life.dispose();
    _link.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    await _app.store.load(); // 공유 시트에서 저장한 것을 가져온다
    final clip = _app.store.freshClip(await _app.device.copiedReel());
    final here = await _app.device.location();
    if (!mounted) return;
    setState(() {
      _clip = clip;
      _here = here ?? _here;
    });
  }

  Future<void> _askLocation() async {
    setState(() => _asking = true);
    final here = await _app.device.location(ask: true);
    if (!mounted) return;
    setState(() {
      _asking = false;
      _here = here;
    });
    if (here == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('위치를 가져오지 못했어요. 휴대폰 설정에서 권한을 확인해주세요.')),
      );
    }
  }

  Future<void> _analyze(String url, {String? jobId}) async {
    FocusScope.of(context).unfocus();
    final saved = await openAnalyze(context, url, jobId: jobId);
    if (!mounted || saved == null) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$saved곳을 저장했어요')));
  }

  void _submit() {
    final url = findReelUrl(_link.text);
    setState(() => _linkError = url == null ? '인스타그램 릴스 링크를 붙여넣어 주세요' : null);
    if (url == null) {
      HapticFeedback.heavyImpact();
      return;
    }
    _link.clear();
    unawaited(_analyze(url));
  }

  Future<void> _closeClip({required bool analyze}) async {
    final url = _clip!;
    setState(() => _clip = null);
    await _app.store.markClipSeen(url);
    if (analyze && mounted) await _analyze(url);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: ListenableBuilder(
        listenable: _app.store,
        builder: (context, _) {
          final places = _app.store.places;
          final near = [
            for (final p in places)
              if (kmBetween(_here, p) case final km?) (p, km),
          ]..sort((a, b) => a.$2.compareTo(b.$2));
          return ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              Semantics(
                header: true,
                label: 'ReelEat',
                excludeSemantics: true,
                child: Text.rich(
                  const TextSpan(text: 'Reel', children: [
                    TextSpan(text: 'Eat', style: TextStyle(color: Tone.accent)),
                  ]),
                  style: Type.title.copyWith(letterSpacing: -0.4),
                ),
              ),
              const SizedBox(height: 16),
              if (_clip != null) ...[
                _ClipBanner(
                  url: _clip!,
                  onAnalyze: () => _closeClip(analyze: true),
                  onDismiss: () => _closeClip(analyze: false),
                ),
                const SizedBox(height: 16),
              ],
              _LinkField(
                controller: _link,
                focusNode: widget.linkFocus,
                error: _linkError,
                onSubmit: _submit,
              ),
              if (_app.store.pending.isNotEmpty) ...[
                const SizedBox(height: 28),
                const _SectionTitle('확인 안 한 릴스'),
                for (final p in _app.store.pending)
                  _PendingRow(
                    key: ValueKey(p.url),
                    reel: p,
                    onOpen: () => _analyze(p.url, jobId: p.jobId),
                    onDrop: () => _dropPending(p),
                  ),
              ],
              const SizedBox(height: 28),
              if (places.isEmpty)
                const _FirstTime()
              else ...[
                _SectionTitle('최근 저장', action: '전체 보기', onAction: widget.onShowSaved),
                _RecentStrip(places.take(10).toList(), onOpen: _open),
                const SizedBox(height: 28),
                const _SectionTitle('내 근처에 저장한 곳'),
                if (_here == null)
                  _LocationAsk(busy: _asking, onAsk: _askLocation)
                else if (near.isEmpty)
                  const Text('위치를 아는 가게를 저장하면 가까운 순으로 보여드려요.', style: Type.small)
                else
                  DecoratedBox(
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Column(children: [
                        for (final (p, km) in near.take(5))
                          PlaceRow(p, trailing: kmLabel(km), onTap: () => _open(p, 'near')),
                      ]),
                    ),
                  ),
              ],
              const SizedBox(height: 28),
              if (places.isNotEmpty) ...[
                const NaverSource(center: true),
                const SizedBox(height: 4),
              ],
              const PrivacyLink(),
            ],
          );
        },
      ),
    );
  }

  void _dropPending(PendingReel p) {
    unawaited(_app.store.dropPending(p.url));
    _app.undo.show('릴스 링크를 지웠어요',
        onUndo: () => _app.store.keepPending(p.url, jobId: p.jobId));
  }

  void _open(Place p, String from) => openDetail(context, p, from: from, here: _here);
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text, {this.action, this.onAction});

  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(children: [
          Expanded(child: Semantics(header: true, child: Text(text, style: Type.heading))),
          if (action != null) TextButton(onPressed: onAction, child: Text(action!)),
        ]),
      );
}

class _ClipBanner extends StatelessWidget {
  const _ClipBanner({required this.url, required this.onAnalyze, required this.onDismiss});

  final String url;
  final VoidCallback onAnalyze;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Notice(
        warm: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('복사한 릴스 링크가 있어요', style: Type.name),
          Text(Uri.parse(url).path, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.small),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: FilledButton(
                onPressed: onAnalyze,
                style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
                child: const Text('분석하기'),
              ),
            ),
            const SizedBox(width: 8),
            TextButton(onPressed: onDismiss, child: const Text('괜찮아요')),
          ]),
        ]),
      );
}

class _LinkField extends StatelessWidget {
  const _LinkField({
    required this.controller,
    required this.focusNode,
    required this.error,
    required this.onSubmit,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String? error;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        focusNode: focusNode,
        keyboardType: TextInputType.url,
        textInputAction: TextInputAction.go,
        autocorrect: false,
        onSubmitted: (_) => onSubmit(),
        decoration: InputDecoration(
          fillColor: Colors.white,
          hintText: '릴스 링크 붙여넣기',
          errorText: error,
          prefixIcon: const Icon(Icons.link, color: Tone.muted),
          suffixIcon: IconButton(
            tooltip: '분석하기',
            onPressed: onSubmit,
            icon: const Icon(Icons.arrow_circle_right, color: Tone.accent, size: 30),
          ),
        ),
      );
}

class _PendingRow extends StatelessWidget {
  const _PendingRow({super.key, required this.reel, required this.onOpen, required this.onDrop});

  final PendingReel reel;
  final VoidCallback onOpen;
  final VoidCallback onDrop;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              child: Row(children: [
                const Icon(Icons.movie_outlined, color: Tone.accent),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(reel.jobId == null ? '링크만 저장한 릴스' : '분석을 맡긴 릴스', style: Type.name),
                    Text('${reel.addedAt.month}월 ${reel.addedAt.day}일 · 눌러서 결과 보기', style: Type.small),
                  ]),
                ),
                IconButton(
                  tooltip: '목록에서 지우기',
                  onPressed: onDrop,
                  icon: const Icon(Icons.close, size: 20, color: Tone.muted),
                ),
              ]),
            ),
          ),
        ),
      );
}

class _RecentStrip extends StatelessWidget {
  const _RecentStrip(this.places, {required this.onOpen});

  final List<Place> places;
  final void Function(Place place, String from) onOpen;

  @override
  Widget build(BuildContext context) {
    // 한 곳뿐이면 가득 채우고, 여럿이면 다음 카드가 살짝 보이게 한다.
    final wide = MediaQuery.sizeOf(context).width - 40;
    final width = places.length == 1 ? wide : wide * 0.62;
    return SizedBox(
      height: 280,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: places.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, i) => SizedBox(
          width: width,
          child: PlaceCard(
            places[i],
            heroTag: 'recent-${places[i].id}',
            onTap: () => onOpen(places[i], 'recent'),
          ),
        ),
      ),
    );
  }
}

/// 가까운 곳 목록의 한 줄.
class PlaceRow extends StatelessWidget {
  const PlaceRow(this.place, {super.key, this.trailing, required this.onTap});

  final Place place;
  final String? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: TactilePressable(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.square(dimension: 64, child: PlaceThumb(place)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.name),
                  Text([?place.kind ?? place.category, ?areaOf(place.address)].join(' · '),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.small),
                ]),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 12),
                Text(trailing!,
                    style: Type.small.copyWith(color: Tone.accent, fontWeight: FontWeight.w700)),
              ],
            ]),
          ),
        ),
      );
}

class _LocationAsk extends StatelessWidget {
  const _LocationAsk({required this.busy, required this.onAsk});

  final bool busy;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) => Notice(
        child: Row(children: [
          const Expanded(child: Text('위치를 켜면 가까운 순으로 보여드려요.', style: Type.small)),
          TextButton(
            onPressed: busy ? null : onAsk,
            style: TextButton.styleFrom(foregroundColor: Tone.accent),
            child: Text(busy ? '확인 중…' : '위치 켜기'),
          ),
        ]),
      );
}

class _FirstTime extends StatelessWidget {
  const _FirstTime();

  @override
  Widget build(BuildContext context) => const Notice(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('아직 저장한 맛집이 없어요', style: Type.heading),
            SizedBox(height: 6),
            Text('인스타그램 릴스에서 공유를 누르고 ReelEat을 골라보세요. 링크를 복사해 위 칸에 붙여넣어도 돼요.',
                style: Type.text),
          ]),
        ),
      );
}
