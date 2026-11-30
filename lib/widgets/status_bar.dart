// portside-flutter의 status_bar.dart에서 가져와 고침.
// 기록·버퍼 버튼은 터미널 아래 줄(terminal_bars.dart의 TerminalFooter)로 옮겼다.
import 'package:flutter/material.dart';
import '../theme/phosphor_icons.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../services/elevation.dart';
import '../state/terminal_session.dart';
import '../theme/app_theme.dart';
import '../utils/ui_scale.dart';

/// 연결 상태와 관리자 모드 표시.
class StatusBar extends StatelessWidget {
  const StatusBar({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = context.watch<TerminalSession>();
    final scheme = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;

    return Container(
      height: context.scaled(32),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          Icon(Icons.circle, size: 8, color: session.connected ? AppColors.success : scheme.outline),
          const SizedBox(width: AppSpacing.sm),
          Flexible(child: Text(session.statusLabel, style: small, overflow: TextOverflow.ellipsis, maxLines: 1)),
          if (Elevation.isElevated) ...[
            const SizedBox(width: AppSpacing.md),
            PhosphorIcon(PhosphorIconsDuotone.shield, size: 14, color: AppColors.warning),
            const SizedBox(width: AppSpacing.xs),
            Text(l10n.adminBadge, style: small?.copyWith(color: AppColors.warning)),
          ],
        ],
      ),
    );
  }
}
