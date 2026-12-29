import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart' show SSHKeyPair;
import 'package:flutter/foundation.dart';

import '../models/local_shell.dart';
import '../models/ssh_profile.dart';
import '../services/diag_log.dart';
import '../services/draft_store.dart';
import '../services/local_shell_finder.dart';
import '../services/profile_store.dart';
import '../services/restore_history.dart';
import '../services/tab_store.dart';
import '../services/pty_backend.dart';
import '../settings/refresh_prefs.dart';
import '../settings/restore_prefs.dart';
import '../services/serial_service.dart';
import 'local_shell_session.dart';
import 'restore_check.dart';
import 'serial_session.dart';
import 'ssh_session_provider.dart';
import 'tab_state.dart';
import 'terminal_session.dart';

/// 지난번 작업을 되살리는 중의 진행 상황 (화면의 안내 막에 보인다).
class RestoreProgress {
  const RestoreProgress(this.current, this.total, this.tab);

  /// 지금 되살리는 탭의 순번(1부터). 아직 시작 전이면 0.
  final int current;
  final int total;

  /// 지금 되살리는 탭. 시작 전이면 null.
  final SavedTab? tab;
}

/// 열려 있는 탭(세션) 목록과 선택된 탭. 탭은 SSH(터미널 + SFTP) 또는 로컬 셸(터미널 + 이 PC의 폴더)이다.
class SessionsController extends ChangeNotifier {
  /// [scrollback]은 새 탭을 만들 때마다 불러 스크롤백 줄 수를 얻는다 (설정이 바뀌어도 새 탭부터 적용).
  /// [shellFinder]와 [ptyFactory]는 테스트에서 가짜로 바꿔 끼운다.
  ///
  /// [tabStore]와 [restorePrefs]를 주면 열어 둔 탭을 기억하고 [restoreTabs]로 다시 연다. 없으면 기억하지 않는다.
  SessionsController(
    this.store, {
    this.scrollback,
    this.refreshPrefs,
    this.shellFinder,
    this.ptyFactory,
    this.serialFactory,
    this.tabStore,
    this.restorePrefs,
    this.draftStore,
    this.serialPorts,
  }) {
    refreshPrefs?.addListener(_syncActive);
    restorePrefs?.addListener(_onRestorePrefs);
    add(showAllOptions: true);
  }

  final ProfileStore store;
  final int Function()? scrollback;

  /// 탐색기 자동 새로 고침 설정. 없으면 로컬만 켠다.
  final RefreshPrefs? refreshPrefs;
  final LocalShellFinder? shellFinder;
  final PtyFactory? ptyFactory;

  /// 테스트에서 가짜 시리얼 서비스를 끼운다.
  final SerialService Function()? serialFactory;

  /// 열어 둔 탭을 저장하는 곳과 그 설정. 둘 다 있어야 기억한다.
  final TabStore? tabStore;
  final RestorePrefs? restorePrefs;

  /// 앱을 끝낼 때 탭 안의 글(LineSender, 편집기, 터미널 화면)을 적어 두는 곳. 없으면 탭 목록만 기억한다.
  final DraftStore? draftStore;

  /// 지금 있는 시리얼 포트 (되살릴 때 장치가 꽂혀 있으면 바로 연다). 없으면 [SerialService.availablePorts].
  final List<String> Function()? serialPorts;

  /// 되살리기 전에 사용자에게 묻는다 ([RestoreMode.ask]). true면 되살린다. 없으면 묻지 않고 되살린다 (테스트).
  Future<bool> Function(SavedTabs saved)? askRestore;

  /// 되살리는 동안 화면이 진행 상황을 그릴 틈을 준다 (탭마다 부른다). 셸을 띄우는 일은 화면을 잠깐 멈추게 해서, 한 번에
  /// 몰아 하면 앱이 멈춘 것처럼 보인다. 없으면 기다리지 않는다 (테스트).
  Future<void> Function()? yieldToUi;

