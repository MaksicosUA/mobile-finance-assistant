import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/app_version.dart';
import '../../auth/application/auth_controller.dart';
import '../../finance_entry/application/finance_entry_controller.dart';
import '../../finance_entry/data/download_pieces.dart';
import '../../finance_entry/data/finance_entry_repository.dart';
import '../../finance_entry/domain/finance_entry_models.dart';
import '../../finance_entry/domain/finance_entry_result.dart';
import '../data/app_update_installer.dart';
import '../data/app_update_schedule_store.dart';
import '../data/downloaded_updates.dart';
import 'app_update_state.dart';

export 'app_update_state.dart';

/// The Android `versionCode` this build was delivered as.
///
/// A provider rather than a direct read so a test can state which build it is
/// pretending to be: a `flutter test` carries no delivery define and would
/// otherwise always be "nothing to compare against".
final installedVersionCodeProvider = Provider<int?>(
  (ref) => installedVersionCode,
);

/// How many tries in a row may bring nothing before a download gives up.
const int silentTriesAllowed = 3;

/// The breath taken before a broken download goes on.
final updateRetryPauseProvider = Provider<Duration>(
  (ref) => const Duration(seconds: 2),
);

/// The clock the weekly interval is measured against.
final updateClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// Clears the packages of updates that are already installed, once per start.
///
/// It needs no account and has nothing to tell anyone: a folder that cannot be
/// read is tried again at the next start (issue 0016).
final installedPackagesCleanupProvider = FutureProvider<void>((ref) async {
  final installed = ref.watch(installedVersionCodeProvider);
  try {
    removeInstalledPackages(
      await ref.watch(appUpdateInstallerProvider).downloadDirectory(),
      installedVersionCode: installed,
    );
  } on Object {
    return;
  }
});

final appUpdateControllerProvider =
    NotifierProvider.autoDispose<AppUpdateController, AppUpdateState>(
      AppUpdateController.new,
    );

/// Checks for a newer build and hands it to the system installer (ADR 0026).
///
/// Nothing here runs on its own. There is no periodic check and none on
/// launch: the person who wants an update is the person who pressed the
/// button, and an update prompt appearing over someone's finances because a
/// timer expired is the app interrupting rather than answering.
class AppUpdateController extends Notifier<AppUpdateState> {
  bool _busy = false;
  Duration _pause = Duration.zero;

  FinanceEntryRepositoryClient get _repository =>
      ref.read(financeEntryRepositoryProvider);

  AppUpdateInstaller get _installer => ref.read(appUpdateInstallerProvider);

  @override
  AppUpdateState build() {
    ref.watch(authAccountEpochProvider);
    _busy = false;
    _pause = ref.watch(updateRetryPauseProvider);
    return const AppUpdateIdle();
  }

  /// Asks the server at most once a week, at start-up, and says nothing
  /// unless it has something to say.
  ///
  /// A quiet check that finds nothing leaves the screen exactly as it was: the
  /// person did not ask, so they are not told. A failure is silent for the same
  /// reason, and the timestamp advances only on success — a week offline must
  /// not consume the week's check.
  Future<void> checkIfDue() async {
    if (_busy) return;
    if (ref.read(authControllerProvider) is! AuthSignedIn) return;
    final store = ref.read(appUpdateScheduleStoreProvider);
    final now = ref.read(updateClockProvider)();
    try {
      final last = await store.lastCheckedAt();
      if (last != null && now.toUtc().difference(last) < updateCheckInterval) {
        return;
      }
    } on Object {
      return;
    }
    if (!ref.mounted) return;

    _busy = true;
    try {
      final result = await ref
          .read(financeEntryRepositoryProvider)
          .readAppUpdate();
      if (!ref.mounted) return;
      if (result case FinanceEntrySuccess(:final value)) {
        await store.recordCheckedAt(now);
        if (!ref.mounted) return;
        final derived = _stateFor(value.release);
        // Only an actual update is worth interrupting the screen's own state
        // for; "up to date" is an answer to a question nobody asked.
        if (derived is AppUpdateAvailable) state = derived;
      }
    } on Object {
      return;
    } finally {
      _busy = false;
    }
  }

  Future<void> check() async {
    if (_busy) return;
    _busy = true;
    state = const AppUpdateChecking();
    try {
      final result = await _repository.readAppUpdate();
      if (!ref.mounted) return;
      switch (result) {
        case FinanceEntrySuccess(:final value):
          state = _stateFor(value.release);
        case FinanceEntryFailureResult(:final failure):
          state = AppUpdateFailed(_reasonFor(failure));
      }
    } on Object {
      if (ref.mounted) {
        state = const AppUpdateFailed(AppUpdateFailureReason.unreachable);
      }
    } finally {
      _busy = false;
    }
  }

