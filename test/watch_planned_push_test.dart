// Plan 357: the phone pushes the wrist's list of startable plans when plans
// change. Plain `test()` with real timers and a short debounce.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/core/platform/watch_delivery.dart';
import 'package:omnitrain/core/platform/watch_transport.dart';
import 'package:omnitrain/core/utils/date_utils.dart';
import 'package:omnitrain/data/models/models.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/state/calendar/calendar_state.dart';
import 'package:omnitrain/state/routine/routine_state.dart';
import 'package:omnitrain/state/watch/watch_planned_push.dart';

final DateTime _today = DateTime(2026, 12, 2, 12);

/// A phone radio that records what it was handed.
class _Radio implements WatchTransport {
  final List<Map<String, Object?>> sent = [];
  WatchDelivery answer = WatchDelivery.delivered;
  Object? failure;

  /// When set, a send records its frame and then waits for this to complete.
  Completer<void>? gate;

  @override
  bool get isPhoneReachable => true;

  @override
  void onIncoming(WatchInboundHandler handler) {}

  @override
  Future<void> refreshReachability() async {}

  @override
  Future<void> requestRoutines({DateTime? since}) async {}

  @override
  Future<void> requestSnapshot() async {}

  @override
  Future<WatchDelivery> send(Map<String, Object?> envelope) async {
    final error = failure;
    if (error != null) throw error;
    sent.add(envelope);
    final wait = gate;
    if (wait != null) await wait.future;
    return answer;
  }
}

class _ThrowingRepo extends MockWorkoutRepository {
  bool throwOnRead = false;

  @override
  Future<List<PlannedSession>> getPlannedSessions() async {
    if (throwOnRead) throw StateError('read failed');
    return super.getPlannedSessions();
  }
}

PlannedSession _plan(String id, {String? title, String? templateId}) =>
    PlannedSession(
      id: id,
      ownerUserId: 'user-1',
      scheduledDateMs: OmniDateUtils.startOfDayMs(_today),
      title: title,
      routineTemplateId: templateId,
      createdAtMs: 1,
      updatedAtMs: 1,
    );

List<Object?> _plansOf(Map<String, Object?> frame) =>
    (frame['payload']! as Map)['plans']! as List<Object?>;

List<Object?> _idsOf(Map<String, Object?> frame) => [
  for (final plan in _plansOf(frame)) (plan! as Map)['plannedSessionId'],
];

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 150));