  /// 진행 표시를 적어도 이만큼 보여 준다 — 탭이 하나뿐이라 금방 끝나면 화면이 깜박인 것처럼 보여서. 기본은 0 (테스트),
  /// 앱에서는 2초.
  Duration minimumProgressTime = Duration.zero;

  /// 되살리는 중이면 진행 상황, 아니면 null.
  RestoreProgress? get restoreProgress => _restoreProgress;
  RestoreProgress? _restoreProgress;

  /// 실행 중에도 이 간격으로 탭 안의 상태까지 저장한다 (전원이 꺼지거나 앱이 죽어도 남게). 0이면 하지 않는다 (테스트).
  Duration autoSaveInterval = Duration.zero;
  Timer? _autoSaveTimer;

  /// OS가 종료를 알려 와 마지막으로 저장했다 — 셸·연결이 차례로 죽는 상태로 덮지 않게 저장을 멈춘다.
  bool _sessionEnding = false;

  bool _exiting = false;
  bool _closed = false;
  final List<TerminalSession> sessions = [];
  int _selected = 0;
  List<LocalShell> _shells = const [];

  int get selected => _selected;
  TerminalSession? get current => sessions.isEmpty ? null : sessions[_selected];

  /// 이 컴퓨터에서 탭으로 열 수 있는 로컬 셸. [loadShells]가 끝나기 전에는 비어 있다. 첫 번째가 기본 셸.
  List<LocalShell> get shells => _shells;

  /// 설치된 셸을 찾는다 (Windows에서는 WSL 배포판을 묻느라 잠깐 걸린다). 앱을 켤 때 한 번 부른다.
  Future<void> loadShells() async {
    try {
      _shells = await (shellFinder ?? LocalShellFinder()).find();
    } catch (e) {
      debugPrint('shell discovery failed: $e');
      _shells = const [];
    }
    notifyListeners();
  }

  /// SSH 탭을 연다 (접속 폼이 보인다). [showAllOptions]이면 시리얼·로컬 셸 선택도 함께 보인다 (처음 여는 탭).
  void add({bool showAllOptions = false}) =>
      _addSession(SshSessionProvider(store, scrollback: scrollback?.call() ?? 10000, showAllOptions: showAllOptions));

  /// 로컬 셸 탭을 열고 셸을 띄운다. [shell]을 안 주면 기본 셸. 쓸 수 있는 셸이 없으면 null.
  LocalShellSession? addLocal([LocalShell? shell]) {
    final chosen = shell ?? (_shells.isEmpty ? null : _shells.first);
    if (chosen == null) return null;
    final session = LocalShellSession(chosen, scrollback: scrollback?.call() ?? 10000, ptyFactory: ptyFactory);
    _addSession(session);
    unawaited(session.start());
    return session;
  }

  /// [directory]에서 시작하는 로컬 기본 셸 탭을 연다. 다른 앱이 `--cwd`로 부를 때 쓴다.
  /// 폴더가 없으면 셸의 기본 시작 폴더로 연다. 쓸 수 있는 셸이 없으면 null.
  LocalShellSession? addLocalAt(String directory) {
    if (_shells.isEmpty) return null;
    final session = LocalShellSession(
      _shells.first,
      scrollback: scrollback?.call() ?? 10000,
      ptyFactory: ptyFactory,
      startDirectory: Directory(directory).existsSync() ? directory : null,
    );
    _addSession(session);
    unawaited(session.start());
    return session;
  }

  /// [username]@[host]:[port]로 가는 SSH 탭을 연다. 다른 앱이 `--ssh`로 부를 때 쓴다.
  /// 주소록에 같은 서버가 있으면 그 접속을 쓰고, 저장한 비밀번호(또는 암호 없는 키)가 있으면 바로 연결한다.
  /// 아니면 서버가 채워진 접속 폼을 보여 준다. 처음 켠 빈 탭뿐이면 새 탭을 만들지 않고 그 자리를 쓴다.
  SshSessionProvider addSshTo({required String username, required String host, required int port}) {
    final saved = store.profiles().where(
      (p) => p.username == username && p.port == port && p.host.toLowerCase() == host.toLowerCase(),
    );
    final session = SshSessionProvider(store, scrollback: scrollback?.call() ?? 10000)
      ..prefill(
        saved.firstOrNull ??
            SshProfile(
              id: DateTime.now().microsecondsSinceEpoch.toString(),
              host: host,
              port: port,
              username: username,
            ),
      );
    final old = current;
    if (sessions.length == 1 && _untouched && old!.status != SessionStatus.connecting) {
      _replaceSelected(old, session);
    } else {
      _addSession(session);
    }
    if (saved.isNotEmpty) unawaited(_autoConnect(session));
    return session;
  }

