// The wrist's shared input primitives: the turn counter both rotary surfaces
// accumulate against, and the step button beside their values.
//
// They are one file because they are one pair. A value on the watch is moved
// either by a turn of the crown or by a tap on a control, and both surfaces that
// offer the two must offer them the same way — same detent size, same shape,
// same name for the screen reader.

library;

import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import 'watch_screen_shape.dart';

/// The wrist's one rule for a small screen (plan 282, D-28201). Real Wear OS
/// watches are 192 to 240 dp tall; a phone-sized window is far above that.
abstract final class WatchLayout {
  /// Screens shorter than this many logical pixels get the compact look.
  static const double compactBelow = 260;

  /// Compact heights (D-28203): the primary button and the shell's Menu button.
  static const double compactButtonHeight = 40;
  static const double compactMenuHeight = 32;

  /// Whether the screen [context] sits on is short enough for the compact look.
  /// Needs a `MediaQuery` above [context] (any widget under a `MaterialApp`).
  static bool isCompact(BuildContext context) =>
      MediaQuery.sizeOf(context).height < compactBelow;
}

/// Keeps a full-width piece — a primary button, a top line — inside a round
/// face (plan 353b): on a round screen it pads the piece in to the sides of the
/// face's inscribed square, counting the side room the screen already gives as
/// [alreadyInset]; on a square or unknown screen it adds nothing.
class WatchRoundInset extends StatelessWidget {
  const WatchRoundInset({
    super.key,
    required this.child,
    this.alreadyInset = 0,
  });

  /// Each side of the inscribed square sits this share of the width in from
  /// the face's edge: (1 - 1/sqrt(2)) / 2, 28 dp on a 192 dp watch.
  static const double inscribedSideShare = 0.1464;

  /// The side room the screen's own padding already gives the piece.
  final double alreadyInset;
  final Widget child;

  /// The extra side padding a piece needs on the screen [context] sits on.
  static double sideFor(BuildContext context, {double alreadyInset = 0}) {
    if (!WatchScreenShape.isRoundOf(context)) return 0;
    final inset =
        MediaQuery.sizeOf(context).width * inscribedSideShare - alreadyInset;
    return inset > 0 ? inset : 0;
  }

  /// Each side of a scrolling list keeps this share of the width on a round
  /// screen (10 dp at 192), so a row in the middle of the face is not cut.
  static const double listSideShare = 0.052;

  /// A scrolling list's (or a fitted surface's) padding on the screen
  /// [context] sits on: [base] on a
  /// square or unknown screen; on a round one, sides of at least
  /// [listSideShare] of the width and a top and bottom of at least the
  /// inscribed square's ([inscribedSideShare] of the height), so the first and
  /// last rows can scroll fully inside the circle. [alreadyHorizontal] and
  /// [alreadyVertical] are the room the screen's own padding outside the list
  /// already gives.
  static EdgeInsets listPadding(
    BuildContext context, {
    EdgeInsets base = EdgeInsets.zero,
    double alreadyHorizontal = 0,
    double alreadyVertical = 0,
  }) {
    if (!WatchScreenShape.isRoundOf(context)) return base;
    final size = MediaQuery.sizeOf(context);
    double atLeast(double given, double wanted) => given > wanted
        ? given
        : wanted > 0
        ? wanted
        : 0;
    final side = size.width * listSideShare - alreadyHorizontal;
    final end = size.height * inscribedSideShare - alreadyVertical;
    return EdgeInsets.fromLTRB(
      atLeast(base.left, side),
      atLeast(base.top, end),
      atLeast(base.right, side),
      atLeast(base.bottom, end),
    );
  }

  @override
  Widget build(BuildContext context) {
    final side = sideFor(context, alreadyInset: alreadyInset);
    if (side == 0) return child;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: side),
      child: child,
    );
  }
}

/// Turn accumulated between rotary events, holding the travel that did not add
/// up to a whole detent so the next event finishes it.
class WatchRotaryTurn {
  WatchRotaryTurn({this.pointsPerDetent = defaultPointsPerDetent});

  /// Points of turn that count as one detent. A Digital Crown detent and a Wear
  /// OS rotary notch both arrive as a scroll or a drag, and both are counted
  /// against this.
  static const double defaultPointsPerDetent = 32;

  final double pointsPerDetent;

  double _pending = 0;

  /// How many whole detents [travel] completes, keeping the remainder.
  ///
  /// [travel] is signed movement in points, and the gesture axis runs the other
  /// way: a drag up is a negative delta and means more.
  int detentsFor(double travel) {
    final rising = _pending - travel;
    final whole = (rising / pointsPerDetent).truncateToDouble();
    _pending = rising - whole * pointsPerDetent;
    return whole.toInt();
  }
}

/// A step control beside a value: square, at the icon radius, and named.
class WatchStepButton extends StatelessWidget {
  const WatchStepButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.compact = false,
  });

  /// Wrist-scale icon: `OmniTheme.buttonIconSize` is sized for a full-width
  /// phone screen.
  static const double iconSize = 22;

  final IconData icon;

  /// What the control does, read out as the button's name — an arrow is not a
  /// name.
  final String label;

  /// Null where the control is inert, as on a row a sensor is keeping.
  final VoidCallback? onPressed;

  /// The compact look: a 36 dp square with no tap padding (D-28203).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: iconSize),
      tooltip: label,
      style: IconButton.styleFrom(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(OmniTheme.buttonIconRadius),
        ),
        minimumSize: compact ? const Size.square(36) : null,
        padding: compact ? EdgeInsets.zero : null,
        tapTargetSize: compact ? MaterialTapTargetSize.shrinkWrap : null,
      ),
      onPressed: onPressed,
    );
  }
}
