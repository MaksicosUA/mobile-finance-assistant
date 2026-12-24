import 'package:flutter/material.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../application/category_words_writer.dart';

/// Words offered for a category, selected until they are taken off.
///
/// They are shown before anything is stored, because a wrong word files money
/// under the wrong category without a sound (ADR 0038).
class SuggestedWords extends StatelessWidget {
  const SuggestedWords({
    required this.words,
    required this.deselected,
    required this.enabled,
    required this.onToggle,
    super.key,
  });

  final List<String> words;
  final Set<String> deselected;
  final bool enabled;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.categoryWordsTitle, style: theme.textTheme.titleSmall),
        const SizedBox(height: AppSpacing.xs),
        Text(l10n.categoryWordsDescription, style: theme.textTheme.bodySmall),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          children: [
            for (final word in words)
              FilterChip(
                key: Key('suggested-word-$word'),
                label: Text(word),
                selected: !deselected.contains(word),
                onSelected: enabled ? (_) => onToggle(word) : null,
              ),
          ],
        ),
      ],
    );
  }
}

/// What a person is told about words that were not stored, one line each.
String categoryWordsNotice(
  AppLocalizations l10n, {
  required List<TakenCategoryWord> taken,
  required bool withoutRoom,
}) => [
  for (final (:word, :owner) in taken) l10n.categoryWordTaken(word, owner),
  if (withoutRoom) l10n.categoryWordsNoRoom,
].join('\n');
