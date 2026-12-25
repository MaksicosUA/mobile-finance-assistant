import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/parallel_download.dart';

const Timeout limit = Timeout(Duration(seconds: 20));
const String partName = '0.1.9.140.apk.part';
const int piece = 1000;

const Map<String, Object> sentHeaders = <String, Object>{
  'Authorization': 'Bearer test-key',
  'X-Test': 'yes',
};

typedef Answer = Future<void> Function(FileServer server, Ask ask);

/// One request as the server saw it.
class Ask {
  Ask({
    required this.range,
    required this.authorization,
    required this.extra,
    required this.socket,
  }) {
    final match = RegExp(
      r'^bytes=(\d+)-(\d*)$',
    ).firstMatch(range ?? 'bytes=0-');
    from = int.parse(match!.group(1)!);
    to = int.tryParse(match.group(2)!);
  }

  final String? range;
  final String? authorization;
  final String? extra;
  final Socket socket;
  late final int from;

  /// Null for the first connection, which asks for everything to the end.
  late final int? to;

  /// The server no longer counts this connection as open.
  bool over = false;

  /// The server has said all it wanted to say.
  bool answered = false;

  final Completer<void> _gone = Completer<void>();

  /// Completes when the client has closed the connection.
  Future<void> get gone => _gone.future;

  bool get isPiece => to != null;

  void leave() {
    if (!_gone.isCompleted) _gone.complete();
  }
}

/// A real HttpServer whose answers are written by hand, so that a test can
/// hold them, break them and count the connections open at the same time.
class FileServer {
  FileServer._(this._server, this.content, this._answer) {
    _server.listen((HttpRequest request) => unawaited(_handle(request)));
  }

