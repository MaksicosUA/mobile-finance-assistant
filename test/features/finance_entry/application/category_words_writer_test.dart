import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/category_words_writer.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';

import '../../../support/category_server.dart';

/// Storing suggested words. A word has one owner per direction, so what is
/// taken is left where it is and the rest is stored.
void main() {
  late CategoryServer server;
  late StoredCategory car;

  setUp(() {
    server = CategoryServer(categories: syntheticCatalogue());
    car = StoredCategory(
      id: '55555555-5555-4555-8555-555555555555',
      name: 'Поездки',
      direction: FinanceOperationType.expense,
      words: ['метро'],
    );
    server.categories.add(car);
  });

  test('С-08 words are added to the ones that are there', () async {
    final outcome = await addCategoryWords(
      server,
      categoryId: car.id,
      words: ['бензин', 'парков'],
    );

    expect(car.words, unorderedEquals(['метро', 'бензин', 'парков']));
    expect(outcome.saved, ['бензин', 'парков']);
    expect(outcome.keywords, unorderedEquals(car.words));
    expect(outcome.taken, isEmpty);
    expect(outcome.failure, isNull);
  });

  test('С-10 a taken word stays where it is, the rest is stored', () async {
    final outcome = await addCategoryWords(
      server,
      categoryId: car.id,
      words: ['бензин', 'такси', 'парков'],
    );

    expect(car.words, unorderedEquals(['метро', 'бензин', 'парков']));
    expect(server.named('Транспорт').words, contains('такси'));
    expect(outcome.taken, [(word: 'такси', owner: 'Транспорт')]);
    expect(outcome.saved, ['бензин', 'парков']);
  });

  test('С-11 two taken words are both named, in a bounded number of '
      'requests', () async {
    final outcome = await addCategoryWords(
      server,
      categoryId: car.id,
      words: ['такси', 'бензин', 'магазин'],
    );

    expect(car.words, unorderedEquals(['метро', 'бензин']));
    expect(
      outcome.taken,
      unorderedEquals([
        (word: 'такси', owner: 'Транспорт'),
        (word: 'магазин', owner: 'Продукты'),
      ]),
    );
    expect(server.wordWrites.length, lessThanOrEqualTo(4));
  });

  test('all of them taken stores nothing and says so', () async {
    final outcome = await addCategoryWords(
      server,
      categoryId: car.id,
      words: ['такси'],
    );

    expect(car.words, ['метро']);
    expect(outcome.saved, isEmpty);
    expect(outcome.taken, hasLength(1));
    expect(outcome.failure, isNull);
  });

  test('С-12 the same word may lead to an income category', () async {
    final salary = server.named('Зарплата');
    final outcome = await addCategoryWords(
      server,
      categoryId: salary.id,
      words: ['такси'],
    );

    expect(salary.words, contains('такси'));
    expect(outcome.taken, isEmpty);
  });

  test('С-13 no connection changes nothing and is reported', () async {
    server.offline.add('replaceCategoryKeywords');
    final outcome = await addCategoryWords(
      server,
      categoryId: car.id,
      words: ['бензин'],
    );

    expect(outcome.failure, isNotNull);
    expect(outcome.saved, isEmpty);
    expect(car.words, ['метро']);
  });

  test(
    'the words that are there cannot be read: nothing is replaced',
    () async {
      // The write sends the whole set, so writing blind would erase it.
      server.offline.add('listCategoryKeywords');
      final outcome = await addCategoryWords(
        server,
        categoryId: car.id,
        words: ['бензин'],
      );

      expect(outcome.failure, isNotNull);
      expect(server.wordWrites, isEmpty);
      expect(car.words, ['метро']);
    },
  );

  test(
    'З-17 a full category keeps its words and says there is no room',
    () async {
      final full = [for (var i = 0; i < 32; i += 1) 'слово$i'];
      car.words = full;
      final outcome = await addCategoryWords(
        server,
        categoryId: car.id,
        words: ['бензин'],
      );

      expect(car.words, unorderedEquals(full));
      expect(outcome.withoutRoom, ['бензин']);
      expect(outcome.saved, isEmpty);
      expect(server.wordWrites, isEmpty);
    },
  );

  test('what fits is stored when not everything does', () async {
    car.words = [for (var i = 0; i < 31; i += 1) 'слово$i'];
    final outcome = await addCategoryWords(
      server,
      categoryId: car.id,
      words: ['бензин', 'парков'],
    );

    expect(car.words, contains('бензин'));
    expect(car.words, hasLength(32));
    expect(outcome.withoutRoom, ['парков']);
  });

  test('a word that is already there is not written again', () async {
    final outcome = await addCategoryWords(
      server,
      categoryId: car.id,
      words: ['метро'],
    );

    expect(server.wordWrites, isEmpty);
    expect(outcome.failure, isNull);
    expect(outcome.keywords, ['метро']);
  });
}
