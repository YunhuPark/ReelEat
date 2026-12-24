import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/api.dart';
import 'core/config.dart';
import 'core/demo.dart';
import 'core/reel_link.dart';
import 'core/store.dart';
import 'screens/analyze.dart';
import 'screens/onboarding.dart';
import 'screens/shell.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final app = App(
    api: AppConfig.demo ? DemoReelApi() : HttpReelApi(AppConfig.apiBaseUrl, token: AppConfig.apiToken),
    store: PlaceStore(PrefsKeyValue()),
  );
  await app.store.load();
  runApp(ReelEatApp(app: app, route: PlatformDispatcher.instance.defaultRouteName));
}

class ReelEatApp extends StatelessWidget {
  const ReelEatApp({super.key, required this.app, this.route = '/'});

  final App app;

  /// 공유 시트는 `/share?text=…` 로 열린다(안드로이드 ShareActivity).
  final String route;

  @override
  Widget build(BuildContext context) {
    final uri = Uri.tryParse(route);
    final shared = uri?.path == '/share' ? uri!.queryParameters['text'] ?? '' : null;
    return AppScope(
      app: app,
      child: MaterialApp(
        title: 'ReelEat',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        color: Tone.accent,
        // 시작 주소는 위에서 이미 읽었다. 앱 안 이동에는 쓰지 않는다.
        onGenerateInitialRoutes: (_) => [
          PageRouteBuilder<void>(
            opaque: shared == null,
            transitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => shared == null ? const _Root() : SharedReel(text: shared),
          ),
        ],
        onGenerateRoute: (_) => null,
      ),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final store = AppScope.of(context).store;
    return ListenableBuilder(
      listenable: store,
      builder: (_, _) => store.onboarded ? const Shell() : const OnboardingScreen(),
    );
  }
}

/// 다른 앱에서 공유로 열린 화면. 보던 앱 위에 시트만 올린다.
class SharedReel extends StatelessWidget {
  const SharedReel({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final url = findReelUrl(text);
    if (url != null) {
      return AnalyzeFlow(url: url, fromShare: true, onClose: (_) => SystemNavigator.pop());
    }
    return Scaffold(
      backgroundColor: const Color(0x66000000),
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: const [
                Text('릴스 링크가 아니에요', style: Type.heading),
                SizedBox(height: 6),
                Text('인스타그램 릴스나 게시물에서 공유해주세요.', style: Type.text),
                SizedBox(height: 24),
                FilledButton(onPressed: SystemNavigator.pop, child: Text('닫기')),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
