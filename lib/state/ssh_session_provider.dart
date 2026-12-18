import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../services/restore_history.dart';
import '../services/diag_log.dart';
import '../models/file_item.dart';
import '../models/ssh_profile.dart';
import '../models/transfer.dart';
import '../services/drag_staging.dart';
import '../services/profile_store.dart';
import '../services/remote_text_file.dart';
import 'remote_editor_controller.dart';
import '../services/sftp_upload_worker.dart';
import '../services/shell_commands.dart';
import '../services/ssh_connection.dart';
import 'restore_check.dart';
import 'terminal_session.dart';

export 'terminal_session.dart' show SessionStatus;

enum SessionError { hostKeyMismatch, closed, other }

/// 탭 하나 = SSH 연결 하나. 같은 연결 위에서 셸(터미널)과 SFTP(탐색기)를 함께 쓴다.
///
/// 터미널의 현재 경로와 탐색기 경로는 **자동으로 맞추지 않는다.** 사용자가 메뉴로
/// 요청할 때만 [moveTerminalTo] / [syncExplorerToTerminal]이 한쪽을 다른 쪽에 맞춘다.
class SshSessionProvider extends TerminalSession {
  SshSessionProvider(this.store, {super.scrollback, this.showAllOptions = false});

  /// 연결 화면에 시리얼·로컬 셸 선택도 함께 보일지. 처음 여는 탭만 true이고, 새 탭 메뉴에서 SSH를 고른 탭은 SSH 폼만 보인다.
  final bool showAllOptions;

  final ProfileStore store;

  SshConnection? _conn;
  StreamSubscription<Uint8List>? _stdoutSub;
  StreamSubscription<Uint8List>? _stderrSub;

  SessionError? _error;
  String? _errorDetail;
  SshProfile? _profile;

  /// 업로드 워커가 두 번째 연결을 열 때 쓰려고 연결이 살아 있는 동안만 메모리에 들고 있다 (저장하지 않는다).
  String? _password;
  String? _keyPassphrase;
  final Set<Isolate> _uploadWorkers = {};

  // SFTP 탐색기 상태
  String _remotePath = '/';
  List<FileItem> _entries = const [];
  bool _sftpLoading = false;
  String? _sftpError;
  final List<Transfer> _transfers = [];

  /// 오른쪽에 도킹되는 원격 편집기 (SFTP로 파일을 읽고 쓴다 — 서버에 아무것도 설치하지 않는다). 연결이 끊겨도 열린 파일은
  /// 남겨 두어서, 저장하지 못한 글을 잃지 않는다. 다른 서버에 접속할 때만 비운다 ([_connect]).
  @override
  late final RemoteEditorController editor = RemoteEditorController(() {
    if (debugRemoteFs != null) return debugRemoteFs;
    final sftp = _sftp;
    return sftp == null ? null : SftpRemoteFs(sftp);
  }, directory: () => _remotePath);

  /// 테스트에서 서버 없이 편집기를 쓰려고 끼워 넣는 가짜 서버 파일 계층.
  @visibleForTesting
  RemoteFs? debugRemoteFs;

  /// 테스트에서 서버 없이 탐색기 목록을 채운다.
  @visibleForTesting
  void debugSetListing(String path, List<FileItem> entries) {
    _remotePath = path;
    _entries = entries;
    notify();
  }

  String? _editorServer;

  /// 연결하지 않고 접속 정보만 채워 둔다 (지난번 탭을 다시 열 때). 접속 화면이 이 값으로 채워진다.
  void prefill(SshProfile profile) => _profile = profile;

  // ───────────────────────── 앱을 다시 켤 때 되살리기 ─────────────────────────

  /// 처음 연결되면 탐색기가 열 폴더 (지난번에 보던 곳). 없으면 홈(`.`).
  String? _restorePath;

  /// 아직 열지 못한 [_restorePath]. 저장할 때 지금 폴더 대신 적는다.
  String? get restorePath => _restorePath;

  /// 처음 연결되면 다시 열 서버 파일들과, 그 파일들이 있던 서버.
  ({List<RestoredDocument> docs, int current, bool visible})? _pendingEditor;
  String? _pendingServer;

