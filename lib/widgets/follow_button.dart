import 'package:flutter/material.dart';
import 'package:xterm2/ui.dart' show TerminalFollow;

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../theme/phosphor_icons.dart';

/// 자동 스크롤이 멈춰 있을 때 보기 오른쪽 아래에 떠 있는 "맨 아래로" 버튼. 누르면 다시 따라간다. 따라가는 중에는 안 보인다.
class JumpToBottomButton extends StatelessWidget {
  const JumpToBottomButton({super.key, required this.follow});

  final TerminalFollow follow;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: follow,
      builder: (context, _) {
        if (follow.following) return const SizedBox.shrink();
        final l10n = AppLocalizations.of(context);
        // 눌러도 터미널의 키보드 포커스를 가져가지 않는다.
        return ExcludeFocus(
          child: FilledButton.tonalIcon(
            key: const ValueKey('jump-to-bottom'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            ),
            onPressed: follow.resume,
            icon: const PhosphorIcon(PhosphorIconsDuotone.caretDown, size: 16),
            label: Text(follow.newLines > 0 ? l10n.jumpToBottomNew(follow.newLines) : l10n.jumpToBottom),
          ),
        );
      },
    );
  }
}
