import 'dart:async';

import 'package:flutter/material.dart';

import '../look.dart';
import '../state.dart';
import '../words.dart';
import 'guide_movie.dart';
import 'shell.dart';

Future<void> showGuide(BuildContext context) async {
  AppScope.of(context).guideSeen = true;
  await Navigator.push<void>(context, MaterialPageRoute(builder: (_) => const GuidePage()));
}

/// How to use the app. The names of the buttons come from the buttons themselves, so they are always right.
class GuidePage extends StatefulWidget {
  const GuidePage({super.key});

  @override
  State<GuidePage> createState() => _GuidePageState();
}

class _GuidePageState extends State<GuidePage> {
  static const _rounds = 2;
  static const _beat = Duration(milliseconds: 33);

  final _films = [for (final movie in Movie.values) _Film(movie)];
  _Film? _playing;
  Timer? _timer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _wake());
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (final film in _films) {
      film.time.dispose();
    }
    super.dispose();
  }

  /// Pictures play one after the other, only while they are seen, and twice. Then the page rests.
  void _wake() {
    if (mounted && _timer == null && !MediaQuery.disableAnimationsOf(context) && _next() != null) {
      _timer = Timer.periodic(_beat, (_) => _step());
    }
  }

  void _step() {
    final life = WidgetsBinding.instance.lifecycleState;
    if (life == AppLifecycleState.hidden || life == AppLifecycleState.paused) return;
    final film = _playing = _next();
    if (film == null) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    final time = film.start(_beat.inMicroseconds / Duration.microsecondsPerSecond);
    if (time < film.movie.length) {
      film.time.value = time;
    } else {
      film.rounds++;
      film.stop();
      _playing = null;
    }
  }

  _Film? _next() {
    final playing = _playing;
    if (playing != null && _seen(playing)) return playing;
    playing?.stop();
    final waiting = _films.where((film) => film.rounds < _rounds && _seen(film)).toList()
      ..sort((a, b) => a.rounds.compareTo(b.rounds));
    return waiting.firstOrNull;
  }

  bool _seen(_Film film) {
    final box = film.key.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final middle = box.localToGlobal(box.size.center(Offset.zero)).dy;
    return middle > 0 && middle < MediaQuery.sizeOf(context).height;
  }

  void _again(_Film film) {
    if (_playing != film) _playing?.stop();
    film.stop();
    _playing = film..rounds = _rounds - 1;
    _timer ??= Timer.periodic(_beat, (_) => _step());
  }

  @override
  Widget build(BuildContext context) {
    final soft = Soft.of(context);
    // The cards have the colors and pictures of the buttons they are about.
    return Scaffold(
      appBar: AppBar(title: Text(say('guide'))),
      body: SafeArea(
        top: false,
        child: NotificationListener<ScrollEndNotification>(
          onNotification: (_) {
            _wake();
            return false;
          },
          child: PageColumn(
            children: [
              _Part(
                Icons.wifi_find_outlined,
                soft.mint,
                say('guide_near'),
                [
                  say('nobody'),
                  say('guide_near2'),
                  say('guide_near3', [say('accept')]),
                ],
                film: _films[0],
                again: _again,
              ),
              _Part(
                Icons.public_rounded,
                soft.lavender,
                say('far_send'),
                [
                  say('guide_far1', [say('far_send')]),
                  say('guide_far2'),
                  say('guide_far3', [say('far_get')]),
                  say('guide_far4'),
                  say('code_note'),
                ],
                film: _films[1],
                again: _again,
              ),
              _Part(
                Icons.qr_code_2_rounded,
                soft.butter,
                say('web'),
                [
                  say('guide_web1', [say('web')]),
                  say('guide_web2'),
                  say('guide_web3'),
                ],
                film: _films[2],
                again: _again,
              ),
              _Part(Icons.folder_outlined, soft.sky, say('guide_files'), [
                say('guide_files1', [say('files')]),
                say('guide_files2', [say('settings'), say('save_to')]),
              ], steps: false),
              _Part(Icons.help_outline_rounded, soft.pink, say('guide_help'), [
                say('guide_help1'),
                say('guide_help2', [say('visible')]),
                say('guide_help3'),
                say('guide_help4'),
              ], steps: false),
            ],
          ),
        ),
      ),
    );
  }
}

/// One moving picture and how far it is.
class _Film {
  final Movie movie;
  final key = GlobalKey();

  /// Null while it stands still.
  final time = ValueNotifier<double?>(null);
  int rounds = 0;

  _Film(this.movie);

  double start(double beat) => (time.value ?? 0) + beat;

  void stop() => time.value = null;
}

class _Part extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final List<String> lines;

  /// Whether the lines follow each other and need numbers.
  final bool steps;
  final _Film? film;
  final void Function(_Film)? again;

  const _Part(this.icon, this.color, this.title, this.lines, {this.steps = true, this.film, this.again});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: SoftCard(
      color: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
          if (film case final film?) _picture(context, film),
          for (final (index, line) in lines.indexed)
            _marked(
              context,
              index,
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 28 * MediaQuery.textScalerOf(context).scale(15) / 15,
                    child: Text(
                      steps ? '${index + 1}' : '•',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, height: 1.45, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Text(line, style: const TextStyle(fontSize: 15, height: 1.45))),
                ],
              ),
            ),
        ],
      ),
    ),
  );

  /// Only for the eyes: the lines below say the same.
  Widget _picture(BuildContext context, _Film film) => ExcludeSemantics(
    child: Center(
      child: Container(
        key: film.key,
        margin: const EdgeInsets.only(top: 14, bottom: 6),
        constraints: const BoxConstraints(maxWidth: 480),
        child: AspectRatio(
          aspectRatio: MoviePicture.size.aspectRatio,
          child: GestureDetector(
            onTap: () => again?.call(film),
            child: RepaintBoundary(
              child: ValueListenableBuilder(
                valueListenable: film.time,
                builder: (context, time, _) => MoviePicture(film.movie, time ?? film.movie.end),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  /// The line that the picture is showing right now stands out.
  Widget _marked(BuildContext context, int index, Widget line) {
    final film = this.film;
    if (film == null) return Padding(padding: const EdgeInsets.only(top: 10), child: line);
    return ValueListenableBuilder(
      valueListenable: film.time,
      builder: (context, time, child) => Container(
        margin: const EdgeInsets.only(top: 2),
        padding: const EdgeInsets.symmetric(vertical: 5),
        decoration: BoxDecoration(
          color: time != null && film.movie.line(time) == index
              ? Theme.of(context).colorScheme.surface.withValues(alpha: .7)
              : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: child,
      ),
      child: line,
    );
  }
}

/// Leads new users to the guide, until they have opened or closed it once.
class GuideHint extends StatelessWidget {
  const GuideHint({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: ListTile(
        contentPadding: const EdgeInsetsDirectional.only(start: 18, end: 8),
        leading: const Icon(Icons.help_outline_rounded),
        title: Text(say('guide'), style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(say('guide_hint')),
        trailing: IconButton(
          tooltip: say('close'),
          icon: const Icon(Icons.close_rounded),
          onPressed: () => AppScope.of(context).guideSeen = true,
        ),
        onTap: () => showGuide(context),
      ),
    ),
  );
}
