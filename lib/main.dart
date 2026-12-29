// From jejezz/application-release-templates common/ @ conventions-v1.
//
// 새 앱의 시작점. 규약이 요구하는 연결을 한곳에 모았다:
//   창 크기(window_manager) · 추가 라이선스 · 설정 로드 · 라이트/다크 ·
//   언어 해석 · macOS 앱 메뉴 About · 앱 바 [테마 | 언어 | 정보] · 빈 상태.
// 기존 앱에는 통째로 덮어쓰지 말고 필요한 부분만 옮긴다.

import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'about/about_dialog.dart';
import 'about/app_menu_bar.dart';
import 'about/extra_licenses.dart';
import 'app_identity.dart';
import 'interop/app_registry.dart';
import 'l10n/app_localizations.dart';
import 'settings/app_settings.dart';
import 'screens/home_screen.dart';
import 'services/diag_log.dart';
import 'services/draft_store.dart';
import 'services/elevation.dart';
import 'services/profile_store.dart';
import 'services/restore_history.dart';
import 'services/session_end.dart';
import 'settings/refresh_prefs.dart';
import 'settings/restore_prefs.dart';
import 'settings/sender_prefs.dart';
import 'services/tab_store.dart';
import 'settings/terminal_prefs.dart';
import 'settings/ui_prefs.dart';
import 'state/sessions_controller.dart';
import 'window/title_bar_style.dart';
import 'window/window_placement.dart';
import 'theme/app_theme.dart';
import 'update/update_scope.dart';
import 'update/update_service.dart';
import 'widgets/large_content_guard.dart';
import 'widgets/restore_dialog.dart';

final bool _isDesktop = Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// 시작 구간별 시간 기록. DiagLog는 init 뒤에야 쓸 수 있어서 그 전 것은 모아 두었다가 init 뒤에 함께 남긴다.
/// `startup <구간> +ms`는 main() 진입부터의 경과 시간이다.
final Stopwatch _boot = Stopwatch();
final List<String> _pendingMarks = [];

void _mark(String step) {
  final line = 'startup $step +${_boot.elapsedMilliseconds}ms';
  if (DiagLog.enabled) {
    _pendingMarks.forEach(DiagLog.log);
    _pendingMarks.clear();
    DiagLog.log(line);
  } else {
    _pendingMarks.add(line);
  }
}

/// 명령줄의 `--cwd <폴더>`(또는 `--cwd=<폴더>`). 다른 Daylight 앱이 "여기서 터미널 열기"로
/// 부를 때 쓴다. 없거나 비어 있으면 null.
String? parseCwdArg(List<String> args) {
  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--cwd') return i + 1 < args.length && args[i + 1].isNotEmpty ? args[i + 1] : null;
    if (a.startsWith('--cwd=') && a.length > 6) return a.substring(6);
  }
  return null;
}

/// 명령줄의 `--ssh user@host[:port]`(또는 `--ssh=…`). 다른 Daylight 앱이 "SSH로 연결"로 부를 때 쓴다.
/// IPv6에 포트를 붙일 때는 `user@[fe80::1]:22`. 없거나 알아볼 수 없으면 null.
///
/// 비밀번호는 받지 않는다 — 명령줄은 다른 프로그램이 볼 수 있다.
({String username, String host, int port})? parseSshArg(List<String> args) {
  String? target;
  for (var i = 0; i < args.length && target == null; i++) {
    final a = args[i];
    if (a == '--ssh') target = i + 1 < args.length ? args[i + 1] : '';
    if (a.startsWith('--ssh=')) target = a.substring(6);
  }
  if (target == null || target.contains(RegExp(r'\s'))) return null;
  final at = target.lastIndexOf('@');
  if (at <= 0) return null;
  var host = target.substring(at + 1);
  String? portText;
  final bracketed = RegExp(r'^\[([^\[\]]+)\](?::(.*))?$').firstMatch(host);
  if (bracketed != null) {
    host = bracketed[1]!;
    portText = bracketed[2];
  } else if (':'.allMatches(host).length == 1) {
    final colon = host.indexOf(':');
    portText = host.substring(colon + 1);
    host = host.substring(0, colon);
  }
  final port = portText == null ? 22 : int.tryParse(portText);
  if (host.isEmpty || host.contains(RegExp(r'[\[\]]')) || port == null || port < 1 || port > 65535) return null;
  return (username: target.substring(0, at), host: host, port: port);
}

