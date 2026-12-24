import 'package:mobile_finance_assistant/core/network/api_config.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/finance_entry_repository.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_result.dart';

/// A server that keeps the catalogue rules the real one enforces.
///
/// It holds state instead of returning prepared answers, so a test states what
/// a person does and then asks what the server ended up holding. The rules are
/// the ones `services/api` tests: a name is unique among offered categories of
/// one direction, a word leads to one category per direction, a write replaces
/// the whole set, and a refusal names the word and its owner.
class CategoryServer implements FinanceEntryRepositoryClient {
  CategoryServer({List<StoredCategory> categories = const []})
    : categories = List.of(categories);

  final List<StoredCategory> categories;

  /// Calls that answer as if there were no connection, by name.
  final Set<String> offline = {};

  int created = 0;

  /// Requests to create, whether or not they were accepted.
  int createAttempts = 0;
  int restored = 0;

  /// Every accepted or refused attempt to store words, as it was sent.
  final List<({String categoryId, List<String> words})> wordWrites = [];
  final List<FinanceOperationDraft> evaluated = [];
  final List<OperationCorrectionCommand> corrections = [];

  StoredCategory named(String name) =>
      categories.firstWhere((category) => category.name == name);

  FinanceEntryFailureResult<T> _refuse<T>(
    FinanceEntryFailureKind kind, {
    FinanceEntryErrorCode? code,
    String? word,
    String? owner,
  }) => FinanceEntryFailureResult<T>(
    FinanceEntryFailure(
      kind: kind,
      requestId: 'req_synthetic',
      code: code,
      takenWord: word,
      takenBy: owner,
    ),
  );

  FinanceEntrySuccess<T> _ok<T>(T value) =>
      FinanceEntrySuccess<T>(requestId: 'req_synthetic', value: value);

  @override
  Future<FinanceEntryResult<FinanceCategoryList>> listCategories() async {
    if (offline.contains('listCategories')) {
      return _refuse(FinanceEntryFailureKind.offline);
    }
    return _ok(
      FinanceCategoryList(
        categories: [
          for (final category in categories)
            if (!category.hidden)
              FinanceCategory(
                categoryId: category.id,
                name: category.name,
                direction: category.direction,
                systemKey: category.systemKey,
              ),
        ],
      ),
    );
  }

  @override
  Future<FinanceEntryResult<ManagedCategoryList>>
  listManagedCategories() async {
    if (offline.contains('listManagedCategories')) {
      return _refuse(FinanceEntryFailureKind.offline);
    }
    return _ok(
      ManagedCategoryList(
        categories: [for (final category in categories) category.managed],
      ),
    );
  }

  @override
  Future<FinanceEntryResult<ManagedFinanceCategory>> createCategory(
    CreateCategoryCommand command,
  ) async {
    createAttempts += 1;
    await null;
    if (offline.contains('createCategory')) {
      return _refuse(FinanceEntryFailureKind.offline);
    }
    final taken = categories.any(
      (category) =>
          !category.hidden &&
          category.direction == command.direction &&
          category.name.toLowerCase() == command.name.toLowerCase(),
    );
    if (taken) {
      return _refuse(
        FinanceEntryFailureKind.conflict,
        code: FinanceEntryErrorCode.categoryNameTaken,
      );
    }
    created += 1;
    final category = StoredCategory(
      id: '99999999-9999-4999-8999-99999999999$created',
      name: command.name,
      direction: command.direction,
    );
    categories.add(category);
    return _ok(category.managed);
  }

  @override
  Future<FinanceEntryResult<ManagedFinanceCategory>> restoreCategory(
    String categoryId,
  ) async {
    final category = categories.firstWhere((item) => item.id == categoryId);
    restored += 1;
    category.hidden = false;
    return _ok(category.managed);
  }

  @override
  Future<FinanceEntryResult<CategoryKeywords>> listCategoryKeywords(
    String categoryId,
  ) async {
    if (offline.contains('listCategoryKeywords')) {
      return _refuse(FinanceEntryFailureKind.offline);
    }
    final category = categories.firstWhere((item) => item.id == categoryId);
    return _ok(
      CategoryKeywords(categoryId: categoryId, keywords: category.words),
    );
  }

  @override
  Future<FinanceEntryResult<CategoryKeywords>> replaceCategoryKeywords(
    String categoryId,
    List<String> keywords,
  ) async {
    wordWrites.add((categoryId: categoryId, words: List.of(keywords)));
    if (offline.contains('replaceCategoryKeywords')) {
      return _refuse(FinanceEntryFailureKind.offline);
    }
    if (keywords.length > maximumCategoryKeywords ||
        keywords.toSet().length != keywords.length) {
      return _refuse(FinanceEntryFailureKind.invalidInput);
    }
    for (final word in keywords) {
      validatedCategoryKeyword(word);
    }
    final category = categories.firstWhere((item) => item.id == categoryId);
    for (final other in categories) {
      if (other.id == categoryId || other.direction != category.direction) {
        continue;
      }
      for (final word in keywords) {
        if (other.words.contains(word)) {
          return _refuse(
            FinanceEntryFailureKind.conflict,
            code: FinanceEntryErrorCode.categoryKeywordTaken,
            word: word,
            owner: other.name,
          );
        }
      }
    }
    category.words = List.of(keywords)..sort();
    return _ok(
      CategoryKeywords(categoryId: categoryId, keywords: category.words),
    );
  }

