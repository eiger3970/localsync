// Copied as-is from the MatchEasy package (kworld products/matcheasy/flutter/lib) - change it there first.
// © 2026-2027 kworld.space - licence: LICENSE.txt
// The MatchEasy symbol (same drawing as the website's src/components/matcheasy_mark.tsx): two fields - the first,
// and the second filled to match - with a tick. Every form with MatchEasy shows it once, so people learn to look
// for it:
//   - copy on:  MatchEasyCopyButton (copy_button.dart) in field 1 - the symbol IS the button
//   - copy off: MatchEasyBadge in field 2's suffix - faint, green when it catches a typo or the fields match,
//               not a Tab stop; a tap shows "Typo check by MatchEasy"
import 'package:flutter/material.dart';

const kMatchEasyGreen = Color(0xFF00FF41);

class MatchEasyMark extends StatelessWidget {
  final double size;
  final Color color; // the first field's colour
  final double opacity;
  const MatchEasyMark({super.key, this.size = 20, this.color = const Color(0xFFF0EEFF), this.opacity = 1});
  @override
  Widget build(BuildContext context) => Opacity(
        opacity: opacity,
        child: CustomPaint(size: Size.square(size), painter: _MarkPainter(color)),
      );
}

class _MarkPainter extends CustomPainter {
  final Color color;
  _MarkPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24;
    canvas.scale(s);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    final green = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = kMatchEasyGreen;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(2, 4, 15, 6), const Radius.circular(2)), line);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(2, 14, 15, 6), const Radius.circular(2)),
        Paint()..color = kMatchEasyGreen.withValues(alpha: 0.14));
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(2, 14, 15, 6), const Radius.circular(2)), green);
    canvas.drawLine(const Offset(5, 7), const Offset(11, 7), line..strokeWidth = 1.6);
    canvas.drawLine(const Offset(5, 17), const Offset(11, 17), line);
    canvas.drawPath(
        Path()
          ..moveTo(18.5, 12.5)
          ..lineTo(20.3, 14.3)
          ..lineTo(23, 11),
        green..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

/// Field 2's badge when copy is off: faint while typing, full green when [lit] (a typo is marked, or the two fields
/// match). Not focusable; a tap or long-press shows the tooltip.
class MatchEasyBadge extends StatelessWidget {
  final bool lit;
  final String tooltip;
  const MatchEasyBadge({super.key, required this.lit, this.tooltip = 'Typo check by MatchEasy · kworld.space/matcheasy'});
  @override
  Widget build(BuildContext context) => ExcludeFocus(
        child: Tooltip(
          message: tooltip,
          triggerMode: TooltipTriggerMode.tap,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 250),
              opacity: lit ? 1 : 0.35,
              child: const MatchEasyMark(size: 20),
            ),
          ),
        ),
      );
}
