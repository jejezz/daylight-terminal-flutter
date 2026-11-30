import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 사용자가 "비밀번호 저장"을 고른 접속의 비밀번호와 키 암호. 평문으로 디스크에 두지 않고 OS의 보관 기능으로 보호한다.
/// - Windows: DPAPI(`CryptProtectData`, 현재 Windows 사용자만 풀 수 있음)로 암호화한 값을 설정 파일에 둔다.
/// - macOS: 키체인 (`security` 명령, 비밀은 명령줄이 아니라 표준 입력으로 넘긴다).
/// - Linux: Secret Service (`secret-tool`, 비밀은 표준 입력으로). `secret-tool`이 없으면 저장할 수 없다.
abstract class SecretStore {
  /// 이 PC에서 비밀을 안전하게 저장할 수 있는가. false면 "비밀번호 저장" 체크박스를 끈다.
  bool get available;

  Future<String?> read(String id);
  Future<bool> write(String id, String secret);
  Future<void> delete(String id);

  /// 이 OS에 맞는 보관소.
  static SecretStore platform(SharedPreferences prefs) {
    if (Platform.isWindows) return DpapiSecretStore(prefs);
    if (Platform.isMacOS) return KeychainSecretStore();
    if (Platform.isLinux) return SecretToolStore();
    return MemorySecretStore(available: false);
  }
}

/// 테스트용·대체용: 메모리에만 둔다.
class MemorySecretStore implements SecretStore {
  MemorySecretStore({this.available = true});

  @override
  final bool available;
  final values = <String, String>{};

  @override
  Future<String?> read(String id) async => values[id];

  @override
  Future<bool> write(String id, String secret) async {
    if (!available) return false;
    values[id] = secret;
    return true;
  }

  @override
  Future<void> delete(String id) async => values.remove(id);
}

// ───────────────────────── Windows: DPAPI ─────────────────────────

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;
  external Pointer<Uint8> pbData;
}

typedef _ProtectC =
    Int32 Function(Pointer<_DataBlob>, Pointer<Utf16>, Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_DataBlob>);
typedef _ProtectDart =
    int Function(Pointer<_DataBlob>, Pointer<Utf16>, Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, int, Pointer<_DataBlob>);
typedef _UnprotectC =
    Int32 Function(Pointer<_DataBlob>, Pointer<Pointer<Utf16>>, Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_DataBlob>);
typedef _UnprotectDart =
    int Function(Pointer<_DataBlob>, Pointer<Pointer<Utf16>>, Pointer<_DataBlob>, Pointer<Void>, Pointer<Void>, int, Pointer<_DataBlob>);
typedef _LocalFreeC = IntPtr Function(Pointer<Void>);
typedef _LocalFreeDart = int Function(Pointer<Void>);

/// DPAPI로 암호화한 값을 SharedPreferences(키 `ssh_secrets`, id → base64)에 둔다. 같은 Windows 사용자만 풀 수 있다.
class DpapiSecretStore implements SecretStore {
  DpapiSecretStore(this._prefs);

  static const _key = 'ssh_secrets';
  static const _uiForbidden = 0x1;

  /// 다른 프로그램이 같은 사용자 권한으로 이 값을 풀더라도 이 앱의 값인지 맞춰야 풀리게 하는 추가 엔트로피.
  static final _entropy = utf8.encode('daylight-terminal/ssh-secret/v1');

  final SharedPreferences _prefs;

  @override
  bool get available => true;

