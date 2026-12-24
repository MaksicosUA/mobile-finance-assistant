import 'package:flutter/foundation.dart';

/// One subject a category can be about, and the words people use for it.
@immutable
final class CategoryTopic {
  const CategoryTopic({
    required this.id,
    required this.names,
    required this.words,
    this.common = const [],
  });

  final String id;

  /// How a category about this is called, by language.
  final Map<String, List<String>> names;

  /// What a sentence about it says, by language.
  final Map<String, List<String>> words;

  /// Words that are the same in every language.
  final List<String> common;
}

const List<CategoryTopic> categoryTopics = [];