/// 다른 Daylight 앱이 이 앱을 찾아 부를 수 있게 등록 파일에 적는다 (`lib/interop/app_registry.dart`).
void _registerForOtherApps() {
  if (!_isDesktop || Platform.environment.containsKey('FLUTTER_TEST')) return;
  AppRegistry().register(
    RegisteredApp(
      id: 'daylight-terminal',
      name: AppIdentity.displayName,
      exe: Platform.resolvedExecutable,
      capabilities: const {'terminal', 'ssh'},
    ),
  );
}

Future<void> main(List<String> args) async {
  _boot.start();
  WidgetsFlutterBinding.ensureInitialized();
  _mark('binding');
  registerExtraLicenses();
  if (_isDesktop) {
    // 가끔만 나타나는 문제(버튼이 안 눌림 등)를 나중에 가려내기 위한 기록 (services/diag_log.dart).
    final info = await PackageInfo.fromPlatform();
    _mark('packageInfo');
    await DiagLog.init(version: '${info.version}+${info.buildNumber}');
    DiagLog.watch();
    _mark('diagLog');
  }

  WindowPlacement? placement;
  Future<void> Function()? showWindow;
  if (_isDesktop) {
    await windowManager.ensureInitialized();
    _mark('windowManager.ensureInitialized');
    (placement, showWindow) = await _prepareWindow();
    _mark('prepareWindow');
  }

  final settings = await AppSettings.load();
  _mark('AppSettings');
  final terminalPrefs = await TerminalPrefs.load();
  _mark('TerminalPrefs');
  final uiPrefs = await UiPrefs.load();
  _mark('UiPrefs');
  final refreshPrefs = await RefreshPrefs.load();
  _mark('RefreshPrefs');
  final restorePrefs = await RestorePrefs.load();
  _mark('RestorePrefs');
  final senderPrefs = await SenderPrefs.load();
  _mark('SenderPrefs');
  final profiles = await ProfileStore.load();
  _mark('ProfileStore');
  final tabStore = await TabStore.load();
  _mark('TabStore');
  final drafts = DraftStore();
  if (_isDesktop) {
    final saved = File('${drafts.directory.path}/${DraftStore.sessionFile}');
    RestoreHistory.init(
      directory: DiagLog.defaultDirectory(),
      version: (await PackageInfo.fromPlatform()).version,
      lastSaved: saved.existsSync() ? saved.lastModifiedSync() : null,
    );
  }
  final sessions = SessionsController(
    profiles,
    scrollback: () => terminalPrefs.scrollback,
    refreshPrefs: refreshPrefs,
    tabStore: tabStore,
    restorePrefs: restorePrefs,
    draftStore: drafts,
  );
  // 전원이 꺼지거나 앱이 죽어도 마지막 몇 초분만 잃게.
  sessions.autoSaveInterval = const Duration(seconds: 5);
  listenForSessionEnd(sessions, alsoSave: placement?.saveNow);
  sessions.askRestore = (saved) => askRestoreSession(_navigatorKey, sessions, saved);
  // 되살리는 동안 탭 하나마다 화면을 한 번 그리고 잠깐 쉬어서 진행 표시가 움직이게 한다. 창이 최소화되어 프레임이 안 오면
  // 기다리지 않고 넘어간다.
  sessions.minimumProgressTime = const Duration(seconds: 2);
  sessions.yieldToUi = () async {
    await WidgetsBinding.instance.endOfFrame.timeout(const Duration(milliseconds: 500), onTimeout: () {});
    await Future<void>.delayed(const Duration(milliseconds: 60));
  };
  // 새 탭 메뉴에 보일 로컬 셸 목록 (Windows는 WSL 배포판을 묻느라 잠깐 걸린다). 셸 목록이 있어야 지난번 탭을 다시 열 수 있다.
  // `--cwd`로 불렸으면 지난번 탭을 되살린 뒤 그 폴더에서 시작하는 셸 탭을 하나 더 연다.
  // `--ssh`면 그 서버로 가는 SSH 탭을 연다.
  final cwd = parseCwdArg(args);
  final ssh = parseSshArg(args);
  unawaited(sessions.loadShells().then((_) async {
    await sessions.restoreTabs();
    if (cwd != null) sessions.addLocalAt(cwd);
    if (ssh != null) sessions.addSshTo(username: ssh.username, host: ssh.host, port: ssh.port);
  }));
  _registerForOtherApps();
  DiagLog.log('startup ready');
  // 데스크톱이 아니거나 UPDATE_SERVER 가 비어 있으면 null — 업데이트 확인 없음.
  final updates = await UpdateService.create();
  _mark('UpdateService');
  // UpdateScope 는 MaterialApp 위에 둔다 — 정보 창이 이것을 읽어 "업데이트 확인" 단추를 붙인다.
  _mark('runApp');
  WidgetsBinding.instance.addPostFrameCallback((_) => _mark('first frame'));
  runApp(
    UpdateScope(
      service: updates,
      child: App(
        settings: settings,
        sessions: sessions,
        terminalPrefs: terminalPrefs,
        uiPrefs: uiPrefs,
        refreshPrefs: refreshPrefs,
        restorePrefs: restorePrefs,
        senderPrefs: senderPrefs,
        placement: placement,
        updates: updates,
      ),
    ),
  );

  if (showWindow != null) {
    final show = showWindow;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(show()));
  }
}

