import 'package:flutter/material.dart';

import '../common/omni_empty_state.dart';
import 'omni_surface.dart';

/// The one block card of the app (plan 342): a titled surface with an add
/// button and a menu, holding a block's exercise rows. The live session list,
/// Edit Session and the routine editor all use it. The caller wraps it in its
/// own outer padding.
class OmniBlockCard extends StatelessWidget {
  const OmniBlockCard({
    super.key,
    required this.title,
    this.subtitle,
    this.headerActions = const [],
    required this.onAdd,
    required this.menuItems,
    this.onMenuSelected,
    this.menuKey,
    this.isEmpty = false,
    this.children = const [],
  });

  final String title;
  final String? subtitle;

  /// Shown before the add button, e.g. the routine editor's block up/down arrows.
  final List<Widget> headerActions;

  final VoidCallback onAdd;
  final List<PopupMenuEntry<String>> Function(BuildContext context) menuItems;
  final ValueChanged<String>? onMenuSelected;
  final Key? menuKey;

  /// True when the block holds no exercise: [children] are not built and the
  /// empty-state message shows instead.
  final bool isEmpty;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return OmniSurface(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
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
                  ],
                ),
              ),
              ...headerActions,
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: 'Add exercise to block',
                onPressed: onAdd,
              ),
              PopupMenuButton<String>(
                key: menuKey,
                color: theme.colorScheme.surface,
                onSelected: onMenuSelected,
                itemBuilder: menuItems,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: OmniEmptyState(
                compact: true,
                icon: Icons.fitness_center_outlined,
                title: 'No exercises in this block yet.',
              ),
            )
          else
            ...children,
        ],
      ),
    );
  }
}
