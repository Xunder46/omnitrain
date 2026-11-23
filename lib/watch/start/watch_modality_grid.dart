/// The four modality buttons the Start screen opens with (plan 314, D-31407): a
/// 2 x 2 grid in the phone's home-tile order and the phone's own colours, the
/// Apple wrist's `WatchModalityStartGridView`.
///
/// A cell is a label and a tap and nothing else: what a tap means belongs to the
/// Start screen, and what the words and colours are belongs to
/// [WatchModalityStart].
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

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

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cellWidth = (constraints.maxWidth - WatchStartScreen.rowGap) / 2;
        final cellHeight = math.min(cellWidth / cellAspectRatio, cellMaxHeight);
        final cells = WatchModalityStart.cells;
        Widget cellAt(int index) => SizedBox(
          width: cellWidth,
          height: cellHeight,
          child: _ModalityCell(
            cell: cells[index],
            onTap: () => onPick(cells[index]),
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
      },
    );
  }
}

class _ModalityCell extends StatelessWidget {
  const _ModalityCell({required this.cell, required this.onTap});

  final WatchModalityCell cell;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onColor =
        ThemeData.estimateBrightnessForColor(cell.color) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return Semantics(
      button: true,
      label: WatchModalityStart.startSentence(cell.label),
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: cell.color,
        borderRadius: BorderRadius.circular(
          WatchModalityStartGrid.cellCornerRadius,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WatchModalityStartGrid.labelSideInset,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  cell.label,
                  maxLines: 1,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: onColor,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
