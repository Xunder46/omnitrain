/// Whether the watch's screen is round (plan 353a, D-35302 and D-35303).
///
/// The wear flavor's platform half answers `isRound` on `omnitrain/wear_screen`;
/// `wear_main.dart` asks once before `runApp` and puts the answer above the app in
/// a [WatchScreenShape]. Anything else — no ancestor (tests, desktop harnesses),
/// a missing plugin, an error, a non-bool — reads as square, so a screen that
/// does not ask keeps its square layout.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class WatchScreenShape extends InheritedWidget {
  const WatchScreenShape({
    super.key,
    required this.isRound,
    required super.child,
  });

  final bool isRound;

  /// True only under a [WatchScreenShape] that says round.
  static bool isRoundOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WatchScreenShape>()?.isRound ??
      false;

  @override
  bool updateShouldNotify(WatchScreenShape oldWidget) =>
      oldWidget.isRound != isRound;
}

/// The platform channel the wear flavor answers (`WearScreenChannel.kt`).
const MethodChannel wearScreenChannel = MethodChannel('omnitrain/wear_screen');

/// Asks the platform whether the screen is round; false on any failure.
Future<bool> readWearScreenRound({
  MethodChannel channel = wearScreenChannel,
}) async {
  try {
    return await channel.invokeMethod<bool>('isRound') == true;
  } on Object {
    return false;
  }
}