/// 다음 프레임이 그려질 때까지 기다린다.
Future<void> _nextFrame() {
  final completer = Completer<void>();
  WidgetsBinding.instance.addPostFrameCallback((_) => completer.complete());
  WidgetsBinding.instance.scheduleFrame();
  return completer.future;
}

/// ui-ux.md §5: 최소 크기는 960×600 이하 (1366×768 노트북).
/// Windows: 모니터마다 배율이 다르면 window_manager의 center가 창을 한쪽으로 쏠리게 해서, 마지막 위치를
/// 기억하고 물리 픽셀로 직접 배치한다 (window_placement.dart). 다른 OS는 기존대로 center.
/// 배치가 끝나고 첫 프레임이 그려진 뒤에 show() 를 불러야 깜빡이지 않는다 (window-placement.md §5).
Future<(WindowPlacement?, Future<void> Function())> _prepareWindow() async {
  const defaultSize = Size(1200, 720);
  WindowPlacement? placement;
  if (WindowPlacement.enabled) {
    placement = WindowPlacement(await SharedPreferences.getInstance(), defaultSize: defaultSize);
  }
  final options = WindowOptions(
    size: defaultSize,
    minimumSize: const Size(960, 600),
    center: placement == null,
    title: AppIdentity.displayName,
  );
  final placed = Completer<void>();
  await windowManager.waitUntilReadyToShow(options, () async {
    await placement?.placeInitially();
    placed.complete();
  });
  Future<void> show() async {
    await placed.future;
    await _nextFrame();
    _mark('before show');
    await windowManager.show();
    _mark('window shown');
    await windowManager.focus();
    placement?.attach();
  }

  return (placement, show);
}

class App extends StatefulWidget {
  const App({
    super.key,
    required this.settings,
    required this.sessions,
    required this.terminalPrefs,
    required this.uiPrefs,
    required this.refreshPrefs,
    required this.restorePrefs,
    required this.senderPrefs,
    this.placement,
    this.updates,
  });

  final AppSettings settings;
  final SessionsController sessions;
  final TerminalPrefs terminalPrefs;
  final UiPrefs uiPrefs;
  final RefreshPrefs refreshPrefs;
  final RestorePrefs restorePrefs;
  final SenderPrefs senderPrefs;
  final WindowPlacement? placement;
  final UpdateService? updates;

  @override
  State<App> createState() => _AppState();
}

/// 앱 전체의 Navigator. 시작할 때 "지난번 작업을 되살릴까요?"를 물을 때도 쓴다 (첫 화면이 뜨기 전에 물을 수 있어서 위젯 밖에 둔다).
final _navigatorKey = GlobalKey<NavigatorState>();

