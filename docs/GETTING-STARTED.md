# BarShelf 시작하기

BarShelf를 설치하고, 코드 없이 첫 위젯을 추가하는 안내다. 직접 위젯을 만들고 싶은 사용자를 위한 제작 예제도 아래에 있다.

관련 문서:

- URL로 위젯 설치: [`docs/INSTALLING-WIDGETS.md`](INSTALLING-WIDGETS.md)
- 위젯 제작과 배포: [`docs/PUBLISHING.md`](PUBLISHING.md)
- 위젯 manifest 스펙: [`docs/WIDGET-SPEC.md`](WIDGET-SPEC.md)
- workflow DSL: [`docs/WORKFLOW.md`](WORKFLOW.md)
- Deno 스크립트 런타임: [`docs/SCRIPT-RUNTIME.md`](SCRIPT-RUNTIME.md)

<!-- 스크린샷 자리: 메뉴바에 표시된 BarShelf 아이콘과 열린 팝업 -->

## 설치

전체 설치 방법(릴리스 zip, Gatekeeper 안내, barshelf CLI, 문제 해결)은 [`docs/INSTALL.md`](INSTALL.md)를 따른다. 요약:

### Homebrew

```bash
brew install --cask open330/tap/barshelf
```

설치 후 응용 프로그램 폴더에서 **BarShelf**를 연다. macOS 14 이상, Apple Silicon Mac이 필요하다.

### GitHub Releases

