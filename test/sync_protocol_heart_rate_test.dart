// The phone's validator knows `heartRate` (plan 348, S-34803, the Dart half).
// The shared fixtures on the wire — valid, invalid, and the kind rule
// (`heartRate is carried only by session_end entries`) — are exercised by
// `test/sync_protocol_fixtures_test.dart`; what this file owns is the size
// bounds built in code: a 361-point fixture file would be noise (D-34806), so
// the bounds are probed against the valid heart-rate fixture with the series
// generated here.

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
    ((_payloadOf(envelope)['events'] as List?) ?? const [])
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

/// The valid heart-rate fixture with its first event's `heartRate` replaced by
/// [series].
Map<String, Object?> _envelopeWithHeartRate(List<Map<String, Object?>> series) {
  final envelope = _readJson(
    'fixtures/valid/observations_up_session_end_heart_rate.json',
  );
  _eventsOf(envelope).first['heartRate'] = series;
  return envelope;
}

List<Map<String, Object?>> _seriesOfLength(int n) => [
  for (var i = 0; i < n; i++) {'tMs': i * 1000, 'bpm': 100},
];

void main() {
  test('S-34803 a heart-rate series of 360 points conforms', () {
    final rejections = _validator.validateEnvelope(
      _envelopeWithHeartRate(_seriesOfLength(360)),
    );

    expect(rejections.map((r) => r.toString()).toList(), isEmpty);
  });

  test('S-34803 a heart-rate series of 361 points is one constraint '
      'violation', () {
    final rejections = _validator.validateEnvelope(
      _envelopeWithHeartRate(_seriesOfLength(361)),
    );

    expect(rejections.map((r) => r.toString()).toList(), hasLength(1));
    expect(rejections.single.code, 'constraint_violation');
    expect(
      rejections.single.message,
      contains('expected at most 360 items, found 361'),
    );
    expect(rejections.single.path, endsWith('.heartRate'));
  });

  test('S-34803 a series of 2 points conforms; 1 point does not', () {
    final twoPoints = _validator.validateEnvelope(
      _envelopeWithHeartRate(_seriesOfLength(2)),
    );
    expect(twoPoints.map((r) => r.toString()).toList(), isEmpty);

    final onePoint = _validator.validateEnvelope(
      _envelopeWithHeartRate(_seriesOfLength(1)),
    );
    expect(onePoint, isNotEmpty);
    expect(
      onePoint.single.message,
      contains('expected at least 2 items, found 1'),
    );
  });

  test("S-34803 the field on a timed entry is the kind gate's refusal", () {
    // The route-on-timed invalid fixture carries the same shape of mistake:
    // a capture field on a kind that may not carry it. Its `route` is swapped
    // for a schema-valid 2-point `heartRate`, so the only refusal left is the
    // kind gate's.
    final envelope = _readJson(
      'fixtures/invalid/observations_up_route_on_timed.json',
    );
    final event = _eventsOf(envelope).first;
    event.remove('route');
    event['heartRate'] = [
      {'tMs': 0, 'bpm': 96},
      {'tMs': 60000, 'bpm': 118.5},
    ];

    final rejections = _validator.validateEnvelope(envelope);

    expect(rejections.map((r) => r.toString()).toList(), hasLength(1));
    expect(rejections.single.code, 'semantic_violation');
    expect(
      rejections.single.message,
      contains('heartRate is carried only by session_end entries'),
    );
  });

  test('S-34803 bpm 300 and 1 conform, 301 and 0.5 do not', () {
    final atTheBounds = _validator.validateEnvelope(
      _envelopeWithHeartRate([
        {'tMs': 0, 'bpm': 1},
        {'tMs': 1000, 'bpm': 300},
      ]),
    );
    expect(atTheBounds.map((r) => r.toString()).toList(), isEmpty);

    final tooFast = _validator.validateEnvelope(
      _envelopeWithHeartRate([
        {'tMs': 0, 'bpm': 301},
        {'tMs': 1000, 'bpm': 100},
      ]),
    );
    expect(tooFast, hasLength(1));
    expect(tooFast.single.code, 'constraint_violation');

    final tooSlow = _validator.validateEnvelope(
      _envelopeWithHeartRate([
        {'tMs': 0, 'bpm': 0.5},
        {'tMs': 1000, 'bpm': 100},
      ]),
    );
    expect(tooSlow, hasLength(1));
    expect(tooSlow.single.code, 'constraint_violation');
  });
}