  /// 지금 탭이 아직 연결하지 않은 빈 SSH 탭이면 그 자리에서 로컬 셸 탭으로 바꾼다 (빈 탭이 남지 않게).
  /// 연결 중이거나 이미 연결되어 있거나 다른 종류의 탭이면 새 탭으로 연다.
  LocalShellSession openLocalHere(LocalShell shell) {
    final old = current;
    final reusable = old is SshSessionProvider && !old.connected && old.status != SessionStatus.connecting;
    if (!reusable) return addLocal(shell)!;
    final session = LocalShellSession(shell, scrollback: scrollback?.call() ?? 10000, ptyFactory: ptyFactory);
    _replaceSelected(old, session);
    unawaited(session.start());
    return session;
  }

  SerialSession _newSerial() => SerialSession(scrollback: scrollback?.call() ?? 10000, service: serialFactory?.call());

  /// 시리얼 탭을 연다 (포트를 고르는 폼이 보인다).
  SerialSession addSerial() {
    final session = _newSerial();
    _addSession(session);
    unawaited(session.loadFolder(session.folderPath));
    return session;
  }

  /// 지금 탭이 아직 연결하지 않은 빈 SSH 탭이면 그 자리에서 시리얼 탭으로 바꾼다 ([openLocalHere]와 같다).
  SerialSession openSerialHere() {
    final old = current;
    final reusable = old is SshSessionProvider && !old.connected && old.status != SessionStatus.connecting;
    if (!reusable) return addSerial();
    final session = _newSerial();
    _replaceSelected(old, session);
    unawaited(session.loadFolder(session.folderPath));
    return session;
  }

  /// 선택된 탭 자리를 [session]으로 바꾸고 옛 탭 [old]를 정리한다.
  void _replaceSelected(TerminalSession old, TerminalSession session) {
    old.removeListener(_scheduleSave);
    session.addListener(_scheduleSave);
    sessions[_selected] = session;
    _syncActive();
    notifyListeners();
    // 위젯 트리가 옛 탭을 내려놓은 다음에 정리한다.
    Future<void>.microtask(old.dispose);
  }

  void _addSession(TerminalSession session) {
    session.addListener(_scheduleSave);
    sessions.add(session);
    _selected = sessions.length - 1;
    _syncActive();
    notifyListeners();
  }

  /// 선택된 탭만, 설정이 허용한 종류의 탭만 탐색기를 자동으로 새로 고치게 한다.
  void _syncActive() {
    for (var i = 0; i < sessions.length; i++) {
      final s = sessions[i];
      s.setAutoRefreshAllowed(s is SshSessionProvider ? refreshPrefs?.ssh ?? false : refreshPrefs?.local ?? true);
      s.setActive(i == _selected);
    }
  }

  void select(int index) {
    if (index < 0 || index >= sessions.length || index == _selected) return;
    _selected = index;
    _syncActive();
    notifyListeners();
  }

  /// [from] 자리의 탭을 [to] 자리로 옮긴다 ([to]는 옮긴 뒤의 위치). 선택된 탭은 그대로 유지된다.
  void move(int from, int to) {
    if (from < 0 || from >= sessions.length || to < 0 || to >= sessions.length || from == to) return;
    final keep = sessions[_selected];
    sessions.insert(to, sessions.removeAt(from));
    _selected = sessions.indexOf(keep);
    notifyListeners();
  }

