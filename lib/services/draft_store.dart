import 'dart:io';

import 'package:path/path.dart' as p;

/// 앱을 끝낼 때 탭의 글(LineSender, 저장하지 않은 편집기 파일, 터미널 화면)을 다음에 되살리려고 적어 두는 폴더.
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

  /// 지금 있는 것을 모두 지우고 [files](이름 → 내용)를 쓴다.
  void replaceAll(Map<String, String> files) {
    clear();
    if (files.isEmpty) return;
    directory.createSync(recursive: true);
    for (final e in files.entries) {
      if (!_safe(e.key)) continue;
      File(p.join(directory.path, e.key)).writeAsStringSync(e.value, flush: true);
    }
  }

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
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {}
  }
}
