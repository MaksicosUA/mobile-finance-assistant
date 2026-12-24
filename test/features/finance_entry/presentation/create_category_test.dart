import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';

import '../../../support/category_harness.dart';
import '../../../support/category_server.dart';

/// «Своя категория» while recording becomes a real category (issue 0015).
void main() {
  Future<CategoryRobot> openEntry(
    WidgetTester tester, {
    Locale locale = const Locale('ru'),
    Size size = const Size(390, 2400),
    double textScale = 1,
  }) async {
    final robot = CategoryRobot(
      tester,
      CategoryServer(categories: syntheticCatalogue()),
    );
    await robot.openEntry(locale: locale, size: size, textScale: textScale);
    return robot;
  }

  testWidgets('К-01 the list offers to create, not to type a caption', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.openPicker();

    expect(find.text('Создать категорию…'), findsWidgets);
    expect(find.text('Другое (ввести текстом)'), findsNothing);
  });

  testWidgets('К-02 a created category is chosen and nothing is lost', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('получил доход от криптовалюты 100');
    await robot.type(const Key('operation-merchant'), 'Биржа');
    await robot.create('Криптовалюта');

    expect(robot.shows(const Key('create-category-sheet')), isFalse);
    expect(robot.chosen, 'Криптовалюта');
    expect(robot.field(const Key('operation-amount')), '100');
    expect(robot.field(const Key('operation-merchant')), 'Биржа');
    expect(find.text('получил доход от криптовалюты 100'), findsOneWidget);
    expect(
      robot.server.named('Криптовалюта').words,
      containsAll(['крипт', 'btc']),
    );
  });

  testWidgets('К-03 the operation is recorded under it, not beside it', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('получил доход от криптовалюты 100');
    await robot.create('Криптовалюта');
    await robot.record();

    final category = robot.server.named('Криптовалюта');
    expect(robot.recorded.single.categoryId, category.id);
    expect(robot.recorded.single.category, 'Криптовалюта');
  });

  testWidgets('С-08 the words can be changed before creating', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('получил доход 100');
    await robot.startCreating('Криптовалюта');
    expect(robot.isWordSelected('eth'), isTrue);
    expect(robot.server.wordWrites, isEmpty);

    await robot.tap(const Key('suggested-word-eth'));
    await robot.type(const Key('create-category-own-word'), 'Солана');
    await robot.tap(const Key('create-category-own-word-add'));
    await robot.tap(const Key('create-category-submit'));

    final words = robot.server.named('Криптовалюта').words;
    expect(words, contains('солана'));
    expect(words, contains('крипт'));
    expect(words, isNot(contains('eth')));
  });

  testWidgets('С-08 a word typed but not added yet is not lost', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.startCreating('Аквапарк');
    await robot.type(const Key('create-category-own-word'), 'горки');
    await robot.tap(const Key('create-category-submit'));

    expect(robot.server.named('Аквапарк').words, contains('горки'));
  });

  testWidgets('С-09 a category can be created with no words at all', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.startCreating('Аквапарк');
    await robot.tap(const Key('suggested-word-аквапарк'));
    await robot.tap(const Key('create-category-submit'));

    expect(robot.chosen, 'Аквапарк');
    expect(robot.server.named('Аквапарк').words, isEmpty);
    expect(robot.server.wordWrites, isEmpty);
  });

  testWidgets('С-10 a taken word is named before the sheet goes', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.startCreating('Аквапарк');
    await robot.type(const Key('create-category-own-word'), 'такси');
    await robot.tap(const Key('create-category-own-word-add'));
    await robot.tap(const Key('create-category-submit'));

    final message = robot.text(const Key('create-category-message'));
    expect(message, contains('такси'));
    expect(message, contains('Транспорт'));
    expect(robot.server.named('Аквапарк').words, ['аквапарк']);

    await robot.tap(const Key('create-category-done'));
    expect(robot.chosen, 'Аквапарк');
  });

  testWidgets('С-13 created, but the words were not stored: said, tried '
      'again, never created twice', (tester) async {
    final robot = await openEntry(tester);
    robot.server.offline.add('replaceCategoryKeywords');
    await robot.create('Аквапарк');

    expect(robot.shows(const Key('create-category-message')), isTrue);
    expect(robot.server.created, 1);

    robot.server.offline.clear();
    await robot.tap(const Key('create-category-retry'));

    expect(robot.server.created, 1);
    expect(robot.server.named('Аквапарк').words, ['аквапарк']);
    expect(robot.chosen, 'Аквапарк');
  });

  testWidgets('С-13 the category is usable without its words', (tester) async {
    final robot = await openEntry(tester);
    robot.server.offline.add('replaceCategoryKeywords');
    await robot.create('Аквапарк');
    await robot.tap(const Key('create-category-done'));

    expect(robot.chosen, 'Аквапарк');
  });

  testWidgets('К-04 a name that is there already chooses that category', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.create('  продукты ');

    expect(robot.server.created, 0);
    expect(robot.chosen, 'Продукты');
    // Words were not agreed to for a category that was never being created.
    expect(robot.server.wordWrites, isEmpty);
  });

  testWidgets('К-05 the same name in the other direction does not count', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('получил доход 100');
    await robot.create('Подарки');

    expect(robot.server.created, 1);
    expect(
      robot.server.categories.where((category) => category.name == 'Подарки'),
      hasLength(2),
    );
  });

  testWidgets('К-06 a hidden one is offered back', (tester) async {
    final robot = await openEntry(tester);
    await robot.create('авто');

    expect(robot.server.created, 0);
    expect(robot.server.restored, 0);
    expect(robot.text(const Key('create-category-message')), contains('Авто'));

    await robot.tap(const Key('create-category-restore'));

    expect(robot.server.restored, 1);
    expect(robot.chosen, 'Авто');
  });

  testWidgets('К-07 it is created in the direction of the entry', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('получил доход 100');
    await robot.create('Криптовалюта');

    expect(
      robot.server.named('Криптовалюта').direction,
      FinanceOperationType.income,
    );
  });

  testWidgets('К-08 with no connection the entry is not blocked', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('купил билет 40');
    robot.server.offline.addAll(['createCategory', 'listManagedCategories']);
    await robot.create('Аквапарк');

    expect(robot.shows(const Key('create-category-message')), isTrue);
    await robot.tap(const Key('create-category-free-text'));

    expect(robot.shows(const Key('create-category-sheet')), isFalse);
    await robot.record();
    expect(robot.recorded.single.categoryId, isNull);
    expect(robot.recorded.single.category, 'Аквапарк');
  });

  testWidgets('К-08 closing the sheet leaves the list as it was', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.pick('Продукты');
    await robot.startCreating('Аквапарк');
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();

    expect(robot.shows(const Key('create-category-sheet')), isFalse);
    expect(robot.chosen, 'Продукты');
    expect(robot.server.created, 0);
  });

  testWidgets('К-09 a list that cannot be read is typed into, as before', (
    tester,
  ) async {
    final robot = CategoryRobot(
      tester,
      CategoryServer(categories: syntheticCatalogue()),
    );
    robot.server.offline.add('listCategories');
    await robot.openEntry();

    expect(robot.shows(const Key('operation-category-picker')), isFalse);
    expect(robot.shows(const Key('operation-category')), isTrue);
  });

  testWidgets('К-10 a correction can create one too', (tester) async {
    final robot = CategoryRobot(
      tester,
      CategoryServer(categories: syntheticCatalogue()),
    );
    await robot.openCorrection();
    await robot.create('Криптовалюта');

    expect(robot.chosen, 'Криптовалюта');
    expect(
      robot.server.named('Криптовалюта').direction,
      FinanceOperationType.income,
    );
  });

  testWidgets('К-11 a category outlives the entry it was made for', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.create('Аквапарк');
    await tester.pumpWidget(const SizedBox());

    expect(robot.server.named('Аквапарк').hidden, isFalse);
    expect(robot.recorded, isEmpty);
  });

  testWidgets('К-12 two taps create one category', (tester) async {
    final robot = await openEntry(tester);
    await robot.startCreating('Аквапарк');
    final submit = find.byKey(const Key('create-category-submit'));
    await tester.tap(submit);
    await tester.tap(submit, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(robot.server.created, 1);
    // The app asked once; it did not lean on the server refusing the second.
    expect(robot.server.createAttempts, 1);
    expect(robot.chosen, 'Аквапарк');
  });

  testWidgets('К-13 changing the direction lets it go, like any category', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.create('Аквапарк');
    await tester.tap(find.text('Доход').first);
    await tester.pumpAndSettle();

    expect(robot.chosen, isNull);
  });

  testWidgets('К-14 going back from the review keeps the category', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('купил игрушку 15');
    await robot.pick('Дети');
    await robot.review();
    await robot.tap(const Key('finance-edit'));

    expect(robot.chosen, 'Дети');
    await robot.record();
    expect(robot.recorded.single.categoryId, robot.server.named('Дети').id);
  });

  testWidgets('К-02 a created category is the person\'s choice, which a later '
      'sentence does not withdraw', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил продукты 15');
    expect(robot.chosen, 'Продукты');
    await robot.create('Аквапарк');
    await robot.say('шиномонтаж 40');

    expect(robot.chosen, 'Аквапарк');
  });

  testWidgets('К-14 but a later sentence still withdraws what an earlier one '
      'found', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил продукты 15');
    expect(robot.chosen, 'Продукты');
    await robot.review();
    await robot.tap(const Key('finance-edit'));
    expect(robot.chosen, 'Продукты');
    await robot.say('шиномонтаж 40');

    expect(robot.chosen, isNull);
  });

  testWidgets('К-14 and leaves alone what was chosen by hand', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил игрушку 15');
    await robot.pick('Дети');
    await robot.review();
    await robot.tap(const Key('finance-edit'));
    await robot.say('шиномонтаж 40');

    expect(robot.chosen, 'Дети');
  });

  testWidgets('a name that is no name is refused without a request', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.create('   ');

    expect(robot.shows(const Key('create-category-sheet')), isTrue);
    expect(robot.server.created, 0);
  });

  for (final language in ['ru', 'uk', 'en', 'de']) {
    testWidgets('О-03 the sheet fits 360 dp at 200% in $language', (
      tester,
    ) async {
      final robot = await openEntry(
        tester,
        locale: Locale(language),
        size: const Size(360, 800),
        textScale: 2,
      );
      await robot.startCreating('Krypto Авто');

      expect(find.byType(FilterChip), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
