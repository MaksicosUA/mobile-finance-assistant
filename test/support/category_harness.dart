import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_finance_assistant/app/settings/app_settings.dart';
import 'package:mobile_finance_assistant/app/settings/app_settings_controller.dart';
import 'package:mobile_finance_assistant/app/theme/app_theme.dart';
import 'package:mobile_finance_assistant/core/network/api_config.dart';
import 'package:mobile_finance_assistant/core/platform/finance_capture_context.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/finance_entry_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/application/operation_sync_controller.dart';
import 'package:mobile_finance_assistant/features/finance_entry/domain/finance_entry_models.dart';
import 'package:mobile_finance_assistant/features/finance_entry/presentation/category_management_page.dart';
import 'package:mobile_finance_assistant/features/finance_entry/presentation/finance_entry_page.dart';
import 'package:mobile_finance_assistant/features/finance_entry/presentation/operation_history_page.dart';
import 'package:mobile_finance_assistant/features/home/application/home_controller.dart';
import 'package:mobile_finance_assistant/features/home/data/home_repository.dart';
import 'package:mobile_finance_assistant/l10n/generated/app_localizations.dart';

import 'category_server.dart';

/// Drives the real screens over a [CategoryServer], by what a person does.
class CategoryRobot {
  CategoryRobot(this.tester, this.server);

  final WidgetTester tester;
  final CategoryServer server;

  /// What was delivered as recorded.
  final List<FinanceOperationDraft> recorded = [];

  /// The connection is gone at the moment of delivery.
  bool deliversLater = false;

  AppLocalizations get l10n =>
      AppLocalizations.of(tester.element(find.byType(Scaffold).first));

