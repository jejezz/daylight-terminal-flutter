# Daylight Terminal

SSH 터미널과 SFTP 파일 탐색기를 한 창에서 쓰는 데스크톱 앱 (macOS / Windows / Linux, Flutter).
daylight-commander 계열 앱.

릴리스·버전·패키징·정보 창·아이콘·라이선스·UI/UX·글꼴·언어·테마는
https://github.com/jejezz/application-release-templates/tree/main/conventions
규약을 따른다. 이 앱에 적용된 규약 버전: conventions-v1

- 아이콘은 숯색 터미널 창(제목줄 + 초록 `>_`) + 오른쪽 아래 고양이 발자국 도장이다(2026-12-18에 판 색 + 소품 + 고양이 배지에서 바꿈, 규약 icons.md의 "도장 방식").
  `python3 tool/icon/make_terminal_icon.py`가 그림을 직접 그려 `assets/icon/source_glyph.png`에 저장하고 `generate_icons.py`의 함수로 플랫폼별 아이콘을 만든다
  (판은 크림색 단색, Windows·Linux는 판 없이 창만). 손으로 고치지 않는다. 공통 파일 `generate_icons.py`는 건드리지 않는다. 고양이 원본·`cat.json`은 더 쓰지 않는다.

## 앱 고유 요구사항

- 하나의 SSH 연결에서 셸 채널과 SFTP 채널을 함께 연다.
- 터미널과 탐색기의 현재 경로는 **자동으로 동기화하지 않는다.**
  사용자가 메뉴로 요청할 때만 이동한다
  ("터미널을 이 폴더로 이동" / "탐색기를 터미널 경로로 이동").
- 파일 업로드·다운로드는 드래그 앤 드롭으로 한다.
- 사용 패키지: dartssh2 (SSH/SFTP), xterm2 (터미널, portside와 동일), desktop_drop (끌어넣기),
  flutter_drag_out (끌어내기), provider (상태), file_selector (저장 대화상자), flutter_libserialport (시리얼).
- portside-flutter에서 가져온 기능: LineSender(`lib/widgets/line_sender.dart`)와 기록(Recording,
  `lib/services/log_file_service.dart`, `toggleLogging`). SSH에 맞게 줄 끝 기본값은 CR, 로컬 에코는 없음.
  기록 파일은 원본 바이트 또는 이스케이프 제거 텍스트.
- 비밀번호·키 암호는 **사용자가 "비밀번호도 저장"을 체크했을 때만** 저장한다 (기본 꺼짐, 접속 정보 저장을 켰을 때만 고를 수 있음).
  설정 파일에 평문으로 두지 않고 OS 보관소에 둔다 (`services/secret_store.dart`): Windows는 DPAPI(현재 사용자, 앱 엔트로피)로 암호화해 `ssh_secrets`에,
  macOS는 키체인(`security -i`에 표준 입력으로, 서비스 `daylight-terminal.ssh`), Linux는 `secret-tool`(없으면 체크박스가 꺼지고 이유를 보여 준다).
  연결에 **성공했을 때만** 저장하고, 체크를 끄고 연결하면 지운다. 저장한 접속 id 목록은 `ssh_saved_secrets`. 접속을 지우면 비밀도 지운다.
  macOS 키체인·Linux secret-tool 경로는 이 PC(Windows)에서 실제로 돌려 보지 못했다. 테스트는 `flutter_test_config.dart`가 메모리 보관소로 바꾼다.
- 호스트 키는 처음 본 것을 신뢰하고(TOFU) 이후 달라지면 거부한다.

## 테스트

- `flutter test`는 서버 없이 돈다. 실제 SSH 서버가 필요한 `test/ssh_e2e_test.dart`,
  `test/ssh_ui_e2e_test.dart`는 `TEST_SSH_PORT`, `TEST_SSH_PASSWORD`(사용자 `tester`, SFTP 루트에 `sub/` 폴더)가
  없으면 건너뛴다. `test/local_pty_e2e_test.dart`는 진짜 셸(ConPTY)로 도는 테스트라 `TEST_PTY=1`과 PATH에 빌드한
  `flutter_pty.dll`이 필요하다 (`flutter build windows --debug` 후 `PATH="$PATH:build/windows/x64/runner/Debug"`).

## 끌어내기 (flutter_drag_out)

- 탐색기 행은 `Draggable`이고, 창 밖으로 나가는 순간 `flutter_drag_out`(git, `v0.5.0`)이 OS 끌기 세션을 연다.
  Ctrl/⌘·Shift로 여러 개를 골라 한꺼번에 끌 수 있다.
- macOS: 파일 프로미스(`DragOutItem.promise`) — 놓는 곳에서 바로 SFTP로 받는다. 미리 받아 두는 것이 없다.
- Windows/Linux: 프로미스가 없어서 끌기를 시작하면 임시 폴더(`DragStaging`)에 로컬 사본을 받고, 창을 벗어났을 때
  다 받아져 있으면 바로, 아니면 받는 동안 마우스를 누르고 있는 경우에만 이어서 `FlutterDragOut.start`를 부른다.
  임시 사본은 다음 끌기를 시작할 때와 앱을 끝낼 때 지운다.
- 이 앱에서 끌어낸 것이 다시 들어오면 업로드하지 않는다 (`FlutterDragOut.inProgress`).

## 탐색기 안에서 끌어놓기 (이동/복사)

- 탐색기(로컬 폴더 뷰, SFTP) 행을 같은 탐색기의 **폴더 행** 위로 끌어다 놓으면 이동/복사를 **늘 먼저 묻는다**
  (`askMoveOrCopy`, `file_pane_parts.dart`). 놓는 순간 Ctrl(macOS는 ⌥)이 눌려 있으면 복사가, 아니면 이동이 기본 버튼이다.
  폴더 행만 받고(`FileRow.canDropInto`/`onDropInto`), 자기 자신·자기 안쪽·이미 그 안에 있는 것뿐이면 묻지 않는다 (`transferable`).
- 로컬: 이동은 이름 바꾸기(다른 드라이브면 복사 뒤 삭제), 같은 이름은 덮어쓰기 확인 창을 거친다 (`moveIn`/`copyIn(to:)`).
- SFTP: 이동은 서버 안 `rename`이고 같은 이름은 덮어쓰지 않고 건너뛴다. **복사는 앱이 하지 않는다** — SFTP에 복사가 없어서
  `cp -a -- 'src' 'dest/'` 명령을 클립보드에 복사해 주고 사용자가 터미널이나 LineSender에 붙여 넣어 실행한다 (`copyCommand`).
- Windows/Linux에서 SFTP 끌기는 이 탐색기 **밖으로 나갈 때** 로컬 사본을 받기 시작한다 (같은 탐색기 안에서 옮기려는 끌기가
  내려받지 않게). 창을 벗어난 순간 아직 시작 전이면 그때 시작한다 (`_stage`).

## SFTP 업로드 (별도 isolate)

- dartssh2의 암호화가 순수 Dart라서 메인 isolate에서 올리면 큰 파일을 올리는 동안 앱 전체(화면·키 입력)가 느려졌다.
  그래서 `SshSessionProvider.upload`는 `sftp_upload_worker.dart`의 워커 isolate가 **같은 서버에 따로 접속해서** 올리고,
  메인은 진행 상황 메시지만 받는다(0.1초에 한 번). 호스트 키는 메인이 이미 믿고 있는 값과 같을 때만 접속한다.
- 두 번째 연결에 쓰려고 비밀번호·키 암호를 **연결이 살아 있는 동안 메모리에만** 들고 있다(`_password`, `_keyPassphrase`; 끊기면 지운다, 저장하지 않는다).
- 워커가 접속하지 못하면(일회용 인증 등) 아무것도 올리기 전에 알려 오고, 그때는 지금 연결로 메인 isolate에서 올린다(`_uploadHere`, 진행 알림만 줄임).
- 올리는 도중 전송 줄의 X 버튼으로 취소할 수 있다(`Transfer.cancel`, 워커에는 항목 번호를 보낸다). 쓰던 파일은 `writer.abort()`로 끊고 서버의 반쯤 올라간 파일은 지운다. 다운로드는 취소할 수 없다.
- 다운로드도 같은 워커가 한다(`UploadRequest.download`, `downloadPath`). 전송 줄의 X로 취소하면 받던 로컬 파일을 지운다. 연결을 못 열면 메인 isolate에서 받는다(취소 불가). 전송 줄에는 속도(`Transfer.speedLabel`)가 보인다.
- **암호 우선순위**(`ssh_algorithms.dart`, `fastSshAlgorithms`): dartssh2 기본은 AES-GCM이 맨 앞인데 순수 Dart 구현이 loopback에서 1.6MB/s밖에 안 나왔다
  (chacha20-poly1305 36MB/s, aes-ctr 13~15MB/s). 그래서 chacha20 → aes-ctr → aes-gcm 순으로 협상한다. 메인 연결과 워커 모두 쓴다.

