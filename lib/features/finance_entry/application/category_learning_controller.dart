import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../auth/application/auth_controller.dart';
import '../domain/category_words.dart';
import '../domain/finance_entry_models.dart';
import '../domain/finance_entry_result.dart';
import 'category_words_writer.dart';
import 'finance_entry_controller.dart';

/// Not disposed with a screen: the sentence is on the form, and the question
/// about it comes two screens later.
final categoryLearningControllerProvider =
    NotifierProvider<CategoryLearningController, CategoryLearningState>(
      CategoryLearningController.new,
    );

sealed class CategoryLearningState {
  const CategoryLearningState();
}

final class CategoryLearningNothing extends CategoryLearningState {
  const CategoryLearningNothing();
}

@immutable
final class CategoryLearningQuestion extends CategoryLearningState {
  const CategoryLearningQuestion({
    required this.category,
    required this.words,
    this.isSaving = false,
  });

  final FinanceCategory category;

  /// As the person wrote them.
  final List<String> words;
  final bool isSaving;
}

enum CategoryLearningResultKind { saved, taken, withoutRoom, failed }

@immutable
final class CategoryLearningResult extends CategoryLearningState {
  const CategoryLearningResult({
    required this.kind,
    required this.word,
    required this.category,
    this.owner,
  });

  final CategoryLearningResultKind kind;
  final String word;
  final FinanceCategory category;

  /// The category a taken word leads to.
  final String? owner;
}

/// Asks, once an operation is recorded, whether a word of its sentence should
/// lead to the category the person chose by hand (ADR 0038).
///
/// Nothing is kept without a tap. The words are the person's own text, so
/// what was asked and refused is remembered only while the app runs, and only
/// for the person who is signed in.
class CategoryLearningController extends Notifier<CategoryLearningState> {
  String? _sentence;
  FinanceCategory? _category;
  bool _chosenByHand = false;
  Set<(String categoryId, String word)> _declined = {};
  int _generation = 0;

  @override
  CategoryLearningState build() {
    ref.watch(authAccountEpochProvider);
    _forget();
    _declined = {};
    return const CategoryLearningNothing();
  }

  /// A new entry starts: nothing of the previous one is asked about.
  void begin() {
    _forget();
    state = const CategoryLearningNothing();
  }

  void _forget() {
    _generation += 1;
    _sentence = null;
    _category = null;
    _chosenByHand = false;
  }

  /// Takes in what the form is about to send.
  ///
  /// [sentence] is null when the form has none, which is also how it looks
  /// after going back from the review: the one read before then still stands.
  void consider({
    required String? sentence,
    required FinanceCategory? category,
    required bool chosenByHand,
  }) {
    _sentence = sentence ?? _sentence;
    _category = category;
    _chosenByHand = chosenByHand;
  }

  /// Whether the category last sent was found by its sentence. A form opened
  /// again after the review has to know: the next sentence may withdraw what a
  /// sentence found, and never what the person chose (issue 0011).
  bool wasFoundBySentence(String categoryId) =>
      _category?.categoryId == categoryId && !_chosenByHand;

  /// The operation was accepted: asks, if there is something to ask.
  Future<void> ask() async {
    final sentence = _sentence;
    final category = _category;
    if (sentence == null || category == null || !_chosenByHand) return;
    final generation = _generation;
    // One operation, one question, however often its card is drawn.
    _sentence = null;
    final words = [
      for (final word in rememberableWords(sentence))
        if (!_declined.contains(_pair(category, word))) word,
    ];
    if (words.isEmpty) return;
    try {
      final result = await ref
          .read(financeEntryRepositoryProvider)
          .listCategoryKeywords(category.categoryId);
      if (!ref.mounted || generation != _generation) return;
      // Unknown words are no reason to ask: the answer might be known already.
      if (result case FinanceEntrySuccess(
        :final value,
      ) when !sentenceReaches(sentence, value.keywords)) {
        state = CategoryLearningQuestion(category: category, words: words);
      }
    } on Object {
      // A question that cannot be asked is not worth a message.
    }
  }

  Future<void> remember(String word) async {
    final current = state;
    if (current is! CategoryLearningQuestion || current.isSaving) return;
    final generation = _generation;
    final category = current.category;
    state = CategoryLearningQuestion(
      category: category,
      words: current.words,
      isSaving: true,
    );
    final outcome = await addCategoryWords(
      ref.read(financeEntryRepositoryProvider),
      categoryId: category.categoryId,
      words: categoryWordForms(word),
    );
    if (!ref.mounted || generation != _generation) return;
    final taken = outcome.taken.firstOrNull;
    state = CategoryLearningResult(
      kind: outcome.saved.isNotEmpty
          ? CategoryLearningResultKind.saved
          : outcome.failure != null
          ? CategoryLearningResultKind.failed
          : taken != null
          ? CategoryLearningResultKind.taken
          : outcome.withoutRoom.isNotEmpty
          ? CategoryLearningResultKind.withoutRoom
          : CategoryLearningResultKind.saved,
      word: word,
      category: category,
      owner: taken?.owner,
    );
  }

  void decline() {
    final current = state;
    if (current is! CategoryLearningQuestion || current.isSaving) return;
    for (final word in current.words) {
      _declined.add(_pair(current.category, word));
    }
    state = const CategoryLearningNothing();
  }

  static (String, String) _pair(FinanceCategory category, String word) =>
      (category.categoryId, categoryWordForms(word).last);
}