class _AppState extends State<App> with WidgetsBindingObserver {

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.settings.addListener(_syncTitleBar);
    _syncTitleBar();
    widget.updates?.startAutomaticCheck(_navigatorKey);
  }

  @override
  void dispose() {
    widget.settings.removeListener(_syncTitleBar);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // 앱 종료 요청(⌘Q, 업데이트 후 재시작 등) 때는 위젯 dispose가 보장되지 않으므로
  // 기록 중인 파일을 먼저 flush/close 한다.
  @override
  Future<AppExitResponse> didRequestAppExit() async {
    // 저장하지 않은 큰 내용(10만 자 이상의 LineSender·편집기 글)이 있으면 먼저 묻는다. "돌아가서 저장"이면 그 탭으로 간다.
    final context = _navigatorKey.currentContext;
    if (context != null) {
      final l10n = AppLocalizations.of(context);
      final sessions = widget.sessions.sessions;
      final items = [for (final s in sessions) ...largeUnsavedItems(l10n, s)];
      if (items.isNotEmpty && !await confirmLargeContent(context, items)) {
        final first = sessions.indexWhere((s) => largeUnsavedItems(l10n, s).isNotEmpty);
        if (first >= 0) widget.sessions.select(first);
        return AppExitResponse.cancel;
      }
    }
    await widget.placement?.saveNow();
    await widget.sessions.prepareForExit();
    return AppExitResponse.exit;
  }

  @override
  void didChangePlatformBrightness() => _syncTitleBar();

  /// 제목 표시줄의 밝기(theming.md §4)와 색(title-bar.md)을 앱 테마에 맞춘다.
  void _syncTitleBar() {
    if (!_isDesktop || Platform.isLinux) return;
    final brightness = switch (widget.settings.themeMode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => WidgetsBinding.instance.platformDispatcher.platformBrightness,
    };
    unawaited(windowManager.setBrightness(brightness));
    final palette = widget.settings.accentPalette;
    unawaited(applyTitleBarStyle(
      brightness == Brightness.dark ? AppTheme.dark(palette: palette) : AppTheme.light(palette: palette),
    ));
  }

  String? _windowTitle;

  /// 관리자 권한으로 실행 중이면 창 제목에 "(관리자 모드)"를 붙인다.
  /// 제목 표시줄에서는 숨기므로 작업 표시줄·Alt+Tab에만 보인다. 창 안에서는 앱 바([AppBarTitle])가 보여 준다.
  void _syncWindowTitle(String badge) {
    if (!_isDesktop || !Elevation.isElevated) return;
    final title = '${AppIdentity.displayName} ($badge)';
    if (title == _windowTitle) return;
    _windowTitle = title;
    windowManager.setTitle(title);
  }

  void _showAbout() {
    final context = _navigatorKey.currentContext;
    if (context == null) return;
    final l10n = AppLocalizations.of(context);
    showAppAboutDialog(
      context,
      tagline: l10n.aboutTagline,
      description: l10n.aboutDescription,
      onCheckForUpdates: widget.updates == null ? null : () => widget.updates!.checkManually(context),
    );
  }

  void _checkForUpdates() {
    final context = _navigatorKey.currentContext;
    if (context != null) widget.updates?.checkManually(context);
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<SessionsController>.value(value: widget.sessions),
        ChangeNotifierProvider<TerminalPrefs>.value(value: widget.terminalPrefs),
        ChangeNotifierProvider<UiPrefs>.value(value: widget.uiPrefs),
        ChangeNotifierProvider<RefreshPrefs>.value(value: widget.refreshPrefs),
        ChangeNotifierProvider<RestorePrefs>.value(value: widget.restorePrefs),
        ChangeNotifierProvider<SenderPrefs>.value(value: widget.senderPrefs),
      ],
      child: AppSettingsScope(
        settings: widget.settings,
        child: ListenableBuilder(
          listenable: widget.settings,
          builder: (context, _) => MaterialApp(
            navigatorKey: _navigatorKey,
            title: AppIdentity.displayName,
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(dense: _isDesktop, palette: widget.settings.accentPalette),
            darkTheme: AppTheme.dark(dense: _isDesktop, palette: widget.settings.accentPalette),
            themeMode: widget.settings.themeMode,
            locale: widget.settings.locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            localeResolutionCallback: AppSettings.resolveLocale,
            builder: (context, child) {
              _syncWindowTitle(AppLocalizations.of(context).adminBadge);
              // 화면 글자 크기: OS의 글자 배율에 설정의 배율을 곱해 모든 글자(터미널 제외)에 준다.
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(
                  textScaler: TextScaler.linear(media.textScaler.scale(1) * context.watch<UiPrefs>().scale),
                ),
                child: AppMenuBar(
                  onAbout: _showAbout,
                  onCheckForUpdates: widget.updates == null ? null : _checkForUpdates,
                  child: child!,
                ),
              );
            },
            home: HomeScreen(onAbout: _showAbout),
          ),
        ),
      ),
    );
  }
}
