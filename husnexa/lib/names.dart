import 'dart:math';

import 'package:flutter/material.dart';

import 'look.dart';
import 'words.dart';

/// The names a new device can get. Each has its own picture and color, so that a device is recognized without reading.
/// The words are in lib/words; in Urdu they are places, animals and rivers of Pakistan, which also gave the keys.
enum Mark {
  shaheen,
  markhor,
  k2,
  hunza,
  khyber,
  chenab,
  thar,
  chinar,
  gwadar,
  ravi,
  ziarat,
  mehran,
  jugnu,
  sitara,
  chaand,
  chiragh;

  /// The name in the language of this device: Falcon, Halcón, Shaheen...
  String get title => say('mark_$name');

  /// Whether a text is the name of this picture in any language.
  bool isCalled(String text) => Lang.values.any((l) => l.words['mark_$name'] == text);

  /// A name the owner did not type is shown in the language of who reads it.
  static String shown(String text, Mark? mark) => mark != null && mark.isCalled(text) ? mark.title : text;

  static Mark random() => values[Random().nextInt(values.length)];

  /// Unknown pictures come from a newer version of the app.
  static Mark? find(String? key) => values.where((m) => m.name == key).firstOrNull;

  Color color(Soft soft) => soft.all[index % soft.all.length];
}

/// Draws the picture of a name. All pictures use a field of 24 by 24.
class MarkIcon extends StatelessWidget {
  final Mark mark;
  final double size;
  final Color? color;

  const MarkIcon(this.mark, {super.key, this.size = 28, this.color});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _MarkPainter(mark, color ?? Soft.of(context).ink));
}

class _MarkPainter extends CustomPainter {
  final Mark mark;
  final Color color;

  _MarkPainter(this.mark, this.color);

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark || old.color != color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = color;
    Path open(List<double> p) {
      final path = Path()..moveTo(p[0], p[1]);
      for (var i = 2; i < p.length; i += 2) {
        path.lineTo(p[i], p[i + 1]);
      }
      return path;
    }

    void lines(List<double> p) => canvas.drawPath(open(p), line);
    void shape(List<double> p) => canvas.drawPath(open(p)..close(), line);
    void dot(double x, double y, double r) => canvas.drawCircle(Offset(x, y), r, fill);
    void ring(double x, double y, double r) => canvas.drawCircle(Offset(x, y), r, line);
    void wave(double y, {double from = 3, double to = 21}) {
      final path = Path()..moveTo(from, y);
      final step = (to - from) / 4;
      for (var i = 0; i < 4; i++) {
        path.relativeQuadraticBezierTo(step / 2, i.isEven ? -3 : 3, step, 0);
      }
      canvas.drawPath(path, line);
    }

