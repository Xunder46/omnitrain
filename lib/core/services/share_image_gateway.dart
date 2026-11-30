import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:share_plus/share_plus.dart';

import 'share_image_file_stub.dart'
    if (dart.library.io) 'share_image_file_io.dart';

/// Opens the system share sheet with a rendered PNG card. Behind an
/// interface so the screens never touch a plugin, as `backup_file_gateway.dart`
/// does (plan 351a, D-35112).
abstract class ShareImageGateway {
  /// Opens the system share sheet with [bytes] as a PNG file named [fileName].
  /// [origin] is the on-screen rect of the button that asked (iPad needs it).
  /// True when the sheet was shown (whatever the user then did), false when it
  /// could not be shown.
  Future<bool> sharePng({
    required String fileName,
    required Uint8List bytes,
    Rect? origin,
  });
}

typedef ShareImageFn =
    Future<void> Function(String fileName, Uint8List bytes, Rect? origin);

class PlatformShareImageGateway implements ShareImageGateway {
  PlatformShareImageGateway({ShareImageFn? share})
    : _share = share ?? _sharePlugin;
  final ShareImageFn _share;

  @override
  Future<bool> sharePng({
    required String fileName,
    required Uint8List bytes,
    Rect? origin,
  }) async {
    try {
      await _share(fileName, bytes, origin);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _sharePlugin(
    String fileName,
    Uint8List bytes,
    Rect? origin,
  ) async {
    final file = await buildShareImageFile(fileName, bytes);
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[file],
        fileNameOverrides: <String>[fileName],
        sharePositionOrigin: origin,
      ),
    );
  }
}
