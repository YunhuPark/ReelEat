import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/device.dart';
import '../core/models.dart';
import '../tactile/hero_card.dart';
import 'theme.dart';

(IconData, Color, Color) _look(String? category) => switch (category) {
      '한식' => (Icons.rice_bowl, const Color(0xFFFEF3C7), const Color(0xFF92400E)),
      '일식' => (Icons.set_meal, const Color(0xFFE0E7FF), const Color(0xFF3730A3)),
      '중식' => (Icons.ramen_dining, const Color(0xFFFFE4E6), const Color(0xFF9F1239)),
      '양식' => (Icons.local_pizza, const Color(0xFFDCFCE7), const Color(0xFF166534)),
      '카페/디저트' => (Icons.local_cafe, const Color(0xFFF3E8DD), const Color(0xFF6B4423)),
      '술집/바' => (Icons.sports_bar, const Color(0xFFEDE9FE), const Color(0xFF5B21B6)),
      '분식' => (Icons.kebab_dining, const Color(0xFFFFEDD5), const Color(0xFF9A3412)),
      '패스트푸드' => (Icons.lunch_dining, const Color(0xFFFEF9C3), const Color(0xFF854D0E)),
      _ => (Icons.restaurant, Tone.line, Tone.muted),
    };

/// 릴스 썸네일. 인스타그램 이미지 주소는 며칠 지나면 만료되므로,
/// 못 불러오면 메뉴 사진, 그것도 없으면 음식 종류 그림으로 대신한다.
class PlaceThumb extends StatelessWidget {
  const PlaceThumb(this.place, {super.key, this.iconSize = 24});

  final Place place;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final (icon, bg, fg) = _look(place.category);
    final art = ColoredBox(
      color: bg,
      // 큰 그림은 아래쪽에 글자나 단추가 겹치므로 조금 올려 둔다.
      child: Align(
        alignment: Alignment(0, iconSize > 24 ? -0.4 : 0),
        child: Icon(icon, size: iconSize, color: fg),
      ),
    );
    // 메뉴 줄에 맞춘 작은 사진이라, 크게 쓸 때는 큰 것을 받는다.
    final photo = place.menu
        .map((m) => m.image)
        .nonNulls
        .firstOrNull
        ?.replaceFirst('type=f320_320', iconSize > 24 ? 'type=f640_640' : 'type=f320_320');
    final backup = photo == null ? art : NetPhoto(photo, fallback: art);
    final reel = place.thumbnailUrl;
    return ExcludeSemantics(child: reel == null ? backup : NetPhoto(reel, fallback: backup, waiting: art));
  }
}

/// 칸을 가득 채우는 사진. 받는 동안과 실패했을 때 빈칸이 보이지 않는다.
class NetPhoto extends StatelessWidget {
  const NetPhoto(this.url, {super.key, required this.fallback, this.waiting});

  final String url;
  final Widget fallback;
  final Widget? waiting;

  @override
  Widget build(BuildContext context) => Image.network(
        url,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        // 웹에서만 쓰인다. 다른 사이트의 사진을 읽지 못하면 img 태그로 보여 준다.
        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        errorBuilder: (_, _, _) => fallback,
        frameBuilder: (_, child, frame, sync) => frame == null && !sync ? waiting ?? fallback : child,
      );
}

/// 사진이 주인공인 카드. 홈과 저장함이 같이 쓴다.
class PlaceCard extends StatelessWidget {
  const PlaceCard(this.place, {super.key, required this.heroTag, required this.onTap});

  final Place place;
  final String heroTag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const white = TextStyle(color: Colors.white);
    final meta = [?place.kind ?? place.category, ?areaOf(place.address)].join(' · ');
    return Semantics(
      button: true,
      child: TactilePressable(
        onTap: onTap,
        child: Stack(fit: StackFit.expand, children: [
          HeroSurface(tag: heroTag, radius: 18, child: PlaceThumb(place, iconSize: 48)),
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0.4, 0.72, 1],
                colors: [Color(0x00000000), Color(0x99000000), Color(0xD9000000)],
              ),
            ),
          ),
          if (place.visited)
            const Positioned(
              top: 10,
              left: 10,
              child: _Pill(icon: Icons.check_circle, text: '가봤어요', color: Tone.ok),
            ),
          Positioned(
            left: 14,
            right: 14,
            bottom: 12,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(place.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.heading.merge(white)),
              if (meta.isNotEmpty)
                Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.small.merge(white)),
              if (ratingText(place) case final facts?)
                Text(facts,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.small.merge(white).copyWith(fontWeight: FontWeight.w700)),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const ShapeDecoration(color: Colors.white, shape: StadiumBorder()),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 3, 9, 3),
          child: Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: [
            Icon(icon, size: 15, color: color),
            Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
          ]),
        ),
      );
}