[최신 릴리스](https://github.com/Open330/barshelf/releases/latest)에서 `BarShelf-<버전>-arm64.zip`을 받아 압축을 풀고 **BarShelf.app**을 응용 프로그램 폴더로 옮긴 뒤 연다. 공식 배포 앱은 Developer ID 서명·Apple 공증을 거친다. 경고가 나타나면 [설치 문제 해결](INSTALL.md)을 먼저 확인한다.

## 처음 실행하기

1. 환영 창에서 사용할 기본 위젯을 고른다. 로그인 시 실행과 단축키는 선택 사항이며 나중에도 설정할 수 있다.
2. 메뉴 막대의 **BarShelf 아이콘**을 누른다. Dock에 아이콘이 없어도 메뉴 막대에서 사용할 수 있다.
   아이콘이 보이지 않으면 응용 프로그램 폴더에서 **BarShelf.app을 다시 열어** 선반 창을 표시한다.
3. **시스템(System)**, **오늘(Today)**, **빠른 선반(Quick Shelf)** 기본 위젯을 살펴본다. 모두 권한이나 네트워크 없이 바로 값을 보여 주며, 시스템의 CPU 값은 처음부터 메뉴 막대에 표시된다. 나중에 갤러리에서 추가한 위젯이 파일 접근 등 권한을 요청하면 내용을 확인한 뒤 **허용(Allow)** 또는 **거부(Deny)**를 고른다.
4. 오른쪽 위 **⋯ → 위젯 추가(Add Widget…)**에서 갤러리를 연다. 원하는 위젯을 골라 요구하는 도구와 권한을 확인하고 설치한다. BarShelf에 들어 있는 위젯에는 Deno가 필요 없으며, 직접 만들거나 다른 곳에서 받은 스크립트 위젯에만 필요하다.

위젯이 실패하면 카드의 설명과 **다시 시도(Retry)**를 확인하고, **세부사항(Details)**에서 원래 오류를 볼 수 있다. 권한은 위젯 설정에서 다시 검토할 수 있다. 키매핑·창 제어는 별도 기능으로, [자동화 설정](AUTOMATION.md)의 가져오기 범위와 손쉬운 사용 권한 안내를 따른다.

기본 탐색과 정리는 아래 [기본 조작](#기본-조작)을 참고한다. 터미널이나 개발 환경 없이도 여기까지 사용할 수 있다.

## 개발자를 위한 소스 빌드


이 저장소에서 직접 빌드할 때는 Xcode 툴체인을 명시한다.

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer bash scripts/build_app.sh
open dist/BarShelf.app
```

`scripts/build_app.sh`는 SwiftPM product `barshelf-app`을 release로 빌드하고, `dist/BarShelf.app/Contents/MacOS/barshelf-app` 실행 파일과 `Contents/Info.plist`를 만든 뒤 `widgets/`를 앱 리소스로 복사한다. 같은 빌드에서 `dist/barshelf`와 `dist/bsf` CLI도 생성된다. 개발 중 검증은 다음 명령을 사용한다.

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

## 코드 없이 위젯 만들기: Widget Builder

JSON을 직접 작성하지 않고도 위젯을 만들고 싶다면 in-app **Widget Builder**를 사용한다. BarShelf 창 사이드바의 **Create**(`Command-N`)에서 연다. 팝업의 ⋯ 메뉴 → **Add Widget…** 으로 갤러리를 연 뒤 **Create Widget**을 눌러도 된다.

3단계로 진행한다.

1. **Source** — 데이터 출처를 고른다: 명령 실행(Run a command), 셸 스크립트(Shell script), HTTP JSON, 붙여넣은 JSON(Paste JSON), 폴더 감시(Watch a folder), 고정 텍스트(Static text) 중 하나. 명령은 **Test run**, HTTP는 **Fetch preview**로 출력 구조를 확인할 수 있다.
2. **Display** — 결과를 목록(List), 격자(Grid), 표(Table), 단일 값(Single value), 미터(Meter), 텍스트(Plain text) 중 어떤 모습으로 보여줄지 고른다. JSON이면 감지된 필드를 드롭다운에서 골라 매핑하고, 오른쪽 미리보기 패널에 실제 렌더링 결과가 즉시 반영된다.
3. **Details** — 이름, 아이콘, 페이지, 크기, 고급 새로고침 주기를 정하고 **Create**를 누르면 위젯이 바로 만들어진다.

코드를 한 줄도 쓰지 않고 셸 명령이나 폴더 기반 위젯을 몇 분 안에 만들 수 있는 가장 빠른 경로다. manifest와 workflow JSON을 직접 다루는 방법을 배우고 싶다면 아래 튜토리얼을 계속 읽는다.

<!-- 스크린샷 자리: Widget Builder의 Source / Display / Details 단계 -->

## 3분 위젯: Quick Hello

BarShelf은 개발 중 `./widgets/`를 먼저 보고, 사용자 설치 위젯은 `~/Library/Application Support/barshelf/widgets/`에서 읽는다. 아래 예제는 사용자 설치 경로에 새 위젯을 만든다.

```bash
install_root="$HOME/Library/Application Support/barshelf/widgets/dev.example.quick-hello"
mkdir -p "$install_root"
```

`widget.json`을 만든다.

```bash
cat > "$install_root/widget.json" <<'JSON'
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.example.quick-hello",
  "name": "Quick Hello",
  "version": "0.1.0",
  "icon": "hand.wave",
  "bucket": { "group": "Demo", "order": 11, "size": "S" },
  "entry": { "kind": "exec" },
  "source": {
    "kind": "exec",
    "command": ["./hello.sh"],
    "timeoutMs": 5000,
    "output": "viewtree"
  },
  "refresh": { "onOpen": true, "interval": 60, "staleAfterSec": 30 },
  "permissions": {
    "exec": [
      {
        "command": "./hello.sh",
        "allowedArgs": [[]],
        "maxOutputBytes": 65536,
        "sensitiveOutput": false
      }
    ],
    "network": [],
    "readPaths": [],
    "env": [],
    "keychain": false
  },
  "settings": []
}
JSON
```

실행 파일을 만든다.

```bash
cat > "$install_root/hello.sh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail

now="$(date '+%H:%M:%S')"
second="$(date '+%S')"
progress="$(printf '0.%02d' "$((10#$second))")"

cat <<JSON
{
  "type": "vstack",
  "spacing": 8,
  "children": [
    { "type": "text", "role": "title", "text": "Quick Hello" },
    { "type": "text", "role": "body", "monospacedDigit": true, "text": "Rendered at ${now}" },
    { "type": "progress", "style": "linear", "value": ${progress}, "label": "Minute", "tint": "accent" },
    {
      "type": "button",
      "title": "Copy greeting",
      "icon": "doc.on.doc",
      "action": { "type": "copyText", "value": "Hello from BarShelf at ${now}", "toast": "Copied" }
    }
  ]
}
JSON
SH

chmod +x "$install_root/hello.sh"
```

앱이 실행 중이면 hot reload가 자동으로 반영된다. 팝업을 열고 `Quick Hello` 권한 승인 카드에서 `허용(Allow)`을 누르면 위젯이 실행된다.

<!-- 스크린샷 자리: Quick Hello 위젯 권한 승인 카드 -->
<!-- 스크린샷 자리: Quick Hello 위젯이 렌더링된 상태 -->

## 번들 위젯

갤러리에 올라가는 위젯은 저장소의 `widgets/`에, 작성법을 보여 주는 작은 예제는 `examples/`에 있다. `examples/`의 위젯은 앱에 번들되지 않으며 `barshelf install ./examples/<이름>`으로 설치한다.

| 위젯 | 위치 | 설명 |
| --- | --- | --- |
| Hello | [`examples/hello`](../examples/hello) | `./hello.sh`가 UINode JSON을 stdout으로 출력하는 가장 작은 exec 위젯이다. |
| aas Usage | [Open330/aas](https://github.com/Open330/aas) | `aas usage --json` 결과를 `aas-usage` 내장 adapter로 렌더링한다. |
| OTP Codes | [jiunbae/otpeek](https://github.com/jiunbae/otpeek) | `otpeek list --json`과 `otpeek code <id> --json`을 사용하고 Keychain 주입을 지원한다. |
| Script Clock | [`examples/clock-script`](../examples/clock-script) | Deno TypeScript 런타임과 `sdk/mod.ts`를 사용하는 script 위젯이다. |
| Recent Files | [`widgets/recent-files`](../widgets/recent-files) | `workflow.json`으로 `~/Downloads` 파일 목록, 썸네일, Finder 표시 액션, drag-out을 렌더링한다. |

## 기본 조작

- 메뉴바 아이콘을 클릭하면 팝업이 열린다.
- 좌우 화살표, 하단 점, 두 손가락 가로 스와이프로 페이지를 전환한다. 헤더의 페이지 이름을 누르면 모든 페이지 목록이 나온다.
- 헤더의 ⋯ 메뉴에 선반 편집, 위젯 추가, 메뉴 막대, 독(Dock), BarShelf 열기, 설정, 업데이트 확인, 종료가 있다. 메뉴바 아이콘 우클릭 메뉴도 같은 목록이다.
- `Command-1`부터 `Command-9`까지는 페이지로 바로 이동한다.
- `Command-F` 또는 돋보기 버튼으로 검색을 연다. 0.7.13부터는 헤더 아래 검색 칸(**Search widgets**)을 누르거나 `Command-F`를 누르면 결과가 팝업 위 패널에 뜨고, 선택한 결과는 ↵로 연다.
- `Command-R` 전체 새로고침, `Command-N` 위젯 만들기, `Command-E` 선반 편집, `Command-,` 설정, `Command-Q` 종료. 팝업과 BarShelf 창 어디서나 동작한다.
- 위젯 카드의 설정 버튼(가로 슬라이더 세 줄 아이콘)은 BarShelf 창에서 그 위젯의 설정을 연다. 카드 우클릭 메뉴에서 pin, refresh 등도 쓸 수 있다 (아래 "위젯 관리" 참고).
- `drag.filePath`가 있는 파일 노드는 Finder나 다른 앱으로 드래그할 수 있다.

### 데스크톱·알림 센터 위젯

대부분의 BarShelf 위젯은 macOS 위젯으로도 띄울 수 있다. 다만 다음 위젯은 **위젯** 목록에
나오지 않는다.

- 캘린더나 미리 알림을 읽는 위젯, 비밀번호 보관함을 쓰는 위젯, 민감한 출력을 내는 위젯
  (마지막 화면이 민감하다고 표시된 경우 포함). 이런 내용은 BarShelf 밖으로 내보내지 않는다.
- 꺼 두었거나 아직 허용하지 않은 위젯, 제작자가 데스크톱 표시를 끈 위젯.

갤러리의 위젯 페이지는 앱에 들어 있는 위젯이면 그 위젯의 `widget.json`을 보고 위의 첫 번째
경우(캘린더·미리 알림, 비밀번호 보관함, 민감한 출력)나 제작자가 데스크톱 표시를 끈 경우에
데스크톱 위젯으로 쓸 수 없다고 알려 준다. 다른 곳에서 설치하는 위젯은 목록 정보로 알 수 있는
캘린더·미리 알림만 알려 준다. 이 문구가 없다고 해서 데스크톱 위젯으로 쓸 수 있다는 뜻은 아니다.
꺼 두었거나 아직 허용하지 않은 위젯, 마지막 화면이 민감한 위젯은 설치하고 허용한 뒤 목록에서 확인한다.

데스크톱을 우클릭하거나 알림 센터
아래쪽의 **위젯 편집**에서 **BarShelf**를 찾아 놓은 뒤, 위젯을 우클릭 → **위젯 편집**에서
고른다.

- **위젯:** 보여 줄 BarShelf 위젯.
- **표시할 항목:** 그 위젯에서 보여 줄 부분만 여러 개 고를 수 있다. 사용량 위젯이면 계정
  카드나 Claude·Codex 묶음, System이면 CPU·메모리·디스크 줄, 파일 위젯이면 파일 하나씩이다.
  비워 두면 앞쪽 항목부터 보여 준다.
- **스타일:** 항목을 어떻게 그릴지. **자동**이 기본이고, 내용에 맞춰 고른다.
  - **큰 숫자:** 항목 하나의 값을 크게(예: 97% 남음)와 한 줄 설명, 막대.
  - **미터:** 이름·값·막대 줄. 작은 크기에서는 링 3개.
  - **목록:** 이름·값 줄. 큰 크기에서는 묶음 제목과 한 줄 설명이 붙는다.
  - **격자:** 파일 썸네일과 이름. 썸네일은 BarShelf가 작게 만들어 공유하고, 더 쓰지 않으면 지운다.

작게·중간·크게·아주 크게를 지원하고, 누르면 BarShelf 팝업에서 그 위젯이 열린다. 중간 크기 이상은
머리글의 ↻ 버튼으로 바로 새로고침할 수 있다. 작은 크기는 값이 오래됐을 때 나오는 주황색 시계가 새로고침 버튼이다.

- macOS 위젯은 BarShelf가 마지막으로 읽은 값을 보여 준다. macOS가 위젯 새로고침
  횟수를 제한하므로 일반적인 화면 새로고침은 15분 이상 간격으로 합쳐지며, 즉시 반영을 보장하지 않는다.
- 데스크톱에 배치하는 것만으로 원본 위젯이 계속 실행되지는 않는다. 팝업에서 원본이 있는 페이지를
  열거나 데스크톱 위젯의 새로고침을 누르면 된다. 팝업을 닫아도 계속 읽어 오려면
  원본을 메뉴 막대나 보이는 Dock에 표시한다. 일부 위젯은 자체 백그라운드 새로고침을 지원하며,
  이 경우에도 배터리·백그라운드 정책을 따른다. 위젯 설정의 **데스크톱 위젯 새로고침**에서 이
  동작을 확인할 수 있다.
- 값이 오래되면(위젯 새로고침 간격의 두 배, 최소 30분) 머리글에 주황색 시계와 경과 시간이
  나온다. 최신 값일 때는 시간을 표시하지 않는다.
- 스크롤, 드래그, 위젯 안의 버튼은 동작하지 않는다. 크기마다 보이는 항목 수가 정해져 있다.
- OTP 코드나 클립보드처럼 민감한 위젯은 목록에 나오지 않는다.

### 위젯 관리

**선반 편집**(`Command-E` 또는 ⋯ → Edit Shelf)을 켜면 모든 카드에 끌기 손잡이, 절반 너비/전체 너비 전환, 제거 버튼이 나타난다. 카드를 끌어 순서를 바꾸고, 하단 페이지 점 위에 놓으면 그 페이지로 옮겨진다. Esc나 Done으로 끝낸다.

위젯 카드를 우클릭하면 다음 메뉴가 나온다.

- **Pin**: 위젯을 상단에 고정해 페이지를 넘겨도 계속 보이게 한다 (최대 2개).
- **Settings…**: BarShelf 창에서 그 위젯의 설정을 연다.
- **Disable**: 삭제하지 않고 위젯을 끈다. 새로고침이 멈추고 팝업·메뉴 막대·데스크톱 위젯 어디에도 나오지 않는다. 다시 켜려면 **Enable**을 누른다.
- **Move to Page**: 다른 페이지로 옮기거나 새 페이지 이름을 입력해 만든다.
- **Reveal in Finder**: 위젯이 설치된 디렉터리를 Finder로 연다.
- **Remove**: 확인 후 위젯 디렉터리와 관련 상태(pin, 설정, 새로고침 기록 등)를 모두 삭제한다.

BarShelf 창의 **Shelf**에서는 페이지가 열로 나란히 보인다. 위젯을 끌어 순서를 바꾸거나 다른 페이지로 옮기고, 선택하면 오른쪽 인스펙터에서 설정을 바꾼다. 설정은 바로 반영되며 `Command-Z`로 되돌린다. 인스펙터 맨 위의 **Widget On**(위젯 사용) 스위치를 끄면 위젯이 팝업뿐 아니라 메뉴 막대·데스크톱 위젯 등 모든 곳에서 멈춘다. 카드 우클릭의 **Disable**과 같다.

### 메뉴 막대에 값 표시

System, Battery, Weather처럼 값을 가진 위젯은 메뉴 막대에 그 값을 띄울 수 있다. BarShelf 창의 **Menu Bar** 페이지나 ⋯ → **Menu Bar** 하위 메뉴에서 켠다. 켠 위젯은 BarShelf 아이콘 옆에 글자로 붙거나 따로 자기 아이템이 되며, 팝업이 닫혀 있어도 계속 새로 고친다.

0.7.13부터는 **Menu Bar ▸ Show widgets as**(위젯 표시 방식)에서 **Cluster**(클러스터)를 고를 수 있다. 켠 위젯이 아이콘 옆에 겹친 작은 원형 칩이 되고, 문제가 있는 값에는 빨간 점이 붙는다. 칩에 포인터를 올리면 값이 담긴 알약 모양으로 커지고, 클릭하면 그 자리에서 위젯 카드가 열리며 ← →로 다른 카드로 넘긴다. 값이 경고로 바뀌는 등 변화가 있으면 칩이 차례로 앞으로 나오는데, **Wave when a widget changes**(위젯이 바뀌면 웨이브로 알리기)로 끌 수 있다.
