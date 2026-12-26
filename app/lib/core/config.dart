/// 빌드할 때 `--dart-define=이름=값` 으로 넣는 설정.
class AppConfig {
  /// 백엔드 주소. 기본값은 안드로이드 에뮬레이터에서 본 내 PC.
  static const apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'http://10.0.2.2:8000',
  );

  /// 개인정보처리방침. 스토어 규칙에 따라 앱 안에서도 열 수 있어야 한다.
  static Uri get privacyUrl => Uri.parse(apiBaseUrl).replace(path: '/privacy');

  /// 서버에 API_TOKEN 을 설정했을 때만 필요. 앱에 넣은 값은 꺼내 볼 수 있으므로
  /// 비밀이 아니라 "아무나 호출하지 않게" 하는 정도로만 본다.
  static const apiToken = String.fromEnvironment('API_TOKEN');

  /// 서버 없이 예시 데이터로 화면을 돌려 본다.
  static const demo = bool.fromEnvironment('DEMO');
}
