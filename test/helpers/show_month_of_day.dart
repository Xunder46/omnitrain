import 'package:omnitrain/state/calendar/calendar_state.dart';

/// Puts [calendarState] on the month that holds [day].
///
/// The calendar loads one month at a time and a day list is opened from its
/// own month. A test that opens "tomorrow" on the last day of a month would
/// otherwise open a day the state never loaded (an empty list).
Future<void> showMonthOfDay(CalendarState calendarState, DateTime day) async {
  final target = day.year * 12 + day.month;
  while (calendarState.year * 12 + calendarState.month < target) {
    await calendarState.goToNextMonth();
  }
  while (calendarState.year * 12 + calendarState.month > target) {
    await calendarState.goToPreviousMonth();
  }
}
