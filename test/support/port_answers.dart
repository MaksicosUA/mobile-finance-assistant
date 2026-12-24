import 'dart:convert';
import 'dart:io';

/// What the Python rules answer (`tool/port/expected_answers.py`).
///
/// [length] is stated by the test that asks, so a file that lost half of its
/// answers fails here instead of passing with less to check.
List<List<Object?>> portAnswers(
  String file,
  String section, {
  required int length,
}) {
  final sections =
      jsonDecode(File('test/fixtures/port/$file.json').readAsStringSync())
          as Map<String, dynamic>;
  final entries = sections[section] as List<dynamic>;
  if (entries.length != length) {
    throw StateError(
      '$file.json holds ${entries.length} answers in "$section", not $length.',
    );
  }
  return [
    for (final entry in entries)
      if (entry is List) entry.cast<Object?>() else [entry],
  ];
}
