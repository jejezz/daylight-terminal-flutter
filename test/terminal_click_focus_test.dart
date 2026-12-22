import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/xterm.dart';

void main() {
  // 글을 고른 채 다른 곳에 갔다가 터미널을 클릭하면, 선택을 지우면서 포커스(커서)도 돌아와야 한다.
  testWidgets('선택이 있는 터미널을 클릭하면 선택을 지우고 포커스를 가져온다', (tester) async {
    final terminal = Terminal();
    final controller = TerminalController();
    final terminalFocus = FocusNode();
    final otherFocus = FocusNode();
    addTearDown(terminalFocus.dispose);
    addTearDown(otherFocus.dispose);
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            TextField(focusNode: otherFocus),
            Expanded(
              child: TerminalView(terminal, controller: controller, focusNode: terminalFocus, autofocus: true),
            ),
          ],
        ),
      ),
    ));
    terminal.write('hello world');
    await tester.pump();

    controller.setSelection(
      terminal.buffer.createAnchor(0, 0),
      terminal.buffer.createAnchor(5, 0),
    );
    otherFocus.requestFocus();
    await tester.pump();
    expect(terminalFocus.hasFocus, isFalse);

    await tester.tap(find.byType(TerminalView));
    await tester.pump(const Duration(milliseconds: 500));

    expect(controller.selection, isNull);
    expect(terminalFocus.hasFocus, isTrue);
    expect(tester.testTextInput.hasAnyClients, isTrue);
  });
}
