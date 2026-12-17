import 'package:flutter/material.dart';

import '../services/syntax_highlight.dart';

/// 구문 강조에 쓰는 색. 밝은/어두운 테마에서 글이 잘 읽히도록 따로 정했다.
class SyntaxPalette {
  const SyntaxPalette(this._colors);

  final Map<SyntaxClass, Color> _colors;

  static const dark = SyntaxPalette({
    SyntaxClass.comment: Color(0xFF7F8FA6),
    SyntaxClass.shebang: Color(0xFF7F8FA6),
    SyntaxClass.string: Color(0xFF98C379),
    SyntaxClass.variable: Color(0xFF56B6C2),
    SyntaxClass.keyword: Color(0xFFC678DD),
    SyntaxClass.builtin: Color(0xFF61AFEF),
    SyntaxClass.number: Color(0xFFD19A66),
    SyntaxClass.option: Color(0xFFE5C07B),
    SyntaxClass.section: Color(0xFFE5C07B),
    SyntaxClass.key: Color(0xFF61AFEF),
  });

  static const light = SyntaxPalette({
    SyntaxClass.comment: Color(0xFF6A737D),
    SyntaxClass.shebang: Color(0xFF6A737D),
    SyntaxClass.string: Color(0xFF22863A),
    SyntaxClass.variable: Color(0xFF0A7A8A),
    SyntaxClass.keyword: Color(0xFF8A3FB5),
    SyntaxClass.builtin: Color(0xFF1B61C2),
    SyntaxClass.number: Color(0xFFB45A00),
    SyntaxClass.option: Color(0xFF8A6D00),
    SyntaxClass.section: Color(0xFF8A6D00),
    SyntaxClass.key: Color(0xFF1B61C2),
  });

  static SyntaxPalette of(Brightness brightness) => brightness == Brightness.dark ? dark : light;

  TextStyle styleOf(SyntaxClass c) {
    final color = _colors[c]!;
    return switch (c) {
      SyntaxClass.comment => TextStyle(color: color, fontStyle: FontStyle.italic),
      SyntaxClass.shebang || SyntaxClass.section => TextStyle(color: color, fontWeight: FontWeight.w700),
      SyntaxClass.keyword => TextStyle(color: color, fontWeight: FontWeight.w600),
      _ => TextStyle(color: color),
    };
  }
}

/// 입력 칸의 글에 색을 입히는 컨트롤러. 글은 그대로이고 색만 입힌다 (조각을 이어 붙이면 항상 원래 글과 같다).
/// 입력기(IME)로 조합 중인 글(한글 등)의 밑줄도 그대로 유지한다.
class HighlightController extends TextEditingController {
  HighlightController({super.text});

  /// 파일 이름. 어떤 강조를 쓸지 정하는 데 쓴다 (새 파일은 null).
  String? fileName;

  /// 색. 위젯이 테마에 맞춰 넣어 준다. null이면 강조하지 않는다.
  SyntaxPalette? palette;

  String? _cachedText;
  SyntaxKind? _cachedKind;
  List<SyntaxToken> _cachedTokens = const [];

  /// 찾기에서 찾은 곳들 (겹치지 않고 앞에서부터)과 지금 가리키는 곳.
  List<TextRange> _matches = const [];
  int _currentMatch = -1;

  /// 색을 칠하는 곳의 상한 — 한 글자를 큰 파일에서 찾아도 화면이 느려지지 않게, 지금 가리키는 곳의 앞뒤만 칠한다.
  static const maxPaintedMatches = 2000;

  List<TextRange> get shownMatches => _matches;
  int get currentMatch => _currentMatch;

  void showMatches(List<TextRange> matches, int current) {
    if (identical(matches, _matches) && current == _currentMatch) return;
    if (matches.isEmpty && _matches.isEmpty) return;
    _matches = matches;
    _currentMatch = current;
    notifyListeners();
  }

  SyntaxKind get kind => SyntaxHighlight.detect(fileName, text);

  List<SyntaxToken> _tokens(String text, SyntaxKind kind) {
    if (_cachedKind != kind || _cachedText != text) {
      _cachedText = text;
      _cachedKind = kind;
      _cachedTokens = SyntaxHighlight.tokenize(text, kind);
    }
    return _cachedTokens;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final pal = palette;
    final k = kind;
    final colored = pal != null && k != SyntaxKind.none && text.length <= SyntaxHighlight.maxChars;
    if (!colored && _matches.isEmpty) {
      return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    }
    final value = this.value;
    final composing = withComposing && value.isComposingRangeValid && !value.composing.isCollapsed
        ? value.composing
        : null;
    final tokens = colored ? _tokens(text, k) : const <SyntaxToken>[];
    final dark = Theme.of(context).brightness == Brightness.dark;
    final found = TextStyle(backgroundColor: dark ? const Color(0x66D7A100) : const Color(0x80FFD54F));
    final here = TextStyle(
      backgroundColor: dark ? const Color(0xFFB35C00) : const Color(0xFFFF9F43),
      color: dark ? Colors.white : Colors.black,
    );
    final first = _matches.length <= maxPaintedMatches
        ? 0
        : (_currentMatch - maxPaintedMatches ~/ 2).clamp(0, _matches.length - maxPaintedMatches);
    final last = first + maxPaintedMatches < _matches.length ? first + maxPaintedMatches : _matches.length;

    // 색이 바뀔 수 있는 자리(구문 조각, 찾은 곳, 조합 중인 글의 양 끝)에서 잘라 조각을 만든다.
    final cuts = <int>{0, text.length};
    void cut(int start, int end) {
      if (start >= 0 && end <= text.length && start < end) cuts..add(start)..add(end);
    }

    for (final t in tokens) {
      cut(t.start, t.end);
    }
    for (var i = first; i < last; i++) {
      cut(_matches[i].start, _matches[i].end);
    }
    if (composing != null) cut(composing.start, composing.end);
    final points = cuts.toList()..sort();

    final children = <TextSpan>[];
    var token = 0;
    var match = first;
    for (var p = 0; p + 1 < points.length; p++) {
      final s = points[p];
      final e = points[p + 1];
      while (token < tokens.length && tokens[token].end <= s) {
        token++;
      }
      while (match < last && _matches[match].end <= s) {
        match++;
      }
      TextStyle? piece;
      if (token < tokens.length && tokens[token].start <= s) piece = pal!.styleOf(tokens[token].kind);
      if (match < last && _matches[match].start <= s) {
        piece = (piece ?? const TextStyle()).merge(match == _currentMatch ? here : found);
      }
      if (composing != null && composing.start <= s && e <= composing.end) {
        piece = (piece ?? const TextStyle()).merge(const TextStyle(decoration: TextDecoration.underline));
      }
      children.add(TextSpan(text: text.substring(s, e), style: piece));
    }
    return TextSpan(style: style, children: children);
  }
}
