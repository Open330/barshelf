# BarShelf 설치하고 첫 선반 설정하기

사용 중인 Mac이 지원되는지 확인하고 BarShelf를 처음 열어 자주 볼 위젯 하나를 손이 닿는 곳에 배치합니다.

## 1. Mac 앱 내려받기

macOS 14 이상이 설치된 Apple Silicon Mac이 필요합니다. Apple 메뉴의 **이 Mac에 관하여**에서 칩과 macOS 버전을 확인하세요.

- [최신 공식 릴리스](https://github.com/Open330/barshelf/releases/latest)를 엽니다. GitHub에 다운로드 목록이 나오면 `BarShelf-<버전>-arm64.zip`을 고릅니다.
- ZIP을 검증하려면 열기 전에 아래의 체크섬 절차를 따르세요. 압축을 풀고 **BarShelf.app**을 **응용 프로그램** 폴더로 옮겨 실행합니다. Homebrew를 이미 사용한다면 아래 명령으로 앱을 설치할 수 있습니다.
- 위젯을 만들거나 패키징하는 터미널 작업에는 별도의 CLI 아카이브를 사용합니다. [BarShelf CLI 설치하기](/guides/cli/). [공개 JSON으로 위젯 만들기](/guides/build-a-widget/).

```sh
brew install --cask open330/tap/barshelf
```

### ZIP 다운로드 검증하기 {#verify-download}

같은 릴리스에서 내려받은 앱 ZIP과 `SHA256SUMS`를 같은 폴더에 저장하세요. [홈의 설치 섹션](/#install)에서 공개판에 해당하는 두 파일을 받을 수 있습니다. 다운로드 폴더에 저장했다면 다음과 같이 실행하세요.

```sh
cd ~/Downloads
shasum -a 256 -c --ignore-missing SHA256SUMS
```

앱 ZIP 파일 이름 뒤에 **OK**가 표시되는지 확인합니다. **FAILED**가 표시되거나 파일 이름이 없다면 같은 공식 릴리스에서 ZIP과 체크섬 파일을 다시 받으세요. 검증된 앱도 macOS가 열지 못하게 한다면 경고 메시지와 macOS 버전을 [BarShelf 지원](https://github.com/Open330/barshelf/issues)에 남겨 주세요.

## 2. 선반을 열고 위젯 추가하기

1. 환영 창에서 처음 쓸 위젯을 고릅니다. **추가하고 허용**을 누르면 다음 일정, 날씨, 새 다운로드가 맨 위에 놓입니다. 필요 없는 것은 먼저 끄세요. 단축키와 로그인 시 실행은 나중에도 설정할 수 있습니다.
2. 메뉴 막대의 BarShelf 아이콘을 누릅니다. 아이콘이 화면에 보이지 않으면 **응용 프로그램**에서 **BarShelf**를 다시 열어 선반을 표시합니다.
3. [오늘](/widgets/today/)에서 날짜를 확인하거나 [빠른 선반](/widgets/quick-shelf/)에서 자주 쓰는 바로가기를 엽니다. 카드가 없다면 **⋯ → 위젯 추가…**에서 갤러리를 열고 이름으로 찾습니다.
4. 권한 요청이 나타나면 목적을 읽고 **허용** 또는 **거부**를 선택합니다. BarShelf에 들어 있는 위젯은 설치 창에서, 그 밖의 위젯은 카드에서 묻습니다. 웹 링크에서 BarShelf를 열었다면 앱에서 설치 확인 화면을 확인하세요.

## 3. 자주 쓰는 카드에 쉽게 돌아오기

선반을 연 상태에서 **⋯ → 선반 편집**을 선택하거나 **⌘E**를 누릅니다. 자주 확인하는 카드를 위쪽으로 끌어 놓고 **Esc**를 누르거나 **완료**를 선택합니다. 선반을 닫았다 열어서 카드가 옮겨졌는지 확인하세요. BarShelf 안에서 **⌘F**를 누르면 이름으로 위젯을 찾을 수 있습니다.

카드가 비어 있다면 상태 메시지의 **다시 시도** 또는 **세부사항**을 확인하고 [권한과 문제 해결](/guides/permissions-and-troubleshooting/)을 참고하세요. 다음으로 [집중 시간 설정하기](/guides/focus-session/) 또는 [작업 파일 정리하기](/guides/work-with-files/)를 따라 해 볼 수 있습니다.
