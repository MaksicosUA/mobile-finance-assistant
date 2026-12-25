import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/features/app_update/application/app_update_controller.dart';
import 'package:mobile_finance_assistant/features/app_update/data/app_update_installer.dart';
import 'package:mobile_finance_assistant/features/auth/data/auth_repository.dart';
import 'package:mobile_finance_assistant/features/auth/data/auth_session_store.dart';
import 'package:mobile_finance_assistant/features/auth/domain/auth_session.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/finance_entry_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/finance_entry_api.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/finance_entry_repository.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_result.dart';

const Timeout limit = Timeout(Duration(seconds: 20));
const String versionName = '0.1.9.140';
const int size = 1000;
const String digest =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

typedef Attempt =
    Future<FinanceEntryResult<void>> Function(
      String savePath,
      void Function(int received, int total) onProgress,
    );

/// Plays [attempts] one after another; the last one repeats.
class FakeRepository implements FinanceEntryRepositoryClient {
  FakeRepository(this.attempts);

  final List<Attempt> attempts;
  final List<String> savePaths = <String>[];

  int get calls => savePaths.length;

  @override
  Future<FinanceEntryResult<void>> downloadAppRelease({
    required String savePath,
    required void Function(int received, int total) onProgress,
  }) {
    final attempt = attempts[min(calls, attempts.length - 1)];
    savePaths.add(savePath);
    return attempt(savePath, onProgress);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// The document names the members but not their full signatures, so they are
/// answered by name here instead of being declared.
class FakeInstaller implements AppUpdateInstaller {
  FakeInstaller(this.folder, this.content);

  final Directory folder;
  final Uint8List content;
  final List<String> installedPaths = <String>[];
  final List<Uint8List> installedContents = <Uint8List>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final member = invocation.memberName;
    if (member == #canInstall) return Future<bool>.value(true);
    if (member == #downloadDirectory) return Future<Directory>.value(folder);
    if (member == #matchesDigest) {
      final file = invocation.namedArguments[#file] as File;
      final asked = invocation.namedArguments[#sha256] as String;
      return Future<bool>.value(
        asked == digest && same(file.readAsBytesSync(), content),
      );
    }
    if (member == #install) {
      final file = invocation.positionalArguments.first as File;
      installedPaths.add(file.path);
      installedContents.add(file.readAsBytesSync());
      return Future<void>.value();
    }
    throw UnimplementedError('$member');
  }
}

class FakeSessionStore implements AuthSessionStore {
  @override
  Future<AuthSession?> readAuthSession() async {
    final now = DateTime.now().toUtc();
    return AuthSession(
      accessToken: 'test-key',
      refreshToken: 'test-refresh',
      accessExpiresAtUtc: now.add(const Duration(minutes: 10)),
      refreshExpiresAtUtc: now.add(const Duration(days: 30)),
      cacheScopeId: 'scope-1',
      revision: 'revision-1',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

bool same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

Uint8List someBytes(int length) {
  final random = Random(7);
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

void main() {
  late HttpOverrides? oldOverrides;
  late FinanceEntryResult<void> success;
  late FinanceEntryResult<void> broken;
  late Directory folder;
  late File part;
  final content = someBytes(size);

  // The document gives no constructors for the results, so real ones are taken
  // from the real repository: one good download and one closed port.
  setUpAll(() async {
    oldOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    final scratch = Directory.systemTemp.createTempSync(
      'update_button_results',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((HttpRequest request) {
      request.response
        ..contentLength = 10
        ..add(List<int>.filled(10, 1));
      unawaited(request.response.close());
    });
    final dio = Dio();
    final repository = FinanceEntryRepository(
      api: FinanceEntryApi(
        dio: dio,
        baseUri: Uri.parse('http://127.0.0.1:${server.port}'),
      ),
      sessionStore: FakeSessionStore(),
      refreshSession: () async => AuthRefreshResult.invalid,
    );
    Future<FinanceEntryResult<void>> take(String name) =>
        repository.downloadAppRelease(
          savePath: '${scratch.path}/$name',
          onProgress: (int received, int total) {},
        );
    try {
      success = await take('good.part');
      await server.close(force: true);
      broken = await take('bad.part');
    } finally {
      await server.close(force: true);
      dio.close(force: true);
      scratch.deleteSync(recursive: true);
    }
    expect(success, isA<FinanceEntrySuccess<void>>());
    expect(broken, isA<FinanceEntryFailureResult<void>>());
  });
  tearDownAll(() => HttpOverrides.global = oldOverrides);

  setUp(() {
    folder = Directory.systemTemp.createTempSync('update_button_test');
    part = File('${folder.path}/$versionName.apk.part');
  });
  tearDown(() {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  });

  final release = AppRelease(
    versionCode: 140,
    versionName: versionName,
    sizeBytes: size,
    sha256: digest,
    publishedAt: '2026-12-24T22:00:00Z',
  );

  File pieceAt(int from) => File('${part.path}.$from');

  void putStart(int end) => part.writeAsBytesSync(content.sublist(0, end));

  void putPiece(int from, int end) =>
      pieceAt(from).writeAsBytesSync(content.sublist(from, end));

  Set<String> names() => folder
      .listSync()
      .map((FileSystemEntity entity) => entity.uri.pathSegments.last)
      .toSet();

  /// What a finished download leaves behind: the whole file and no pieces.
  Future<FinanceEntryResult<void>> finish(
    String savePath,
    void Function(int received, int total) onProgress,
  ) async {
    for (final file in folder.listSync().whereType<File>()) {
      if (file.path.startsWith('$savePath.')) file.deleteSync();
    }
    File(savePath).writeAsBytesSync(content);
    onProgress(size, size);
    return success;
  }

  Future<FinanceEntryResult<void>> nothing(
    String savePath,
    void Function(int received, int total) onProgress,
  ) async => broken;

  /// A new container is a new start of the app. Returns the container and
  /// every state it goes through.
  (ProviderContainer, List<Object?>) openApp(
    FakeRepository repository,
    FakeInstaller installer,
  ) {
    final container = ProviderContainer(
      overrides: [
        financeEntryRepositoryProvider.overrideWithValue(repository),
        appUpdateInstallerProvider.overrideWithValue(installer),
        installedVersionCodeProvider.overrideWithValue(139),
        updateRetryPauseProvider.overrideWithValue(Duration.zero),
      ],
    );
    addTearDown(container.dispose);
    final states = <Object?>[];
    container.listen(
      appUpdateControllerProvider,
      (_, next) => states.add(next),
    );
    return (container, states);
  }

  Future<void> press(ProviderContainer container) => container
      .read(appUpdateControllerProvider.notifier)
      .downloadAndInstall(release);

  void expectInstalled(ProviderContainer container, FakeInstaller installer) {
    expect(
      container.read(appUpdateControllerProvider),
      isA<AppUpdateHandedToInstaller>(),
    );
    expect(installer.installedPaths, <String>[
      '${folder.path}/$versionName.apk',
    ]);
    expect(
      same(installer.installedContents.single, content),
      isTrue,
      reason: 'the installed content differs',
    );
    expect(names(), <String>{'$versionName.apk'});
  }

  test('M-28a a start and pieces that make the file need no request', () async {
    putStart(300);
    putPiece(300, 600);
    putPiece(600, 900);
    putPiece(900, 1000);
    final repository = FakeRepository(<Attempt>[nothing]);
    final installer = FakeInstaller(folder, content);
    final (container, _) = openApp(repository, installer);
    await press(container);
    expect(repository.calls, 0);
    expectInstalled(container, installer);
  }, timeout: limit);

  test('M-28b the same when the app was closed while joining', () async {
    putStart(450);
    putPiece(300, 600);
    putPiece(600, 1000);
    final repository = FakeRepository(<Attempt>[nothing]);
    final installer = FakeInstaller(folder, content);
    final (container, _) = openApp(repository, installer);
    await press(container);
    expect(repository.calls, 0);
    expectInstalled(container, installer);
  }, timeout: limit);

  test('M-28c an overlap is not taken for a whole file', () async {
    putStart(600);
    putPiece(300, 600); // 600 + 300 + 100 is the size, but 300 are missing
    putPiece(900, 1000);
    final repository = FakeRepository(<Attempt>[finish]);
    final installer = FakeInstaller(folder, content);
    final (container, _) = openApp(repository, installer);
    await press(container);
    expect(repository.calls, 1);
    expectInstalled(container, installer);
  }, timeout: limit);

  test(
    'M-29 a damaged file made of pieces is removed with all its pieces',
    () async {
      putStart(300);
      pieceAt(300).writeAsBytesSync(List<int>.filled(700, 0));
      Set<String>? seenByDownload;
      final repository = FakeRepository(<Attempt>[
        (savePath, onProgress) {
          seenByDownload ??= names();
          return finish(savePath, onProgress);
        },
      ]);
      final installer = FakeInstaller(folder, content);
      final (container, _) = openApp(repository, installer);
      await press(container);
      if (repository.calls == 0) {
        expect(
          container.read(appUpdateControllerProvider),
          isA<AppUpdateFailed>(),
        );
        expect(installer.installedPaths, isEmpty);
        expect(names(), isEmpty);
        await press(container);
      }
      expect(
        seenByDownload,
        isEmpty,
        reason: 'the next attempt starts at zero',
      );
      expectInstalled(container, installer);
    },
    timeout: limit,
  );

  test('M-30 after a break the failure counts the pieces too', () async {
    final repository = FakeRepository(<Attempt>[
      (savePath, onProgress) async {
        putStart(300);
        putPiece(800, 1000);
        onProgress(500, size);
        return broken;
      },
      nothing,
    ]);
    final installer = FakeInstaller(folder, content);
    final (container, _) = openApp(repository, installer);
    await press(container);
    expect(
      container.read(appUpdateControllerProvider),
      isA<AppUpdateFailed>()
          .having(
            (AppUpdateFailed s) => s.reason,
            'reason',
            AppUpdateFailureReason.interrupted,
          )
          .having((AppUpdateFailed s) => s.receivedBytes, 'receivedBytes', 500),
    );
    expect(repository.calls, 4, reason: 'one that brought bytes, three empty');
    expect(installer.installedPaths, isEmpty);
    expect(part.readAsBytesSync(), content.sublist(0, 300));
    expect(pieceAt(800).readAsBytesSync(), content.sublist(800, 1000));
  }, timeout: limit);

  test(
    'M-31 bytes that came only into a piece count as something new',
    () async {
      putStart(100);
      Attempt growTo(int end) => (savePath, onProgress) async {
        putPiece(500, end);
        onProgress(100 + end - 500, size);
        return broken;
      };
      final repository = FakeRepository(<Attempt>[
        growTo(600),
        growTo(700),
        growTo(800),
        growTo(900),
        growTo(1000),
        finish,
      ]);
      final installer = FakeInstaller(folder, content);
      final (container, _) = openApp(repository, installer);
      await press(container);
      expect(repository.calls, 6);
      expectInstalled(container, installer);
    },
    timeout: limit,
  );

  test(
    'M-32 after a restart the button goes on with the start and pieces',
    () async {
      final first = FakeRepository(<Attempt>[
        (savePath, onProgress) async {
          putStart(300);
          putPiece(800, 950);
          onProgress(450, size);
          return broken;
        },
        nothing,
      ]);
      final (closed, _) = openApp(first, FakeInstaller(folder, content));
      await press(closed);
      closed.dispose();

      var start = Uint8List(0);
      var piece = Uint8List(0);
      final second = FakeRepository(<Attempt>[
        (savePath, onProgress) {
          start = part.readAsBytesSync();
          piece = pieceAt(800).readAsBytesSync();
          return finish(savePath, onProgress);
        },
      ]);
      final installer = FakeInstaller(folder, content);
      final (container, _) = openApp(second, installer);
      await press(container);
      expect(second.savePaths, <String>[part.path]);
      expect(start, content.sublist(0, 300));
      expect(piece, content.sublist(800, 950));
      expectInstalled(container, installer);
    },
    timeout: limit,
  );

  test('M-33 the shown counter never falls between attempts', () async {
    putStart(450);
    putPiece(300, 600); // overlaps the start by 150
    final repository = FakeRepository(<Attempt>[
      (savePath, onProgress) async {
        onProgress(600, size);
        putPiece(800, 900);
        onProgress(700, size);
        return broken;
      },
      (savePath, onProgress) async {
        onProgress(700, size);
        putPiece(800, 1000);
        onProgress(800, size);
        return broken;
      },
      finish,
    ]);
    final installer = FakeInstaller(folder, content);
    final (container, states) = openApp(repository, installer);
    await press(container);
    final shown = states
        .whereType<AppUpdateDownloading>()
        .map((AppUpdateDownloading s) => s.receivedBytes)
        .toList();
    expect(shown, isNotEmpty);
    for (var i = 1; i < shown.length; i++) {
      expect(shown[i], greaterThanOrEqualTo(shown[i - 1]));
    }
    expect(shown.last, lessThanOrEqualTo(size));
    expectInstalled(container, installer);
  }, timeout: limit);
}