  static Future<FileServer> start(Uint8List content, Answer answer) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return FileServer._(server, content, answer);
  }

  final HttpServer _server;
  final Uint8List content;
  final Answer _answer;
  final List<Ask> asks = <Ask>[];
  final List<(bool Function(), Completer<void>)> _waiting =
      <(bool Function(), Completer<void>)>[];
  int active = 0;
  int maxActive = 0;

  Uri get address => Uri.parse('http://127.0.0.1:${_server.port}/file');

  Iterable<Ask> get pieceAsks => asks.where((Ask ask) => ask.isPiece);

  Future<void> close() async {
    for (final ask in asks) {
      ask.socket.destroy();
    }
    await _server.close(force: true);
  }

  Future<void> until(bool Function() ready) {
    if (ready()) return Future<void>.value();
    final completer = Completer<void>();
    _waiting.add((ready, completer));
    return completer.future.timeout(const Duration(seconds: 5));
  }

  Future<void> untilAsked(String range) =>
      until(() => asks.any((Ask ask) => ask.range == range));

  /// The right answer: [first] bytes at once, the rest after [gate].
  Future<void> serve(
    Ask ask, {
    int first = 0,
    Future<void>? gate,
    bool ranges = true,
  }) async {
    if (ask.from >= content.length) return refuse(ask, 416);
    final last = min(ask.to ?? content.length - 1, content.length - 1);
    final body = content.sublist(ask.from, last + 1);
    final now = min(first, body.length);
    _head(
      ask,
      status: ask.range == null ? 200 : 206,
      length: body.length,
      place: ask.range == null
          ? null
          : 'bytes ${ask.from}-$last/${content.length}',
      ranges: ranges,
    );
    await _send(ask, body.sublist(0, now));
    if (gate != null) await Future.any<void>(<Future<void>>[gate, ask.gone]);
    await _finish(ask, body.sublist(now));
  }

  /// Any answer at all, right or wrong.
  Future<void> reply(
    Ask ask, {
    required int status,
    required List<int> body,
    String? place,
    bool ranges = true,
  }) async {
    _head(
      ask,
      status: status,
      length: body.length,
      place: place,
      ranges: ranges,
    );
    await _finish(ask, body);
  }

  Future<void> refuse(Ask ask, int status) =>
      reply(ask, status: status, body: '{}'.codeUnits);

  /// Promises everything, gives [count] bytes and breaks the connection.
  Future<void> breakAfter(Ask ask, int count) async {
    final last = min(ask.to ?? content.length - 1, content.length - 1);
    _head(
      ask,
      status: ask.range == null ? 200 : 206,
      length: last + 1 - ask.from,
      place: ask.range == null
          ? null
          : 'bytes ${ask.from}-$last/${content.length}',
    );
    await _send(ask, content.sublist(ask.from, ask.from + count));
    await pause(50);
    drop(ask);
  }

  /// Breaks the connection without a single byte.
  void drop(Ask ask) {
    _left(ask);
    ask.socket.destroy();
  }

  Future<void> _handle(HttpRequest request) async {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final authorization = request.headers.value(
      HttpHeaders.authorizationHeader,
    );
    final extra = request.headers.value('x-test');
    final socket = await request.response.detachSocket(writeHeaders: false);
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    final ask = Ask(
      range: range,
      authorization: authorization,
      extra: extra,
      socket: socket,
    );
    void left() {
      ask.leave();
      _left(ask);
    }

    socket.listen(
      (_) {},
      onDone: left,
      onError: (Object _) => left(),
      cancelOnError: true,
    );
    asks.add(ask);
    active++;
    maxActive = max(maxActive, active);
    _wake();
    try {
      await _answer(this, ask);
    } catch (_) {
      // The client left in the middle of the answer.
      drop(ask);
    } finally {
      ask.answered = true;
      _wake();
    }
  }

  void _left(Ask ask) {
    if (ask.over) return;
    ask.over = true;
    active--;
    _wake();
  }

  void _wake() {
    for (final waiting in List.of(_waiting)) {
      if (waiting.$1()) {
        _waiting.remove(waiting);
        waiting.$2.complete();
      }
    }
  }

  void _head(
    Ask ask, {
    required int status,
    required int length,
    String? place,
    bool ranges = true,
  }) {
    final lines = <String>[
      'HTTP/1.1 $status Status',
      'Content-Type: application/octet-stream',
      'Content-Length: $length',
      if (ranges) 'Accept-Ranges: bytes',
      if (place != null) 'Content-Range: $place',
      'Connection: close',
    ];
    ask.socket.add('${lines.join('\r\n')}\r\n\r\n'.codeUnits);
  }

  Future<void> _send(Ask ask, List<int> bytes) async {
    if (bytes.isNotEmpty) ask.socket.add(bytes);
    await Future.any<void>(<Future<void>>[ask.socket.flush(), ask.gone]);
  }

  /// The connection stops counting just before its last byte, so the client
  /// cannot open the next one while this one is still counted.
  Future<void> _finish(Ask ask, List<int> bytes) async {
    if (bytes.isEmpty) {
      _left(ask);
    } else {
      await _send(ask, bytes.sublist(0, bytes.length - 1));
      _left(ask);
      await _send(ask, bytes.sublist(bytes.length - 1));
    }
    await Future.any<void>(<Future<void>>[ask.socket.close(), ask.gone]);
  }
}

/// Only for showing that something does NOT happen, or for a dying socket.
Future<void> pause(int milliseconds) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

