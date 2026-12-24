import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/finance_entry_api.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_result.dart';

/// The update coming down a real connection to a server on this machine, which
/// breaks it off where the test says (issue 0017).
void main() {
  final package = Uint8List.fromList(List.generate(30, (index) => index + 1));
  late Directory folder;
  late File part;
  late HttpServer server;
  late List<String?> ranges;
  late List<int> received;

  // The test binding answers every request with a 400 of its own; this file is
  // about a real connection.
  final refused = HttpOverrides.current;
  setUpAll(() => HttpOverrides.global = null);
  tearDownAll(() => HttpOverrides.global = refused);

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('mfa_download_');
    part = File('${folder.path}/0.1.9.140.apk.part');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    ranges = [];
    received = [];
  });

  tearDown(() async {
    await server.close(force: true);
    folder.deleteSync(recursive: true);
  });

  Future<FinanceEntryResult<void>> download(
    Future<void> Function(HttpRequest request) answer,
  ) {
    server.listen((request) async {
      ranges.add(request.headers.value(HttpHeaders.rangeHeader));
      await answer(request);
    });
    return FinanceEntryApi(
      baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
      dio: Dio(),
    ).downloadAppRelease(
      accessToken: 'synthetic-token',
      savePath: part.path,
      onProgress: (bytes, _) => received.add(bytes),
    );
  }

  Future<void> whole(HttpRequest request) async {
    request.response
      ..contentLength = package.length
      ..add(package);
    await request.response.close();
  }

  /// Answers [bytes] as a part that begins [from], or says it does.
  Future<void> Function(HttpRequest) partial(
    List<int> bytes, {
    String? range,
  }) => (request) async {
    final response = request.response
      ..statusCode = HttpStatus.partialContent
      ..contentLength = bytes.length;
    if (range != null) {
      response.headers.set(HttpHeaders.contentRangeHeader, range);
    }
    response.add(bytes);
    await response.close();
  };

  /// Promises everything, sends [count] bytes of it and drops the line.
  Future<void> Function(HttpRequest) breaksAfter(int count, {int from = 0}) =>
      (request) async {
        final socket = await request.response.detachSocket(writeHeaders: false);
        final rest = package.length - from;
        socket.write(
          from == 0
              ? 'HTTP/1.1 200 OK\r\nContent-Length: $rest\r\n\r\n'
              : 'HTTP/1.1 206 Partial Content\r\nContent-Length: $rest\r\n'
                    'Content-Range: bytes $from-29/30\r\n\r\n',
        );
        socket.add(package.sublist(from, from + count));
        await socket.flush();
        await Future<void>.delayed(const Duration(milliseconds: 50));
        socket.destroy();
      };

  test('with nothing on the phone the whole file is asked for', () async {
    final result = await download(whole);

    expect(result, isA<FinanceEntrySuccess<void>>());
    expect(ranges, [null]);
    expect(part.readAsBytesSync(), package);
    expect(received.last, 30);
  });

  test('a part is continued from where it ends', () async {
    part.writeAsBytesSync(package.sublist(0, 10));

    final result = await download(
      partial(package.sublist(10), range: 'bytes 10-29/30'),
    );

    expect(result, isA<FinanceEntrySuccess<void>>());
    expect(ranges, ['bytes=10-']);
    expect(part.readAsBytesSync(), package);
    expect(received.first, greaterThan(10));
    expect(received.last, 30);
  });

  test('a whole answer to a part replaces it', () async {
    part.writeAsBytesSync(List.filled(10, 99));

    final result = await download(whole);

    expect(result, isA<FinanceEntrySuccess<void>>());
    expect(part.readAsBytesSync(), package);
    expect(received.last, 30);
  });

  test('what has arrived before the line broke is kept', () async {
    final result = await download(breaksAfter(12));

    expect(
      (result as FinanceEntryFailureResult<void>).failure.kind,
      FinanceEntryFailureKind.offline,
    );
    expect(part.readAsBytesSync(), package.sublist(0, 12));
  });

  test('and so is what a continued part has gained', () async {
    part.writeAsBytesSync(package.sublist(0, 10));

    final result = await download(breaksAfter(7, from: 10));

    expect(result, isA<FinanceEntryFailureResult<void>>());
    expect(part.readAsBytesSync(), package.sublist(0, 17));
  });

  test('a server that cannot be reached leaves the part alone', () async {
    part.writeAsBytesSync(package.sublist(0, 10));
    final port = server.port;
    await server.close(force: true);

    final result =
        await FinanceEntryApi(
          baseUri: Uri.parse('http://127.0.0.1:$port'),
          dio: Dio(),
        ).downloadAppRelease(
          accessToken: 'synthetic-token',
          savePath: part.path,
          onProgress: (_, _) {},
        );

    expect(
      (result as FinanceEntryFailureResult<void>).failure.kind,
      FinanceEntryFailureKind.offline,
    );
    expect(part.readAsBytesSync(), package.sublist(0, 10));
  });

  for (final (name, answer) in <(String, Future<void> Function(HttpRequest))>[
    ('from another place', partial(package.sublist(5), range: 'bytes 5-29/30')),
    ('that does not say its place', partial(package.sublist(10))),
    (
      'that is refused',
      (request) async {
        request.response
          ..statusCode = HttpStatus.requestedRangeNotSatisfiable
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes */30');
        await request.response.close();
      },
    ),
  ]) {
    test('a rest $name is not glued on, and the part goes', () async {
      part.writeAsBytesSync(package.sublist(0, 10));

      final result = await download(answer);

      expect(
        (result as FinanceEntryFailureResult<void>).failure.kind,
        FinanceEntryFailureKind.malformedResponse,
      );
      expect(part.existsSync(), isFalse);
    });
  }

  test('a file that cannot be written is not the fault of the line', () async {
    part = File('${folder.path}/not there/0.1.9.140.apk.part');

    final result = await download(whole);

    expect(
      (result as FinanceEntryFailureResult<void>).failure.kind,
      FinanceEntryFailureKind.localStorage,
    );
  });

  test('an ended session is told as one and keeps the part', () async {
    part.writeAsBytesSync(package.sublist(0, 10));

    final result = await download((request) async {
      request.response.statusCode = HttpStatus.unauthorized;
      await request.response.close();
    });

    expect(
      (result as FinanceEntryFailureResult<void>).failure.kind,
      FinanceEntryFailureKind.unauthenticated,
    );
    expect(part.readAsBytesSync(), package.sublist(0, 10));
  });

  test('only the download waits a minute in silence', () async {
    final seen = <String, Duration?>{};
    final api = FinanceEntryApi(
      baseUri: Uri.parse('http://127.0.0.1:1'),
      dio: Dio()..httpClientAdapter = _Recorder(seen),
    );

    await api.downloadAppRelease(
      accessToken: 'synthetic-token',
      savePath: part.path,
      onProgress: (_, _) {},
    );
    await api.readAppUpdate(accessToken: 'synthetic-token');

    expect(seen, {
      '/api/v1/app/download': const Duration(seconds: 60),
      '/api/v1/app/update': const Duration(seconds: 15),
    });
  });
}

/// Notes how long each request is allowed to be silent, and answers nothing.
final class _Recorder implements HttpClientAdapter {
  _Recorder(this.seen);

  final Map<String, Duration?> seen;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    seen[options.uri.path] = options.receiveTimeout;
    throw DioException.connectionError(
      requestOptions: options,
      reason: 'synthetic',
    );
  }

  @override
  void close({bool force = false}) {}
}
