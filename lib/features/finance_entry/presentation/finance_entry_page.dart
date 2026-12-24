import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/settings/app_settings_controller.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_tokens.dart';
import '../../../core/network/api_config.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../auth/application/auth_controller.dart';
import '../../home/domain/home_snapshot.dart';
import '../../home/presentation/money_formatter.dart';
import '../application/category_catalogue_controller.dart';
import '../application/category_learning_controller.dart';
import '../application/finance_entry_controller.dart';
import '../application/text_entry_controller.dart';
import '../domain/finance_entry_models.dart';
import '../domain/finance_entry_result.dart';
import '../../transfers/presentation/transfer_page.dart';
import '../../voice_entry/application/voice_entry_controller.dart';
import '../../voice_entry/application/waiting_phrases_controller.dart';
import '../../voice_entry/domain/waiting_phrase.dart';
import '../../wallets/presentation/currency_sheet.dart';
import 'widgets/category_learning_card.dart';
import 'widgets/category_picker.dart';
import 'widgets/create_category_sheet.dart';

class FinanceEntryPage extends ConsumerStatefulWidget {
  const FinanceEntryPage({
    super.key,
    required this.onBackHome,
    required this.onSignInRequested,
    this.deliveryLocked = false,
    this.focusSentence = false,
  });

  final VoidCallback onBackHome;
  final VoidCallback onSignInRequested;
  final bool deliveryLocked;

  /// Opened from Home's entry action: land in the sentence field with the
  /// keyboard up, so recording something takes one tap and one line.
  final bool focusSentence;

  @override
  ConsumerState<FinanceEntryPage> createState() => _FinanceEntryPageState();
}

class _FinanceEntryPageState extends ConsumerState<FinanceEntryPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(financeEntryControllerProvider.notifier).load();
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(authAccountEpochProvider, (previous, next) {
      if (previous == null || previous == next) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(financeEntryControllerProvider.notifier).load();
        }
      });
    });
    final state = ref.watch(financeEntryControllerProvider);
    final privacy = ref.watch(appSettingsControllerProvider).privacyMode;
    final l10n = AppLocalizations.of(context);

    return SafeArea(
      bottom: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSizes.screenMaxWidth),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  0,
                ),
                child: Row(
                  children: [
                    IconButton.outlined(
                      key: const Key('finance-entry-back'),
                      onPressed: widget.onBackHome,
                      tooltip: l10n.backHome,
                      icon: const Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        l10n.financeEntryTitle,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  key: const Key('finance-entry-page'),
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: _FinanceEntryBody(
                    state: state,
                    privacyEnabled: privacy,
                    focusSentence: widget.focusSentence,
                    deliveryLocked: widget.deliveryLocked,
                    onBackHome: widget.onBackHome,
                    onSignInRequested: widget.onSignInRequested,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FinanceEntryBody extends ConsumerWidget {
  const _FinanceEntryBody({
    required this.state,
    required this.privacyEnabled,
    required this.focusSentence,
    required this.deliveryLocked,
    required this.onBackHome,
    required this.onSignInRequested,
  });

  final FinanceEntryState state;
  final bool privacyEnabled;
  final bool focusSentence;
  final bool deliveryLocked;
  final VoidCallback onBackHome;
  final VoidCallback onSignInRequested;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(financeEntryControllerProvider.notifier);
    return switch (state) {
      FinanceEntryLoading() => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
        child: Semantics(
          label: l10n.financeEntryLoading,
          child: const Center(child: CircularProgressIndicator()),
        ),
      ),
      FinanceEntryLoadFailure(:final failure) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FailureCard(
            failure: failure,
            title: l10n.financeEntryLoadFailed,
            onRetry: controller.load,
          ),
          // Spoken a moment ago and not yet read: say whether the words are
          // safe, since this screen cannot show them (ADR 0032).
          if (ref.watch(spokenSentenceProvider) case final heard?) ...[
            const SizedBox(height: AppSpacing.md),
            heard.kept == null
                ? _StatusMessage(
                    key: const Key('spoken-sentence-not-kept'),
                    icon: Icons.error_outline_rounded,
                    message: l10n.spokenSentenceNotKept,
                  )
                : _StatusMessage(
                    key: const Key('spoken-sentence-kept'),
                    icon: Icons.schedule_send_outlined,
                    message: l10n.spokenSentenceKept,
                  ),
          ],
        ],
      ),
      FinanceEntryAuthenticationRequired() => _MessageCard(
        key: const Key('finance-auth-required'),
        icon: Icons.lock_outline_rounded,
        title: l10n.authExpiredTitle,
        description: l10n.authExpiredDescription,
        actionLabel: l10n.signInAgainAction,
        onAction: onSignInRequested,
      ),
      FinanceAccountEditing() => _AccountForm(
        key: const ValueKey('account-form'),
        state: state as FinanceAccountEditing,
        privacyEnabled: privacyEnabled,
        onSubmit: controller.evaluateAccount,
      ),
      FinanceAccountReviewing() => _AccountReview(
        state: state as FinanceAccountReviewing,
        privacyEnabled: privacyEnabled,
        onEdit: controller.editAccount,
        onConfirm: controller.confirmAccount,
      ),
      FinanceOperationEditing() => _OperationForm(
        key: const ValueKey('operation-form'),
        state: state as FinanceOperationEditing,
        privacyEnabled: privacyEnabled,
        focusSentence: focusSentence,
        onSubmit: controller.evaluateOperation,
        onSelectAccount: controller.selectAccount,
      ),
      FinanceOperationReviewing() => _OperationReview(
        state: state as FinanceOperationReviewing,
        privacyEnabled: privacyEnabled,
        onEdit: controller.editOperation,
        onConfirm: controller.confirmOperation,
      ),
      FinanceOperationAccepted() => _AcceptedOperation(
        state: state as FinanceOperationAccepted,
        onBackHome: onBackHome,
        onAddAnother: deliveryLocked ? null : controller.addAnotherOperation,
      ),
      FinanceOperationQueued(:final authenticationRequired) =>
        _OperationDeliveryCard(
          cardKey: const Key('operation-queued'),
          icon: Icons.cloud_upload_outlined,
          title: l10n.operationQueuedTitle,
          description: authenticationRequired
              ? l10n.operationQueuedAuthDescription
              : l10n.operationQueuedDescription,
          primaryLabel: authenticationRequired
              ? l10n.signInAgainAction
              : l10n.backHome,
          onPrimary: authenticationRequired ? onSignInRequested : onBackHome,
          onAddAnother: deliveryLocked ? null : controller.addAnotherOperation,
        ),
      FinanceOperationAlreadySynced() => _OperationDeliveryCard(
        cardKey: const Key('operation-already-synced'),
        icon: Icons.verified_outlined,
        title: l10n.operationAlreadySyncedTitle,
        description: l10n.operationAlreadySyncedDescription,
        primaryLabel: l10n.backHome,
        onPrimary: onBackHome,
        onAddAnother: deliveryLocked ? null : controller.addAnotherOperation,
      ),
      FinanceOperationDeliveryAttention(:final issue) => _OperationDeliveryCard(
        cardKey: const Key('operation-delivery-attention'),
        icon: Icons.report_gmailerrorred_rounded,
        title: l10n.operationAttentionTitle,
        description: _deliveryIssueMessage(l10n, issue),
        primaryLabel: l10n.backHome,
        onPrimary: onBackHome,
        onAddAnother:
            deliveryLocked ||
                issue == FinanceOperationDeliveryIssue.securityBlocked
            ? null
            : controller.addAnotherOperation,
      ),
    };
  }
}

