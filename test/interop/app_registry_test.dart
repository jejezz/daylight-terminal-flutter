import 'dart:io';

import 'package:daylight_terminal/interop/app_registry.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late AppRegistry registry;
  late String exe;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('app_registry_test');
    registry = AppRegistry(file: File(p.join(dir.path, 'Daylight', 'apps.json')));
    exe = p.join(dir.path, 'dove_zip.exe');
    File(exe).writeAsStringSync('');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  RegisteredApp app({Set<String> capabilities = const {'compress', 'extract'}, String? exePath}) =>
      RegisteredApp(id: 'dove-zip', name: 'Dove Zip', exe: exePath ?? exe, capabilities: capabilities);

  test('등록한 앱을 찾는다', () {
    registry.register(app());
    final found = registry.find('dove-zip', capability: 'compress');
    expect(found, isNotNull);
    expect(found!.exe, exe);
    expect(found.can('extract'), isTrue);
  });

  test('등록 파일이 없으면 null', () {
    expect(registry.find('dove-zip'), isNull);
  });

  test('할 수 없는 일을 물으면 null', () {
    registry.register(app(capabilities: {'extract'}));
    expect(registry.find('dove-zip', capability: 'compress'), isNull);
  });

  test('실행 파일이 사라진 항목은 없는 것으로 본다', () {
    registry.register(app());
    File(exe).deleteSync();
    expect(registry.find('dove-zip'), isNull);
  });

  test('깨진 파일은 빈 등록부로 보고 다시 쓴다', () {
    registry.file.parent.createSync(recursive: true);
    registry.file.writeAsStringSync('{ not json');
    expect(registry.find('dove-zip'), isNull);
    registry.register(app());
    expect(registry.find('dove-zip'), isNotNull);
  });

  test('다른 앱의 항목을 지우지 않는다', () {
    registry.register(const RegisteredApp(id: 'other', name: 'Other', exe: 'x', capabilities: {}));
    registry.register(app());
    final text = registry.file.readAsStringSync();
    expect(text, contains('"other"'));
    expect(text, contains('"dove-zip"'));
  });
}
