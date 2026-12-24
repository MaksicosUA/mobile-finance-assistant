import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'case_folding_table.dart';

/// One character of a word in any language, as `\w` is in Python.
///
/// In Dart `\w` and `\b` know Latin letters only, even in a Unicode pattern, so
/// a pattern over what people write uses these. They need `unicode: true`.
const String wordCharacter = r'[\p{L}\p{N}_]';

/// Where a word begins.
const String wordStart = '(?<!$wordCharacter)(?=$wordCharacter)';

/// Where a word begins or ends, as `\b` is in Python.
const String wordBoundary =
    '(?:$wordStart|(?<=$wordCharacter)(?!$wordCharacter))';

/// [text] with every letter in its composed form, so that «й» typed in one sign
/// and in two is the same letter.
String toNfc(String text) => unorm.nfc(text);

/// [text] for comparing without regard to capitals, as Python's `casefold`.
///
/// Not `toLowerCase`, which leaves "ß" beside "SS" and differs in hundreds of
/// other letters.
String foldCase(String text) {
  StringBuffer? folded;
  var index = 0;
  for (final code in text.runes) {
    final length = code > 0xFFFF ? 2 : 1;
    final replacement = _folding[code];
    if (replacement != null) {
      folded ??= StringBuffer(text.substring(0, index));
      folded.write(replacement);
    } else {
      folded?.writeCharCode(code);
    }
    index += length;
  }
  return folded?.toString() ?? text;
}

final Map<int, String> _folding = _readFoldingTable();

Map<int, String> _readFoldingTable() {
  int hex(String text) => int.parse(text, radix: 16);
  final table = <int, String>{};
  final run = RegExp(r'([0-9a-f]+)([-/])([0-9a-f]+)([+-][0-9]+);');
  for (final match in run.allMatches(caseFoldingRuns)) {
    final distance = int.parse(match[4]!);
    final step = match[2] == '/' ? 2 : 1;
    for (var code = hex(match[1]!); code <= hex(match[3]!); code += step) {
      table[code] = String.fromCharCode(code + distance);
    }
  }
  final several = RegExp(r'([0-9a-f]+)=([0-9a-f,]+);');
  for (final match in several.allMatches(caseFoldingExpansions)) {
    table[hex(match[1]!)] = String.fromCharCodes(match[2]!.split(',').map(hex));
  }
  return table;
}
