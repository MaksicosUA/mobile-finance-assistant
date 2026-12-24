import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../data/finance_entry_repository.dart';
import '../domain/finance_entry_models.dart';
import '../domain/finance_entry_result.dart';
import 'category_catalogue_controller.dart';
import 'category_words_writer.dart';
import 'finance_entry_controller.dart';

final categoryCreationControllerProvider =
    NotifierProvider.autoDispose<
      CategoryCreationController,
      CategoryCreationState
    >(CategoryCreationController.new);

@immutable
final class CategoryCreationState {
  const CategoryCreationState({
    this.isSubmitting = false,
    this.category,
    this.words,
    this.hidden,
    this.failure,
    this.isNameInvalid = false,
  });

  final bool isSubmitting;

  /// The category to use: just created, brought back, or there all along.
  final FinanceCategory? category;

  /// What became of the words of a category that was just created.
  final CategoryWordsOutcome? words;

  /// A hidden category of this name. It is offered back, not doubled.
  final FinanceCategory? hidden;
  final FinanceEntryFailure? failure;
  final bool isNameInvalid;

  /// There is a category and nothing left to say about it.
  bool get isDone =>
      !isSubmitting && category != null && !(words?.isIncomplete ?? false);
}

/// Creates a category while an operation is being recorded or corrected
/// (issue 0015).
///
/// The operation is not touched: whoever asked puts the category on it. The
/// category stays even if the operation is then abandoned, because creating
/// it was its own decision.
class CategoryCreationController extends Notifier<CategoryCreationState> {
  int _requestGeneration = 0;
  List<String> _words = const [];

  FinanceEntryRepositoryClient get _repository =>
      ref.read(financeEntryRepositoryProvider);

  @override
  CategoryCreationState build() {
    ref.watch(authAccountEpochProvider);
    _requestGeneration += 1;
    _words = const [];
    return const CategoryCreationState();
  }

  /// A changed name makes what was said about the last one untrue.
  void nameChanged() {
    if (state.isSubmitting || state.category != null) return;
    state = const CategoryCreationState();
  }

  /// Creates [name], or finds the category that already has it.
  ///
  /// [labelOf] is how the app calls a category: a seeded one is stored under
  /// one name and shown under its translation, and either is "this name".
  Future<void> submit({
    required String name,
    required FinanceOperationType direction,
    required List<String> words,
    required String Function(FinanceCategory) labelOf,
  }) async {
    if (state.isSubmitting || state.category != null) return;
    final String valid;
    try {
      valid = validatedCategoryName(name);
    } on FormatException {
      state = const CategoryCreationState(isNameInvalid: true);
      return;
    }
    await _run((isCurrent) async {
      final catalogue = await _repository.listManagedCategories();
      if (!isCurrent()) return;
      switch (catalogue) {
        case FinanceEntryFailureResult(:final failure):
          state = CategoryCreationState(failure: failure);
          return;
        case FinanceEntrySuccess(:final value):
          final wanted = valid.toLowerCase();
          final same = [
            for (final category in value.categories)
              if (category.direction == direction &&
                  (category.name.toLowerCase() == wanted ||
                      labelOf(_offered(category)).toLowerCase() == wanted))
                category,
          ];
          for (final category in same) {
            if (category.isArchived) continue;
            _use(_offered(category));
            return;
          }
          if (same.isNotEmpty) {
            state = CategoryCreationState(hidden: _offered(same.first));
            return;
          }
      }
      final result = await _repository.createCategory(
        CreateCategoryCommand(name: valid, direction: direction),
      );
      if (!isCurrent()) return;
      switch (result) {
        case FinanceEntryFailureResult(:final failure):
          state = CategoryCreationState(failure: failure);
        case FinanceEntrySuccess(:final value):
          final category = _offered(value);
          ref.read(categoryCatalogueProvider.notifier).add(category);
          _words = words;
          await _storeWords(category, isCurrent);
      }
    });
  }

  /// Tries again to store the words of a category that was created.
  Future<void> retryWords() async {
    final category = state.category;
    if (state.isSubmitting || category == null) return;
    await _run((isCurrent) => _storeWords(category, isCurrent));
  }

  /// Brings back the hidden category of this name.
  Future<void> restore() async {
    final hidden = state.hidden;
    if (state.isSubmitting || hidden == null) return;
    await _run((isCurrent) async {
      final result = await _repository.restoreCategory(hidden.categoryId);
      if (!isCurrent()) return;
      switch (result) {
        case FinanceEntryFailureResult(:final failure):
          state = CategoryCreationState(hidden: hidden, failure: failure);
        case FinanceEntrySuccess(:final value):
          _use(_offered(value));
      }
    });
  }

  Future<void> _storeWords(
    FinanceCategory category,
    bool Function() isCurrent,
  ) async {
    if (_words.isEmpty) {
      _use(category);
      return;
    }
    // Known from here on: a word that fails must not create it twice.
    state = CategoryCreationState(isSubmitting: true, category: category);
    final outcome = await addCategoryWords(
      _repository,
      categoryId: category.categoryId,
      words: _words,
    );
    if (!isCurrent()) return;
    state = CategoryCreationState(category: category, words: outcome);
  }

  void _use(FinanceCategory category) {
    ref.read(categoryCatalogueProvider.notifier).add(category);
    state = CategoryCreationState(category: category);
  }

  Future<void> _run(
    Future<void> Function(bool Function() isCurrent) request,
  ) async {
    _requestGeneration += 1;
    final generation = _requestGeneration;
    final before = state;
    state = CategoryCreationState(
      isSubmitting: true,
      category: before.category,
      words: before.words,
      hidden: before.hidden,
    );
    bool isCurrent() => ref.mounted && generation == _requestGeneration;
    try {
      await request(isCurrent);
    } on Object {
      if (!isCurrent()) return;
      state = CategoryCreationState(
        category: state.category,
        hidden: before.hidden,
        failure: FinanceEntryFailure(
          kind: FinanceEntryFailureKind.unknown,
          requestId: 'req_local_category_creation',
        ),
      );
    }
  }
}

FinanceCategory _offered(ManagedFinanceCategory category) => FinanceCategory(
  categoryId: category.categoryId,
  name: category.name,
  direction: category.direction,
  systemKey: category.systemKey,
);
