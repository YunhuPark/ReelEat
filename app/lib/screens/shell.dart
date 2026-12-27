import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../tactile/undo_snackbar.dart';
import '../ui/theme.dart';
import 'home.dart';
import 'saved.dart';

/// 하단 탭. 지도·마이는 화면이 생기면 넣는다.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final _linkFocus = FocusNode();
  int _tab = 0;

  @override
  void dispose() {
    _linkFocus.dispose();
    super.dispose();
  }

  void _go(int tab) {
    HapticFeedback.selectionClick();
    FocusScope.of(context).unfocus();
    setState(() => _tab = tab);
  }

  void _add() {
    HapticFeedback.lightImpact();
    setState(() => _tab = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) => _linkFocus.requestFocus());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Tone.mist,
      body: UndoSnackbarHost(
        controller: AppScope.of(context).undo,
        color: Tone.accentLine,
        child: IndexedStack(index: _tab, children: [
          HomeScreen(linkFocus: _linkFocus, onShowSaved: () => _go(1)),
          const SavedScreen(),
        ]),
      ),
      bottomNavigationBar: Material(
        color: Colors.white,
        shape: const Border(top: BorderSide(color: Tone.line)),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(
                child: _Tab(
                  icon: _tab == 0 ? Icons.home : Icons.home_outlined,
                  label: '홈',
                  selected: _tab == 0,
                  onTap: () => _go(0),
                ),
              ),
              IconButton.filled(
                tooltip: '릴스 링크 추가',
                style: IconButton.styleFrom(minimumSize: const Size(56, 52)),
                onPressed: _add,
                icon: const Icon(Icons.add, size: 26),
              ),
              Expanded(
                child: _Tab(
                  icon: _tab == 1 ? Icons.bookmark : Icons.bookmark_outline,
                  label: '저장함',
                  selected: _tab == 1,
                  onTap: () => _go(1),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.icon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Tone.accent : Tone.muted;
    return Semantics(
      button: true,
      selected: selected,
      child: InkResponse(
        onTap: onTap,
        radius: 40,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: color),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
          ]),
        ),
      ),
    );
  }
}
