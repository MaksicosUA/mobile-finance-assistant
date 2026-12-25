import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/auth/data/auth_repository.dart';
import 'package:mobile_finance_assistant/features/auth/data/auth_session_store.dart';
import 'package:mobile_finance_assistant/features/auth/domain/auth_session.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/finance_entry_api.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/finance_entry_repository.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_result.dart';

const Timeout limit = Timeout(Duration(seconds: 20));
const String partName = '0.1.9.140.apk.part';
const int mebibyte = 1024 * 1024;
const String oldKey = 'Bearer old-key';
const String newKey = 'Bearer new-key';

typedef Answer = Future<void> Function(KeyServer server, Ask ask);

/// One request as the server saw it.
class Ask {
  Ask(this.path, this.range, this.key, this.socket) {
    final match = RegExp(
      r'^bytes=(\d+)-(\d*)$',
    ).firstMatch(range ?? 'bytes=0-');
    from = int.parse(match!.group(1)!);
    to = int.tryParse(match.group(2)!);
  }

  final String path;
  final String? range;
  final String? key;
  final Socket socket;
  late final int from;

  /// Null for the first connection, which asks for everything to the end.
  late final int? to;

  final Completer<void> _gone = Completer<void>();

  /// Completes when the client has closed the connection.
  Future<void> get gone => _gone.future;

  bool get isPiece => to != null;

  void leave() {
    if (!_gone.isCompleted) _gone.complete();
  }
}

/// A real HttpServer whose answers are written by hand.
class KeyServer {
  KeyServer._(this._server, this.content, this._answer) {
    _server.listen((HttpRequest request) => unawaited(_handle(request)));
  }

  static Future<KeyServer> start(Uint8List content, Answer answer) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return KeyServer._(server, content, answer);
  }

  final HttpServer _server;
  final Uint8List content;
  final Answer _answer;
  final List<Ask> asks = <Ask>[];

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> close() async {
    for (final ask in asks) {
      ask.socket.destroy();
    }
    await _server.close(force: true);
  }

  /// The right answer: [first] bytes at once, the rest after [gate].
  Future<void> serve(Ask ask, {int first = 0, Future<void>? gate}) async {
    if (ask.from >= content.length) return refuse(ask, 416);
    final last = min(ask.to ?? content.length - 1, content.length - 1);
    final body = content.sublist(ask.from, last + 1);
    final now = min(first, body.length);
    _head(ask, <String>[
      'HTTP/1.1 ${ask.range == null ? 200 : 206} Status',
      'Content-Type: application/octet-stream',
      'Content-Length: ${body.length}',
      'Accept-Ranges: bytes',
      if (ask.range != null)
        'Content-Range: bytes ${ask.from}-$last/${content.length}',
    ]);
    await _send(ask, body.sublist(0, now));
    if (gate != null) await Future.any<void>(<Future<void>>[gate, ask.gone]);
    await _send(ask, body.sublist(now));
    await Future.any<void>(<Future<void>>[ask.socket.close(), ask.gone]);
  }

  Future<void> refuse(Ask ask, int status) async {
    _head(ask, <String>[
      'HTTP/1.1 $status Status',
      'Content-Type: application/json',
      'Content-Length: 2',
    ]);
    await _send(ask, '{}'.codeUnits);
    await Future.any<void>(<Future<void>>[ask.socket.close(), ask.gone]);
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final key = request.headers.value(HttpHeaders.authorizationHeader);
    final socket = await request.response.detachSocket(writeHeaders: false);
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    final ask = Ask(path, range, key, socket);
    socket.listen(
      (_) {},
      onDone: ask.leave,
      onError: (Object _) => ask.leave(),
      cancelOnError: true,
    );
    asks.add(ask);
    try {
      await _answer(this, ask);
    } catch (_) {
      // The client left in the middle of the answer.
      socket.destroy();
    }
  }

  void _head(Ask ask, List<String> lines) {
    ask.socket.add(
      '${lines.join('\r\n')}\r\nConnection: close\r\n\r\n'.codeUnits,
    );
  }

  Future<void> _send(Ask ask, List<int> bytes) async {
    if (bytes.isNotEmpty) ask.socket.add(bytes);
    await Future.any<void>(<Future<void>>[ask.socket.flush(), ask.gone]);
  }
}

