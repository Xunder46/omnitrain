import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../../core/utils/share_card_content.dart';

/// The pieces both share cards are made of (plan 351d D-35402), so the
/// readout card and the New best card read as one family. Every colour comes
/// from the theme colours passed in; nothing here is hard-coded.

/// The bar of `primary` along the top of a card.
class ShareCardAccentBar extends StatelessWidget {
  final OmniThemeColors colors;
  const ShareCardAccentBar({super.key, required this.colors});

  /// Height of the bar.
  static const double height = 6;

  @override
  Widget build(BuildContext context) => Container(
    key: const Key('share_card_accent_bar'),
    height: height,
    color: colors.primary,
  );
}

/// The centred title and date line under the accent bar.
class ShareCardHeader extends StatelessWidget {
  final String title;
  final String dateLine;
  final OmniThemeColors colors;
  const ShareCardHeader({
    super.key,
    required this.title,
    required this.dateLine,
    required this.colors,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleLarge?.copyWith(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: colors.textDominant,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          dateLine,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodySmall?.copyWith(
            fontSize: 13,
            color: colors.textMuted,
          ),
        ),
      ],
    );
  }
}

/// The small figures side by side: a muted label over a bold value, centred,
/// no outline.
class ShareCardStats extends StatelessWidget {
  final List<ShareCardTile> stats;
  final OmniThemeColors colors;
  const ShareCardStats({super.key, required this.stats, required this.colors});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      children: [
        for (final stat in stats)
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  stat.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    letterSpacing: 1.5,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    stat.value,
                    maxLines: 1,
                    style: textTheme.titleLarge?.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: colors.textDominant,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// The footer: the themed logo beside the footer word, centred. The logo
/// follows the theme the way `HomeLogoButton` does: untouched on Abyssal
/// Neon (its own aqua is that theme's primary), tinted to `primary` on every
/// other.
class ShareCardFooter extends StatelessWidget {
  final String text;
  final OmniThemeColors colors;
  const ShareCardFooter({super.key, required this.text, required this.colors});

  /// Side of the logo.
  static const double logoSize = 22;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    Widget logo = Image.asset(
      'assets/icon/omnitrain_logo.png',
      key: const Key('share_card_logo'),
      width: logoSize,
      height: logoSize,
      errorBuilder: (_, _, _) =>
          const SizedBox(width: logoSize, height: logoSize),
    );
    if (OmniTheme.activeTheme != AppTheme.abyssalNeon) {
      logo = ColorFiltered(
        colorFilter: ColorFilter.mode(colors.primary, BlendMode.srcATop),
        child: logo,
      );
    }
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        logo,
        const SizedBox(width: 8),
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.titleLarge?.copyWith(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: colors.textDominant,
          ),
        ),
      ],
    );
  }
}
