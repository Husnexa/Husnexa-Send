import 'dart:math';

import 'package:flutter/material.dart';

import '../look.dart';
import '../names.dart';
import '../words.dart';

/// The small moving pictures of the guide. They are drawn with the colors and words of the app,
/// so they are right in every language and in both themes.
enum Movie {
  near(9.6, _near, [1.4, 4]),
  far(13, _far, [3.6, 5.2, 8.6, 9.6]),
  web(11, _web, [3.8, 6.2]);

  /// How long it plays, in seconds.
  final double length;
  final List<Widget> Function(_Stage) _draw;

  /// When the next line of the guide begins.
  final List<double> _lines;

  const Movie(this.length, this._draw, this._lines);

  /// The picture that stays when nothing moves: the file has arrived.
  double get end => length - .8;

  int line(double time) => _lines.where((start) => time >= start).length;
}

class MoviePicture extends StatelessWidget {
  static const size = Size(360, 246);

  final Movie movie;
  final double time;

  const MoviePicture(this.movie, this.time, {super.key});

  @override
  Widget build(BuildContext context) => FittedBox(
    child: MediaQuery.withNoTextScaling(
      // The two devices keep their places in every language.
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox.fromSize(
          size: size,
          child: Stack(clipBehavior: Clip.none, children: movie._draw(_Stage(context, time))),
        ),
      ),
    ),
  );
}

const _file = 'Letter.pdf';
const _code = ['K7QM', '4XTR', 'B2WN', '9HCF'];

/// What all pictures need: the moment, the colors and the parts they are made of.
class _Stage {
  final double time;
  final Soft soft;
  final ColorScheme colors;

  _Stage(BuildContext context, this.time) : soft = Soft.of(context), colors = Theme.of(context).colorScheme;

  Color get frame => Color.lerp(soft.ink, colors.surface, colors.brightness == Brightness.dark ? .55 : .1)!;

  /// From 0 to 1 between two moments.
  double part(double from, double to) => Curves.easeInOut.transform(((time - from) / (to - from)).clamp(0, 1));

  Widget at(double x, double y, double width, double height, Widget child) =>
      Positioned(left: x, top: y, width: width, height: height, child: child);

  Widget fade(double opacity, Widget child) =>
      opacity <= 0 ? const SizedBox() : Opacity(opacity: opacity, child: child);

  /// A text that always fits its place, however long it is in some language.
  Widget words(
    double x,
    double y,
    double width,
    double height,
    String text, {
    double size = 11,
    bool strong = false,
    Color? color,
  }) => at(
    x,
    y,
    width,
    height,
    FittedBox(
      fit: BoxFit.scaleDown,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: height > size * 2 ? width : double.infinity),
        child: Text(
          text,
          textAlign: TextAlign.center,
          textDirection: const {Lang.arabic, Lang.persian, Lang.urdu}.contains(currentLang)
              ? TextDirection.rtl
              : TextDirection.ltr,
          style: TextStyle(
            fontSize: size,
            height: 1.25,
            color: color ?? soft.ink,
            fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
      ),
    ),
  );

