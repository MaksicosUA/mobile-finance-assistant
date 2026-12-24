import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/auth/application/auth_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../support/category_harness.dart';
import '../../../support/category_server.dart';

/// Asking, after an operation is recorded, whether a word of the sentence
/// should lead to the category the person chose by hand (ADR 0038).
void main() {
  const question = Key('learn-word');

  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  testWidgets('З-01 a word nobody knew is asked about, after recording', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    expect(robot.shows(question), isFalse);
    await robot.record();

    expect(robot.recorded, hasLength(1));
    expect(robot.text(question), contains('Дети'));
    expect(robot.shows(const Key('learn-word-подгузники')), isTrue);
    expect(find.byType(ActionChip), findsOneWidget);
    expect(robot.server.wordWrites, isEmpty);
  });

  testWidgets('З-02 one tap keeps the word beside the ones that were there', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();
    await robot.tap(const Key('learn-word-подгузники'));

    expect(robot.server.named('Дети').words, ['детск', 'подгузник']);
    expect(robot.shows(const Key('learn-word-result')), isTrue);
    expect(robot.shows(const Key('learn-word-подгузники')), isFalse);
  });

  testWidgets('З-02 a word with «ё» is kept both ways', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил ёлку за 20');
    await robot.pick('Подарки');
    await robot.record();
    await robot.tap(const Key('learn-word-ёлку'));

    expect(robot.server.named('Подарки').words, containsAll(['ёлку', 'елку']));
  });

  testWidgets('З-03 the next such sentence finds the category', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();
    await robot.tap(const Key('learn-word-подгузники'));
    await robot.tap(const Key('operation-add-another'));
    await robot.say('пачка подгузников 15');

    expect(robot.chosen, 'Дети');
    await robot.record();
    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-07 a sentence that names nothing asks nothing', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('потратил 20 евро');
    await robot.pick('Дети');
    await robot.record();

    expect(robot.recorded, hasLength(1));
    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-08 refused once, it is not asked again', (tester) async {
    final robot = await openEntry(tester);
    for (var time = 0; time < 2; time += 1) {
      await robot.say('купил подгузники за 20');
      await robot.pick('Дети');
      await robot.record();
      expect(robot.shows(question), time == 0);
      if (time == 0) {
        await robot.tap(const Key('learn-word-decline'));
        expect(robot.shows(question), isFalse);
      }
      await robot.tap(const Key('operation-add-another'));
    }

    // Another category is another question.
    await robot.say('купил подгузники за 20');
    await robot.pick('Подарки');
    await robot.record();
    expect(robot.shows(question), isTrue);
    expect(robot.server.wordWrites, isEmpty);
  });

  testWidgets('З-09 leaving without an answer keeps nothing', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();
    await robot.tap(const Key('operation-add-another'));

    expect(robot.shows(question), isFalse);
    expect(robot.server.wordWrites, isEmpty);
  });

  testWidgets('З-10 a word that leads elsewhere stays there, and it is said '
      'where', (tester) async {
    final robot = await openEntry(tester);
    robot.server.named('Транспорт').words = ['самокат'];
    robot.server.categories.removeWhere((it) => it.name == 'Авто');
    await robot.say('купил самокат за 90');
    await robot.pick('Дети');
    await robot.record();
    await robot.tap(const Key('learn-word-самокат'));

    final result = robot.text(const Key('learn-word-result'));
    expect(result, contains('самокат'));
    expect(result, contains('Транспорт'));
    expect(robot.server.named('Дети').words, ['детск']);
    expect(robot.server.named('Транспорт').words, ['самокат']);
  });

  testWidgets('З-11 an operation still waiting to be sent asks nothing', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    robot.deliversLater = true;
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();

    expect(robot.shows(const Key('operation-queued')), isTrue);
    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-12 a category the sentence found is not asked about', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('купил продукты и краску за 20');
    expect(robot.chosen, 'Продукты');
    await robot.record();

    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-12 nor one it found by the name alone', (tester) async {
    final robot = await openEntry(tester);
    robot.server.named('Дети').words = [];
    await robot.say('дети 20');
    expect(robot.chosen, 'Дети');
    await robot.record();

    expect(robot.recorded, hasLength(1));
    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-12 going back to edit does not make it a choice by hand', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    robot.server.named('Дети').words = [];
    await robot.say('дети 20');
    await robot.review();
    await robot.tap(const Key('finance-edit'));
    await robot.record();

    expect(robot.recorded, hasLength(1));
    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-13 a category changed by hand is', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил в магазине краску за 20');
    expect(robot.chosen, 'Продукты');
    await robot.pick('Подарки');
    await robot.record();

    expect(robot.text(question), contains('Подарки'));
    expect(robot.shows(const Key('learn-word-краску')), isTrue);
  });

  testWidgets('З-14 an entry without a sentence asks nothing', (tester) async {
    final robot = await openEntry(tester);
    await robot.type(const Key('operation-amount'), '20');
    await robot.pick('Дети');
    await robot.record();

    expect(robot.recorded, hasLength(1));
    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-15 a word that could not be kept does not touch the '
      'operation', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();
    robot.server.offline.add('replaceCategoryKeywords');
    await robot.tap(const Key('learn-word-подгузники'));

    expect(robot.shows(const Key('operation-accepted')), isTrue);
    expect(
      robot.text(const Key('learn-word-result')),
      contains('Операция записана'),
    );
    expect(robot.recorded, hasLength(1));
    expect(robot.server.named('Дети').words, ['детск']);
  });

  testWidgets('З-16 no category, no question', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.record();

    expect(robot.recorded, hasLength(1));
    expect(robot.shows(question), isFalse);
  });

  testWidgets('З-17 a full category says there is no room', (tester) async {
    final robot = await openEntry(tester);
    robot.server.named('Дети').words = [
      for (var i = 0; i < 32; i += 1) 'слово$i',
    ];
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();
    await robot.tap(const Key('learn-word-подгузники'));

    expect(robot.text(const Key('learn-word-result')), contains('32'));
    expect(robot.server.named('Дети').words, hasLength(32));
  });

  testWidgets('З-18 a category just made for this word is not asked about', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('получил доход от криптовалюты 100');
    await robot.create('Криптовалюта');
    await robot.record();

    expect(robot.recorded, hasLength(1));
    expect(robot.shows(question), isFalse);
  });

  testWidgets('a choice made after going back to edit is asked about', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.review();
    await robot.tap(const Key('finance-edit'));
    await robot.pick('Дети');
    await robot.record();

    expect(robot.shows(const Key('learn-word-подгузники')), isTrue);
  });

  testWidgets('a sentence of an earlier entry is not asked about later', (
    tester,
  ) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.record();
    await robot.tap(const Key('operation-add-another'));
    await robot.type(const Key('operation-amount'), '20');
    await robot.pick('Дети');
    await robot.record();

    expect(robot.recorded, hasLength(2));
    expect(robot.shows(question), isFalse);
  });

  testWidgets('О-01 the words stay out of the preferences', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();
    await robot.tap(const Key('learn-word-decline'));

    final preferences = await SharedPreferences.getInstance();
    for (final key in preferences.getKeys()) {
      expect('$key ${preferences.get(key)}', isNot(contains('подгузник')));
    }
  });

  testWidgets('О-05 the question does not outlive the person', (tester) async {
    final robot = await openEntry(tester);
    await robot.say('купил подгузники за 20');
    await robot.pick('Дети');
    await robot.record();
    expect(robot.shows(question), isTrue);

    robot.container.read(authAccountEpochProvider.notifier).advance();
    await tester.pumpAndSettle();

    expect(robot.shows(question), isFalse);
    expect(find.textContaining('подгузник'), findsNothing);
  });

  for (final language in ['ru', 'uk', 'en', 'de']) {
    testWidgets('О-03 the question fits 360 dp at 200% in $language', (
      tester,
    ) async {
      final robot = await openEntry(
        tester,
        locale: Locale(language),
        size: const Size(360, 800),
        textScale: 2,
      );
      await robot.say('купил подгузники краску обои за 20');
      await robot.pick('Дети');
      await robot.record();

      expect(robot.shows(question), isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
