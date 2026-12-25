import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'download_pieces.dart';

/// How long the line may be silent before a connection gives up on it.
///
/// Longer than for a question the app asks: a slow line that is still bringing
/// a file is worth waiting for, and nobody is kept from anything meanwhile.
const Duration downloadSilence = Duration(seconds: 60);

/// How many connections bring one file at the same time.
///
/// A line that loses packets slows every connection down by itself, so several
/// together bring several times more: 6.4 Mbit/s instead of 0.5, measured on
/// 2026-12-24 with one packet in seven lost.
const int downloadConnections = 16;

/// How much one connection takes at a time.
const int downloadPieceBytes = 1024 * 1024;

/// Brings the file at [address] to [savePath], going on from what is there.
///
/// The first connection brings the file from its beginning, the others pieces
/// of it from the end, until they meet. Everything that arrives is kept when
/// the line breaks or the app is closed, so the next call has less to do. Whether
/// the pieces make the right file is for the caller to check: here they are only
/// put in their places.
///
/// A connection that never brought anything does not try again; one that did
/// gives up after three tries in a row without a byte. What broke the line is thrown once none is left. A refusal
/// to let us in, or a phone that cannot keep the file, ends all of them at once.
///
/// Throws a [FormatException] when the server answers the first request with
/// something other than the rest that was asked for. What is on the phone is
/// removed then, because it cannot be trusted to belong to what the server has.
Future<void> downloadInParts(
  Dio dio,
  Uri address, {
  required String savePath,
  required Map<String, Object> headers,
  required void Function(int received, int total) onProgress,
  int connections = downloadConnections,
  int pieceBytes = downloadPieceBytes,
  Duration retryPause = const Duration(seconds: 2),
}) => _Download(
  dio: dio,
  address: address,
  part: File(savePath),
  headers: headers,
  onProgress: onProgress,
  connections: connections,
  pieceBytes: pieceBytes,
  retryPause: retryPause,
).run();

final class _Download {
  _Download({
    required this.dio,
    required this.address,
    required this.part,
    required this.headers,
    required this.onProgress,
    required this.connections,
    required this.pieceBytes,
    required this.retryPause,
  });

  final Dio dio;
  final Uri address;
  final File part;
  final Map<String, Object> headers;
  final void Function(int received, int total) onProgress;
  final int connections;
  final int pieceBytes;
  final Duration retryPause;

  /// Ends every connection at once.
  final CancelToken _cancel = CancelToken();

  /// The size of the whole file, or null while the server has not said it.
  int? _total;

  /// Where the beginning ends. Moved before the bytes are written, so nobody
  /// takes a piece that is being written already.
  int _front = 0;
  bool _frontTaken = false;

  /// How much of each piece is on the phone, by its place in the file. A piece
  /// is here from the moment the server has agreed to give it, and the
  /// beginning stops where the first of them starts.
  final Map<int, int> _pieces = {};

  /// The pieces some connection is asking for or bringing.
  final Set<int> _taken = {};

  /// How often a piece was asked for in vain. One that does not come is left to
  /// the beginning, so that not every connection breaks on the same place.
  final Map<int, int> _inVain = {};

  /// Whether the server gives pieces. Once it has refused one, the beginning
  /// goes on to the end of the file by itself.
  bool _givesPieces = false;

  int _working = 0;
  int _shown = 0;
  bool _stopped = false;
  Object? _error;
  StackTrace? _trace;
  Completer<void> _changed = Completer<void>();

  Future<void> run() async {
    joinPieces(part);
    _shown = receivedBytes(part);
    _front = part.existsSync() ? part.lengthSync() : 0;
    final first = await _ask(_front > 0 ? 'bytes=$_front-' : null);
    if (_saysNothingIsLeft(first)) {
      await _drop(first);
      _removePieces();
      return;
    }
    await _accept(first);

    var helpers = 0;
    if (_givesPieces) {
      _takeStock();
      final missing = _total! - _received;
      helpers = min(connections, (missing / pieceBytes).ceil()) - 1;
    }
    await Future.wait([
      _work(first),
      for (var index = 0; index < helpers; index++) _work(),
    ]);

    if (_stopped || !_isComplete) {
      Error.throwWithStackTrace(
        _error ?? const HttpException('The line ended before the file did.'),
        _trace ?? StackTrace.current,
      );
    }
    _removePieces();
  }

  bool get _isComplete => _total != null && _front >= _total!;

  /// Everything on the phone, each byte counted once.
  int get _received {
    var received = _front;
    for (final MapEntry(key: offset, value: length) in _pieces.entries) {
      received += max(0, offset + length - max(offset, _front));
    }
    return received;
  }

  int _sizeOf(int offset) => min(pieceBytes, _total! - offset);

