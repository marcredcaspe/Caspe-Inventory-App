import 'package:flutter/material.dart';

/// Makes the words, numbers and icons of the whole app bigger. The space around them
/// stays the same, and each box grows only as much as what is inside it.
class BiggerText extends StatelessWidget {
  const BiggerText({super.key, required this.percent, required this.child});
  final int percent;
  final Widget child;

  /// The pages are made to fit up to this, together with the device's own text size.
  static const most = 1.6;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scale = (mq.textScaler.scale(20) / 20 * percent / 100).clamp(1.0, most);
    return MediaQuery(data: mq.copyWith(textScaler: TextScaler.linear(scale)), child: child);
  }
}

extension Grow on BuildContext {
  /// A size made for normal text, such as the width of a price column, fitted to the
  /// text size in use.
  double grow(double size) => MediaQuery.textScalerOf(this).scale(20) / 20 * size;
}
