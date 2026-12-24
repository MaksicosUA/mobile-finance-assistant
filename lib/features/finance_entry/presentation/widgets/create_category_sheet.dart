import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../application/category_creation_controller.dart';
import '../../domain/category_words.dart';
import '../../domain/finance_entry_models.dart';
import '../../domain/finance_entry_result.dart';
import 'category_picker.dart';
import 'suggested_words.dart';

/// What the person ended up with.
sealed class CreatedCategoryChoice {
  const CreatedCategoryChoice();
}

final class CreatedCategory extends CreatedCategoryChoice {
  const CreatedCategory(this.category);

  final FinanceCategory category;
}

/// No category could be created, and the operation keeps the words instead.
final class CategoryCaption extends CreatedCategoryChoice {
  const CategoryCaption(this.text);

  final String text;
}

/// Opens the creation of a category for [direction] (issue 0015).
///
/// Null when it was closed without one. [offersCaption] lets an operation be
/// recorded with words alone when there is no connection; a correction exists
/// to put an operation under a real category, so it does not offer that.
Future<CreatedCategoryChoice?> showCreateCategorySheet(
  BuildContext context, {
  required FinanceOperationType direction,
  required bool offersCaption,
}) => showModalBottomSheet<CreatedCategoryChoice>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) =>
      _CreateCategorySheet(direction: direction, offersCaption: offersCaption),
);

class _CreateCategorySheet extends ConsumerStatefulWidget {
  const _CreateCategorySheet({
    required this.direction,
    required this.offersCaption,
  });

  final FinanceOperationType direction;
  final bool offersCaption;

  @override
  ConsumerState<_CreateCategorySheet> createState() =>
      _CreateCategorySheetState();
}

class _CreateCategorySheetState extends ConsumerState<_CreateCategorySheet> {
  final _name = TextEditingController();
  final _ownWord = TextEditingController();
  final Set<String> _deselected = {};
  final List<String> _ownWords = [];
  bool _isOwnWordInvalid = false;
  bool _isLeaving = false;

  @override
  void dispose() {
    _name.dispose();
    _ownWord.dispose();
    super.dispose();
  }

  List<String> get _offered => [
    ..._ownWords,
    for (final word in suggestedCategoryWords(
      name: _name.text,
      language: Localizations.localeOf(context).languageCode,
    ))
      if (!_ownWords.contains(word)) word,
  ];

  /// Adds the typed word to the selected ones. False when it is not a word.
  bool _takeOwnWord() {
    if (_ownWord.text.trim().isEmpty) return true;
    final String word;
    try {
      word = validatedCategoryKeyword(_ownWord.text);
    } on FormatException {
      setState(() => _isOwnWordInvalid = true);
      return false;
    }
    setState(() {
      _isOwnWordInvalid = false;
      if (!_ownWords.contains(word)) _ownWords.add(word);
      _deselected.remove(word);
      _ownWord.clear();
    });
    return true;
  }

  void _submit() {
    // A word typed and not added yet was meant; creating must not lose it.
    if (!_takeOwnWord()) return;
    final l10n = AppLocalizations.of(context);
    ref
        .read(categoryCreationControllerProvider.notifier)
        .submit(
          name: _name.text,
          direction: widget.direction,
          words: [
            for (final word in _offered)
              if (!_deselected.contains(word)) word,
          ],
          labelOf: (category) => categoryLabel(l10n, category),
        );
  }

