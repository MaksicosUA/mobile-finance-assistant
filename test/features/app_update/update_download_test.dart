import 'dart:async';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/app/settings/app_settings.dart';
import 'package:mobile_finance_assistant/app/theme/app_theme.dart';
import 'package:mobile_finance_assistant/features/app_update/application/app_update_controller.dart';
import 'package:mobile_finance_assistant/features/app_update/data/app_update_installer.dart';
import 'package:mobile_finance_assistant/features/app_update/presentation/app_update_section.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/finance_entry_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/data/finance_entry_repository.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_result.dart';
import 'package:mobile_finance_assistant/l10n/generated/app_localizations.dart';

/// An update coming down a line that breaks (issue 0017).
///
/// The files are real. The line is a script: how many bytes each try brings and
/// how it ends.
final _package = List<int>.generate(30, (index) => index + 1);

void main() {
  late Directory folder;
  late File part;
  late File whole;
  late String digest;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('mfa_continue_');
    part = File('${folder.path}/0.1.9.140.apk.part');
    whole = File('${folder.path}/0.1.9.140.apk');
    final hash = await Sha256().hash(_package);
    digest = [
      for (final byte in hash.bytes) byte.toRadixString(16).padLeft(2, '0'),
    ].join();
  });

  tearDown(() => folder.deleteSync(recursive: true));

  AppRelease release() => AppRelease.fromJson({
    'versionCode': 140,
    'versionName': '0.1.9.140',
    'sizeBytes': _package.length,
    'sha256': digest,
    'notes': null,
    'publishedAt': '2026-12-24T22:00:00Z',
  });

  (ProviderContainer, _Installer) start(_Line line) {
    final installer = _Installer(folder);
    final container = ProviderContainer(
      overrides: [
        financeEntryRepositoryProvider.overrideWithValue(line),
        appUpdateInstallerProvider.overrideWithValue(installer),
        installedVersionCodeProvider.overrideWithValue(120),
        updateRetryPauseProvider.overrideWithValue(Duration.zero),
      ],
    )..listen(appUpdateControllerProvider, (_, _) {});
    addTearDown(container.dispose);
    return (container, installer);
  }

  Future<AppUpdateState> press(ProviderContainer container) async {
    await container
        .read(appUpdateControllerProvider.notifier)
        .downloadAndInstall(release());
    return container.read(appUpdateControllerProvider);
  }

  test('one press outlasts a line that breaks and brings something', () async {
    final line = _Line([_Try(10), _Try(15), _Try(5, _End.whole)]);
    final (container, installer) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());

    expect(line.startedFrom, [0, 10, 25]);
    expect(installer.installed.single.path, whole.path);
    expect(whole.readAsBytesSync(), _package);
    expect(part.existsSync(), isFalse);
  });

  test('a silent try is forgiven while others bring something', () async {
    final line = _Line([
      _Try(5),
      _Try(0),
      _Try(0),
      _Try(5),
      _Try(0),
      _Try(0),
      _Try(20, _End.whole),
    ]);
    final (container, _) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, [0, 5, 5, 5, 10, 10, 10]);
  });

  test('a slow line that only times out is a broken line too', () async {
    final line = _Line([_Try(10, _End.timeout), _Try(20, _End.whole)]);
    final (container, _) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
  });

  test('three silent tries in a row end it, and the part stays', () async {
    final line = _Line([_Try(20), _Try(0), _Try(0), _Try(0)]);
    final (container, installer) = start(line);

    final state = await press(container) as AppUpdateFailed;

    expect(state.reason, AppUpdateFailureReason.interrupted);
    expect(state.receivedBytes, 20);
    expect(line.startedFrom, hasLength(4));
    expect(part.readAsBytesSync(), _package.sublist(0, 20));
    expect(installer.installed, isEmpty);
  });

  test('nothing at all means the server was not reached', () async {
    final line = _Line([_Try(0), _Try(0), _Try(0)]);
    final (container, _) = start(line);

    final state = await press(container) as AppUpdateFailed;

    expect(state.reason, AppUpdateFailureReason.unreachable);
    expect(line.startedFrom, hasLength(3));
  });

  test('a part from before the app was closed is continued', () async {
    part.writeAsBytesSync(_package.sublist(0, 12));
    final line = _Line([_Try(18, _End.whole)]);
    final (container, _) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, [12]);
  });

  test('a part of another version is not continued', () async {
    File(
      '${folder.path}/0.1.9.139.apk.part',
    ).writeAsBytesSync(List.filled(12, 99));
    final line = _Line([_Try(30, _End.whole)]);
    final (container, _) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, [0]);
  });

  test('pieces that do not make the published file are thrown away', () async {
    part.writeAsBytesSync(List.filled(12, 99));
    final line = _Line([_Try(18, _End.whole), _Try(30, _End.whole)]);
    final (container, installer) = start(line);

    final state = await press(container) as AppUpdateFailed;

    expect(state.reason, AppUpdateFailureReason.corruptedDownload);
    expect(folder.listSync(), isEmpty);
    expect(installer.installed, isEmpty);
    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, [12, 0]);
  });

  test('a whole part needs only the check', () async {
    part.writeAsBytesSync(_package);
    final line = _Line([]);
    final (container, installer) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, isEmpty);
    expect(installer.installed.single.path, whole.path);
  });

  test('a part longer than the update starts over', () async {
    part.writeAsBytesSync([..._package, 1]);
    final line = _Line([_Try(30, _End.whole)]);
    final (container, _) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, [0]);
  });

  test('a package from before the app was closed is not fetched', () async {
    whole.writeAsBytesSync(_package);
    final line = _Line([]);
    final (container, installer) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, isEmpty);
    expect(installer.installed.single.path, whole.path);
  });

  test('unless it is not the published one', () async {
    whole.writeAsBytesSync(List.filled(30, 99));
    final line = _Line([_Try(30, _End.whole)]);
    final (container, _) = start(line);

    expect(await press(container), isA<AppUpdateHandedToInstaller>());
    expect(line.startedFrom, [0]);
    expect(whole.readAsBytesSync(), _package);
  });

  test('an ended session asks to sign in once and keeps the part', () async {
    final line = _Line([_Try(10), _Try(0, _End.signedOut)]);
    final (container, _) = start(line);

    final state = await press(container) as AppUpdateFailed;

    expect(state.reason, AppUpdateFailureReason.authenticationRequired);
    expect(line.startedFrom, [0, 10]);
    expect(part.readAsBytesSync(), _package.sublist(0, 10));
  });

  test('an answer that makes no sense is not asked for again', () async {
    final line = _Line([_Try(0, _End.nonsense)]);
    final (container, _) = start(line);

    final state = await press(container) as AppUpdateFailed;

    expect(state.reason, AppUpdateFailureReason.serverUnavailable);
    expect(line.startedFrom, hasLength(1));
  });

  test('a phone with no room is told so, once', () async {
    final line = _Line([_Try(0, _End.noRoom)]);
    final (container, _) = start(line);

    final state = await press(container) as AppUpdateFailed;

    expect(state.reason, AppUpdateFailureReason.storageUnavailable);
    expect(line.startedFrom, hasLength(1));
  });

  test('nobody keeps trying for someone who has left', () async {
    final line = _Line([_Try(10), _Try(10), _Try(10)])..gate = Completer();
    final (container, installer) = start(line);

    final pressed = press(container).then<void>((_) {}, onError: (_) {});
    await pumpEventQueue();
    container.dispose();
    line.gate!.complete();
    await pressed;
    await pumpEventQueue();

    expect(line.startedFrom, [0]);
    expect(installer.installed, isEmpty);
    expect(part.existsSync(), isTrue);
  });

  test('progress starts at the part and never goes back', () async {
    part.writeAsBytesSync(_package.sublist(0, 6));
    final line = _Line([_Try(4), _Try(15), _Try(5, _End.whole)]);
    final (container, _) = start(line);
    final shown = <int>[];
    container.listen(appUpdateControllerProvider, (_, next) {
      if (next is AppUpdateDownloading) shown.add(next.receivedBytes);
    });

    await press(container);

    expect(shown.first, 6);
    expect(shown, [...shown]..sort());
    expect(shown.last, 30);
  });

  group('on screen', () {
    Future<void> open(
      WidgetTester tester,
      _Line line, {
      Locale locale = const Locale('ru'),
      double scale = 1,
    }) async {
      line.offered = release();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            financeEntryRepositoryProvider.overrideWithValue(line),
            appUpdateInstallerProvider.overrideWithValue(
              _Installer(folder, checks: false),
            ),
            installedVersionCodeProvider.overrideWithValue(120),
            updateRetryPauseProvider.overrideWithValue(Duration.zero),
          ],
          child: MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            theme: AppTheme.light(AppAccent.teal),
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: scale,
              maxScaleFactor: scale,
              child: child!,
            ),
            home: const Scaffold(
              body: SingleChildScrollView(child: AppUpdateSection()),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('profile-check-update')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('app-update-download')));
      await tester.pumpAndSettle();
    }

    testWidgets('a broken line is told as one and can be continued', (
      tester,
    ) async {
      final line = _Line([
        _Try(20),
        _Try(0),
        _Try(0),
        _Try(0),
        _Try(10, _End.whole),
      ]);
      await open(tester, line);

      expect(find.textContaining('Связь прервалась'), findsOneWidget);
      expect(find.textContaining('Сервер недоступен'), findsNothing);
      expect(find.text('Продолжить'), findsOneWidget);

      await tester.tap(find.byKey(const Key('app-update-retry')));
      await tester.pumpAndSettle();

      expect(line.startedFrom.last, 20);
      expect(find.byKey(const Key('app-update-handed-over')), findsOneWidget);
    });

    testWidgets('no room on the phone is not the server either', (
      tester,
    ) async {
      await open(tester, _Line([_Try(0, _End.noRoom)]));

      expect(find.textContaining('Не удалось сохранить'), findsOneWidget);
      expect(find.textContaining('Сервер'), findsNothing);
    });

    testWidgets('a server that was never reached is told as one', (
      tester,
    ) async {
      await open(tester, _Line([_Try(0), _Try(0), _Try(0)]));

      expect(find.textContaining('Сервер недоступен'), findsOneWidget);
      expect(find.text('Повторить'), findsOneWidget);
    });

    for (final language in ['ru', 'uk', 'en', 'de']) {
      testWidgets('the message fits a small phone in $language', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await open(
          tester,
          _Line([_Try(20), _Try(0), _Try(0), _Try(0)]),
          locale: Locale(language),
          scale: 2,
        );

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('app-update-failed')), findsOneWidget);
      });
    }
  });
}

