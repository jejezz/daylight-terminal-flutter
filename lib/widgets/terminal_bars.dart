// 터미널 바로 위·아래의 도구 줄. 예전에는 연결 끊기/셸 종료가 앱 제목 줄에, 기록·버퍼 버튼이 상태 표시줄에 있었는데
// 터미널에 대한 동작이라 터미널에 붙였다.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../help/help_mode.dart';
import '../l10n/app_localizations.dart';
import '../services/file_reveal_service.dart';
import '../state/local_shell_session.dart';
import '../state/serial_session.dart';
import '../state/terminal_session.dart';
import '../theme/app_theme.dart';
import '../theme/phosphor_icons.dart';
import '../utils/app_shortcuts.dart';
import '../utils/ui_scale.dart';
import 'hex_actions.dart';

/// 연결되어 있을 때만 보이는 연결 끊기(SSH·시리얼) / 셸 종료(로컬 셸) 버튼.
class TerminalDisconnectButton extends StatelessWidget {
  const TerminalDisconnectButton({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TerminalSession>();
    if (!session.connected) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final shell = session is LocalShellSession;
    return IconButton(
      iconSize: 18,
      visualDensity: VisualDensity.compact,
      tooltip: shell ? l10n.shellTerminate : l10n.connectDisconnect,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      icon: PhosphorIcon(shell ? PhosphorIconsDuotone.power : PhosphorIconsDuotone.linkBreak),
      onPressed: session.disconnect,
    ).help(HelpId.disconnect);
  }
}

/// 터미널 위의 줄: 칸 제목과 연결 끊기 / 셸 종료. (시리얼 탭은 자기 도구 줄에 같은 버튼이 있어서 쓰지 않는다.)
class TerminalHeader extends StatelessWidget {
  const TerminalHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final small = Theme.of(context).textTheme.bodySmall;
    return Container(
      height: context.scaled(32),
      padding: const EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.xs),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Row(
        children: [
          PhosphorIcon(PhosphorIconsDuotone.terminalWindow, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: AppSpacing.xs),
          Text(
            l10n.terminalPaneTitle,
            style: small?.copyWith(fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
          ),
          const Spacer(),
          const TerminalDisconnectButton(),
        ],
      ),
    );
  }
}

/// 터미널 아래의 줄: 기록(Recording) 표시·토글, 기록 파일 위치 열기, 터미널 내용 전체를 클립보드/파일로.
class TerminalFooter extends StatelessWidget {
  const TerminalFooter({super.key});