  ProviderContainer get container =>
      ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));

  Future<void> openEntry({
    Locale locale = const Locale('ru'),
    Size size = const Size(390, 2400),
    double textScale = 1,
  }) => _pump(
    Scaffold(
      body: FinanceEntryPage(onBackHome: () {}, onSignInRequested: () {}),
    ),
    locale: locale,
    size: size,
    textScale: textScale,
  );

  Future<void> openCategories({
    Locale locale = const Locale('ru'),
    Size size = const Size(390, 1800),
    double textScale = 1,
  }) => _pump(
    CategoryManagementPage(onSignInRequested: () async {}),
    locale: locale,
    size: size,
    textScale: textScale,
  );

  Future<void> openCorrection() async {
    await _pump(
      OperationHistoryPage(onSignInRequested: () async {}),
      locale: const Locale('ru'),
      size: const Size(390, 1800),
      textScale: 1,
    );
    await tap(const Key('history-row-$syntheticOperationId'));
    await tap(const Key('history-detail-correct'));
  }

  Future<void> _pump(
    Widget home, {
    required Locale locale,
    required Size size,
    required double textScale,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          initialAppSettingsProvider.overrideWithValue(const AppSettings()),
          financeEntryRepositoryProvider.overrideWithValue(server),
          financeEntryClockProvider.overrideWithValue(
            () => DateTime.utc(2026, 7, 29, 10),
          ),
          financeCommandIdFactoryProvider.overrideWithValue(
            () => 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          ),
          financeCaptureContextSourceProvider.overrideWithValue(
            const _FixedCapture(),
          ),
          homeRepositoryProvider.overrideWithValue(_LaggingHome()),
          acceptedWriteHomeDelayProvider.overrideWithValue((_) async {}),
          operationDeliveryCoordinatorProvider.overrideWithValue(
            _Delivery(this),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: AppTheme.light(AppAccent.teal),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  Future<void> type(Key key, String text) async {
    await tester.enterText(find.byKey(key), text);
    await tester.pumpAndSettle();
  }

  /// Writes a sentence and has it read.
  Future<void> say(String sentence) async {
    await type(const Key('operation-sentence'), sentence);
    await tap(const Key('operation-sentence-parse'));
  }

  Future<void> openPicker() async {
    await tap(const Key('operation-category-picker'));
  }

  /// Chooses a category of the list by hand.
  Future<void> pick(String name) async {
    await openPicker();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
  }

  /// Opens the creation of a category from the list.
  Future<void> startCreating([String? name]) async {
    await openPicker();
    await tester.tap(find.text(l10n.categoryPickerCreate).last);
    await tester.pumpAndSettle();
    if (name != null) await type(const Key('create-category-name'), name);
  }

  Future<void> create(String name) async {
    await startCreating(name);
    await tap(const Key('create-category-submit'));
  }

  Future<void> review() => tap(const Key('operation-evaluate'));

  Future<void> record() async {
    await review();
    await tap(const Key('finance-confirm'));
  }

  bool shows(Key key) => find.byKey(key).evaluate().isNotEmpty;

  String text(Key key) => tester
      .widgetList<Text>(
        find.descendant(of: find.byKey(key), matching: find.byType(Text)),
      )
      .map((text) => text.data ?? '')
      .join(' ');

  String field(Key key) =>
      tester.widget<TextFormField>(find.byKey(key)).controller?.text ?? '';

  /// What the list shows as chosen.
  String? get chosen {
    final picker = find.byKey(const Key('operation-category-picker'));
    final state = tester.state<FormFieldState<String?>>(picker);
    for (final category in server.categories) {
      if (category.id == state.value) return category.name;
    }
    return state.value;
  }

  bool isWordSelected(String word) => tester
      .widget<FilterChip>(find.byKey(Key('suggested-word-$word')))
      .selected;

  List<String> get offeredWords => [
    for (final chip in tester.widgetList<FilterChip>(find.byType(FilterChip)))
      (chip.label as Text).data!,
  ];
}

final class _Delivery implements OperationDeliveryCoordinator {
  _Delivery(this.robot);

  final CategoryRobot robot;

  @override
  Future<OperationDeliveryResult> enqueueAndSynchronize({
    required String expectedPrincipalScopeId,
    required FinanceOperationCommitCommand command,
    void Function(FinanceOperationCommit commit)? onAccepted,
  }) async {
    if (robot.deliversLater) return const OperationDeliveryQueued(code: null);
    final draft = command.review.draft;
    robot.recorded.add(draft);
    final commit = FinanceOperationCommit(
      idempotentReplay: false,
      operation: CommittedFinanceOperation(
        operationId: syntheticOperationId,
        userId: syntheticAccount.userId,
        commandId: draft.commandId,
        type: draft.type,
        amount: draft.amount,
        currency: draft.currency,
        accountId: draft.accountId,
        category: draft.category,
        categoryId: draft.categoryId,
        merchant: draft.merchant,
        capturedAt: draft.capturedAt,
        capturedTimezone: draft.capturedTimezone,
        sourceExpression: draft.sourceExpression,
        dateResolverVersion: draft.dateResolverVersion,
        occurredOn: draft.occurredOn,
        occurredAt: draft.occurredAt,
        source: draft.source,
        confirmedAt: command.confirmedAt,
        createdAt: command.confirmedAt,
      ),
    );
    onAccepted?.call(commit);
    return OperationDeliveryAccepted(
      commit: commit,
      homeStatus: AcceptedWriteHomeConvergenceResult.projectionDelayed,
    );
  }
}

final class _FixedCapture implements FinanceCaptureContextSource {
  const _FixedCapture();

  @override
  Future<FinanceCaptureContext> capture({
    required String canonicalTimezone,
  }) async => FinanceCaptureContext.fromPlatformValue({
    'capturedAtUtc': '2026-07-29T10:00:00.000Z',
    'osTimezone': configuredHomeApiTimezone,
    'osLocalDate': '2026-07-29',
    'canonicalTimezone': configuredHomeApiTimezone,
    'canonicalLocalDate': '2026-07-29',
  }, expectedCanonicalTimezone: configuredHomeApiTimezone);
}

final class _LaggingHome implements HomeRepository, HomeCacheInvalidator {
  @override
  Future<HomeRepositoryResult> fetchHome({bool forceRefresh = false}) async =>
      const HomeFailureResult(
        type: HomeFailureType.serviceUnavailable,
        requestId: 'req_synthetic',
      );

  @override
  Future<void> invalidateHomeCache() async {}
}