  Widget box(
    double x,
    double y,
    double width,
    double height,
    Color color, {
    double radius = 12,
    Color? line,
    Widget? child,
  }) => at(
    x,
    y,
    width,
    height,
    DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
        border: line == null ? null : Border.all(color: line, width: 1.5),
      ),
      child: child == null ? null : Center(child: child),
    ),
  );

  Icon icon(IconData icon, double size, [Color? color]) => Icon(icon, size: size, color: color ?? soft.ink);

  Widget phone(double x, List<Widget> screen) => _device(x, 4, 118, 238, 20, screen);

  List<Widget> computer(double x, double y, List<Widget> screen) => [
    at(x + 95, y + 146, 16, 16, ColoredBox(color: frame)),
    box(x + 63, y + 160, 80, 5, frame, radius: 3),
    _device(x, y, 206, 148, 14, screen),
  ];

  Widget _device(double x, double y, double width, double height, double radius, List<Widget> screen) => at(
    x,
    y,
    width,
    height,
    DecoratedBox(
      decoration: BoxDecoration(color: frame, borderRadius: BorderRadius.circular(radius)),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - 4),
          child: ColoredBox(
            color: colors.surface,
            child: Stack(children: screen),
          ),
        ),
      ),
    ),
  );

  /// A whole screen that comes and goes.
  Widget screen(double opacity, List<Widget> children) => Positioned.fill(
    child: fade(
      opacity,
      ColoredBox(
        color: colors.surface,
        child: Stack(children: children),
      ),
    ),
  );

  List<Widget> mark(Mark mark, double x, double y, double size) => [
    box(
      x,
      y,
      size,
      size,
      mark.color(soft),
      radius: size * .32,
      child: MarkIcon(mark, size: size * .62),
    ),
  ];

  List<Widget> tile(double x, double y, double width, double height, Color color, IconData picture, [String? text]) => [
    box(x, y, width, height, color),
    at(x, y + 3, width, text == null ? height - 6 : height - 18, Center(child: icon(picture, 17))),
    if (text != null) words(x + 3, y + height - 16, width - 6, 13, text, size: 9),
  ];

  /// The chosen file.
  Widget pill(double x, double y, double width, double opacity) => at(
    x,
    y,
    width,
    20,
    fade(
      opacity,
      Stack(
        children: [
          box(0, 0, width, 20, colors.primary, radius: 10),
          words(6, 2, width - 12, 16, _file, size: 10, strong: true, color: colors.onPrimary),
        ],
      ),
    ),
  );

  List<Widget> question(Mark from, {required bool wide}) {
    final width = wide ? 198.0 : 110.0;
    final (yes, no) = wide
        ? (const Offset(102, 100), const Offset(12, 100))
        : (const Offset(8, 146), const Offset(8, 182));
    final button = wide ? 84.0 : 94.0;
    return [
      ...mark(from, width / 2 - 17, wide ? 10 : 24, 34),
      words(8, wide ? 48 : 66, width - 16, wide ? 28 : 44, say('wants_files', [from.title]), size: 11, strong: true),
      words(8, wide ? 78 : 114, width - 16, 14, _file, size: 10),
      box(no.dx, no.dy, button, 28, Colors.transparent, radius: 14, line: colors.outline),
      words(no.dx + 7, no.dy + 6, button - 14, 16, say('decline')),
      box(yes.dx, yes.dy, button, 28, colors.primary, radius: 14),
      words(yes.dx + 7, yes.dy + 6, button - 14, 16, say('accept'), strong: true, color: colors.onPrimary),
    ];
  }

  /// First the bar, then the tick.
  List<Widget> arriving(double width, double middle, double from, double to) {
    final there = part(to, to + .3), line = width - 40;
    return [
      Positioned.fill(
        child: fade(
          1 - there,
          Stack(
            children: [
              words(8, middle + 26, width - 16, 15, say('note_receiving'), size: 10),
              box(20, middle + 46, line, 6, colors.outlineVariant, radius: 3),
              box(20, middle + 46, line * part(from, to), 6, colors.primary, radius: 3),
            ],
          ),
        ),
      ),
      Positioned.fill(
        child: fade(
          there,
          Stack(
            children: [
              box(
                width / 2 - 13,
                middle + 24,
                26,
                26,
                colors.primary,
                radius: 13,
                child: icon(Icons.check_rounded, 19, colors.onPrimary),
              ),
              words(8, middle + 53, width - 16, 16, say('done_got'), size: 12, strong: true),
            ],
          ),
        ),
      ),
    ];
  }

  /// A file on its way from one place to the other.
  Widget flying(Offset from, Offset to, double start, double stop, double gone) {
    final way = part(start, stop);
    final place = Offset.lerp(from, to, way)! - Offset(0, 34 * sin(pi * way));
    return at(
      place.dx - 16,
      place.dy - 20,
      32,
      40,
      fade(
        part(start - .1, start + .1) * (1 - part(gone - .4, gone)),
        DecoratedBox(
          decoration: BoxDecoration(
            color: soft.sky,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: soft.ink, width: 1.5),
          ),
          child: icon(Icons.notes_rounded, 20),
        ),
      ),
    );
  }

  /// The finger: where it is at which moment, and when it taps.
  List<Widget> finger(List<(double, Offset)> way, List<double> taps, double gone) {
    final next = way.indexWhere((stop) => stop.$1 > time);
    final (from, to) = next < 0 ? (way.last, way.last) : (way[max(0, next - 1)], way[next]);
    final place = Offset.lerp(from.$2, to.$2, to.$1 > from.$1 ? part(from.$1, to.$1) : 1)!;
    final tap = taps.where((t) => time >= t && time < t + .6).firstOrNull;
    final ring = tap == null ? 0.0 : (time - tap) / .6;
    Widget dot(double size, Color color, {bool line = false}) => at(
      place.dx - size / 2,
      place.dy - size / 2,
      size,
      size,
      DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: line ? null : color,
          border: line ? Border.all(color: color, width: 2.5) : null,
        ),
      ),
    );
    final seen = part(way.first.$1, way.first.$1 + .4) * (1 - part(gone - .3, gone));
    return [
      if (seen > 0) ...[
        if (tap != null) dot(14 + 30 * ring, colors.primary.withValues(alpha: 1 - ring), line: true),
        dot(22, soft.ink.withValues(alpha: .22 * seen)),
        dot(12, soft.ink.withValues(alpha: .78 * seen)),
      ],
    ];
  }
}

