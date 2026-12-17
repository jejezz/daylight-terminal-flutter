import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../state/editor_find.dart';
import '../theme/app_theme.dart';
import '../theme/phosphor_icons.dart';
import '../utils/ui_scale.dart';

/// 편집기 파일 탭 아래의 찾기·바꾸기 막대. 찾는 칸에서 Enter = 다음, Shift+Enter = 이전, 바꾸는 칸에서 Enter = 바꾸기.
/// Esc·F3 같은 단축키는 편집기 칸이 받는다.
class EditorFindBar extends StatefulWidget {
  const EditorFindBar({super.key, required this.find});

  final EditorFind find;

  @override
  State<EditorFindBar> createState() => _EditorFindBarState();
}

class _EditorFindBarState extends State<EditorFindBar> {
  late final _query = TextEditingController(text: find.query);
  late final _replacement = TextEditingController(text: find.replacement);
  late final _queryFocus = FocusNode(onKeyEvent: (_, e) => _onEnter(e, replace: false));
  late final _replaceFocus = FocusNode(onKeyEvent: (_, e) => _onEnter(e, replace: true));
  int _openTick = -1;

  EditorFind get find => widget.find;

  /// Enter를 직접 받는다 — `onSubmitted`는 포커스를 놓아 버린다. 한글 조합 중의 Enter는 IME에 맡긴다.
  KeyEventResult _onEnter(KeyEvent event, {required bool replace}) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.enter && event.logicalKey != LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    final controller = replace ? _replacement : _query;
    if (controller.value.composing.isValid && !controller.value.composing.isCollapsed) return KeyEventResult.ignored;
    if (replace) {
      find.replaceCurrent();
    } else if (HardwareKeyboard.instance.isShiftPressed) {
      find.previous();
    } else {
      find.next();
    }
    return KeyEventResult.handled;
  }

  void _takeFocus() {
    if (_openTick == find.openTick) return;
    _openTick = find.openTick;
    _query.value = TextEditingValue(
      text: find.query,
      selection: TextSelection(baseOffset: 0, extentOffset: find.query.length),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _queryFocus.requestFocus() : null);
  }

  @override
  void dispose() {
    _query.dispose();
    _replacement.dispose();
    _queryFocus.dispose();
    _replaceFocus.dispose();
    super.dispose();
  }

  Widget _field(
    BuildContext context, {
    required Key key,
    required TextEditingController controller,
    required FocusNode focus,
    required String hint,
    required ValueChanged<String> onChanged,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: scheme.outlineVariant),
    );
    return SizedBox(
      height: context.scaled(28),
      child: TextField(
        key: key,
        controller: controller,
        focusNode: focus,
        onChanged: onChanged,
        style: AppFonts.userContent.copyWith(fontSize: 12.5, color: scheme.onSurface),
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12.5, color: scheme.onSurfaceVariant),
          contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm, vertical: AppSpacing.xs),
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(borderSide: BorderSide(color: scheme.primary)),
        ),
      ),
    );
  }

  Widget _button(IconData icon, String tooltip, VoidCallback? onPressed, {Key? key, bool selected = false}) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      key: key,
      tooltip: tooltip,
      iconSize: 16,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 26, height: 26),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: selected ? scheme.primary.withValues(alpha: 0.18) : null,
      ),
      color: selected ? scheme.primary : null,
      icon: PhosphorIcon(icon),
      onPressed: onPressed,
    );
  }

  Widget _textButton(Key key, String label, String tooltip, VoidCallback? onPressed) {
    return Tooltip(
      message: tooltip,
      child: TextButton(
        key: key,
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 28),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: const TextStyle(fontSize: 12),
        ),
        child: Text(label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    return ListenableBuilder(
      listenable: find,
      builder: (context, _) {
        _takeFocus();
        final found = find.count > 0;
        final none = find.query.isNotEmpty && !found;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs, vertical: AppSpacing.xs),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _button(
                    find.replacing ? PhosphorIconsDuotone.caretDown : PhosphorIconsDuotone.caretRight,
                    l10n.editorReplaceToggle(mac ? '⌥⌘F' : 'Ctrl+H'),
                    find.toggleReplacing,
                    key: const ValueKey('find-toggle-replace'),
                  ),
                  Expanded(
                    child: _field(
                      context,
                      key: const ValueKey('find-query'),
                      controller: _query,
                      focus: _queryFocus,
                      hint: l10n.editorFind,
                      onChanged: (v) => find.query = v,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                    child: Text(
                      // "몇 번째 / 찾은 곳 수"
                      find.query.isEmpty ? '' : (found ? '${find.index + 1}/${find.count}' : l10n.editorFindNone),
                      key: const ValueKey('find-count'),
                      style: TextStyle(
                        fontSize: 12,
                        color: none ? scheme.error : scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  _button(
                    PhosphorIconsDuotone.textAa,
                    l10n.editorFindCase,
                    find.toggleCaseSensitive,
                    key: const ValueKey('find-case'),
                    selected: find.caseSensitive,
                  ),
                  _button(
                    PhosphorIconsDuotone.caretUp,
                    l10n.editorFindPrevious,
                    found ? find.previous : null,
                    key: const ValueKey('find-previous'),
                  ),
                  _button(
                    PhosphorIconsDuotone.caretDown,
                    l10n.editorFindNext,
                    found ? find.next : null,
                    key: const ValueKey('find-next'),
                  ),
                  _button(PhosphorIconsDuotone.x, l10n.editorFindClose, find.close, key: const ValueKey('find-close')),
                ],
              ),
              if (find.replacing)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: Row(
                    children: [
                      const SizedBox(width: 26),
                      Expanded(
                        child: _field(
                          context,
                          key: const ValueKey('find-replacement'),
                          controller: _replacement,
                          focus: _replaceFocus,
                          hint: l10n.editorReplaceWith,
                          onChanged: (v) => find.replacement = v,
                        ),
                      ),
                      _textButton(
                        const ValueKey('find-replace'),
                        l10n.editorReplace,
                        l10n.editorReplace,
                        found ? find.replaceCurrent : null,
                      ),
                      _textButton(
                        const ValueKey('find-replace-all'),
                        l10n.editorReplaceAllShort,
                        l10n.editorReplaceAll,
                        found
                            ? () {
                                final messenger = ScaffoldMessenger.of(context);
                                final n = find.replaceAll();
                                messenger
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(SnackBar(
                                    content: Text(l10n.editorReplaced(n)),
                                    duration: const Duration(seconds: 2),
                                  ));
                              }
                            : null,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
