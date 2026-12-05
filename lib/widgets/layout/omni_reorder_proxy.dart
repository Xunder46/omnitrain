import 'package:flutter/material.dart';

/// How a card looks while it is held in a drag (plan 345): drawn on its own,
/// slightly lifted, with no elevated Material behind it. Flutter's default
/// proxy wraps the held item in a Material with elevation; the item is the
/// full-width list row, so that showed as a solid band across the screen.
/// Pass as `proxyDecorator:` to every `ReorderableListView` of exercise cards.
Widget omniReorderProxyDecorator(
  Widget child,
  int index,
  Animation<double> animation,
) {
  return AnimatedBuilder(
    animation: animation,
    builder: (context, child) {
      final lift = Curves.easeInOut.transform(animation.value);
      return Material(
        type: MaterialType.transparency,
        child: Transform.scale(scale: 1 + 0.02 * lift, child: child),
      );
    },
    child: child,
  );
}