  /// Brings the offered build down, verifies it, and opens the installer.
  ///
  /// It starts from whatever is on the phone already. A verified package is
  /// only offered again: Android reads it on its own schedule, and fetching it
  /// anew would pull it out from under the open installer (issue 0010). A part
  /// is continued, by this call as long as the line brings anything, and by the
  /// next one after that (issue 0017).
  Future<void> downloadAndInstall(AppRelease release) async {
    if (_busy) return;
    _busy = true;
    try {
      if (!await _installer.canInstall()) {
        // Nothing is downloaded until the permission exists: tens of megabytes
        // fetched to then be refused are a waste of someone's data.
        if (ref.mounted) state = AppUpdateNeedsPermission(release);
        return;
      }
      final directory = await _installer.downloadDirectory();
      if (!ref.mounted) return;
      final package = File('${directory.path}/${release.versionName}.apk');
      final part = File('${package.path}.part');
      _showReceived(release, receivedBytes(part));

      if (!await _isPublished(package, release)) {
        if (!ref.mounted) return;
        final failed = await _bring(release, part);
        if (!ref.mounted) return;
        if (failed != null) {
          state = failed;
          return;
        }
        if (!await _isPublished(part, release)) {
          // What does not match what was published is deleted rather than
          // offered: the installer would only refuse it after another dialog.
          discardDownload(part);
          if (ref.mounted) {
            state = AppUpdateFailed(
              AppUpdateFailureReason.corruptedDownload,
              release: release,
            );
          }
          return;
        }
        // Takes the place of a package that did not match, if there was one.
        part.renameSync(package.path);
      }
      if (!ref.mounted) return;

      await _installer.install(package);
      if (ref.mounted) state = AppUpdateHandedToInstaller(release);
    } on AppUpdateInstallFailed {
      if (ref.mounted) {
        state = AppUpdateFailed(
          AppUpdateFailureReason.installerUnavailable,
          release: release,
        );
      }
    } on FileSystemException {
      // The pieces are here and could not be put together.
      if (ref.mounted) {
        state = AppUpdateFailed(
          AppUpdateFailureReason.storageUnavailable,
          release: release,
        );
      }
    } on Object {
      if (ref.mounted) {
        state = AppUpdateFailed(
          AppUpdateFailureReason.unreachable,
          release: release,
        );
      }
    } finally {
      _busy = false;
    }
  }

  /// Fills [part] until it is as long as the release, or says why it is not.
  Future<AppUpdateFailed?> _bring(AppRelease release, File part) async {
    if (receivedBytes(part) > release.sizeBytes) discardDownload(part);
    // Pieces that lie next to each other may be all that is needed.
    joinPieces(part);
    var silent = 0;
    while (_lengthOf(part) < release.sizeBytes) {
      final before = receivedBytes(part);
      final result = await _repository.downloadAppRelease(
        savePath: part.path,
        onProgress: (received, _) => _showReceived(release, received),
      );
      if (result is! FinanceEntryFailureResult<void>) return null;
      final received = receivedBytes(part);
      final reason = _reasonFor(result.failure);
      silent = received > before ? 0 : silent + 1;
      if (reason != AppUpdateFailureReason.unreachable ||
          silent == silentTriesAllowed) {
        return AppUpdateFailed(
          reason == AppUpdateFailureReason.unreachable && received > 0
              ? AppUpdateFailureReason.interrupted
              : reason,
          release: release,
          receivedBytes: received,
        );
      }
      await Future<void>.delayed(_pause);
      if (!ref.mounted) return null;
    }
    return null;
  }

  void _showReceived(AppRelease release, int receivedBytes) {
    if (!ref.mounted) return;
    state = AppUpdateDownloading(
      release: release,
      receivedBytes: receivedBytes,
    );
  }

  Future<bool> _isPublished(File file, AppRelease release) async =>
      file.existsSync() &&
      await _installer.matchesDigest(file: file, sha256: release.sha256);

  static int _lengthOf(File file) => file.existsSync() ? file.lengthSync() : 0;

  Future<void> openPermissionSettings() async {
    await _installer.openPermissionSettings();
  }

  AppUpdateState _stateFor(AppRelease? release) {
    final installed = ref.read(installedVersionCodeProvider);
    if (release == null) return const AppUpdateUpToDate();
    // A development build carries no version code, so there is nothing to
    // compare against and nothing to offer.
    if (installed == null) return const AppUpdateUpToDate();
    return release.isNewerThan(installed)
        ? AppUpdateAvailable(release)
        : const AppUpdateUpToDate();
  }

  static AppUpdateFailureReason _reasonFor(FinanceEntryFailure failure) {
    if (failure.kind == FinanceEntryFailureKind.unauthenticated ||
        failure.kind == FinanceEntryFailureKind.unauthorized ||
        failure.kind == FinanceEntryFailureKind.sessionChanged) {
      return AppUpdateFailureReason.authenticationRequired;
    }
    return switch (failure.kind) {
      FinanceEntryFailureKind.offline ||
      FinanceEntryFailureKind.timeout => AppUpdateFailureReason.unreachable,
      FinanceEntryFailureKind.localStorage =>
        AppUpdateFailureReason.storageUnavailable,
      _ => AppUpdateFailureReason.serverUnavailable,
    };
  }
}
