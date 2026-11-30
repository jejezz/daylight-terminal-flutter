import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/ssh_profile.dart';
import 'secret_store.dart';

/// 저장해 둔 비밀번호와 키 암호 (사용자가 "비밀번호 저장"을 골랐을 때만).
class SshSecret {
  const SshSecret({this.password, this.passphrase});

  final String? password;
  final String? passphrase;

  bool get isEmpty => (password ?? '').isEmpty && (passphrase ?? '').isEmpty;

  String encode() => jsonEncode({'p': ?password, 'k': ?passphrase});

  static SshSecret? decode(String? raw) {
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return null;
      final p = m['p'], k = m['k'];
      return SshSecret(password: p is String ? p : null, passphrase: k is String ? k : null);
    } on FormatException {
      return null;
    }
  }
}

/// 접속 정보 목록과 신뢰한 호스트 키(TOFU)를 SharedPreferences에 저장한다.
/// 비밀번호·키 암호는 사용자가 고른 접속만 OS 보관소([SecretStore])에 저장한다 (설정 파일에 평문으로 두지 않는다).
class ProfileStore {
  ProfileStore(this._prefs, {SecretStore? secrets}) : _secrets = secrets ?? secretStoreFactory(_prefs);

  static const _profilesKey = 'ssh_profiles';
  static const _hostKeysKey = 'ssh_known_hosts';

  /// 비밀을 저장해 둔 접속 id 목록 (보관소에 묻지 않고 바로 알 수 있게).
  static const _savedSecretsKey = 'ssh_saved_secrets';

  /// 테스트는 메모리 보관소로 바꾼다 (`test/flutter_test_config.dart`) — 실제 키체인을 건드리지 않게.
  static SecretStore Function(SharedPreferences prefs) secretStoreFactory = SecretStore.platform;

  final SharedPreferences _prefs;
  final SecretStore _secrets;

  static Future<ProfileStore> load({SecretStore? secrets}) async =>
      ProfileStore(await SharedPreferences.getInstance(), secrets: secrets);

  // ───────────────────────── 비밀번호 저장 ─────────────────────────

  /// 이 PC에서 비밀번호를 저장할 수 있는가 (Linux에 `secret-tool`이 없으면 false).
  bool get canSaveSecrets => _secrets.available;

  bool hasSecret(String id) => (_prefs.getStringList(_savedSecretsKey) ?? const []).contains(id);

  Future<SshSecret?> secretFor(String id) async {
    if (!hasSecret(id)) return null;
    return SshSecret.decode(await _secrets.read(id));
  }

  /// 저장했으면 true. 빈 비밀은 지운다.
  Future<bool> saveSecret(String id, SshSecret secret) async {
    if (secret.isEmpty) {
      await deleteSecret(id);
      return true;
    }
    if (!await _secrets.write(id, secret.encode())) return false;
    final ids = {...?_prefs.getStringList(_savedSecretsKey), id};
    await _prefs.setStringList(_savedSecretsKey, ids.toList());
    return true;
  }

  Future<void> deleteSecret(String id) async {
    final ids = [...?_prefs.getStringList(_savedSecretsKey)];
    final had = ids.remove(id);
    await _secrets.delete(id);
    if (had) await _prefs.setStringList(_savedSecretsKey, ids);
  }

  List<SshProfile> profiles() {
    final raw = _prefs.getString(_profilesKey);
    if (raw == null) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return [for (final j in decoded) ?SshProfile.fromJson(j)];
    } on FormatException {
      return [];
    }
  }

  Future<void> saveProfile(SshProfile profile) async {
    final list = profiles();
    final i = list.indexWhere((p) => p.id == profile.id);
    if (i == -1) {
      list.add(profile);
    } else {
      list[i] = profile;
    }
    await _prefs.setString(_profilesKey, jsonEncode([for (final p in list) p.toJson()]));
  }

  Future<void> deleteProfile(String id) async {
    final list = profiles()..removeWhere((p) => p.id == id);
    await _prefs.setString(_profilesKey, jsonEncode([for (final p in list) p.toJson()]));
    await deleteSecret(id);
  }

  Map<String, String> _hostKeys() {
    final raw = _prefs.getString(_hostKeysKey);
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is String) e.key as String: e.value as String,
      };
    } on FormatException {
      return {};
    }
  }

  String? knownHostKey(String host, int port) => _hostKeys()['$host:$port'];

  Future<void> trustHostKey(String host, int port, String fingerprint) async {
    final keys = _hostKeys()..['$host:$port'] = fingerprint;
    await _prefs.setString(_hostKeysKey, jsonEncode(keys));
  }
}