Uint8List someBytes(int length) {
  final random = Random(7);
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

bool same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String nameOf(FileSystemEntity entity) =>
    entity.uri.pathSegments.lastWhere((String segment) => segment.isNotEmpty);

int placeOf(File file) {
  final name = nameOf(file);
  return name == partName ? 0 : int.parse(name.substring(partName.length + 1));
}

/// Every byte on the disk is the right byte for its place.
void expectTrueBytes(Directory folder, Uint8List content) {
  for (final file in folder.listSync().whereType<File>()) {
    final bytes = file.readAsBytesSync();
    final from = placeOf(file);
    expect(
      from + bytes.length,
      lessThanOrEqualTo(content.length),
      reason: '${nameOf(file)} is too long',
    );
    expect(
      same(bytes, content.sublist(from, from + bytes.length)),
      isTrue,
      reason: '${nameOf(file)} holds wrong bytes',
    );
  }
}

/// How many different bytes of the file are on the disk.
int covered(Directory folder, int size) {
  final present = List<bool>.filled(size, false);
  for (final file in folder.listSync().whereType<File>()) {
    final from = placeOf(file);
    final end = min(size, from + file.lengthSync());
    for (var i = from; i < end; i++) {
      present[i] = true;
    }
  }
  return present.where((bool there) => there).length;
}

void expectWhole(Directory folder, Uint8List content) {
  expect(
    folder.listSync().map(nameOf).toList(),
    <String>[partName],
    reason: 'only the finished file may be left',
  );
  final bytes = File('${folder.path}/$partName').readAsBytesSync();
  expect(bytes.length, content.length);
  expect(same(bytes, content), isTrue, reason: 'the content differs');
}

/// Pieces end on the grid, whether asked whole or from the middle.
void expectPiecesOnGrid(FileServer server, int pieceBytes) {
  for (final ask in server.pieceAsks) {
    final end = min(
      (ask.from ~/ pieceBytes + 1) * pieceBytes,
      server.content.length,
    );
    expect(ask.to, end - 1, reason: 'wrong range ${ask.range}');
  }
}

void expectNotAsked(FileServer server, int from, int end) {
  for (final ask in server.pieceAsks) {
    expect(
      ask.to! < from || ask.from >= end,
      isTrue,
      reason: '${ask.range} asks for bytes that were already here',
    );
  }
}

final Matcher aBreak = throwsA(anyOf(isA<DioException>(), isA<IOException>()));

void main() {
  late HttpOverrides? oldOverrides;
  late Directory folder;
  late Dio dio;
  late List<FileServer> servers;

  setUpAll(() {
    oldOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() => HttpOverrides.global = oldOverrides);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('parallel_download_test');
    dio = Dio();
    servers = <FileServer>[];
  });
  tearDown(() async {
    dio.close(force: true);
    for (final server in servers) {
      await server.close();
    }
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  Future<FileServer> startServer(Uint8List content, Answer answer) async {
    final server = await FileServer.start(content, answer);
    servers.add(server);
    return server;
  }

  Future<void> download(
    FileServer server, {
    Directory? into,
    int connections = 4,
    int pieceBytes = piece,
    void Function(int received, int total)? onProgress,
  }) => downloadInParts(
    dio,
    server.address,
    savePath: '${(into ?? folder).path}/$partName',
    headers: sentHeaders,
    onProgress: onProgress ?? (int received, int total) {},
    connections: connections,
    pieceBytes: pieceBytes,
    retryPause: Duration.zero,
  );

  void put(Uint8List content, int from, int end, {Directory? into}) {
    final suffix = from == 0 ? '' : '.$from';
    File(
      '${(into ?? folder).path}/$partName$suffix',
    ).writeAsBytesSync(content.sublist(from, end));
  }

  test(
    'M-01 the start and the last pieces are asked for at the same time',
    () async {
      final content = someBytes(10 * piece);
      final gate = Completer<void>();
      final server = await startServer(
        content,
        (server, ask) => server.serve(ask, gate: gate.future),
      );
      final done = download(server);

      await server.until(() => server.active == 4);
      await pause(100); // a fifth connection would show up here
      expect(server.maxActive, 4);
      expect(server.asks.map((Ask ask) => ask.range).toSet(), <String?>{
        null,
        'bytes=9000-9999',
        'bytes=8000-8999',
        'bytes=7000-7999',
      });

      gate.complete();
      await done;
      expect(server.maxActive, 4);
      expectPiecesOnGrid(server, piece);
      expectWhole(folder, content);
    },
    timeout: limit,
  );

  test(
    'M-02 without a setting there are sixteen connections and no more',
    () async {
      expect(downloadConnections, 16);
      expect(downloadPieceBytes, 1024 * 1024);
      final content = someBytes(4000);
      final gate = Completer<void>();
      final server = await startServer(
        content,
        (server, ask) => server.serve(ask, gate: gate.future),
      );
      final done = downloadInParts(
        dio,
        server.address,
        savePath: '${folder.path}/$partName',
        headers: sentHeaders,
        onProgress: (int received, int total) {},
        pieceBytes: 100,
        retryPause: Duration.zero,
      );

      await server.until(() => server.active == 16);
      await pause(100); // a seventeenth would show up here
      gate.complete();
      await done;
      expect(server.maxActive, 16);
      expectWhole(folder, content);
    },
    timeout: limit,
  );

  test(
    'M-03 going on from the middle keeps the grid and sends every header',
    () async {
      final content = someBytes(9 * piece + 321);
      put(content, 0, 1500);
      final gate = Completer<void>();
      final server = await startServer(
        content,
        (server, ask) =>
            server.serve(ask, gate: ask.isPiece ? null : gate.future),
      );
      final done = download(server);
      await server.untilAsked('bytes=9000-9320');
      gate.complete();
      await done;

      final starts = server.asks.where((Ask ask) => !ask.isPiece);
      expect(starts.first.range, 'bytes=1500-');
      expectPiecesOnGrid(server, piece);
      for (final ask in server.asks) {
        expect(ask.authorization, 'Bearer test-key');
        expect(ask.extra, 'yes');
      }
      expectWhole(folder, content);
    },
    timeout: limit,
  );

  for (final (name, size, have) in <(String, int, int)>[
    ('M-04a a file of exactly one piece', piece, 0),
    ('M-04b a rest of exactly one piece', 10 * piece, 9 * piece),
    ('M-04c a rest shorter than a piece', 10 * piece, 9 * piece + 500),
    (
      'M-04d a rest of one piece across the grid',
      9 * piece + 500,
      8 * piece + 500,
    ),
  ]) {
    test('$name needs one connection', () async {
      final content = someBytes(size);
      if (have > 0) put(content, 0, have);
      final server = await startServer(
        content,
        (server, ask) => server.serve(ask, gate: pause(100)),
      );
      await download(server);
      expect(server.asks, hasLength(1));
      expect(server.asks.single.range, have == 0 ? null : 'bytes=$have-');
      expectWhole(folder, content);
    }, timeout: limit);
  }

  test('M-04e one byte more than a piece needs a second connection', () async {
    final content = someBytes(piece + 1);
    final gate = Completer<void>();
    final server = await startServer(
      content,
      (server, ask) => server.serve(ask, gate: gate.future),
    );
    final done = download(server);
    await server.untilAsked('bytes=1000-1000');
    gate.complete();
    await done;
    expectWhole(folder, content);
  }, timeout: limit);

  // 0 is the first connection, 1 to 9 are the pieces.
  for (final (name, order) in <(String, List<int>)>[
    ('M-05a pieces from the end', <int>[9, 8, 7, 6, 5, 4, 3, 2, 1, 0]),
    ('M-05b pieces from the beginning', <int>[1, 2, 3, 4, 5, 6, 7, 8, 9, 0]),
    ('M-05c pieces at random', <int>[4, 9, 1, 6, 0, 3, 8, 2, 7, 5]),
    (
      'M-05d the first connection before all',
      <int>[0, 5, 2, 9, 1, 7, 3, 8, 4, 6],
    ),
  ]) {
    test('$name make the same file', () async {
      final content = someBytes(10 * piece);
      final gates = List<Completer<void>>.generate(
        10,
        (_) => Completer<void>(),
      );
      int indexOf(Ask ask) => ask.isPiece ? ask.from ~/ piece : 0;
      final server = await startServer(
        content,
        (server, ask) => server.serve(ask, gate: gates[indexOf(ask)].future),
      );
      final done = download(server, connections: 10);
      await server.until(() => server.active == 10);
      for (final index in order) {
        gates[index].complete();
        await server.until(
          () => server.asks
              .where((Ask ask) => indexOf(ask) == index)
              .every((Ask ask) => ask.answered),
        );
      }
      await done;
      expectWhole(folder, content);
    }, timeout: limit);
  }

  test('M-06a sizes around the edges of a piece', () async {
    for (final size in <int>[
      1,
      piece - 1,
      piece,
      piece + 1,
      3 * piece - 1,
      3 * piece,
      3 * piece + 1,
    ]) {
      final own = Directory('${folder.path}/$size')..createSync();
      final content = someBytes(size);
      final server = await startServer(
        content,
        (server, ask) => server.serve(ask),
      );
      await download(server, into: own);
      expectWhole(own, content);
      expectPiecesOnGrid(server, piece);
    }
  }, timeout: limit);

  test('M-06b pieces of the real size', () async {
    const mebibyte = 1024 * 1024;
    final content = someBytes(3 * mebibyte + 1);
    final gate = Completer<void>();
    final server = await startServer(
      content,
      (server, ask) =>
          server.serve(ask, gate: ask.isPiece ? null : gate.future),
    );
    final done = downloadInParts(
      dio,
      server.address,
      savePath: '${folder.path}/$partName',
      headers: sentHeaders,
      onProgress: (int received, int total) {},
      retryPause: Duration.zero,
    );
    await server.untilAsked('bytes=3145728-3145728');
    await server.untilAsked('bytes=2097152-3145727');
    gate.complete();
    await done;
    expectPiecesOnGrid(server, mebibyte);
    expectWhole(folder, content);
  }, timeout: limit);

  test('M-07a a broken piece goes on from its last byte', () async {
    final content = someBytes(10 * piece);
    final gate = Completer<void>();
    final server = await startServer(content, (server, ask) async {
      if (!ask.isPiece) return server.serve(ask, gate: gate.future);
      if (ask.range == 'bytes=9000-9999') return server.breakAfter(ask, 400);
      return server.serve(ask);
    });
    final done = download(server);
    await server.untilAsked('bytes=9400-9999');
    gate.complete();
    await done;
    expect(
      server.asks.where((Ask ask) => ask.range == 'bytes=9000-9999'),
      hasLength(1),
    );
    expectWhole(folder, content);
  }, timeout: limit);

  test('M-07b a piece broken twice goes on twice', () async {
    final content = someBytes(10 * piece);
    final gate = Completer<void>();
    final server = await startServer(content, (server, ask) async {
      if (!ask.isPiece) return server.serve(ask, gate: gate.future);
      if (ask.range == 'bytes=9000-9999') return server.breakAfter(ask, 1);
      if (ask.range == 'bytes=9001-9999') return server.breakAfter(ask, 998);
      return server.serve(ask);
    });
    final done = download(server);
    await server.untilAsked('bytes=9999-9999');
    gate.complete();
    await done;
    expectWhole(folder, content);
  }, timeout: limit);

  test('M-08 a connection that brought nothing does not try again', () async {
    final content = someBytes(10 * piece);
    final gate = Completer<void>();
    final server = await startServer(content, (server, ask) async {
      if (!ask.isPiece) return server.serve(ask, gate: gate.future);
      if (ask.from >= 9 * piece) return server.drop(ask);
      return server.serve(ask);
    });
    final done = download(server);
    await server.untilAsked('bytes=9000-9999');
    await pause(200); // endless repeats would show up here
    // Another connection may take the piece over, but each only once.
    expect(
      server.pieceAsks.where((Ask ask) => ask.from >= 9 * piece).length,
      lessThanOrEqualTo(3),
    );
    gate.complete();
    await done;
    expectWhole(folder, content);
  }, timeout: limit);

  test('M-09a no break is reported while one connection still works', () async {
    final content = someBytes(10 * piece);
    final gate = Completer<void>();
    final server = await startServer(content, (server, ask) async {
      if (ask.isPiece) return server.drop(ask);
      return server.serve(ask, first: 500, gate: gate.future);
    });
    var ended = false;
    final done = download(server).whenComplete(() => ended = true);
    await server.until(() => server.pieceAsks.isNotEmpty);
    await pause(200); // an early report would show up here
    expect(ended, isFalse);
    gate.complete();
    await done;
    expectWhole(folder, content);
  }, timeout: limit);

  test(
    'M-09b a break of the first connection does not stop the pieces',
    () async {
      final content = someBytes(10 * piece);
      final firstBroken = Completer<void>();
      final server = await startServer(content, (server, ask) async {
        if (ask.isPiece) {
          await firstBroken.future;
          await pause(50);
          return server.serve(ask);
        }
        if (firstBroken.isCompleted) return server.drop(ask);
        await server.breakAfter(ask, 300);
        firstBroken.complete();
      });
      // Whether the first connection tries again is open, so both ends are fine.
      try {
        await download(server);
        expectWhole(folder, content);
      } on DioException {
        // The pieces must be here all the same.
      } on IOException {
        // The same.
      }
      expectTrueBytes(folder, content);
      expect(
        covered(folder, content.length),
        greaterThanOrEqualTo(300 + 8 * piece),
      );
    },
    timeout: limit,
  );

  test(
    'M-10a after a break of everything the start and the pieces go on',
    () async {
      final content = someBytes(10 * piece);
      final broken = await startServer(content, (server, ask) async {
        switch (ask.range) {
          case null:
            return server.breakAfter(ask, 500);
          case 'bytes=8000-8999':
            return server.breakAfter(ask, 400);
          case 'bytes=9000-9999':
            return server.serve(ask);
          default:
            return server.drop(ask);
        }
      });
      await expectLater(download(broken), aBreak);
      expectTrueBytes(folder, content);
      expect(covered(folder, content.length), 500 + 400 + 1000);

      // Nothing but the files is carried over, as after a restart.
      final gate = Completer<void>();
      final healthy = await startServer(
        content,
        (server, ask) =>
            server.serve(ask, gate: ask.isPiece ? null : gate.future),
      );
      final done = download(healthy);
      await healthy.untilAsked('bytes=8400-8999');
      gate.complete();
      await done;
      expect(
        healthy.asks.firstWhere((Ask ask) => !ask.isPiece).range,
        'bytes=500-',
      );
      expectNotAsked(healthy, 8000, 8400);
      expectNotAsked(healthy, 9000, 10000);
      expectWhole(folder, content);
    },
    timeout: limit,
  );

  test('M-10b a part left by the old version goes on', () async {
    final content = someBytes(10 * piece);
    put(content, 0, 4321);
    final server = await startServer(
      content,
      (server, ask) => server.serve(ask),
    );
    await download(server);
    expect(
      server.asks.firstWhere((Ask ask) => !ask.isPiece).range,
      'bytes=4321-',
    );
    expectNotAsked(server, 0, 4000);
    expectWhole(folder, content);
  }, timeout: limit);

  test('M-10c pieces without a start are not asked for again', () async {
    final content = someBytes(10 * piece);
    put(content, 7000, 8000);
    put(content, 9000, 9250);
    final gate = Completer<void>();
    final server = await startServer(
      content,
      (server, ask) =>
          server.serve(ask, gate: ask.isPiece ? null : gate.future),
    );
    final done = download(server);
    await server.untilAsked('bytes=9250-9999');
    gate.complete();
    await done;
    expectNotAsked(server, 7000, 8000);
    expectNotAsked(server, 9000, 9250);
    expectWhole(folder, content);
  }, timeout: limit);

  test(
    'M-11 a start that overlaps the pieces still makes the right file',
    () async {
      final content = someBytes(10 * piece);
      final server = await startServer(
        content,
        (server, ask) => server.serve(ask),
      );
      for (final start in <int>[
        7999,
        8000,
        8001,
        8500,
        8999,
        9000,
        9299,
        9300,
        9600,
      ]) {
        final own = Directory('${folder.path}/$start')..createSync();
        put(content, 0, start, into: own);
        put(content, 8000, 9000, into: own);
        put(content, 9000, 9300, into: own);
        await download(server, into: own);
        expectWhole(own, content);
      }
    },
    timeout: limit,
  );

  test('M-12 the app may be closed at any moment', () async {
    final content = someBytes(10 * piece);
    final live = Directory('${folder.path}/live')..createSync();
    final snapshots = <Directory>[];
    final server = await startServer(content, (server, ask) async {
      if (ask.range == 'bytes=6000-6999') return server.breakAfter(ask, 300);
      return server.serve(ask);
    });
    await download(
      server,
      into: live,
      onProgress: (int received, int total) {
        final copy = Directory('${folder.path}/copy${snapshots.length}')
          ..createSync();
        for (final file in live.listSync().whereType<File>()) {
          file.copySync('${copy.path}/${nameOf(file)}');
        }
        snapshots.add(copy);
      },
    );
    expectWhole(live, content);
    expect(snapshots, isNotEmpty);

    final step = max(1, snapshots.length ~/ 30);
    for (var i = 0; i < snapshots.length; i += step) {
      final copy = snapshots[i];
      expectTrueBytes(copy, content);
      // What to ask for when nothing is missing is left open by the document.
      if (covered(copy, content.length) == content.length) continue;
      await download(server, into: copy);
      expectWhole(copy, content);
    }
  }, timeout: limit);

  test('M-13a a server without ranges gets one connection', () async {
    final content = someBytes(10 * piece);
    final server = await startServer(content, (server, ask) async {
      await pause(100); // the only request, or a second one shows up
      return server.reply(ask, status: 200, body: content, ranges: false);
    });
    await download(server);
    expect(server.asks, hasLength(1));
    expectWhole(folder, content);
  }, timeout: limit);

  test('M-13b a whole file instead of the rest replaces the start', () async {
    final content = someBytes(10 * piece);
    put(content, 0, 3000);
    final server = await startServer(
      content,
      (server, ask) =>
          server.reply(ask, status: 200, body: content, ranges: false),
    );
    await download(server);
    expectWhole(folder, content);
  }, timeout: limit);

  for (final (name, wrong) in <(String, Answer)>[
    (
      'M-14a a whole file',
      (server, ask) => server.reply(ask, status: 200, body: server.content),
    ),
    (
      'M-14b another place',
      (server, ask) => server.reply(
        ask,
        status: 206,
        body: server.content.sublist(0, ask.to! - ask.from + 1),
        place: 'bytes 0-${ask.to! - ask.from}/${server.content.length}',
      ),
    ),
    (
      'M-14c no place at all',
      (server, ask) => server.reply(
        ask,
        status: 206,
        body: server.content.sublist(0, ask.to! - ask.from + 1),
      ),
    ),
  ]) {
    test('$name in answer to a piece is not written', () async {
      final content = someBytes(10 * piece);
      final gate = Completer<void>();
      final server = await startServer(content, (server, ask) async {
        if (ask.isPiece) return wrong(server, ask);
        return server.serve(ask, first: 500, gate: gate.future);
      });
      final seen = <int>[];
      final done = download(
        server,
        onProgress: (int received, int total) => seen.add(received),
      );
      await server.until(() => server.pieceAsks.any((Ask ask) => ask.answered));
      await pause(100); // a wrong write would land here
      expectTrueBytes(folder, content);
      expect(covered(folder, content.length), lessThanOrEqualTo(500));
      gate.complete();
      await done;
      expect(seen.every((int received) => received <= content.length), isTrue);
      expectWhole(folder, content);
    }, timeout: limit);
  }

  test('M-15a the counter includes the pieces', () async {
    final content = someBytes(10 * piece);
    final gate = Completer<void>();
    final reached = Completer<void>();
    final server = await startServer(content, (server, ask) async {
      if (ask.isPiece) return server.serve(ask);
      return server.serve(ask, first: 500, gate: gate.future);
    });
    final done = download(
      server,
      onProgress: (int received, int total) {
        if (received >= 500 + 8 * piece && !reached.isCompleted) {
          reached.complete();
        }
      },
    );
    // The first connection has brought 500 bytes only.
    await reached.future.timeout(const Duration(seconds: 5));
    gate.complete();
    await done;
    expectWhole(folder, content);
  }, timeout: limit);

  test('M-15b the counter never falls and never passes the size', () async {
    final content = someBytes(10 * piece);
    put(content, 0, 2500);
    put(content, 2000, 3000); // overlaps the start by 500
    put(content, 8000, 8600);
    const have = 3000 + 600;
    final seen = <int>[];
    final totals = <int>{};
    final server = await startServer(content, (server, ask) async {
      if (ask.range == 'bytes=9000-9999') return server.breakAfter(ask, 700);
      if (ask.range == 'bytes=8600-8999') return server.breakAfter(ask, 100);
      return server.serve(ask);
    });
    await download(
      server,
      onProgress: (int received, int total) {
        seen.add(received);
        totals.add(total);
      },
    );
    expect(totals, <int>{content.length});
    expect(seen.first, greaterThanOrEqualTo(have));
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]));
    }
    expect(seen.last, content.length);
    expectWhole(folder, content);
  }, timeout: limit);

  test(
    'M-16a a refused piece stops every connection and keeps the bytes',
    () async {
      final content = someBytes(10 * piece);
      final never = Completer<void>();
      final started = Completer<void>();
      final server = await startServer(content, (server, ask) async {
        if (!ask.isPiece) {
          return server.serve(ask, first: 500, gate: never.future);
        }
        await started.future;
        return server.refuse(ask, 401);
      });
      final done = download(
        server,
        onProgress: (int received, int total) {
          if (received >= 500 && !started.isCompleted) started.complete();
        },
      );
      await expectLater(
        done,
        throwsA(
          isA<DioException>().having(
            (DioException error) => error.response?.statusCode,
            'status',
            401,
          ),
        ),
      );
      await server.until(() => server.active == 0);
      expectTrueBytes(folder, content);
      expect(covered(folder, content.length), 500);
    },
    timeout: limit,
  );

  test('M-16b a refused first request writes nothing', () async {
    final content = someBytes(10 * piece);
    final server = await startServer(
      content,
      (server, ask) => server.refuse(ask, 401),
    );
    await expectLater(
      download(server),
      throwsA(
        isA<DioException>().having(
          (DioException error) => error.response?.statusCode,
          'status',
          401,
        ),
      ),
    );
    expect(covered(folder, content.length), 0);
  }, timeout: limit);

  test(
    'M-17a a full disk stops every connection and keeps the bytes',
    () async {
      final content = someBytes(10 * piece);
      // Every write to /dev/full fails with "no space left on device".
      Link('${folder.path}/$partName.9000').createSync('/dev/full');
      final never = Completer<void>();
      final started = Completer<void>();
      final server = await startServer(content, (server, ask) async {
        if (!ask.isPiece) {
          return server.serve(ask, first: 500, gate: never.future);
        }
        await started.future;
        if (ask.from >= 9 * piece) return server.serve(ask);
        return server.serve(ask, gate: never.future);
      });
      final done = download(
        server,
        onProgress: (int received, int total) {
          if (received >= 500 && !started.isCompleted) started.complete();
        },
      );
      await expectLater(done, aBreak);
      await server.until(() => server.active == 0);
      final start = File('${folder.path}/$partName').readAsBytesSync();
      expect(start.length, 500);
      expect(same(start, content.sublist(0, 500)), isTrue);
    },
    timeout: limit,
    skip: Platform.isLinux ? false : 'needs /dev/full',
  );
}
