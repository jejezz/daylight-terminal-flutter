import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 앱을 켤 때 지난번 작업(탭, 연결, 편집기·LineSender 내용)을 되살리는 방법.
enum RestoreMode {
  /// 켤 때마다 물어본다 (기본).
  ask,

  /// 묻지 않고 되살린다.
  always,

  /// 되살리지 않고 기억도 하지 않는다.
  never,
}

/// 설정 키는 `restore_mode`(ask/always/never). 예전 키 `restore_tabs`(bool)가 false였으면 never로 옮긴다.
class RestorePrefs extends ChangeNotifier {
  RestorePrefs._(this._prefs, this._mode);

  static const _key = 'restore_mode';
  static const _legacyKey = 'restore_tabs';

  final SharedPreferences _prefs;
  RestoreMode _mode;

  static Future<RestorePrefs> load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = RestoreMode.values.asNameMap()[prefs.getString(_key)];
    final legacy = prefs.getBool(_legacyKey);
    return RestorePrefs._(prefs, saved ?? (legacy == false ? RestoreMode.never : RestoreMode.ask));
  }

  RestoreMode get mode => _mode;

  /// 기억하는가 (never가 아니면).
  bool get enabled => _mode != RestoreMode.never;

  Future<void> setMode(RestoreMode value) async {
    if (value == _mode) return;
    _mode = value;
    notifyListeners();
    await _prefs.setString(_key, value.name);
    await _prefs.remove(_legacyKey);
  }

  /// 켜면 [RestoreMode.ask], 끄면 [RestoreMode.never].
  Future<void> setEnabled(bool value) async {
    if (value == enabled) return;
    await setMode(value ? RestoreMode.ask : RestoreMode.never);
  }

  Future<void> reset() async {
    _mode = RestoreMode.ask;
    notifyListeners();
    await _prefs.remove(_key);
    await _prefs.remove(_legacyKey);
  }
}
