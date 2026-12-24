import 'package:flutter/foundation.dart';

import '../data/finance_entry_repository.dart';
import '../domain/finance_entry_models.dart';
import '../domain/finance_entry_result.dart';

/// A word that already leads to another category, and to which one.
typedef TakenCategoryWord = ({String word, String owner});

@immutable
final class CategoryWordsOutcome {
  const CategoryWordsOutcome({
    required this.keywords,
    this.saved = const [],
    this.taken = const [],
    this.withoutRoom = const [],
    this.failure,
  });

  /// Everything that leads to the category now.
  final List<String> keywords;
  final List<String> saved;
  final List<TakenCategoryWord> taken;
  final List<String> withoutRoom;
  final FinanceEntryFailure? failure;

  /// Whether the person has something to be told.
  bool get isIncomplete =>
      failure != null || taken.isNotEmpty || withoutRoom.isNotEmpty;
}

/// Adds [words] to what already leads to a category (ADR 0038).
///
/// The write replaces the whole set, so the set is read first: writing blind
/// would erase the words that are there. A word leads to one category per
/// direction, and one that is taken makes the server refuse the whole write
/// and name it. It is left where it is and the rest is sent again, which ends
/// because every refusal takes a word out.
Future<CategoryWordsOutcome> addCategoryWords(
  FinanceEntryRepositoryClient repository, {
  required String categoryId,
  required List<String> words,
}) async {
  var current = const <String>[];
  final taken = <TakenCategoryWord>[];
  try {
    switch (await repository.listCategoryKeywords(categoryId)) {
      case FinanceEntryFailureResult(:final failure):
        return CategoryWordsOutcome(keywords: current, failure: failure);
      case FinanceEntrySuccess(:final value):
        current = value.keywords;
    }
    final waiting = [
      for (final word in words.toSet())
        if (!current.contains(word)) word,
    ];
    while (waiting.isNotEmpty) {
      final sent = waiting
          .take(maximumCategoryKeywords - current.length)
          .toList(growable: false);
      if (sent.isEmpty) break;
      final result = await repository.replaceCategoryKeywords(
        categoryId,
        [...current, ...sent]..sort(),
      );
      switch (result) {
        case FinanceEntrySuccess(:final value):
          return CategoryWordsOutcome(
            keywords: value.keywords,
            saved: sent,
            taken: taken,
            withoutRoom: waiting.sublist(sent.length),
          );
        case FinanceEntryFailureResult(:final failure):
          final word = failure.takenWord;
          final owner = failure.takenBy;
          if (failure.code != FinanceEntryErrorCode.categoryKeywordTaken ||
              word == null ||
              owner == null ||
              !waiting.remove(word)) {
            return CategoryWordsOutcome(
              keywords: current,
              taken: taken,
              failure: failure,
            );
          }
          taken.add((word: word, owner: owner));
      }
    }
    return CategoryWordsOutcome(
      keywords: current,
      taken: taken,
      withoutRoom: waiting,
    );
  } on Object {
    return CategoryWordsOutcome(
      keywords: current,
      taken: taken,
      failure: FinanceEntryFailure(
        kind: FinanceEntryFailureKind.unknown,
        requestId: 'req_local_category_words',
      ),
    );
  }
}
