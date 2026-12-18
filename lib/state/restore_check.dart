import 'dart:convert';

import 'package:path/path.dart' as p;

import '../services/draft_store.dart';
import '../services/tab_store.dart';
import 'local_folder_session.dart';
import 'remote_editor_controller.dart';
import 'ssh_session_provider.dart';
import 'tab_state.dart';
import 'terminal_session.dart';

/// 되살린 탭을 저장해 둔 것과 대조한다 (`RestoreHistory`에 남길 것). `문제:`로 시작하는 줄은 저장한 것이 돌아오지 않은
/// 것이고, `참고:`는 파일이 없어진 것처럼 앱 밖의 사정이다. 글의 내용은 줄에 넣지 않는다.
abstract final class RestoreCheck {
  /// 저장해 둔 탭 하나를 한 줄로.
  static String describe(SavedTab tab, DraftStore drafts) {
    final state = tab.state;
    final kind = switch (tab) {
      SavedSshTab() => 'SSH',
      SavedLocalTab() => '로컬 셸',
      SavedSerialTab() => '시리얼',
    };
    final title = tab.title == null ? '' : ' "${tab.title}"';
    if (state == null) return '$kind$title: 탭만 저장됨';
    final parts = <String>[];
    final editor = state['editor'];
    if (editor is Map && editor['docs'] is List) {
      final docs = (editor['docs'] as List).whereType<Map<Object?, Object?>>();
      final unsaved = docs.where((d) => d['draft'] != null).length;
      parts.add('편집기 파일 ${docs.length}개(저장 안 한 글 $unsaved개)');
    }
    final sender = state['sender'];
    if (sender is Map) {
      final length = drafts.read(sender['draft'] as String?)?.length;
      parts.add('라인 전송기 ${length ?? '?'}자${sender['modified'] == true ? '(저장 안 함)' : ''}');
    }
    final terminal = state['terminal'];
    if (terminal is String) parts.add('터미널 ${drafts.read(terminal)?.length ?? '?'}자');
    if (state['explorer'] == false) parts.add('탐색기 접힘');
    return '$kind$title: ${parts.isEmpty ? '내용 없음' : parts.join(', ')}';
  }

  /// [session]이 [tab]에 저장한 상태를 그대로 갖고 있는가. 어긋난 것만 돌려준다.
  static List<String> verify(SavedTab tab, TerminalSession session, DraftStore drafts) {
    final out = <String>[];
    if (tab is SavedLocalTab && session is LocalFolderSession && !p.equals(tab.folder, session.folderPath)) {
      out.add('참고: 지난번 폴더가 없어 홈 폴더로 열림');
    }
    if (session.customTitle != tab.title) out.add('문제: 탭 이름이 돌아오지 않음');
    final state = tab.state;
    if (state == null) return out;

    // 지금 상태를 같은 방법으로 떠서 비교한다.
    final now = TabStateCodec.capture(session, 'check', {});
    for (final (key, label) in const [
      ('explorer', '탐색기 접힘'),
      ('sizes', '칸 크기'),
      ('lineEnding', '줄 끝 문자'),
      ('stripAnsi', '이스케이프 제거'),
      ('view', '시리얼 보기 방식'),
      ('localEcho', '로컬 에코'),
      ('remotePath', 'SFTP 폴더'),
    ]) {
      if (state.containsKey(key) && jsonEncode(state[key]) != jsonEncode(now[key])) out.add('문제: $label이(가) 다름');
    }

    final sender = state['sender'];
    if (sender is Map) {
      final saved = drafts.read(sender['draft'] as String?);
      final length = session.senderScript.controller.text.length;
      if (saved == null) {
        out.add('문제: 라인 전송기의 저장 파일이 없음');
      } else if (saved != session.senderScript.controller.text) {
        out.add('문제: 라인 전송기 글이 다름 (저장 ${saved.length}자, 지금 $length자)');
      }
    }

    final terminal = state['terminal'];
    if (terminal is String) {
      final saved = drafts.read(terminal);
      // 화면 폭에 따라 줄이 다시 접히므로 빈칸·줄바꿈을 빼고 끝부분만 본다.
      String squeeze(String s) => s.replaceAll(RegExp(r'\s+'), '');
      final tail = saved == null ? '' : squeeze(saved);
      if (saved == null) {
        out.add('문제: 터미널 화면의 저장 파일이 없음');
      } else if (!squeeze(session.bufferText()).contains(tail.substring(tail.length > 200 ? tail.length - 200 : 0))) {
        out.add('문제: 터미널 화면이 돌아오지 않음');
      }
    }

    final editor = session.editor;
    final savedEditor = TabStateCodec.editorState(state, drafts);
    if (editor != null && savedEditor != null) {
      out.addAll(verifyDocuments(editor, savedEditor.docs));
      if (editor.visible != savedEditor.visible) out.add('문제: 편집기 칸의 펼침·접힘이 다름');
      final current = savedEditor.current;
      if (current >= 0 && current < savedEditor.docs.length && editor.pendingRestore.isEmpty) {
        final wanted = savedEditor.docs[current].path;
        if (wanted != null && editor.current?.path != wanted) out.add('문제: 편집기에서 보던 파일이 다름');
      }
    }
    if (tab is SavedSshTab && session is! SshSessionProvider) out.add('문제: 탭 종류가 다름');
    return out;
  }

  /// 저장한 편집기 파일들이 열려 있거나 열기를 기다리는가. 저장하지 않은 글은 글까지 같아야 한다.
  static List<String> verifyDocuments(RemoteEditorController editor, List<RestoredDocument> saved) {
    final out = <String>[];
    for (final r in saved) {
      final name = r.path == null ? (r.suggestedName ?? '제목 없음') : editor.pathContext.basename(r.path!);
      if (editor.pendingRestore.any((d) => d.path == r.path && d.text == r.text)) continue;
      final opened = editor.documents.where((d) => r.path != null && d.path == r.path).firstOrNull;
      final text = r.text;
      if (text == null) {
        if (r.modified) {
          out.add('문제: 편집기 "$name"의 저장 파일이 없음');
        } else if (opened == null) {
          out.add('참고: 편집기 "$name"을(를) 다시 열지 못함 (파일이 없거나 읽을 수 없음)');
        }
        continue;
      }
      if (opened != null) {
        if (opened.text.text != text) {
          out.add('문제: 편집기 "$name"의 글이 다름 (저장 ${text.length}자, 지금 ${opened.text.text.length}자)');
        }
      } else if (!editor.documents.any((d) => d.isNew && d.text.text == text)) {
        out.add('문제: 편집기 "$name"의 저장하지 않은 글이 사라짐');
      } else if (r.path != null) {
        out.add('참고: "$name" 파일을 열 수 없어 저장하지 않은 글을 새 파일로 남김');
      }
    }
    return out;
  }
}