void main() {
  late _ThrowingRepo repo;
  late _Radio radio;
  late CalendarState calendar;
  late RoutineState routines;
  late WatchPlannedPush push;
  late List<Object> failures;

  WatchPlannedPush build({Duration? debounce}) => WatchPlannedPush(
    repository: repo,
    transport: radio,
    clock: () => _today,
    debounce: debounce ?? const Duration(milliseconds: 20),
    onFailure: (error, stack) => failures.add(error),
  );

  setUp(() async {
    repo = _ThrowingRepo();
    await repo.initialize();
    radio = _Radio();
    failures = [];
    calendar = CalendarState(repo, now: () => _today);
    routines = RoutineState(repo);
    push = build()..bind(Listenable.merge([calendar, routines]));
  });

  tearDown(() => push.dispose());

  /// Stores `p1`, sends it once (the baseline) and forgets that send.
  Future<void> baseline({String? title}) async {
    await repo.createPlannedSession(_plan('p1', title: title));
    await push.flush();
    expect(radio.sent, hasLength(1));
    radio.sent.clear();
  }

  group('S-35701 a plan finished on the phone leaves the wrist list', () {
    test('completing the plan sends one frame without it', () async {
      await baseline();

      await calendar.completePlannedSession('p1', 'session-701');
      await _settle();

      expect(radio.sent, hasLength(1));
      expect(radio.sent.single['type'], 'planned_down');
      expect(_idsOf(radio.sent.single), isEmpty);
    });
  });

  group('S-35702 every plan write reaches the wrist', () {
    test('create sends the new plan', () async {
      await calendar.createPlannedSession(date: _today, title: 'Alpha 702');
      await _settle();

      expect(radio.sent, hasLength(1));
      expect(_plansOf(radio.sent.single), hasLength(1));
      expect((_plansOf(radio.sent.single).single! as Map)['name'], 'Alpha 702');
    });

    test('update sends the new title and date', () async {
      await baseline(title: 'Before 702');
      final stored = (await repo.getPlannedSessions()).single;

      await calendar.updatePlannedSession(
        PlannedSession(
          id: stored.id,
          ownerUserId: stored.ownerUserId,
          scheduledDateMs: stored.scheduledDateMs + 2 * 86400000,
          title: 'After 702',
          createdAtMs: stored.createdAtMs,
          updatedAtMs: stored.updatedAtMs + 1,
        ),
      );
      await _settle();

      expect(radio.sent, hasLength(1));
      final plan = _plansOf(radio.sent.single).single! as Map;
      expect(plan['name'], 'After 702');
      expect(plan['scheduledDateMs'], stored.scheduledDateMs + 2 * 86400000);
    });

    test('delete sends the list without the plan', () async {
      await baseline();

      await calendar.deletePlannedSession('p1');
      await _settle();

      expect(radio.sent, hasLength(1));
      expect(_idsOf(radio.sent.single), isEmpty);
    });

    test('deleting a routine removes its plans from the list', () async {
      await repo.createTemplate(
        WorkoutTemplate(
          id: 'tpl-702',
          name: 'Pull 702',
          createdAtMs: 1,
          updatedAtMs: 1,
        ),
      );
      await repo.createPlannedSession(_plan('p1', templateId: 'tpl-702'));
      await repo.createPlannedSession(_plan('p2'));
      await push.flush();
      radio.sent.clear();

      await routines.deleteRoutine('tpl-702');
      await _settle();

      expect(radio.sent, hasLength(1));
      expect(_idsOf(radio.sent.single), ['p2']);
    });
  });

  group('S-35703 a notification that changes nothing sends nothing', () {
    test(
      'refreshing the calendar with the same plans sends no frame',
      () async {
        await baseline();

        await calendar.refresh();
        await _settle();

        expect(radio.sent, isEmpty);
      },
    );
  });

  group('S-35704 changes are batched', () {
    test(
      'three changes inside the window are one frame with the final list',
      () async {
        push.dispose();
        push = build(debounce: const Duration(milliseconds: 250))
          ..bind(Listenable.merge([calendar, routines]));

        await calendar.createPlannedSession(date: _today, title: 'A 704');
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await calendar.createPlannedSession(date: _today, title: 'B 704');
        await Future<void>.delayed(const Duration(milliseconds: 40));
        await calendar.createPlannedSession(date: _today, title: 'C 704');
        await Future<void>.delayed(const Duration(milliseconds: 600));

        expect(radio.sent, hasLength(1));
        expect(_plansOf(radio.sent.single), hasLength(3));
      },
    );

    test(
      'a change made while the radio is busy sends one more frame',
      () async {
        radio.gate = Completer<void>();
        await calendar.createPlannedSession(date: _today, title: 'First 704');
        while (radio.sent.isEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        await calendar.createPlannedSession(date: _today, title: 'Second 704');
        await _settle();
        expect(radio.sent, hasLength(1), reason: 'the radio is still busy');

        radio.gate!.complete();
        await _settle();

        expect(radio.sent, hasLength(2));
        expect(_plansOf(radio.sent.first), hasLength(1));
        expect(_plansOf(radio.sent.last), hasLength(2));
      },
    );
  });

  group('S-35707 what the radio did not take is offered again', () {
    test('undelivered keeps the list owed, queued does not', () async {
      await repo.createPlannedSession(_plan('p1'));
      radio.answer = WatchDelivery.undelivered;

      await push.flush();
      await push.flush();
      expect(radio.sent, hasLength(2), reason: 'owed until the radio takes it');

      radio.answer = WatchDelivery.queued;
      await push.flush();
      await push.flush();
      expect(radio.sent, hasLength(3), reason: 'queued is remembered');
    });

    test('delivered is remembered', () async {
      await repo.createPlannedSession(_plan('p1'));

      await push.flush();
      await push.flush();

      expect(radio.sent, hasLength(1));
    });
  });

  group('S-35708 the first pass after launch always sends', () {
    test('a new push sends a list an older one already sent', () async {
      await repo.createPlannedSession(_plan('p1'));
      await push.flush();
      expect(radio.sent, hasLength(1));

      final next = build();
      await next.flush();

      expect(radio.sent, hasLength(2));
      expect(_idsOf(radio.sent.last), ['p1']);
      next.dispose();
    });

    test('an empty list is sent once, not skipped', () async {
      await push.flush();

      expect(radio.sent, hasLength(1));
      expect(_plansOf(radio.sent.single), isEmpty);
    });
  });

  group('S-35709 failures are reported, never thrown', () {
    test('a failing read is one report and the next pass sends', () async {
      await repo.createPlannedSession(_plan('p1'));
      repo.throwOnRead = true;

      await push.flush();

      expect(failures, hasLength(1));
      expect(radio.sent, isEmpty);

      repo.throwOnRead = false;
      await push.flush();
      expect(radio.sent, hasLength(1));
    });

    test('a failing send is one report and the next pass sends', () async {
      await repo.createPlannedSession(_plan('p1'));
      radio.failure = StateError('radio broke 709');

      await push.flush();

      expect(failures, hasLength(1));

      radio.failure = null;
      await push.flush();
      expect(radio.sent, hasLength(1));
    });

    test('a calendar write never throws because the radio fails', () async {
      radio.failure = StateError('radio broke 709b');

      await calendar.createPlannedSession(date: _today, title: 'Quiet 709');
      await _settle();

      expect(failures, hasLength(1));
    });
  });

  group('S-35711 the app binds the push', () {
    test('main and the graph wire it', () {
      final main = File('lib/main.dart').readAsStringSync();
      final wiring = File(
        'lib/state/watch/watch_sync_wiring.dart',
      ).readAsStringSync();

      expect(
        main,
        contains(
          'watchSync?.plannedPush.bind(Listenable.merge([calendarState, routineState]));',
        ),
      );
      expect(wiring, contains('plannedPush: plannedPush,'));
      expect(wiring, contains('final plannedPush = WatchPlannedPush('));
    });
  });
}
