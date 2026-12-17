import 'package:flutter/material.dart';

import 'remote_editor_controller.dart';

/// 편집기의 찾기·바꾸기 상태. 지금 보이는 파일([RemoteEditorController.current])에서 찾고, 찾은 곳을 본문
/// ([HighlightController])에 색으로 알려 준다. 파일 탭을 바꾸면 그 파일에서 다시 찾는다.
class EditorFind extends ChangeNotifier {
  EditorFind(this._editor) {
    _editor.addListener(_onEditor);
  }

  final RemoteEditorController _editor;

  bool _open = false;
  bool _replacing = false;
  bool _caseSensitive = false;
  String _query = '';
  String replacement = '';

  EditorDocument? _doc;
  String _text = '';
  List<TextRange> _matches = const [];
  int _index = -1;

  /// 막대를 열(다시 열) 때마다 늘어난다 — 찾는 칸이 글을 다시 채우고 포커스를 가져간다.
  int openTick = 0;

  /// 지금 찾은 곳을 화면에 보여야 할 때마다 늘어난다.
  int revealTick = 0;

  /// 막대를 닫을 때마다 늘어난다 — 본문이 포커스를 되찾는다.
  int closeTick = 0;

  bool get isOpen => _open;
  bool get replacing => _replacing;
  bool get caseSensitive => _caseSensitive;
  String get query => _query;
  List<TextRange> get matches => _matches;

  /// 지금 가리키는 곳 (0부터, 찾은 곳이 없으면 -1).
  int get index => _index;
  int get count => _matches.length;

  /// 막대를 연다. 본문에서 한 줄짜리 글을 골라 두었으면 그것을 찾는다. [replace]면 바꾸기 줄도 편다.
  void open({bool replace = false}) {
    final doc = _editor.current;
    if (doc == null) return;
    final selection = doc.text.selection;
    var anchor = selection.isValid ? selection.start : 0;
    if (selection.isValid && !selection.isCollapsed) {
      final selected = selection.textInside(doc.text.text);
      if (!selected.contains('\n')) _query = selected;
    }
    _open = true;
    _replacing = _replacing || replace;
    openTick++;
    _attach(doc);
    _search(anchor);
    _reveal();
    notifyListeners();
  }

  void close() {
    if (!_open) return;
    _open = false;
    _replacing = false;
    closeTick++;
    _detach();
    _matches = const [];
    _index = -1;
    notifyListeners();
  }

  void toggleReplacing() {
    _replacing = !_replacing;
    notifyListeners();
  }

  set query(String value) {
    if (value == _query) return;
    // 지금 가리키는 곳에서부터 다시 찾는다 (글자를 더 칠 때 뒤로 튀지 않게).
    final anchor = _anchor();
    _query = value;
    _search(anchor);
    _reveal();
    notifyListeners();
  }

  void toggleCaseSensitive() {
    final anchor = _anchor();
    _caseSensitive = !_caseSensitive;
    _search(anchor);
    _reveal();
    notifyListeners();
  }

  void next() => _step(1);
  void previous() => _step(-1);

  void _step(int by) {
    if (_matches.isEmpty) return;
    _index = (_index + by) % _matches.length;
    _paint();
    _reveal();
    notifyListeners();
  }

  /// 지금 가리키는 곳을 바꾸고 다음 곳으로 간다.
  void replaceCurrent() {
    final doc = _doc;
    if (doc == null || _index < 0) return;
    final range = _matches[_index];
    final end = range.start + replacement.length;
    doc.text.value = TextEditingValue(
      text: doc.text.text.replaceRange(range.start, range.end, replacement),
      selection: TextSelection.collapsed(offset: end),
    );
    // 바꾼 글 안에서는 다시 찾지 않는다.
    _search(end);
    _reveal();
    notifyListeners();
  }

  /// 모두 바꾸고 바꾼 곳 수를 돌려준다.
  int replaceAll() {
    final doc = _doc;
    if (doc == null || _matches.isEmpty) return 0;
    final source = doc.text.text;
    final out = StringBuffer();
    var from = 0;
    for (final m in _matches) {
      out
        ..write(source.substring(from, m.start))
        ..write(replacement);
      from = m.end;
    }
    out.write(source.substring(from));
    final replaced = _matches.length;
    final text = out.toString();
    final cursor = doc.text.selection.isValid ? doc.text.selection.start.clamp(0, text.length) : 0;
    doc.text.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: cursor));
    _search(cursor);
    notifyListeners();
    return replaced;
  }

  int _anchor() {
    if (_index >= 0) return _matches[_index].start;
    final selection = _doc?.text.selection;
    return selection != null && selection.isValid ? selection.start : 0;
  }

  /// [anchor] 뒤의 첫 곳을 가리킨다 (없으면 처음으로 돌아간다).
  void _search(int anchor) {
    final doc = _doc;
    _text = doc?.text.text ?? '';
    _matches = _query.isEmpty
        ? const []
        : [
            for (final m in RegExp(RegExp.escape(_query), caseSensitive: _caseSensitive).allMatches(_text))
              TextRange(start: m.start, end: m.end),
          ];
    if (_matches.isEmpty) {
      _index = -1;
    } else {
      final i = _matches.indexWhere((m) => m.start >= anchor);
      _index = i == -1 ? 0 : i;
    }
    _paint();
  }

  /// 본문의 색과, 막대를 닫았을 때 커서가 있을 자리(선택)를 맞춘다.
  void _paint() {
    final doc = _doc;
    if (doc == null) return;
    doc.text.showMatches(_matches, _index);
  }

  void _reveal() {
    final doc = _doc;
    if (doc == null || _index < 0) return;
    final m = _matches[_index];
    doc.text.selection = TextSelection(baseOffset: m.start, extentOffset: m.end);
    revealTick++;
  }

  void _attach(EditorDocument doc) {
    if (_doc == doc) return;
    _detach();
    _doc = doc;
    doc.text.addListener(_onText);
  }

  void _detach() {
    final doc = _doc;
    _doc = null;
    if (doc == null || !_editor.documents.contains(doc)) return; // 닫힌 파일은 이미 버려졌다
    doc.text.removeListener(_onText);
    doc.text.showMatches(const [], -1);
  }

  /// 본문을 고치면 다시 찾는다 (커서가 있는 곳부터).
  void _onText() {
    final doc = _doc;
    if (doc == null || doc.text.text == _text) return;
    final selection = doc.text.selection;
    _search(selection.isValid ? selection.start : 0);
    notifyListeners();
  }

  void _onEditor() {
    if (!_open) return;
    final doc = _editor.current;
    if (doc == _doc) return;
    if (doc == null) {
      close();
      return;
    }
    _attach(doc);
    _search(doc.text.selection.isValid ? doc.text.selection.start : 0);
    notifyListeners();
  }

  @override
  void dispose() {
    _editor.removeListener(_onEditor);
    _detach();
    super.dispose();
  }
}
