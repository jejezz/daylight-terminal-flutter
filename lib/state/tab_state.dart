import '../models/line_ending.dart';
import '../services/draft_store.dart';
import '../services/remote_text_file.dart';
import '../services/sender_file.dart';
import '../services/text_encoding.dart';
import 'remote_editor_controller.dart';
import 'serial_session.dart';
import 'ssh_session_provider.dart';
import 'terminal_session.dart';

/// 탭 안의 상태(LineSender, 편집기 파일, 터미널 화면, 탐색기 위치와 접힘, 칸 크기, 연결 여부)를 저장할 모양으로 바꾸고 되살린다.
/// 글은 [DraftStore]의 파일로 따로 쓰고, 상태에는 그 파일 이름만 넣는다.
abstract final class TabStateCodec {
  /// 터미널 화면은 끝에서 이만큼(글자 수)만 남긴다.
  static const maxTerminalChars = 512 * 1024;

  /// [session]의 상태. 쓸 글은 [files]에 `prefix-…` 이름으로 더한다.
  static Map<String, Object?> capture(TerminalSession session, String prefix, Map<String, String> files) {
    final state = <String, Object?>{
      'connected': session.connected,
      'explorer': session.explorerVisible,
      'sizes': session.paneSizes.toJson(),
      'lineEnding': session.lineEnding.name,
      'stripAnsi': session.stripAnsi,
      if (session is SerialSession) ...{'view': session.viewMode.name, 'localEcho': session.localEcho},
    };

    // LineSender: 글은 늘 남긴다 (서버 파일을 끌어와 연 임시 사본은 앱을 끝내면 지워지므로 경로는 버린다).
    final script = session.senderScript;
    if (script.controller.text.isNotEmpty || script.path != null) {
      final name = _put(files, '$prefix-sender', script.controller.text);
      state['sender'] = {
        'path': ?(script.remoteCopy ? null : script.path),
        'eol': script.eol,
        'modified': script.modified || script.remoteCopy,
        'draft': name,
      };
    }

    // 편집기: 바뀌었거나 새 파일인 것만 글을 남긴다. 나머지는 경로로 다시 연다.
    final editor = session.editor;
    if (editor != null) {
      final docs = <Map<String, Object?>>[];
      final order = <Map<String, Object?>, int>{};
      Map<String, Object?>? current;
      for (final (i, d) in editor.documents.indexed) {
        final keepText = d.modified || d.isNew;
        final name = keepText ? _put(files, '$prefix-editor$i', d.text.text) : null;
        final base = d.baseDocument;
        final stat = d.file?.stat;
        final entry = <String, Object?>{
          'path': ?d.path,
          'suggested': ?d.suggestedName,
          'modified': d.modified,
          'enc': d.encoding.name,
          'eol': base.eol,
          'bom': base.bom,
          'draft': ?name,
          if (stat != null) 'size': stat.size,
          if (stat?.mtime != null) 'mtime': stat!.mtime,
        };
        docs.add(entry);
        order[entry] = d.restoreOrder ?? (1 << 30) + i;
        if (d == editor.current) current = entry;
      }
      // 아직 다시 열지 못한 파일 (서버에 연결하기 전 등)도 그대로 남긴다 — 빼면 저장하지 않았던 글이 사라진다.
      for (final (i, r) in editor.pendingRestore.indexed) {
        final text = r.text;
        final name = text == null ? null : _put(files, '$prefix-pending$i', text);
        final entry = <String, Object?>{
          'path': ?r.path,
          'suggested': ?r.suggestedName,
          'modified': r.modified,
          'enc': r.encoding.name,
          'eol': r.eol,
          'bom': r.bom,
          'draft': ?name,
          'size': ?r.stat?.size,
          'mtime': ?r.stat?.mtime,
        };
        docs.add(entry);
        order[entry] = r.order ?? (1 << 30);
        if (identical(r, editor.pendingCurrent)) current = entry;
      }
      if (editor.pendingRestore.isNotEmpty) docs.sort((a, b) => order[a]!.compareTo(order[b]!));
      state['editor'] = {
        'visible': editor.visible,
        'current': current == null ? -1 : docs.indexOf(current),
        'docs': docs,
      };
    }

    // 터미널 화면 (색 없이 글만).
    var text = session.bufferText();
    if (text.isNotEmpty) {
      if (text.length > maxTerminalChars) text = text.substring(text.length - maxTerminalChars);
      state['terminal'] = _put(files, '$prefix-terminal', text);
    }

    if (session is SshSessionProvider) {
      final path = session.restorePath ?? session.remotePath;
      if (path.isNotEmpty) state['remotePath'] = path;
    }
    return state;
  }