  /// Learns from the first answer how long the file is and whether the server
  /// gives pieces of it.
  Future<void> _accept(Response<ResponseBody> first) async {
    final length = first.data!.contentLength;
    if (first.statusCode == HttpStatus.ok) {
      final ranges = first.headers.value(HttpHeaders.acceptRangesHeader);
      _givesPieces =
          _front == 0 && length > 0 && ranges?.trim().toLowerCase() == 'bytes';
      _total = length < 0 ? null : length;
      // A server that sends everything after all is taken at its word.
      if (_front > 0) await part.writeAsBytes(const []);
      _front = 0;
      return;
    }
    final range = _rangeOf(first);
    if (range == null || range.start != _front) {
      await _drop(first);
      discardDownload(part);
      throw const FormatException('Not the rest that was asked for.');
    }
    _total = range.total ?? (length < 0 ? null : _front + length);
    _givesPieces = _total != null;
  }

  /// Takes over the pieces an earlier call has left.
  void _takeStock() {
    for (final piece in piecesOf(part)) {
      final fits =
          piece.offset % pieceBytes == 0 &&
          piece.offset < _total! &&
          piece.length <= _sizeOf(piece.offset);
      if (!fits) {
        piece.file.deleteSync();
      } else if (piece.length > 0) {
        _pieces[piece.offset] = piece.length;
      }
    }
  }

  /// What is left of the pieces once the beginning is the whole file.
  void _removePieces() {
    for (final piece in piecesOf(part)) {
      piece.file.deleteSync();
    }
  }

  /// One connection: does whatever is next until there is nothing left.
  Future<void> _work([Response<ResponseBody>? first]) async {
    final me = _Connection(first);
    while (!_stopped && !_isComplete) {
      final task = me.answer != null ? _bringFront : _next();
      if (task == null) {
        // Another connection may yet break off and leave its piece behind.
        if (_working == 0) return;
        await _changed.future;
        continue;
      }
      me.brought = 0;
      var broke = false;
      _working++;
      try {
        await task(me);
      } on Object catch (error, trace) {
        broke = true;
        _note(error, trace);
      } finally {
        _working--;
        final changed = _changed;
        _changed = Completer<void>();
        changed.complete();
      }
      me.everBrought = me.everBrought || me.brought > 0;
      me.emptyTries = broke && me.brought == 0 ? me.emptyTries + 1 : 0;
      if (!broke) continue;
      if (me.emptyTries == (me.everBrought ? _emptyTriesAllowed : 1)) return;
      await Future.any([Future<void>.delayed(retryPause), _cancel.whenCancel]);
    }
  }

  /// What a free connection does: the beginning first, then the last piece
  /// nobody is bringing.
  Future<void> Function(_Connection me)? _next() {
    if (!_frontTaken) {
      final there = _pieces[_front];
      if (!_givesPieces) return _bringFront;
      if (!_taken.contains(_front)) {
        if (there == null) return _bringFront;
        if (there == _sizeOf(_front)) return _joinNext;
      }
    }
    if (!_givesPieces) return null;
    final last = (_total! - 1) ~/ pieceBytes * pieceBytes;
    for (var offset = last; offset >= _front; offset -= pieceBytes) {
      if (offset == _front && _frontTaken) return null;
      if (_taken.contains(offset)) continue;
      if ((_inVain[offset] ?? 0) >= _vainTriesAllowed) continue;
      if ((_pieces[offset] ?? 0) == _sizeOf(offset)) continue;
      return (me) => _bringPiece(me, offset);
    }
    return null;
  }

  /// Where the beginning has to stop: at the first piece that is here or on
  /// its way, or at the end of the file.
  int? get _frontLimit => _givesPieces
      ? _pieces.keys
            .where((offset) => offset >= _front)
            .fold<int>(_total!, (first, offset) => min(first, offset))
      : _total;

  Future<void> _bringFront(_Connection me) async {
    _frontTaken = true;
    try {
      var skipped = 0;
      final given = me.answer;
      me.answer = null;
      final Response<ResponseBody> answer;
      if (given != null) {
        answer = given;
      } else {
        final limit = _frontLimit;
        answer = await _ask(
          'bytes=$_front-${limit == _total ? '' : limit! - 1}',
        );
        if (answer.statusCode == HttpStatus.ok) {
          // The whole file again: what is here already is passed over.
          skipped = _front;
        } else if (_rangeOf(answer)?.start != _front) {
          await _drop(answer);
          throw const FormatException('Not the rest that was asked for.');
        }
      }
      final output = await part.open(mode: FileMode.writeOnlyAppend);
      try {
        await for (final chunk in answer.data!.stream) {
          var bytes = chunk;
          if (skipped > 0) {
            final passed = min(skipped, bytes.length);
            skipped -= passed;
            bytes = Uint8List.sublistView(bytes, passed);
            if (bytes.isEmpty) continue;
          }
          final limit = _frontLimit;
          if (limit != null && bytes.length > limit - _front) {
            bytes = Uint8List.sublistView(bytes, 0, limit - _front);
          }
          _front += bytes.length;
          await output.writeFrom(bytes);
          me.brought += bytes.length;
          _show();
          if (_front == limit && limit != _total) return;
        }
      } finally {
        await output.close();
      }
      if (me.brought == 0) throw const HttpException('Nothing came.');
      _total ??= _front;
    } finally {
      _frontTaken = false;
    }
  }

