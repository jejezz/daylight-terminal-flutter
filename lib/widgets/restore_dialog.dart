import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../services/tab_store.dart';
import '../state/sessions_controller.dart';
import '../state/tab_state.dart';
import '../theme/app_theme.dart';

/// 저장된 탭 하나의 이름 (묻는 창의 목록).
String savedTabLabel(SavedTab tab, SessionsController sessions) {
  final title = tab.title;
  final name = switch (tab) {
    SavedSshTab(:final profile) => profile.label,
    SavedLocalTab(:final shellId, :final folder) =>
      '${sessions.shells.where((s) => s.id == shellId).firstOrNull?.name ?? shellId} · $folder',
    SavedSerialTab(:final settings) => settings.portName,
  };
  return title == null ? name : '$title ($name)';
}

/// 시작할 때 "지난번 작업을 되살릴까요?"를 묻는다. 되살리면 true. 화면이 아직 없으면 첫 화면이 뜰 때까지 기다린다.
Future<bool> askRestoreSession(
  GlobalKey<NavigatorState> navigatorKey,
  SessionsController sessions,
  SavedTabs saved,
) async {
  var context = navigatorKey.currentContext;
  for (var i = 0; context == null && i < 100; i++) {
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    context = navigatorKey.currentContext;
  }
  if (context == null || !context.mounted) return true;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => RestoreSessionDialog(saved: saved, sessions: sessions),
  );
  return result ?? true;
}

class RestoreSessionDialog extends StatelessWidget {
  const RestoreSessionDialog({super.key, required this.saved, required this.sessions});

  final SavedTabs saved;
  final SessionsController sessions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final unsaved = saved.tabs.fold<int>(0, (n, t) => n + TabStateCodec.unsavedCount(t.state));
    final names = saved.tabs.map((t) => '• ${savedTabLabel(t, sessions)}').join('\n');
    return AlertDialog(
      title: Text(l10n.restoreAskTitle),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.restoreAskBody(saved.tabs.length, names)),
              if (unsaved > 0) ...[
                const SizedBox(height: 12),
                Text(l10n.restoreAskUnsaved(unsaved), style: TextStyle(color: scheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l10n.restoreAskFresh)),
        FilledButton(autofocus: true, onPressed: () => Navigator.pop(context, true), child: Text(l10n.restoreAskRestore)),
      ],
    );
  }
}

/// 되살리는 동안 화면 전체를 덮는 진행 표시. 아래 화면은 누를 수 없다.
class RestoreOverlay extends StatelessWidget {
  const RestoreOverlay({super.key, required this.progress, required this.sessions});

  final RestoreProgress progress;
  final SessionsController sessions;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tab = progress.tab;
    return Stack(
      children: [
        const Positioned.fill(child: ModalBarrier(dismissible: false, color: Color(0x99000000))),
        Center(
          child: Material(
            color: theme.colorScheme.surfaceContainerHigh,
            elevation: 6,
            borderRadius: BorderRadius.circular(AppRadius.button),
            child: SizedBox(
              width: 420,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(child: Text(l10n.restoreProgressTitle, style: theme.textTheme.titleMedium)),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    LinearProgressIndicator(value: progress.total == 0 ? null : progress.current / progress.total),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      tab == null
                          ? ' '
                          : l10n.restoreProgressTab(progress.current, progress.total, savedTabLabel(tab, sessions)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
