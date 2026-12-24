import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/category_topics.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/category_words.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';

/// Words for a category: which are suggested, how they are cut, and which words
/// of a sentence are worth remembering. The numbers are the test cases of
/// `category-words-test-cases.md`.
void main() {
  final fixture =
      jsonDecode(File('test/fixtures/category_words.json').readAsStringSync())
          as Map<String, Object?>;
  const languages = ['ru', 'uk', 'en', 'de'];

  List<String> suggested(
    String name, {
    String language = 'ru',
    List<String> known = const [],
  }) => suggestedCategoryWords(name: name, language: language, known: known);

  group('suggested words', () {
    test('С-01 a name brings the words of its topic', () {
      expect(
        suggested('Криптовалюта'),
        containsAll(['крипт', 'биткоин', 'btc', 'usdt']),
      );
    });

    test('С-02 every way to call it brings the same topic', () {
      final car = suggested('авто');
      expect(car, containsAll(['заправ', 'бензин', 'парков']));
      expect(suggested('Машина'), car);
      expect(suggested('АВТОМОБИЛЬ'), car);
      expect(suggested('Моя машина'), car);
    });

    test('С-03 a name about two things brings both, within the limit', () {
      final words = suggested('Дети и животные');
      expect(words, contains('памперс'));
      expect(words, contains('ветеринар'));
      expect(words.toSet(), hasLength(words.length));
      expect(words.length, lessThanOrEqualTo(12));
    });

    test('С-03 neither of the two crowds the other out', () {
      final words = suggested('Дети и животные');
      final children = suggested('Дети');
      final animals = suggested('Животные');
      expect(words.where(children.contains).length, greaterThanOrEqualTo(5));
      expect(words.where(animals.contains).length, greaterThanOrEqualTo(5));
    });

    test('С-02 a short name is the whole word, not how another begins', () {
      expect(suggested('Cars', language: 'en'), contains('petrol'));
      expect(suggested('Carpets', language: 'en'), ['carpets']);
      expect(suggested('Домино'), ['домин']);
    });

    test('С-04 a name no topic knows is offered itself, cut', () {
      expect(suggested('Аквапарк'), ['аквапарк']);
      expect(suggested('Рыбалка'), ['рыбалк']);
    });

    test('С-05 small words of a name are not offered', () {
      expect(suggested('Сюрпризы для мамы'), ['сюрприз', 'мамы']);
    });

    test('С-06 an English phone gets English words for an English name', () {
      final words = suggested('Crypto', language: 'en');
      expect(words, containsAll(['crypto', 'bitcoin', 'btc']));
      expect(words.where((word) => RegExp('[а-я]').hasMatch(word)), isEmpty);
    });

    test('С-15 a word the category has is not offered again', () {
      final words = suggested('Автомобиль', known: ['бензин']);
      expect(words, isNot(contains('бензин')));
      expect(words, contains('заправ'));
    });

    test('С-16 nor is one a shorter word already finds', () {
      expect(suggested('Сюрпризы', known: ['сюрпр']), isEmpty);
      // The other way round it is worth offering: it finds more.
      expect(suggested('Сюрпризы', known: ['сюрпризик']), ['сюрприз']);
    });

    test('С-17 a name that says nothing brings nothing', () {
      for (final name in ['Прочее', 'Другое', 'Інше', 'Other', 'Sonstiges']) {
        expect(suggested(name), isEmpty, reason: name);
      }
    });

    test(
      'С-18 a name in another language brings that one and the phone\'s',
      () {
        final words = suggested('Тварини');
        expect(words, contains('кішк'));
        expect(words, contains('кошк'));
        // Known in the phone's own language, it stays in that language.
        expect(suggested('Криптовалюта'), isNot(contains('біткоїн')));
      },
    );

    test('С-18 a word of the phone\'s language is read in that language', () {
      // "Rente" is a pension, and also begins like the English "rent".
      final pension = suggested('Rente', language: 'de');
      expect(pension, contains('stipendium'));
      expect(pension, isNot(contains('miete')));
      expect(pension, isNot(contains('tenant')));
      expect(suggested('Rent', language: 'en'), contains('tenant'));
    });

    test('С-18 paint is not beauty in any language', () {
      expect(suggested('Краски'), ['краск']);
      expect(suggested('Краса', language: 'uk'), contains('манікюр'));
    });

    test('a name with nothing in it brings nothing', () {
      expect(suggested(''), isEmpty);
      expect(suggested('  — 7 '), isEmpty);
    });
  });

  group('the form that is kept', () {
    final forms = (fixture['wordForms']! as Map<String, Object?>).map(
      (word, kept) => MapEntry(word, (kept! as List<Object?>).cast<String>()),
    );

    for (final MapEntry(key: word, value: kept) in forms.entries) {
      test('П-01..06 «$word» is kept as ${kept.join(', ')}', () {
        expect(categoryWordForms(word), kept);
      });
    }

    test('П-03 no number, in any language, is kept', () {
      for (final word in [
        'сорок',
        'двадцать',
        'сімдесят',
        'seven',
        'hundert',
      ]) {
        expect(categoryWordForms(word), isEmpty, reason: word);
      }
    });

    test('what cannot be a word is not kept', () {
      for (final word in ['', 'ab', 'x' * 41, 'два слова', 'a-b']) {
        expect(categoryWordForms(word), isEmpty, reason: word);
      }
    });
  });

  group('the dictionary', () {
    final expected = [
      for (final topic in fixture['topics']! as List<Object?>)
        topic! as Map<String, Object?>,
    ];

    test('П-07 is the one the parser was checked against', () {
      expect(
        {for (final topic in categoryTopics) topic.id},
        {for (final topic in expected) topic['id']},
      );
      for (final topic in expected) {
        final own = categoryTopics.singleWhere((it) => it.id == topic['id']);
        expect(own.words, topic['words'], reason: own.id);
        expect(own.common, topic['common'], reason: own.id);
      }
    });

    test('П-07 holds words the server accepts, once each', () {
      expect(categoryTopics, isNotEmpty);
      for (final topic in categoryTopics) {
        for (final language in languages) {
          final words = [...topic.words[language]!, ...topic.common];
          expect(words.toSet(), hasLength(words.length), reason: topic.id);
          expect(words.length, lessThanOrEqualTo(12), reason: topic.id);
          for (final word in words) {
            expect(validatedCategoryKeyword(word), word);
          }
        }
      }
    });

    test('every topic can be called by a name in every language', () {
      for (final topic in categoryTopics) {
        for (final language in languages) {
          final names = topic.names[language] ?? const [];
          expect(names, isNotEmpty, reason: '${topic.id} $language');
          expect(
            suggestedCategoryWords(name: names.first, language: language),
            containsAll([...topic.words[language]!, ...topic.common].take(3)),
            reason: '${topic.id} $language',
          );
        }
      }
    });
  });

  group('words worth remembering', () {
    test('З-04 leaves the word that says what it was for', () {
      expect(rememberableWords('вчера потратил двадцать евро на подгузники'), [
        'подгузники',
      ]);
    });

    test('З-05 in the other languages too', () {
      expect(rememberableWords('вчора витратив двадцять євро на підгузки'), [
        'підгузки',
      ]);
      expect(rememberableWords('yesterday I spent twenty euros on diapers'), [
        'diapers',
      ]);
      expect(
        rememberableWords('Gestern habe ich zwanzig Euro für Windeln bezahlt'),
        ['windeln'],
      );
    });

    test('З-05 never a number, a currency, a date or a verb', () {
      final never = fixture['neverOffered']! as Map<String, Object?>;
      for (final MapEntry(key: kind, value: words) in never.entries) {
        final offered = [
          for (final word in (words! as List<Object?>).cast<String>())
            if (rememberableWords(word).isNotEmpty) word,
        ];
        expect(offered, isEmpty, reason: kind);
      }
    });

    test('money words a category can be about are still offered', () {
      expect(rememberableWords('получил премию 100'), ['премию']);
      expect(rememberableWords('received a bonus 100'), ['bonus']);
    });

    test('З-06 three at most, in the order they were said', () {
      expect(
        rememberableWords('купил краску кисти обои клей и шпатель за 90'),
        ['краску', 'кисти', 'обои'],
      );
    });

    test('З-07 nothing when the sentence names nothing', () {
      expect(rememberableWords('потратил 20 евро'), isEmpty);
      expect(rememberableWords('12,50'), isEmpty);
      expect(rememberableWords(''), isEmpty);
    });

    test('a word is offered once, however often it is said', () {
      expect(rememberableWords('краска и краска 20'), ['краска']);
    });

    test('an apostrophe does not split a word', () {
      expect(rememberableWords("купив комп'ютер 900"), ['компютер']);
    });
  });
}