class _AccountForm extends StatefulWidget {
  const _AccountForm({
    super.key,
    required this.state,
    required this.privacyEnabled,
    required this.onSubmit,
  });

  final FinanceAccountEditing state;
  final bool privacyEnabled;
  final ValueChanged<AccountSetupInput> onSubmit;

  @override
  State<_AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<_AccountForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _balanceController;
  late DateTime _openingDate;
  String? _currency;
  bool _validateContinuously = false;

  @override
  void initState() {
    super.initState();
    _currency = widget.state.initialInput.currency;
    _nameController = TextEditingController(
      text: widget.state.initialInput.name,
    );
    _balanceController = TextEditingController(
      text: widget.state.initialInput.openingBalance,
    );
    _openingDate = widget.state.initialInput.openingBalanceOn;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Form(
      key: _formKey,
      autovalidateMode: _validateContinuously
          ? AutovalidateMode.onUserInteraction
          : AutovalidateMode.disabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Intro(
            icon: Icons.account_balance_wallet_outlined,
            title: l10n.accountSetupTitle,
            description: l10n.accountSetupDescription,
          ),
          if (widget.state.failure != null ||
              widget.state.issues.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            _FinanceMessage(
              failure: widget.state.failure,
              issues: widget.state.issues,
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          TextFormField(
            key: const Key('account-name'),
            controller: _nameController,
            enabled: !widget.state.isSubmitting,
            maxLength: 100,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: l10n.accountNameField,
              hintText: l10n.accountNameHint,
              counterText: '',
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? l10n.accountNameRequired
                : null,
          ),
          const SizedBox(height: AppSpacing.sm),
          _CurrencyField(
            value: _currency,
            enabled: !widget.state.isSubmitting,
            onChanged: (value) => setState(() => _currency = value),
          ),
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            key: const Key('opening-balance'),
            controller: _balanceController,
            enabled: !widget.state.isSubmitting,
            obscureText: widget.privacyEnabled,
            enableSuggestions: false,
            autocorrect: false,
            enableInteractiveSelection: !widget.privacyEnabled,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            inputFormatters: [LengthLimitingTextInputFormatter(40)],
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: l10n.openingBalanceField,
              suffixText: _currency,
              helperText: l10n.openingBalanceHelp,
            ),
            validator: (value) {
              try {
                normalizeMoneyInput(value ?? '', allowNegative: true);
                return null;
              } on FormatException {
                return l10n.moneyInputInvalid;
              }
            },
          ),
          const SizedBox(height: AppSpacing.md),
          _DateField(
            key: const Key('opening-date'),
            label: l10n.openingBalanceDateField,
            value: _openingDate,
            firstDate: DateTime(1900),
            lastDate: widget.state.latestOpeningDate,
            enabled: !widget.state.isSubmitting,
            onChanged: (value) => setState(() => _openingDate = value),
          ),
          const SizedBox(height: AppSpacing.md),
          _InfoRow(
            label: l10n.canonicalTimezoneLabel,
            value: configuredHomeApiTimezone,
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(
            key: const Key('account-evaluate'),
            onPressed: widget.state.isSubmitting ? null : _submit,
            child: widget.state.isSubmitting
                ? const _ButtonProgress()
                : Text(l10n.continueToReviewAction),
          ),
        ],
      ),
    );
  }

  void _submit() {
    setState(() => _validateContinuously = true);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    widget.onSubmit(
      AccountSetupInput(
        name: _nameController.text,
        currency: _currency,
        openingBalance: _balanceController.text,
        openingBalanceOn: _openingDate,
      ),
    );
  }
}

/// The first wallet's currency. It settles the profile and cannot be changed
/// afterwards, so the field says so and the form will not go on without one.
class _CurrencyField extends StatelessWidget {
  const _CurrencyField({
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final String? value;
  final bool enabled;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FormField<String>(
      initialValue: value,
      validator: (chosen) =>
          chosen == null ? l10n.accountCurrencyRequired : null,
      builder: (field) {
        final chosen = field.value;
        return Semantics(
          button: true,
          enabled: enabled,
          child: InkWell(
            key: const Key('account-currency'),
            onTap: enabled
                ? () async {
                    final picked = await showCurrencySheet(context);
                    if (picked == null) return;
                    field.didChange(picked);
                    onChanged(picked);
                  }
                : null,
            child: InputDecorator(
              isEmpty: chosen == null,
              decoration: InputDecoration(
                labelText: l10n.walletCurrencyField,
                helperText: l10n.accountCurrencyHelp,
                helperMaxLines: 4,
                errorText: field.errorText,
                enabled: enabled,
                suffixIcon: const Icon(Icons.expand_more_rounded),
              ),
              child: chosen == null
                  ? null
                  : Text('${l10n.currencyName(chosen)} · $chosen'),
            ),
          ),
        );
      },
    );
  }
}

class _OperationForm extends ConsumerStatefulWidget {
  const _OperationForm({
    super.key,
    required this.state,
    required this.privacyEnabled,
    required this.focusSentence,
    required this.onSubmit,
    required this.onSelectAccount,
  });

  final FinanceOperationEditing state;
  final bool privacyEnabled;
  final bool focusSentence;
  final ValueChanged<OperationEntryInput> onSubmit;
  final bool Function(FinanceAccount, OperationEntryInput) onSelectAccount;

  @override
  ConsumerState<_OperationForm> createState() => _OperationFormState();
}

class _OperationFormState extends ConsumerState<_OperationForm> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _amountController;
  late final TextEditingController _categoryController;
  late final TextEditingController _merchantController;
  late final TextEditingController _sentenceController;
  final FocusNode _sentenceFocus = FocusNode();
  late FinanceOperationType _type;
  late DateTime _occurredOn;
  CategoryChoice _categoryChoice = const CategoryUnset();

  /// Whether the category now showing was filled by a parsed sentence rather
  /// than chosen by the person.
  ///
  /// The two must be told apart: a sentence that matches nothing has to
  /// withdraw what an earlier sentence put there, or the card keeps asserting
  /// a category the words no longer support (issue 0011). A deliberate choice
  /// is not the parser's to undo.
  bool _categoryFilledBySentence = false;

  /// What the sentence was last read as, for the category its words reach in
  /// the other direction. Correcting the direction is not a reason to choose
  /// the category all over again.
  OperationProposal? _proposal;

  /// The words [_proposal] was read from. The field may have moved on.
  String? _sentenceRead;

  /// The sentence did not say which way the money went and the person has not
  /// either. Until they do nothing is selected and the form does not go on:
  /// letting the default stand is how a gift arrived as spending.
  bool _directionUnanswered = false;
  final _directionQuestionKey = GlobalKey();
  bool _validateContinuously = false;

