import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// Points Hive at a fresh temporary directory for the current test and
/// registers the teardown that closes Hive and deletes the directory.
///
/// Call it at the start of a test that opens real Hive boxes; [prefix] only
/// names the directory so a leftover one is traceable to its test file.
Future<void> initTempHive(String prefix) async {
  final tempDir = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });
  Hive.init(tempDir.path);
}
