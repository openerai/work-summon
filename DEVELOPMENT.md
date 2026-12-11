# 개발 메모

코드는 `WorkSummon.ps1` 한 파일입니다 (PowerShell 5.1 + WPF).

## 파일

| 파일 | 내용 |
|---|---|
| `WorkSummon.ps1` | 프로그램 전부 |
| `install.ps1` / `install.cmd` | 바탕화면·시작 메뉴 바로가기 만들기 |
| `uninstall.ps1` / `uninstall.cmd` | 이 프로그램을 실행하는 바로가기만 지우기 |
| `assets/work-summon.ico` | 바로가기 아이콘 |
| `fonts/` | Pretendard 글꼴 (설치하지 않고 파일을 직접 읽음) |
| `works.json` | 사용자의 워크 목록. 첫 저장 때 생기고 저장소에는 넣지 않음 |

## 인자

| 인자 | 동작 |
|---|---|
| (없음) | 창을 띄운다 |
| `-Summon "이름"` | 창 없이 그 워크를 소환하고 끝낸다 |
| `-Save "이름"` | 창 없이 지금 열린 폴더들을 그 이름으로 저장한다 |
| `-SmokeTest "경로.png"` | 메인 화면을 PNG로, 대화 상자를 `경로.dialog.png`로 저장하고 닫는다 |

## 동작 원리

### 저장
- `Shell.Application` COM의 `Windows()`로 탐색기 탭을 전부 얻는다. 한 창의 탭들은 HWND가 같으므로 같은 `group` 번호를 준다.
- **탭 순서**: `Windows()`는 탭을 '연 순서'로 돌려주므로, 끌어서 옮긴 탭은 화면 순서와 다르다. 그래서 UI 자동화로 창의 탭 줄(`ControlType.Tab` 아래 `TabItem`)을 왼쪽부터 읽고, 탭 이름과 폴더 제목을 맞춰 정렬한다 (`Get-TabStripNames`, `Sort-TabsByScreen`). 못 맞춘 탭은 원래 순서로 뒤에 붙고, 탭 줄을 못 읽으면(탭이 없는 Windows 10 등) 원래 순서를 쓴다. 한 창에 이름이 같은 폴더가 여러 개면 그것들끼리는 순서가 바뀔 수 있다.
- 소환은 저장된 순서대로 탭을 하나씩 만든다. 새 탭(`0xA21B`)은 항상 맨 끝에 붙으므로 저장 순서가 그대로 화면 순서가 된다.
- 폴더마다 `path, title, group, left, top, width, height, max`를 `works.json`에 적는다.
- `group`이 `null`인 폴더(`폴더 추가`로 넣은 것)는 혼자 한 창으로 뜬다.
- `group` 속성이 없는 옛 데이터는 읽을 때 "위치·크기가 같던 창 = 한 창의 탭"으로 추정해 묶는다 (`Import-Works`).

### 소환 (`Invoke-Summon`)
1. 묶음마다 첫 폴더를 `Shell.Open()`으로 열고, 새로 생긴 창(HWND)을 찾는다 (최대 8초).
2. 그 창을 저장된 위치·크기로 옮긴다. 같은 자리에 저장된 창끼리는 32px씩 비켜 놓는다.
3. 나머지 폴더는 그 창에 새 탭을 만들고 (`Add-ExplorerTab`), 새 탭의 COM 객체에 `Navigate2(경로)`.
4. 없는 폴더는 건너뛰고 끝에 목록을 알려 준다.
5. 어느 단계든 실패하면 그 폴더는 따로 창으로 연다.

## 주의할 점

- **탭을 여는 공식 API가 없다.** 창의 자식 `ShellTabWindowClass`에 `WM_COMMAND 0xA21B`(Ctrl+T와 같은 내부 명령)를 보낸다. Windows 업데이트 뒤 탭이 따로 창으로 뜨면 이 값부터 확인한다.
- **P/Invoke에 `$null`을 문자열로 넘기면 빈 문자열이 된다.** 그래서 `FindWindowEx`의 창 제목 인자를 `IntPtr`로 선언했다.
- **탐색기의 보이지 않는 예비 창이 `Windows()` 목록에 섞일 때가 있다.** `IsWindowVisible`로 거른다.
- **창을 닫을 때 COM `Quit()`을 쓰지 않는다.** 창이 숨은 채 남고 다음 소환 때 재사용되어 보이지 않는다. `WM_SYSCOMMAND / SC_CLOSE(0xF060)`를 보낸다. `WM_CLOSE`는 활성 탭 하나만 닫는다.
- 메시지는 `SendMessageTimeout`(2초)으로 보낸다. `SendMessage`는 상대 창이 바쁘면 계속 기다린다.
- `$input`은 PowerShell 예약 변수라 이벤트 핸들러 안에서 `$null`이 된다. 입력란 변수는 `$field`를 쓴다.
- `Invoke-Summon`의 반환에 문자열이 아닌 값이 섞일 수 있어 항상 `Invoke-SummonClean`으로 부른다.
- **`.ps1` 파일은 UTF-8 BOM으로 저장한다.** PowerShell 5.1은 BOM이 없으면 한글을 깨뜨린다. BOM이 빠졌으면:

```powershell
$p='WorkSummon.ps1'; [IO.File]::WriteAllText((Resolve-Path $p),[IO.File]::ReadAllText((Resolve-Path $p),[Text.Encoding]::UTF8),(New-Object Text.UTF8Encoding($true)))
```

## 화면

WPF (XAML 문자열을 `XamlReader.Parse`). 공통 스타일은 `$script:StylesXaml`, 대화 상자는 `Show-WsDialog`(입력 / 확인 / 알림 겸용), 메인 창은 `$script:MainXaml`. 목록 행은 C# 클래스 `WsWorkRow`, `WsFolderRow`에 바인딩한다.
`폴더 추가`의 폴더 선택 창만 Windows 기본(WinForms `FolderBrowserDialog`)이라 밝은 색이다.

## 테스트

실제 워크 목록과 열린 창을 건드리지 않도록 환경 변수 두 개가 있다.

| 환경 변수 | 용도 |
|---|---|
| `WORKSUMMON_DATA` | 다른 워크 목록 파일을 쓴다 |
| `WORKSUMMON_LOG` | 소환 과정을 이 파일에 적는다 |

임시 폴더 몇 개로 테스트 워크를 만들어 `-Summon` → `Shell.Application`으로 HWND·경로·좌표 확인 → 테스트 창은 `SC_CLOSE`로 닫는다. 화면은 `-SmokeTest`로 PNG를 떠서 본다.

`install.ps1`과 `uninstall.ps1`은 `-DesktopDir`, `-StartMenuDir`로 바로가기를 만들 폴더를 바꿀 수 있다. 테스트할 때는 임시 폴더를 준다.

## 남은 일

- 빈 워크를 만들고 폴더를 골라 담는 `새 워크`
- `폴더 추가`로 넣은 폴더를 기존 창의 탭으로 넣기
- 저장할 때 일부 창만 골라 담기
- 모니터 구성이 바뀌어 저장된 좌표가 화면 밖일 때 보정
- 소환 중 진행 표시 (지금은 같은 스레드라 잠깐 멈춘 듯 보임)
- 바로가기로 실행할 때 콘솔 창이 잠깐 깜빡이는 문제
- 폴더 선택 창도 어두운 스타일로
