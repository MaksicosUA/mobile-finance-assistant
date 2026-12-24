import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/time/calendar_date.dart';
import 'package:mobile_finance_assistant/core/time/iana_time_zone.dart';
import 'package:mobile_finance_assistant/features/timezone/domain/timezone_options.dart';

import '../../support/port_answers.dart';

/// Zones whose seasons differ from the reference, each with its reason
/// (ADR 0040). None of them is offered by the app.
const _knownToDiffer = {
  'America/Havana': 'the package holds newer rules for the winter of 2026',
  'Cuba': 'another name of America/Havana',
  'WET': 'a legacy name, different until 1996',
  'EET': 'a legacy name, different in the 1970s',
  'Antarctica/Rothera': 'the station did not exist before 1976',
};

void main() {
  test('New Year comes to Kyiv first', () {
    final moment = DateTime.utc(2026, 12, 31, 22, 30);

    expect(
      IanaTimeZone.parse('Europe/Kyiv').dateAt(moment),
      CalendarDate(2027, 1, 1),
    );
    for (final name in ['Europe/London', 'America/New_York']) {
      expect(
        IanaTimeZone.parse(name).dateAt(moment),
        CalendarDate(2026, 12, 31),
      );
    }
  });

  test('every offered zone names the same day as the server', () {
    for (final [name, moment, expected] in portAnswers(
      'zones',
      'dates',
      length: 378,
    )) {
      expect(
        IanaTimeZone.parse(
          name! as String,
        ).dateAt(DateTime.parse(moment! as String)).toString(),
        expected,
        reason: '$name at $moment',
      );
    }
  });

  test('the clocks change in the same second as in Python', () {
    final answers = portAnswers('zones', 'changes', length: 63);
    expect(
      answers.map((answer) => answer.first).toSet(),
      timezoneOptions.map((option) => option.id).toSet(),
    );
    var changes = 0;
    for (final [name, flat] in answers) {
      final zone = IanaTimeZone.parse(name! as String);
      final values = (flat! as List).cast<int>();
      for (var index = 0; index < values.length; index += 2) {
        final moment = values[index];
        expect(
          zone.offsetAt(_moment(moment)).inSeconds,
          values[index + 1],
          reason: '$name from $moment',
        );
        if (index == 0) continue;
        changes++;
        expect(
          zone.offsetAt(_moment(moment - 1)).inSeconds,
          values[index - 1],
          reason: '$name a second before $moment',
        );
      }
    }
    expect(changes, greaterThan(3000));
  });

  test('every zone the server knows has the same seasons', () async {
    final differ = <String>{};
    for (final [name, expected] in portAnswers(
      'zones',
      'seasons',
      length: 597,
    )) {
      final zone = IanaTimeZone.parse(name! as String);
      final offsets = [
        for (var year = 1970; year <= 2037; year++)
          for (final month in [1, 4, 7, 10])
            zone.offsetAt(DateTime.utc(year, month, 15, 12)).inSeconds,
      ].join(',');
      final hash = await Sha256().hash(ascii.encode(offsets));
      final digest = hash.bytes
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join()
          .substring(0, 16);
      if (digest != expected) differ.add(name as String);
    }

    expect(differ, _knownToDiffer.keys.toSet());
    expect(
      timezoneOptions.map((option) => option.id).toSet().intersection(differ),
      isEmpty,
    );
  });

  test('a day starts when Python says, where midnight is skipped too', () {
    for (final [name, day, expected] in portAnswers(
      'zones',
      'dayStarts',
      length: 3762,
    )) {
      final date = CalendarDate.parse(day! as String);
      if (name == 'America/Havana' &&
          date >= CalendarDate(2026, 11, 1) &&
          date <= CalendarDate(2027, 3, 15)) {
        continue;
      }
      expect(
        IanaTimeZone.parse(name! as String).startOf(date),
        DateTime.parse(expected! as String),
        reason: '$name on $day',
      );
    }
  });

  test('old and new names of one place are both read', () {
    for (final name in ['Europe/Kiev', 'Europe/Kyiv', 'UTC', 'Etc/UTC']) {
      expect(IanaTimeZone.parse(name).name, name);
    }
  });

  test('a name the server refuses is refused here', () {
    for (final [name] in portAnswers('zones', 'refused', length: 16)) {
      expect(
        () => IanaTimeZone.parse(name! as String),
        throwsFormatException,
        reason: '"$name"',
      );
      expect(IanaTimeZone.tryParse(name! as String), isNull);
    }
  });

  test('the zone of the phone plays no part', () {
    final utc = DateTime.utc(2026, 12, 31, 22, 30);

    expect(
      IanaTimeZone.parse('Europe/Kyiv').dateAt(utc.toLocal()),
      IanaTimeZone.parse('Europe/Kyiv').dateAt(utc),
    );
  });

  test('the rules in the package reach five years ahead', () {
    // From 2038 on version 0.11.2 no longer applies summer time. When this
    // fails, update package:timezone and move the last year in
    // tool/port/expected_answers.py.
    final summer = DateTime.utc(DateTime.now().year + 5, 7);

    expect(
      IanaTimeZone.parse('Europe/Berlin').offsetAt(summer),
      const Duration(hours: 2),
    );
  });
}

DateTime _moment(int seconds) =>
    DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