const _provinces = {
  '경상남도': '경남', '경상북도': '경북', '전라남도': '전남', '전라북도': '전북', '전북특별자치도': '전북',
  '충청남도': '충남', '충청북도': '충북', '경기도': '경기', '강원도': '강원', '강원특별자치도': '강원',
  '제주특별자치도': '제주', '제주도': '제주',
};

/// "경상남도 김해시 장유로334번길 30" → "경남 김해시". 카드에 적을 만큼만 남긴다.
String? areaOf(String? address) {
  final words = (address ?? '').trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).toList();
  if (words.isEmpty) return null;
  words[0] = _provinces[words[0]] ?? words[0].replaceFirst(RegExp(r'(특별시|광역시|특별자치시)$'), '');
  return words.join(' ');
}

String placeMeta(Place p, {double? km}) => [
      ?p.category,
      ?p.address,
      if (km != null) kmLabel(km),
    ].join(' · ');

/// 별점이 없는 가게도 많다. 그때는 리뷰 수만 보여 준다.
String? ratingText(Place p) => switch ((p.rating, p.reviewCount)) {
      (null, null) => null,
      (null, final n?) => '리뷰 ${thousands(n)}',
      (final r?, null) => '★ ${r.toStringAsFixed(1)}',
      (final r?, final n?) => '★ ${r.toStringAsFixed(1)} (${thousands(n)})',
    };

String thousands(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

class Notice extends StatelessWidget {
  const Notice({super.key, required this.child, this.warm = false});

  final Widget child;
  final bool warm;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: warm ? Tone.accentSoft : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: warm ? Border.all(color: Tone.accentLine) : null,
        ),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), child: child),
      );
}

/// 저장할 리스트 고르기. null 은 기본 리스트.
class ListPicker extends StatelessWidget {
  const ListPicker({super.key, required this.names, required this.value, required this.onChanged});

  final List<String> names;
  final String? value;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final all = {...names, ?value};
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(spacing: 8, children: [
        ChoiceChip(
          label: const Text('가고싶어요'),
          selected: value == null,
          onSelected: (_) => onChanged(null),
        ),
        for (final n in all)
          ChoiceChip(label: Text(n), selected: value == n, onSelected: (_) => onChanged(n)),
        ActionChip(
          avatar: const Icon(Icons.add, size: 18, color: Tone.ink),
          label: const Text('새 리스트'),
          onPressed: () async {
            final name = await _askName(context);
            if (name != null) onChanged(name);
          },
        ),
      ]),
    );
  }

  Future<String?> _askName(BuildContext context) =>
      showDialog<String>(context: context, builder: (_) => const _NewListDialog());
}

class _NewListDialog extends StatefulWidget {
  const _NewListDialog();
  @override
  State<_NewListDialog> createState() => _NewListDialogState();
}

class _NewListDialogState extends State<_NewListDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final name = _text.text.trim();
    if (name.isNotEmpty) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('새 리스트'),
        content: TextField(
          controller: _text,
          autofocus: true,
          maxLength: 20,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _done(),
          decoration: const InputDecoration(hintText: '예: 부산 여행'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          TextButton(
            onPressed: _done,
            style: TextButton.styleFrom(foregroundColor: Tone.accent),
            child: const Text('만들기'),
          ),
        ],
      );
}

class PrivacyLink extends StatelessWidget {
  const PrivacyLink({super.key});

  @override
  Widget build(BuildContext context) => Center(
        child: TextButton(
          onPressed: () => launchUrl(AppConfig.privacyUrl, mode: LaunchMode.externalApplication),
          child: const Text('개인정보처리방침', style: Type.small),
        ),
      );
}
