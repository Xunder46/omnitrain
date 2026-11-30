import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../../core/utils/share_card_content.dart';
import 'share_card_parts.dart';

/// The themed share card (plan 351a D-35108, D-35109; layout plan 351c;
/// height plan 351d): a 360 px wide image, 450 px tall up to four exercise
/// rows and taller for more, that prints only what [content] carries — no
/// record claim.
///
/// A `primary` bar tops the card; the title and date line are centred; one
/// hero figure leads, the other figures sit small under it, the exercise
/// rows follow, and a footer carries the themed logo and the app name.
///
/// Every colour comes from the active theme, read at build time, and the
/// card renders inside its own [MediaQuery] with `TextScaler.noScaling`
/// so the captured PNG is the same whatever the phone's text size.
class SessionShareCard extends StatelessWidget {
  final ShareCardContent content;

  /// Key of the [RepaintBoundary] a capture renders from, so the PNG is
  /// the card alone.
  final GlobalKey? boundaryKey;

  static const double logicalWidth = 360;

  /// The card's height with up to [baseRows] exercise rows.
  static const double logicalHeight = 450;

  /// The rows the base height holds; each further row grows the card.
  static const int baseRows = 4;

  /// Height one exercise row takes: its two lines and the rule under it.
  static const double rowSlotHeight = 43;
  static const double _rowLinesHeight = 38;

  /// Height of the accent bar on top of the card.
  static const double accentBarHeight = ShareCardAccentBar.height;

  /// Side of the footer logo.
  static const double logoSize = ShareCardFooter.logoSize;

  const SessionShareCard({super.key, required this.content, this.boundaryKey});

  /// The card's height for [content] (plan 351d D-35401): the base height up
  /// to [baseRows] rows, then one [rowSlotHeight] per further row. The width
  /// never changes, so the capture is 1080 px wide and as tall as needed.
  static double heightFor(ShareCardContent content) =>
      logicalHeight +
      (content.rows.length > baseRows
          ? (content.rows.length - baseRows) * rowSlotHeight
          : 0);

  @override
  Widget build(BuildContext context) {
    final colors = OmniTheme.colorsForTheme(OmniTheme.activeTheme);
    final textTheme = Theme.of(context).textTheme;

    return RepaintBoundary(
      key: boundaryKey,
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
        child: SizedBox(
          width: logicalWidth,
          height: heightFor(content),
          child: ColoredBox(
            color: colors.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ShareCardAccentBar(colors: colors),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ShareCardHeader(
                          title: content.title,
                          dateLine: content.dateLine,
                          colors: colors,
                        ),
                        Expanded(
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(
                                width: logicalWidth - 48,
                                child: _buildFigures(colors, textTheme),
                              ),
                            ),
                          ),
                        ),
                        _buildRows(colors, textTheme),
                        if (content.moreLine != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              content.moreLine!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(
                                fontSize: 13,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                        Divider(height: 1, thickness: 1, color: colors.divider),
                        const SizedBox(height: 8),
                        ShareCardFooter(text: content.footer, colors: colors),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The hero figure with its label, and the other figures under it.
  Widget _buildFigures(OmniThemeColors colors, TextTheme textTheme) {
    final hero = content.hero;
    if (hero == null) return const SizedBox.shrink();
    final stats = content.stats;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            hero.value,
            maxLines: 1,
            textAlign: TextAlign.center,
            style: textTheme.titleLarge?.copyWith(
              fontSize: 64,
              height: 1.1,
              fontWeight: FontWeight.w800,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          hero.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: textTheme.bodySmall?.copyWith(
            fontSize: 12,
            letterSpacing: 2,
            color: colors.textMuted,
          ),
        ),
        if (stats.isNotEmpty) ...[
          const SizedBox(height: 14),
          ShareCardStats(stats: stats, colors: colors),
        ],
      ],
    );
  }

  Widget _buildRows(OmniThemeColors colors, TextTheme textTheme) {
    if (content.rows.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 5, thickness: 1, color: colors.divider),
        for (var i = 0; i < content.rows.length; i++) ...[
          if (i > 0) Divider(height: 5, thickness: 1, color: colors.divider),
          // A fixed slot per row, so the card's height is exactly what
          // [heightFor] says.
          SizedBox(
            height: _rowLinesHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  content.rows[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleLarge?.copyWith(
                    fontSize: 15,
                    color: colors.textDominant,
                  ),
                ),
                Text(
                  content.rows[i].items,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