## 주소록과 터미널 글꼴

- 주소록(`address_book_dialog.dart`, Ctrl+Shift+O / ⌘O): 이름·그룹·메모를 붙여 저장하고, 검색·편집·삭제·연결.
  비밀번호를 저장해 둔 접속은 묻지 않고 바로 연결하고, 목록에 방패 아이콘(누르면 저장한 비밀번호를 지운다)이 보인다. 나머지는 연결할 때마다 묻고,
  묻는 창에도 "비밀번호도 저장" 체크박스가 있다. 지금 탭이 비어 있으면 그 탭에, 아니면 새 탭에 연결한다.
- 터미널 글꼴(`terminal_prefs.dart`, 설정 창 `settings_dialog.dart`의 "터미널 글꼴" 섹션): 기본은 내장 Agave Nerd Font Mono(OFL 1.1,
  `assets/licenses/agave-nerd-font.txt`). 목록에서 고르거나 설치된 글꼴 이름을 직접 적을 수 있고, 어느 쪽이든
  fallback 맨 앞에 내장 글꼴이 있어 아이콘 글리프는 항상 나온다. 설정 키: `terminal_font_family`, `terminal_font_size`, `terminal_scrollback`(스크롤백 줄 수, 기본 10000 — xterm2는 생성 때만 정해서 새로 여는 탭부터 적용).
  (규약 fonts.md §4의 기본 고정폭 목록 대신 Nerd Font를 기본으로 쓰는 것은 사용자 요청.)
- 터미널 색상 구성표(`terminal_schemes.dart`, 설정 창 "터미널 색상" 섹션, 키 `terminal_color_scheme`): 기본(VS Code Dark), Solarized Dark/Light, Dracula, One Dark,
  Tokyo Night, Gruvbox Dark, Nord, Monokai, GitHub Light. 이름은 고유 이름이라 번역하지 않는다. 열린 탭에도 바로 적용된다. 모르는 id는 기본으로 돌아간다.

## 화면 글자 크기

- 설정 창 "외형"의 슬라이더 `화면 글자 크기`(80~150%, 5% 단위, 기본 100%, 키 `ui_text_scale`, `ui_prefs.dart`). 메뉴·탭·폴더/파일 이름·상태 줄·대화상자 등
  터미널 밖의 **모든 글자**가 커진다. `main.dart`의 `MaterialApp.builder`에서 `MediaQuery.textScaler`에 (OS 배율 × 이 배율)을 넣는 방식이라 개별 `fontSize`도 같이 커진다.
- 터미널은 이 배율을 받지 않는다: `TerminalView`에 `TextScaler.noScaling`을 주고 크기는 "터미널 글꼴"의 크기로만 정한다.
- 글자가 들어가는 **고정 높이**는 `context.scaled(값)`(`utils/ui_scale.dart`)으로 같이 키운다: 탭 줄(48), 파일 목록 줄(30), 상태 줄(32).
  새로 고정 높이를 넣을 때는 이걸 써야 큰 배율에서 글자가 잘리지 않는다. LineSender 하단 줄(44)·이름 줄(36)은 아직 고정이다.

## 앱 안 아이콘: Phosphor 듀오톤

- 앱 안의 모든 UI 아이콘은 **Phosphor Icons 듀오톤**(MIT)이다 (규약 icons.md는 Material Icons / Icons8을 말하지만 Phosphor 듀오톤으로 바꾼 것은 사용자 요청).
  `lib/theme/phosphor_icons.dart`의 `PhosphorIconsDuotone.이름`을 `PhosphorIcon(...)`으로 그린다. 새 아이콘은 Phosphor 이름 그대로 이 파일에 (주, 보조) 코드 포인트와 함께 더한다
  (코드 포인트는 phosphor_flutter 2.1.0의 `phosphor_icons_duotone.dart`에 있다. 테스트가 보조 글리프 빠진 것을 잡는다).
- **`phosphor_flutter` 패키지는 쓰지 않는다**: 2.1.0은 이 Flutter(3.47)에서 컴파일되지 않는다 (`IconData`가 final class라 상속 불가). 같은 글꼴
  (`assets/fonts/phosphor_duotone.ttf`, 라이선스 `assets/licenses/phosphor-icons.txt`)과 코드 포인트를 직접 쓴다. 보조(흐린 겹) 글리프는 모두 `const`여야 한다 (아이콘 글꼴 줄이기).
- 듀오톤은 글꼴 안에 두 겹이라 `PhosphorIcon`이 보조를 20% 불투명도로 깔고 주를 위에 그린다. 두 겹 모두 같은 색(`IconTheme`/`color`)이라 밝은/어두운 테마 모두 그대로 어울린다.
- 점 모양(연결 상태 점 등)은 아이콘이 아니라 도형이라 `Icons.circle` 그대로다. 테스트에서 아이콘을 찾을 때는 `find.byIcon(PhosphorIconsDuotone.x)` 또는 `find.byType(PhosphorIcon)`
  (`find.byType(Icon)`은 뒤 겹을 잡는다).

## 설정 창과 탐색기 자동 새로 고침

- 툴바의 설정(톱니) 버튼 = `settings_dialog.dart`. 항목이 많아서 **탭 4개**로 나눈다(`DefaultTabController`, 고정 높이 안에서 탭마다 따로 스크롤; 안 보이는 탭의 위젯은 만들어지지 않으니 테스트는 탭을 눌러 옮긴다):
  "외형"(모드·팔레트·언어·화면 글자 크기) / "터미널"(글꼴·크기·스크롤백·색상) / "탐색기·전송"(새로 고침 옵션, 라인 전송기) / "시작·권한"(탭 복원, 관리자 권한). "기본값으로"는 모든 탭을 되돌린다.
- 보이는 탭의 목록만 5초마다 조용히(로딩 표시·오류 없이, 바뀐 것이 있을 때만 갱신) 다시 읽는다. 탭이 활성화되면 바로 한 번 읽고,
  비활성화되면 멈추고, 사용자가 새로 고치면 5초가 다시 시작된다 (`TerminalSession.setActive` / `restartAutoRefreshTimer`).
- 설정(`refresh_prefs.dart`): `auto_refresh_local`(기본 켜짐), `auto_refresh_ssh`(기본 꺼짐 — 네트워크 오류가 잦아서).
  `SessionsController`가 설정과 선택된 탭에 맞춰 각 세션에 알린다.
- 테스트는 `test/flutter_test_config.dart`가 타이머를 꺼 둔다 (남은 타이머가 있으면 위젯 테스트가 실패). `auto_refresh_test.dart`만 켠다.

## 탭 종류: SSH와 로컬 셸

- 새 탭 메뉴(+) 또는 새 연결 화면(연결 버튼 아래의 "시리얼"·"로컬 셸" 버튼들)에서 고른다. 이 선택 구역은 **처음 여는 탭(앱 시작, 빈 화면의 새 연결 버튼)에서만** 보이고(`SshSessionProvider.showAllOptions`), (+) 메뉴나 단축키로 연 SSH 탭은 SSH 폼만, 시리얼 탭은 시리얼 폼만 보인다. 새 연결 화면에서 고르면 그 빈 탭이 셸 탭으로 바뀐다(`openLocalHere`). 주소록은 SSH만 저장한다. **SSH 탭** = 왼쪽 SFTP(서버 폴더) + SSH 터미널. **로컬 셸 탭** = 왼쪽 이 PC의 폴더 뷰 +
  로컬 셸 터미널. 한 탭에서 로컬과 원격을 동시에 보지 않는다(양쪽 패널 없음).
