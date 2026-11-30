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
import '../feedback/omni_message.dart';
import 'session_share_card.dart';

class SessionShareSheet extends StatefulWidget {
  final ShareCardContent content;
  final ShareImageGateway gateway;

  /// File name handed to the share sheet, e.g. `omnitrain-workout-2026-11-29.png`.
  final String fileName;

  const SessionShareSheet({
    super.key,
    required this.content,
    required this.gateway,
    required this.fileName,
  });

  /// Opens the sheet over the summary. The sheet is dismissible by barrier,
  /// swipe and back, and has no A/B switch yet (351b).
  static Future<void> show(
    BuildContext context, {
    required ShareCardContent content,
    required ShareImageGateway gateway,
    required String fileName,
  }) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    builder: (_) => SessionShareSheet(
      content: content,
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

  /// The card at pixel ratio 3.0: 360 x 450 logical is 1080 x 1350 px.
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

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: AspectRatio(
                  aspectRatio:
                      SessionShareCard.logicalWidth /
                      SessionShareCard.logicalHeight,
                  child: FittedBox(
                    child: SessionShareCard(
                      content: widget.content,
                      boundaryKey: _boundaryKey,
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
