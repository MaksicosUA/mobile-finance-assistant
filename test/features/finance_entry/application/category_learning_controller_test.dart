import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/auth/application/auth_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/category_learning_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/finance_entry_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';

import '../../../support/category_server.dart';

/// О-05, without a screen in between: another screen starting afresh must not
/// be what keeps one person's words from the next.
void main() {
  late CategoryServer server;
  late ProviderContainer container;
  late FinanceCategory children;

  setUp(() {
    server = CategoryServer(categories: syntheticCatalogue());
    container = ProviderContainer(
      overrides: [financeEntryRepositoryProvider.overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    final stored = server.named('Дети');
    children = FinanceCategory(
      categoryId: stored.id,
      name: stored.name,
      direction: stored.direction,
      systemKey: null,
    );
  });

  CategoryLearningController learning() =>
      container.read(categoryLearningControllerProvider.notifier);
  CategoryLearningState state() =>
      container.read(categoryLearningControllerProvider);

  Future<void> recordDiapers() async {
    learning().consider(
      sentence: 'купил подгузники за 20',
      category: children,
      chosenByHand: true,
    );
    await learning().ask();
  }

  test(
    'О-05 a sentence waiting for its question goes with the person',
    () async {
      learning().consider(
        sentence: 'купил подгузники за 20',
        category: children,
        chosenByHand: true,
      );
      container.read(authAccountEpochProvider.notifier).advance();
      await learning().ask();

      expect(state(), isA<CategoryLearningNothing>());
    },
  );

  test('О-05 a question on screen goes with the person', () async {
    await recordDiapers();
    expect(state(), isA<CategoryLearningQuestion>());
    container.read(authAccountEpochProvider.notifier).advance();

    expect(state(), isA<CategoryLearningNothing>());
  });

  test('О-05 so does what they refused', () async {
    await recordDiapers();
    learning().decline();
    await recordDiapers();
    expect(state(), isA<CategoryLearningNothing>());

    container.read(authAccountEpochProvider.notifier).advance();
    await recordDiapers();
    expect(state(), isA<CategoryLearningQuestion>());
  });

  test('one operation asks once, however often its card is drawn', () async {
    server.named('Транспорт').words = ['самокат'];
    learning().consider(
      sentence: 'купил самокат за 90',
      category: children,
      chosenByHand: true,
    );
    await learning().ask();
    await learning().remember('самокат');
    // The word was not kept, so nothing but having asked stops a second time.
    expect(state(), isA<CategoryLearningResult>());
    await learning().ask();

    expect(state(), isA<CategoryLearningResult>());
  });
}