- 구조: `TerminalSession`(터미널, LineSender, 기록, 현재 경로 확인)을 `SshSessionProvider`와 `LocalShellSession`이
  상속한다. 화면의 공통 위젯(터미널, LineSender, 상태 바, 탭)은 `TerminalSession`으로, 왼쪽 패널은 `SftpPane` /
  `LocalFolderPane`이 자기 타입으로 찾는다. 두 패널은 `file_pane_parts.dart`(헤더·행)와 `ListSelection`을 공유한다.
- 셸 탐지(`local_shell_finder.dart`): Windows는 pwsh, Windows PowerShell, cmd, Git Bash, WSL 배포판(`wsl -l -q`는
  UTF-16). macOS/Linux는 `$SHELL`과 `/etc/shells`(macOS는 로그인 셸 `-l`). 첫 번째가 기본 셸(Ctrl+Shift+L).
- 경로 이동도 **메뉴로만**: "터미널을 이 폴더로 이동"은 셸 종류별 명령(`local_paths.dart`)을 입력하고, "탐색기를
  터미널 경로로 이동"은 셸에 OSC 7을 출력시키는 명령을 입력해 경로를 받는다. cmd는 현재 경로를 알려 줄 방법이 없어
  이 메뉴 항목을 숨긴다. WSL은 `wslpath -u`와 `\\wsl.localhost\배포판` / `/mnt/c` 변환, Git Bash는 `cygpath -m`을 쓴다.
- 로컬 폴더 뷰의 삭제는 휴지통 없이 영구 삭제다(확인 창에 그렇게 적혀 있다). 링크는 대상이 아니라 링크만 지운다.
- 셸이 끝나면 탭은 남고 "다시 시작" 줄이 뜬다. 셸이 시작되지 않으면 오류와 함께 같은 줄이 뜬다.
- **`packages/flutter_pty`는 pub.dev 0.4.2의 복사본**이다. 원본의 Windows 결함(명령줄에 실행 파일이 두 번,
  UTF-8을 한 글자씩 UTF-16에 넣어 한글 경로가 깨짐, 인용 없음, 셸을 띄울 때마다 `Sleep(1000)`)을 고쳤다.
  자세한 내용은 `packages/flutter_pty/PATCHES.md`. 원본이 고치면 되돌린다.
- macOS 샌드박스는 꺼 둔다(`app-sandbox = false`, 규약). 켜져 있으면 로컬 셸도 SSH 연결도 막힌다.

## 탭 종류: 시리얼 (portside-flutter에서 가져옴)

- 새 탭 메뉴(+) 또는 새 연결 화면의 "시리얼" 구역 버튼에서 연다(빈 SSH 탭은 `openSerialHere`로 그 자리에서 바뀐다). 연결 전에는 `SerialConnectPanel`
  (포트, 보드레이트, 데이터 비트, 패리티, 정지 비트, 흐름 제어; 포트 목록은 **그 탭이 보이는 동안만**(`isActive`) **30초마다**(`pollInterval`, 바로 보려면 새로 고침 버튼) **다른 isolate에서** 다시 읽어 핫플러그 반영 —
  Windows에서 한 번에 약 0.15초라, 예전처럼 가려진 탭에서도 화면 스레드에서 읽으면 연결 안 한 시리얼 탭 하나가 하루 종일 CPU를 쓰고 2초마다 화면이 끊겼다; 보이는 동안 2초마다 읽으면 디버그 빌드에서 코어 0.13개)이 보이고, 연결하면 **왼쪽 이 PC의 폴더 뷰 +
  오른쪽 시리얼 터미널**이 된다. 주소록에는 저장하지 않는다. 설정은 탭이 살아 있는 동안만 기억한다(`SerialSession.pending*`).
- 구조: `LocalFolderSession`(폴더 뷰 상태·동작, `LocalShellSession`에서 뽑아냄)을 `LocalShellSession`과 `SerialSession`이 상속한다.
  `LocalFolderPane`은 `LocalFolderSession`을 찾는다. 시리얼에는 셸이 없어서 `canMoveTerminal`/`canSyncExplorer`가 false — "경로 이동" 메뉴가 숨는다.
- `SerialService`(`flutter_libserialport` 래퍼)는 portside와 같되 `open(SerialSettings)`로 통신 설정을 모두 받는다. 테스트는 `test/helpers/fake_serial.dart`.
- 도구 줄(`_SerialBar`): 터미널/Hex 보기, 로컬 에코(기본 꺼짐: 켜면 LineSender로 보낸 줄을 화면에도 씀 — 터미널에 직접 친 키는 에코하지 않는다), 받은 바이트 수.
  Hex 보기는 터미널 화면이 아니라 실제로 받은 바이트(`rawBytes`, 최대 2MB)다. 줄 끝 기본값은 LF(portside와 같음, SSH/셸은 CR). 연결하면 깨우는 CRLF를 한 번 보낸다.
- 장치가 뽑히면(스트림 오류 또는 오류 없이 끝남, 쓰기 오류) 포트를 닫고 오류 상태가 되어 연결 폼으로 돌아간다. 기록(Recording)은 받은 바이트를 그대로 쓴다.
- 네이티브 `libserialport`는 플러그인이 빌드한다. macOS는 podspec이 `autogen.sh`/`configure`를 돌려서 `brew install automake libtool`이,
  Linux는 `libudev-dev`가 필요하다 (`release.yml`에 설치 단계가 있다). 앱 샌드박스와는 무관하다.

## 지난번 작업 되살리기 (탭·연결·글)

- 설정 창 "시작·권한" 탭의 3단 선택 (`restore_prefs.dart`, 키 `restore_mode`): **물어보기(기본)** / 항상 되살리기 / 되살리지 않기.
  예전 키 `restore_tabs`가 false였으면 "되살리지 않기"로 옮긴다. "되살리지 않기"를 고르면 저장해 둔 탭과 글을 지운다.
- 저장: 탭 목록은 바뀔 때마다(1초 모아서), 그리고 **실행 중 5초마다**(`autoSaveInterval`, main.dart) 탭 안의 상태까지 저장한다. 앱을 끝낼 때(`prepareForExit`)와 관리자 권한 재시작(`saveTabsNow`), Windows 전원 종료·로그오프(`services/session_end.dart`: `windows/runner`가 `WM_QUERYENDSESSION`을 받아 저장이 끝날 때까지 최대 4초 기다린다) 때는 바로 저장한다. 상태 `SavedTab.state`(`state/tab_state.dart`의 `TabStateCodec`): LineSender 글·파일, 편집기 파일(바뀌었거나 새 파일이면 글도, 크기·수정 시각),
  터미널 화면(색 없는 글, 끝에서 512K자), SSH 탐색기 폴더, 탐색기 접힘(`explorer`), 칸 크기(`sizes`, `state/pane_sizes.dart`), 그때 연결되어 있었는가. **상태와 글은 설정이 아니라 파일로** `DraftStore`
  (`services/draft_store.dart`: Windows `%LOCALAPPDATA%\Daylight Terminal\drafts`, macOS `~/Library/Application Support/Daylight Terminal/drafts`,
  Linux `$XDG_DATA_HOME/daylight-terminal/drafts`)에 평문으로 쓴다: `session.json`(상태까지 든 탭 목록, 되살릴 때 먼저 읽는다)과 글 파일들. 설정 `open_tabs`에는 탭 목록만 둔다 (설정 파일을 몇 초마다 다시 쓰면 도중에 전원이 꺼질 때 접속 목록까지 깨질 수 있다).
  도중에 끊겨도 지난번 것이나 새 것 중 하나가 남게: 글 파일 이름에 내용의 해시가 들어가고, 임시 이름에 쓴 뒤 바꿔 끼우며, 옛 글은 `session.json`을 바꾼 뒤에 지운다. 바뀐 것이 없으면 쓰지 않는다.
  화면 상태도 같이 남는다: 탐색기 접힘, 칸 크기, 편집기 펼침·접힘과 파일 탭 순서·선택, 선택한 탭, 줄 끝 문자, 이스케이프 제거, 시리얼의 Hex 보기·로컬 에코. (편집기/LineSender 자리 바꿈과 창 위치는 설정에 바로 저장된다.)
  아직 다시 열지 못한 편집기 파일(연결 전의 SSH 탭)은 `RemoteEditorController.pendingRestore`에 남아 같이 저장된다. macOS·Linux의 전원 종료 알림은 처리를 확인하지 않았다 (자동 저장이 받쳐 준다).
