import 'package:flutter/foundation.dart';

/// A day in the calendar, with no time and no timezone (ADR 0007).
///
/// A `DateTime` cannot stand in for it: a day added to one over a change of
/// the clocks can land on the same date or skip one.
@immutable
final class CalendarDate implements Comparable<CalendarDate> {
  /// Throws an [ArgumentError] for a day that does not exist.
  factory CalendarDate(int year, int month, int day) {
    final moment = DateTime.utc(year, month, day);
    // A day a month does not have lands in another month.
    if (year < 1 ||
        year > 9999 ||
        moment.year != year ||
        moment.month != month) {
      throw ArgumentError('There is no such day.');
    }
    return CalendarDate._(moment);
  }

  const CalendarDate._(this._midnight);

  /// Reads `2027-01-31` and nothing else.
  factory CalendarDate.parse(String text) =>
      tryParse(text) ?? (throw const FormatException('Not a calendar date.'));

  static CalendarDate? tryParse(String text) {
    if (!_written.hasMatch(text)) return null;
    try {
      return CalendarDate(
        int.parse(text.substring(0, 4)),
        int.parse(text.substring(5, 7)),
        int.parse(text.substring(8)),
      );
    } on ArgumentError {
      return null;
    }
  }

  static final RegExp _written = RegExp(r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$');

  /// Midnight in UTC, where every day has 24 hours.
  final DateTime _midnight;

  int get year => _midnight.year;

  int get month => _midnight.month;

  int get day => _midnight.day;

  CalendarDate get firstOfMonth => CalendarDate(year, month, 1);

  CalendarDate get lastOfMonth =>
      CalendarDate(year, month, _daysIn(year, month));

  CalendarDate plusDays(int count) {
    final moment = DateTime.utc(year, month, day + count);
    return CalendarDate(moment.year, moment.month, moment.day);
  }

  /// The same day [count] months on, or the last day of a shorter month.
  CalendarDate plusMonths(int count) {
    final first = DateTime.utc(year, month + count);
    final last = _daysIn(first.year, first.month);
    return CalendarDate(first.year, first.month, day < last ? day : last);
  }

  int daysUntil(CalendarDate other) =>
      other._midnight.difference(_midnight).inDays;

  @override
  int compareTo(CalendarDate other) => _midnight.compareTo(other._midnight);

  bool operator <(CalendarDate other) => compareTo(other) < 0;

  bool operator <=(CalendarDate other) => compareTo(other) <= 0;

  bool operator >(CalendarDate other) => compareTo(other) > 0;

  bool operator >=(CalendarDate other) => compareTo(other) >= 0;

  @override
  bool operator ==(Object other) =>
      other is CalendarDate && _midnight == other._midnight;

  @override
  int get hashCode => _midnight.hashCode;

  @override
  String toString() =>
      '${year.toString().padLeft(4, '0')}-'
      '${month.toString().padLeft(2, '0')}-'
      '${day.toString().padLeft(2, '0')}';

  static int _daysIn(int year, int month) =>
      DateTime.utc(year, month + 1, 0).day;
}
