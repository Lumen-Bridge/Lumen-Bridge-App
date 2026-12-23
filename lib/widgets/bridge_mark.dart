import 'package:flutter/material.dart';

/// Two overlapping spans shared by the drawer, welcome prompt and replies.
class BridgeMark extends StatelessWidget {
  const BridgeMark({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(width, width * .55),
    painter: _BridgePainter(Theme.of(context).colorScheme.primary),
  );
}

class _BridgePainter extends CustomPainter {
  const _BridgePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = .085;
    canvas.scale(size.width, size.height);
    for (final x in [.05, .35]) {
      canvas.drawPath(
        Path()
          ..moveTo(x, .8)
          ..quadraticBezierTo(x + .30, -.38, x + .60, .8),
        stroke,
      );
    }
  }

  @override
  bool shouldRepaint(_BridgePainter oldDelegate) => oldDelegate.color != color;
}