const _wave = Mark.chenab, _desert = Mark.thar;

List<Widget> _near(_Stage s) {
  final soft = s.soft;
  final back = 1 - s.part(9.2, 9.6);
  return [
    s.phone(2, [
      s.screen(1, [
        s.words(6, 10, 98, 14, say('nearby'), size: 10, strong: true),
        Positioned.fill(
          child: s.fade(
            s.part(1, 1.4) * back,
            Stack(
              children: [...s.mark(_wave, 35, 30, 40), s.words(6, 73, 98, 14, _wave.title, size: 10, strong: true)],
            ),
          ),
        ),
        s.pill(8, 94, 94, s.part(2.4, 2.7) * back),
        ...s.tile(8, 122, 45, 44, soft.sky, Icons.insert_drive_file_outlined, say('file')),
        ...s.tile(57, 122, 45, 44, soft.pink, Icons.image_outlined, say('photos')),
        ...s.tile(8, 171, 45, 44, soft.butter, Icons.folder_outlined, say('folder')),
        ...s.tile(57, 171, 45, 44, soft.lavender, Icons.notes_rounded, say('text')),
      ]),
    ]),
    ...s.computer(150, 34, [
      s.screen(s.part(.3, .8) * back, [
        s.box(8, 8, 182, 46, soft.mint, radius: 14),
        s.at(16, 16, 30, 30, MarkIcon(_wave, size: 30)),
        s.words(52, 12, 132, 20, _wave.title, size: 14, strong: true),
        s.words(52, 33, 132, 14, say('ready'), size: 10),
        ...s.tile(8, 62, 56, 32, soft.sky, Icons.insert_drive_file_outlined),
        ...s.tile(71, 62, 56, 32, soft.butter, Icons.folder_outlined),
        ...s.tile(134, 62, 56, 32, soft.lavender, Icons.notes_rounded),
        s.box(8, 101, 88, 30, soft.lavender),
        s.box(102, 101, 88, 30, soft.sky),
      ]),
      s.screen(s.part(4.2, 4.5) * (1 - s.part(6.3, 6.5)), s.question(_desert, wide: true)),
      s.screen(s.part(6.2, 6.4) * back, s.arriving(198, 60, 6.5, 8)),
    ]),
    s.flying(const Offset(62, 108), const Offset(253, 72), 6.5, 8, 9.6),
    ...s.finger(
      const [
        (1.3, Offset(100, 215)),
        (2.1, Offset(46, 144)),
        (2.8, Offset(46, 144)),
        (3.6, Offset(75, 66)),
        (4.1, Offset(75, 66)),
      ],
      const [2.2, 3.7],
      4.3,
    ),
    ...s.finger(const [(4.7, Offset(300, 190)), (5.6, Offset(328, 164)), (6.3, Offset(328, 164))], const [5.7], 6.4),
  ];
}