AuthSession session({required String access, required String revision}) {
  final now = DateTime.now().toUtc();
  return AuthSession(
    accessToken: access,
    refreshToken: 'refresh-$revision',
    accessExpiresAtUtc: now.add(const Duration(minutes: 10)),
    refreshExpiresAtUtc: now.add(const Duration(days: 30)),
    cacheScopeId: 'scope-1',
    revision: revision,
  );
}

class FakeSessionStore implements AuthSessionStore {
  AuthSession? current = session(access: 'old-key', revision: 'revision-1');

  @override
  Future<AuthSession?> readAuthSession() async => current;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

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

void main() {
  late HttpOverrides? oldOverrides;
  late Directory folder;
  late String savePath;
  late Dio dio;
  late FakeSessionStore store;
  late int renewals;
  KeyServer? running;

  setUpAll(() {
    oldOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
  });
  tearDownAll(() => HttpOverrides.global = oldOverrides);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('download_session_test');
    savePath = '${folder.path}/$partName';
    dio = Dio();
    store = FakeSessionStore();
    renewals = 0;
  });
  tearDown(() async {
    dio.close(force: true);
    await running?.close();
    running = null;
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  Future<KeyServer> startServer(Uint8List content, Answer answer) async {
    final server = await KeyServer.start(content, answer);
    running = server;
    return server;
  }

  Future<AuthRefreshResult> renew() async {
    renewals++;
    store.current = session(access: 'new-key', revision: 'revision-2');
    return AuthRefreshResult.recovered;
  }

  Future<FinanceEntryResult<void>> download(
    KeyServer server, {
    Future<AuthRefreshResult> Function()? refresh,
    void Function(int received, int total)? onProgress,
  }) =>
      FinanceEntryRepository(
        api: FinanceEntryApi(dio: dio, baseUri: server.base),
        sessionStore: store,
        refreshSession: refresh ?? renew,
      ).downloadAppRelease(
        savePath: savePath,
        onProgress: onProgress ?? (int received, int total) {},
      );

  void expectWhole(Uint8List content) {
    expect(
      folder
          .listSync()
          .map((FileSystemEntity entity) => entity.uri.pathSegments.last)
          .toList(),
      <String>[partName],
    );
    expect(
      same(File(savePath).readAsBytesSync(), content),
      isTrue,
      reason: 'the content differs',
    );
  }

  test(
    'M-23 a key that expires in the middle is renewed once, bytes stay',
    () async {
      final content = someBytes(3 * mebibyte + 100);
      const startBytes = 100000;
      final never = Completer<void>();
      final arrived = Completer<void>();
      Ask? kept; // the one piece that came with the old key
      final server = await startServer(content, (server, ask) async {
        if (ask.key == newKey) return server.serve(ask);
        if (!ask.isPiece) {
          return server.serve(ask, first: startBytes, gate: never.future);
        }
        if (kept == null) {
          kept = ask;
          return server.serve(ask);
        }
        await Future.any<void>(<Future<void>>[arrived.future, ask.gone]);
        return server.refuse(ask, 401);
      });

      final seen = <int>[];
      final result = await download(
        server,
        onProgress: (int received, int total) {
          seen.add(received);
          final piece = kept;
          if (piece == null || arrived.isCompleted) return;
          if (received >= startBytes + piece.to! - piece.from + 1) {
            arrived.complete();
          }
        },
      );

      expect(result, isA<FinanceEntrySuccess<void>>());
      expect(renewals, 1);
      expectWhole(content);

      final renewed = server.asks
          .where((Ask ask) => ask.key == newKey)
          .toList();
      expect(
        renewed.firstWhere((Ask ask) => !ask.isPiece).range,
        'bytes=$startBytes-',
      );
      for (final ask in renewed.where((Ask ask) => ask.isPiece)) {
        expect(
          ask.to! < kept!.from || ask.from > kept!.to!,
          isTrue,
          reason: '${ask.range} was already here',
        );
      }
      for (final ask in server.asks) {
        expect(ask.path, '/api/v1/app/download');
        expect(ask.key, anyOf(oldKey, newKey));
      }
      for (var i = 1; i < seen.length; i++) {
        expect(
          seen[i],
          greaterThanOrEqualTo(seen[i - 1]),
          reason: 'the counter fell during the renewal',
        );
      }
    },
    timeout: limit,
  );

  test('M-24 a key that expired before the start is renewed', () async {
    final content = someBytes(20000);
    File(savePath).writeAsBytesSync(content.sublist(0, 5000));
    final server = await startServer(
      content,
      (server, ask) =>
          ask.key == newKey ? server.serve(ask) : server.refuse(ask, 401),
    );
    final result = await download(server);
    expect(result, isA<FinanceEntrySuccess<void>>());
    expect(renewals, 1);
    expect(server.asks.last.range, 'bytes=5000-');
    expectWhole(content);
  }, timeout: limit);

  test('M-25 many refusals at once make one renewal', () async {
    final content = someBytes(4 * mebibyte);
    final never = Completer<void>();
    final allHere = Completer<void>();
    var refused = 0;
    final server = await startServer(content, (server, ask) async {
      if (ask.key == newKey) return server.serve(ask);
      if (!ask.isPiece) return server.serve(ask, gate: never.future);
      // Three pieces lie behind the first one; refuse them together.
      if (++refused == 3) allHere.complete();
      await Future.any<void>(<Future<void>>[allHere.future, ask.gone]);
      return server.refuse(ask, 401);
    });
    final result = await download(server);
    expect(result, isA<FinanceEntrySuccess<void>>());
    expect(renewals, 1);
    expectWhole(content);
  }, timeout: limit);

  test(
    'M-26a a renewed key that is refused too is not renewed again',
    () async {
      final content = someBytes(20000);
      File(savePath).writeAsBytesSync(content.sublist(0, 5000));
      final server = await startServer(
        content,
        (server, ask) => server.refuse(ask, 401),
      );
      final result = await download(server);
      expect(result, isA<FinanceEntryFailureResult<void>>());
      expect(renewals, 1);
      expect(File(savePath).readAsBytesSync(), content.sublist(0, 5000));
    },
    timeout: limit,
  );

  test(
    'M-26b a sign-in that cannot be renewed keeps the start and pieces',
    () async {
      final content = someBytes(3 * mebibyte);
      final piece = File('$savePath.$mebibyte');
      File(savePath).writeAsBytesSync(content.sublist(0, 5000));
      piece.writeAsBytesSync(content.sublist(mebibyte, mebibyte + 7000));
      final server = await startServer(
        content,
        (server, ask) => server.refuse(ask, 401),
      );
      var calls = 0;
      final result = await download(
        server,
        refresh: () async {
          calls++;
          return AuthRefreshResult.invalid;
        },
      );
      expect(result, isA<FinanceEntryFailureResult<void>>());
      expect(calls, 1);
      expect(File(savePath).readAsBytesSync(), content.sublist(0, 5000));
      expect(
        piece.readAsBytesSync(),
        content.sublist(mebibyte, mebibyte + 7000),
      );
    },
    timeout: limit,
  );

  test('M-27 a broken connection is a break, not a sign-in matter', () async {
    final server = await startServer(someBytes(20000), (server, ask) async {
      ask.socket.destroy();
    });
    final result = await download(server);
    expect(
      result,
      isA<FinanceEntryFailureResult<void>>().having(
        (FinanceEntryFailureResult<void> r) => r.failure.kind.name,
        'kind',
        anyOf('offline', 'timeout'),
      ),
    );
    expect(renewals, 0);
  }, timeout: limit);

  test(
    'M-17b a full disk is reported as a storage failure',
    () async {
      // Every write to /dev/full fails with "no space left on device".
      Link(savePath).createSync('/dev/full');
      final server = await startServer(
        someBytes(20000),
        (server, ask) => server.serve(ask),
      );
      final result = await download(server);
      expect(
        result,
        isA<FinanceEntryFailureResult<void>>().having(
          (FinanceEntryFailureResult<void> r) => r.failure.kind.name,
          'kind',
          'localStorage',
        ),
      );
      expect(renewals, 0);
    },
    timeout: limit,
    skip: Platform.isLinux ? false : 'needs /dev/full',
  );
}
