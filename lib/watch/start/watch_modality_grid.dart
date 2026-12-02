/// The four modality buttons the Start screen opens with (plan 314, D-31407): a
/// 2 x 2 grid in the phone's home-tile order and the phone's own colours, the
/// Apple wrist's `WatchModalityStartGridView`.
///
/// On a round screen (plan 353a, D-35301) the same four buttons are round and sit
/// on the corners of a diamond — the grid's reading order becomes top, left,
/// right, bottom — so none is cut by the circle. A square or unknown screen keeps
/// the grid.
///
/// A cell is a label and a tap and nothing else: what a tap means belongs to the
/// Start screen, and what the words and colours are belongs to
/// [WatchModalityStart].
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widgets/watch_screen_shape.dart';
import 'watch_modality_start.dart';
import 'watch_start_screen.dart';

class WatchModalityStartGrid extends StatelessWidget {
  const WatchModalityStartGrid({super.key, required this.onPick});

  final ValueChanged<WatchModalityCell> onPick;

  /// A cell is wider than it is tall (1.4 : 1, the Apple wrist's owner call:
  /// square was too big, a strip too small) and never taller than
  /// [cellMaxHeight], so a tall window does not turn the grid into a wall.
  static const double cellAspectRatio = 1.4;
  static const double cellMaxHeight = 72;
  static const double cellCornerRadius = 12;

  /// The room a label keeps from each side of its cell, so the longest word on
  /// a small watch never touches the edges.
  static const double labelSideInset = 6;

  /// The diamond's button diameter, as a share of the screen width (D-35304):
  /// 64 dp on a 192 dp watch.
  static const double diamondButtonShare = 1 / 3;

  /// How far each button's centre sits from the diamond's centre, as a share of
  /// the screen width: 49 dp on a 192 dp watch, which keeps every button inside
  /// the circle and a 5 dp gap between neighbours.
  static const double diamondOffsetShare = 49 / 192;

  /// A round button's label keeps to this share of its diameter.
  static const double diamondLabelShare = 0.9;

  @override
  Widget build(BuildContext context) {
    final round = WatchScreenShape.isRoundOf(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    return LayoutBuilder(
      builder: (context, constraints) =>
          round ? _diamond(constraints, screenWidth) : _grid(constraints),
    );
  }

  Widget _grid(BoxConstraints constraints) {
    final cellWidth = (constraints.maxWidth - WatchStartScreen.rowGap) / 2;
    final cellHeight = math.min(cellWidth / cellAspectRatio, cellMaxHeight);
    final cells = WatchModalityStart.cells;
    Widget cellAt(int index) => SizedBox(
      width: cellWidth,
      height: cellHeight,
      child: _ModalityCell(
        cell: cells[index],
        onTap: () => onPick(cells[index]),
        round: false,
      ),
    );
    Widget rowOf(int first) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        cellAt(first),
        const SizedBox(width: WatchStartScreen.rowGap),
        cellAt(first + 1),
      ],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        rowOf(0),
        const SizedBox(height: WatchStartScreen.rowGap),
        rowOf(2),
      ],
    );
  }

  Widget _diamond(BoxConstraints constraints, double screenWidth) {
    var diameter = screenWidth * diamondButtonShare;
    var offset = screenWidth * diamondOffsetShare;
    var side = 2 * offset + diameter;
    // Never wider than the room the list gives: shrink the whole diamond.
    if (constraints.hasBoundedWidth && side > constraints.maxWidth) {
      final scale = constraints.maxWidth / side;
      diameter *= scale;
      offset *= scale;
      side = constraints.maxWidth;
    }
    final cells = WatchModalityStart.cells;
    final centre = side / 2;
    // Cells 0..3 in the grid's reading order -> top, left, right, bottom.
    final centres = <Offset>[
      Offset(centre, centre - offset),
      Offset(centre - offset, centre),
      Offset(centre + offset, centre),
      Offset(centre, centre + offset),
    ];
    return Center(
      child: SizedBox(
        width: side,
        height: side,
        child: Stack(
          children: [
            for (var i = 0; i < cells.length; i++)
              Positioned(
                left: centres[i].dx - diameter / 2,
                top: centres[i].dy - diameter / 2,
                width: diameter,
                height: diameter,
                child: _ModalityCell(
                  cell: cells[i],
                  onTap: () => onPick(cells[i]),
                  round: true,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModalityCell extends StatelessWidget {
  const _ModalityCell({
    required this.cell,
    required this.onTap,
    required this.round,
  });

  final WatchModalityCell cell;
  final VoidCallback onTap;
  final bool round;

  @override
  Widget build(BuildContext context) {
    final onColor =
        ThemeData.estimateBrightnessForColor(cell.color) == Brightness.dark
        ? Colors.white
        : Colors.black;
    final label = FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        cell.label,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
          color: onColor,
        ),
      ),
    );
    return Semantics(
      button: true,
      label: WatchModalityStart.startSentence(cell.label),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: cell.color,
        shape: round
            ? const CircleBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  WatchModalityStartGrid.cellCornerRadius,
                ),
              ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: round
                ? FractionallySizedBox(
                    widthFactor: WatchModalityStartGrid.diamondLabelShare,
                    child: label,
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WatchModalityStartGrid.labelSideInset,
                    ),
                    child: label,
                  ),
          ),
        ),
      ),
    );
  }
}
