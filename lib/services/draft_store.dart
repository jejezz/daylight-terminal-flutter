import 'dart:io';

import 'package:path/path.dart' as p;

/// 탭의 글(LineSender, 저장하지 않은 편집기 파일, 터미널 화면)을 다음에 되살리려고 적어 두는 폴더 (실행 중에도 몇 초마다, 끝낼 때 마지막으로 쓴다).
/// 설정(SharedPreferences)에는 이름만 넣고 내용은 여기 파일로 둔다 — 글이 커도 설정 파일이 무거워지지 않게.
///
/// 이 PC의 사용자 폴더 안에 평문으로 남는다 (비밀번호가 든 스크립트도 그대로). 되살리지 않기로 하면 지운다.
class DraftStore {
  DraftStore([Directory? directory]) : directory = directory ?? defaultDirectory();

  final Directory directory;

  /// 운영체제별 폴더. Windows `%LOCALAPPDATA%\Daylight Terminal\drafts`, macOS `~/Library/Application Support/Daylight Terminal/drafts`,
  /// Linux `$XDG_DATA_HOME/daylight-terminal/drafts`.
  static Directory defaultDirectory({Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'] ?? Directory.systemTemp.path;
    if (Platform.isMacOS) {
      return Directory(p.join(home, 'Library', 'Application Support', 'Daylight Terminal', 'drafts'));
    }
    if (Platform.isWindows) {
      return Directory(p.join(env['LOCALAPPDATA'] ?? p.join(home, 'AppData', 'Local'), 'Daylight Terminal', 'drafts'));
    }
    return Directory(p.join(env['XDG_DATA_HOME'] ?? p.join(home, '.local', 'share'), 'daylight-terminal', 'drafts'));
  }

  /// 이름이 이 폴더 안의 평범한 파일 이름인가 (저장된 값이 깨졌거나 바뀌었어도 폴더 밖을 읽지 않게).
  static bool _safe(String name) => RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name) && !name.startsWith('.');

  /// 탭 목록과 상태를 적는 파일. 글 파일들의 이름이 이 안에 있다.
  static const sessionFile = 'session.json';

  /// 마지막으로 쓴 [sessionFile]의 내용 (같으면 다시 쓰지 않는다).
  String? _written;

  /// [files](이름 → 내용)를 쓰고 그것들을 가리키는 [session]을 적은 뒤, 더는 쓰지 않는 파일을 지운다.
  ///
  /// 쓰는 도중에 전원이 꺼져도 지난번 것이나 새 것 중 하나가 온전히 남게 한다: 글 파일의 이름은 내용이 바뀌면 달라지고
  /// (`TabStateCodec`), 모든 파일은 임시 이름에 쓴 뒤 바꿔 끼우며, 옛 글은 [sessionFile]을 바꾼 다음에야 지운다.
  void save(String session, Map<String, String> files) {
    if (session == _written && File(p.join(directory.path, sessionFile)).existsSync()) return;
    directory.createSync(recursive: true);
    for (final e in files.entries) {
      if (!_safe(e.key)) continue;
      if (!File(p.join(directory.path, e.key)).existsSync()) _writeAtomically(e.key, e.value);
    }
    _writeAtomically(sessionFile, session);
    _written = session;
    for (final f in directory.listSync().whereType<File>()) {
      final name = p.basename(f.path);
      if (name == sessionFile || files.containsKey(name)) continue;
      try {
        f.deleteSync();
      } catch (_) {} // 다른 프로그램(백신 등)이 잡고 있으면 다음에 지운다
    }
  }

  void _writeAtomically(String name, String content) {
    final temp = File(p.join(directory.path, '$name.$pid.tmp'))..writeAsStringSync(content, flush: true);
    temp.renameSync(p.join(directory.path, name));
  }

  /// [save]로 적은 탭 목록과 상태. 없으면 null.
  String? readSession() => read(sessionFile);

  /// 없거나 읽을 수 없으면 null.
  String? read(String? name) {
    if (name == null || !_safe(name)) return null;
    try {
      return File(p.join(directory.path, name)).readAsStringSync();
    } catch (_) {
      return null;
    }
  }

  void clear() {
    _written = null;
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {}
  }
}