List<Widget> _far(_Stage s) {
  final soft = s.soft;
  final back = 1 - s.part(12.6, 13);
  List<Widget> home() => [
    ...s.tile(8, 12, 45, 36, soft.sky, Icons.insert_drive_file_outlined),
    ...s.tile(57, 12, 45, 36, soft.pink, Icons.image_outlined),
    s.box(8, 56, 94, 74, soft.lavender, radius: 14),
    s.at(8, 62, 94, 26, Center(child: s.icon(Icons.public_rounded, 22))),
    s.words(12, 90, 86, 34, say('far_send'), strong: true),
    s.box(8, 138, 94, 74, soft.sky, radius: 14),
    s.at(8, 144, 94, 26, Center(child: s.icon(Icons.pin_outlined, 22))),
    s.words(12, 172, 86, 34, say('far_get'), strong: true),
  ];
  List<Widget> code(double y, int letters) => [
    s.box(8, y, 94, 50, soft.butter, radius: 12),
    for (final row in [0, 1])
      s.words(
        12,
        y + 7 + row * 18,
        86,
        18,
        '${_code[row * 2]} ${_code[row * 2 + 1]}'.characters
            .take((letters - row * 9).clamp(0, 9))
            .toString()
            .padRight(1),
        size: 13,
        strong: true,
      ),
  ];
  final talk = s.part(3.9, 5);
  return [
    // The world between the two.
    for (var i = 0; i < 7; i++) s.box(125 + i * 16.5, 122, 9, 3, s.frame.withValues(alpha: .4), radius: 2),
    s.at(
      155,
      98,
      50,
      50,
      DecoratedBox(
        decoration: BoxDecoration(color: soft.lavender, shape: BoxShape.circle),
      ),
    ),
    s.at(155, 98, 50, 50, Center(child: s.icon(Icons.public_rounded, 40))),
    s.phone(2, [
      s.screen(1, home()),
      s.screen(s.part(2, 2.3) * back, [
        s.words(8, 14, 94, 48, say('code_title'), strong: true),
        ...code(70, 18),
        s.pill(8, 132, 94, 1),
        s.words(8, 160, 94, 46, say(s.time < 11 ? 'code_note' : 'done_sent'), size: 10, strong: s.time >= 11),
      ]),
    ]),
    s.phone(240, [
      s.screen(1, home()),
      s.screen(s.part(6.1, 6.4) * back, [
        s.words(8, 24, 94, 40, say('enter_code'), strong: true),
        ...code(76, ((s.time - 6.4) * 16).clamp(0, 18).round()),
      ]),
      s.screen(s.part(7.7, 8) * back, s.question(_desert, wide: false)),
      s.screen(s.part(9.3, 9.5) * back, s.arriving(110, 96, 9.6, 11.4)),
    ]),
    // The code goes over in a chat.
    s.at(
      78 + 164 * talk,
      70 - 36 * sin(pi * talk),
      74,
      30,
      s.fade(
        s.part(3.6, 3.9) * (1 - s.part(5.2, 5.5)),
        Stack(
          children: [
            s.box(0, 0, 74, 30, s.colors.surface, radius: 12, line: soft.ink),
            s.at(4, 0, 18, 30, Center(child: s.icon(Icons.chat_bubble_outline_rounded, 13))),
            s.words(23, 7, 46, 16, '${_code[0]}…', size: 11, strong: true),
          ],
        ),
      ),
    ),
    s.flying(const Offset(61, 146), const Offset(299, 82), 9.6, 11.4, 13),
    ...s.finger(const [(.3, Offset(90, 215)), (1.2, Offset(88, 128)), (1.9, Offset(88, 128))], const [1.3], 2.1),
    ...s.finger(const [(5, Offset(270, 60)), (5.7, Offset(328, 210)), (6.2, Offset(328, 210))], const [5.8], 6.4),
    ...s.finger(const [(8, Offset(280, 215)), (8.7, Offset(334, 178)), (9.3, Offset(334, 178))], const [8.8], 9.4),
  ];
}

