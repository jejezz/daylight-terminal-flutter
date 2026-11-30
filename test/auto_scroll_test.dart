import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm2/ui.dart' as xterm_ui;
import 'package:xterm2/xterm.dart';

/// 터미널의 자동 스크롤 멈춤·재개 (`TerminalFollow`, xterm2 복사본의 고친 점).
void main() {
  late Terminal terminal;
  late xterm_ui.TerminalController controller;
  late ScrollController scroll;
  var written = 0;

  Future<void> pump(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> start(WidgetTester tester, {int maxLines = 200}) async {
    terminal = Terminal(maxLines: maxLines);
    controller = xterm_ui.TerminalController();
    scroll = ScrollController();
    written = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 600,
            height: 300,
            child: xterm_ui.TerminalView(terminal, controller: controller, scrollController: scroll),
          ),
        ),
      ),
    );
    await pump(tester);
  }

  Future<void> write(WidgetTester tester, int lines) async {
    for (var i = 0; i < lines; i++) {
      terminal.write('line ${written++}\r\n');
    }
    await pump(tester);
  }

  /// 화면 맨 위에 보이는 줄의 글.
  String topLine() {
    final height = (scroll.position.maxScrollExtent + scroll.position.viewportDimension) / terminal.buffer.lines.length;
    final index = (scroll.offset / height).round().clamp(0, terminal.buffer.lines.length - 1);
    return terminal.buffer.lines[index].getText().trim();
  }

  bool atBottom() => (scroll.offset - scroll.position.maxScrollExtent).abs() < 1;

  testWidgets('follows output until the user scrolls up, then holds and counts new lines', (tester) async {
    await start(tester);
    await write(tester, 60);
    expect(atBottom(), isTrue);
    expect(controller.follow.following, isTrue);

    scroll.jumpTo(scroll.position.maxScrollExtent / 2);
    await pump(tester);
    expect(controller.follow.following, isFalse);
    final held = topLine();

    await write(tester, 20);
    expect(topLine(), held);
    expect(controller.follow.newLines, 20);

    controller.follow.resume();
    await pump(tester);
    expect(atBottom(), isTrue);
    expect(controller.follow.following, isTrue);
    expect(controller.follow.newLines, 0);
  });

  testWidgets('a held view stays on the same text while a full scrollback drops old lines', (tester) async {
    await start(tester, maxLines: 100);
    await write(tester, 150); // 가득 찼다
    scroll.jumpTo(scroll.position.maxScrollExtent - 600);
    await pump(tester);
    final held = topLine();
    expect(held, startsWith('line'));

    await write(tester, 15);
    expect(topLine(), held);
    expect(controller.follow.newLines, 15);
  });

  testWidgets('pause holds the view even at the bottom; scrolling to the bottom resumes', (tester) async {
    await start(tester);
    await write(tester, 60);
    controller.follow.pause();
    await pump(tester);
    final held = topLine();
    await write(tester, 10);
    expect(topLine(), held);
    expect(atBottom(), isFalse);
    expect(controller.follow.following, isFalse);

    scroll.jumpTo(scroll.position.maxScrollExtent);
    await pump(tester);
    expect(controller.follow.following, isTrue);
    expect(controller.follow.paused, isFalse);
    await write(tester, 5);
    expect(atBottom(), isTrue);
  });

  testWidgets('a screen clear from the program does not pull a held view down', (tester) async {
    await start(tester);
    await write(tester, 80);
    scroll.jumpTo(100);
    await pump(tester);
    final held = topLine();
    terminal.write('\x1b[2J\x1b[H');
    await pump(tester);
    expect(topLine(), held);
    expect(controller.follow.following, isFalse);
  });
}