  @override
  Future<FinanceEntryResult<FinanceAccountSetup>> listAccounts() async => _ok(
    FinanceAccountSetup(
      canonicalTimezone: configuredHomeApiTimezone,
      timezoneRevision: 1,
      accounts: const [syntheticAccount],
    ),
  );

  /// Reads a sentence the way the parser does, as far as categories go: the
  /// longest of a category's words that starts a word of the sentence, or of
  /// the category's own name written out in it.
  @override
  Future<FinanceEntryResult<OperationProposal>> parseOperationText({
    required String text,
    required String capturedAt,
    required String capturedTimezone,
    required String accountCurrency,
  }) async {
    final spoken = RegExp(
      r'[\p{L}\p{N}]+',
      unicode: true,
    ).allMatches(text.toLowerCase()).map((match) => match[0]!).toList();
    final income = spoken.any(
      (word) =>
          const ['получил', 'доход', 'заработал', 'продал'].contains(word),
    );
    String? reached(FinanceOperationType direction) {
      StoredCategory? best;
      var weight = 0;
      for (final category in categories) {
        if (category.hidden || category.direction != direction) continue;
        final name = category.name.toLowerCase();
        if (name.length > weight && text.toLowerCase().contains(name)) {
          best = category;
          weight = name.length;
        }
        for (final keyword in category.words) {
          if (keyword.length > weight &&
              spoken.any((word) => word.startsWith(keyword))) {
            best = category;
            weight = keyword.length;
          }
        }
      }
      return best?.id;
    }

    final type = income
        ? FinanceOperationType.income
        : FinanceOperationType.expense;
    final categoryId = reached(type);
    final amount = RegExp(r'\d+').firstMatch(text)?[0];
    return _ok(
      OperationProposal(
        type: type,
        amount: amount,
        currency: 'EUR',
        occurredOn: '2026-07-28',
        sourceExpression: null,
        categoryId: categoryId,
        category: null,
        gaps: [
          if (amount == null) OperationParseGap.amountNotFound,
          if (categoryId == null) OperationParseGap.categoryNotMatched,
        ],
      ),
    );
  }

  @override
  Future<FinanceEntryResult<FinanceOperationEvaluation>> evaluateOperation(
    FinanceOperationDraft draft,
  ) async {
    evaluated.add(draft);
    return _ok(
      FinanceOperationNeedsConfirmation(draft: draft, draftHash: 'b' * 64),
    );
  }

  @override
  Future<FinanceEntryResult<OperationHistoryList>> listOperations({
    required int limit,
    String? cursor,
  }) async => _ok(
    OperationHistoryList(
      operations: [
        OperationHistoryItem(
          operationId: syntheticOperationId,
          type: FinanceOperationType.income,
          amount: '100.00',
          currency: 'EUR',
          accountId: syntheticAccount.accountId,
          category: null,
          categoryId: null,
          categoryText: null,
          merchant: null,
          occurredOn: '2026-07-20',
          occurredAt: null,
          source: FinanceOperationSource.manualText,
          createdAt: '2026-07-20T12:00:00Z',
        ),
      ],
      nextCursor: null,
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class StoredCategory {
  StoredCategory({
    required this.id,
    required this.name,
    required this.direction,
    this.systemKey,
    this.hidden = false,
    List<String> words = const [],
  }) : words = List.of(words);

  final String id;
  final String name;
  final FinanceOperationType direction;
  final String? systemKey;
  bool hidden;
  List<String> words;

  ManagedFinanceCategory get managed => ManagedFinanceCategory(
    categoryId: id,
    name: name,
    direction: direction,
    systemKey: systemKey,
    archivedAt: hidden ? '2026-07-01T08:00:00Z' : null,
  );
}

const syntheticOperationId = '12121212-1212-4212-8212-121212121212';

const syntheticAccount = FinanceAccount(
  accountId: '11111111-1111-4111-8111-111111111111',
  userId: '22222222-2222-4222-8222-222222222222',
  commandId: '33333333-3333-4333-8333-333333333333',
  name: 'Основной счёт',
  currency: 'EUR',
  openingBalance: '100.00',
  openingBalanceOn: '2026-07-01',
  openingTimezone: configuredHomeApiTimezone,
  isDefault: true,
  confirmedAt: '2026-07-01T08:00:00Z',
  createdAt: '2026-07-01T08:00:00Z',
);

/// The catalogue most tests start from: a few categories with words, one
/// without, one hidden, and one name that exists in both directions.
List<StoredCategory> syntheticCatalogue() => [
  StoredCategory(
    id: '44444444-4444-4444-8444-444444444441',
    name: 'Продукты',
    direction: FinanceOperationType.expense,
    words: ['продукт', 'магазин'],
  ),
  StoredCategory(
    id: '44444444-4444-4444-8444-444444444442',
    name: 'Транспорт',
    direction: FinanceOperationType.expense,
    words: ['такси', 'автобус'],
  ),
  StoredCategory(
    id: '44444444-4444-4444-8444-444444444443',
    name: 'Дети',
    direction: FinanceOperationType.expense,
    words: ['детск'],
  ),
  StoredCategory(
    id: '44444444-4444-4444-8444-444444444444',
    name: 'Подарки',
    direction: FinanceOperationType.expense,
    words: ['подар'],
  ),
  StoredCategory(
    id: '44444444-4444-4444-8444-444444444445',
    name: 'Авто',
    direction: FinanceOperationType.expense,
    hidden: true,
  ),
  StoredCategory(
    id: '44444444-4444-4444-8444-444444444446',
    name: 'Зарплата',
    direction: FinanceOperationType.income,
    words: ['зарплат'],
  ),
];