  void closeAt(int index) {
    if (index < 0 || index >= sessions.length) return;
    final removed = sessions.removeAt(index);
    removed.removeListener(_scheduleSave);
    if (_selected > index || _selected >= sessions.length) {
      _selected = (_selected - 1).clamp(0, sessions.isEmpty ? 0 : sessions.length - 1);
    }
    _syncActive();
    notifyListeners();
    // 위젯 트리가 이 세션을 내려놓은 다음에 정리한다.
    Future<void>.microtask(removed.dispose);
  }

  void closeCurrent() => closeAt(_selected);

  /// 열어 둔 탭 목록과 탭 안의 글을 지금 저장한다 (관리자 권한으로 다시 시작하기 전에, 새 프로세스가 읽을 수 있게).
  Future<void> saveTabsNow() => _save(log: true);

  /// OS의 전원 종료·로그오프 알림. 앱은 곧 강제로 끝나므로 지금 저장하고 더 쓰지 않는다.
  Future<void> saveForSessionEnd() async {
    _sessionEnding = false;
    RestoreHistory.mark('sessionEndStarted');
    final saved = _save(log: true); // 파일은 첫 await 전에 다 써진다
    _sessionEnding = true;
    await saved;
    RestoreHistory.mark(_saveError == null ? 'sessionEnd' : 'sessionEndStarted');
  }

  /// 종료가 취소되었다 (다른 프로그램이 막은 경우 등).
  void sessionEndCancelled() {
    _sessionEnding = false;
    RestoreHistory.mark('running');
    RestoreHistory.log('전원 종료가 취소됨 — 계속 실행');
  }

  Future<void> prepareForExit() async {
    _exiting = true; // 되살리는 중에 끝내면 거기서 멈춘다 (저장해 둔 것은 그대로 남는다)
    _sessionEnding = false;
    _autoSaveTimer?.cancel();
    await _save(log: true); // 마지막 폴더와 탭 안의 글까지 저장한다
    RestoreHistory.mark('exit');
    // 정리하는 동안(셸 종료, 기록 닫기) 오는 알림이 상태 없는 평소 저장으로 방금 쓴 것을 덮지 않게 저장을 멈춘다.
    _persistReady = false;
    _saveTimer?.cancel();
    for (final s in sessions) {
      await s.prepareForExit();
    }
  }

  // ───────────────────────── 열어 둔 탭 기억·복원 ─────────────────────────

  Timer? _saveTimer;

  /// 복원이 끝나기 전에는 저장하지 않는다 (처음 만든 빈 탭이 지난번 기록을 덮어쓰지 않게).
  bool _persistReady = false;

  bool get _persisting => tabStore != null && restorePrefs != null && restorePrefs!.enabled;

  /// 지금 열려 있는 탭을 저장할 모양으로. 접속하지 않은 빈 SSH 탭은 뺀다. [files]를 주면 탭 안의 상태도 넣고
  /// 그 글을 [files]에 더한다 (앱을 끝낼 때).
  SavedTabs _snapshot({Map<String, String>? files, bool log = false}) {
    final tabs = <SavedTab>[];
    var selected = 0;
    for (var i = 0; i < sessions.length; i++) {
      final s = sessions[i];
      final state = files == null ? null : TabStateCodec.capture(s, 't${tabs.length}', files);
      if (log && state != null && s is SshSessionProvider) {
        DiagLog.log('exit.save ssh[${s.profile?.id}] connected=${s.connected} status=${s.status.name}');
      }
      final tab = switch (s) {
        final SshSessionProvider ssh when ssh.profile != null => SavedSshTab(
          ssh.profile!,
          title: ssh.customTitle,
          state: state,
        ),
        final LocalShellSession local => SavedLocalTab(
          local.shell.id,
          local.folderPath,
          title: local.customTitle,
          state: state,
        ),
        final SerialSession serial when (serial.activeSettings ?? serial.pendingSettings) != null => SavedSerialTab(
          (serial.activeSettings ?? serial.pendingSettings)!,
          serial.folderPath,
          title: serial.customTitle,
          state: state,
        ),
        _ => null,
      };
      if (tab == null) continue;
      if (i <= _selected) selected = tabs.length; // 선택된 탭(건너뛰었으면 그 앞의 가장 가까운 탭)
      tabs.add(tab);
    }
    return SavedTabs(tabs, selected.clamp(0, tabs.isEmpty ? 0 : tabs.length - 1));
  }

