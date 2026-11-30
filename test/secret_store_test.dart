import 'dart:io';

import 'package:daylight_terminal/services/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 실제 DPAPI로 암호화·복호화한다 (Windows에서만).
void main() {
  test('DPAPI round trip keeps the secret out of the stored value', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = DpapiSecretStore(prefs);
    const secret = '{"p":"비밀 pass word!"}';
    expect(await store.write('42', secret), isTrue);
    final stored = prefs.getString('ssh_secrets')!;
    expect(stored, isNot(contains('pass word')));
    expect(await store.read('42'), secret);
    expect(await DpapiSecretStore(prefs).read('42'), secret);
    await store.delete('42');
    expect(await store.read('42'), isNull);
  }, skip: !Platform.isWindows);
}
