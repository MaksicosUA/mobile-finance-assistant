import 'dart:io';

/// What a download has left on the phone: its beginning, and pieces of the rest
/// that came ahead of it.
///
/// The beginning is one file that only grows at its end. A piece lies beside it
/// under the same name with its place in the whole file added, so
/// `0.1.9.140.apk.part.1048576` holds what follows the first mebibyte. The
/// length of each file says how much of it has come; nothing else is written
/// down, so there is nothing to disagree with the files.

/// One piece on the phone: where it belongs and how much of it is here.
typedef DownloadPiece = ({int offset, int length, File file});

/// The file a piece at [offset] is kept in.
File pieceAt(File part, int offset) => File('${part.path}.$offset');

/// The pieces beside [part], the earliest first.
List<DownloadPiece> piecesOf(File part) {
  final folder = part.parent;
  if (!folder.existsSync()) return const [];
  final prefix = '${part.uri.pathSegments.last}.';
  final pieces = <DownloadPiece>[];
  for (final entry in folder.listSync(followLinks: false)) {
    if (entry is! File) continue;
    final name = entry.uri.pathSegments.last;
    if (!name.startsWith(prefix)) continue;
    final place = name.substring(prefix.length);
    if (!_place.hasMatch(place)) continue;
    pieces.add((
      offset: int.parse(place),
      length: entry.lengthSync(),
      file: entry,
    ));
  }
  return pieces..sort((a, b) => a.offset.compareTo(b.offset));
}

/// How much of the download is on the phone, each byte counted once.
int receivedBytes(File part) {
  var counted = 0;
  var end = _lengthOf(part);
  counted += end;
  for (final piece in piecesOf(part)) {
    final pieceEnd = piece.offset + piece.length;
    if (pieceEnd <= end) continue;
    counted += pieceEnd - (piece.offset > end ? piece.offset : end);
    end = pieceEnd;
  }
  return counted;
}

/// Adds to the beginning every piece that follows it, and removes them.
void joinPieces(File part) {
  for (final piece in piecesOf(part)) {
    if (!joinPiece(part, piece)) return;
  }
}

/// Adds [piece] to the beginning, or answers false when there is a gap between.
///
/// The piece is removed only after its bytes are in place. An app closed in
/// between leaves both, and the next call adds only what is still missing.
bool joinPiece(File part, DownloadPiece piece) {
  final have = _lengthOf(part);
  if (piece.offset > have) return false;
  if (piece.offset + piece.length > have) {
    final input = piece.file.openSync();
    try {
      input.setPositionSync(have - piece.offset);
      final output = part.openSync(mode: FileMode.writeOnlyAppend);
      try {
        while (true) {
          final bytes = input.readSync(_copiedAtOnce);
          if (bytes.isEmpty) break;
          output.writeFromSync(bytes);
        }
        output.flushSync();
      } finally {
        output.closeSync();
      }
    } finally {
      input.closeSync();
    }
  }
  piece.file.deleteSync();
  return true;
}

/// Removes the beginning and all its pieces.
///
/// A file that refuses to go is left: whatever is put together from it later is
/// checked against the published digest anyway.
void discardDownload(File part) {
  for (final file in [part, for (final piece in piecesOf(part)) piece.file]) {
    try {
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException {
      continue;
    }
  }
}

int _lengthOf(File file) => file.existsSync() ? file.lengthSync() : 0;

const int _copiedAtOnce = 256 * 1024;

final RegExp _place = RegExp(r'^(0|[1-9]\d{0,17})$');