  Future<void> _bringPiece(_Connection me, int offset) async {
    _taken.add(offset);
    try {
      final size = _sizeOf(offset);
      var have = _pieces[offset] ?? 0;
      final answer = await _ask('bytes=${offset + have}-${offset + size - 1}');
      final range = _rangeOf(answer);
      if (range == null ||
          range.start != offset + have ||
          (range.total ?? _total) != _total) {
        await _drop(answer);
        _givesPieces = false;
        throw const FormatException('Not the piece that was asked for.');
      }
      if (_front > offset) {
        // The beginning was here first.
        await _drop(answer);
        return;
      }
      _pieces[offset] = have;
      final output = await pieceAt(
        part,
        offset,
      ).open(mode: FileMode.writeOnlyAppend);
      try {
        await for (final chunk in answer.data!.stream) {
          final bytes = chunk.length > size - have
              ? Uint8List.sublistView(chunk, 0, size - have)
              : chunk;
          await output.writeFrom(bytes);
          have += bytes.length;
          _pieces[offset] = have;
          me.brought += bytes.length;
          _show();
        }
      } finally {
        await output.close();
      }
      if (me.brought == 0) throw const HttpException('Nothing came.');
    } finally {
      _taken.remove(offset);
      if (me.brought == 0) {
        _inVain[offset] = (_inVain[offset] ?? 0) + 1;
      }
      if (_pieces[offset] == 0) _pieces.remove(offset);
    }
  }

  /// Adds the piece that follows the beginning to it.
  Future<void> _joinNext(_Connection me) async {
    _frontTaken = true;
    try {
      final offset = _front;
      final length = _pieces[offset]!;
      joinPiece(part, (
        offset: offset,
        length: length,
        file: pieceAt(part, offset),
      ));
      _pieces.remove(offset);
      _front += length;
      // One at a time, so the screen keeps moving in between.
      await Future<void>.delayed(Duration.zero);
    } finally {
      _frontTaken = false;
    }
  }

  void _show() {
    final received = _received;
    if (received <= _shown) return;
    _shown = received;
    onProgress(received, _total ?? received);
  }

  /// Keeps what will be said if the file does not get whole, and ends all
  /// connections when none of them could do any better.
  void _note(Object error, StackTrace trace) {
    if (_stopped) return;
    final status = error is DioException ? error.response?.statusCode : null;
    final broken =
        error is DioException ||
        error is FormatException ||
        error is IOException && error is! FileSystemException;
    if (!broken ||
        status == HttpStatus.unauthorized ||
        status == HttpStatus.forbidden) {
      _stopped = true;
      _cancel.cancel();
    } else if (_error != null && error is FormatException) {
      return;
    }
    _error = error;
    _trace = trace;
  }

  Future<Response<ResponseBody>> _ask(String? range) =>
      dio.getUri<ResponseBody>(
        address,
        cancelToken: _cancel,
        options: Options(
          responseType: ResponseType.stream,
          receiveTimeout: downloadSilence,
          followRedirects: false,
          maxRedirects: 0,
          validateStatus: _accepted.contains,
          headers: <String, Object>{
            ...headers,
            // Bytes are counted here, so they have to be the file's own.
            HttpHeaders.acceptEncodingHeader: 'identity',
            HttpHeaders.rangeHeader: ?range,
          },
        ),
      );

  /// Whether the server refused a rest because the beginning is all there is.
  bool _saysNothingIsLeft(Response<ResponseBody> answer) =>
      _front > 0 &&
      answer.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
      RegExp(r'\*/(\d+)$')
              .firstMatch(
                answer.headers.value(HttpHeaders.contentRangeHeader) ?? '',
              )
              ?.group(1) ==
          '$_front';

  static Future<void> _drop(Response<ResponseBody> answer) =>
      answer.data!.stream.listen(null).cancel();
}

/// What one connection holds between two tasks.
final class _Connection {
  _Connection(this.answer);

  /// The answer to the very first request, until somebody reads it.
  Response<ResponseBody>? answer;

  /// How much the task at hand has brought.
  int brought = 0;

  /// Whether it has ever brought anything, and how often in a row it did not.
  bool everBrought = false;
  int emptyTries = 0;
}

const int _emptyTriesAllowed = 3;

const int _vainTriesAllowed = 2;

const Set<int?> _accepted = {
  HttpStatus.ok,
  HttpStatus.partialContent,
  HttpStatus.requestedRangeNotSatisfiable,
};

/// Which bytes the server sent: 10 of 30 in `bytes 10-29/30`, or null when it
/// did not send a part or does not say which.
({int start, int? total})? _rangeOf(Response<ResponseBody> answer) {
  if (answer.statusCode != HttpStatus.partialContent) return null;
  final match = RegExp(r'^bytes (\d+)-\d+/(\d+|\*)$').firstMatch(
    answer.headers.value(HttpHeaders.contentRangeHeader)?.trim() ?? '',
  );
  final start = int.tryParse(match?.group(1) ?? '');
  if (start == null) return null;
  return (start: start, total: int.tryParse(match!.group(2)!));
}
