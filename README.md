# 워크 소환

작업할 때 열어 둔 탐색기 폴더 창들을 **'워크'** 로 저장해 두었다가, 컴퓨터를 껐다 켠 뒤에도 한 번에 다시 띄우는 Windows 프로그램입니다.

- 한 창에 탭으로 묶여 있던 폴더는 탭 묶음 그대로, 화면에 보이던 탭 순서 그대로 열립니다.
- 저장할 때의 창 위치와 크기로 열립니다.
- 워크마다 바탕화면 바로가기를 만들어 두면 창 없이 바로 소환됩니다.

## 필요한 것

- Windows 11 (탐색기 탭이 있는 22H2 이후 버전)
  - Windows 10에서도 실행은 되지만 탭이 없어서 폴더마다 창이 따로 열립니다.
- 따로 설치할 것은 없습니다. Windows에 기본으로 있는 PowerShell 5.1로 돌아갑니다.

## 설치

1. 이 페이지 위쪽의 **Code → Download ZIP** 으로 받습니다.
2. 압축을 **계속 둘 곳**에 풉니다. 예: `D:\Programs\work-summon`
   - 설치는 이 폴더에 있는 프로그램을 그대로 씁니다. 나중에 폴더를 옮기면 다시 설치해야 합니다.
3. 폴더 안의 **`install.cmd`** 를 더블클릭합니다.
   - 바탕화면과 시작 메뉴에 **워크 소환** 바로가기가 생깁니다.
   - "Windows의 PC 보호" 창이 뜨면 **추가 정보 → 실행** 을 누릅니다. 인터넷에서 받은 파일이라 뜨는 확인 창입니다.

`git`을 쓴다면 이렇게 받아도 됩니다.

```powershell
git clone https://github.com/openerai/work-summon.git
```

## 사용법

1. 작업할 폴더들을 탐색기로 열어 둡니다. 함께 볼 폴더는 한 창에 탭으로 묶어 둡니다.
2. **워크 소환** 을 실행하고 **지금 열린 폴더들 저장** 을 눌러 이름을 붙입니다.
   - 그 순간 열려 있는 탐색기 창 전부가 하나의 워크가 됩니다.
3. 다음에 워크를 고르고 **소환** 을 누르거나 더블클릭합니다.

그 밖의 버튼

| 버튼 | 하는 일 |
|---|---|
| 지금 열린 폴더로 갱신 | 고른 워크를 지금 열린 창들로 다시 저장합니다 |
| 폴더 추가 / 폴더 빼기 | 워크에 폴더를 하나씩 넣거나 뺍니다 (추가한 폴더는 따로 창으로 열립니다) |
| 바탕화면 바로가기 | 그 워크만 바로 소환하는 바로가기를 만듭니다 |
| 이름 변경 / 워크 삭제 | 워크 이름을 바꾸거나 지웁니다 |

아래의 **소환할 때 지금 열린 폴더 창은 닫습니다** 를 켜면, 소환하기 전에 열려 있던 탐색기 창을 닫습니다.

연결되지 않은 드라이브처럼 지금 없는 폴더는 건너뛰고, 소환이 끝난 뒤 목록으로 알려 줍니다.

### 명령줄

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File WorkSummon.ps1                # 창 열기
powershell -NoProfile -ExecutionPolicy Bypass -File WorkSummon.ps1 -Summon "이름"  # 창 없이 바로 소환
powershell -NoProfile -ExecutionPolicy Bypass -File WorkSummon.ps1 -Save "이름"    # 창 없이 지금 열린 폴더 저장
```

## 저장 위치

저장한 워크 목록은 프로그램 폴더의 `works.json` 에 들어갑니다. 내 컴퓨터에만 있고 어디로도 보내지 않습니다.
다른 PC로 옮길 때는 이 파일을 같이 복사하면 됩니다.

## 제거

1. 프로그램 폴더의 **`uninstall.cmd`** 를 더블클릭합니다. 이 프로그램이 만든 바로가기만 지웁니다.
2. 완전히 지우려면 프로그램 폴더를 지웁니다. 저장한 워크 목록도 함께 지워집니다.

## 라이선스

글꼴: `fonts/` 의 [Pretendard](https://github.com/orioncactus/pretendard) (Copyright © 2023 Kil Hyung-jin)는 SIL Open Font License 1.1 을 따릅니다. 전문은 [`fonts/OFL.txt`](fonts/OFL.txt) 에 있습니다.

개발 메모는 [`DEVELOPMENT.md`](DEVELOPMENT.md) 에 있습니다.
