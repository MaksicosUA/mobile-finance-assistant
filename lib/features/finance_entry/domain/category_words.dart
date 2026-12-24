import 'category_stop_words.dart';
import 'category_topics.dart';
import 'finance_entry_models.dart';

/// How many words are offered at once.
const int maximumSuggestedWords = 12;

/// How many words of one sentence are offered to be remembered.
const int maximumRememberedWords = 3;

/// The shortest a word may be cut to. Three letters start too many others.
const int _shortestStem = 4;

/// Endings a Russian or Ukrainian word changes by, longest first.
const List<String> _endings = [
  'ами', 'ями', 'ого', 'его', 'ому', 'ему', 'ыми', 'ими', //
  'ой', 'ей', 'ый', 'ий', 'ая', 'яя', 'ое', 'ее', 'ов', 'ев', 'ам', 'ям',
  'ах', 'ях', 'ом', 'ем', 'ую', 'юю', 'ою', 'ею', //
  'ы', 'и', 'а', 'я', 'о', 'е', 'у', 'ю', 'ь', 'й', 'і', 'ї', 'є',
];

final RegExp _word = RegExp(r"[\p{L}\p{N}'’ʼ`]+", unicode: true);
final RegExp _apostrophes = RegExp("['’ʼ`]");
final RegExp _cyrillic = RegExp('[а-яёіїєґ]');
final RegExp _digit = RegExp(r'\p{N}', unicode: true);

const List<String> _germanUnits = [
  'ein', 'zwei', 'drei', 'vier', 'fünf', 'sechs', 'sieben', 'acht', //
  'neun',
];
final RegExp _germanNumber = RegExp(
  '^(?:(?:${_germanUnits.join('|')})und\\p{L}+(?:zig|ssig|ßig)'
  '|(?:${_germanUnits.join('|')})?(?:hundert|tausend)\\p{L}*)\$',
  unicode: true,
);
final RegExp _germanOrdinal = RegExp(
  r'^(?:erst|zweit|dritt|viert|fünft|sechst|siebt|acht|neunt|zehnt|elft'
  r'|zwölft|(?:drei|vier|fünf|sech|sieb|acht|neun)zehnt'
  r'|\p{L}*zwanzigst|\p{L}*drei(?:ss|ß)igst)(?:en|er)$',
  unicode: true,
);

/// The words of [text] the way the parser compares them: lower case, with the
/// apostrophe that Ukrainian writes inside a word removed.
Iterable<String> _wordsOf(String text) => _word
    .allMatches(text.toLowerCase())
    .map((match) => match[0]!.replaceAll(_apostrophes, ''))
    .where((word) => word.isNotEmpty);

String _withoutYo(String word) => word.replaceAll('ё', 'е');

bool _startsNumber(String word) {
  final plain = _withoutYo(word);
  return _germanNumber.hasMatch(plain) ||
      numeralWords.any((numeral) => numeral.startsWith(plain));
}

/// What to keep so that [word] is found again in its other forms.
///
/// Cut to its unchanging start, because the parser matches a word from its
/// start. A cut that would begin a number is not made: «семья» would become
/// «семь» and file «семьдесят евро» under family. The parser tells «ё» from
/// «е» while people write either, so such a word is kept both ways. Empty when
/// nothing can be kept.
List<String> categoryWordForms(String word) {
  final String whole;
  try {
    whole = validatedCategoryKeyword(word.trim().replaceAll(_apostrophes, ''));
  } on FormatException {
    return const [];
  }
  if (_digit.hasMatch(whole) || _startsNumber(whole)) return const [];
  final cut = _withoutEnding(whole);
  final kept = _startsNumber(cut) ? whole : cut;
  final plain = _withoutYo(kept);
  return [kept, if (plain != kept) plain];
}

String _withoutEnding(String word) {
  if (!_cyrillic.hasMatch(word)) return word;
  for (final ending in _endings) {
    if (word.endsWith(ending) && word.length - ending.length >= _shortestStem) {
      return word.substring(0, word.length - ending.length);
    }
  }
  return word;
}

/// Words to offer for a category called [name], on a phone in [language].
///
/// A name about a known subject brings that subject's words, in the phone's
/// language when the name is known in it, and otherwise in the name's own
/// language and the phone's. Any other name is offered itself. [known] are the
/// words the category has: one that a shorter known word already finds would
/// add nothing.
List<String> suggestedCategoryWords({
  required String name,
  required String language,
  Iterable<String> known = const [],
}) {
  final spoken = [
    for (final word in _wordsOf(name))
      if (!vagueNames.contains(word) && !smallWords.contains(_withoutYo(word)))
        word,
  ];
  var about = [
    for (final topic in categoryTopics)
      if (_languagesNaming(topic, spoken) case final named
          when named.isNotEmpty)
        (topic: topic, named: named),
  ];
  // "Rente" is a pension on a German phone, whatever "rent" is in English.
  if (about.any((it) => it.named.contains(language))) {
    about = about.where((it) => it.named.contains(language)).toList();
  }
  final byTopic = [
    for (final (:topic, :named) in about)
      _wordsOfTopic(topic, named: named, language: language),
  ];
  final offered = byTopic.isEmpty
      ? [for (final word in spoken) ...categoryWordForms(word)]
      : _inTurn(byTopic);
  return offered
      .toSet()
      .where((word) => !known.any(word.startsWith))
      .take(maximumSuggestedWords)
      .toList(growable: false);
}

List<String> _languagesNaming(CategoryTopic topic, List<String> spoken) => [
  for (final MapEntry(key: language, value: names) in topic.names.entries)
    if (names.any((name) => spoken.any((word) => _isCalled(word, name))))
      language,
];

bool _isCalled(String word, String name) =>
    name.length <= 3 ? word == name : word.startsWith(name);

List<String> _wordsOfTopic(
  CategoryTopic topic, {
  required List<String> named,
  required String language,
}) => [
  if (!named.contains(language))
    for (final other in named) ...?topic.words[other],
  ...?topic.words[language],
  ...topic.common,
];

/// One from each in turn, so a limit does not leave the last list out.
List<String> _inTurn(List<List<String>> lists) => [
  for (var place = 0; lists.any((list) => place < list.length); place += 1)
    for (final list in lists)
      if (place < list.length) list[place],
];

/// The words of [sentence] that may say what it was about, as they were
/// written, in the order they were said.
List<String> rememberableWords(String sentence) {
  final seen = <String>{};
  return [
    for (final word in _wordsOf(sentence))
      if (!_saysNothing(word))
        if (categoryWordForms(word) case [
          final kept,
          ...,
        ] when seen.add(_withoutYo(kept)))
          word,
  ].take(maximumRememberedWords).toList(growable: false);
}

bool _saysNothing(String word) {
  final plain = _withoutYo(word);
  return numeralWords.contains(plain) ||
      currencyNames.contains(plain) ||
      dateWords.contains(plain) ||
      smallWords.contains(plain) ||
      _germanOrdinal.hasMatch(plain) ||
      // The parser matches these from a word start too, so «purchas» is
      // "purchased". Two letters more is an ending, not another word.
      directionWords.any(
        (verb) => plain.startsWith(verb) && plain.length - verb.length <= 2,
      );
}

/// Whether [sentence] has a word that one of [keywords] finds.
bool sentenceReaches(String sentence, Iterable<String> keywords) =>
    _wordsOf(sentence).any((word) => keywords.any(word.startsWith));
