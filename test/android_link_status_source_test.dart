// The Android plugin's `appInstalled` status: what it is derived from, and what
// it must not be derived from.
//
// Plan: `docs/plans/2026-11-25-325-android-watch-app-status-plan/2026-11-25-325-android-watch-app-status-plan.md`
// Scenario mapping:
//   S-32501 the plugin reports `appInstalled` from the OmniTrain capability
//   S-32502 the reachable status and the send gate are unchanged
//
// The Kotlin cannot run in a desktop test, so the plugin source is read as
// text, the way `test/wear_os_config_test.dart` reads it, and the guards assert
// whole statements (plan 325, D-32506). What the change does on a device is
// owner check 42; nothing on this machine compiles the Kotlin (no Android SDK).

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const String _pluginPath =
    'packages/omnitrain_watch_link/android/src/main/kotlin/dev/sasha/'
    'omnitrain/watch_link/OmniTrainWatchLinkPlugin.kt';

String _read(String path) {
  final file = File(path);
  expect(file.existsSync(), isTrue, reason: '$path should exist');
  return file.readAsStringSync().replaceAll('\r\n', '\n');
}

/// The text from the first occurrence of [signature] through the end of that
/// function: walk forward counting braces until the depth returns to zero.
int _signatureIndex(String source, String signature) {
  final index = source.indexOf(signature);
  expect(index, isNot(-1), reason: 'signature not found: $signature');
  return index;
}

String _body(String source, String signature) {
  final start = _signatureIndex(source, signature);
  final open = source.indexOf('{', start);
  expect(open, isNot(-1), reason: 'no body after: $signature');
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    final char = source[i];
    if (char == '{') depth++;
    if (char == '}') {
      depth--;
      if (depth == 0) return source.substring(start, i + 1);
    }
  }
  return source.substring(start);
}

/// For an expression body `= mapOf(` ... `)`: the text from [signature] to the
/// first line that is exactly four spaces then `)`.
String _parens(String source, String signature) {
  final start = _signatureIndex(source, signature);
  final end = source.indexOf('\n    )', start);
  expect(end, isNot(-1), reason: 'no closing line after: $signature');
  return source.substring(start, end + 6);
}

void main() {
  String plugin() => _read(_pluginPath);

  group('S-32501 appInstalled comes from the capability', () {
    test('statusMap reports appInstalled from peerHasApp, not peerNodeId', () {
      final status = _parens(plugin(), 'private fun statusMap()');
      expect(status, contains('"paired" to (peerNodeId != null),'));
      expect(status, contains('"appInstalled" to peerHasApp,'));
      expect(
        status,
        isNot(contains('"appInstalled" to (peerNodeId != null),')),
      );
    });

    test('the peerHasApp field starts false', () {
      expect(plugin(), contains('    private var peerHasApp = false'));
    });

    test('applyNodes derives peerHasApp after peerNodeId, before emitState',
        () {
      final body = _body(
        plugin(),
        'private fun applyNodes(nodes: Set<Node>, appMissing: Boolean = false) {',
      );
      expect(
        body,
        contains('peerHasApp = peerNodeId != null && !appMissing'),
      );
      expect(
        body.indexOf('peerNodeId = nearby?.id'),
        lessThan(body.indexOf('peerHasApp = peerNodeId != null && !appMissing')),
      );
      expect(
        body.indexOf('peerHasApp = peerNodeId != null && !appMissing'),
        lessThan(body.indexOf('emitState()')),
      );
    });

    test('applyCapability falls back with the app-missing flag', () {
      final body = _body(plugin(), 'private fun applyCapability(nodes: Set<Node>) {');
      expect(
        body,
        contains('if (nodes.isEmpty()) {\n'
            '            connectedPeers(appMissing = true)\n'
            '        } else {\n'
            '            applyNodes(nodes)\n'
            '        }'),
      );
    });

    test('resolvePeer consults the capability, falls back without the flag', () {
      final body = _body(plugin(), 'private fun resolvePeer() {');
      expect(
        body,
        contains('.addOnSuccessListener { info -> applyCapability(info.nodes) }'),
      );
      expect(
        body,
        contains('.addOnFailureListener { connectedPeers(appMissing = false) }'),
      );
      expect(body, isNot(contains('connectedPeers(appMissing = true)')));
    });

    test('the capability listener routes through applyCapability', () {
      expect(
        plugin(),
        contains('CapabilityClient.OnCapabilityChangedListener { info ->\n'
            '            applyCapability(info.nodes)\n'
            '        }'),
      );
      expect(plugin(), isNot(contains('applyNodes(info.nodes)')));
    });

    test('connectedPeers carries the flag into applyNodes', () {
      final body = _body(plugin(), 'private fun connectedPeers(appMissing: Boolean) {');
      expect(
        body,
        contains('?.addOnSuccessListener { nodes -> applyNodes(nodes.toSet(), appMissing) }'),
      );
      expect(body, contains('?.addOnFailureListener { applyNodes(emptySet()) }'));
    });
  });

  group('S-32502 reachable and sending are unchanged', () {
    test('reachable stays derived from node id and proximity alone', () {
      final status = _parens(plugin(), 'private fun statusMap()');
      expect(status, contains('"reachable" to (peerNodeId != null && peerNearby),'));
      expect(
        RegExp('peerHasApp').allMatches(status),
        hasLength(1),
        reason: 'peerHasApp appears only in the appInstalled line',
      );
    });

    test('sendMessage still gates on proximity, not on the app flag', () {
      final body = _body(
        plugin(),
        'private fun sendMessage(arguments: Any?, result: MethodChannel.Result) {',
      );
      expect(body, contains('if (nodeId == null || !peerNearby) {'));
      expect(body, isNot(contains('peerHasApp')));

      final applyNodes = _body(
        plugin(),
        'private fun applyNodes(nodes: Set<Node>, appMissing: Boolean = false) {',
      );
      expect(applyNodes, contains('reportReachability(peerNodeId != null && peerNearby)'));
      // No `reportReachability(` line anywhere names the app flag.
      final reportLines = plugin()
          .split('\n')
          .where((line) => line.contains('reportReachability('));
      expect(reportLines, isNotEmpty);
      expect(
        reportLines.where((line) => line.contains('peerHasApp')),
        isEmpty,
      );
    });
  });
}
