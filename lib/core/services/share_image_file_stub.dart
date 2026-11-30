import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

/// Web variant of the share-image file builder: keeps [bytes] in memory, so
/// it needs no file-system or plugin imports (they do not exist on web). The
/// native IO variant is chosen instead by the conditional import in
/// `share_image_gateway.dart`.
Future<XFile> buildShareImageFile(String fileName, Uint8List bytes) async =>
    XFile.fromData(bytes, name: fileName, mimeType: 'image/png');
