// portside-flutter의 hex_view.dart에서 가져와 고침.
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../settings/terminal_prefs.dart';
import '../state/hex_view_controller.dart';
import '../state/serial_session.dart';
import '../theme/app_theme.dart';
import 'follow_button.dart';
import 'hex_actions.dart';

/// 실제로 받은 바이트([SerialSession.rawBytes])를 hex dump로 보여 주는 읽기 전용 보기. 터미널 화면과 달리
/// 로컬 에코나 키 입력을 반영하지 않는다 — 오직 "진짜로 들어온 바이트"만 보인다. 글꼴은 터미널과 같다.
///
/// 보이는 줄만 만든다. 자동 스크롤은 터미널과 같게, 위로 스크롤하거나 줄을 고르면 멈추고 맨 아래로 가면 다시 따라간다.
/// 줄을 클릭(Shift+클릭, 끌기)해 고르고 Ctrl+C(⌘C)나 오른쪽 클릭 메뉴로 복사한다.
class HexView extends StatefulWidget {
  const HexView({super.key});

  @override
  State<HexView> createState() => _HexViewState();
}

class _HexViewState extends State<HexView> {
  static const _padding = AppSpacing.sm;

  /// 세로 스크롤바 위의 클릭은 줄 선택이 아니다.
  static const _scrollbarWidth = 14.0;

  late final HexViewController _hex;
  final _scroll = ScrollController();
  final _focus = FocusNode(debugLabel: 'hex-view');

  /// 사용자가 맨 아래에 있는가 (일시 정지는 따로 [HexViewController.follow]에 있다).
  bool _atBottom = true;
  int _resumeGeneration = 0;

  /// 지난번에 그린 첫 줄 번호 (버려진 줄만큼 보던 위치를 올린다).
  int _firstRow = 0;

  /// 따라가기를 멈춘 때의 마지막 줄 다음 번호 (새로 쌓인 줄 수).
  int _heldEnd = 0;

  /// 보기를 바꿔 가려진 동안에도 기억하는 스크롤 위치.
  double _offset = 0;
  bool _restoreOffset = false;
  bool _dragging = false;
  double _rowHeight = 16;

  bool get _following => _atBottom && !_hex.follow.paused;

  @override
  void initState() {
    super.initState();
    _hex = context.read<SerialSession>().hexView;
    _resumeGeneration = _hex.follow.resumeGeneration;
    _firstRow = _hex.firstRow;
    _scroll.addListener(_onScroll);
    _hex.addListener(_rebuild);
    _hex.follow.addListener(_onFollow);
  }

