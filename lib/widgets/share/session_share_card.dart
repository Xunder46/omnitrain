import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../../core/utils/share_card_content.dart';

/// The themed share card (plan 351a D-35108, D-35109): a fixed 360 x 450
/// image that prints only what [content] carries — no record claim.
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
  static const double logicalHeight = 450;

  const SessionShareCard({super.key, required this.content, this.boundaryKey});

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
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    content.dateLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      fontSize: 13,
                      color: colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    content.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleLarge?.copyWith(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      color: colors.textDominant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (content.tiles.isNotEmpty) _buildTiles(colors, textTheme),
                  const SizedBox(height: 12),
                  Expanded(child: _buildRows(colors, textTheme)),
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
                  Divider(height: 1, thickness: 1, color: colors.divider),
                  const SizedBox(height: 6),
                  Text(
                    content.footer,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleLarge?.copyWith(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: colors.textDominant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTiles(OmniThemeColors colors, TextTheme textTheme) {
    return Row(
      children: [
        for (var i = 0; i < content.tiles.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: _buildTile(content.tiles[i], colors, textTheme)),
        ],
      ],
    );
  }

  Widget _buildTile(
    ShareCardTile tile,
    OmniThemeColors colors,
    TextTheme textTheme,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: colors.divider),
        borderRadius: BorderRadius.circular(OmniTheme.buttonUtilityRadius),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tile.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(
              fontSize: 11,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              tile.value,
              maxLines: 1,
              style: textTheme.titleLarge?.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: colors.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRows(OmniThemeColors colors, TextTheme textTheme) {
    if (content.rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < content.rows.length; i++) ...[
          if (i > 0) Divider(height: 5, thickness: 1, color: colors.divider),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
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
