import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Native variant of the share-image file builder: writes [bytes] into the
/// temporary directory as [fileName] so the system share sheet receives a
/// real file. The web stub is chosen instead by the conditional import in
/// `share_image_gateway.dart`.
Future<XFile> buildShareImageFile(String fileName, Uint8List bytes) async {
  final dir = await getTemporaryDirectory();
  final path = '${dir.path}/$fileName';
  await File(path).writeAsBytes(bytes, flush: true);
  return XFile(path, mimeType: 'image/png');
}