  void _scheduleSave() {
    if (!_persistReady || !_persisting) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), _save);
  }

  /// 탭 목록과 탭 안의 상태·글을 저장한다. [draftStore]가 있으면 상태까지 그 폴더에 적고, [tabStore](설정)에는
  /// 탭 목록만 둔다 — 설정 파일을 몇 초마다 다시 쓰면 도중에 전원이 꺼질 때 접속 목록까지 깨질 수 있어서.
  /// 파일 쓰기는 첫 await 전에 끝나므로 겹쳐 불러도 섞이지 않는다.
  Future<void> _save({bool log = false}) async {
    _saveTimer?.cancel();
    if (!_persistReady || !_persisting || _sessionEnding) return;
    try {
      final drafts = draftStore;
      final files = drafts == null ? null : <String, String>{};
      final snapshot = _snapshot(files: files, log: log);
      if (snapshot.tabs.isEmpty) {
        drafts?.clear(); // 기억할 탭이 없으면 남길 글도 없다
      } else {
        drafts?.save(snapshot.encode(), files!);
      }
      if (log && drafts != null) {
        RestoreHistory.log('저장함: 탭 ${snapshot.tabs.length}개');
        for (final (i, tab) in snapshot.tabs.indexed) {
          RestoreHistory.log('  탭 ${i + 1} ${RestoreCheck.describe(tab, drafts)}');
        }
      }
      await tabStore!.write(drafts == null ? snapshot : snapshot.withoutState());
      _saveError = null;
    } catch (e) {
      debugPrint('saving tabs failed: $e');
      // 같은 실패가 5초마다 쌓이지 않게 처음 한 번만 남긴다.
      if ('$e' != _saveError) RestoreHistory.log('문제: 저장 실패 — $e');
      _saveError = '$e';
    }
  }

  String? _saveError;

  void _onRestorePrefs() {
    if (tabStore == null || restorePrefs == null) return;
    if (restorePrefs!.enabled) {
      unawaited(_save());
    } else {
      _saveTimer?.cancel();
      unawaited(tabStore!.clear()); // 꺼 두는 동안 쌓인 옛 기록이 나중에 되살아나지 않게
      draftStore?.clear();
    }
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    _scheduleSave();
  }

  /// 지난번에 열어 둔 탭을 다시 연다. 앱을 켤 때 [loadShells] 뒤에 한 번 부른다.
  ///
  /// [RestoreMode.ask]이면 먼저 [askRestore]로 묻고, 되살리지 않기로 하면 저장해 둔 것을 지운다.
  ///
  /// 앱을 끝낼 때 적어 둔 상태가 있으면 터미널 화면, LineSender, 편집기 파일, 탐색기 위치까지 되살린다. 그때 연결되어 있던
  /// 탭은 다시 연결한다: SSH는 비밀번호를 저장해 두었거나 암호 없는 키일 때만(아니면 비밀번호를 넣는 다시 연결 폼),
  /// 시리얼은 그 포트가 지금 있을 때만. 지금은 없는 셸이나 폴더는 건너뛰거나 홈 폴더로 연다. 이미 사용자가 탭을 건드렸으면
  /// 하지 않는다.
  Future<void> restoreTabs() async {
    try {
      if (!_persisting) return;
      // 상태까지 든 파일이 먼저다. 없으면(예전 버전이 남긴 것, 읽을 수 없음) 설정의 목록.
      final session = draftStore?.readSession();
      final decoded = SavedTabs.decode(session);
      if (session != null && decoded == null) {
        RestoreHistory.log('문제: session.json을 읽을 수 없어 설정의 탭 목록만 사용');
      }
      final saved = decoded ?? tabStore!.read();
      if (saved == null || saved.tabs.isEmpty || !_untouched) {
        RestoreHistory.log('되살릴 탭 없음');
        return;
      }
      if (restorePrefs!.mode == RestoreMode.ask && askRestore != null && !await askRestore!(saved)) {
        RestoreHistory.log('사용자가 "새로 시작"을 선택 — 저장해 둔 탭 ${saved.tabs.length}개를 지움');
        draftStore?.clear();
        await tabStore!.clear();
        return;
      }
      // 묻는 동안 사용자가 탭을 건드렸으면 되살리지 않는다.
      if (!_untouched) return;
      await _restore(saved);
    } catch (e) {
      RestoreHistory.log('문제: 되살리는 중 오류 — $e');
      debugPrint('restoring tabs failed: $e');
    } finally {
      if (_restoreProgress != null) {
        _restoreProgress = null;
        if (!_closed) notifyListeners();
      }
      // 되살리는 중에 앱을 끝냈으면 저장하지 않는다 — 일부만 되살린 목록이 지난번 기록을 덮지 않게.
      if (!_exiting && !_closed) {
        _persistReady = true;
        unawaited(_save());
        if (autoSaveInterval > Duration.zero && draftStore != null) {
          _autoSaveTimer = Timer.periodic(autoSaveInterval, (_) => unawaited(_save()));
        }
      }
    }
  }

  bool get _restoreAborted => _exiting || _closed;

  Future<void> _breathe() async => await yieldToUi?.call();

  /// 되살리면서 뒤에서 열고 있는 이 PC의 파일들.
  final List<Future<void>> _opening = [];

  /// 탭을 하나씩 되살린다. 탭마다 진행 상황을 알리고 화면이 그릴 틈을 준다.
  Future<void> _restore(SavedTabs saved) async {
    final total = saved.tabs.length;
    final done = DiagLog.begin('restore.tabs');
    _restoreProgress = RestoreProgress(0, total, null);
    notifyListeners();
    await _breathe();
    // 진행 표시가 화면에 오른 뒤부터 센다.
    final shown = minimumProgressTime > Duration.zero ? Future<void>.delayed(minimumProgressTime) : null;

    final drafts = draftStore;
    if (drafts != null) {
      RestoreHistory.log('저장해 둔 탭 $total개를 되살림');
      for (final (i, tab) in saved.tabs.indexed) {
        RestoreHistory.log('  탭 ${i + 1} ${RestoreCheck.describe(tab, drafts)}');
      }
    }
    final pairs = <(int, SavedTab, TerminalSession)>[];
    var problems = 0;
    _opening.clear();

    final old = [...sessions];
    final restored = <TerminalSession>[];
    TerminalSession? selected;
    for (var i = 0; i < total; i++) {
      if (_restoreAborted) return;
      final tab = saved.tabs[i];
      _restoreProgress = RestoreProgress(i + 1, total, tab);
      notifyListeners();
      await _breathe();
      if (_restoreAborted) return;

      final session = _restoreOne(tab);
      if (session == null) {
        problems++;
        RestoreHistory.log('문제: 탭 ${i + 1}을(를) 열지 못함 (그 셸이 지금 없음)');
        continue;
      }
      pairs.add((i, tab, session));
      final state = tab.state;
      if (state != null) {
        session.markRestored();
        await _applyState(session, state);
      }
      if (_restoreAborted) {
        session.dispose();
        return;
      }
      // 첫 탭이 준비되면 처음의 빈 탭을 내린다.
      if (restored.isEmpty) {
        for (final s in old) {
          s.removeListener(_scheduleSave);
        }
        sessions.clear();
        Future<void>.microtask(() {
          for (final s in old) {
            s.dispose();
          }
        });
      }
      restored.add(session);
      if (i == saved.selected) selected = session;
      _addSession(session);
      await _breathe(); // 화면에 올려 터미널 크기가 정해진 뒤에 셸을 띄운다
      if (_restoreAborted) return;
      _resume(session, state);
    }
    if (restored.isNotEmpty) {
      _selected = sessions.indexOf(selected ?? restored.last).clamp(0, sessions.length - 1);
      _syncActive();
      notifyListeners();
    }
    done();
    // 뒤에서 여는 편집기 파일을 기다린 다음, 저장해 둔 것과 대조한다.
    await Future.wait(_opening).timeout(const Duration(seconds: 10), onTimeout: () => const []);
    if (_restoreAborted) return;
    if (drafts != null) {
      for (final (i, tab, session) in pairs) {
        try {
          for (final line in RestoreCheck.verify(tab, session, drafts)) {
            if (line.startsWith('문제')) problems++;
            RestoreHistory.log('  탭 ${i + 1} $line');
          }
        } catch (e) {
          problems++;
          RestoreHistory.log('문제: 탭 ${i + 1} 대조 실패 — $e');
        }
      }
      if (selected != null && !identical(current, selected)) {
        problems++;
        RestoreHistory.log('문제: 보던 탭이 선택되지 않음');
      }
      RestoreHistory.log(problems == 0 ? '결과: 정상 — 저장한 것이 모두 돌아옴' : '결과: 문제 $problems건');
    }
    if (shown != null) await shown;
  }

  /// 되살린 탭의 셸을 띄우거나, 그때 연결되어 있었으면 다시 연결한다. 연결은 기다리지 않는다 (탭 안에 진행이 보인다).
  void _resume(TerminalSession s, Map<String, Object?>? state) {
    if (s is LocalShellSession) unawaited(s.start());
    if (s is SerialSession) unawaited(s.loadFolder(s.folderPath));
    final wasConnected = TabStateCodec.wasConnected(state);
    if (s is SshSessionProvider) {
      DiagLog.log(
        'restore.ssh[${s.profile?.id}] state=${state == null ? 'none' : 'saved'} wasConnected=$wasConnected',
      );
    }
    if (!wasConnected) return;
    if (s is SshSessionProvider) unawaited(_autoConnect(s));
    if (s is SerialSession) _reopenSerial(s);
  }

  /// 처음 만든 빈 탭 그대로인가 (사용자가 아직 아무것도 하지 않았다).
  bool get _untouched => sessions.every((s) => s is SshSessionProvider && s.profile == null && !s.connected);

  TerminalSession? _restoreOne(SavedTab tab) => _openSaved(tab)?..setCustomTitle(tab.title);

  /// 터미널 화면, LineSender, 편집기, 탐색기 위치를 되살린다.
  Future<void> _applyState(TerminalSession session, Map<String, Object?> state) async {
    final drafts = draftStore;
    if (drafts == null) return;
    try {
      await TabStateCodec.applyBasics(session, state, drafts);
      final editorState = TabStateCodec.editorState(state, drafts);
      if (session is SshSessionProvider) {
        await session.restoreLater(remotePath: TabStateCodec.remotePath(state), editorState: editorState);
      } else if (editorState != null) {
        // 이 PC의 파일은 바로 연다 (탭이 화면에 올라간 뒤에 끝나도 된다).
        final opening = session.editor?.restoreDocuments(
          editorState.docs,
          current: editorState.current,
          visible: editorState.visible,
        );
        if (opening != null) _opening.add(opening);
      }
    } catch (e) {
      RestoreHistory.log('문제: 탭 상태를 적용하지 못함 — $e');
      debugPrint('restoring tab state failed: $e');
    }
  }

  /// 자동 재연결이 실패했을 때 다시 해 보기 전에 기다리는 시간 (앱을 켠 직후 네트워크·VPN이 아직 준비되지 않은 경우 등).
  /// 테스트에서 줄인다.
  @visibleForTesting
  static List<Duration> autoConnectRetryDelays = const [Duration(seconds: 3), Duration(seconds: 8)];

  /// 지난번에 연결되어 있던 SSH 탭을 다시 연결한다. 저장한 비밀번호가 있거나 암호 없는 키일 때만 — 아니면 다시 연결 폼에서
  /// 사용자가 비밀번호를 넣는다. 실패하면 몇 번 더 해 본다 (사용자가 그사이 직접 연결하거나 탭을 닫았으면 그만둔다).
  /// 무엇을 했는지는 진단 기록(DiagLog)에 남긴다.
  Future<void> _autoConnect(SshSessionProvider ssh) async {
    final profile = ssh.profile;
    if (profile == null) return;
    final name = 'restore.ssh[${profile.id}]';
    try {
      String? password;
      String? passphrase;
      final secret = await store.secretFor(profile.id);
      if (secret != null) {
        password = secret.password;
        passphrase = secret.passphrase;
      } else {
        final key = profile.keyPath;
        if (key == null) {
          DiagLog.log('$name skip: no saved password');
          RestoreHistory.log('참고: SSH 탭은 저장한 비밀번호가 없어 자동으로 다시 연결하지 않음');
          return;
        }
        if (SSHKeyPair.isEncryptedPem(await File(key).readAsString())) {
          DiagLog.log('$name skip: key needs a passphrase');
          return;
        }
      }
      for (var attempt = 0; ; attempt++) {
        if (ssh.disposed || ssh.connected || ssh.status == SessionStatus.connecting) return;
        // 사용자가 다른 서버로 바꿨으면 손대지 않는다.
        if (ssh.profile?.id != profile.id) return;
        DiagLog.log('$name connect (attempt ${attempt + 1}, ${secret != null ? 'saved password' : 'key'})');
        await ssh.connect(profile, password: password, keyPassphrase: passphrase);
        if (ssh.connected) {
          DiagLog.log('$name connected');
          RestoreHistory.log('SSH 자동 재연결 성공');
          return;
        }
        DiagLog.log('$name failed: ${ssh.error?.name} ${ssh.errorDetail ?? ''}');
        if (ssh.error == SessionError.hostKeyMismatch || attempt >= autoConnectRetryDelays.length) {
          RestoreHistory.log('참고: SSH 자동 재연결 실패 (${ssh.error?.name}) — 저장해 둔 편집 내용은 계속 보관');
          return;
        }
        await Future<void>.delayed(autoConnectRetryDelays[attempt]);
        if (ssh.status != SessionStatus.error) return; // 그사이 사용자가 직접 연결했다
      }
    } catch (e) {
      DiagLog.log('$name error: $e');
    }
  }

  /// 지난번에 열려 있던 시리얼 포트가 지금 있으면 다시 연다.
  void _reopenSerial(SerialSession serial) {
    final settings = serial.pendingSettings;
    if (settings == null) return;
    try {
      final ports = (serialPorts ?? SerialService.availablePorts)();
      if (ports.contains(settings.portName)) serial.connect(settings);
    } catch (e) {
      debugPrint('reopening ${settings.portName} failed: $e');
    }
  }

  TerminalSession? _openSaved(SavedTab tab) {
    final lines = scrollback?.call() ?? 10000;
    String? existing(String folder) => Directory(folder).existsSync() ? folder : null;
    switch (tab) {
      case SavedSshTab(:final profile):
        return SshSessionProvider(store, scrollback: lines)..prefill(profile);
      case SavedLocalTab(:final shellId, :final folder):
        final shell = _shells.where((s) => s.id == shellId).firstOrNull;
        if (shell == null) return null;
        return LocalShellSession(shell, scrollback: lines, ptyFactory: ptyFactory, startDirectory: existing(folder));
      case SavedSerialTab(:final settings, :final folder):
        return SerialSession(scrollback: lines, service: serialFactory?.call(), startDirectory: existing(folder))
          ..prefill(settings);
    }
  }

  @override
  void dispose() {
    _closed = true;
    _saveTimer?.cancel();
    _autoSaveTimer?.cancel();
    restorePrefs?.removeListener(_onRestorePrefs);
    for (final s in sessions) {
      s.removeListener(_scheduleSave);
    }
    refreshPrefs?.removeListener(_syncActive);
    for (final s in sessions) {
      s.dispose();
    }
    super.dispose();
  }
}
