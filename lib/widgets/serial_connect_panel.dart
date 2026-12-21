import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/phosphor_icons.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../l10n/app_localizations.dart';
import '../models/serial_settings.dart';
import '../services/serial_service.dart';
import '../state/serial_session.dart';
import '../state/terminal_session.dart';
import '../theme/app_theme.dart';

/// 연결되지 않은 시리얼 탭에 보이는 폼: 포트와 통신 설정(보드레이트, 데이터 비트, 패리티, 정지 비트, 흐름 제어).
/// 포트 목록은 폼이 처음 뜰 때와 이 탭으로 바뀔 때 한 번씩 읽고, 이 탭이 보이는 동안만([TerminalSession.isActive])
/// 30초마다 다시 읽어서 USB 장치를 꽂고 뽑는 것을 반영한다.
/// 한 번 읽는 데 Windows에서 약 0.15초(SetupAPI)라 천천히 읽는다. 바로 보려면 새로 고침 버튼을 누른다.
/// 가려진 탭의 폼도 트리에 남아 있으므로, 늘 읽으면 연결 안 한 시리얼 탭 하나가 하루 종일 CPU를 쓴다.
/// 목록은 다른 isolate에서 읽는다 ([SerialService.availablePortsInBackground]).
class SerialConnectPanel extends StatefulWidget {
  const SerialConnectPanel({super.key, this.portLister});

  /// 포트 목록을 읽는 함수. 테스트에서 바꿔 끼운다 (바로 돌려줘도 되고 Future여도 된다).
  final FutureOr<List<String>> Function()? portLister;

  /// 다시 읽는 간격.
  static const pollInterval = Duration(seconds: 30);

  @override
  State<SerialConnectPanel> createState() => _SerialConnectPanelState();
}

class _SerialConnectPanelState extends State<SerialConnectPanel> {
  static const _buttonHeight = 44.0;

  late final TextEditingController _baud;
  late final SerialSession _session;
  List<String> _ports = const [];
  Timer? _poll;
  bool _reading = false;
  bool _baudValid = true;

  FutureOr<List<String>> _list() => (widget.portLister ?? SerialService.availablePortsInBackground)();

  @override
  void initState() {
    super.initState();
    _session = context.read<SerialSession>();
    _baud = TextEditingController(text: '${_session.pendingBaud}');
    _session.addListener(_syncPolling);
    // 첫 목록: 바로 나오면(테스트) 그대로 쓰고, 아니면 다 읽은 뒤 채운다 (initState 안에서는 setState를 못 쓴다).
    final first = _list();
    if (first is List<String>) {
      _ports = first;
    } else {
      _reading = true;
      first.then(_apply, onError: (Object _) {}).whenComplete(() => _reading = false);
    }
    _syncPolling(readNow: false);
  }

  @override
  void dispose() {
    _session.removeListener(_syncPolling);
    _poll?.cancel();
    _baud.dispose();
    super.dispose();
  }

  /// 탭이 보이면 바로 한 번 읽고 되풀이하고, 가려지면 멈춘다.
  void _syncPolling({bool readNow = true}) {
    final active = _session.isActive;
    if (active && _poll == null) {
      _poll = Timer.periodic(SerialConnectPanel.pollInterval, (_) => _refresh());
      if (readNow) _refresh();
    } else if (!active && _poll != null) {
      _poll!.cancel();
      _poll = null;
    }
  }

  /// 목록을 다시 읽는다. 읽는 중이면 또 읽지 않는다. [force]는 새로 고침 버튼: 목록이 같아도 없는 포트 선택을 비운다.
  void _refresh({bool force = false}) {
    if (!mounted || _reading) return;
    final result = _list();
    if (result is List<String>) {
      _apply(result, force: force);
      return;
    }
    _reading = true;
    result
        .then((ports) => _apply(ports, force: force), onError: (Object _) {})
        .whenComplete(() => _reading = false);
  }

  void _apply(List<String> ports, {bool force = false}) {
    if (!mounted) return;
    final changed = !listEquals(ports, _ports);
    if (!changed && !force) return;
    if (changed) setState(() => _ports = ports);
    // 고른 포트가 뽑혔으면 선택을 비운다.
    if (_session.pendingPort != null && !ports.contains(_session.pendingPort)) _session.setPendingPort(null);
  }

  void _onBaudChanged(String text) {
    final value = int.tryParse(text.trim());
    final valid = value != null && value > 0;
    setState(() => _baudValid = valid);
    if (valid) context.read<SerialSession>().setPendingBaud(value);
  }

  void _pickBaud(int baud) {
    _baud.text = '$baud';
    _onBaudChanged(_baud.text);
  }

  void _connect() {
    if (!_baudValid) return;
    context.read<SerialSession>().connect();
  }

