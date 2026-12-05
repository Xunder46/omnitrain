// The phone's reachability as the wrist's transport observes it (plan 322,
// S-32201) and the Start screen's sentence about it (S-32202, the state half).
//
// The transport cases use the same mocked channels as
// `test/wear_watch_transport_test.dart`.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain_watch_link/omnitrain_watch_link.dart';

import 'package:omnitrain/watch/app/wear_watch_transport.dart';
import 'package:omnitrain/watch/start/watch_phone_status.dart';

const MethodChannel _methods = MethodChannel('omnitrain/watch_link/methods');
const EventChannel _events = EventChannel('omnitrain/watch_link/events');

TestDefaultBinaryMessenger get _messenger =>
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

void _answer(Future<Object?> Function(MethodCall call) handler) {
  _messenger.setMockMethodCallHandler(_methods, (call) => handler(call));
}

Future<void> _settle() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

MockStreamHandlerEventSink? _sink;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    _answer((_) async => null);
    _messenger.setMockStreamHandler(
      _events,
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          _sink = events;
        },
        onCancel: (arguments) {
          _sink = null;
        },
      ),
    );
  });

  tearDown(() {
    _messenger.setMockMethodCallHandler(_methods, null);
    _messenger.setMockStreamHandler(_events, null);
  });

  group('S-32201 phone reachability', () {
    test('a fresh transport is unknown', () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);

      expect(transport.reachability, WatchPhoneReachability.unknown);
      expect(transport.isPhoneReachable, isFalse);
    });

    test("the platform's answer decides", () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);

      _answer(
        (call) async => call.method == 'status'
            ? <String, Object?>{'reachable': false}
            : null,
      );
      await transport.refreshReachability();
      expect(transport.reachability, WatchPhoneReachability.unreachable);

      _answer(
        (call) async => call.method == 'status'
            ? <String, Object?>{'reachable': true}
            : null,
      );
      await transport.refreshReachability();
      expect(transport.reachability, WatchPhoneReachability.reachable);
    });

    test('a failed read leaves it unknown', () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);
      var changes = 0;
      transport.onReachabilityChanged = () => changes++;

      _answer(
        (call) async => call.method == 'status'
            ? throw PlatformException(code: 'unavailable')
            : null,
      );
      await transport.refreshReachability();

      expect(transport.reachability, WatchPhoneReachability.unknown);
      expect(changes, 0);
    });

    test('an event flips it and a repeat is silent', () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);
      await transport.start();
      var changes = 0;
      transport.onReachabilityChanged = () => changes++;

      _sink!.success(<String, Object?>{
        'kind': 'reachability',
        'reachable': true,
      });
      await _settle();
      expect(transport.reachability, WatchPhoneReachability.reachable);
      expect(changes, 1);

      _sink!.success(<String, Object?>{
        'kind': 'reachability',
        'reachable': true,
      });
      await _settle();
      expect(changes, 1);

      _sink!.success(<String, Object?>{
        'kind': 'reachability',
        'reachable': false,
      });
      await _settle();
      expect(transport.reachability, WatchPhoneReachability.unreachable);
      expect(changes, 2);
    });

    test(
      'a state event carries the answer too, and a repeat is silent',
      () async {
        final transport = WearWatchTransport(link: WatchLink());
        addTearDown(transport.close);
        await transport.start();
        var changes = 0;
        transport.onReachabilityChanged = () => changes++;

        Map<String, Object?> state({required bool reachable}) => {
          'kind': 'state',
          'supported': true,
          'paired': true,
          'appInstalled': true,
          'activated': true,
          'reachable': reachable,
        };

        _sink!.success(state(reachable: true));
        await _settle();
        expect(transport.reachability, WatchPhoneReachability.reachable);
        expect(changes, 1);

        _sink!.success(state(reachable: true));
        await _settle();
        expect(changes, 1);

        _sink!.success(state(reachable: false));
        await _settle();
        expect(transport.reachability, WatchPhoneReachability.unreachable);
        expect(changes, 2);
      },
    );

    test('the first answer is news even when it is false', () async {
      final transport = WearWatchTransport(link: WatchLink());
      addTearDown(transport.close);
      var changes = 0;
      transport.onReachabilityChanged = () => changes++;

      _answer(
        (call) async => call.method == 'status'
            ? <String, Object?>{'reachable': false}
            : null,
      );
      await transport.refreshReachability();

      expect(transport.reachability, WatchPhoneReachability.unreachable);
      expect(changes, 1);
    });
  });

  group('S-32202 the status sentences', () {
    test('unknown says nothing, an answer says the Apple words', () {
      expect(
        const WatchPhoneStatus(WatchPhoneReachability.unknown).sentence,
        isNull,
      );
      expect(
        const WatchPhoneStatus(WatchPhoneReachability.reachable).sentence,
        equals('Phone connected'),
      );
      expect(
        const WatchPhoneStatus(WatchPhoneReachability.unreachable).sentence,
        equals('Phone not reachable'),
      );
    });
  });
}