  /// The wallet a sentence moved the form to, so the form can say that it did.
  /// Recording into another wallet than the one on screen is never done
  /// silently. Forgotten once the person chooses a wallet themselves.
  FinanceAccount? _walletChosenBySentence;

  /// The waiting phrase whose words are in the sentence field, if any.
  ///
  /// It is read as of the moment it was said, so «вчера» keeps meaning the day
  /// before it was said; correcting a misheard word does not change when it
  /// was said. Emptying the field lets it go: what is typed next is new.
  WaitingPhrase? _phraseInField;

  @override
  void initState() {
    super.initState();
    final input = widget.state.initialInput;
    _amountController = TextEditingController(text: input.amount);
    _categoryController = TextEditingController(text: input.category);
    _merchantController = TextEditingController(text: input.merchant);
    _sentenceController = TextEditingController()
      ..addListener(_releasePhraseWhenEmptied);
    _type = input.type;
    _occurredOn = input.occurredOn;
    // Back from the review: the category that was chosen is still chosen. Its
    // identifier is what counts, the list shows it by its own label.
    if (input.categoryId case final categoryId?) {
      _categoryChoice = CategoryFromCatalogue(
        FinanceCategory(
          categoryId: categoryId,
          name: input.category ?? '',
          direction: input.type,
          systemKey: null,
        ),
      );
      _categoryFilledBySentence = ref
          .read(categoryLearningControllerProvider.notifier)
          .wasFoundBySentence(categoryId);
    } else if ((input.category ?? '').isNotEmpty) {
      _categoryChoice = const CategoryFreeText();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // An empty form is a new entry, so the last sentence is not about it.
      if (input.amount.isEmpty) {
        ref.read(categoryLearningControllerProvider.notifier).begin();
      }
      ref.read(categoryCatalogueProvider.notifier).load();
      // Spoken on Home: the words are already here, so they are read at once
      // and no keyboard comes up over the card they fill (ADR 0031). Taken,
      // not peeked at, so a form rebuilt later does not read them again over
      // whatever the person has changed since.
      final spoken = ref.read(spokenSentenceProvider.notifier).take();
      if (spoken != null && spoken.text.isNotEmpty) {
        _sentenceController.text = spoken.text;
        setState(() => _phraseInField = spoken.kept);
        ref
            .read(textEntryControllerProvider.notifier)
            .parse(
              spoken.text,
              accountCurrency: widget.state.account.currency,
              phrase: spoken.kept,
            );
        return;
      }
      // Opened from Home's entry action: the keyboard belongs on the sentence,
      // not on the amount, because writing the sentence is the short way.
      if (widget.focusSentence) _sentenceFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _amountController.dispose();
    _categoryController.dispose();
    _merchantController.dispose();
    _sentenceController.dispose();
    _sentenceFocus.dispose();
    super.dispose();
  }

  void _releasePhraseWhenEmptied() {
    if (_phraseInField != null && _sentenceController.text.trim().isEmpty) {
      setState(() => _phraseInField = null);
    }
  }

  /// Puts a phrase said earlier into the field and reads it as of then.
  void _readWaitingPhrase(WaitingPhrase phrase) {
    _sentenceController.text = phrase.text;
    setState(() => _phraseInField = phrase);
    ref
        .read(textEntryControllerProvider.notifier)
        .parse(
          phrase.text,
          accountCurrency: widget.state.account.currency,
          phrase: phrase,
        );
  }

  /// Reads the sentence again as an exchange and opens the transfer screen
  /// with both sides filled in.
  ///
  /// A transfer is written by its own evaluate/commit pair, not by this form:
  /// an exchange is neither income nor expense, and forcing it through here
  /// would be the very thing that corrupted a month's totals (ADR 0029).
  Future<void> _openTransfer() async {
    final proposal = await ref
        .read(textEntryControllerProvider.notifier)
        .readTransfer(_sentenceController.text, phrase: _phraseInField);
    if (!mounted || proposal == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => TransferPage(proposal: proposal)),
    );
  }

  /// The one other wallet that keeps the currency a sentence's amount is in.
  ///
  /// Null when this wallet already keeps it, when none does, and when several
  /// do: which of two hryvnia wallets was meant is the person's to say. Null
  /// too when there is no amount to bring, because then nothing in the sentence
  /// needs another wallet.
  FinanceAccount? _walletFor(OperationProposal proposal) {
    if (proposal.amount == null ||
        proposal.gaps.contains(OperationParseGap.currencyNotUnderstood) ||
        proposal.gaps.contains(OperationParseGap.transferNotAnOperation) ||
        proposal.currency == widget.state.account.currency) {
      return null;
    }
    final keeping = [
      for (final wallet in widget.state.wallets)
        if (wallet.currency == proposal.currency) wallet,
    ];
    return keeping.length == 1 ? keeping.single : null;
  }

  /// Moves the form to the wallet the person picked.
  ///
  /// The amount a sentence read belongs to the sentence's currency, so it
  /// follows that currency and nothing else. It arrives when the chosen wallet
  /// is the first to keep it, and it leaves when the chosen wallet does not:
  /// carried across, «280 гривен» would sit in a field labelled € (issue 0007).
  /// What the person typed themselves is theirs and stays either way.
  void _chooseWallet(FinanceAccount wallet) {
    final proposal = _proposal;
    final read = proposal?.amount;
    final before = _amountController.text;
    if (proposal != null && read != null) {
      final fitsThere = _proposalFitsAccount(proposal, wallet.currency);
      if (fitsThere && before.trim().isEmpty) {
        _amountController.text = read;
      } else if (!fitsThere &&
          before == read &&
          _proposalFitsAccount(proposal, widget.state.account.currency)) {
        _amountController.clear();
      }
    }
    if (!widget.onSelectAccount(wallet, _currentInput())) {
      _amountController.text = before;
      return;
    }
    setState(() => _walletChosenBySentence = null);
  }

  /// Fills the form from a proposal. It fills fields and nothing else: the
  /// operation is still written by the ordinary confirm path below (ADR 0022).
  void _applyProposal(OperationProposal proposal) {
    // A sentence that names hryvnias is about the hryvnia wallet. When exactly
    // one wallet keeps that currency the form goes there, and says so.
    final wallet = _walletFor(proposal);
    final amountBefore = _amountController.text;
    setState(() {
      _proposal = proposal;
      _sentenceRead = _sentenceController.text;
      _walletChosenBySentence = wallet;
      _directionUnanswered = proposal.gaps.contains(
        OperationParseGap.directionNotClear,
      );
      _type = proposal.type;
      // A missing amount leaves whatever is already typed alone: the parser
      // reporting a gap must not erase the user's own correction.
      //
      // So does an amount this account cannot hold. «250 долларов» typed into
      // a field labelled € and confirmed is a wrong number recorded as fact,
      // and it is the reason this check exists: the parser reads the currency
      // and nothing used to look at what it said.
      final amount = proposal.amount;
      if (amount != null &&
          (wallet != null ||
              _proposalFitsAccount(proposal, widget.state.account.currency))) {
        _amountController.text = amount;
      }
      final occurredOn = DateTime.tryParse('${proposal.occurredOn}T00:00:00Z');
      if (occurredOn != null) _occurredOn = occurredOn;
      // Categories are typed by direction, so one chosen while the entry was
      // an expense cannot survive a sentence that turns it into income: the
      // picker would then hold a value its own list no longer offers.
      final previous = _categoryChoice;
      if (previous is CategoryFromCatalogue &&
          previous.category.direction != proposal.type) {
        _categoryChoice = const CategoryUnset();
        _categoryFilledBySentence = false;
      }
      _fillCategory(proposal.categoryId, proposal.type);
    });
    // After the fields are in place, so the move carries them along. If the
    // form could not move, the amount must not stay behind in the wrong unit.
    if (wallet != null && !widget.onSelectAccount(wallet, _currentInput())) {
      _amountController.text = amountBefore;
      setState(() => _walletChosenBySentence = null);
    }
  }