  String _errorText(AppLocalizations l10n, SerialServiceException e) => switch (e.kind) {
    SerialErrorKind.openFailed => l10n.serialErrorOpen(e.detail ?? ''),
    SerialErrorKind.io => l10n.serialErrorIo(e.detail ?? ''),
    SerialErrorKind.notOpen => l10n.serialErrorNotOpen,
    SerialErrorKind.deviceDisconnected => l10n.serialErrorDisconnected,
  };

  String _parityLabel(AppLocalizations l10n, SerialParity p) => switch (p) {
    SerialParity.none => l10n.serialParityNone,
    SerialParity.odd => l10n.serialParityOdd,
    SerialParity.even => l10n.serialParityEven,
    SerialParity.mark => l10n.serialParityMark,
    SerialParity.space => l10n.serialParitySpace,
  };

  String _flowLabel(AppLocalizations l10n, SerialFlow f) => switch (f) {
    SerialFlow.none => l10n.serialFlowNone,
    SerialFlow.rtsCts => l10n.serialFlowRtsCts,
    SerialFlow.xonXoff => l10n.serialFlowXonXoff,
    SerialFlow.dtrDsr => l10n.serialFlowDtrDsr,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final session = context.watch<SerialSession>();
    final scheme = Theme.of(context).colorScheme;
    final selected = _ports.contains(session.pendingPort) ? session.pendingPort : null;
    final error = session.error;
    final canConnect = selected != null && _baudValid;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(l10n.serialTitle, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: AppSpacing.lg),
              if (session.status == SessionStatus.error && error != null) ...[
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: scheme.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(AppRadius.button),
                  ),
                  child: SelectableText(_errorText(l10n, error), style: TextStyle(color: scheme.error)),
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      key: ValueKey(selected),
                      initialValue: selected,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: l10n.serialPort, hintText: l10n.serialPortHint),
                      items: [
                        for (final p in _ports)
                          DropdownMenuItem(
                            value: p,
                            // 포트 이름은 앞부분(/dev/)이 모두 같아서 좁은 폭에서는 구분되는 뒷부분이 안 보인다.
                            child: Tooltip(
                              message: p,
                              child: Text(SerialSession.shortPortName(p), overflow: TextOverflow.ellipsis),
                            ),
                          ),
                      ],
                      onChanged: session.setPendingPort,
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.serialPortRefresh,
                    icon: const PhosphorIcon(PhosphorIconsDuotone.arrowsClockwise),
                    onPressed: () => _refresh(force: true),
                  ),
                ],
              ),
              if (_ports.isEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  l10n.serialNoPorts,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _baud,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText: l10n.serialBaud,
                        errorText: _baudValid ? null : l10n.serialBaudInvalid,
                      ),
                      onChanged: _onBaudChanged,
                      onSubmitted: (_) => canConnect ? _connect() : null,
                    ),
                  ),
                  PopupMenuButton<int>(
                    tooltip: l10n.serialBaud,
                    icon: const PhosphorIcon(PhosphorIconsDuotone.gauge),
                    onSelected: _pickBaud,
                    itemBuilder: (context) => [
                      for (final b in SerialSettings.commonBaudRates) PopupMenuItem(value: b, child: Text('$b')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: session.pendingDataBits,
                      decoration: InputDecoration(labelText: l10n.serialDataBits),
                      items: [
                        for (final b in SerialSettings.dataBitsChoices) DropdownMenuItem(value: b, child: Text('$b')),
                      ],
                      onChanged: (v) => v == null ? null : session.setPendingDataBits(v),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: session.pendingStopBits,
                      decoration: InputDecoration(labelText: l10n.serialStopBits),
                      items: [
                        for (final b in SerialSettings.stopBitsChoices) DropdownMenuItem(value: b, child: Text('$b')),
                      ],
                      onChanged: (v) => v == null ? null : session.setPendingStopBits(v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<SerialParity>(
                initialValue: session.pendingParity,
                decoration: InputDecoration(labelText: l10n.serialParity),
                items: [
                  for (final p in SerialParity.values) DropdownMenuItem(value: p, child: Text(_parityLabel(l10n, p))),
                ],
                onChanged: (v) => v == null ? null : session.setPendingParity(v),
              ),
              const SizedBox(height: AppSpacing.md),
              DropdownButtonFormField<SerialFlow>(
                initialValue: session.pendingFlow,
                decoration: InputDecoration(labelText: l10n.serialFlow),
                items: [
                  for (final f in SerialFlow.values) DropdownMenuItem(value: f, child: Text(_flowLabel(l10n, f))),
                ],
                onChanged: (v) => v == null ? null : session.setPendingFlow(v),
              ),
              const SizedBox(height: AppSpacing.lg),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(_buttonHeight)),
                onPressed: canConnect ? _connect : null,
                child: Text(session.status == SessionStatus.error ? l10n.connectReconnect : l10n.connectAction),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
