/// How many words are offered at once.
const int maximumSuggestedWords = 12;

/// How many words of one sentence are offered to be remembered.
const int maximumRememberedWords = 3;

List<String> categoryWordForms(String word) => throw UnimplementedError();

List<String> suggestedCategoryWords({
  required String name,
  required String language,
  Iterable<String> known = const [],
}) => throw UnimplementedError();

List<String> rememberableWords(String sentence) => throw UnimplementedError();