  static String _serverOf(SshProfile p) => '${p.username}@${p.host}:${p.port}';

  /// 지난번 상태를 걸어 둔다. 경로 없는 새 파일은 지금 바로 열고, 서버 파일은 [profile]의 서버에 연결된 뒤에 연다
  /// (다른 서버에 연결하면 저장하지 않았던 글만 새 파일로 연다).
  Future<void> restoreLater({
    String? remotePath,
    ({List<RestoredDocument> docs, int current, bool visible})? editorState,
  }) async {
    _restorePath = remotePath;
    final state = editorState;
    if (state == null || _profile == null) return;
    final current = state.current >= 0 && state.current < state.docs.length ? state.docs[state.current] : null;
    final untitled = [for (final d in state.docs) if (d.path == null) d];
    // 새 파일이 없어도 부른다 — 편집기 칸을 접어 두었는지는 연결 전에도 되살린다.
    await editor.restoreDocuments(
      untitled,
      current: current == null ? -1 : untitled.indexOf(current),
      visible: state.visible,
    );
    final withPath = [for (final d in state.docs) if (d.path != null) d];
    if (withPath.isEmpty) return;
    _pendingEditor = (docs: withPath, current: state.current, visible: state.visible);
    _pendingServer = _serverOf(_profile!);
    editor.hold(withPath, visible: state.visible, current: withPath.contains(current) ? current : null);
  }

  Future<void> _applyPendingEditor(SshProfile profile) async {
    final pending = _pendingEditor;
    if (pending == null) return;
    _pendingEditor = null;
    if (_pendingServer == _serverOf(profile)) {
      await editor.restoreDocuments(pending.docs, visible: pending.visible);
      final problems = RestoreCheck.verifyDocuments(editor, pending.docs);
      problems.forEach(RestoreHistory.log);
      if (!problems.any((l) => l.startsWith('문제'))) {
        RestoreHistory.log('SSH 연결 뒤 서버 파일 ${pending.docs.length}개를 다시 엶: 정상');
      }
    } else {
      // 다른 서버: 그 서버의 파일을 열 수는 없으니 저장하지 않았던 글만 새 파일로 남긴다.
      editor.release(pending.docs);
      await editor.restoreDocuments([
        for (final d in pending.docs)
          if (d.modified && d.text != null)
            RestoredDocument(
              text: d.text,
              suggestedName: p.posix.basename(d.path!),
              encoding: d.encoding,
              eol: d.eol,
              bom: d.bom,
              order: d.order,
            ),
      ], visible: pending.visible);
    }
  }

  SessionError? get error => _error;
  String? get errorDetail => _errorDetail;
  SshProfile? get profile => _profile;
  String get remotePath => _remotePath;
  List<FileItem> get entries => _entries;
  bool get sftpLoading => _sftpLoading;
  String? get sftpError => _sftpError;
  List<Transfer> get transfers => _transfers;

  @override
  String get tabTitle => _profile?.label ?? '';

  @override
  String get statusLabel => _profile?.label ?? '';

  @override
  String get logName => _profile?.host ?? 'ssh';

  // ───────────────────────── 터미널 ─────────────────────────

  @override
  void writeInput(List<int> bytes) {
    if (!connected) return;
    try {
      _conn?.shell.stdin.add(Uint8List.fromList(bytes));
    } catch (e) {
      _fail(SessionError.other, e.toString());
    }
  }

  @override
  void onTerminalResize(int width, int height, int pixelWidth, int pixelHeight) =>
      _conn?.shell.resizeTerminal(width, height, pixelWidth, pixelHeight);

  // ───────────────────────── 연결 ─────────────────────────

  /// 연결과 그 뒤의 소켓 수명 전체를 가드 존에서 실행한다 — 네트워크가 끊길 때 소켓에서
  /// 나오는 비동기 오류가 처리되지 않은 채 앱 전체로 새지 않게 한다.
  Future<void> connect(SshProfile profile, {String? password, String? keyPassphrase}) {
    final done = Completer<void>();
    runZonedGuarded(() async {
      try {
        await _connect(profile, password: password, keyPassphrase: keyPassphrase);
      } finally {
        if (!done.isCompleted) done.complete();
      }
    }, _onZoneError);
    return done.future;
  }