- **복원기록**(`services/restore_history.dart`, 로그 폴더의 `복원기록.log`, 설정 창 "시작·권한"의 "복원기록 열기"): 지난 실행이 어떻게 끝났는지, 저장해 둔 것의 요약, 되살린 뒤 저장한 것과 자동 대조한 결과(`state/restore_check.dart`: `문제:` / `참고:` / `결과:`)를 남긴다. 글의 내용·서버 주소는 넣지 않는다 (글자 수·파일 이름만). 저장하는 상태 항목을 늘리면 `RestoreCheck.verify`에도 더한다.
- 켤 때: `loadShells()` 뒤 `restoreTabs`가 "물어보기"면 `askRestore`(`widgets/restore_dialog.dart`: 탭 목록, 저장하지 않은 글이 몇 개 사라지는지)로 묻는다.
  "새로 시작"이면 저장해 둔 탭과 글을 지운다. 되살리면:
  - **로컬 셸**: 같은 셸을 마지막 폴더에서 다시 띄운다 (셸이 지금 없으면 건너뛰고, 폴더가 없으면 홈). 실행 중이던 프로그램은 되살릴 수 없다.
  - **SSH**: 끝낼 때 연결되어 있었으면 **비밀번호를 저장해 두었거나 암호 없는 키일 때만** 자동으로 다시 연결한다 (`_autoConnect`, `SSHKeyPair.isEncryptedPem`).
    실패하면 3초·8초 뒤에 다시 해 보고(`autoConnectRetryDelays`, 호스트 키 불일치는 다시 하지 않음), 시도·건너뜀·실패 이유는 진단 기록(`restore.ssh[…]`, `exit.save ssh[…]`)에 남긴다.
    아니면 탭 화면은 그대로 보이고 터미널 자리에 비밀번호를 넣는 다시 연결 폼이 뜬다. 연결되면 지난번 폴더를 열고(없으면 홈) 서버 파일을 다시 연다
    (`SshSessionProvider.restoreLater`). 다른 서버에 연결하면 저장하지 않았던 글만 새 파일로 남긴다. 저장한 적 없는 새 파일은 연결 전에 바로 열린다.
  - **시리얼**: 그 포트가 지금 있으면(`serialPorts`) 다시 연다. 없으면 연결 폼(터미널 자리).
  - 터미널 화면은 지난 글 뒤에 흐린 구분선을 넣고 이어 쓴다. LineSender는 글·파일·변경 여부를 되살린다 (서버에서 끌어온 임시 사본은 파일 연결을 버린다).
  - 편집기는 경로로 다시 열고 저장하지 않았던 글로 바꾼다 (`RemoteEditorController.restoreDocuments`). 그사이 파일이 바뀌었으면 지난번 크기·수정 시각을
    기준으로 남겨 **저장할 때 충돌로 묻는다**. 열 수 없는 파일은 저장하지 않은 글이 있을 때만 새 파일로 연다.
  - 되살리는 동안에는 진행 막(`RestoreOverlay`: 스피너, 막대, "순번/전체 · 탭 이름")이 화면을 덮고 단축키도 막는다. 탭은 하나씩 되살리고
    탭마다 `yieldToUi`(main.dart: 프레임 하나 + 60ms)로 화면이 그릴 틈을 준다 — 셸 띄우기(ConPTY)가 UI 스레드를 잠깐 멈춰서 한꺼번에 하면 멈춘 것처럼 보였다.
    진행 막은 적어도 2초 보인다(`minimumProgressTime`, 탭이 하나뿐이면 깜박인 것처럼 보여서). SSH 연결은 기다리지 않는다(탭 안에 진행이 보인다). 되살리는 중에 앱을 끝내면 거기서 멈추고 저장해 둔 것을 덮지 않는다.
  - 상태를 되살린 탭은 연결 전에도 탭 화면을 보여 준다 (`TerminalSession.showsLayout` / `markRestored`).
- 복원은 사용자가 처음 탭을 건드리기 전일 때만 한다 (묻는 동안 건드려도 하지 않는다). 복원이 끝나기 전에는 저장하지 않는다.
  컨트롤러에 `tabStore`·`restorePrefs`를 주지 않으면(테스트) 기억하지 않고, `draftStore`가 없으면 탭 목록만 기억한다. 테스트: `test/restore_session_test.dart`.
- 실제 SSH 서버로 자동 재연결·서버 파일 다시 열기는 자동 테스트로 확인하지 못했다 (편집기 쪽은 가짜 파일 계층으로만).

## LineSender를 편집기처럼 (불러오기/저장)

- **별도의 제목 줄은 없다** (칸 제목 `라인 전송기`는 아래 이름 줄 맨 앞, 파일 칩 앞에 있다). 편집 중인 파일 이름과 변경 여부는 입력 칸 안 맨 위(높이 36의 이름 줄)에 **둥근 윤곽선 칩**(새 연결 화면의 셸
  버튼과 같은 모양, 높이 28)으로 고정되어 있다. 본문과 구별되도록 본문(`onSurface`)과 다른 강조색(`primary`)을 쓰고, 저장하지 않은 변경이
  있으면 칩의 글자·아이콘·윤곽선이 모두 경고색으로 바뀐다. 글이 스크롤돼도 그대로 있고, 눌러도 입력 칸에 포커스가 간다(파일이 없으면
  `제목 없음`). 배경과 모서리는 바깥 `Container`가 맡고 안쪽 TextField는 채움·테두리를 끈다(테마 기본이 `filled`라서). 버튼은 모두
  **하단 줄**(입력 칸 아래, 높이 44 고정, 위쪽에 구분선 1px)에 있다: 왼쪽 정렬로 파일 버튼 네 개(새로 만들기, 열기 Ctrl+O/⌘O, 저장
  Ctrl+S, 다른 이름으로 저장 Ctrl+Shift+S, 아이콘 22 · 40x40), 오른쪽 정렬로 줄 끝 문자 칩(탭하면 메뉴)과 전송 버튼. 입력 칸 옆에 열을
  두지 않아서 폭이 좁아도 입력 칸이 전체 폭을 쓰고, 하단 줄이 영역 높이와 상관없이 맨 아래에 같은 크기로 붙어 있다. 누르는 영역은 버튼
  크기 그대로(`tapTargetSize: shrinkWrap`, 안 그러면 48로 불어서 좁은 폭에서 넘친다). 영역의 최소 높이는 144(이름 줄 36 + 글 영역 + 하단
  줄 44 + 여백), 기본 160.
  저장하지 않은 변경이 있으면 이름이 `● 이름 (변경됨)`으로 바뀐다. 파일과 연결되기 전(새 스크립트)에는 `제목 없음`이 보인다. 열기·새로 만들기 전에 변경이 있으면 취소/버리기/저장을 묻는다.
- 규칙(`sender_file.dart`): UTF-8 텍스트만(BOM은 떼고, UTF-8이 아니면 깨져 보이게 열지 않고 거부), 2MB 초과 거부. 칸 안에서는
  줄바꿈을 LF로 통일하고(한 줄씩 보내는 로직이 LF 기준), 저장할 때 파일이 원래 쓰던 줄바꿈(CRLF 등)으로 돌려놓는다.
- **기본은 Enter가 커서가 있는 줄을 터미널로 보내고 Shift+Enter가 줄바꿈이다**(Ctrl+Enter도 전송; 연결 전에는 아무 일도 하지 않는다; 한글 등 IME 조합 중의 Enter는 IME에 맡긴다). 설정 창 "탐색기·전송" 탭의 "Enter로 현재 줄 전송"(`sender_prefs.dart`, 키 `sender_enter_sends`, 기본 켜짐)을 끄면 예전처럼 Enter = 줄바꿈, Ctrl+Enter = 전송이다. 입력 칸의 안내 글(hint)도 설정에 따라 바뀐다. `SenderPrefs`가 위젯 트리에 없으면(테스트) 기본값으로 본다(`SenderPrefs.maybeOf`).
  불러온 뒤 커서는 맨 앞이라 전송 키를 누르면 첫 줄부터 보내진다. 마지막 줄을 보내면 새 줄이 붙지만 그것만으로
  "변경됨"이 되지는 않는다(끝의 빈 줄은 비교에서 뺀다). 스크립트와 파일 연결은 탭마다 따로다.
