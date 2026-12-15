import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Daylight 앱끼리 서로를 찾는 가장 가벼운 방법 — 공용 등록 파일.
///
/// 앱은 실행할 때 자기 이름·실행 파일 경로·할 수 있는 일을 `apps.json`에 적고,
/// 다른 앱은 그 파일을 읽어 필요한 앱의 실행 파일을 명령줄로 부른다. 서버도
/// 공유 코드도 없다. 이 파일은 앱마다 똑같이 둔다(`lib/interop/app_registry.dart`).
///
/// 파일 모양:
/// ```json
/// {"version":1,"apps":{"dove-zip":{"name":"Dove Zip","exe":"C:\\...\\dove_zip.exe",
///   "capabilities":["compress","extract"],"updatedAt":"2026-12-15T09:00:00.000"}}}
/// ```
class RegisteredApp {
  const RegisteredApp({
    required this.id,
    required this.name,
    required this.exe,
    required this.capabilities,
  });

  /// 저장소 이름에서 `-flutter`를 뺀 식별자 — 예: `dove-zip`.
  final String id;
  final String name;
  final String exe;

  /// 명령줄로 맡길 수 있는 일 — 예: `compress`, `extract`, `terminal`.
  final Set<String> capabilities;

  bool can(String capability) => capabilities.contains(capability);

  Map<String, Object?> toJson() => {
        'name': name,
        'exe': exe,
        'capabilities': capabilities.toList()..sort(),
        'updatedAt': DateTime.now().toIso8601String(),
      };
}

class AppRegistry {
  /// [file]을 바꾸면 테스트가 임시 폴더를 쓸 수 있다.
  AppRegistry({File? file}) : file = file ?? defaultFile();

  final File file;

  /// Windows `%APPDATA%\Daylight\apps.json`, macOS
  /// `~/Library/Application Support/Daylight/apps.json`, Linux
  /// `$XDG_CONFIG_HOME/daylight/apps.json`(없으면 `~/.config`).
  static File defaultFile() {
    final env = Platform.environment;
    if (Platform.isWindows) {
      final base = env['APPDATA'] ?? p.join(env['USERPROFILE'] ?? '.', 'AppData', 'Roaming');
      return File(p.join(base, 'Daylight', 'apps.json'));
    }
    final home = env['HOME'] ?? '.';
    if (Platform.isMacOS) {
      return File(p.join(home, 'Library', 'Application Support', 'Daylight', 'apps.json'));
    }
    final base = env['XDG_CONFIG_HOME'] ?? p.join(home, '.config');
    return File(p.join(base, 'daylight', 'apps.json'));
  }

  Map<String, Object?> _read() {
    try {
      final data = jsonDecode(file.readAsStringSync());
      if (data is Map<String, Object?> && data['apps'] is Map) return data;
    } catch (_) {
      // 없거나 깨진 파일은 빈 등록부로 본다.
    }
    return {'version': 1, 'apps': <String, Object?>{}};
  }

  /// [app]을 적는다. 실패해도 앱 실행을 막지 않는다(등록은 덤이다).
  void register(RegisteredApp app) {
    try {
      final data = _read();
      (data['apps']! as Map<String, Object?>)[app.id] = app.toJson();
      file.parent.createSync(recursive: true);
      // 쓰는 도중 다른 앱이 읽다가 깨진 파일을 보지 않도록 새 파일을 만든 뒤 바꾼다.
      final temp = File('${file.path}.$pid.tmp');
      temp.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(data));
      temp.renameSync(file.path);
    } catch (_) {}
  }

  /// [id] 앱이 등록돼 있고 실행 파일이 아직 있으며 [capability]를 하면 돌려준다.
  /// 지워진 앱이 남긴 항목은 없는 것으로 본다.
  RegisteredApp? find(String id, {String? capability}) {
    final entry = (_read()['apps']! as Map)[id];
    if (entry is! Map) return null;
    final exe = entry['exe'];
    if (exe is! String || !File(exe).existsSync()) return null;
    final capabilities = {
      for (final c in (entry['capabilities'] as List? ?? const [])) c.toString(),
    };
    if (capability != null && !capabilities.contains(capability)) return null;
    return RegisteredApp(
      id: id,
      name: entry['name']?.toString() ?? id,
      exe: exe,
      capabilities: capabilities,
    );
  }
}
