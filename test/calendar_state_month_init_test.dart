import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/data/repositories/mock_workout_repository.dart';
import 'package:omnitrain/state/calendar/calendar_state.dart';

/// Regression: `CalendarState.year` / `.month` used to be `late` fields that
/// were only assigned inside the async `init()`. Screens build before that
/// future completes (CalendarScreen kicks `init()` off in a post-frame
/// callback), so the first build threw
/// `LateInitializationError: Field '_year' has not been initialized`.
void main() {
  // A fixed clock keeps every case independent of the date the suite runs on.
  final today = DateTime(2026, 6, 15);

  Future<MockWorkoutRepository> freshRepo() async {
    final repo = MockWorkoutRepository();
    await repo.initialize();
    return repo;
  }

  test('year and month are readable before init() runs', () async {
    final state = CalendarState(await freshRepo(), now: () => today);

    expect(state.year, 2026);
    expect(state.month, 6);
  });

  test('init() keeps the displayed month on the current month', () async {
    final state = CalendarState(await freshRepo(), now: () => today);
    await state.init();

    expect(state.year, 2026);
    expect(state.month, 6);
  });

  test('month navigation works from the constructor-set month', () async {
    final state = CalendarState(await freshRepo(), now: () => today);

    await state.goToPreviousMonth();
    expect([state.year, state.month], [2026, 5]);

    await state.goToNextMonth();
    expect([state.year, state.month], [2026, 6]);
  });

  test('month navigation crosses the year boundary both ways', () async {
    final state = CalendarState(
      await freshRepo(),
      now: () => DateTime(2026, 1, 10),
    );

    await state.goToPreviousMonth();
    expect([state.year, state.month], [2025, 12]);

    await state.goToNextMonth();
    expect([state.year, state.month], [2026, 1]);
  });
}
