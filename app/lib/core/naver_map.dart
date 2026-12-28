import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'models.dart';

/// 네이버 지도는 다른 앱이 장소를 대신 저장하게 해 주지 않는다.
/// 그래서 그 가게를 바로 띄워, 거기서 '저장'만 누르면 되게 한다.
abstract final class NaverMap {
  /// 층과 건물 이름까지 넣으면 지도 검색이 못 찾을 수 있어, 길 번호까지만 쓴다.
  static String _query(Place p) {
    final address = p.address;
    final road = address == null ? null : RegExp(r'^.*?(?:로|길)\s+\d+(?:-\d+)?').stringMatch(address);
    return [p.name, ?road ?? address].join(' ');
  }

  /// 이미 로그인된 네이버 지도 앱. 빈칸을 '+'로 바꾸지 않으려고 직접 적는다.
  static Uri appUri(Place p) =>
      Uri.parse('nmap://search?query=${Uri.encodeComponent(_query(p))}&appname=com.reeleat.reeleat');

  static Uri webUri(Place p) =>
      Uri(scheme: 'https', host: 'map.naver.com', pathSegments: ['p', 'search', _query(p)]);

  /// 앱이 없으면 웹으로 연다.
  static Future<bool> open(Place p) async {
    for (final uri in [appUri(p), webUri(p)]) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return true;
      } on PlatformException {
        continue;
      }
    }
    return false;
  }
}
