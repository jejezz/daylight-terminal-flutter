import 'package:daylight_terminal/services/special_chars.dart';
import 'package:daylight_terminal/widgets/sender_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<SpecialKind> harmful(String text) => [
    for (final c in SpecialChars.find(text))
      if (c.harmful) c.kind,
  ];

  test('평범한 글(한글, 탭, 이모지 결합)은 문제 삼지 않는다', () {
    expect(harmful('ls -al /tmp \\\n\t한글 👨‍👩‍👧 '), isEmpty);
  });

  test('안 보이는 문자, 특수 공백, 따옴표, \\ 뒤 공백, 혼자 있는 CR을 찾는다', () {
    expect(harmful('a b​c﻿'), [SpecialKind.space, SpecialKind.invisible, SpecialKind.invisible]);
    expect(harmful('echo “x”'), [SpecialKind.lookalike, SpecialKind.lookalike]);
    expect(harmful('a \\ \nb'), [SpecialKind.trailing]);
    expect(harmful('a\rb'), [SpecialKind.invisible]);
  });

  test('정리: ASCII로 바꾸고 지우며 커서는 같은 글자에 남는다', () {
    const text = 'echo “hi” \\ ​\nnext';
    final result = SpecialChars.clean(text, text.indexOf('next'));
    expect(result.text, 'echo "hi" \\\nnext');
    expect(result.cursor, result.text.indexOf('next'));
  });

  test('HTML 메일에서 복사한 명령: 섞여 온 문자를 정리한다', () {
    const pasted =
        'am start -n com.example/.Update_Activity \\ \n'
        '  --es ip​ “192.168.0.100”﻿\\\n'
        '--es file ￼"a.zip"';
    expect(
      SpecialChars.clean(pasted, 0).text,
      'am start -n com.example/.Update_Activity \\\n'
      '  --es ip "192.168.0.100"\\\n'
      '--es file "a.zip"',
    );
  });

  test('CRLF는 들어오는 즉시 LF가 되고 커서가 맞춰진다. 혼자 있는 CR은 둔다', () {
    final controller = SenderController();
    addTearDown(controller.dispose);
    controller.value = const TextEditingValue(text: 'a\r\nb\r\nc\rd', selection: TextSelection.collapsed(offset: 6));
    expect(controller.text, 'a\nb\nc\rd');
    expect(controller.selection.baseOffset, 4);
  });

  testWidgets('화면에는 기호를 그리지만 글은 그대로이고 길이가 같다', (tester) async {
    final controller = SenderController()..text = 'a b​\tc \\ ';
    addTearDown(controller.dispose);
    late TextSpan span;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            span = controller.buildTextSpan(context: context, withComposing: false);
            return const SizedBox();
          },
        ),
      ),
    );
    expect(span.toPlainText(), 'a␣b¦\tc \\·');
    expect(span.toPlainText().length, controller.text.length);
  });
}