List<Widget> _web(_Stage s) {
  final soft = s.soft;
  final back = 1 - s.part(10.6, 11);
  final look = s.part(4, 5.2), got = s.part(9.2, 9.5) * back;
  return [
    ...s.computer(2, 34, [
      s.screen(1, [
        s.pill(8, 8, 182, s.part(1.5, 1.8) * back),
        ...s.tile(8, 34, 42, 40, soft.sky, Icons.insert_drive_file_outlined, say('file')),
        ...s.tile(55, 34, 42, 40, soft.butter, Icons.folder_outlined, say('folder')),
        ...s.tile(102, 34, 42, 40, soft.lavender, Icons.notes_rounded, say('text')),
        ...s.tile(149, 34, 41, 40, soft.mint, Icons.content_paste_rounded, say('paste')),
        s.box(8, 84, 182, 46, soft.butter, radius: 14),
        s.at(14, 84, 34, 46, Center(child: s.icon(Icons.qr_code_2_rounded, 26))),
        s.words(50, 92, 132, 30, say('web'), size: 13, strong: true),
      ]),
      s.screen(s.part(3, 3.3) * back, [
        s.words(8, 8, 182, 18, say('web'), size: 12, strong: true),
        s.box(
          50,
          32,
          98,
          98,
          Colors.white,
          radius: 10,
          child: s.icon(Icons.qr_code_2_rounded, 94, const Color(0xFF24383A)),
        ),
      ]),
    ]),
    s.phone(238, [
      // The camera of the other phone.
      const Positioned.fill(child: ColoredBox(color: Color(0xFF2B3336))),
      s.at(35, 196, 40, 22, Center(child: s.icon(Icons.photo_camera_outlined, 20, Colors.white70))),
      s.at(
        15,
        66,
        80,
        80,
        s.fade(
          look * back,
          Transform.scale(
            scale: .6 + .4 * look,
            child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
              child: Center(child: s.icon(Icons.qr_code_2_rounded, 74, const Color(0xFF24383A))),
            ),
          ),
        ),
      ),
      s.at(
        7,
        58,
        96,
        96,
        Icon(Icons.crop_free_rounded, size: 96, color: s.time > 5.2 ? const Color(0xFF8FE0C2) : Colors.white70),
      ),
      s.screen(s.part(5.6, 5.9) * back, [
        s.box(6, 8, 98, 20, s.colors.surfaceContainer, radius: 10, line: s.colors.outlineVariant),
        s.words(12, 10, 86, 16, '192.168.1.7', size: 10),
        s.words(8, 36, 94, 20, _wave.title, size: 14, strong: true),
        s.box(6, 64, 98, 48, soft.mint, radius: 13),
        s.words(10, 68, 90, 17, _file, size: 11, strong: true),
        s.at(6, 86, 98, 22, Center(child: s.icon(got > .5 ? Icons.check_circle_rounded : Icons.download_rounded, 19))),
        s.box(6, 120, 98, 48, soft.sky, radius: 13),
        s.at(6, 120, 98, 48, Center(child: s.icon(Icons.upload_rounded, 22))),
        s.words(8, 182, 94, 20, got > .5 ? say('done_got') : '', size: 12, strong: true),
      ]),
    ]),
    s.flying(const Offset(105, 118), const Offset(297, 128), 7.7, 9.2, 9.7),
    ...s.finger(
      const [
        (.2, Offset(60, 160)),
        (1.2, Offset(44, 82)),
        (1.8, Offset(44, 82)),
        (2.5, Offset(176, 152)),
        (3, Offset(176, 152)),
      ],
      const [1.3, 2.6],
      3.2,
    ),
    ...s.finger(const [(6.3, Offset(300, 210)), (7, Offset(334, 108)), (7.6, Offset(334, 108))], const [7.1], 7.8),
  ];
}