  /// [text]를 [files]에 넣고 파일 이름을 돌려준다. 내용이 다르면 이름도 달라서 (FNV-1a), 저장 중에 끊겨도 지난번
  /// 상태가 가리키는 글은 바뀌지 않는다.
  static String _put(Map<String, String> files, String base, String text) {
    var hash = 0xcbf29ce484222325;
    for (var i = 0; i < text.length; i++) {
      hash = (hash ^ text.codeUnitAt(i)) * 0x100000001b3;
    }
    final name = '$base-${(hash & 0x7fffffffffffffff).toRadixString(16)}-${text.length}.txt';
    files[name] = text;
    return name;
  }

  /// 연결과 상관없이 바로 되살릴 수 있는 것: 터미널 화면과 LineSender.
  static Future<void> applyBasics(TerminalSession session, Map<String, Object?> state, DraftStore drafts) async {
    // 탐색기를 접어 두었으면 접은 채로 (예전에 저장한 상태에는 값이 없다 — 펼친다).
    if (state['explorer'] == false) session.setExplorerVisible(false);
    session.paneSizes.apply(state['sizes']);
    // 터미널 아래·위 줄에서 고른 것들.
    final lineEnding = LineEnding.values.asNameMap()[state['lineEnding']];
    if (lineEnding != null) session.setLineEnding(lineEnding);
    if (state['stripAnsi'] == true) session.setStripAnsi(true);
    if (session is SerialSession) {
      if (state['view'] == SerialViewMode.hex.name) session.setViewMode(SerialViewMode.hex);
      if (state['localEcho'] == true) session.setLocalEcho(true);
    }

    final terminal = drafts.read(_string(state['terminal']));
    if (terminal != null && terminal.isNotEmpty) {
      session.terminal.write(terminal.trimRight().replaceAll('\n', '\r\n'));
      // 지난번 화면과 새 화면 사이의 흐린 구분선.
      session.terminal.write('\r\n\x1b[2m${'─' * 24}\x1b[0m\r\n');
    }

    final sender = state['sender'];
    if (sender is Map) {
      final text = drafts.read(_string(sender['draft']));
      if (text != null) {
        final script = session.senderScript;
        final path = _string(sender['path']);
        final modified = sender['modified'] == true;
        var saved = modified ? '' : text;
        if (modified && path != null) {
          try {
            saved = (await SenderFile.read(path)).text;
          } catch (_) {}
        }
        script
          ..path = path
          ..eol = _string(sender['eol']) ?? '\n'
          ..remoteCopy = false
          ..savedText = saved;
        script.controller.text = text;
      }
    }
  }

  /// 편집기에 되살릴 파일들. 글은 지금 읽어 둔다 (드래프트 폴더는 다음 저장 때 바뀐다).
  static ({List<RestoredDocument> docs, int current, bool visible})? editorState(
    Map<String, Object?> state,
    DraftStore drafts,
  ) {
    final editor = state['editor'];
    if (editor is! Map || editor['docs'] is! List) return null;
    final docs = <RestoredDocument>[];
    for (final d in editor['docs'] as List) {
      if (d is! Map) continue;
      final size = d['size'];
      final mtime = d['mtime'];
      docs.add(
        RestoredDocument(
          order: docs.length,
          path: _string(d['path']),
          text: drafts.read(_string(d['draft'])),
          suggestedName: _string(d['suggested']),
          modified: d['modified'] == true,
          encoding: TextEncoding.values.asNameMap()[d['enc']] ?? TextEncoding.utf8,
          eol: _string(d['eol']) ?? '\n',
          bom: d['bom'] == true,
          stat: size is int ? RemoteStat(type: RemoteFileType.regular, size: size, mtime: mtime is int ? mtime : null) : null,
        ),
      );
    }
    final current = editor['current'];
    return (docs: docs, current: current is int ? current : -1, visible: editor['visible'] != false);
  }

  /// 앱을 끝낼 때 연결되어 있었는가.
  static bool wasConnected(Map<String, Object?>? state) => state?['connected'] == true;

  static String? remotePath(Map<String, Object?>? state) => _string(state?['remotePath']);

  /// 저장한 글 중 사용자가 저장하지 않은 것의 수 (되살리지 않으면 사라지는 것). 묻는 창에 보인다.
  static int unsavedCount(Map<String, Object?>? state) {
    if (state == null) return 0;
    var n = 0;
    final sender = state['sender'];
    if (sender is Map && sender['modified'] == true) n++;
    final editor = state['editor'];
    if (editor is Map && editor['docs'] is List) {
      for (final d in editor['docs'] as List) {
        if (d is Map && (d['modified'] == true || (d['path'] == null && d['draft'] != null))) n++;
      }
    }
    return n;
  }

  static String? _string(Object? v) => v is String ? v : null;
}