- 스크롤바 위 마우스 커서: TextField가 칸 전체를 I자 커서로 덮어서 안쪽 스크롤바 위에서도 커서가 안 바뀐다. 스크롤바가 있을
  때만 오른쪽 가장자리(안쪽 여백 10px + 스크롤바 18px)에 `PassThroughCursorRegion`(화살표 커서, 마우스 이벤트는 통과)을
  겹친다. 손잡이는 상자 오른쪽 끝에서 13~20px 안쪽에 있다(측정, 입력 칸 안쪽 여백이 바뀌면 달라지니 다시 잰다). `MouseRegion`은 이벤트를 막아서 스크롤바를 못 끌게 되므로
  쓰지 않는다. 스크롤바 유무는 알림만 믿지 않고 글·크기가 바뀔 때마다 프레임 뒤에 직접 읽는다(글이 짧아지면 알림이 안 온다).
- 끌어넣기: 입력 칸에 텍스트 파일(`SenderFile.textExtensions`: txt, md, cfg, ini, conf, json, yaml, sh 등)을 끌어놓으면 열기와 같이 내용을 불러온다(변경이 있으면 먼저 묻는다). 목록에 없는 형식은 안내만 하고 열지 않는다. 이 앱에서 끌어낸 것(`FlutterDragOut.inProgress`)은 무시한다.
- 테스트의 파일 선택창은 `FileSelectorPlatform.instance`를 가짜로 바꿔서 쓴다 (`test/line_sender_file_test.dart`).

