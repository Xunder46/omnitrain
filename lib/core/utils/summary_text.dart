import 'package:flutter/material.dart';

/// The Session Summary's duration and date texts, shared with the share card
/// so the two cannot drift (plan 351a D-35107).
///
/// Pure functions of their arguments: no context, no state.

/// `3723000 -> '1h 2m'`, `1800000 -> '30m 0s'`, `45000 -> '45s'`.
String formatSummaryDuration(int durationMs) {
  final totalSeconds = (durationMs / 1000).floor();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;

  if (hours > 0) {
    return '${hours}h ${minutes}m';
  }
  if (minutes > 0) {
    return '${minutes}m ${seconds}s';
  }
  return '${seconds}s';
}

/// Short "Mon D" date (e.g. "Sep 18").
String formatSummaryDate(DateTime date) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[date.month - 1]} ${date.day}';
}

/// `Nov 29 at 6:05 PM` (or `18:05` with the phone's 24-hour setting).
String formatSummaryDateTime(
  DateTime date,
  MaterialLocalizations localizations, {
  required bool alwaysUse24HourFormat,
}) {
  // Follows the phone's 12/24-hour setting (plan 259).
  final time = localizations.formatTimeOfDay(
    TimeOfDay.fromDateTime(date),
    alwaysUse24HourFormat: alwaysUse24HourFormat,
  );
  return '${formatSummaryDate(date)} at $time';
}
