import 'package:timezone/data/latest_all.dart' as rules;
import 'package:timezone/timezone.dart' as tz;

import 'calendar_date.dart';

/// A timezone by its IANA name, by rules the app carries itself (ADR 0040).
///
/// The phone's own rules are not asked: an old phone has old ones, and the day
/// an operation belongs to must not depend on whose phone recorded it.
final class IanaTimeZone {
  const IanaTimeZone._(this._location);

  /// Throws a [FormatException] for a name the server would refuse.
  factory IanaTimeZone.parse(String name) =>
      tryParse(name) ?? (throw const FormatException('Not a known timezone.'));

  static IanaTimeZone? tryParse(String name) {
    // A placeholder of the database, not a place; the server refuses it too.
    if (name == 'Factory') return null;
    final location = _locations[name];
    return location == null ? null : IanaTimeZone._(location);
  }

  static final Map<String, tz.Location> _locations = () {
    rules.initializeTimeZones();
    return tz.timeZoneDatabase.locations;
  }();

  final tz.Location _location;

  String get name => _location.name;

  Duration offsetAt(DateTime moment) =>
      _offsetAt(moment.millisecondsSinceEpoch);

  /// The day it is here at [moment].
  CalendarDate dateAt(DateTime moment) {
    final local = moment.toUtc().add(offsetAt(moment));
    return CalendarDate(local.year, local.month, local.day);
  }

  /// The moment [date] begins here.
  ///
  /// Where the clocks change at midnight it follows Python: a midnight that
  /// comes twice is the first one, and one that is skipped is counted with the
  /// offset from before the change.
  DateTime startOf(CalendarDate date) {
    final midnight = DateTime.utc(date.year, date.month, date.day);
    final before = midnight.subtract(offsetAt(midnight.subtract(_aDay)));
    final after = midnight.subtract(offsetAt(midnight.add(_aDay)));
    if (midnight.subtract(offsetAt(before)) == before) return before;
    return midnight.subtract(offsetAt(after)) == after ? after : before;
  }

  static const Duration _aDay = Duration(days: 1);

  Duration _offsetAt(int milliseconds) =>
      _location.timeZone(milliseconds).offset;
}
