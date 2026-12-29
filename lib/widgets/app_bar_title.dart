import 'package:flutter/material.dart';

import '../app_identity.dart';
import '../l10n/app_localizations.dart';
import '../services/elevation.dart';
import '../theme/app_theme.dart';
import '../theme/phosphor_icons.dart';

/// 앱 바 왼쪽: 앱 아이콘, 앱 이름, 관리자 모드 표시 (title-bar.md §3).
/// 제목 표시줄의 제목을 숨기므로 "(관리자 모드)"를 여기서 보여 준다. 탭이 없어 상태 바가 없을 때도 보인다.
class AppBarTitle extends StatelessWidget {
  const AppBarTitle({super.key, this.elevated});

  /// 테스트용. 주지 않으면 지금 프로세스의 권한을 본다.
  final bool? elevated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.brightness == Brightness.dark ? AppColors.warning : AppColors.warningTextLight;
    return Row(
      children: [
        Image.asset(
          AppIdentity.iconAsset,
          width: 32,
          height: 32,
          filterQuality: FilterQuality.medium,
          excludeFromSemantics: true,
        ),
        const SizedBox(width: 10),
        const Flexible(child: Text(AppIdentity.displayName, overflow: TextOverflow.ellipsis)),
        if (elevated ?? Elevation.isElevated) ...[
          const SizedBox(width: AppSpacing.md),
          PhosphorIcon(PhosphorIconsDuotone.shield, size: 16, color: color),
          const SizedBox(width: AppSpacing.xs),
          Text(AppLocalizations.of(context).adminBadge, style: theme.textTheme.bodySmall?.copyWith(color: color)),
        ],
      ],
    );
  }
}
