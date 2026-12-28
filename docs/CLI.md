# barshelf CLI 레퍼런스

`barshelf`는 BarShelf 위젯을 만들고, 검증하고, 패키징하고, 설치하는 독립 CLI다. GUI 앱 없이 동작하며(순수 CLI), 앱과 같은 Core 디코더·설치 파이프라인을 사용한다.

관련 문서:

- 설치 URL 계약: [`docs/INSTALLING-WIDGETS.md`](INSTALLING-WIDGETS.md)
- 배포 워크플로: [`docs/PUBLISHING.md`](PUBLISHING.md)
- 레지스트리 등재: [`docs/REGISTRY.md`](REGISTRY.md)
- manifest 스펙: [`docs/WIDGET-SPEC.md`](WIDGET-SPEC.md)
- 에이전트용 위젯 작성 스펙: [`docs/AGENTS.md`](AGENTS.md) (`barshelf agent-spec`로도 출력)

## 서브커맨드 요약

```
barshelf install <src>                  # GitHub URL / 로컬 위젯 디렉토리 / .zip·.mbw(경로·URL) / 딥링크
barshelf new <name> [--kind exec|workflow|script] [--dir <path>]   # 기본 kind=exec, 기본 dir=./<name>
barshelf validate <path>                # widget.json(+workflow.json 있으면) Core 디코더로 검증, 오류를 파일:필드 단위로 출력
barshelf pack <dir> [-o <name>.mbw]     # zip(.mbw) 생성 + 아카이브에 manifest.sha256 포함(widget.json의 sha256)
barshelf list                           # 설치된 위젯 나열 (id, name, version, kind)
barshelf usage [--days N] [--json]      # 최근 N일(기본 30) 동안 쓴 위젯과 안 쓴 위젯 (이 Mac에서만 센 값)
barshelf dock list|use <profile>|next|previous|restore-apple-dock   # 독 프로필 전환, Apple Dock 복구
barshelf accessibility                  # 손쉬운 사용 권한 허용 도우미를 실행 중인 앱에서 연다
barshelf agent-spec                     # 위젯 작성 스펙(docs/AGENTS.md)을 stdout으로 출력 (LLM 에이전트용)
barshelf upgrade [--check] [--yes] [--restart] [--app <path>]   # CLI와 BarShelf.app을 최신 릴리스로 갱신
barshelf --version / --help
```

`bsf`는 같은 동작을 제공하는 짧은 alias다. 문서와 에이전트 스펙은 명확성을 위해 canonical 명령인 `barshelf`를 사용한다.