  void _onZoneError(Object error, StackTrace stack) {
    if (disposed) return;
    if (connected) {
      _fail(SessionError.other, '$error'); // 연결 도중 끊김
    } else {
      debugPrint('ssh: ignored async error after the connection closed: $error');
    }
  }

  Future<void> _connect(SshProfile profile, {String? password, String? keyPassphrase}) async {
    if (status == SessionStatus.connecting || connected) return;
    _profile = profile;
    final server = '${profile.username}@${profile.host}:${profile.port}';
    if (_editorServer != null && _editorServer != server) editor.closeAll();
    _editorServer = server;
    _password = password;
    _keyPassphrase = keyPassphrase;
    setStatus(SessionStatus.connecting);
    _error = null;
    _errorDetail = null;
    notify();
    try {
      final conn = await SshConnection.open(
        profile: profile,
        store: store,
        cols: terminal.viewWidth,
        rows: terminal.viewHeight,
        password: password,
        keyPassphrase: keyPassphrase,
      );
      if (disposed) {
        unawaited(conn.close());
        return;
      }
      _conn = conn;
      _stdoutSub = conn.shell.stdout.listen(handleOutput, onError: (Object e) => _fail(SessionError.other, '$e'));
      _stderrSub = conn.shell.stderr.listen(handleOutput);
      unawaited(conn.shell.done.then((_) => _onShellClosed(conn), onError: (Object _) => _onShellClosed(conn)));
      setStatus(SessionStatus.connected);
      notify();
      final restorePath = _restorePath;
      await loadDir(restorePath ?? '.');
      if (restorePath != null && _sftpError != null) await loadDir('.'); // 그 폴더가 없어졌으면 홈
      _restorePath = null;
      await _applyPendingEditor(profile);
    } on HostKeyMismatchException {
      _fail(SessionError.hostKeyMismatch, profile.host);
    } catch (e) {
      _fail(SessionError.other, e.toString());
    }
  }

  void _onShellClosed(SshConnection conn) {
    if (_conn != conn || status != SessionStatus.connected) return;
    _fail(SessionError.closed, null);
  }

  void _fail(SessionError kind, String? detail) {
    _teardown();
    setStatus(SessionStatus.error);
    _error = kind;
    _errorDetail = detail;
    notify();
  }

  void _teardown() {
    final conn = _conn;
    _conn = null;
    _stdoutSub?.cancel();
    _stderrSub?.cancel();
    _stdoutSub = _stderrSub = null;
    _password = _keyPassphrase = null;
    for (final w in _uploadWorkers) {
      w.kill(priority: Isolate.immediate);
    }
    _uploadWorkers.clear();
    if (conn != null) unawaited(conn.close());
    if (isLogging) unawaited(stopLogging());
    cancelPendingCwd();
  }

  @override
  Future<void> disconnect() async {
    _teardown();
    setStatus(SessionStatus.idle);
    _entries = const [];
    notify();
  }

  // ───────────────────────── 경로 이동 (메뉴로만) ─────────────────────────

  /// "터미널을 이 폴더로 이동": 셸에 `cd`를 입력한다. 앞의 공백은 히스토리에 남지 않게 한다.
  void moveTerminalTo(String path) => typeCommand(' cd -- ${ShellCommands.posixQuote(path)}\r');

  /// "탐색기를 터미널 경로로 이동": 셸에 OSC 7로 현재 경로를 출력시키는 명령을 입력하고,
  /// 돌아온 경로로 탐색기를 옮긴다. 성공하면 true.
  Future<bool> syncExplorerToTerminal() async {
    final path = await requestTerminalCwd(ShellCommands.posixCwdProbe);
    if (path == null) return false;
    await loadDir(path);
    return _sftpError == null;
  }

  // ───────────────────────── SFTP ─────────────────────────

  String _join(String dir, String name) => p.posix.join(dir, name);

  SftpClient? get _sftp => _conn?.sftp;

