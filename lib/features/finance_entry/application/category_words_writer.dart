import 'package:flutter/foundation.dart';

import '../data/finance_entry_repository.dart';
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
}

Future<CategoryWordsOutcome> addCategoryWords(
  FinanceEntryRepositoryClient repository, {
  required String categoryId,
  required List<String> words,
}) => throw UnimplementedError();
