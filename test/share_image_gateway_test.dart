// filepath: test/share_image_gateway_test.dart
//
// S-35107..S-35109 — the share-image gateway: the injected share function
// receives the values it is given, a failure turns into a false result, and
// the plugin imports stay inside their allowed files.

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/services/share_image_gateway.dart';

void main() {
  test(
    'S-35107: shares the file, bytes and origin through the injected fn',
    () async {
      var calls = 0;
      String? receivedName;
      Uint8List? receivedBytes;
      Rect? receivedOrigin;
      final gateway = PlatformShareImageGateway(
        share: (fileName, bytes, origin) async {
          calls++;
          receivedName = fileName;
          receivedBytes = bytes;
          receivedOrigin = origin;
        },
      );
      final result = await gateway.sharePng(
        fileName: 'omnitrain-workout-2026-11-29.png',
        bytes: Uint8List.fromList([1, 2, 3]),
        origin: const Rect.fromLTWH(10, 20, 30, 40),
      );
      expect(result, isTrue);
      expect(calls, 1);
      expect(receivedName, 'omnitrain-workout-2026-11-29.png');
      expect(receivedBytes, Uint8List.fromList([1, 2, 3]));
      expect(receivedOrigin, const Rect.fromLTWH(10, 20, 30, 40));
    },
  );

  test('S-35108: a throwing share fn turns into a false result', () async {
    final gateway = PlatformShareImageGateway(
      share: (fileName, bytes, origin) async {
        throw PlatformException(code: 'x');
      },
    );
    final result = await gateway.sharePng(
      fileName: 'omnitrain-workout-2026-11-29.png',
      bytes: Uint8List.fromList([1, 2, 3]),
      origin: const Rect.fromLTWH(10, 20, 30, 40),
    );
    expect(result, isFalse);
  });

  test('S-35109: share_plus, dart:io and path_provider stay in their allowed '
      'files across lib/', () {
    const sharePlusAllowed = <String>{
      'core/services/backup_file_gateway.dart',
      'core/services/share_image_gateway.dart',
      'core/services/share_image_file_io.dart',
      'core/services/share_image_file_stub.dart',
    };
    bool inAllowedSharePlusFile(String path) =>
        sharePlusAllowed.any(path.endsWith);

    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(files, isNotEmpty);

    for (final file in files) {
      final path = file.path.replaceAll('\\', '/');
      final source = file.readAsStringSync();
      if (source.contains('package:share_plus')) {
        expect(
          inAllowedSharePlusFile(path),
          isTrue,
          reason: 'package:share_plus in $path',
        );
      }
      if (path.endsWith('core/services/share_image_file_stub.dart')) {
        expect(source.contains('dart:io'), isFalse, reason: 'dart:io in $path');
        expect(
          source.contains('package:path_provider'),
          isFalse,
          reason: 'package:path_provider in $path',
        );
      }
    }

    final shareDir = Directory('lib/widgets/share');
    if (shareDir.existsSync()) {
      for (final file in shareDir.listSync(recursive: true).whereType<File>()) {
        final path = file.path.replaceAll('\\', '/');
        if (!path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        expect(
          source.contains('package:share_plus'),
          isFalse,
          reason: 'package:share_plus in $path',
        );
        expect(source.contains('dart:io'), isFalse, reason: 'dart:io in $path');
        expect(
          source.contains('package:path_provider'),
          isFalse,
          reason: 'package:path_provider in $path',
        );
      }
    }
  });
}
