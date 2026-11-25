/// What a screen reader says for the wrist's clocks, ratings and page count
/// (plan 323, D-32302). The Dart port of the Apple `WatchSpokenText.swift`
/// (plan 84) for the sentences the Wear wrist builds; the calories and
/// personal-record sentences live beside their widgets.
library;

abstract final class WatchSpokenText {
  /// A duration the way a screen reader speaks it: hours, minutes and seconds
  /// in that order, space separated, zero units dropped, the singular for 1.
  /// A total of 0 keeps its `0 seconds`; a negative total reads as 0.
  static String duration({required int seconds}) {
    final total = seconds < 0 ? 0 : seconds;
    if (total == 0) return '0 seconds';
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final remaining = total % 60;
    final parts = <String>[
      if (hours > 0) '$hours hour${hours == 1 ? '' : 's'}',
      if (minutes > 0) '$minutes minute${minutes == 1 ? '' : 's'}',
      if (remaining > 0) '$remaining second${remaining == 1 ? '' : 's'}',
    ];
    return parts.join(' ');
  }

  /// An effort rating: `Rating 3 of 5`.
  static String rating(int value, {required int highest}) =>
      'Rating $value of $highest';

  /// The logging header's page count `n/N` as `Exercise n of N`; null for a
  /// null label or anything that is not two whole numbers around one slash.
  static String? page(String? label) {
    if (label == null) return null;
    final match = RegExp(r'^(\d+)/(\d+)$').firstMatch(label);
    if (match == null) return null;
    return 'Exercise ${match.group(1)} of ${match.group(2)}';
  }
}
