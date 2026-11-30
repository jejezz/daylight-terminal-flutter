import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../l10n/app_localizations.dart';
import '../state/terminal_session.dart';
import 'remote_editor_pane.dart' show confirmCloseSessionEditor, editorDocumentName;

/// 이 글자 수 이상인 저장하지 않은 내용은 닫기 전에 파일로 저장하라고 권한다.
const largeContentChars = 100000;

String _size(int chars) => '${(chars / 1000).round()}K';

/// [session]의 저장하지 않은 큰 내용 (LineSender, [includeEditor]면 편집기 파일도).
List<String> largeUnsavedItems(AppLocalizations l10n, TerminalSession session, {bool includeEditor = true}) {
  final items = <String>[];
  final script = session.senderScript;
  final senderLength = script.controller.text.length;
  if (script.modified && senderLength >= largeContentChars) {
    final name = script.path == null ? l10n.senderUntitled : p.basename(script.path!);
    items.add(l10n.closeLargeSender(name, _size(senderLength)));
  }
  final editor = session.editor;
  if (includeEditor && editor != null) {
    for (final doc in editor.documents) {
      final length = doc.text.text.length;
      if (doc.modified && length >= largeContentChars) {
        items.add(l10n.closeLargeEditor(editorDocumentName(l10n, doc), _size(length)));
      }
    }
  }
  return items;
}

/// 저장하지 않은 큰 내용이 있으면 "저장하지 않고 닫기 / 돌아가서 저장"을 묻는다. 닫아도 되면 true.
/// 탭을 닫을 때는 편집기 파일을 따로 하나씩 묻기 때문에 [includeEditor]를 끈다.
Future<bool> confirmLargeContent(BuildContext context, List<String> items) async {
  if (items.isEmpty) return true;
  final l10n = AppLocalizations.of(context);
  final close = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.closeLargeTitle),
      content: Text(l10n.closeLargeBody(items.map((i) => '• $i').join('\n'))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(l10n.closeLargeCloseAnyway)),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
          child: Text(l10n.closeLargeGoSave),
        ),
      ],
    ),
  );
  return close ?? false;
}

/// 탭을 닫기 전에: LineSender의 큰 내용을 묻고(작은 것은 묻지 않는다), 편집기의 저장하지 않은 파일을 하나씩 묻는다.
/// 닫아도 되면 true.
Future<bool> confirmCloseTab(BuildContext context, TerminalSession session) async {
  final items = largeUnsavedItems(AppLocalizations.of(context), session, includeEditor: false);
  if (!await confirmLargeContent(context, items)) return false;
  if (!context.mounted) return false;
  return confirmCloseSessionEditor(context, session);
}
