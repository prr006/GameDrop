import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/core/format.dart';

void main() {
  final now = DateTime.utc(2026, 12, 17, 12);

  group('Format.date', () {
    test('formats UTC dates', () {
      expect(Format.date(DateTime.utc(2026, 12, 22, 16)), '22 Dec 2026');
    });

    test('unknown stays unknown', () {
      expect(Format.date(null), 'Unknown');
    });
  });

  group('Format.countdown', () {
    test('days and hours', () {
      final end = DateTime.utc(2026, 12, 22, 16);
      expect(Format.countdown(end, now: now), '5d 4h left');
    });

    test('hours and minutes', () {
      final end = DateTime.utc(2026, 12, 17, 15, 12);
      expect(Format.countdown(end, now: now), '3h 12m left');
    });

    test('minutes only', () {
      final end = DateTime.utc(2026, 12, 17, 12, 22);
      expect(Format.countdown(end, now: now), '22m left');
    });

    test('ended offers say Ended', () {
      final end = DateTime.utc(2026, 12, 16, 12);
      expect(Format.countdown(end, now: now), 'Ended');
    });

    test('never invents a deadline', () {
      expect(Format.countdown(null, now: now), 'End date unconfirmed');
    });
  });

  group('Format.relative', () {
    test('minutes ago', () {
      expect(Format.relative(now.subtract(const Duration(minutes: 5)), now: now),
          '5 minutes ago');
    });

    test('hours ago', () {
      expect(Format.relative(now.subtract(const Duration(hours: 3)), now: now),
          '3 hours ago');
    });

    test('days ago', () {
      expect(Format.relative(now.subtract(const Duration(days: 2)), now: now),
          '2 days ago');
    });

    test('just now', () {
      expect(Format.relative(now.subtract(const Duration(seconds: 10)), now: now),
          'just now');
    });
  });

  group('Format.storeName', () {
    test('known stores', () {
      expect(Format.storeName('epic'), 'Epic Games Store');
      expect(Format.storeName('steam'), 'Steam');
      expect(Format.storeName('gog'), 'GOG');
    });
  });
}