  Future<void> loadDir(String path) async {
    final sftp = _sftp;
    if (sftp == null) return;
    final done = DiagLog.begin('sftp.loadDir');
    _sftpLoading = true;
    notify();
    try {
      final abs = await sftp.absolute(path);
      _entries = await _list(sftp, abs);
      _remotePath = abs;
      _sftpError = null;
    } catch (e) {
      _sftpError = e.toString();
    } finally {
      _sftpLoading = false;
      notify();
      done();
    }
  }

  Future<List<FileItem>> _list(SftpClient sftp, String abs) async {
    final names = await sftp.listdir(abs);
    final entries = await Future.wait([
      for (final n in names)
        if (n.filename != '.' && n.filename != '..') _toEntry(sftp, abs, n),
    ]);
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  Future<FileItem> _toEntry(SftpClient sftp, String dir, SftpName n) async {
    var isDir = n.attr.isDirectory;
    final isLink = n.attr.isSymbolicLink;
    if (isLink) {
      // 심볼릭 링크는 가리키는 대상이 폴더인지 확인해서, 폴더면 들어갈 수 있게 한다.
      try {
        isDir = (await sftp.stat(_join(dir, n.filename))).isDirectory;
      } catch (_) {}
    }
    final mtime = n.attr.modifyTime;
    return FileItem(
      name: n.filename,
      isDirectory: isDir,
      isLink: isLink,
      size: n.attr.size,
      modified: mtime == null ? null : DateTime.fromMillisecondsSinceEpoch(mtime * 1000),
    );
  }

  Future<void> refresh() => loadDir(_remotePath);
  Future<void> goUp() => loadDir(p.posix.dirname(_remotePath));
  Future<void> openEntry(FileItem e) => loadDir(_join(_remotePath, e.name));
  String pathOf(FileItem e) => _join(_remotePath, e.name);

  Future<void> makeDirectory(String name) async {
    await _sftp?.mkdir(_join(_remotePath, name));
    await refresh();
  }

  Future<void> rename(FileItem e, String newName) async {
    await _sftp?.rename(_join(_remotePath, e.name), _join(_remotePath, newName));
    await refresh();
  }

  /// [items](서버의 [fromDir] 안 항목) 중 [destDir]로 옮기거나 복사할 수 있는 것. 이미 [destDir] 안에 있는 것, 자기
  /// 자신, 자기 안쪽 폴더로 가는 것은 뺀다.
  static List<FileItem> transferable(String fromDir, List<FileItem> items, String destDir) => [
    for (final e in items)
      if (!p.posix.equals(fromDir, destDir) &&
          !p.posix.equals(p.posix.join(fromDir, e.name), destDir) &&
          !p.posix.isWithin(p.posix.join(fromDir, e.name), destDir))
        e,
  ];

  /// [items](서버의 [fromDir] 안 항목)를 서버의 [destDir]로 옮긴다 (SFTP 이름 바꾸기라 서버 안에서 바로 끝난다).
  /// [destDir]에 같은 이름이 이미 있는 것은 덮어쓰지 않고 건너뛴다. 옮긴 이름과 건너뛴 이름을 돌려준다.
  Future<({List<String> moved, List<String> skipped})> moveInto(
    String fromDir,
    List<FileItem> items,
    String destDir,
  ) async {
    final sftp = _sftp;
    final moved = <String>[];
    final skipped = <String>[];
    if (sftp == null) return (moved: moved, skipped: skipped);
    final existing = {for (final n in await sftp.listdir(destDir)) n.filename};
    for (final e in transferable(fromDir, items, destDir)) {
      if (existing.contains(e.name)) {
        skipped.add(e.name);
        continue;
      }
      await sftp.rename(_join(fromDir, e.name), _join(destDir, e.name));
      moved.add(e.name);
    }
    await refresh();
    return (moved: moved, skipped: skipped);
  }

  /// 서버 안에서 [items]를 [destDir]로 복사하는 셸 명령. SFTP에는 복사가 없어서, 앱이 실행하지 않고 사용자가 터미널이나
  /// 입력 칸에 붙여 넣어 실행하게 한다.
  static String copyCommand(String fromDir, List<FileItem> items, String destDir) {
    final sources = [for (final e in items) ShellCommands.posixQuote(p.posix.join(fromDir, e.name))];
    final dest = destDir.endsWith('/') ? destDir : '$destDir/';
    return 'cp -a -- ${sources.join(' ')} ${ShellCommands.posixQuote(dest)}';
  }

  Future<void> delete(FileItem e) async {
    final sftp = _sftp;
    if (sftp == null) return;
    await _deleteRecursive(sftp, _join(_remotePath, e.name), e.isDirectory);
    await refresh();
  }

  Future<void> _deleteRecursive(SftpClient sftp, String path, bool isDir) async {
    if (!isDir) {
      await sftp.remove(path);
      return;
    }
    for (final n in await sftp.listdir(path)) {
      if (n.filename == '.' || n.filename == '..') continue;
      await _deleteRecursive(sftp, _join(path, n.filename), n.attr.isDirectory);
    }
    await sftp.rmdir(path);
  }

  // ───────────────────────── 전송 (드래그 앤 드롭 / 메뉴) ─────────────────────────

  /// 현재 폴더에 이미 있는 이름 중 [localPaths]와 겹치는 것.
  List<String> uploadConflicts(List<String> localPaths) {
    final existing = {for (final e in _entries) e.name};
    return [
      for (final path in localPaths)
        if (existing.contains(p.basename(path))) p.basename(path),
    ];
  }

  /// [localPaths](파일/폴더)를 원격 폴더 [to](기본: 지금 폴더)로 올린다. 같은 이름은 덮어쓴다 —
  /// 호출하는 쪽이 [uploadConflicts]로 먼저 확인받는다. 올리는 데 성공한 최상위 이름을 돌려준다.
  Future<List<String>> upload(List<String> localPaths, {String? to}) async {
    final sftp = _sftp;
    if (sftp == null) return const [];
    final target = to ?? _remotePath;
    final transfers = [for (final path in localPaths) Transfer(p.basename(path), TransferDirection.upload)];
    for (final t in transfers.reversed) {
      t.onCancel = () {}; // 멈추는 방법은 올리는 쪽이 바꿔 단다
      _transfers.insert(0, t);
    }
    notify();
    // 암호화가 메인 isolate를 붙잡아 앱이 느려지지 않게 별도 isolate의 별도 연결로 올린다.
    // 그 연결을 못 열면(일회용 인증 등) 지금 연결로 직접 올린다.
    final done =
        await _runInWorker([for (final path in localPaths) (path, _join(target, p.basename(path)))], transfers) ??
        await _uploadHere(sftp, localPaths, transfers, target);
    if (_remotePath == target) await refresh();
    return done;
  }

  /// 별도 isolate에서 올리거나(기본, [items]는 (로컬, 원격)) 내려받는다([download]면 (원격, 로컬)).
  /// 워커가 서버에 붙지 못했으면 아무것도 하지 않은 채 null. 성공한 항목의 이름을 돌려준다.
  Future<List<String>?> _runInWorker(
    List<(String, String)> items,
    List<Transfer> transfers, {
    bool download = false,
  }) async {
    final profile = _profile;
    if (profile == null || (profile.keyPath == null && _password == null)) return null;
    final hostKey = store.knownHostKey(profile.host, profile.port);
    if (hostKey == null) return null;

    final events = ReceivePort();
    final result = Completer<List<String>?>();
    final succeeded = <String>[];
    SendPort? commands;

    void finishWith(List<String>? value) {
      if (result.isCompleted) return;
      for (final t in transfers) {
        if (value != null && t.status == TransferStatus.running) t.finish('transfer stopped');
      }
      result.complete(value);
    }

    events.listen((Object? m) {
      if (m == null) return finishWith(commands != null ? succeeded : null); // 워커가 갑자기 끝났다
      final [kind as String, index as int, value] = m as List;
      switch (kind) {
        case UploadEvent.connectFailed:
          finishWith(null);
        case UploadEvent.ready:
          final port = commands = value as SendPort;
          for (var i = 0; i < transfers.length; i++) {
            if (transfers[i].cancelRequested) port.send(i);
          }
        case UploadEvent.total:
          transfers[index].update(addTotal: value as int);
        case UploadEvent.done:
          transfers[index].update(setDone: value as int);
        case UploadEvent.itemOk:
          transfers[index].finish();
          succeeded.add(transfers[index].name);
        case UploadEvent.itemCancelled:
          transfers[index].finishCancelled();
        case UploadEvent.itemFailed:
          transfers[index].finish(value);
        case UploadEvent.finished:
          finishWith(succeeded);
      }
    });

    for (var i = 0; i < transfers.length; i++) {
      final index = i;
      transfers[i].onCancel = () => commands?.send(index);
    }

    Isolate? worker;
    try {
      worker = await Isolate.spawn(
        sftpUploadMain,
        UploadRequest(
          host: profile.host,
          port: profile.port,
          username: profile.username,
          keyPath: profile.keyPath,
          password: _password,
          keyPassphrase: _keyPassphrase,
          hostKey: hostKey,
          items: items,
          events: events.sendPort,
          download: download,
        ),
        onExit: events.sendPort,
      );
      _uploadWorkers.add(worker);
      return await result.future;
    } catch (_) {
      return null;
    } finally {
      if (worker != null) {
        _uploadWorkers.remove(worker);
        worker.kill();
      }
      events.close();
    }
  }

  /// 지금 연결로 직접 올린다 (메인 isolate를 쓴다).
  Future<List<String>> _uploadHere(
    SftpClient sftp,
    List<String> localPaths,
    List<Transfer> transfers,
    String target,
  ) async {
    final done = <String>[];
    for (var i = 0; i < localPaths.length; i++) {
      final path = localPaths[i];
      final t = transfers[i];
      final cancel = UploadCancel();
      t.onCancel = cancel.cancel;
      if (t.cancelRequested) cancel.cancel();
      var latest = 0;
      final throttle = ProgressThrottle(() => t.update(setDone: latest));
      try {
        await uploadPath(
          sftp,
          path,
          _join(target, p.basename(path)),
          cancel: cancel,
          onTotal: (n) => t.update(addTotal: n),
          onProgress: (n) {
            latest = n;
            throttle.poke();
          },
        );
        t.update(setDone: latest);
        t.finish();
        done.add(p.basename(path));
      } on UploadCancelled {
        t.finishCancelled();
      } catch (e) {
        t.finish(e);
      }
    }
    return done;
  }

  /// [dir]에 이미 있는 이름 중 [localPaths]와 겹치는 것. 지금 보는 폴더가 아니면 서버에 물어본다.
  Future<List<String>> uploadConflictsIn(String dir, List<String> localPaths) async {
    if (dir == _remotePath) return uploadConflicts(localPaths);
    final sftp = _sftp;
    if (sftp == null) return const [];
    try {
      final existing = {for (final n in await sftp.listdir(dir)) n.filename};
      return [
        for (final path in localPaths)
          if (existing.contains(p.basename(path))) p.basename(path),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  bool get dropUploads => true;

  /// 터미널에 끌어놓은 파일: 터미널의 현재 폴더(셸이 알려 준 값)에 올리고, 올라간 파일의 서버 경로를 프롬프트에 입력한다.
  /// 현재 폴더를 모르면 탐색기가 보는 폴더에 올린다 (셸에 명령을 몰래 입력해서 알아내지 않는다 — 편집기 같은
  /// 프로그램이 떠 있을 수 있다).
  @override
  Future<TerminalDropResult> dropFiles(
    List<String> localPaths,
    Future<bool> Function(List<String> names) confirmOverwrite,
  ) async {
    if (!connected || localPaths.isEmpty) return const TerminalDropResult();
    final cwd = autoReportedCwd;
    final dir = cwd ?? _remotePath;
    if (!await confirmOverwrite(await uploadConflictsIn(dir, localPaths))) return const TerminalDropResult();
    final names = await upload(localPaths, to: dir);
    typePaths([for (final n in names) _join(dir, n)]);
    return TerminalDropResult(fallbackDir: cwd == null ? dir : null);
  }

  /// [items]와 같은 이름이 [localDir]에 이미 있는지 확인한다.
  List<String> downloadConflicts(List<FileItem> items, String localDir) => [
    for (final e in items)
      if (FileSystemEntity.typeSync(p.join(localDir, e.name)) != FileSystemEntityType.notFound) e.name,
  ];

  /// [items]를 [localDir] 아래로 내려받는다. 같은 이름은 덮어쓴다. [from]은 원격 폴더(기본: 지금 폴더).
  Future<void> download(List<FileItem> items, String localDir, {String? from}) async {
    final dir = from ?? _remotePath;
    await _download([for (final e in items) (e, _join(dir, e.name), p.join(localDir, e.name))]);
  }

  /// [e] 하나를 [localPath](전체 경로)로 내려받는다 — 저장 대화상자와 드래그 앤 드롭(macOS 파일 프로미스)용.
  /// 성공하면 true, 실패하면 전송 목록에 오류를 남기고 false.
  Future<bool> downloadEntryTo(FileItem e, String localPath, {String? from}) async {
    final ok = await _download([(e, _join(from ?? _remotePath, e.name), localPath)]);
    return ok.isNotEmpty;
  }

  /// 끌어내기(드래그 아웃)용: macOS 밖에서는 파일 프로미스가 없으므로, 먼저 임시 폴더에 로컬 사본을
  /// 받아 그 경로를 돌려준다. 하나라도 실패하면 예외를 던진다.
  Future<List<String>> stageForDrag(List<FileItem> items, {String? from}) async {
    final dir = await DragStaging.newDir();
    final dirPath = from ?? _remotePath;
    final paths = [for (final e in items) p.join(dir.path, e.name)];
    final ok = await _download([
      for (var i = 0; i < items.length; i++) (items[i], _join(dirPath, items[i].name), paths[i]),
    ]);
    if (ok.length != items.length) {
      throw FileSystemException('download failed', items.firstWhere((e) => !ok.contains(e.name)).name);
    }
    return paths;
  }

  /// (항목, 원격 경로, 로컬 경로)들을 내려받고 성공한 항목의 이름을 돌려준다.
  /// 업로드처럼 별도 isolate의 별도 연결에서 받아 앱이 느려지지 않게 하고, 전송 줄의 X로 취소할 수 있다.
  /// 그 연결을 못 열면(일회용 인증 등) 지금 연결로 메인 isolate에서 받는다 (취소할 수 없다).
  Future<List<String>> _download(List<(FileItem, String, String)> jobs) async {
    final sftp = _sftp;
    if (sftp == null || jobs.isEmpty) return const [];
    final transfers = [for (final (e, _, _) in jobs) Transfer(e.name, TransferDirection.download)];
    for (final t in transfers.reversed) {
      t.onCancel = () {}; // 멈추는 방법은 워커 쪽이 바꿔 단다
      _transfers.insert(0, t);
    }
    notify();
    final viaWorker = await _runInWorker([for (final (_, r, l) in jobs) (r, l)], transfers, download: true);
    if (viaWorker != null) return viaWorker;
    final done = <String>[];
    for (var i = 0; i < jobs.length; i++) {
      final (e, remote, local) = jobs[i];
      transfers[i].onCancel = null;
      try {
        await _downloadPath(sftp, remote, local, e.isDirectory, transfers[i], size: e.size);
        transfers[i].finish();
        done.add(e.name);
      } catch (err) {
        transfers[i].finish(err);
      }
    }
    return done;
  }

  Future<void> _downloadPath(SftpClient sftp, String remote, String local, bool isDir, Transfer t, {int? size}) async {
    if (isDir) {
      await Directory(local).create(recursive: true);
      for (final n in await sftp.listdir(remote)) {
        if (n.filename == '.' || n.filename == '..') continue;
        await _downloadPath(
          sftp,
          _join(remote, n.filename),
          p.join(local, n.filename),
          n.attr.isDirectory,
          t,
          size: n.attr.size,
        );
      }
      return;
    }
    t.update(addTotal: size ?? 0);
    final base = t.done;
    final out = File(local).openWrite();
    try {
      await sftp.download(remote, out, onProgress: (n) => t.update(setDone: base + n));
    } finally {
      await out.close();
    }
  }

  void clearFinishedTransfers() {
    _transfers.removeWhere((t) => t.status != TransferStatus.running);
    notify();
  }

  // ───────────────────────── 종료 ─────────────────────────

  @override
  void dispose() {
    _teardown();
    editor.dispose();
    super.dispose();
  }
}