- **특수문자 표시**(`services/special_chars.dart`, `widgets/sender_controller.dart`): 붙여넣은 글의 안 보이는 문자를 **화면에서만** 기호로 그린다 (글은 그대로라 복사·저장·전송에 영향 없음; 대상은 모두 코드 단위 하나라 커서가 어긋나지 않는다).
  특수 공백 `␣`, 폭 없는 문자·BOM·방향 제어·혼자 남은 CR `¦`, 줄 끝 공백 `·`, 탭·둥근 따옴표·긴 줄표는 배경색. 이름 줄의 "특수문자 N개 · 정리"가 ASCII로 바꾸거나 지운다 (줄 끝 공백은 `\` 뒤에 있을 때만 센다). 전송할 때 몰래 바꾸지 않는다.
  **CRLF만** 입력되는 즉시 LF로 바꾼다 (보낼 때의 줄 끝은 칩이, 저장할 때는 파일의 원래 줄바꿈이 정한다). 혼자 있는 CR은 자동으로 바꾸지 않는다 (CR·LF 처리는 보수적으로 — 사용자 요청).

## 관리자 권한 (Windows)

- 설정 창 "관리자 권한" 섹션(Windows만). 로컬 셸(ConPTY)은 앱의 권한을 그대로 물려받고 실행 중인 프로세스의 권한은 못 바꾸므로,
  "관리자 권한으로 다시 시작"은 탭 목록을 저장하고(`SessionsController.saveTabsNow`) `ShellExecuteW(runas)`로 같은 exe를 UAC 상승으로 띄운 뒤
  이 앱을 끝낸다 (`services/elevation.dart`). UAC를 거절하면 그대로 두고 안내만 한다. 이미 관리자면 "관리자 권한으로 실행 중"만 보인다(`IsUserAnAdmin`).
- 관리자로 실행 중이면 창 제목(작업 표시줄·Alt+Tab)에 "(관리자 모드)"가 붙고, 앱 바의 앱 이름 옆(`AppBarTitle`)과 상태 바에 방패 아이콘과 "관리자 모드"가 보인다.
- 새 프로세스는 탭 복원(`restore_tabs`)으로 로컬 셸을 다시 연다. 복원을 꺼 두었으면 빈 창으로 시작한다.
- 알려진 한계: 관리자로 뜬 앱에는 일반 권한 탐색기에서 끌어넣기가 막힌다(Windows UIPI). 자동 테스트로 UAC 흐름은 확인하지 못했다.

## 제목 표시줄과 앱 바

- 공통 규약 title-bar.md를 적용했다: OS 제목 표시줄을 앱 바와 한 색으로 잇고 제목·아이콘을 숨긴다(Windows·macOS, Linux는 그대로). 창은 주 창 하나뿐이다.
  `lib/window/title_bar_style.dart`, `windows/runner/title_bar.*`, `MainFlutterWindow.swift`의 `TitleBarStyle`은 규약 템플릿이라 손대지 않는다. macOS는 실제 Mac에서 미확인.
- 규약과 다른 점: 관리자 모드 표시를 앱 바의 앱 이름 옆에 둔다 — 제목을 숨기면 창 위쪽에서 사라지기 때문(사용자 결정).
- 파일 이름은 앱 바에 보이지 않는다 — 한 창에 여러 탭·파일이 함께 열려 각 칸이 자기 파일 이름을 보인다. 그래서 창 제목도 앱 이름이다.

## 창 위치 (Windows)

- `lib/window/window_placement.dart`: 마지막 창 위치·크기를 `window_placement` 키로 저장하고(물리 픽셀, 최대화 여부 포함) 다시 켤 때 복원한다.
  저장한 모니터가 없어졌거나 화면 밖이면 주 모니터 가운데에 연다. window_manager의 `center`는 커서가 있는 모니터를
  고르고, 모니터마다 배율이 다르면 위치 단위가 어긋나 창이 한쪽으로 쏠리므로 Windows에서는 쓰지 않는다.
  다른 OS는 기존대로 `center: true`.

## xterm2 복사본

- `packages/xterm2`는 pub.dev 5.3.0의 복사본이다. 드래그로 글을 고르는 중 스크롤되면 선택 시작점이 딴 줄로 옮겨가던
  결함을 고쳤다(시작점을 버퍼 칸으로 저장). 자세한 내용은 `packages/xterm2/PATCHES.md`. 원본이 고치면 되돌린다.

## 도움말 모드

- 앱 바의 `?` 버튼(`HelpModeButton`) → `HelpModeController.start`. 켜지면 `HomeScreen`의 `Stack` 맨 위에 `HelpModeOverlay`가 올라와
  화면을 살짝 어둡게 하고(마우스가 올라간 컨트롤만 도려내 밝게) 커서를 `help`(화살표+?)로 바꾼다. 아무 곳이나 클릭하거나 Esc면 끝나며,
  그 클릭·키는 아래로 전달하지 않는다. 창 크기는 고정하지 않는다(박스는 매번 실제 위치를 읽어 따라온다).
- 설명이 필요한 컨트롤은 `child.help(HelpId.x)`(= `HelpTarget`)로 감싸고, 글은 `app_*.arb`의 `help*` 키(첫 줄 이름, 나머지 설명)에 둔다.
  패널뿐 아니라 안의 버튼(탭, 탐색기 헤더·행, LineSender 하단 줄, 상태 바)도 각각 감싼다. 서버 연결 화면(`ConnectPanel`)은 대상이 아니다.
  겹치면 가장 작은(안쪽) 영역이 이긴다. `IndexedStack`이 가린 탭의 컨트롤은 뺀다.
- 다이얼로그가 떠 있으면(`ModalRoute.isCurrent == false`) `?` 버튼이 꺼져 진입할 수 없다. 오버레이는 메인 화면만 덮는다.

## 탭 글(폴더·실행 중 명령)과 셸 통합

- 탭은 두 줄(높이 48)이다. 첫 줄 = `셸이름  폴더이름`(`TabLabels`, `lib/utils/tab_label.dart`; 셸 이름은 `pwsh`처럼 짧게 `primary` 색, 폴더는 집이면 `~`, 겹치면 부모를 붙여 `a/src`),
  둘째 줄 = 실행 중인 명령(`primary` 색) 또는 전체 경로. 폴더를 모르는 탭(SSH·시리얼·셸 통합 없는 셸)은 예전처럼 `tabTitle` 한 줄.
  툴팁에 전체 경로·셸·명령·종료 코드. 탭 앞 표시는 명령이 0.5초 넘게 돌면 스피너, 마지막 명령이 실패(종료 코드 ≠ 0)면 다음 명령까지 빨간 점.
- 탭 앞의 **아이콘 색**(16px; 막대는 아래 밑줄과 이어져 어색해서 없앴다): **탭마다** 다른 색이다 (폴더가 아니라 — 같은 폴더의 셸 여러 개도, 옆 탭끼리도 구분되게). `TabLabels.assignColors`가
  탭 줄이 그릴 때 아직 색이 없는 세션(`TerminalSession.tabColorIndex`)에 번호를 주는데, 가장 적게 쓰인 번호를 고르고 같으면 양옆 탭 색과 색상환에서
  가장 먼 것을 고른다. 한 번 받은 색은 `cd`나 다른 탭이 닫혀도 안 바뀐다. 색상환 16등분, 채도 0.85, 어두운 테마 명도 0.58 / 밝은 테마 0.42
  (`TabLabels.colorFor`). 고른 탭이라고 색을 바꾸지 않는다 (아래 밑줄이 알려 준다). 탭이 16개를 넘으면 색이 겹친다. 재시작하면 순서대로 다시 받는다.
- **탭 이름 직접 짓기**: 탭을 더블클릭하거나 오른쪽 클릭 → "탭 이름 바꾸기". 지은 이름(`TerminalSession.customTitle`)은 첫 줄의 폴더 이름 자리에 보이고(셸 이름·둘째 줄은 그대로),
  비워서 확인하거나 "자동 이름으로"를 고르면 자동 이름(폴더)으로 돌아간다. 저장된 탭 목록에 `title`로 같이 저장되어 다시 켜도 남는다(`SavedTab.title`).
  더블클릭은 `Listener`로 직접 센다 — `InkWell.onDoubleTap`을 쓰면 한 번 클릭으로 탭을 고르는 것이 늦어진다.
- 탭이 화면보다 많으면 탭 줄이 가로로 스크롤된다: 마우스 휠(세로 휠도 가로로 민다), 아래의 얇은 스크롤바, 그리고 탭을 고르거나 새 탭이 열리면
  그 탭이 보이는 곳으로 자동으로 온다(`_EnsureVisible`). 탭은 `ListView.builder`가 아니라 `Row`에 모두 만든다(안 만들어진 탭은 가져올 수 없어서).
- 폴더·명령은 **셸 통합**(`lib/services/shell_integration.dart`)이 알려 준다: 로컬 PowerShell(pwsh·Windows PowerShell)을 띄울 때
  `-NoExit -EncodedCommand`로 스크립트를 넣어(파일 없이 — 실행 정책 회피) 프로필 뒤에 `prompt`와 `PSConsoleHostReadLine`을 감싼다.
  프롬프트마다 OSC 7(폴더), 명령을 받으면 OSC 633;E(명령, `\\`·`\xHH` 이스케이프)와 133;C, 끝나면 133;D;종료코드.
  `TerminalSession`이 `onPrivateOSC`로 받아 `reportedCwd`/`runningCommand`/`commandRunning`/`lastExitCode`로 노출한다 (바뀔 때만 알림).
  명령은 300자까지만 보낸다. 비밀번호가 든 명령이 탭(스크린샷)에 보일 수 있다 — 설정으로 줄이는 것은 아직 없다.
- **bash·Git Bash**도 셸 통합이 있다. 파일 없이 환경 변수로 넣는다: `PROMPT_COMMAND='eval "$__DL_SI"'`와 스크립트가 든 `__DL_SI`
  (`ShellIntegration.environment`). `PROMPT_COMMAND`는 첫 프롬프트에서 불리므로 `.bashrc`/`.bash_profile`(로그인 셸 포함)을 다 읽은 뒤에 걸리고,
  `PS0`(bash 4.4+)로 명령 시작을 알린다(`history 1`로 명령 줄). 프롬프트마다 종료 코드(133;D)·폴더(OSC 7, Git Bash는 `cygpath -m`)를 알리고
  `$?`를 되돌려 놓는다. 기존 `PROMPT_COMMAND`는 이어서 부른다. macOS 기본 bash 3.2는 `PS0`가 없어 폴더만 알린다. 스페이스로 시작하는 명령(앱이 `cd`를 넣을 때)은
  히스토리에 안 남아 직전 명령이 잠깐 보일 수 있다 (0.5초 안에 끝나 스피너는 안 뜬다).
- **WSL**도 같은 bash 스크립트를 쓴다: `wsl.exe`는 `WSLENV`에 이름이 올라 있는 환경 변수만 리눅스로 넘기므로 `PROMPT_COMMAND`·`__DL_SI`를 `WSLENV`에 보탠다.
  폴더는 리눅스 경로(`/home/me`, `/mnt/c/…`) 그대로 탭에 보인다.
- 아직: zsh·cmd는 셸 통합이 없다 (폴더 이름 대신 셸 이름), 명령 숨기기 설정. zsh는 `ZDOTDIR`로 `.zshrc`를 감싸 `precmd`/`preexec`를 거는 방식이 될 텐데,
  이 PC(Windows)에는 zsh가 없어 실제로 돌려 볼 수 없었다. PowerShell 7(pwsh)은 이 PC에 없어 실제로는 확인하지 못했다 (Windows PowerShell 5.1로만).

## Impeller (렌더링 엔진)

- 기본은 **꺼짐**(앱 초기화가 켰을 때보다 1/3 시간). 환경 변수 `DAYLIGHT_IMPELLER=1`(또는 true/on/yes)로 켠다.
- Windows(`windows/runner/main.cpp`)는 `DartProject::set_impeller_switch`, Linux(`linux/runner/main.cc`)의 `main` 맨 앞에서 엔진 생성 전에 `FLUTTER_ENGINE_SWITCHES`/`FLUTTER_ENGINE_SWITCH_1=enable-impeller=true|false`를 설정한다.
  macOS는 Info.plist `FLTEnableImpeller=false`가 기본이고 `MainFlutterWindow.swift`가 같은 환경 변수 방식으로 덮어쓴다(켜는 쪽은 실제 Mac에서 확인하지 못했다).

## 편집기 (SFTP 서버 파일 / 이 PC의 파일, 오른쪽 도킹)

- SSH 탭에서 파일을 우클릭 → "편집" 또는 F4로 연다. 서버에 아무것도 설치하지 않고 SFTP로만 읽고 쓴다. 탭 오른쪽에 도킹되는 칸이고
  (`remote_editor_pane.dart`, `home_screen.dart`의 세 번째 칸), 안에 파일 탭이 있다. 접으면 오른쪽에 좁은 손잡이만 남고 열린 파일은 유지된다.
  더블클릭은 아직 다운로드 그대로다 (편집으로 바꾸는 설정은 다음 단계).
  F4는 탐색기(`SftpPane`)가 자기 `FocusNode`를 가지고 있어야 받는다 — 터미널이 포커스를 쥐고 있어서, 행을 고를 때(`_select`) 탐색기가 포커스를 가져온다 (`test/sftp_pane_keys_test.dart`).
  왼쪽에 줄 번호가 있고, 본문은 줄을 넘기지 않고 가로로 스크롤한다 (줄 번호와 줄이 1:1이 되도록; 둘 다 같은 고정 줄 높이 strut).
- 편집기 칸은 서버에 접속한 SSH 탭에서 **열린 파일이 없어도 늘 펼쳐져 있다** (안내와 "새 파일" 버튼). 사용자가 접었을 때만 오른쪽에 좁은 손잡이만 남는다.
  탭 줄의 + 버튼이나 "새 파일"로 **서버에 아직 없는 새 파일**("제목 없음 N")을 만들어 쓰고, 저장(Ctrl+S)하면 서버 경로를 묻는다 (탐색기가 보는 폴더에 `untitled.txt`를 제안, 상대 경로는 그 폴더 기준).
  이미 있는 경로면 덮어쓸지 묻고, 다른 탭에 열려 있는 경로는 거부한다. "다른 이름으로 저장"(Ctrl+Shift+S)은 열린 파일의 복사본을 서버에 만들고 그 탭이 복사본을 편집한다 (`RemoteText.saveNew`, `RemoteEditorController.saveAs`).
- 구문 강조(`services/syntax_highlight.dart`, `widgets/highlight_controller.dart`): 셸(.sh/.bash/.zshrc 등, 또는 첫 줄 `#!`)과 설정 파일(.conf/.ini/.yaml/.env/.service 등)만 vim처럼 색을 입힌다. 이름이 바뀌면(새 파일을 foo.sh로 저장) 바로 켜진다.
  글은 그대로이고 색만 입히며(`buildTextSpan`), 한글 조합 중 밑줄도 유지한다. 40만 자를 넘으면 강조하지 않는다 (키마다 글 전체를 다시 훑기 때문). 팔레트는 밝은/어두운 테마별로 따로 있다.
- **로컬 셸·시리얼 탭에도 같은 편집기**가 있다 (`LocalFolderSession.editor`, 이 PC의 파일). `RemoteFs`(읽기·쓰기·확인·이름 바꾸기)와 경로 규칙(`pathContext`)만 바꿔 끼운 같은 컨트롤러·화면이다:
  서버는 `SftpRemoteFs`(posix, 임시 파일 후 `rename`), 이 PC는 `LocalFs`(`services/local_fs.dart`, Windows 경로, **파일에 바로 쓴다** — 임시 파일을 바꿔 끼우면 ACL·소유자·권한·하드 링크가 바뀌므로; 수정 시각은 밀리초로 비교).  탭 종류마다 `TerminalSession.editor`가 다르다(없으면 null).
  로컬 탐색기(`LocalFolderPane`)도 우클릭 → 편집 / F4 (자기 `FocusNode`가 행을 고를 때 포커스를 가져온다). 더블클릭은 OS 기본 프로그램으로 여는 그대로다. Windows에서 `C:\a`와 `c:/A`는 같은 파일로 본다 (`pathContext.canonicalize`).
  테스트: 화면 테스트는 디스크 대신 메모리 파일 시스템(`session.editorFs` 훅)을 쓴다 — 위젯 테스트의 가짜 시계 안에서는 실제 파일 입출력이 끝나지 않는다. 디스크 동작은 `LocalFs` 단위 테스트가 본다 (`test/local_editor_test.dart`).
- **끌어놓기로 열기** (`RemoteEditorPane`의 `DropTarget` + `DragTarget<PaneDragData>`, `openDroppedPaths`): 이 앱의 탐색기 행을 끌어놓으면 그 파일을 연다 (서버 탭은 서버 경로를 SFTP로 바로 읽고, 로컬 탭은 이 PC 경로). 폴더는 여러 개 중에 섞여 있으면 건너뛰고, 한 개만 끌었는데 못 열면 이유를 알린다.
  OS 탐색기/Finder에서 끌어온 **이 PC의 파일**은 로컬 탭에서는 바로 열고, **서버 탭에서는 내용을 새 파일("제목 없음")로 열어** 저장할 때 서버 경로를 묻는다 (제안 이름은 원래 파일 이름, 줄바꿈·BOM은 그대로; `RemoteEditorController.openLocalFileAsNew`). 이 앱에서 끌어낸 것은 무시한다 (`FlutterDragOut.inProgress`).
  실제 OS 끌기는 자동 테스트로 확인하지 못했다 (앱 안의 끌기와 `openDroppedPaths`는 테스트한다).
- **찾기·바꾸기** (`state/editor_find.dart`, `widgets/editor_find_bar.dart`): Ctrl+F(⌘F) 찾기, Ctrl+H(⌥⌘F) 바꾸기, F3/Shift+F3(⌘G)·Enter/Shift+Enter 다음·이전, Esc 닫기, 아래 줄의 돋보기 버튼. 지금 보이는 파일이 대상이고 `몇 번째/전체`를 보인다. 대소문자 구분만 있다 (정규식 없음, 목록 보기 없음).
  색칠은 `HighlightController.showMatches`(지금 곳 앞뒤 2000곳까지), 스크롤은 `_EditorFieldState._scrollToMatch`(줄 번호 x 줄 높이, 줄 앞부분 너비 측정). 테스트: `test/editor_find_test.dart`.
- 규칙: **UTF-8 또는 CP949** 텍스트만, 2MB 초과·NUL 바이트(바이너리)·폴더·장치는 거부 (`SenderFile.decode(rejectBinary: true, allowLegacy: true)`; LineSender는 `allowLegacy` 없이 UTF-8만).
  줄바꿈(CRLF)과 BOM은 저장할 때 원래대로 되돌린다. 심볼릭 링크는 실제 경로를 편집한다.
- **CP949** (`services/text_encoding.dart`, 표는 `cp949_table.dart`): 한국어 Windows의 옛 파일(.bat, .ini, CSV)과 옛 서버의 글이 많아서 읽고 쓴다. 외부 패키지 없이 표로 변환한다 (macOS·Linux도 같은 결과).
  표는 Python의 cp949 코덱에서 만든 자동 생성 파일이다 (126 x 190, 유효 17,048자; 다시 만들 일이 없으면 고치지 않는다).
  **UTF-8로 읽다 실패했을 때만 CP949를 시도하고, 읽은 글을 다시 CP949로 바꾼 것이 원본 바이트와 똑같을 때만 받아들인다** (아니면 거부) — 건드리지 않은 부분이 저장해도 바뀌지 않도록. UTF-8 BOM이 있으면 UTF-8이다.
  저장할 때 같은 인코딩으로 되돌린다. CP949에 없는 글자(이모지 등)를 넣고 저장하면 조용히 깨뜨리지 않고 오류로 알리며(`unencodable`), 상태 줄의 인코딩 메뉴에서 UTF-8로 바꾸면 저장된다 (인코딩을 바꾸는 것도 "변경됨"이고, 저장하면 파일이 그 인코딩으로 바뀐다).
  새 파일은 UTF-8이고, 이 PC의 CP949 파일을 서버 탭에 끌어놓으면 CP949 그대로 새 파일로 열린다. 이 PC의 파일 중 CP949가 아닌 다른 인코딩(UTF-16, 일본어 등)은 열지 않는다.
- 저장(`services/remote_text_file.dart`): 저장 직전에 서버 파일의 크기·수정 시각을 다시 확인해 열 때와 다르면 쓰지 않고 충돌로 알린다
  (덮어쓰기 / 서버 버전 불러오기 / 취소). 임시 이름에 쓴 뒤 `rename`하고 권한을 이어받는다 (소유자는 가능할 때만). 폴더에 쓸 수 없으면 파일에 바로 쓴다.
  테스트는 메모리 가짜 `RemoteFs`(`test/helpers/fake_remote_fs.dart`)로 한다.
- 상태는 탭마다 `TerminalSession.editor`(`RemoteEditorController`; SSH는 `SshSessionProvider`, 로컬은 `LocalFolderSession`). 연결이 끊겨도 열린 파일은 남기고, 다른 서버에 접속할 때만 비운다.
  저장하지 않은 변경이 있으면 파일 탭·서버 탭을 닫을 때 묻는다.
- 아직: 설정 창 "편집기" 섹션(더블클릭 동작, `.bak` 백업), 좁은 화면에서 아래로 옮기기, 읽기 전용 파일의 sudo 안내, 그 밖의 언어 강조. 실제 SFTP 서버로 확인하지 못했다
  (`SftpRemoteFs`는 e2e 테스트 없음).

- **LineSender와 편집기 자리 바꾸기**: 편집기 칸 위쪽의 ⇆ 버튼(`RemoteEditorPane.onSwap`) 또는 설정 창 "탐색기·전송" 탭의 "편집기를 터미널 아래에"
  (`SenderPrefs.swapped`, 키 `sender_editor_swapped`, 기본 꺼짐, 모든 탭에 같이 적용). 켜면 편집기가 터미널 아래(높이 `_editorHeight`, 최소 200),
  LineSender가 오른쪽(폭 `_senderWidth`, 최소 300)에 있다. 접으면 터미널 아래에 가로 손잡이(`RemoteEditorHandle(horizontal: true)`)가 남는다.
  접힌 손잡이(세로·가로 모두)에도 ⇆ 버튼이 있어서 접힌 채로 자리를 바꿀 수 있다(접힌 상태는 그대로).
  자리를 바꿀 수 있어서 두 칸은 **제목과 고정 색**으로 구별한다 (`widgets/pane_title.dart`의 `PaneTitle`/`PaneColors`, 팔레트와 상관없이 고정):
  라인 전송기 = 청록(이름 줄 맨 앞의 `라인 전송기` 제목, 아이콘 listBullets — 전송 버튼과 같은 paperPlaneTilt는 테스트가 아이콘으로 버튼을 찾아서 쓰지 않는다; 입력 상자 윤곽선),
  편집기 = 보라(파일 탭 줄 맨 앞의 `편집기` 제목, 탭 줄 위쪽 2px 띠, 접힌 손잡이의 띠와 아이콘).
  두 칸 모두 `GlobalKey`로 옮겨서 자리를 바꿔도 LineSender 글·편집 중인 파일이 그대로다. 크기는 배치마다 따로, 탭마다 기억한다(`TerminalSession.paneSizes`, 지난번 작업을 되살릴 때 같이 돌아온다). 편집기가 없는 탭은 바꾸지 않는다.
  `SenderPrefs`가 트리에 없으면(테스트) ⇆ 버튼이 없고 보통 배치다 (`test/sender_editor_swap_test.dart`).

- **탐색기 접기/펼치기**: 탐색기 헤더 맨 오른쪽의 ◂ 버튼(`PaneHeader.onHide`, SFTP·로컬 폴더 뷰 공통)으로 접으면 왼쪽에 폭 36의 손잡이(`ExplorerHandle`, `home_screen.dart`)만 남고
  그 자리는 터미널(과 아래·오른쪽 칸)이 쓴다. 손잡이의 폴더 버튼으로 다시 펼친다. 상태는 탭마다(`TerminalSession.explorerVisible`)이고, 지난번 작업을 되살릴 때 접힘도 되살린다.
  접으면 탐색기 위젯이 트리에서 빠지므로 행 선택은 사라지지만 폴더 위치는 세션에 남는다 (`test/explorer_collapse_test.dart`).

- **구분선 끌기**(`widgets/pane_divider.dart`, `PaneDivider`; 탐색기·편집기·LineSender 칸 공통)는 이벤트마다 움직인 양을 더하지 않고 **누른 자리에서의 누적 거리**로 크기를 정한다 (`onDragStart`에서 크기를 기억).
  화면이 다시 그려지기 전에 이벤트가 여러 번 오거나 최소·최대 크기에 걸렸다 풀릴 때 구분선이 마우스를 못 따라가던 문제를 없앤다 (`test/pane_divider_test.dart`).

## 터미널 위·아래 줄

- 터미널 위 줄(`TerminalHeader`, `widgets/terminal_bars.dart`): 칸 제목 `터미널`과 연결 끊기 / 셸 종료(`TerminalDisconnectButton`, 연결되어 있을 때만). 시리얼 탭은 자기 도구 줄(`_SerialBar`) 끝에 같은 버튼이 있다. 앱 제목 줄에는 더 이상 없다.
- 터미널 아래 줄(`TerminalFooter`): 기록 중 파일 이름, 이스케이프 제거 스위치, 버퍼 복사·저장, 기록 시작/중지, 기록 파일 위치 열기. 상태 표시줄(`StatusBar`)에는 연결 상태와 관리자 모드만 남았다.

## 연결을 끊어도 탭 내용 유지

- 한 번 연결된 탭은 연결이 끊겨도(사용자가 끊었든, 서버가 닫았든, 시리얼 장치가 뽑혔든) 화면 배치를 그대로 두고 **터미널 자리만** 다시 연결 폼으로 바뀐다
  (SSH: `ConnectPanel(inline: true)`, 제목 "다시 연결", 오류는 폼 안에; 시리얼: `SerialConnectPanel`). 탐색기·편집기·LineSender는 남는다. 로컬 셸은 예전처럼 "다시 시작" 줄.
  처음 연결하기 전에만 접속 폼이 화면 전체다. (예전의 "연결이 끊겼습니다" 대화상자는 없앴다.)
- LineSender의 글·파일 정보는 위젯이 아니라 세션이 들고 있다 (`TerminalSession.senderScript`, `state/sender_script.dart`). 위젯이 다시 만들어져도 남는다.
- 끊을 때는 묻지 않는다(내용이 남으니까). 대신 **닫을 때** 10만 자 이상의 저장하지 않은 내용이 있으면 "저장하지 않고 닫기 / 돌아가서 저장"을 묻는다
  (`widgets/large_content_guard.dart`): 탭을 닫을 때는 LineSender만(편집기 파일은 원래대로 하나씩 묻는다), 앱을 끝낼 때(`didRequestAppExit`)는 모든 탭의
  LineSender와 편집기 파일. 돌아가면 그 탭을 고르고 종료를 취소한다.

## 자동 스크롤 멈춤·재개 (Logcat 방식)

- 터미널과 시리얼 Hex 보기 모두: 새 출력을 따라가다가, 위로 스크롤하거나 터미널 아래 줄의 `follow-toggle` 버튼(⤓)을 누르면 **보던 자리에 멈춘다**.
  맨 아래로 스크롤하거나, 오른쪽 아래의 "맨 아래로 (새 출력 N줄)" 버튼(`JumpToBottomButton`)이나 아래 줄 버튼을 누르면 다시 따라간다. 터미널은 키 입력과
  화면 지우기 단축키로도 다시 따라간다. 멈춘 동안에는 프로그램의 화면 지우기(`watch`, `clear` 출력)가 화면을 끌어내리지 않는다.
- 스크롤백(터미널)·2MB 한도(Hex)가 차서 오래된 줄이 버려지면 그만큼 스크롤 위치를 올려 읽던 글을 그대로 둔다 (맨 위 줄을 보고 있으면 어쩔 수 없이 바뀐다).
- 상태는 `TerminalFollow`(`packages/xterm2`, `PATCHES.md`): 터미널은 `TerminalSession.follow`, Hex는 `SerialSession.hexView.follow`. 새 터미널 화면(다시 연결)은 맨 아래에서 시작한다.

## 시리얼 Hex 보기의 선택·복사

- 보이는 줄만 만든다(`ListView.builder`, 고정 줄 높이, 좁으면 가로 스크롤). 터미널처럼 화면 글자 배율은 받지 않는다.
- **줄 단위** 선택: 클릭, Shift+클릭, 끌기, Ctrl+A(⌘A), Esc로 해제. 고르면 자동 스크롤을 멈춘다. Ctrl+C(⌘C)와 오른쪽 클릭 메뉴로 복사.
- 아래 줄의 복사·저장 버튼은 Hex 보기에서는 Hex가 대상이다(고른 줄, 없으면 전체): 복사는 "화면 그대로" / "Hex 값만", 저장은 덤프 글(.txt) / 원본 바이너리(.bin).
- 상태와 복사 글은 `state/hex_view_controller.dart`. 줄 번호는 받은 순서의 절대 위치/16이라 오래된 바이트를 버려도(`rawOffset`) 선택이 같은 데이터를 가리키고 주소도 이어진다.

## 알려진 한계

- 실제 OS 끌기(Explorer/Finder로 놓기)는 자동 테스트로 확인하지 못했다 — 사람이 직접 눌러 봐야 한다.
  플러그인 쪽도 Windows/Linux는 베타다.
- Windows/Linux에서 큰 파일을 끌어내면, 로컬 사본을 다 받을 때까지 기다려야 끌기가 시작된다.
- "탐색기를 터미널 경로로 이동"은 셸에 `printf`(OSC 7)를 입력해서 경로를 얻는다 — bash/zsh/sh 계열 셸 기준이고,
  입력한 명령이 터미널에 한 줄 보인다.

## 앱 간 연동 (Daylight 앱끼리)

- 실행할 때 공용 등록 파일(`apps.json`, Windows `%APPDATA%\Daylight\`)에 이 앱의 실행 파일 경로와 능력
  `terminal`·`ssh`를 적는다 — `lib/interop/app_registry.dart`(다른 Daylight 앱과 똑같이 둔다).
- 명령줄 `--cwd <폴더>`(또는 `--cwd=<폴더>`)로 불리면 지난번 탭을 되살린 뒤 그 폴더에서 시작하는 로컬 셸 탭을
  하나 더 연다(`parseCwdArg`, `SessionsController.addLocalAt`). daylight-commander 의 `OpenTerminal`이 쓴다 —
  이 인자를 바꾸면 그쪽도 같이 고친다.
- 명령줄 `--ssh user@host:port`(IPv6은 `user@[주소]:port`)로 불리면 그 서버로 가는 SSH 탭을 연다(`parseSshArg`,
  `SessionsController.addSshTo`). 주소록의 같은 서버에 저장한 비밀번호가 있으면 바로 연결하고, 없으면 채워진 폼에서
  묻는다. 비밀번호는 명령줄로 받지 않는다. daylight-s-rack 의 `TerminalLauncher`가 쓴다.
