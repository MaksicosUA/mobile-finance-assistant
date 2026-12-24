import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/category_creation_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/finance_entry_controller.dart';

import '../../../support/category_server.dart';

/// К-12 without the button, which also goes dead while a request is out.
void main() {
  late CategoryServer server;
  late ProviderContainer container;

  setUp(() {
    server = CategoryServer(categories: syntheticCatalogue());
    container = ProviderContainer(
      overrides: [financeEntryRepositoryProvider.overrideWithValue(server)],
    );
    addTearDown(container.dispose);
    container.listen(categoryCreationControllerProvider, (_, _) {});
  });

  Future<void> submit(String name) => container
      .read(categoryCreationControllerProvider.notifier)
      .submit(
        name: name,
        direction: FinanceOperationType.expense,
        words: ['горк'],
        labelOf: (category) => category.name,
      );

  test(
    'К-12 a second request while the first is out is not a request',
    () async {
      final first = submit('Аквапарк');
      await submit('Зоопарк');
      await first;

      expect(server.createAttempts, 1);
      expect(server.named('Аквапарк').words, ['горк']);
      expect(
        server.categories.where((category) => category.name == 'Зоопарк'),
        isEmpty,
      );
    },
  );

  test('К-12 nor is one after the category is there', () async {
    await submit('Аквапарк');
    await submit('Зоопарк');

    expect(server.createAttempts, 1);
    expect(
      container.read(categoryCreationControllerProvider).category?.name,
      'Аквапарк',
    );
  });
}
