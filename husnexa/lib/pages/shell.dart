import 'dart:io';

import 'package:flutter/material.dart';

import '../look.dart';
import '../state.dart';
import '../words.dart';
import 'files.dart';
import 'home.dart';
import 'settings.dart';

const _pages = [
  ('home', Icons.home_outlined, Icons.home_rounded),
  ('files', Icons.folder_outlined, Icons.folder_rounded),
  ('settings', Icons.tune_rounded, Icons.tune_rounded),
];

/// The frame around all pages: navigation and the dropping of files.
class Shell extends StatelessWidget {
  const Shell({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final page = IndexedStack(
      index: state.page,
      children: [
        for (final (index, page) in const [HomePage(), FilesPage(), SettingsPage()].indexed)
          // A page that nobody sees must not move and use the processor.
          TickerMode(enabled: index == state.page, child: page),
      ],
    );
    return Stack(
      children: [
        Scaffold(
          body: SafeArea(
            bottom: false,
            child: wide
                ? Row(
                    children: [
                      _Side(page: state.page, onPage: state.go),
                      Expanded(child: page),
                    ],
                  )
                : page,
          ),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: state.page,
                  onDestinationSelected: state.go,
                  backgroundColor: Theme.of(context).colorScheme.surface,
                  indicatorColor: Soft.of(context).mint,
                  destinations: [
                    for (final (key, icon, selected) in _pages)
                      NavigationDestination(icon: Icon(icon), selectedIcon: Icon(selected), label: say(key)),
                  ],
                ),
        ),
        if (state.dragging) const Positioned.fill(child: _DropHere()),
      ],
    );
  }
}

class _Side extends StatelessWidget {
  final int page;
  final ValueChanged<int> onPage;

  const _Side({required this.page, required this.onPage});

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 104,
    child: Column(
      children: [
        const Padding(padding: EdgeInsets.symmetric(vertical: 22), child: Logo(size: 46)),
        for (final (index, (key, icon, selected)) in _pages.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: _SideButton(
              icon: index == page ? selected : icon,
              label: say(key),
              selected: index == page,
              onTap: () => onPage(index),
            ),
          ),
        const Spacer(),
        const ThemeButton(),
        const SizedBox(height: 14),
      ],
    ),
  );
}

class _SideButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SideButton({required this.icon, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = selected ? colors.primary : colors.onSurfaceVariant;
    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            width: 88,
            child: Column(
              children: [
                Container(
                  width: 62,
                  height: 40,
                  decoration: BoxDecoration(
                    color: selected ? Soft.of(context).mint : null,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: color),
                ),
                const SizedBox(height: 5),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: color, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DropHere extends StatelessWidget {
  const _DropHere();

  @override
  Widget build(BuildContext context) {
    final soft = Soft.of(context);
    return Material(
      color: soft.mint.withValues(alpha: 0.94),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.file_download_outlined, size: 72, color: soft.ink),
          const SizedBox(height: 14),
          Text(
            say('drop_here'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: soft.ink),
          ),
        ],
      ),
    );
  }
}

/// The two arrows in the color of the app.
class Logo extends StatelessWidget {
  final double size;

  const Logo({super.key, required this.size});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _LogoPainter(Theme.of(context).colorScheme.primary));
}

class _LogoPainter extends CustomPainter {
  final Color color;

  const _LogoPainter(this.color);

  @override
  bool shouldRepaint(_LogoPainter old) => old.color != color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawPath(
        Path()
          ..moveTo(3, 7)
          ..lineTo(21, 7)
          ..moveTo(16.8, 2.8)
          ..lineTo(21, 7)
          ..lineTo(16.8, 11.2),
        line,
      )
      ..drawPath(
        Path()
          ..moveTo(21, 17)
          ..lineTo(3, 17)
          ..moveTo(7.2, 12.8)
          ..lineTo(3, 17)
          ..lineTo(7.2, 21.2),
        line,
      );
  }
}

class ThemeButton extends StatelessWidget {
  const ThemeButton({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: say(dark ? 'light' : 'dark'),
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
      onPressed: () => AppScope.of(context).theme = dark ? ThemeMode.light : ThemeMode.dark,
    );
  }
}

/// Every page scrolls in a column that does not get too wide to read.
class PageColumn extends StatelessWidget {
  final List<Widget> children;

  const PageColumn({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.fromLTRB(wide ? 24 : 18, wide ? 22 : 12, wide ? 24 : 18, 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ),
    );
  }
}

void tell(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));

/// Opens a file, or says that it is gone.
Future<void> openFile(BuildContext context, String target) async {
  final opened = await AppScope.of(context).native.open(target);
  if (!opened && context.mounted) tell(context, say('gone'));
}

bool get isPhone => Platform.isAndroid;
