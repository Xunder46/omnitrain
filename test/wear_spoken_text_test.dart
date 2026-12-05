// Plain `test()` only: `WatchSpokenText` is a pure string helper, no widgets
// and no clocks.
//
//   S-32302   `WatchSpokenText.duration` for 0, 1, 59, 60, 65, 3600, 3661,
//             7325, -5 → `0 seconds`, `1 second`, `59 seconds`, `1 minute`,
//             `1 minute 5 seconds`, `1 hour`, `1 hour 1 minute 1 second`,
//             `2 hours 2 minutes 5 seconds`, `0 seconds`
//   S-32303   `rating(3, highest: 5)`; the `page(n/N)` parse, matching and
//             refusing
import 'package:flutter_test/flutter_test.dart';
import 'package:omnitrain/watch/widgets/watch_spoken_text.dart';

void main() {
  group('WatchSpokenText.duration (S-32302)', () {
    test('S-32302 zero seconds reads 0 seconds', () {
      expect(WatchSpokenText.duration(seconds: 0), '0 seconds');
    });

    test('S-32302 one second is singular', () {
      expect(WatchSpokenText.duration(seconds: 1), '1 second');
    });

    test('S-32302 59 seconds reads 59 seconds', () {
      expect(WatchSpokenText.duration(seconds: 59), '59 seconds');
    });

    test('S-32302 60 seconds is one minute', () {
      expect(WatchSpokenText.duration(seconds: 60), '1 minute');
    });

    test('S-32302 65 seconds is a minute and 5 seconds', () {
      expect(WatchSpokenText.duration(seconds: 65), '1 minute 5 seconds');
    });

    test('S-32302 3600 seconds is one hour', () {
      expect(WatchSpokenText.duration(seconds: 3600), '1 hour');
    });

    test('S-32302 3661 seconds keeps every nonzero unit', () {
      expect(
        WatchSpokenText.duration(seconds: 3661),
        '1 hour 1 minute 1 second',
      );
    });

    test('S-32302 7325 seconds is 2 hours 2 minutes 5 seconds', () {
      expect(
        WatchSpokenText.duration(seconds: 7325),
        '2 hours 2 minutes 5 seconds',
      );
    });

    test('S-32302 a negative total reads as 0', () {
      expect(WatchSpokenText.duration(seconds: -5), '0 seconds');
    });
  });

  group('WatchSpokenText.rating and .page (S-32303)', () {
    test('S-32303 a rating reads Rating n of highest', () {
      expect(WatchSpokenText.rating(3, highest: 5), 'Rating 3 of 5');
    });

    test('S-32303 a page count n/N reads Exercise n of N', () {
      expect(WatchSpokenText.page('2/3'), 'Exercise 2 of 3');
    });

    test('S-32303 a two-digit page count parses whole', () {
      expect(WatchSpokenText.page('10/12'), 'Exercise 10 of 12');
    });

    test('S-32303 a null page label stays null', () {
      expect(WatchSpokenText.page(null), isNull);
    });

    test('S-32303 a word is not a page count', () {
      expect(WatchSpokenText.page('x'), isNull);
    });

    test('S-32303 a second slash refuses', () {
      expect(WatchSpokenText.page('2/3/4'), isNull);
    });

    test('S-32303 a missing numerator refuses', () {
      expect(WatchSpokenText.page('/3'), isNull);
    });

    test('S-32303 a missing denominator refuses', () {
      expect(WatchSpokenText.page('2/'), isNull);
    });

    test('S-32303 a leading space refuses', () {
      expect(WatchSpokenText.page(' 2/3'), isNull);
    });
  });
}