  void _leaveWith(CreatedCategoryChoice choice) {
    if (_isLeaving) return;
    _isLeaving = true;
    Navigator.of(context).pop(choice);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(categoryCreationControllerProvider);
    ref.listen<CategoryCreationState>(categoryCreationControllerProvider, (
      _,
      next,
    ) {
      if (next.isDone) _leaveWith(CreatedCategory(next.category!));
    });
    final controller = ref.read(categoryCreationControllerProvider.notifier);
    final made = state.category;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            key: const Key('create-category-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.categoryCreateTitle,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: AppSpacing.md),
              TextField(
                key: const Key('create-category-name'),
                controller: _name,
                enabled: !state.isSubmitting && made == null,
                autofocus: true,
                maxLength: 100,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                onChanged: (_) {
                  controller.nameChanged();
                  setState(() {});
                },
                decoration: InputDecoration(
                  labelText: l10n.categoryNameLabel,
                  errorText: state.isNameInvalid
                      ? l10n.categoryNameInvalidError
                      : null,
                  counterText: '',
                ),
              ),
              if (made == null) ..._words(l10n, enabled: !state.isSubmitting),
              if (_message(l10n, state) case final message?) ...[
                const SizedBox(height: AppSpacing.md),
                Semantics(
                  liveRegion: true,
                  child: Row(
                    key: const Key('create-category-message'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline_rounded, size: 20),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(child: Text(message)),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.lg),
              ..._actions(l10n, state, controller),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _words(AppLocalizations l10n, {required bool enabled}) {
    final offered = _offered;
    return [
      if (offered.isNotEmpty) ...[
        const SizedBox(height: AppSpacing.md),
        SuggestedWords(
          words: offered,
          deselected: _deselected,
          enabled: enabled,
          onToggle: (word) => setState(() {
            if (!_deselected.remove(word)) _deselected.add(word);
          }),
        ),
      ],
      const SizedBox(height: AppSpacing.md),
      TextField(
        key: const Key('create-category-own-word'),
        controller: _ownWord,
        enabled: enabled,
        autocorrect: false,
        enableSuggestions: false,
        inputFormatters: [LengthLimitingTextInputFormatter(40)],
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _takeOwnWord(),
        decoration: InputDecoration(
          labelText: l10n.categoryKeywordsField,
          errorText: _isOwnWordInvalid ? l10n.categoryKeywordsInvalid : null,
          errorMaxLines: 3,
          suffixIcon: IconButton(
            key: const Key('create-category-own-word-add'),
            onPressed: enabled ? _takeOwnWord : null,
            tooltip: l10n.categoryKeywordsAdd,
            icon: const Icon(Icons.add_rounded),
          ),
        ),
      ),
    ];
  }

  /// What there is to say, or null when there is nothing.
  String? _message(AppLocalizations l10n, CategoryCreationState state) {
    if (state.isSubmitting) return null;
    if (state.words case final words? when words.isIncomplete) {
      final notice = categoryWordsNotice(
        l10n,
        taken: words.taken,
        withoutRoom: words.withoutRoom.isNotEmpty,
      );
      return [
        if (words.failure != null) l10n.categoryWordsNotSaved,
        if (notice.isNotEmpty) notice,
      ].join('\n');
    }
    if (state.failure case final failure?) {
      return failure.code == FinanceEntryErrorCode.categoryNameTaken
          ? l10n.categoryNameTakenError
          : l10n.categoryCreateFailed;
    }
    if (state.hidden case final hidden?) {
      return l10n.categoryHiddenFound(categoryLabel(l10n, hidden));
    }
    return null;
  }

  List<Widget> _actions(
    AppLocalizations l10n,
    CategoryCreationState state,
    CategoryCreationController controller,
  ) {
    final enabled = !state.isSubmitting;
    final made = state.category;
    if (made != null) {
      return [
        if (state.words?.failure != null) ...[
          FilledButton(
            key: const Key('create-category-retry'),
            onPressed: enabled ? controller.retryWords : null,
            child: Text(l10n.retryAction),
          ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton(
            key: const Key('create-category-done'),
            onPressed: enabled ? () => _leaveWith(CreatedCategory(made)) : null,
            child: Text(l10n.categoryCreateDone),
          ),
        ] else
          FilledButton(
            key: const Key('create-category-done'),
            onPressed: enabled ? () => _leaveWith(CreatedCategory(made)) : null,
            child: Text(l10n.categoryCreateDone),
          ),
      ];
    }
    if (state.hidden != null) {
      return [
        FilledButton(
          key: const Key('create-category-restore'),
          onPressed: enabled ? controller.restore : null,
          child: Text(l10n.categoryRestoreAction),
        ),
      ];
    }
    return [
      FilledButton(
        key: const Key('create-category-submit'),
        onPressed: enabled ? _submit : null,
        child: enabled
            ? Text(l10n.categoryCreateAction)
            : const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator.adaptive(strokeWidth: 2),
              ),
      ),
      if (widget.offersCaption && state.failure != null) ...[
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton(
          key: const Key('create-category-free-text'),
          onPressed: enabled
              ? () => _leaveWith(CategoryCaption(_name.text.trim()))
              : null,
          child: Text(l10n.categoryUseCaption),
        ),
      ],
    ];
  }
}