  /// Puts in the category a sentence reached, when this catalogue offers it.
  void _fillCategory(String? categoryId, FinanceOperationType direction) {
    final catalogue = ref.read(categoryCatalogueProvider.notifier);
    for (final category in catalogue.forDirection(direction)) {
      if (category.categoryId != categoryId) continue;
      _categoryChoice = CategoryFromCatalogue(category);
      _categoryFilledBySentence = true;
      _categoryController.clear();
      return;
    }
    // Unlike the amount, a category the parser filled is withdrawn when a later
    // sentence matches nothing: the person rewrote the words, and leaving the
    // old one would confirm an operation against a category the sentence
    // contradicts. What they chose by hand stays.
    if (_categoryFilledBySentence) {
      _categoryChoice = const CategoryUnset();
      _categoryFilledBySentence = false;
    }
  }

  Future<void> _createCategory() async {
    final made = await showCreateCategorySheet(
      context,
      direction: _type,
      offersCaption: true,
    );
    if (!mounted || made == null) return;
    setState(() {
      _categoryFilledBySentence = false;
      switch (made) {
        case CreatedCategory(:final category):
          _categoryChoice = CategoryFromCatalogue(category);
          _categoryController.clear();
        case CategoryCaption(:final text):
          _categoryChoice = const CategoryFreeText();
          _categoryController.text = text;
      }
    });
  }

