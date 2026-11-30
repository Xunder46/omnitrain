/// The Session Summary's share preview: the card as it will be shared, and
/// one button that turns it into a PNG and hands it to the system share
/// sheet (plan 351a, D-35111). The sheet writes nothing to the session.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/constants/omni_theme.dart';
import '../../core/services/share_image_gateway.dart';
import '../../core/utils/share_card_content.dart';
import '../../core/utils/share_card_new_best.dart';
import '../feedback/omni_message.dart';
import 'session_new_best_card.dart';
import 'session_share_card.dart';

class SessionShareSheet extends StatefulWidget {
  final ShareCardContent content;

  /// The "New best" card's content, or null: card A alone, no switch (plan 351b D-35211).
  final NewBestContent? newBestContent;
  final ShareImageGateway gateway;

  /// File name handed to the share sheet, e.g. `omnitrain-workout-2026-11-29.png`.
  final String fileName;

  const SessionShareSheet({
    super.key,
    required this.content,
    this.newBestContent,
    required this.gateway,
    required this.fileName,
  });

  /// Opens the sheet over the summary. The sheet is dismissible by barrier,
  /// swipe and back, and shows the New best / Workout switch when
  /// newBestContent is given.
  static Future<void> show(
    BuildContext context, {
    required ShareCardContent content,
    NewBestContent? newBestContent,
    required ShareImageGateway gateway,
    required String fileName,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (_) => SessionShareSheet(
      content: content,
      newBestContent: newBestContent,
      gateway: gateway,
      fileName: fileName,
    ),
  );

  @override
  State<SessionShareSheet> createState() => _SessionShareSheetState();
}

class _SessionShareSheetState extends State<SessionShareSheet> {
  final GlobalKey _boundaryKey = GlobalKey();
  final GlobalKey _buttonKey = GlobalKey();
  bool _busy = false;
  bool _showNewBest = true;

  /// The card at pixel ratio 3.0: 360 logical px wide is 1080 px, and the
  /// height is whatever the card is (1350 px for up to four exercise rows).
  Future<Uint8List> _capturePng() async {
    final boundary =
        _boundaryKey.currentContext!.findRenderObject()
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 3.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  /// The on-screen rect of the Share image button (iPad's share popover).
  Rect? _buttonRect() {
    final box = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    var shared = false;
    try {
      final bytes = await _capturePng();
      shared = await widget.gateway.sharePng(
        fileName: widget.fileName,
        bytes: bytes,
        origin: _buttonRect(),
      );
    } catch (_) {
      shared = false;
    }
    if (!mounted) return;
    if (shared) {
      Navigator.of(context).pop();
    } else {
      setState(() => _busy = false);
      OmniMessage.error(context, 'Could not share the card. Try again.');
    }
  }

  /// The New best / Workout switch (plan 351b D-35211): the food form's
  /// serving-choice look (`food_form_basis`). Disabled while a share runs,
  /// so the captured card is the one on show.
  Widget _buildSwitch() {
    final colors = OmniTheme.colors;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: SegmentedButton<bool>(
          key: const Key('share_sheet_card_switch'),
          segments: const [
            ButtonSegment<bool>(value: true, label: Text('New best')),
            ButtonSegment<bool>(value: false, label: Text('Workout')),
          ],
          selected: {_showNewBest},
          showSelectedIcon: false,
          onSelectionChanged: _busy
              ? null
              : (selection) {
                  if (selection.isEmpty) return;
                  setState(() => _showNewBest = selection.first);
                },
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) return colors.primary;
              return colors.surface;
            }),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) return colors.surface;
              return colors.textSecondary;
            }),
            shape: WidgetStateProperty.all(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  OmniTheme.buttonUtilityRadius,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.newBestContent != null) ...[
              _buildSwitch(),
              const SizedBox(height: 12),
            ],
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: AspectRatio(
                  // Each card sets its own ratio: the readout card grows with
                  // its exercise rows (plan 351d).
                  aspectRatio: widget.newBestContent != null && _showNewBest
                      ? SessionNewBestCard.logicalWidth /
                            SessionNewBestCard.logicalHeight
                      : SessionShareCard.logicalWidth /
                            SessionShareCard.heightFor(widget.content),
                  // The outline sits outside the captured card, so the preview
                  // reads as a picture without changing the shared image.
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: Border.all(color: OmniTheme.colors.divider),
                    ),
                    child: FittedBox(
                      child: widget.newBestContent != null && _showNewBest
                          ? SessionNewBestCard(
                              content: widget.newBestContent!,
                              boundaryKey: _boundaryKey,
                            )
                          : SessionShareCard(
                              content: widget.content,
                              boundaryKey: _boundaryKey,
                            ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              key: _buttonKey,
              height: OmniTheme.buttonPrimaryHeight,
              child: FilledButton(
                key: const Key('share_sheet_share_image'),
                onPressed: _busy ? null : _share,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      OmniTheme.buttonBorderRadius,
                    ),
                  ),
                ),
                child: const Text('Share image'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
