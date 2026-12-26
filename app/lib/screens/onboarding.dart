import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../ui/parts.dart';
import '../ui/theme.dart';

/// 01 온보딩. 가치 한 문장, 쓰는 법 세 단계, 위치를 왜 묻는지.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _busy = false;

  Future<void> _start({required bool askLocation}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final app = AppScope.of(context);
    if (askLocation) await app.device.location(ask: true);
    await app.store.finishOnboarding();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const _ShareToMap(),
                      const SizedBox(height: 28),
                      const Text('인스타에서 본 맛집,\n공유 한 번이면 저장 끝', style: Type.title),
                      const SizedBox(height: 20),
                      for (final (i, step) in const [
                        '릴스에서 공유 버튼을 눌러요',
                        '앱 목록에서 ReelEat을 골라요',
                        '가게·메뉴·위치가 저장돼요',
                      ].indexed)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(children: [
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: Tone.mist,
                              child: Text('${i + 1}',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Tone.ink)),
                            ),
                            const SizedBox(width: 12),
                            Expanded(child: Text(step, style: Type.text)),
                          ]),
                        ),
                    ]),
                    Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const SizedBox(height: 12),
                      const Text(
                        '위치는 가까운 지점을 고를 때 서버로 보내고, 저장한 곳까지의 거리를 보여줄 때 써요. 서버에 저장하지 않아요.',
                        style: Type.small,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: _busy ? null : () => _start(askLocation: true),
                        child: const Text('위치 허용하고 시작하기'),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => _start(askLocation: false),
                        child: const Text('위치 없이 시작하기'),
                      ),
                      const PrivacyLink(),
                    ]),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShareToMap extends StatelessWidget {
  const _ShareToMap();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: Container(
          height: 232,
          decoration: BoxDecoration(color: Tone.mist, borderRadius: BorderRadius.circular(20)),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(
              width: 108,
              height: 188,
              padding: const EdgeInsets.all(10),
              alignment: Alignment.bottomRight,
              decoration: BoxDecoration(color: Tone.body, borderRadius: BorderRadius.circular(14)),
              child: const CircleAvatar(
                radius: 18,
                backgroundColor: Colors.white,
                child: Icon(Icons.send, size: 17, color: Tone.ink),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14),
              child: Icon(Icons.arrow_forward, color: Tone.muted),
            ),
            Container(
              width: 108,
              height: 188,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Tone.edge),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  height: 84,
                  decoration: BoxDecoration(color: Tone.line, borderRadius: BorderRadius.circular(8)),
                  child: const Center(child: Icon(Icons.location_on, color: Tone.accent, size: 32)),
                ),
                const SizedBox(height: 10),
                Container(height: 8, width: 62, decoration: _bar(Tone.ink)),
                const SizedBox(height: 7),
                Container(height: 6, width: 44, decoration: _bar(Tone.edge)),
                const Spacer(),
                Container(
                  height: 28,
                  decoration: BoxDecoration(color: Tone.accent, borderRadius: BorderRadius.circular(8)),
                  child: const Center(child: Icon(Icons.check, color: Colors.white, size: 18)),
                ),
              ]),
            ),
          ]),
        ),
      );

  static BoxDecoration _bar(Color c) => BoxDecoration(color: c, borderRadius: BorderRadius.circular(4));
}
