import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/time/calendar_date.dart';

import '../../support/port_answers.dart';

void main() {
  test('the end of January plus a month is the end of February', () {
    expect(CalendarDate(2027, 1, 31).plusMonths(1), CalendarDate(2027, 2, 28));
    expect(CalendarDate(2028, 1, 31).plusMonths(1), CalendarDate(2028, 2, 29));
  });

  test('months are added as in Python', () {
    for (final [start, count, expected] in portAnswers(
      'dates',
      'months',
      length: 224,
    )) {
      expect(
        CalendarDate.parse(start! as String).plusMonths(count! as int),
        CalendarDate.parse(expected! as String),
        reason: '$start plus $count months',
      );
    }
  });

  test('days are added as in Python, over a change of the clocks too', () {
    for (final [start, count, expected] in portAnswers(
      'dates',
      'days',
      length: 84,
    )) {
      final from = CalendarDate.parse(start! as String);
      final to = CalendarDate.parse(expected! as String);
      expect(from.plusDays(count! as int), to, reason: '$start plus $count');
      expect(from.daysUntil(to), count, reason: '$start until $expected');
    }
  });

  test('only a real date in one form is read', () {
    var refused = 0;
    for (final [text, expected] in portAnswers('dates', 'parsed', length: 24)) {
      final read = CalendarDate.tryParse(text! as String);
      expect(read?.toString(), expected, reason: '"$text"');
      if (expected != null) continue;
      refused++;
      expect(
        () => CalendarDate.parse(text as String),
        throwsFormatException,
        reason: '"$text"',
      );
    }
    expect(refused, 19);
  });

  test('a date that does not exist cannot be made', () {
    expect(() => CalendarDate(2027, 2, 29), throwsArgumentError);
    expect(() => CalendarDate(2027, 0, 1), throwsArgumentError);
    expect(() => CalendarDate(2027, 13, 1), throwsArgumentError);
    expect(() => CalendarDate(0, 1, 1), throwsArgumentError);
    expect(() => CalendarDate(10000, 1, 1), throwsArgumentError);
    expect(() => CalendarDate(9999, 12, 31).plusDays(1), throwsArgumentError);
    expect(() => CalendarDate(1, 1, 1).plusMonths(-1), throwsArgumentError);
  });

  test('dates are ordered and equal by the day they name', () {
    final early = CalendarDate(2027, 9, 30);
    final late = CalendarDate(2027, 10, 1);

    expect(early.compareTo(late), isNegative);
    expect(late.compareTo(early), isPositive);
    expect(early < late, isTrue);
    expect(late <= early, isFalse);
    expect(late > early, isTrue);
    expect(early >= late, isFalse);
    expect(early <= CalendarDate(2027, 9, 30), isTrue);
    expect({early, CalendarDate(2027, 9, 30)}, hasLength(1));
  });

  test('a month knows its last day', () {
    expect(CalendarDate(2028, 2, 1).lastOfMonth, CalendarDate(2028, 2, 29));
    expect(CalendarDate(2027, 12, 5).lastOfMonth, CalendarDate(2027, 12, 31));
    expect(CalendarDate(2027, 12, 5).firstOfMonth, CalendarDate(2027, 12, 1));
  });
}
