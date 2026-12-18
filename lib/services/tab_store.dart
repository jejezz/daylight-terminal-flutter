import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/serial_settings.dart';
import '../models/ssh_profile.dart';

/// 다시 열 탭 하나. 비밀번호·키 암호는 여기에 없다 (저장하기로 한 것은 OS 보관소에 따로 있다, `ProfileStore`).
sealed class SavedTab {
  const SavedTab({this.title, this.state});

  /// 사용자가 지은 탭 이름 (없으면 자동 이름).
  final String? title;

  /// 탭 안의 상태 (LineSender, 편집기 파일, 터미널 화면, 탐색기 위치). 앱을 끝낼 때만 채운다 (`SessionsController`).
  /// 글은 `DraftStore`의 파일 이름으로만 들어 있다.
  final Map<String, Object?>? state;

  Map<String, Object?> toJson();

  /// [toJson]의 결과에 이름과 상태를 덧붙인다.
  Map<String, Object?> withTitle(Map<String, Object?> json) => {
    ...json,
    'title': ?title,
    'state': ?state,
  };

  static SavedTab? fromJson(Object? json) {
    if (json is! Map) return null;
    final rawTitle = json['title'];
    final title = rawTitle is String && rawTitle.trim().isNotEmpty ? rawTitle.trim() : null;
    final rawState = json['state'];
    final state = rawState is Map ? rawState.cast<String, Object?>() : null;
    try {
      switch (json['type']) {
        case 'ssh':
          final profile = SshProfile.fromJson(json['profile']);
          return profile == null ? null : SavedSshTab(profile, title: title, state: state);
        case 'local':
          final shell = json['shell'], folder = json['folder'];
          return shell is String && folder is String ? SavedLocalTab(shell, folder, title: title, state: state) : null;
        case 'serial':
          final folder = json['folder'], s = json['settings'];
          if (folder is! String || s is! Map || s['port'] is! String) return null;
          return SavedSerialTab(
            SerialSettings(
              portName: s['port'] as String,
              baudRate: s['baud'] is int ? s['baud'] as int : 115200,
              dataBits: SerialSettings.dataBitsChoices.contains(s['dataBits']) ? s['dataBits'] as int : 8,
              parity: SerialParity.values.asNameMap()[s['parity']] ?? SerialParity.none,
              stopBits: SerialSettings.stopBitsChoices.contains(s['stopBits']) ? s['stopBits'] as int : 1,
              flow: SerialFlow.values.asNameMap()[s['flow']] ?? SerialFlow.none,
            ),
            folder,
            title: title,
            state: state,
          );
      }
    } catch (_) {}
    return null;
  }
}

class SavedSshTab extends SavedTab {
  const SavedSshTab(this.profile, {super.title, super.state});
  final SshProfile profile;

  @override
  Map<String, Object?> toJson() => withTitle({'type': 'ssh', 'profile': profile.toJson()});
}

class SavedLocalTab extends SavedTab {
  const SavedLocalTab(this.shellId, this.folder, {super.title, super.state});
  final String shellId;
  final String folder;

  @override
  Map<String, Object?> toJson() => withTitle({'type': 'local', 'shell': shellId, 'folder': folder});
}

class SavedSerialTab extends SavedTab {
  const SavedSerialTab(this.settings, this.folder, {super.title, super.state});
  final SerialSettings settings;
  final String folder;

  @override
  Map<String, Object?> toJson() => withTitle({
    'type': 'serial',
    'folder': folder,
    'settings': {
      'port': settings.portName,
      'baud': settings.baudRate,
      'dataBits': settings.dataBits,
      'parity': settings.parity.name,
      'stopBits': settings.stopBits,
      'flow': settings.flow.name,
    },
  });
}

/// 열려 있던 탭 목록과 선택된 탭.
class SavedTabs {
  const SavedTabs(this.tabs, this.selected);
  final List<SavedTab> tabs;
  final int selected;

  /// 탭 안의 상태를 뺀 목록.
  SavedTabs withoutState() => SavedTabs([for (final t in tabs) SavedTab.fromJson({...t.toJson()}..remove('state'))!], selected);

  String encode() => jsonEncode({'selected': selected, 'tabs': [for (final t in tabs) t.toJson()]});

  /// 읽을 수 없는 것(깨진 값, 모르는 종류)은 건너뛴다.
  static SavedTabs? decode(String? raw) {
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map || json['tabs'] is! List) return null;
      final tabs = [for (final t in json['tabs'] as List) ?SavedTab.fromJson(t)];
      final sel = json['selected'];
      return SavedTabs(tabs, sel is int ? sel.clamp(0, tabs.isEmpty ? 0 : tabs.length - 1) : 0);
    } on FormatException {
      return null;
    }
  }
}

/// 마지막으로 열어 둔 탭을 SharedPreferences에 저장한다.
class TabStore {
  TabStore(this._prefs);

  static const _key = 'open_tabs';

  final SharedPreferences _prefs;

  static Future<TabStore> load() async => TabStore(await SharedPreferences.getInstance());

  SavedTabs? read() => SavedTabs.decode(_prefs.getString(_key));

  /// 저장된 것과 같으면 쓰지 않는다 (시리얼처럼 자주 알리는 탭이 있어도 디스크를 덜 쓴다).
  Future<void> write(SavedTabs tabs) async {
    final raw = tabs.encode();
    if (_prefs.getString(_key) == raw) return;
    await _prefs.setString(_key, raw);
  }

  Future<void> clear() => _prefs.remove(_key);
}