  Map<String, String> _all() {
    final raw = _prefs.getString(_key);
    if (raw == null) return {};
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return {};
      return {for (final e in m.entries) if (e.key is String && e.value is String) e.key as String: e.value as String};
    } on FormatException {
      return {};
    }
  }

  @override
  Future<String?> read(String id) async {
    final blob = _all()[id];
    if (blob == null) return null;
    try {
      final plain = _crypt(base64Decode(blob), protect: false);
      return plain == null ? null : utf8.decode(plain);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(String id, String secret) async {
    final enc = _crypt(utf8.encode(secret), protect: true);
    if (enc == null) return false;
    final all = _all()..[id] = base64Encode(enc);
    return _prefs.setString(_key, jsonEncode(all));
  }

  @override
  Future<void> delete(String id) async {
    final all = _all();
    if (all.remove(id) == null) return;
    await _prefs.setString(_key, jsonEncode(all));
  }

  static Uint8List? _crypt(List<int> data, {required bool protect}) {
    final crypt32 = DynamicLibrary.open('crypt32.dll');
    final localFree = DynamicLibrary.open('kernel32.dll').lookupFunction<_LocalFreeC, _LocalFreeDart>('LocalFree');
    return using((arena) {
      Pointer<_DataBlob> blob(List<int> bytes) {
        final buf = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
        buf.asTypedList(bytes.length).setAll(0, bytes);
        final b = arena<_DataBlob>();
        b.ref
          ..cbData = bytes.length
          ..pbData = buf;
        return b;
      }

      final input = blob(data);
      final entropy = blob(_entropy);
      final output = arena<_DataBlob>();
      final int ok;
      if (protect) {
        final fn = crypt32.lookupFunction<_ProtectC, _ProtectDart>('CryptProtectData');
        ok = fn(input, nullptr, entropy, nullptr, nullptr, _uiForbidden, output);
      } else {
        final fn = crypt32.lookupFunction<_UnprotectC, _UnprotectDart>('CryptUnprotectData');
        ok = fn(input, nullptr, entropy, nullptr, nullptr, _uiForbidden, output);
      }
      if (ok == 0) return null;
      try {
        return Uint8List.fromList(output.ref.pbData.asTypedList(output.ref.cbData));
      } finally {
        localFree(output.ref.pbData.cast());
      }
    });
  }
}

// ───────────────────────── macOS: 키체인 ─────────────────────────

/// 키체인의 일반 암호 항목 (서비스 [service], 계정 = 접속 id). 값은 base64로 넣어서 `security -i`의 따옴표 처리에
/// 걸리지 않게 하고, 비밀이 명령줄(프로세스 목록)에 보이지 않도록 표준 입력으로 명령을 보낸다.
class KeychainSecretStore implements SecretStore {
  static const service = 'daylight-terminal.ssh';

  @override
  bool get available => true;

  static bool _safeId(String id) => RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(id);

  @override
  Future<String?> read(String id) async {
    if (!_safeId(id)) return null;
    try {
      final r = await Process.run('/usr/bin/security', ['find-generic-password', '-s', service, '-a', id, '-w']);
      if (r.exitCode != 0) return null;
      return utf8.decode(base64Decode((r.stdout as String).trim()));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(String id, String secret) async {
    if (!_safeId(id)) return false;
    try {
      final p = await Process.start('/usr/bin/security', ['-i']);
      p.stdin.writeln('add-generic-password -U -s $service -a $id -w ${base64Encode(utf8.encode(secret))}');
      await p.stdin.close();
      final out = p.stdout.drain<void>();
      final err = p.stderr.drain<void>();
      final code = await p.exitCode;
      await out;
      await err;
      return code == 0 && await read(id) == secret;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> delete(String id) async {
    if (!_safeId(id)) return;
    try {
      await Process.run('/usr/bin/security', ['delete-generic-password', '-s', service, '-a', id]);
    } catch (_) {}
  }
}

// ───────────────────────── Linux: Secret Service ─────────────────────────

class SecretToolStore implements SecretStore {
  static const service = 'daylight-terminal.ssh';

  @override
  bool get available => _available ??= _which('secret-tool');
  bool? _available;

  static bool _which(String name) {
    final path = Platform.environment['PATH'] ?? '';
    return path.split(':').any((dir) => dir.isNotEmpty && File('$dir/$name').existsSync());
  }

  @override
  Future<String?> read(String id) async {
    if (!available) return null;
    try {
      final r = await Process.run('secret-tool', ['lookup', 'service', service, 'account', id]);
      if (r.exitCode != 0) return null;
      final s = r.stdout as String;
      return s.isEmpty ? null : s;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> write(String id, String secret) async {
    if (!available) return false;
    try {
      final p = await Process.start('secret-tool', [
        'store',
        '--label=Daylight Terminal SSH ($id)',
        'service',
        service,
        'account',
        id,
      ]);
      p.stdin.write(secret);
      await p.stdin.close();
      final out = p.stdout.drain<void>();
      final err = p.stderr.drain<void>();
      final code = await p.exitCode;
      await out;
      await err;
      return code == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> delete(String id) async {
    if (!available) return;
    try {
      await Process.run('secret-tool', ['clear', 'service', service, 'account', id]);
    } catch (_) {}
  }
}