/// How one try to download ends.
enum _End { whole, broken, timeout, signedOut, nonsense, noRoom }

final class _Try {
  const _Try(this.bytes, [this.end = _End.broken]);

  final int bytes;
  final _End end;
}

final class _Line implements FinanceEntryRepositoryClient {
  _Line(List<_Try> tries) : _tries = List.of(tries);

  final List<_Try> _tries;

  /// What was already on the phone when each try began.
  final List<int> startedFrom = [];
  Completer<void>? gate;
  AppRelease? offered;

  @override
  Future<FinanceEntryResult<AppUpdateManifest>> readAppUpdate() async =>
      FinanceEntrySuccess(
        requestId: 'req_synthetic',
        value: AppUpdateManifest.fromJson({
          'schemaVersion': '1',
          'release': {
            'versionCode': offered!.versionCode,
            'versionName': offered!.versionName,
            'sizeBytes': offered!.sizeBytes,
            'sha256': offered!.sha256,
            'notes': null,
            'publishedAt': '2026-12-24T22:00:00Z',
          },
        }),
      );

  @override
  Future<FinanceEntryResult<void>> downloadAppRelease({
    required String savePath,
    required void Function(int received, int total) onProgress,
  }) async {
    final file = File(savePath);
    final from = file.existsSync() ? file.lengthSync() : 0;
    startedFrom.add(from);
    if (_tries.isEmpty) fail('It was asked for once more than the script has.');
    final next = _tries.removeAt(0);
    if (next.bytes > 0) {
      file.writeAsBytesSync(
        _package.sublist(from, from + next.bytes),
        mode: FileMode.append,
      );
      onProgress(from + next.bytes, _package.length);
    }
    await gate?.future;
    final kind = switch (next.end) {
      _End.whole => null,
      _End.broken => FinanceEntryFailureKind.offline,
      _End.timeout => FinanceEntryFailureKind.timeout,
      _End.signedOut => FinanceEntryFailureKind.unauthenticated,
      _End.nonsense => FinanceEntryFailureKind.malformedResponse,
      _End.noRoom => FinanceEntryFailureKind.localStorage,
    };
    return kind == null
        ? const FinanceEntrySuccess<void>(
            requestId: 'req_synthetic',
            value: null,
          )
        : FinanceEntryFailureResult<void>(
            FinanceEntryFailure(kind: kind, requestId: 'req_synthetic'),
          );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Installer implements AppUpdateInstaller {
  _Installer(this._folder, {this.checks = true});

  final Directory _folder;

  /// Reading a file takes real time, which a widget test does not have.
  final bool checks;
  final List<File> installed = [];

  @override
  Future<bool> canInstall() async => true;

  @override
  Future<Directory> downloadDirectory() async => _folder;

  @override
  Future<bool> matchesDigest({required File file, required String sha256}) =>
      checks
      ? const PlatformAppUpdateInstaller().matchesDigest(
          file: file,
          sha256: sha256,
        )
      : Future.value(true);

  @override
  Future<void> install(File package) async {
    expect(package.existsSync(), isTrue);
    installed.add(package);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