  @override
  void dispose() {
    _hex.removeListener(_rebuild);
    _hex.follow.removeListener(_onFollow);
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _onFollow() {
    final generation = _hex.follow.resumeGeneration;
    if (generation != _resumeGeneration) {
      _resumeGeneration = generation;
      _atBottom = true;
    }
    _rebuild();
  }

  void _onScroll() {
    final position = _scroll.position;
    _offset = position.pixels;
    _atBottom = position.pixels >= position.maxScrollExtent - 0.5;
    if (_atBottom) _hex.follow.reachedBottom();
    _scheduleSync();
  }

  bool _syncScheduled = false;

  /// 프레임이 끝난 뒤: 따라가는 중이면 맨 아래로 옮기고 상태를 알린다.
  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      if (_following) {
        if (position.pixels != position.maxScrollExtent) _scroll.jumpTo(position.maxScrollExtent);
      } else if (_restoreOffset) {
        _scroll.jumpTo(min(_offset, position.maxScrollExtent));
      }
      _restoreOffset = false;
      final end = _hex.firstRow + _hex.rowCount;
      if (_following) _heldEnd = end;
      _hex.follow.report(following: _following, newLines: max(0, end - _heldEnd));
    });
  }

  /// 오래된 줄이 버려졌으면 그만큼 보던 위치를 올려, 읽던 글이 밀리지 않게 한다.
  void _compensateTrim() {
    final first = _hex.firstRow;
    final dropped = first - _firstRow;
    _firstRow = first;
    if (dropped <= 0 || _following) return;
    final delta = dropped * _rowHeight;
    _offset = max(0, _offset - delta);
    if (_scroll.hasClients) {
      final position = _scroll.position;
      final by = min(delta, position.pixels);
      if (by > 0) position.correctBy(-by);
    }
  }

  // ───────────────────────── 선택 ─────────────────────────

  int _rowAt(double dy) => _hex.firstRow + ((dy + (_scroll.hasClients ? _scroll.offset : 0) - _padding) / _rowHeight).floor();

  void _onPointerDown(PointerDownEvent event, Size size) {
    _focus.requestFocus();
    if (_hex.rowCount == 0 || event.localPosition.dx > size.width - _scrollbarWidth) return;
    if (event.buttons == kSecondaryMouseButton) {
      _showMenu(event.position, _rowAt(event.localPosition.dy));
      return;
    }
    if (event.buttons != kPrimaryMouseButton) return;
    _dragging = true;
    _hex.follow.pause(); // 고르는 동안 줄이 움직이지 않게
    _hex.select(_rowAt(event.localPosition.dy), extend: HardwareKeyboard.instance.isShiftPressed);
  }

  void _onPointerMove(PointerMoveEvent event, Size size) {
    if (!_dragging || !_scroll.hasClients) return;
    final dy = event.localPosition.dy;
    // 위·아래 밖으로 끌면 한 줄씩 따라 스크롤한다.
    if (dy < 0 || dy > size.height) {
      final target = _scroll.offset + (dy < 0 ? -_rowHeight : _rowHeight);
      _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
    }
    _hex.select(_rowAt(dy.clamp(0, size.height)), extend: true);
  }

  Future<void> _showMenu(Offset position, int row) async {
    final l10n = AppLocalizations.of(context);
    final sel = _hex.selection;
    // 선택 밖의 줄을 오른쪽 클릭하면 그 줄을 고른다.
    if (sel != null && (row < sel.first || row > sel.last)) _hex.select(row);
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(position & Size.zero, Offset.zero & overlay.size),
      items: [
        PopupMenuItem(value: 'dump', child: Text(l10n.hexCopyDump)),
        PopupMenuItem(value: 'values', child: Text(l10n.hexCopyValues)),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'all', child: Text(l10n.hexSelectAll)),
      ],
    );
    if (!mounted || choice == null) return;
    if (choice == 'all') {
      _hex.follow.pause();
      _hex.selectAll();
    } else {
      await copyHex(context, _hex, valuesOnly: choice == 'values');
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final kb = HardwareKeyboard.instance;
    final command = defaultTargetPlatform == TargetPlatform.macOS ? kb.isMetaPressed : kb.isControlPressed;
    if (command && !kb.isShiftPressed && event.logicalKey == LogicalKeyboardKey.keyC) {
      if (_hex.selection == null) return KeyEventResult.ignored;
      copyHex(context, _hex, valuesOnly: false);
      return KeyEventResult.handled;
    }
    if (command && !kb.isShiftPressed && event.logicalKey == LogicalKeyboardKey.keyA) {
      _hex.follow.pause();
      _hex.selectAll();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && _hex.selection != null) {
      _hex.clearSelection();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SerialSession>();
    // 터미널 보기로 돌아가 있어도 IndexedStack이 이 위젯을 계속 데리고 있어서 session이 알릴 때마다 build가 불린다.
    // 안 보이는 동안은 아무것도 그리지 않는다 (스크롤 위치는 [_offset]에 남는다).
    if (session.viewMode != SerialViewMode.hex) {
      _compensateTrim();
      _restoreOffset = true;
      return const SizedBox.shrink();
    }

    final l10n = AppLocalizations.of(context);
    final base = context.watch<TerminalPrefs>().style.toTextStyle();
    final scheme = Theme.of(context).colorScheme;
    final style = base.copyWith(color: scheme.onSurface, fontSize: (base.fontSize ?? 14) * 0.85);
    // 터미널처럼 화면 글자 크기 배율은 받지 않는다.
    final measure = TextPainter(
      text: TextSpan(text: '0' * 80, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    _rowHeight = measure.height.ceilToDouble();
    final textWidth = measure.width;
    measure.dispose();
    _compensateTrim();

    final count = _hex.rowCount;
    final first = _hex.firstRow;
    final selection = _hex.selection;
    if (count > 0) _scheduleSync();

    return Container(
      color: scheme.surfaceContainerLowest,
      child: count == 0
          ? Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(_padding),
                child: Text(l10n.serialHexEmpty, style: TextStyle(color: scheme.onSurfaceVariant)),
              ),
            )
          : Focus(
              focusNode: _focus,
              onKeyEvent: _onKey,
              child: LayoutBuilder(
                builder: (context, box) {
                  final width = max(box.maxWidth, textWidth + _padding * 2 + _scrollbarWidth);
                  return Stack(
                    children: [
                      Positioned.fill(
                        child: Listener(
                          onPointerDown: (e) => _onPointerDown(e, box.biggest),
                          onPointerMove: (e) => _onPointerMove(e, box.biggest),
                          onPointerUp: (_) => _dragging = false,
                          onPointerCancel: (_) => _dragging = false,
                          // 세로 스크롤바는 가로 스크롤 바깥에 두어, 창이 좁아도 늘 오른쪽 끝에 보인다.
                          child: Scrollbar(
                            controller: _scroll,
                            notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
                            child: ScrollConfiguration(
                              behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: SizedBox(
                                  width: width,
                                  child: ListView.builder(
                                    key: const ValueKey('hex-rows'),
                                    controller: _scroll,
                                    padding: const EdgeInsets.all(_padding),
                                    itemExtent: _rowHeight,
                                    itemCount: count,
                                    itemBuilder: (context, i) {
                                      final row = first + i;
                                      final selected =
                                          selection != null && row >= selection.first && row <= selection.last;
                                      return ColoredBox(
                                        color: selected
                                            ? scheme.primary.withValues(alpha: 0.28)
                                            : Colors.transparent,
                                        child: Text(
                                          _hex.rowText(row),
                                          style: style,
                                          maxLines: 1,
                                          softWrap: false,
                                          textScaler: TextScaler.noScaling,
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        right: _scrollbarWidth + AppSpacing.sm,
                        bottom: AppSpacing.sm,
                        child: JumpToBottomButton(follow: _hex.follow),
                      ),
                    ],
                  );
                },
              ),
            ),
    );
  }
}
