import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../application/category_learning_controller.dart';
import 'category_picker.dart';

/// Under a recorded operation: whether to remember a word of its sentence.
///
/// It appears only when there is something to ask, and never stands between
/// the person and the buttons above it.
class CategoryLearningCard extends ConsumerStatefulWidget {
  const CategoryLearningCard({super.key});

  @override
  ConsumerState<CategoryLearningCard> createState() =>
      _CategoryLearningCardState();
}

class _CategoryLearningCardState extends ConsumerState<CategoryLearningCard> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(categoryLearningControllerProvider.notifier).ask();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return switch (ref.watch(categoryLearningControllerProvider)) {
      CategoryLearningNothing() => const SizedBox.shrink(),
      final CategoryLearningQuestion question => _question(l10n, question),
      final CategoryLearningResult result => _result(l10n, result),
    };
  }

  Widget _question(AppLocalizations l10n, CategoryLearningQuestion question) {
    final theme = Theme.of(context);
    final controller = ref.read(categoryLearningControllerProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Card(
        key: const Key('learn-word'),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.learnWordTitle(categoryLabel(l10n, question.category)),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(l10n.learnWordDescription, style: theme.textTheme.bodySmall),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.xs,
                children: [
                  for (final word in question.words)
                    ActionChip(
                      key: Key('learn-word-$word'),
                      label: Text(word),
                      onPressed: question.isSaving
                          ? null
                          : () => controller.remember(word),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const Key('learn-word-decline'),
                  onPressed: question.isSaving ? null : controller.decline,
                  child: Text(l10n.learnWordDecline),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _result(AppLocalizations l10n, CategoryLearningResult result) {
    final category = categoryLabel(l10n, result.category);
    final saved = result.kind == CategoryLearningResultKind.saved;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Semantics(
        liveRegion: true,
        child: Card(
          key: const Key('learn-word-result'),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  saved
                      ? Icons.check_circle_outline_rounded
                      : Icons.info_outline_rounded,
                  size: 20,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(switch (result.kind) {
                    CategoryLearningResultKind.saved => l10n.learnWordSaved(
                      result.word,
                      category,
                    ),
                    CategoryLearningResultKind.taken => l10n.categoryWordTaken(
                      result.word,
                      result.owner ?? '',
                    ),
                    CategoryLearningResultKind.withoutRoom =>
                      l10n.categoryWordsNoRoom,
                    CategoryLearningResultKind.failed => l10n.learnWordFailed,
                  }),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