  /// Sets the direction, whether by answering the question or by the switch.
  void _chooseDirection(FinanceOperationType type) {
    setState(() {
      _directionUnanswered = false;
      if (type == _type) return;
      _type = type;
      // Categories are typed by direction, so a selection made for an expense
      // cannot survive a switch to income — it would be submitted against the
      // wrong catalogue and rejected.
      if (_categoryChoice is CategoryFromCatalogue) {
        _categoryChoice = const CategoryUnset();
        _categoryFilledBySentence = false;
      }
      final proposal = _proposal;
      if (proposal != null && _categoryChoice is CategoryUnset) {
        _fillCategory(proposal.categoryIdFor(type), type);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = widget.state.account;
    final textEntry = ref.watch(textEntryControllerProvider);
    final waitingPhrases = ref
        .watch(waitingPhrasesProvider)
        .where((phrase) => phrase.id != _phraseInField?.id)
        .toList(growable: false);
    ref.listen<TextEntryState>(textEntryControllerProvider, (previous, next) {
      if (next is TextEntryParsed) _applyProposal(next.proposal);
    });
    return Form(
      key: _formKey,
      autovalidateMode: _validateContinuously
          ? AutovalidateMode.onUserInteraction
          : AutovalidateMode.disabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Intro(
            icon: Icons.edit_note_rounded,
            title: l10n.manualOperationTitle,
            description: l10n.manualOperationDescription,
          ),
          const SizedBox(height: AppSpacing.md),
          if (waitingPhrases.isNotEmpty) ...[
            _WaitingPhraseList(
              phrases: waitingPhrases,
              privacyEnabled: widget.privacyEnabled,
              enabled:
                  !widget.state.isSubmitting && textEntry is! TextEntryParsing,
              onRead: _readWaitingPhrase,
              onForget: (phrase) => unawaited(
                ref.read(waitingPhrasesProvider.notifier).forget(phrase.id),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          _SentenceField(
            controller: _sentenceController,
            focusNode: _sentenceFocus,
            state: textEntry,
            enabled: !widget.state.isSubmitting,
            accountCurrency: widget.state.account.currency,
            walletCurrencies: [
              for (final wallet in widget.state.wallets) wallet.currency,
            ],
            walletChosen: _walletChosenBySentence?.name,
            saidAt: _phraseInField?.saidAt,
            onParse: () => ref
                .read(textEntryControllerProvider.notifier)
                .parse(
                  _sentenceController.text,
                  accountCurrency: widget.state.account.currency,
                  phrase: _phraseInField,
                ),
            onOpenTransfer: () => unawaited(_openTransfer()),
            directionUnanswered: _directionUnanswered,
            directionQuestionKey: _directionQuestionKey,
            onChooseDirection: _chooseDirection,
          ),
          if (widget.state.accountCreated) ...[
            const SizedBox(height: AppSpacing.md),
            _StatusMessage(
              key: const Key('account-created-message'),
              icon: Icons.check_circle_outline_rounded,
              message: l10n.accountCreatedNotice,
            ),
          ],
          if (widget.state.failure != null ||
              widget.state.issues.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            _FinanceMessage(
              failure: widget.state.failure,
              issues: widget.state.issues,
              openingBalanceOn: account.openingBalanceOn,
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          _InfoRow(label: l10n.accountLabel, value: account.name),
          const SizedBox(height: AppSpacing.md),
          SegmentedButton<FinanceOperationType>(
            key: const Key('operation-type'),
            segments: [
              ButtonSegment(
                value: FinanceOperationType.expense,
                icon: const Icon(Icons.south_east_rounded),
                label: Text(l10n.operationExpense),
              ),
              ButtonSegment(
                value: FinanceOperationType.income,
                icon: const Icon(Icons.north_west_rounded),
                label: Text(l10n.operationIncome),
              ),
            ],
            selected: _directionUnanswered ? const {} : {_type},
            emptySelectionAllowed: _directionUnanswered,
            onSelectionChanged: widget.state.isSubmitting
                ? null
                : (values) => _chooseDirection(values.single),
          ),
          // Which wallet this goes in. Offered only when there is a choice:
          // one wallet needs no picker (ADR 0029).
          if (widget.state.wallets.length > 1) ...[
            const SizedBox(height: AppSpacing.md),
            DropdownButtonFormField<String>(
              key: const Key('operation-wallet'),
              initialValue: account.accountId,
              decoration: InputDecoration(labelText: l10n.operationWalletField),
              items: [
                for (final wallet in widget.state.wallets)
                  DropdownMenuItem(
                    value: wallet.accountId,
                    child: Text('${wallet.name} · ${wallet.currency}'),
                  ),
              ],
              onChanged: widget.state.isSubmitting
                  ? null
                  : (selected) {
                      if (selected == null) return;
                      _chooseWallet(
                        widget.state.wallets.firstWhere(
                          (wallet) => wallet.accountId == selected,
                        ),
                      );
                    },
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          TextFormField(
            key: const Key('operation-amount'),
            controller: _amountController,
            enabled: !widget.state.isSubmitting,
            obscureText: widget.privacyEnabled,
            enableSuggestions: false,
            autocorrect: false,
            enableInteractiveSelection: !widget.privacyEnabled,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [LengthLimitingTextInputFormatter(40)],
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: l10n.operationAmountField,
              suffixText: account.currency,
            ),
            validator: (value) {
              try {
                normalizeMoneyInput(value ?? '');
                return null;
              } on FormatException {
                return l10n.positiveMoneyInputInvalid;
              }
            },
          ),
          const SizedBox(height: AppSpacing.sm),
          TextFormField(
            key: const Key('operation-merchant'),
            controller: _merchantController,
            enabled: !widget.state.isSubmitting,
            maxLength: 160,
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: l10n.merchantField,
              counterText: '',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          CategoryPicker(
            categories: ref
                .watch(categoryCatalogueProvider.notifier)
                .forDirection(_type),
            choice: _categoryChoice,
            freeTextController: _categoryController,
            enabled: !widget.state.isSubmitting,
            catalogueUnavailable:
                ref.watch(categoryCatalogueProvider)
                    is CategoryCatalogueUnavailable,
            onCreate: () => unawaited(_createCategory()),
            onChanged: (choice) => setState(() {
              _categoryChoice = choice;
              // Chosen deliberately, so a later sentence that matches nothing
              // leaves it alone (issue 0011).
              _categoryFilledBySentence = false;
              // Leaving free text behind would send a name the chosen category
              // does not have.
              if (choice is! CategoryFreeText) _categoryController.clear();
            }),
          ),
          const SizedBox(height: AppSpacing.md),
          _DateField(
            key: const Key('operation-date'),
            label: l10n.operationDateField,
            value: _occurredOn,
            firstDate: DateTime.parse('${account.openingBalanceOn}T00:00:00Z'),
            lastDate: widget.state.latestOperationDate,
            enabled: !widget.state.isSubmitting,
            onChanged: (value) => setState(() => _occurredOn = value),
          ),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(
            key: const Key('operation-evaluate'),
            onPressed: widget.state.isSubmitting ? null : _submit,
            child: widget.state.isSubmitting
                ? const _ButtonProgress()
                : Text(l10n.continueToReviewAction),
          ),
        ],
      ),
    );
  }

  /// What is on the form right now, whether or not it is ready to send.
  OperationEntryInput _currentInput() {
    final choice = _categoryChoice;
    return OperationEntryInput(
      type: _type,
      amount: _amountController.text,
      occurredOn: _occurredOn,
      category: switch (choice) {
        CategoryFromCatalogue(:final category) => category.name,
        CategoryFreeText() => _categoryController.text,
        CategoryUnset() => '',
      },
      categoryId: switch (choice) {
        CategoryFromCatalogue(:final category) => category.categoryId,
        _ => null,
      },
      merchant: _merchantController.text,
    );
  }

  void _submit() {
    if (_directionUnanswered) {
      final question = _directionQuestionKey.currentContext;
      if (question != null) unawaited(Scrollable.ensureVisible(question));
      return;
    }
    setState(() => _validateContinuously = true);
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final choice = _categoryChoice;
    ref
        .read(categoryLearningControllerProvider.notifier)
        .consider(
          sentence: _sentenceRead,
          category: choice is CategoryFromCatalogue ? choice.category : null,
          chosenByHand: !_categoryFilledBySentence,
        );
    widget.onSubmit(
      OperationEntryInput(
        type: _type,
        amount: _amountController.text,
        occurredOn: _occurredOn,
        // A chosen category sends its own name, so the stored text always says
        // what the user picked (ADR 0020).
        category: switch (choice) {
          CategoryFromCatalogue(:final category) => category.name,
          CategoryFreeText() => _categoryController.text,
          CategoryUnset() => '',
        },
        categoryId: switch (choice) {
          CategoryFromCatalogue(:final category) => category.categoryId,
          _ => null,
        },
        merchant: _merchantController.text,
      ),
    );
  }
}

class _AccountReview extends StatelessWidget {
  const _AccountReview({
    required this.state,
    required this.privacyEnabled,
    required this.onEdit,
    required this.onConfirm,
  });

  final FinanceAccountReviewing state;
  final bool privacyEnabled;
  final VoidCallback onEdit;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final draft = state.review.draft;
    return _ReviewCard(
      title: l10n.accountReviewTitle,
      description: l10n.reviewBeforeConfirmDescription,
      failure: state.failure,
      rows: [
        _ReviewValue(l10n.accountLabel, draft.name),
        _ReviewValue(
          l10n.walletCurrencyField,
          '${l10n.currencyName(draft.currency)} · ${draft.currency}',
        ),
        _ReviewValue(
          l10n.openingBalanceField,
          _exactMoney(
            context,
            draft.openingBalance,
            draft.currency,
            privacyEnabled,
          ),
          isMoney: true,
        ),
        _ReviewValue(
          l10n.openingBalanceDateField,
          _localizedDate(context, draft.openingBalanceOn),
        ),
        _ReviewValue(l10n.canonicalTimezoneLabel, draft.canonicalTimezone),
      ],
      submitting: state.isSubmitting,
      onEdit: onEdit,
      onConfirm: onConfirm,
    );
  }
}

class _OperationReview extends StatelessWidget {
  const _OperationReview({
    required this.state,
    required this.privacyEnabled,
    required this.onEdit,
    required this.onConfirm,
  });

  final FinanceOperationReviewing state;
  final bool privacyEnabled;
  final VoidCallback onEdit;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final draft = state.review.draft;
    return _ReviewCard(
      title: l10n.operationReviewTitle,
      description: l10n.reviewBeforeConfirmDescription,
      failure: state.failure,
      rows: [
        _ReviewValue(
          l10n.operationTypeLabel,
          draft.type == FinanceOperationType.expense
              ? l10n.operationExpense
              : l10n.operationIncome,
        ),
        _ReviewValue(
          l10n.operationAmountField,
          _exactMoney(context, draft.amount, draft.currency, privacyEnabled),
          isMoney: true,
        ),
        _ReviewValue(l10n.accountLabel, state.account.name),
        if (draft.merchant != null)
          _ReviewValue(l10n.merchantField, draft.merchant!),
        if (draft.category != null)
          _ReviewValue(l10n.categoryField, draft.category!),
        _ReviewValue(
          l10n.operationDateField,
          _localizedDate(context, draft.occurredOn),
        ),
      ],
      submitting: state.isSubmitting,
      onEdit: onEdit,
      onConfirm: onConfirm,
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.title,
    required this.description,
    required this.failure,
    required this.rows,
    required this.submitting,
    required this.onEdit,
    required this.onConfirm,
  });

  final String title;
  final String description;
  final FinanceEntryFailure? failure;
  final List<_ReviewValue> rows;
  final bool submitting;
  final VoidCallback onEdit;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Intro(
          icon: Icons.fact_check_outlined,
          title: title,
          description: description,
        ),
        if (failure != null) ...[
          const SizedBox(height: AppSpacing.md),
          _FinanceMessage(failure: failure),
        ],
        const SizedBox(height: AppSpacing.lg),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Column(
              children: [
                for (var index = 0; index < rows.length; index++) ...[
                  _ReviewRow(value: rows[index]),
                  if (index != rows.length - 1)
                    Divider(
                      height: AppSpacing.lg,
                      color: context.appColors.border,
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        FilledButton(
          key: const Key('finance-confirm'),
          onPressed: submitting ? null : onConfirm,
          child: submitting
              ? const _ButtonProgress()
              : Text(l10n.confirmFinanceAction),
        ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton(
          key: const Key('finance-edit'),
          onPressed: submitting ? null : onEdit,
          child: Text(l10n.editAction),
        ),
      ],
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.value});

  final _ReviewValue value;

  @override
  Widget build(BuildContext context) {
    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            value.label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.appColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Flexible(
          child: Text(
            value.value,
            textAlign: TextAlign.end,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
    if (!value.isMoney) return content;
    return Semantics(
      label: '${value.label}: ${value.value}',
      excludeSemantics: true,
      child: content,
    );
  }
}

class _AcceptedOperation extends StatelessWidget {
  const _AcceptedOperation({
    required this.state,
    required this.onBackHome,
    this.onAddAnother,
  });

  final FinanceOperationAccepted state;
  final VoidCallback onBackHome;
  final VoidCallback? onAddAnother;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final (description, icon) = switch (state.homeStatus) {
      FinanceEntryHomeStatus.updating => (
        l10n.operationAcceptedUpdatingHome,
        Icons.sync_rounded,
      ),
      FinanceEntryHomeStatus.updated => (
        l10n.operationAcceptedHomeUpdated,
        Icons.check_circle_outline_rounded,
      ),
      FinanceEntryHomeStatus.projectionDelayed => (
        l10n.operationAcceptedProjectionDelayed,
        Icons.schedule_rounded,
      ),
      FinanceEntryHomeStatus.authenticationRequired => (
        l10n.operationAcceptedAuthRequired,
        Icons.lock_clock_outlined,
      ),
      FinanceEntryHomeStatus.sessionChanged => (
        l10n.operationAcceptedSessionChanged,
        Icons.sync_problem_outlined,
      ),
      FinanceEntryHomeStatus.failed => (
        l10n.operationAcceptedRefreshFailed,
        Icons.cloud_off_outlined,
      ),
    };
    final updating = state.homeStatus == FinanceEntryHomeStatus.updating;
    return Semantics(
      container: true,
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            key: const Key('operation-accepted'),
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                children: [
                  Icon(
                    icon,
                    size: 56,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    l10n.operationAcceptedTitle,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(description, textAlign: TextAlign.center),
                  if (updating) ...[
                    const SizedBox(height: AppSpacing.md),
                    const LinearProgressIndicator(),
                  ],
                  const SizedBox(height: AppSpacing.lg),
                  FilledButton(
                    key: const Key('operation-back-home'),
                    onPressed: onBackHome,
                    child: Text(l10n.backHome),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton(
                    key: const Key('operation-add-another'),
                    onPressed: updating ? null : onAddAnother,
                    child: Text(l10n.addAnotherOperationAction),
                  ),
                ],
              ),
            ),
          ),
          const CategoryLearningCard(),
        ],
      ),
    );
  }
}

class _OperationDeliveryCard extends StatelessWidget {
  const _OperationDeliveryCard({
    required this.cardKey,
    required this.icon,
    required this.title,
    required this.description,
    required this.primaryLabel,
    required this.onPrimary,
    this.onAddAnother,
  });

  final Key cardKey;
  final IconData icon;
  final String title;
  final String description;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final VoidCallback? onAddAnother;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Card(
        key: cardKey,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              Icon(
                icon,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(description, textAlign: TextAlign.center),
              const SizedBox(height: AppSpacing.lg),
              FilledButton(onPressed: onPrimary, child: Text(primaryLabel)),
              if (onAddAnother case final callback?) ...[
                const SizedBox(height: AppSpacing.sm),
                OutlinedButton(
                  onPressed: callback,
                  child: Text(l10n.addAnotherOperationAction),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FailureCard extends StatelessWidget {
  const _FailureCard({
    required this.failure,
    required this.title,
    required this.onRetry,
  });

  final FinanceEntryFailure failure;
  final String title;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _MessageCard(
      icon: Icons.error_outline_rounded,
      title: title,
      description: _failureMessage(l10n, failure),
      secondary: l10n.requestIdLabel(failure.requestId),
      actionLabel: l10n.retryAction,
      onAction: onRetry,
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.actionLabel,
    required this.onAction,
    this.secondary,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? secondary;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            children: [
              Icon(
                icon,
                size: 52,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(description, textAlign: TextAlign.center),
              if (secondary != null) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  secondary!,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              FilledButton(onPressed: onAction, child: Text(actionLabel)),
            ],
          ),
        ),
      ),
    );
  }
}

class _FinanceMessage extends StatelessWidget {
  const _FinanceMessage({
    this.failure,
    this.issues = const [],
    this.openingBalanceOn,
  });

  final FinanceEntryFailure? failure;
  final List<FinanceIssue> issues;

  /// The account baseline, when known, so a refusal can name the actual bound.
  final String? openingBalanceOn;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final localizedOpeningBalanceOn = openingBalanceOn == null
        ? null
        : _localizedDate(context, openingBalanceOn!);
    final message = failure == null
        ? _issuesMessage(
            l10n,
            issues,
            openingBalanceOn: localizedOpeningBalanceOn,
          )
        : _failureMessage(
            l10n,
            failure!,
            openingBalanceOn: localizedOpeningBalanceOn,
          );
    return _StatusMessage(
      key: const Key('finance-entry-message'),
      icon: Icons.info_outline_rounded,
      message: message,
      secondary: failure == null
          ? null
          : l10n.requestIdLabel(failure!.requestId),
    );
  }
}

class _StatusMessage extends StatelessWidget {
  const _StatusMessage({
    super.key,
    required this.icon,
    required this.message,
    this.secondary,
  });

  final IconData icon;
  final String message;
  final String? secondary;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.appColors.surfaceSecondary,
          borderRadius: BorderRadius.circular(AppRadius.small),
          border: Border.all(color: context.appColors.border),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 22),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(message),
                    if (secondary != null) ...[
                      const SizedBox(height: AppSpacing.xxs),
                      Text(
                        secondary!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: AppSpacing.sm),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          description,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: context.appColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// One sentence in, a filled form out.
///
/// The sentence is read on the server and comes back as a proposal; nothing
/// here records anything. What it fills in stays editable, and the ordinary
/// confirmation below is still what writes the operation (ADR 0022).
/// Whether an amount read from a sentence belongs in this account's field.
///
/// One account holds one currency, so an amount in another one has nowhere
/// honest to go until a wallet holds it (ADR 0029). Typing it in anyway is
/// how «250 долларов» became €250 (issue 0007).
bool _proposalFitsAccount(OperationProposal proposal, String accountCurrency) {
  return proposal.currency == accountCurrency &&
      !proposal.gaps.contains(OperationParseGap.currencyNotUnderstood);
}

class _SentenceField extends StatelessWidget {
  const _SentenceField({
    required this.controller,
    required this.focusNode,
    required this.state,
    required this.enabled,
    required this.accountCurrency,
    required this.walletCurrencies,
    required this.onParse,
    required this.onOpenTransfer,
    required this.directionUnanswered,
    required this.directionQuestionKey,
    required this.onChooseDirection,
    this.saidAt,
    this.walletChosen,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final TextEntryState state;
  final bool enabled;

  /// The currency of every wallet the person has, this one included.
  final List<String> walletCurrencies;

  /// The name of the wallet the sentence moved the form to, when it did.
  final String? walletChosen;

  /// When the words in the field were said, for a phrase said earlier.
  final DateTime? saidAt;

  /// The currency this account keeps — the one thing about a proposal only
  /// the screen knows, and the parser cannot.
  final String accountCurrency;
  final VoidCallback onParse;

  /// Opens the transfer screen for a sentence that turned out to describe one.
  /// Offered rather than taken: a recognised transfer is still a proposal, and
  /// moving someone off the form they are filling is not this screen's call.
  final VoidCallback onOpenTransfer;
  final bool directionUnanswered;
  final Key directionQuestionKey;
  final ValueChanged<FinanceOperationType> onChooseDirection;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final parsing = state is TextEntryParsing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('operation-sentence'),
          controller: controller,
          focusNode: focusNode,
          enabled: enabled && !parsing,
          maxLength: maximumEntryTextLength,
          maxLines: 2,
          minLines: 1,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onParse(),
          decoration: InputDecoration(
            labelText: l10n.entrySentenceField,
            hintText: l10n.entrySentenceHint,
            helperText: saidAt == null
                ? null
                : l10n.entrySentenceSaidAt(saidAt!.toLocal()),
            helperMaxLines: 2,
            counterText: '',
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          key: const Key('operation-sentence-parse'),
          onPressed: enabled && !parsing ? onParse : null,
          icon: parsing
              ? const _ButtonProgress()
              : const Icon(Icons.auto_awesome_outlined),
          label: Text(l10n.entrySentenceParseAction),
        ),
        if (state case final TextEntryFailed failed) ...[
          const SizedBox(height: AppSpacing.sm),
          _StatusMessage(
            key: const Key('operation-sentence-error'),
            icon: Icons.error_outline_rounded,
            message: failed.failure.kind == FinanceEntryFailureKind.invalidInput
                ? l10n.entrySentenceEmpty
                : l10n.entrySentenceParseError,
          ),
        ],
        if (state case final TextEntryParsed parsed) ...[
          const SizedBox(height: AppSpacing.sm),
          _StatusMessage(
            key: const Key('operation-sentence-result'),
            icon:
                _openGaps(parsed.proposal).isEmpty &&
                    _currencyIsUsable(parsed.proposal)
                ? Icons.check_circle_outline_rounded
                : Icons.info_outline_rounded,
            // A gap is not a failure: it names the one field the parser
            // refused to guess, so the user knows what to look at.
            message: _sentenceMessages(l10n, parsed.proposal).join(' '),
          ),
          if (parsed.proposal.gaps.contains(
            OperationParseGap.transferNotAnOperation,
          )) ...[
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              key: const Key('operation-sentence-open-transfer'),
              onPressed: enabled ? onOpenTransfer : null,
              icon: const Icon(Icons.swap_horiz_rounded),
              label: Text(l10n.entrySentenceOpenTransfer),
            ),
          ],
          if (directionUnanswered) ...[
            const SizedBox(height: AppSpacing.sm),
            _DirectionQuestion(
              key: directionQuestionKey,
              enabled: enabled,
              onChoose: onChooseDirection,
            ),
          ],
        ],
      ],
    );
  }

  /// The gaps still worth saying. An answered direction is closed, and a
  /// category cannot be called missing while the direction is open: the words
  /// may lead to the other side.
  List<OperationParseGap> _openGaps(OperationProposal proposal) {
    if (!proposal.gaps.contains(OperationParseGap.directionNotClear)) {
      return proposal.gaps;
    }
    return [
      for (final gap in proposal.gaps)
        if (switch (gap) {
          OperationParseGap.categoryNotMatched => false,
          OperationParseGap.directionNotClear => directionUnanswered,
          _ => true,
        })
          gap,
    ];
  }

  /// Whether the amount may be typed into this account's field at all.
  ///
  /// One account holds one currency, so an amount in another one has no
  /// honest place to go until a wallet holds it (ADR 0029).
  bool _currencyIsUsable(OperationProposal proposal) =>
      _proposalFitsAccount(proposal, accountCurrency);

  /// What to tell the user about a sentence that was read.
  ///
  /// The parser's own gaps, plus the one thing only this screen knows: whether
  /// the currency it read is the currency this account keeps.
  List<String> _sentenceMessages(
    AppLocalizations l10n,
    OperationProposal proposal,
  ) {
    if (proposal.gaps.contains(OperationParseGap.transferNotAnOperation)) {
      // Nothing was filled, so saying what was filled would be a lie. The
      // sentence describes a movement between the person's own wallets.
      return [l10n.entrySentenceGapTransfer];
    }
    return [
      l10n.entrySentenceFilled,
      for (final gap in _openGaps(proposal)) _gapMessage(l10n, gap),
      if (!proposal.gaps.contains(OperationParseGap.currencyNotUnderstood) &&
          proposal.currency != accountCurrency)
        // Several wallets keep it, so the form did not guess which was meant.
        // One tap on the wallet brings the amount.
        walletCurrencies
                    .where((currency) => currency == proposal.currency)
                    .length >
                1
            ? l10n.entrySentenceWalletUnclear(proposal.currency)
            : l10n.entrySentenceCurrencyMismatch(
                proposal.currency,
                accountCurrency,
              ),
      if (walletChosen case final wallet?
          when proposal.currency == accountCurrency)
        l10n.entrySentenceWalletChosen(proposal.currency, wallet),
    ];
  }

  String _gapMessage(AppLocalizations l10n, OperationParseGap gap) {
    return switch (gap) {
      OperationParseGap.amountNotFound => l10n.entrySentenceGapAmount,
      OperationParseGap.ambiguousAmount => l10n.entrySentenceGapAmbiguous,
      OperationParseGap.dateNotUnderstood => l10n.entrySentenceGapDate,
      OperationParseGap.categoryNotMatched => l10n.entrySentenceGapCategory,
      OperationParseGap.currencyNotUnderstood => l10n.entrySentenceGapCurrency,
      OperationParseGap.transferNotAnOperation => l10n.entrySentenceGapTransfer,
      OperationParseGap.directionNotClear => l10n.entrySentenceGapDirection,
    };
  }
}

/// One tap on what a sentence left open, before anything is confirmed.
class _DirectionQuestion extends StatelessWidget {
  const _DirectionQuestion({
    super.key,
    required this.enabled,
    required this.onChoose,
  });

  final bool enabled;
  final ValueChanged<FinanceOperationType> onChoose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('operation-direction-expense'),
            onPressed: enabled
                ? () => onChoose(FinanceOperationType.expense)
                : null,
            icon: const Icon(Icons.south_east_rounded),
            label: Text(l10n.operationExpense),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: OutlinedButton.icon(
            key: const Key('operation-direction-income'),
            onPressed: enabled
                ? () => onChoose(FinanceOperationType.income)
                : null,
            icon: const Icon(Icons.north_west_rounded),
            label: Text(l10n.operationIncome),
          ),
        ),
      ],
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    super.key,
    required this.label,
    required this.value,
    required this.firstDate,
    required this.lastDate,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final DateTime value;
  final DateTime firstDate;
  final DateTime lastDate;
  final bool enabled;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final formatted = MaterialLocalizations.of(context).formatMediumDate(value);
    return Semantics(
      button: true,
      enabled: enabled,
      label: '$label, $formatted',
      excludeSemantics: true,
      onTap: enabled ? () => _pick(context) : null,
      child: OutlinedButton.icon(
        onPressed: enabled ? () => _pick(context) : null,
        icon: const Icon(Icons.calendar_today_outlined),
        label: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text('$label: $formatted'),
        ),
      ),
    );
  }

  Future<void> _pick(BuildContext context) async {
    DateTime localDate(DateTime date) =>
        DateTime(date.year, date.month, date.day);
    final localFirstDate = localDate(firstDate);
    final localLastDate = localDate(lastDate);
    final localValue = localDate(value);
    final initialDate = localValue.isBefore(localFirstDate)
        ? localFirstDate
        : localValue.isAfter(localLastDate)
        ? localLastDate
        : localValue;
    final selected = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: localFirstDate,
      lastDate: localLastDate,
    );
    if (selected != null) onChanged(selected);
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.appColors.surfaceSecondary,
        borderRadius: BorderRadius.circular(AppRadius.small),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            const SizedBox(width: AppSpacing.sm),
            Flexible(
              child: Text(
                value,
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Phrases said earlier that the server has not read yet (ADR 0032).
///
/// A tap reads one, as of the moment it was said, and reading it is what lets
/// it go. In privacy mode the words stay hidden: they carry amounts.
class _WaitingPhraseList extends StatelessWidget {
  const _WaitingPhraseList({
    required this.phrases,
    required this.privacyEnabled,
    required this.enabled,
    required this.onRead,
    required this.onForget,
  });

  final List<WaitingPhrase> phrases;
  final bool privacyEnabled;
  final bool enabled;
  final ValueChanged<WaitingPhrase> onRead;
  final ValueChanged<WaitingPhrase> onForget;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      key: const Key('waiting-phrases'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.waitingPhrasesTitle(phrases.length),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: AppSpacing.xxs),
        Text(l10n.waitingPhrasesDescription, style: theme.textTheme.bodySmall),
        for (final phrase in phrases)
          Card(
            key: Key('waiting-phrase-${phrase.id}'),
            margin: const EdgeInsets.only(top: AppSpacing.xs),
            child: ListTile(
              enabled: enabled,
              onTap: () => onRead(phrase),
              leading: const Icon(Icons.record_voice_over_outlined),
              title: Text(
                privacyEnabled ? l10n.waitingPhraseHidden : phrase.text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(l10n.waitingPhraseSaidAt(phrase.saidAt.toLocal())),
              trailing: IconButton(
                key: Key('waiting-phrase-forget-${phrase.id}'),
                tooltip: l10n.waitingPhraseForget,
                onPressed: enabled ? () => onForget(phrase) : null,
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ),
          ),
      ],
    );
  }
}

class _ButtonProgress extends StatelessWidget {
  const _ButtonProgress();

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 24,
      child: CircularProgressIndicator(
        strokeWidth: 2.5,
        color: Theme.of(context).colorScheme.onPrimary,
      ),
    );
  }
}

final class _ReviewValue {
  const _ReviewValue(this.label, this.value, {this.isMoney = false});

  final String label;
  final String value;
  final bool isMoney;
}

String _exactMoney(
  BuildContext context,
  String amount,
  String currency,
  bool privacy,
) {
  return MoneyFormatter.formatExact(
    Money(amount: amount, currency: currency),
    locale: Localizations.localeOf(context).toString(),
    privacy: privacy,
  );
}

String _localizedDate(BuildContext context, String wireDate) {
  final value = DateTime.parse('${wireDate}T00:00:00');
  return MaterialLocalizations.of(context).formatMediumDate(value);
}

String _issuesMessage(
  AppLocalizations l10n,
  List<FinanceIssue> issues, {
  String? openingBalanceOn,
}) {
  if (issues.any(
    (issue) =>
        issue.code == FinanceIssueCode.openingBalanceDateInFuture ||
        issue.code == FinanceIssueCode.futureOccurredDate,
  )) {
    return l10n.financeDateRejected;
  }
  if (issues.any(
    (issue) => issue.code == FinanceIssueCode.operationBeforeAccountBaseline,
  )) {
    // Name the bound and the way out instead of a bare range error (ADR 0016).
    final baseline = openingBalanceOn;
    if (baseline == null) return l10n.operationBeforeOpeningDateError;
    return l10n.operationBeforeOpeningDateDetail(baseline);
  }
  if (issues.any(
    (issue) =>
        issue.code == FinanceIssueCode.accountUnavailable ||
        issue.code == FinanceIssueCode.accountRequired,
  )) {
    return l10n.financeAccountUnavailable;
  }
  return l10n.financeValidationRejected;
}

String _failureMessage(
  AppLocalizations l10n,
  FinanceEntryFailure failure, {
  String? openingBalanceOn,
}) => switch (failure.kind) {
  FinanceEntryFailureKind.invalidInput => l10n.financeInvalidInput,
  FinanceEntryFailureKind.unauthenticated ||
  FinanceEntryFailureKind.unauthorized => l10n.authExpiredDescription,
  FinanceEntryFailureKind.sessionChanged => l10n.financeSessionChanged,
  FinanceEntryFailureKind.interrupted => l10n.operationPendingBannerDescription,
  FinanceEntryFailureKind.conflict => l10n.financeConflictError,
  FinanceEntryFailureKind.rejected => _issuesMessage(
    l10n,
    failure.issues,
    openingBalanceOn: openingBalanceOn,
  ),
  FinanceEntryFailureKind.offline => l10n.financeOfflineError,
  FinanceEntryFailureKind.timeout => l10n.financeTimeoutError,
  FinanceEntryFailureKind.serviceUnavailable => l10n.financeServiceError,
  FinanceEntryFailureKind.securityFailure => l10n.financeSecurityError,
  FinanceEntryFailureKind.localStorage => l10n.financeLocalStorageError,
  FinanceEntryFailureKind.malformedResponse ||
  FinanceEntryFailureKind.unknown => l10n.financeUnexpectedError,
};

String _deliveryIssueMessage(
  AppLocalizations l10n,
  FinanceOperationDeliveryIssue issue,
) => switch (issue) {
  FinanceOperationDeliveryIssue.commandConflict =>
    l10n.operationAttentionConflict,
  FinanceOperationDeliveryIssue.rejected => l10n.operationAttentionRejected,
  FinanceOperationDeliveryIssue.securityBlocked =>
    l10n.operationAttentionSecurity,
  FinanceOperationDeliveryIssue.invalidCommand =>
    l10n.operationAttentionInvalid,
};
