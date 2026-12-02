// The phone's validator knows `route` (plan 327, S-32704, the Dart half). The
// shared fixtures on the wire — valid, invalid, and the kind rule (`route is
// carried only by session_end entries`) — are exercised by
// `test/sync_protocol_fixtures_test.dart`; what this file owns is the size
// bounds built in code: a 1,001-point fixture file would be 54 KB of noise
// (D-32708), so the bounds are probed against the valid route fixture with the
// route list generated here.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/sync_protocol/message_validator.dart';

const String _protocolRoot = 'watch/sync_protocol';

File _protocolFile(String relativePath) =>
    File('${Directory.current.path}/$_protocolRoot/$relativePath');

Map<String, Object?> _asObject(Object? value) =>
    (value as Map).cast<String, Object?>();

Map<String, Object?> _readJson(String relativePath) =>
    _asObject(jsonDecode(_protocolFile(relativePath).readAsStringSync()));

Map<String, Object?> _payloadOf(Object? envelope) =>
    _asObject(_asObject(envelope)['payload']);

List<Map<String, Object?>> _eventsOf(Map<String, Object?> envelope) =>
    (( _payloadOf(envelope)['events'] as List?) ?? const [])
        .map(_asObject)
        .toList(growable: false);

/// Every schema document, keyed the way `$ref` addresses it — relative to
/// `schemas/` (see PROTOCOL.md, "Schema layout").
Map<String, Object?> _loadSchemaDocuments() {
  final root = Directory('${Directory.current.path}/$_protocolRoot/schemas');
  return {
    for (final file in root.listSync(recursive: true).whereType<File>())
      if (file.path.endsWith('.json'))
        file.path.substring(root.path.length + 1).replaceAll(r'\', '/'): jsonDecode(
          file.readAsStringSync(),
        ),
  };
}

final SyncProtocolValidator _validator = SyncProtocolValidator(
  _loadSchemaDocuments(),
);

/// The valid route fixture with its first event's `route` replaced by [route].
Map<String, Object?> _envelopeWithRoute(
  List<Map<String, Object?>> route,
) {
  final envelope = _readJson(
    'fixtures/valid/observations_up_session_end_route.json',
  );
  _eventsOf(envelope).first['route'] = route;
  return envelope;
}

List<Map<String, Object?>> _routeOfLength(int n) => [
  for (var i = 0; i < n; i++) {'tMs': i * 1000, 'lat': 51.5, 'lon': -0.1},
];

void main() {
  test('S-32704 a route of 1,000 points conforms', () {
    final rejections = _validator.validateEnvelope(
      _envelopeWithRoute(_routeOfLength(1000)),
    );

    expect(rejections.map((r) => r.toString()).toList(), isEmpty);
  });

  test('S-32704 a route of 1,001 points is one constraint violation', () {
    final rejections = _validator.validateEnvelope(
      _envelopeWithRoute(_routeOfLength(1001)),
    );

    expect(rejections.map((r) => r.toString()).toList(), hasLength(1));
    expect(rejections.single.code, 'constraint_violation');
    expect(
      rejections.single.message,
      contains('expected at most 1000 items, found 1001'),
    );
    expect(rejections.single.path, endsWith('.route'));
  });

  test('S-32704 a route of 2 points conforms; 1 point does not', () {
    final twoPoints = _validator.validateEnvelope(
      _envelopeWithRoute(_routeOfLength(2)),
    );
    expect(twoPoints.map((r) => r.toString()).toList(), isEmpty);

    final onePoint = _validator.validateEnvelope(
      _envelopeWithRoute(_routeOfLength(1)),
    );
    expect(onePoint, isNotEmpty);
    expect(onePoint.single.message, contains('expected at least 2 items, found 1'));
  });

  test('S-32704 the unchanged valid route fixture conforms', () {
    final rejections = _validator.validateEnvelope(
      _readJson('fixtures/valid/observations_up_session_end_route.json'),
    );

    expect(rejections.map((r) => r.toString()).toList(), isEmpty);
  });
}
