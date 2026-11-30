import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../../core/utils/share_card_new_best.dart';
import 'share_card_parts.dart';

/// The "New best" share card (plan 351b D-35209, D-35210; look plan 351d
/// D-35402): a fixed 360 x 450 image that prints only what [content]
/// carries — the hero record, no full exercise rows.
///
/// Same look as [SessionShareCard], built from the same pieces
/// (`share_card_parts.dart`): accent bar, centred header, small figures
/// without outline boxes, and the footer with the themed logo. Every colour
/// comes from the active
/// theme, read at build time, and the card renders inside its own
/// [MediaQuery] with `TextScaler.noScaling` so the captured PNG is the
/// same whatever the phone's text size.
class SessionNewBestCard extends StatelessWidget {
  final NewBestContent content;

  /// Key of the [RepaintBoundary] a capture renders from, so the PNG is
  /// the card alone.
  final GlobalKey? boundaryKey;

  static const double logicalWidth = 360;
  static const double logicalHeight = 450;

  const SessionNewBestCard({
    super.key,
    required this.content,
    this.boundaryKey,
  });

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
          height: logicalHeight,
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
                                width: 312,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      content.badge,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: textTheme.titleLarge?.copyWith(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.2,
                                        color: colors.primary,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      content.exerciseName,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: textTheme.titleLarge?.copyWith(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        color: colors.textDominant,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                    SizedBox(
                                      width: 312,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          content.heroValue,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: textTheme.titleLarge?.copyWith(
                                            fontSize: 72,
                                            fontWeight: FontWeight.w700,
                                            color: colors.primary,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Text(
                                      content.heroLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: textTheme.titleLarge?.copyWith(
                                        fontSize: 16,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      content.wasLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: textTheme.bodySmall?.copyWith(
                                        fontSize: 14,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                    if (content.alsoLine != null) ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        content.alsoLine!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: textTheme.bodySmall?.copyWith(
                                          fontSize: 13,
                                          color: colors.textMuted,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (content.tiles.isNotEmpty)
                          ShareCardStats(stats: content.tiles, colors: colors),
                        const SizedBox(height: 12),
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
}
