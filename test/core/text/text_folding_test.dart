import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/core/text/text_folding.dart';

import '../../support/port_answers.dart';

void main() {
  test('letters typed in two signs become one', () {
    expect(toNfc('и\u0306'), 'й');
    expect(toNfc('і\u0308'), 'ї');
    expect(toNfc('u\u0308'), 'ü');
  });

  test('every character is composed as in Python', () {
    _everyCharacter(toNfc, 'nfc', length: 1120);
  });

  test('every character is folded as in Python', () {
    _everyCharacter(foldCase, 'folded', length: 1530);
  });

  test('capital and small letters meet', () {
    expect(foldCase('Straße'), foldCase('STRASSE'));
    expect(foldCase('ПРОДУКТЫ'), foldCase('продукты'));
    expect(foldCase('ЇЖАК'), foldCase('їжак'));
  });

  test('ё and е stay different, as on the server', () {
    expect(foldCase('Ёлка'), isNot(foldCase('елка')));
  });

  test('phrases are composed, folded and divided as in Python', () {
    final boundary = RegExp(wordBoundary, unicode: true);
    for (final [phrase, composed, folded, boundaries] in portAnswers(
      'text',
      'phrases',
      length: 36,
    )) {
      final text = phrase! as String;
      expect(toNfc(text), composed, reason: text);
      expect(foldCase(text), folded, reason: text);
      expect(
        [for (final found in boundary.allMatches(text)) found.start],
        boundaries,
        reason: text,
      );
    }
  });

  test('a letter of any language belongs to a word', () {
    final word = RegExp(wordCharacter, unicode: true);
    final known = _codes('wordCharacters', length: 748);
    final unassigned = _codes('unassigned', length: 707);
    final wrong = <String>[
      for (final code in _assigned(unassigned))
        if (word.hasMatch(String.fromCharCode(code)) != known.contains(code))
          code.toRadixString(16),
    ];

    expect(wrong, isEmpty);
  });

  test('a word is found from its start and not from its middle', () {
    final coffee = RegExp('${wordStart}кофе', unicode: true);

    expect(coffee.hasMatch('кофейня'), isTrue);
    expect(coffee.hasMatch('мой кофе'), isTrue);
    expect(coffee.hasMatch('растворкофе'), isFalse);
  });

  test('a whole word is not the start of a longer one', () {
    final whole = RegExp('${wordBoundary}за$wordBoundary', unicode: true);

    expect(whole.allMatches('заправка за 40'), hasLength(1));
  });
}

/// Holds [change] to Python over all of Unicode that Python knows.
void _everyCharacter(
  String Function(String) change,
  String section, {
  required int length,
}) {
  final changed = <String, String>{
    for (final [from, to] in portAnswers('text', section, length: length))
      from! as String: to! as String,
  };
  final unassigned = _codes('unassigned', length: 707);
  final wrong = <String>[
    for (final code in _assigned(unassigned))
      if (change(String.fromCharCode(code)) !=
          (changed[String.fromCharCode(code)] ?? String.fromCharCode(code)))
        code.toRadixString(16),
  ];

  expect(wrong, isEmpty);
}

Iterable<int> _assigned(Set<int> unassigned) sync* {
  for (var code = 0; code < 0x110000; code++) {
    if (code >= 0xD800 && code < 0xE000) continue;
    if (!unassigned.contains(code)) yield code;
  }
}

Set<int> _codes(String section, {required int length}) => {
  for (final [first, last] in portAnswers('text', section, length: length))
    for (var code = first! as int; code <= (last! as int); code++) code,
};
