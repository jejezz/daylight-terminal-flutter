// From jejezz/application-release-templates common/ (conventions/title-bar.md)

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('app/title_bar');

/// 제목 표시줄에서 제목을 숨기는 OS인가. 숨기면 앱 바가 파일 이름을 대신 보인다.
/// Linux는 창 관리자가 제목 표시줄을 그리므로 제목을 그대로 둔다.
bool get titleBarHidesTitle => Platform.isWindows || Platform.isMacOS;

typedef TitleBarColors = ({Color caption, Color activeText, Color inactiveText});

/// 제목 표시줄의 색. 면은 활성 상태와 무관하게 바로 아래 앱 바와 같고, 글자(와 Windows의
/// 창 단추)만 비활성일 때 옅어진다. 앱 바에 배경색을 따로 준 앱은 그 색을 [background]로 넘긴다.
TitleBarColors titleBarColorsFor(ThemeData theme, {Color? background}) {
  final base = theme.scaffoldBackgroundColor;
  return (
    caption: Color.alphaBlend(background ?? theme.appBarTheme.backgroundColor ?? base, base),
    activeText: theme.colorScheme.onSurface,
    inactiveText: theme.colorScheme.onSurfaceVariant,
  );
}

/// 제목 표시줄을 [theme]에 맞춘다. 시작할 때와 테마가 바뀔 때마다 부른다.
/// 앱 바가 없는 창은 [hideTitle]을 `false`로 해서 이름을 남긴다.
///
/// 그리는 것은 OS다. 활성·비활성 전환, Windows 고대비 테마, macOS 전체 화면은 러너가 처리한다
/// (windows/runner/title_bar.cpp, macos/Runner/MainFlutterWindow.swift의 `TitleBarStyle`).
Future<void> applyTitleBarStyle(ThemeData theme, {Color? background, bool hideTitle = true}) async {
  if (!titleBarHidesTitle || Platform.environment.containsKey('FLUTTER_TEST')) return;
  final c = titleBarColorsFor(theme, background: background);
  await _channel.invokeMethod<void>('setStyle', [
    c.caption.toARGB32(),
    c.activeText.toARGB32(),
    c.inactiveText.toARGB32(),
    hideTitle,
  ]);
}
