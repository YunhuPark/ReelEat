final _reel = RegExp(
  r'(?:https?://)?(?:www\.|m\.)?instagram\.com/'
  r'(?!share/)(?:[A-Za-z0-9._]+/)?(reels?|p|tv)/([A-Za-z0-9_-]+)',
  caseSensitive: false,
);

/// 공유 문구나 클립보드 글에서 릴스 주소를 찾아 서버가 받는 모양으로 맞춘다.
/// 추적용 꼬리(?igsh=…)와 계정 이름은 떼어내므로 같은 릴스는 늘 같은 주소가 된다.
/// 릴스 주소가 없으면 null.
String? findReelUrl(String? text) {
  if (text == null) return null;
  final m = _reel.firstMatch(text);
  if (m == null) return null;
  final kind = m[1]!.toLowerCase();
  return 'https://www.instagram.com/${kind == 'reels' ? 'reel' : kind}/${m[2]}/';
}
