import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config.dart';
import '../core/device.dart';
import '../core/models.dart';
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
/// 못 불러오면 음식 종류 그림으로 대신한다.
class PlaceThumb extends StatelessWidget {
  const PlaceThumb(this.place, {super.key, this.iconSize = 24});

  final Place place;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final (icon, bg, fg) = _look(place.category);
    final fallback = ColoredBox(
      color: bg,
      child: Center(child: Icon(icon, size: iconSize, color: fg)),
    );
    final url = place.thumbnailUrl;
    return ExcludeSemantics(
      child: url == null
          ? fallback
          : Image.network(
              url,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              errorBuilder: (_, _, _) => fallback,
              frameBuilder: (_, child, frame, sync) => frame == null && !sync ? fallback : child,
            ),
    );
  }
}

String placeMeta(Place p, {double? km}) => [
      ?p.category,
      ?p.address,
      if (km != null) kmLabel(km),
    ].join(' · ');

String? ratingText(Place p) => p.rating == null
    ? null
    : '★ ${p.rating!.toStringAsFixed(1)}${p.reviewCount == null ? '' : ' (${thousands(p.reviewCount!)})'}';

String thousands(int n) =>
    '$n'.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

/// "짬짜면 13,000원" 을 이름과 값으로 나눈다. 값이 없으면 이름만 남는다.
(String, String?) splitMenu(String line) {
  final m = RegExp(r'^(.+?)\s+([\d,]+\s*원)$').firstMatch(line.trim());
  return m == null ? (line.trim(), null) : (m[1]!, m[2]);
}

class Notice extends StatelessWidget {
  const Notice({super.key, required this.child, this.warm = false});

  final Widget child;
  final bool warm;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: warm ? Tone.accentSoft : Tone.mist,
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