| 커맨드 | 인자/옵션 | 동작 |
| --- | --- | --- |
| `barshelf install <src>` | GitHub 저장소 URL, **로컬 위젯 디렉토리**, `.zip`/`.mbw`(로컬 경로 또는 URL), `barshelf://install?...` 딥링크, **로컬 xbar/SwiftBar 플러그인 파일**(`battery.5m.sh`처럼 실행 가능하거나 `#!`로 시작하는 파일. 0.7.56부터는 GitHub에 있는 플러그인의 주소도 됨. 위젯 폴더로 감싸 설치하며, 갱신 주기는 파일 이름에서 가져온다. [`AGENTS.md` §4A](AGENTS.md#4a-xbar--swiftbar-plugins-output-xbar--barshelf-0735)) | R05 URL 설치 계약 그대로 다운로드→추출→탐색→설치. 다이얼로그 없이 권한 요약을 stdout에 출력하고, `--yes`가 없으면 stdin 확인 프롬프트를 띄운다. 파이프 등 비인터랙티브 환경이면 자동 진행하고 요약을 출력한다. |
| `barshelf new <name>` | `--kind exec\|workflow\|script` (기본 `exec`), `--dir <path>` (기본 `./<name>`) | 템플릿에서 새 위젯 디렉터리를 생성하고, 생성 직후 `barshelf validate`를 자동 실행해 green 확인 메시지를 출력한다. |
| `barshelf validate <path>` | 위젯 디렉터리 또는 pack된 `.mbw` 파일 | `widget.json`(그리고 `workflow.json`이 있으면 함께)을 Core 디코더로 검증하고, 오류를 파일:필드 단위로 출력한다. `.mbw`를 받으면 안전 추출 후 검증한다. |
| `barshelf pack <dir>` | `-o <name>.mbw` (출력 파일명) | 위젯 디렉터리를 zip(`.mbw`)으로 패키징하고, 아카이브에 `manifest.sha256`(widget.json의 sha256)을 포함한다. |
| `barshelf list` | — | 설치된 위젯을 id, name, version, kind로 나열한다. |
| `barshelf usage` | `--days N` (1–90, 기본 30), `--json` | 앱이 이 Mac에서만 센 사용 횟수(`~/Library/Application Support/barshelf/usage.json`)를 읽어, 쓴 순서대로 위젯을 나열하고 그 기간에 한 번도 보이거나 쓰이지 않은 위젯을 따로 적는다. 열 이름: `uses`(누름 + 메뉴 막대), `seen`(열린 셸에 보인 횟수), `pressed`(액션 실행), `menubar`(메뉴 막대 클릭·카드 열기). `--json`은 Settings ▸ Privacy와 같은 요약(`UsageSummary`)을 출력한다. 파일을 읽기만 하며 네트워크는 쓰지 않는다. |
| `barshelf dock` | `list`, `use <프로필>`, `next`, `previous`, `restore-apple-dock` | 독 프로필([`docs/DOCK.md`](DOCK.md))을 나열하고 전환한다. `use`는 이름·id·번호를 받아 `barshelf://dock?profile=`로 실행 중인 앱에 전달한다. `restore-apple-dock`은 앱 없이도 숨겨진 Apple Dock을 되돌린다. |
| `barshelf accessibility` | — | 실행 중인 BarShelf에 `barshelf://accessibility`를 보내 손쉬운 사용 권한 허용 도우미를 연다. 키보드 확장([`docs/AUTOMATION.md`](AUTOMATION.md))에 필요한 권한이다. BarShelf를 찾지 못하면 실패한다. |
| `barshelf agent-spec` | — | 위젯 작성 스펙([`docs/AGENTS.md`](AGENTS.md))을 stdout으로 출력한다. LLM 에이전트에게 위젯 제작 계약 전체를 한 번에 넘길 때 쓴다. 개발 체크아웃에서는 디스크의 `docs/AGENTS.md`를, 단독 배포 바이너리에서는 빌드시 내장된 사본을 출력한다(내용 동일). |
| `barshelf upgrade` | `--check`(확인만), `--yes`(확인 프롬프트 생략), `--restart`(앱 재시작), `--app <path>` | CLI(`barshelf`·`bsf`)와 `BarShelf.app`을 최신 GitHub 릴리스로 갱신한다. 자세한 내용은 아래 [자가 업데이트](#자가-업데이트). |
| `barshelf --version` / `barshelf --help` | — | 버전/도움말 출력. |

### new 템플릿 3종

| kind | 템플릿 내용 |
| --- | --- |
| `exec` | hello식 셸 스크립트 + manifest |
| `workflow` | recent-files 축소판 (`workflow.json` 포함) |
| `script` | clock-script 축소판 (`import { barshelf, ui } from "barshelf"`) |

## 출력과 exit 코드

- **exit 0** 성공 / **exit 1** 실패.
- 출력은 사람이 읽는 평문이다(컬러 불필요).
- 오류는 **stderr**로 출력된다.

## 예제 세션

새 위젯을 만들고 검증·패키징해 설치까지 확인하는 흐름:

```bash
# 1. 새 exec 위젯 생성 (생성 직후 validate가 자동 실행된다)
$ barshelf new my-clock
Created widget at ./my-clock (kind: exec)
Validating ./my-clock ... OK

# 2. 수정 후 재검증 — 오류는 파일:필드 단위로 출력된다
$ barshelf validate ./my-clock
my-clock/widget.json: refresh.interval: expected number, found string
$ echo $?
1

# 3. 고치고 다시 검증
$ barshelf validate ./my-clock
OK

# 4. .mbw 아카이브로 패키징
$ barshelf pack ./my-clock -o my-clock.mbw
Packed my-clock.mbw (manifest.sha256 included)

# 5. pack된 .mbw도 validate로 검증할 수 있다
$ barshelf validate my-clock.mbw
OK

# 6. URL 또는 로컬 아카이브로 설치 — 권한 요약을 보여주고 확인을 받는다
$ barshelf install https://github.com/example/barshelf-widgets/tree/main/widgets/clock
Widget: Clock (dev.example.clock) 0.1.0
Permissions: exec ./clock.sh
Install? [y/N] y
Installed to ~/Library/Application Support/barshelf/widgets/dev.example.clock

# 비인터랙티브(파이프/CI)에서는 자동 진행 + 요약 출력, 또는 --yes로 확인 생략
$ barshelf install --yes https://github.com/example/barshelf-widgets

# 7. 설치된 위젯 확인
$ barshelf list
dev.example.clock  Clock  0.1.0  exec
```

메시지 문구는 예시이며 릴리스에 따라 달라질 수 있다. 계약으로 보장되는 것은 서브커맨드·옵션·exit 코드·stderr 오류 출력이다.

`pack`은 `.entry.ts` 같은 숨김 소스·의존 파일을 포함하지만, `.env`·`.env.*`·`.envrc`,
`.npmrc`·`.netrc`·`.pypirc`, `.ssh`·`.aws`·`.azure`·`.gnupg`, `.vscode`·`.idea`·`.claude`·`.codex`,
`.pem`·`.key` 파일과 Git/macOS 메타데이터는 제외하고 제외한 경로를 출력한다.
추가로 `.mcp.json`, `.cursor`·`.gemini`, `.docker`·`.kube`·`.config`, `.pgpass`,
`.yarnrc`·`.yarnrc.yml`·`.pnpmrc`, `.terraform`·`.terraformrc`·Terraform 상태 파일,
`.s3cfg`·`.boto`·`.dev.vars`·`.vault-token`, `.gitconfig`·`.hg`·`.svn` 및 일반적인
셸·도구 기록과 편집기 swap·잠금·백업 파일도 제외한다. `id_rsa`·`id_ed25519`·`id_ecdsa`
같은 표준 개인 키 이름과 `.p12`·`.pfx`·`.p8`·`.jks`·`.keystore`·`.ppk`·`.pkcs12`·`.pkcs8`
키 파일도 제외한다. 알려진 이름·확장자를 대소문자 구분 없이 검사하며 하위 폴더에도 적용한다.
이는 알려진 개인 설정·개발 파일에 대한 제외 규칙이며 모든 비밀 정보를 탐지하는 기능은 아니다.
그 밖의 숨김 코드 모듈(`.entry.ts`, `.lib` 등)은 유지한다. 배포 전 포함할 파일을 검토한다.
배포할 위젯의 비밀 정보는 패키지 대신 승인된 환경 변수나 Keychain에 둔다.
심볼릭 링크는 오류로 알리므로 배포할 일반 파일로 바꿔야 한다. 포장할 복사본도 다시
검증하며, 제외된 파일이 진입 파일이었다면 성공으로 표시하지 않는다.

출력 파일은 위젯 폴더 **밖에** 둔다. 위젯 폴더 안에서 실행할 때는
`barshelf pack . -o ../my-widget.mbw`처럼 지정한다. 폴더, 심볼릭 링크,
위젯 폴더 내부 경로는 출력 대상으로 사용할 수 없으며, 부모 폴더의 심볼릭 링크도
실제 경로로 확인한다. 출력 폴더 밖을 가리키는 정상적인 부모 링크는 사용할 수 있다.
기존 `.mbw` 파일은 포장 내용에서 제외하고 제외 경로에 표시하므로 예전 배포본이
새 배포본 안에 다시 들어가지 않는다. `.mbw` 파일을 위젯 의존 파일로 배포할 수는 없다.
외부 출력 파일은 같은 파일 시스템의 임시 위치에서 완성한 뒤 원자적으로 교체한다.
검증·압축·교체가 실패하면 기존 출력과 위젯 소스는 유지되며 임시 파일은 정리한다.

## 자가 업데이트

`barshelf upgrade`는 CLI와 앱을 **함께** 갱신한다. 둘은 같은 태그로 릴리스되고
`release.sh`는 버전이 갈린 채로 패키징하기를 거부하므로, 한쪽만 올려두면 나중에
설명하기 어려운 상태가 된다.

```bash
barshelf upgrade --check      # 무엇이 나와 있는지만 보고 아무것도 바꾸지 않는다
barshelf upgrade              # 확인 프롬프트 후 갱신
barshelf upgrade --yes --restart
```

```
latest release: 0.2.1  [Open330/barshelf]
  cli  0.2.1 up to date          /Users/june/.local/bin/barshelf, /Users/june/.local/bin/bsf
  app  0.2.0 → 0.2.1             /Applications/BarShelf.app
```

### 무엇을 검사하고, 무엇을 거부하는가

앱의 **Check for Updates…**와 **완전히 같은 코드**(`MenubucketCore`의
`ReleaseFeed` · `CodeSignature` · `UpdateInstaller`)를 쓴다. 터미널과 메뉴가 서로
다른 빌드를 받아들이는 일이 없도록 하기 위해서다.

- 교체 대상은 각자의 **현재 서명**에 앵커된다. 새 빌드는 *교체될 복사본을 서명한
  바로 그 Developer ID 팀*의 서명이어야 한다 — 이 명령을 실행한 `barshelf`를
  서명한 팀이 아니다.
- 앱은 추가로 **번들 ID 일치**와 **Gatekeeper 판정**(공증·실효 포함)까지
  통과해야 한다.
- CLI 바이너리는 Gatekeeper 판정을 쓸 수 없다. 단독 Mach-O는 공증 티켓을
  스테이플할 수 없고 `spctl --assess`는 *"the code is valid but does not seem to
  be an app"*으로 거부한다. 그래서 CLI 쪽 관문은 Developer ID 요구문까지이고,
  공증 실효 여부는 확인하지 않는다.
- `barshelf`와 `bsf`는 **둘 다 검증된 뒤에** 교체된다. 새 `barshelf` 옆에 옛
  `bsf`가 남는 상태를 만들지 않는다.
- 어느 단계에서 실패하든 설치된 복사본은 그대로 남는다.

### 갱신하지 않는 경우

| 상황 | 동작 |
| --- | --- |
| 로컬/ad-hoc 빌드 (`swift build` 산출물 등) | 거부 — 앵커할 릴리스 신원이 없다. |
| Homebrew로 설치된 앱 | `brew upgrade --cask barshelf`를 안내. 스스로 교체하면 brew의 기록과 어긋난다. |
| Homebrew(`open330/tap`의 `barshelf-cli` formula)로 설치된 CLI | `brew upgrade barshelf-cli`를 안내. Cellar의 **파일은 읽기 전용이지만 디렉터리는 쓰기 가능**하므로 교체 자체는 성공한다 — 그래서 brew는 옛 버전을 갖고 있다고 믿는 상태가 되고, 다음 `brew upgrade`/`reinstall`이 업데이트를 조용히 되돌린다. 기본 PATH에서 `<prefix>/bin`이 `~/.local/bin`보다 앞이라 실제로 실행되는 쪽이 이 복사본이다. |
| 설치 위치에 쓰기 권한이 없음 (`/usr/local/bin` 등) | 거부하고 sudo 또는 소유한 디렉터리를 안내. |
| 바이너리 이름이 `barshelf`/`bsf`가 아님 | 거부 — 아카이브 멤버 이름으로 추출하므로 대응시킬 수 없다. |

앱을 갱신해도 **실행 중인 프로세스는 옛 빌드 그대로**다. `--restart`를 주면
종료 후 다시 열고, **정말로 떴는지 확인한다**.

pid가 있다는 건 증거가 아니다. 실제로 겪은 일이다: 제자리 교체 뒤 새 프로세스가
생겨 pid까지 잡혔지만 커널이 끝내 실행을 허용하지 않았고(32KB, `_dyld_start`에서
정지) 업데이터는 성공을 보고한 뒤 옛 빌드를 종료했다. 그 맥에는 하루 동안
BarShelf가 없었다. 이제 앱은 **메뉴바 아이템을 만든 뒤**
`~/Library/Application Support/barshelf/launch-receipt.json`에 영수증을 남기고,
업데이터는 새 영수증이 나타날 때까지 기다린다. 나타나지 않으면 실패로 보고하고
exit 1이다 — 설치 자체는 끝났다는 점도 함께 알린다.

확인에 실패하면 **교체를 되돌린다**. 새 번들 옆에 이전 번들을 숨겨서 보관해
두었다가, 새 빌드가 신고하면 버리고 아니면 되돌린다. 되돌리기까지 실패하면 그
사실도 구분해서 알린다 — 사용자가 할 일이 달라지기 때문이다.

교체 *전에* 시험 실행하는 방식은 이 문제를 못 잡는다. macOS가 거부한 그 복사본은
**목적지 경로 때문에** 거부된 것이라, 같은 번들을 staging 디렉터리에서 띄우면
멀쩡히 뜬다. 살 곳에서 시험해야 한다.

앱의 **Check for Updates…**도 같은 방식이다. 다만 거기서는 확인될 때까지 **옛
빌드를 종료하지 않는다**. 몇 초 동안 메뉴바 아이콘이 두 개 보이는 대신, 새
빌드가 뜨지 못하면 쓰던 앱이 그대로 남아 상황을 알려준다.

### 릴리스 리허설

CLI가 읽을 저장소는 환경 변수로 바꿀 수 있다. `owner/repo` 쌍만 받으므로 피드는
항상 api.github.com으로만 해석된다:

```bash
BARSHELF_UPDATE_REPO="<owner>/<staging-repo>" barshelf upgrade --check
```

앱 쪽 리허설은 [`docs/RELEASING.md`](RELEASING.md#업데이트-리허설)를 본다.

## 앱과의 관계

`barshelf install`은 앱의 설치 파이프라인을 GUI 없이 사용하는 독립 실행 파일이다. 앱 번들 내부 실행 파일(`BarShelf.app/Contents/MacOS/barshelf-app`)에도 headless install 모드가 남아 있지만, 외부 문서와 자동화에서는 CLI인 `barshelf` 또는 alias `bsf`를 사용한다.

## 빌드

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift build --product barshelf
swift run barshelf --help
swift run bsf --help
```

앱 번들 빌드 스크립트(`scripts/build_app.sh`)는 `dist/`에 `barshelf`와 `bsf` 바이너리도 함께 복사한다.