    switch (mark) {
      case Mark.shaheen:
        // Wide wings, seen from below.
        canvas.drawPath(
          Path()
            ..moveTo(12, 5)
            ..quadraticBezierTo(13.6, 6.2, 13.6, 8.4)
            ..quadraticBezierTo(18, 6.4, 22, 8.2)
            ..quadraticBezierTo(18.6, 13.4, 13.8, 13.2)
            ..lineTo(15.4, 19)
            ..lineTo(12, 17.4)
            ..lineTo(8.6, 19)
            ..lineTo(10.2, 13.2)
            ..quadraticBezierTo(5.4, 13.4, 2, 8.2)
            ..quadraticBezierTo(6, 6.4, 10.4, 8.4)
            ..quadraticBezierTo(10.4, 6.2, 12, 5)
            ..close(),
          line,
        );
      case Mark.markhor:
        // The twisted horns.
        lines([9.6, 11, 7, 8.6, 8.2, 6.6, 5, 4.6, 5.6, 2.4]);
        lines([14.4, 11, 17, 8.6, 15.8, 6.6, 19, 4.6, 18.4, 2.4]);
        lines([8.6, 12, 4.6, 12.4]);
        lines([15.4, 12, 19.4, 12.4]);
        shape([8.6, 11, 15.4, 11, 14, 18, 12, 21.4, 10, 18]);
      case Mark.k2:
        shape([2.4, 19.6, 12, 4, 21.6, 19.6]);
        lines([8.6, 9.6, 10.6, 11.6, 12, 9.8, 13.6, 11.6, 15.4, 9.6]);
      case Mark.hunza:
        // An apricot blossom.
        for (var i = 0; i < 5; i++) {
          final a = -pi / 2 + i * 2 * pi / 5;
          ring(12 + cos(a) * 5.3, 12 + sin(a) * 5.3, 3.3);
        }
        dot(12, 12, 1.7);
      case Mark.khyber:
        // The gate at the pass.
        lines([3, 20, 3, 6, 7, 6, 7, 9, 17, 9, 17, 6, 21, 6, 21, 20]);
        canvas.drawPath(
          Path()
            ..moveTo(9, 20)
            ..lineTo(9, 15.6)
            ..quadraticBezierTo(9, 12.8, 12, 12.4)
            ..quadraticBezierTo(15, 12.8, 15, 15.6)
            ..lineTo(15, 20),
          line,
        );
        lines([2, 20, 22, 20]);
      case Mark.chenab:
        wave(7);
        wave(12.5);
        wave(18);
      case Mark.thar:
        // The sun over the dunes.
        ring(16, 7.4, 3);
        canvas.drawPath(
          Path()
            ..moveTo(2, 17)
            ..quadraticBezierTo(7.4, 10, 13, 15.6)
            ..quadraticBezierTo(17.4, 12.6, 22, 17),
          line,
        );
        lines([4, 20.6, 20, 20.6]);
      case Mark.chinar:
        // The leaf.
        shape([
          ...[12, 2.6, 14, 7, 17.6, 5.4, 17, 9.4, 21.4, 9.6, 18.4, 13, 20, 16, 14.6, 16],
          ...[12, 17.6, 9.4, 16, 4, 16, 5.6, 13, 2.6, 9.6, 7, 9.4, 6.4, 5.4, 10, 7],
        ]);
        lines([12, 10, 12, 21.6]);
      case Mark.gwadar:
        // An anchor for the harbor.
        ring(12, 4.8, 2);
        lines([12, 6.8, 12, 20.6]);
        lines([8.4, 10, 15.6, 10]);
        canvas.drawPath(
          Path()
            ..moveTo(4, 13.6)
            ..quadraticBezierTo(5, 20.6, 12, 20.6)
            ..quadraticBezierTo(19, 20.6, 20, 13.6),
          line,
        );
      case Mark.ravi:
        // A boat.
        shape([3, 14, 21, 14, 17.6, 18, 6.4, 18]);
        shape([12, 3.4, 12, 11.4, 18, 11.4]);
        lines([9, 6.4, 9, 11.4]);
        wave(21.4, from: 5, to: 19);
      case Mark.ziarat:
        // A juniper.
        shape([12, 2.6, 16.4, 9, 14.4, 9, 19, 16.4, 5, 16.4, 9.6, 9, 7.6, 9]);
        lines([12, 16.4, 12, 21.4]);
      case Mark.mehran:
        // The river between its fields.
        canvas.drawPath(
          Path()
            ..moveTo(9, 3)
            ..cubicTo(3, 9, 15, 13, 7, 21),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(15, 3)
            ..cubicTo(9, 9, 21, 13, 14, 21),
          line,
        );
        dot(4.4, 7, 1.2);
        dot(19.6, 7.4, 1.2);
        dot(4.6, 15.4, 1.2);
        dot(20, 17, 1.2);
      case Mark.jugnu:
        // A firefly.
        canvas.drawOval(const Rect.fromLTRB(9, 8, 15, 18.6), line);
        lines([9.4, 12.4, 14.6, 12.4]);
        dot(12, 15.6, 1.5);
        lines([10.6, 8, 9, 5]);
        lines([13.4, 8, 15, 5]);
        lines([5.6, 16, 3.4, 17]);
        lines([18.4, 16, 20.6, 17]);
        lines([5.4, 11.6, 3, 11]);
        lines([18.6, 11.6, 21, 11]);
      case Mark.sitara:
        shape([
          for (var i = 0; i < 10; i++) ...[
            12 + cos(-pi / 2 + i * pi / 5) * (i.isEven ? 9.6 : 4.4),
            12.6 + sin(-pi / 2 + i * pi / 5) * (i.isEven ? 9.6 : 4.4),
          ],
        ]);
      case Mark.chaand:
        canvas.drawPath(
          Path.combine(
            PathOperation.difference,
            Path()..addOval(Rect.fromCircle(center: const Offset(11.4, 12.4), radius: 8.8)),
            Path()..addOval(Rect.fromCircle(center: const Offset(14.8, 9.6), radius: 7.2)),
          ),
          line,
        );
        dot(17, 7.4, 1.4);
      case Mark.chiragh:
        // An oil lamp.
        canvas.drawPath(
          Path()
            ..moveTo(12, 3)
            ..quadraticBezierTo(16, 7.4, 12, 10.6)
            ..quadraticBezierTo(8, 7.4, 12, 3)
            ..close(),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(3, 13.4)
            ..lineTo(21, 13.4)
            ..quadraticBezierTo(19, 19, 12, 19)
            ..quadraticBezierTo(5, 19, 3, 13.4)
            ..close(),
          line,
        );
        lines([8.6, 21.4, 15.4, 21.4]);
    }
  }
}