  static void _toast(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 3)));
  }

  static Future<void> _copyBuffer(BuildContext context, TerminalSession session) async {
    final l10n = AppLocalizations.of(context);
    final text = session.bufferText();
    if (text.isEmpty) {
      _toast(context, l10n.statusBufferEmpty);
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) _toast(context, l10n.statusBufferCopied('\n'.allMatches(text).length));
  }

  static Future<void> _saveBuffer(BuildContext context, TerminalSession session) async {
    final l10n = AppLocalizations.of(context);
    if (session.bufferText().isEmpty) {
      _toast(context, l10n.statusBufferEmpty);
      return;
    }
    final path = await session.saveBufferToFile(confirmButtonText: l10n.statusSaveBufferConfirm);
    if (path != null && context.mounted) {
      _toast(context, l10n.statusBufferSaved(path.split(Platform.pathSeparator).last));
    }
  }

  static Future<void> _saveHex(BuildContext context, SerialSession session, {required bool binary}) async {
    final l10n = AppLocalizations.of(context);
    if (session.hexView.rowCount == 0) {
      _toast(context, l10n.serialHexEmpty);
      return;
    }
    try {
      final path = await session.saveHexToFile(binary: binary, confirmButtonText: l10n.statusSaveBufferConfirm);
      if (path != null && context.mounted) {
        _toast(context, l10n.statusBufferSaved(path.split(Platform.pathSeparator).last));
      }
    } catch (e) {
      if (context.mounted) _toast(context, '$e');
    }
  }

  /// 아래 줄의 버튼과 같은 크기의 메뉴 버튼 (값이 false/true인 두 가지 선택).
  static Widget _menuButton(
    BuildContext context, {
    required String tooltip,
    required IconData icon,
    required Map<bool, String> items,
    required ValueChanged<bool> onSelected,
  }) {
    return PopupMenuButton<bool>(
      tooltip: tooltip,
      iconSize: 18,
      padding: EdgeInsets.zero,
      iconColor: Theme.of(context).colorScheme.onSurfaceVariant,
      icon: PhosphorIcon(icon),
      style: const ButtonStyle(visualDensity: VisualDensity.compact),
      onSelected: onSelected,
      itemBuilder: (context) => [for (final e in items.entries) PopupMenuItem(value: e.key, child: Text(e.value))],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = context.watch<TerminalSession>();
    final scheme = Theme.of(context).colorScheme;
    final key = AppShortcut.toggleLogging.label;
    final small = Theme.of(context).textTheme.bodySmall;
    // 시리얼 탭이 Hex 보기면 자동 스크롤·복사·저장은 Hex 보기의 것이다.
    final serial = session is SerialSession && session.viewMode == SerialViewMode.hex ? session : null;
    final follow = serial?.hexView.follow ?? session.follow;

    return Container(
      height: context.scaled(32),
      padding: const EdgeInsets.only(left: AppSpacing.md, right: AppSpacing.xs),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: LayoutBuilder(
        // 좁으면 스위치의 글자를 빼서(툴팁에 남는다) 버튼이 잘리지 않게 한다.
        builder: (context, box) => Row(
          children: [
            // 기록 중이면 왼쪽에 파일 이름, 버튼들은 늘 오른쪽 끝에.
            Expanded(
              child: session.isLogging
                  ? Row(
                      children: [
                        PhosphorIcon(PhosphorIconsDuotone.record, size: 14, color: AppColors.danger),
                        const SizedBox(width: AppSpacing.xs),
                        Flexible(
                          child: Text(
                            l10n.statusRecording(session.logFilePath?.split(Platform.pathSeparator).last ?? ''),
                            style: small?.copyWith(color: AppColors.danger),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
            HelpTarget(
              id: HelpId.statusStripAnsi,
              child: Tooltip(
                message: l10n.statusStripAnsiTooltip,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (box.maxWidth >= context.scaled(420)) ...[
                      Text(l10n.statusStripAnsi, style: small),
                      const SizedBox(width: AppSpacing.xs),
                    ],
                    Transform.scale(
                      scale: 0.7,
                      child: Switch(value: session.stripAnsi, onChanged: session.setStripAnsi),
                    ),
                  ],
                ),
              ),
            ),
            ListenableBuilder(
              listenable: follow,
              builder: (context, _) => IconButton(
                key: const ValueKey('follow-toggle'),
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                tooltip: follow.following ? l10n.followPauseTooltip : l10n.followResumeTooltip,
                isSelected: follow.following,
                color: follow.following ? scheme.primary : scheme.onSurfaceVariant.withValues(alpha: 0.55),
                icon: const PhosphorIcon(PhosphorIconsDuotone.downloadSimple),
                onPressed: follow.toggle,
              ),
            ).help(HelpId.statusFollow),
            if (serial == null)
              IconButton(
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                tooltip: l10n.statusCopyBuffer,
                color: scheme.onSurfaceVariant,
                icon: const PhosphorIcon(PhosphorIconsDuotone.copy),
                onPressed: () => _copyBuffer(context, session),
              ).help(HelpId.statusCopyBuffer)
            else
              _menuButton(
                context,
                tooltip: l10n.hexCopyTooltip,
                icon: PhosphorIconsDuotone.copy,
                items: {false: l10n.hexCopyDump, true: l10n.hexCopyValues},
                onSelected: (valuesOnly) => copyHex(context, serial.hexView, valuesOnly: valuesOnly),
              ).help(HelpId.statusCopyBuffer),
            if (serial == null)
              IconButton(
                iconSize: 18,
                visualDensity: VisualDensity.compact,
                tooltip: l10n.statusSaveBuffer,
                color: scheme.onSurfaceVariant,
                icon: const PhosphorIcon(PhosphorIconsDuotone.fileArrowDown),
                onPressed: () => _saveBuffer(context, session),
              ).help(HelpId.statusSaveBuffer)
            else
              _menuButton(
                context,
                tooltip: l10n.hexSaveTooltip,
                icon: PhosphorIconsDuotone.fileArrowDown,
                items: {false: l10n.hexSaveDump, true: l10n.hexSaveBinary},
                onSelected: (binary) => _saveHex(context, serial, binary: binary),
              ).help(HelpId.statusSaveBuffer),
            IconButton(
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              tooltip: session.isLogging ? l10n.statusStopRecording(key) : l10n.statusStartRecording(key),
              color: session.isLogging ? AppColors.danger : scheme.onSurfaceVariant,
              icon: PhosphorIcon(session.isLogging ? PhosphorIconsDuotone.stopCircle : PhosphorIconsDuotone.record),
              onPressed: session.connected || session.isLogging
                  ? () => session.toggleLogging(confirmButtonText: l10n.logSaveConfirm)
                  : null,
            ).help(HelpId.statusRecord),
            IconButton(
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              tooltip: session.logFilePath == null ? l10n.statusNoLogFile : l10n.statusRevealLog,
              icon: const PhosphorIcon(PhosphorIconsDuotone.folderOpen),
              onPressed: session.logFilePath == null ? null : () => FileRevealService.reveal(session.logFilePath!),
            ).help(HelpId.statusRevealLog),
          ],
        ),
      ),
    );
  }
}
