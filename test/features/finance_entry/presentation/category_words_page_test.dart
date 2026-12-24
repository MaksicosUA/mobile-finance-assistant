import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';

import '../../../support/category_harness.dart';
import '../../../support/category_server.dart';

/// Suggested words on the category screens (ADR 0038): seen before saved.
void main() {
  Future<CategoryRobot> openCategories(
    WidgetTester tester, {
    List<StoredCategory>? categories,
    Locale locale = const Locale('ru'),
    Size size = const Size(390, 1800),
    double textScale = 1,
  }) async {
    final robot = CategoryRobot(
      tester,
      CategoryServer(categories: categories ?? syntheticCatalogue()),
    );
    await robot.openCategories(
      locale: locale,
      size: size,
      textScale: textScale,
    );
    return robot;
  }

  Future<void> createNamed(CategoryRobot robot, String name) async {
    await robot.tap(const Key('categories-add'));
    await robot.type(const Key('categories-new-name'), name);
    await robot.tap(const Key('categories-create-submit'));
  }

  testWidgets('С-07 a new category shows its words, chosen and not yet '
      'stored', (tester) async {
    final robot = await openCategories(tester);
    await createNamed(robot, 'Животные');

    expect(robot.server.created, 1);
    expect(robot.offeredWords, containsAll(['корм', 'ветеринар', 'собак']));
    expect(robot.isWordSelected('корм'), isTrue);
    expect(robot.server.wordWrites, isEmpty);

    await robot.tap(const Key('suggested-words-save'));

    expect(
      robot.server.named('Животные').words,
      containsAll(['корм', 'ветеринар', 'собак']),
    );
  });

  testWidgets('С-08 a word taken off is not stored', (tester) async {
    final robot = await openCategories(tester);
    await createNamed(robot, 'Животные');

    await robot.tap(const Key('suggested-word-корм'));
    expect(robot.isWordSelected('корм'), isFalse);
    await robot.tap(const Key('suggested-words-save'));

    expect(robot.server.named('Животные').words, isNot(contains('корм')));
    expect(robot.server.named('Животные').words, contains('ветеринар'));
  });

  testWidgets('С-10 a taken word is named with its category', (tester) async {
    final categories = syntheticCatalogue();
    categories.firstWhere((it) => it.name == 'Транспорт').words = ['бензин'];
    final robot = await openCategories(tester, categories: categories);
    await createNamed(robot, 'Машина');
    await robot.tap(const Key('suggested-words-save'));

    final message = robot.text(const Key('category-keywords-message'));
    expect(message, contains('бензин'));
    expect(message, contains('Транспорт'));
    expect(robot.server.named('Транспорт').words, ['бензин']);
    expect(robot.server.named('Машина').words, contains('заправ'));
    expect(robot.server.named('Машина').words, isNot(contains('бензин')));
  });

  testWidgets('С-13 words that could not be stored can be tried again', (
    tester,
  ) async {
    final robot = await openCategories(tester);
    await createNamed(robot, 'Животные');
    robot.server.offline.add('replaceCategoryKeywords');
    await robot.tap(const Key('suggested-words-save'));

    expect(robot.shows(const Key('category-keywords-message')), isTrue);
    expect(robot.server.named('Животные').words, isEmpty);

    robot.server.offline.clear();
    await robot.tap(const Key('suggested-words-save'));

    expect(robot.server.named('Животные').words, contains('корм'));
    expect(robot.server.created, 1);
  });

  testWidgets('С-14 a category made earlier is offered words, and storing '
      'them takes a tap', (tester) async {
    final robot = await openCategories(
      tester,
      categories: [
        StoredCategory(
          id: '55555555-5555-4555-8555-555555555555',
          name: 'Автомобиль',
          direction: FinanceOperationType.expense,
          words: ['бензин'],
        ),
      ],
    );
    await robot.tap(
      const Key('category-keywords-55555555-5555-4555-8555-555555555555'),
    );

    expect(robot.offeredWords, contains('заправ'));
    expect(robot.offeredWords, isNot(contains('бензин')));
    expect(robot.server.wordWrites, isEmpty);
  });

  testWidgets('when nothing is left to offer, nothing is shown', (
    tester,
  ) async {
    final robot = await openCategories(tester);
    await createNamed(robot, 'Аквапарк');
    expect(robot.offeredWords, ['аквапарк']);
    await robot.tap(const Key('suggested-words-save'));

    expect(robot.offeredWords, isEmpty);
    expect(robot.shows(const Key('suggested-words-save')), isFalse);
    expect(robot.shows(const Key('category-keyword-аквапарк')), isTrue);
  });

  testWidgets('С-09 with every word taken off there is nothing to store', (
    tester,
  ) async {
    final robot = await openCategories(tester);
    await createNamed(robot, 'Аквапарк');
    await robot.tap(const Key('suggested-word-аквапарк'));

    final save = tester.widget<FilledButton>(
      find.byKey(const Key('suggested-words-save')),
    );
    expect(save.onPressed, isNull);
    expect(robot.server.wordWrites, isEmpty);
  });

  testWidgets('О-04 a chosen word says that it is chosen', (tester) async {
    final semantics = tester.ensureSemantics();
    final robot = await openCategories(tester);
    await createNamed(robot, 'Животные');

    final word = find.byKey(const Key('suggested-word-корм'));
    expect(
      tester.getSemantics(word),
      isSemantics(isSelected: true, isButton: true, label: 'корм'),
    );
    await robot.tap(const Key('suggested-word-корм'));
    expect(tester.getSemantics(word), isSemantics(isSelected: false));
    semantics.dispose();
  });

  for (final language in ['ru', 'uk', 'en', 'de']) {
    testWidgets('О-03 the words fit 360 dp at 200% in $language', (
      tester,
    ) async {
      final robot = await openCategories(
        tester,
        locale: Locale(language),
        size: const Size(360, 800),
        textScale: 2,
      );
      await createNamed(robot, 'Krypto Авто');

      expect(find.byType(FilterChip), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
