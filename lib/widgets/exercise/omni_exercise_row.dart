import 'package:flutter/material.dart';

import '../../core/constants/omni_theme.dart';
import '../layout/omni_surface.dart';

/// The gap a caller leaves between two stacked [OmniExerciseRow]s (plan 342).
const double kExerciseRowGap = 12;

/// The one exercise card of the app (plan 342): the live session list, Edit
/// Session and the routine editor all draw an exercise with it.
///
/// It owns the surface, the text styles and the tap ripple. It carries no
/// outer margin: the caller spaces it (a loose row gets side padding from its
/// list; a row inside a block gets none, the block's own padding does it).
class OmniExerciseRow extends StatelessWidget {
  const OmniExerciseRow({
    super.key,
    required this.title,
    this.subtitle,
    this.detail,
    this.leading,
    this.status,
    required this.menuItems,
    this.onMenuSelected,
    this.menuKey,
    this.menuTooltip = 'Exercise options',
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final String? detail;

  /// Left of the text, e.g. the routine editor's drag handle.
  final Widget? leading;

  /// Right of the text, left of the menu, e.g. the session's Done check.
  final Widget? status;

  final List<PopupMenuEntry<String>> Function(BuildContext context) menuItems;
  final ValueChanged<String>? onMenuSelected;
  final Key? menuKey;
  final String menuTooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OmniSurface(
      padding: const EdgeInsets.all(12),
      // `OmniSurface` is a plain coloured `Container`, so an `InkWell` under it
      // would paint its splash on the scaffold's Material beneath the opaque
      // fill. This transparency Material gives the ink a surface inside the card.
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(OmniTheme.surfaceBorderRadius),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 12)],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: theme.colorScheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color:
                              theme.textTheme.bodyMedium?.color ??
                              theme.colorScheme.onSurface.withOpacity(0.7),
                        ),
                      ),
                    ],
                    if (detail != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        detail!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withOpacity(0.7),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (status != null) status!,
              PopupMenuButton<String>(
                key: menuKey,
                tooltip: menuTooltip,
                color: theme.colorScheme.surface,
                onSelected: onMenuSelected,
                itemBuilder: menuItems,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
