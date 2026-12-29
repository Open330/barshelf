# BarShelf 위젯 스펙 v0.1

이 문서는 `widgets/<name>/widget.json` 제작자를 위한 v0.1 스펙이다. Manifest는 위젯의 실행 방식, 권한, 새로고침 정책, 버킷 배치를 선언하고, 출력은 UINode JSON view tree로 렌더링된다.

관련 문서:

- 에이전트용 축약 스펙(전체 API 한 파일): [`docs/AGENTS.md`](AGENTS.md) — `barshelf agent-spec`로도 출력
- 시작하기: [`docs/GETTING-STARTED.md`](GETTING-STARTED.md)
- URL 설치: [`docs/INSTALLING-WIDGETS.md`](INSTALLING-WIDGETS.md)
- 위젯 배포: [`docs/PUBLISHING.md`](PUBLISHING.md)
- Workflow DSL: [`docs/WORKFLOW.md`](WORKFLOW.md)
- 스크립트 런타임: [`docs/SCRIPT-RUNTIME.md`](SCRIPT-RUNTIME.md)

스키마:

- Manifest: [`schema/widget-0.1.json`](../schema/widget-0.1.json)
- UINode: [`schema/uinode-0.1.json`](../schema/uinode-0.1.json)
- Workflow: [`schema/workflow-0.1.json`](../schema/workflow-0.1.json), 참조: [`docs/WORKFLOW.md`](WORKFLOW.md)

## Manifest 기본형

```json
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.example.widget",
  "name": "Example",
  "version": "0.1.0",
  "icon": "sparkles",
  "bucket": { "group": "Demo", "order": 10, "size": "M", "pinned": false },
  "entry": { "kind": "exec" },
  "source": {
    "kind": "exec",
    "command": ["example", "--json"],
    "discover": ["$EXAMPLE_BIN", "/opt/homebrew/bin/example", "PATH"],
    "timeoutMs": 20000,
    "output": "viewtree"
  },
  "refresh": {
    "onOpen": true,
    "interval": null,
    "staleAfterSec": 600,
    "deadlineField": null,
    "watchPaths": [],
    "runInBackground": false,
    "popupOnly": false
  },
  "statusItem": { "mode": "none" },
  "permissions": {
    "exec": [
      {
        "command": "example",
        "allowedArgs": [["--json"]],
        "env": ["EXAMPLE_TOKEN"],
        "maxOutputBytes": 1048576,
        "sensitiveOutput": false
      }
    ],
    "network": [],
    "readPaths": [],
    "env": ["EXAMPLE_BIN"],
    "keychain": false
  },
  "settings": []
}
```

## Manifest 필드

| 필드 | 필수 | 설명 |
| --- | --- | --- |
| `$schema` | 아니오 | JSON Schema URL. 권장값은 `https://barshelf.jiun.dev/schema/widget-0.1.json`. |
| `schemaVersion` | 예 | v0.1은 `1`. |
| `id` | 예 | 전역에서 안정적인 위젯 ID. 예: `dev.barshelf.aas-usage`. |
| `name` | 예 | UI에 표시할 위젯 이름. |
| `version` | 아니오 | 위젯 패키지 버전. |
| `minHostVersion` | 아니오 | 이 위젯이 도는 가장 오래된 BarShelf 버전(예: `"0.3.11"`). 그 버전에서 생긴 표현식 함수나 소스 필드를 쓸 때 선언한다. 0.3.11 이상 호스트는 이보다 낮으면 설치를 거부하고 실행 대신 "BarShelf X 이상 필요"를 보여 준다. 그 이전 호스트는 이 필드를 무시한다. |
| `icon` | 예 | 위젯 기본 아이콘 이름. M1은 SF Symbol 스타일 이름을 우선 사용한다. |
| `bucket` | 예 | 팝업 안의 그룹, 정렬, 크기. |
| `entry` | 예 | 실행 엔트리 종류. |
| `source` | exec 위젯은 예 | 실제 데이터/뷰트리 소스. Workflow와 script 위젯은 `entry.main`을 사용한다. |
| `refresh` | 예 | 새로고침 트리거와 캐시 stale 정책. |
| `statusItem` | 아니오 | 메뉴바 status item 표시 정책. |
| `permissions` | 아니오 | exec, env, 파일, storage, notifications, 네트워크, Keychain 권한 선언. |
| `settings` | 아니오 | 설정 UI를 자동 생성하기 위한 선언. 값은 workflow의 `${settings.key}`와 script context로 전달된다. |
| `localizations` | 아니오 | 0.7.5부터 지원하는 표시 문구 번역표. 언어 코드 아래에 원문과 번역을 넣는다. 이름·설정 제목·workflow 표시 템플릿에 적용되며 명령, 액션, 설정 값, 권한은 바꾸지 않는다. |
| `desktop` | 아니오 | macOS 데스크톱 위젯으로 보일 때의 설정(0.6.1). `style`은 사용자가 스타일을 자동으로 둘 때 쓸 레이아웃(`bigValue`, `meters`, `list`, `grid`)이고, `offer: false`면 데스크톱 위젯 목록에 나오지 않는다. 값이 틀려도 위젯을 거부하지 않고 무시한다. |

### 표시 문구 번역 (`localizations`)

```json
{
  "localizations": {
    "ko": {
      "Recent Files": "최근 파일",
      "${count(sources.files.items)} files": "파일 ${count(sources.files.items)}개"
    }
  }
}
```

앱의 표시 언어와 일치하는 지역 코드(예: `ko-KR`), 기본 언어(`ko`) 순서로 찾고,
같은 언어의 지역별 표가 있으면 그 표로 대체한다. 해당 언어의 번역이 없으면 원문을 쓴다.
workflow의 문구는 `${…}`를 계산하기 **전에** 번역하며, 번역이 표현식을 추가·제거·변경하면
그 번역을 무시한다. 표현식 순서는 바꿀 수 있다. 이미 읽어 온 사용자 파일명·본문 등은
번역 대상으로 처리하지 않는다. exec/script 위젯의 출력은 위젯이 직접 현지화한다.
설정 선택지의 표시 제목은 번역해도 저장된 선택지 값과 기본값은 유지된다.

0.7.5부터 workflow는 `widget.locale`에서 앱의 표시 언어(`ko`, `en` 등)를 읽을 수 있다.
변환에서 만드는 상태 이름처럼 고정된 표시 어휘를 분기할 때 사용한다. 사용자·외부 서비스의
데이터나 액션 식별자는 번역하지 않는다. 이 값이 없거나 알 수 없는 언어이면 원문으로
표시하도록 작성하면 이전 호스트에서도 동작한다.

### `bucket`

| 필드 | 설명 |
| --- | --- |
| `group` | 같은 그룹 이름끼리 한 버킷에 모인다. |
| `order` | 그룹 안 정렬 순서. 낮을수록 먼저 보인다. |
| `size` | `XS`, `S`, `M`, `L`. 렌더러가 권장 폭/높이에 매핑한다. |
| `pinned` | `true`이면 최초 설치 상태에서 팝업 상단 pinned 영역에 배치한다. 사용자는 헤더 메뉴에서 토글할 수 있다. |

### `entry`

| `kind` | 동작 |
| --- | --- |
| `exec` | 지원. `source.kind=exec` 명령을 실행한다. |
| `script` | `entry.main`의 script runtime을 JSON-RPC subprocess로 실행한다. |
| `workflow` | `entry.main`의 `workflow.json`을 호스트 WorkflowEngine으로 실행한다. `main`은 필수다. |
| `builtin` | 호스트 내장 위젯을 가리키기 위한 예약 값이다. |

Workflow manifest 예:

```json
{
  "entry": { "kind": "workflow", "main": "workflow.json" }
}
```

Workflow DSL 상세 계약은 [`docs/WORKFLOW.md`](WORKFLOW.md)를 따른다.

### `source`

| 필드 | 설명 |
| --- | --- |
| `kind` | `exec`, `script`, `workflow`, `builtin`. M1 실행 지원은 `exec` 중심이다. |
| `command` | 실행할 argv 전체. 예: `["aas", "usage", "--json"]`. |
| `discover` | 실행 파일 탐색 후보. `$ENV`, `~`, 절대 경로, `PATH`를 사용할 수 있다. 명령을 이름(`gh`)으로 선언했다면 위젯 폴더 안의 파일은 건너뛴다. 위젯에 든 스크립트는 `./gh`처럼 경로로 선언한다(BarShelf 0.7.50+). |
| `timeoutMs` | 명령 타임아웃. 없으면 호스트 기본값을 사용한다. |
| `output` | `viewtree`면 stdout을 UINode로 디코딩한다. `data`면 `adapter`가 UINode로 변환한다. `xbar`(0.7.35)면 stdout을 xbar/SwiftBar 플러그인 텍스트 형식으로 읽는다. 지원하는 파라미터와 지원하지 않는 파라미터는 [`AGENTS.md` §4A](AGENTS.md#4a-xbar--swiftbar-plugins-output-xbar--barshelf-0735)에 있다. |
| `adapter` | `output=data`일 때 사용할 내장 adapter 이름. 예: `aas-usage`, `otpeek`. |

> **셸 스크립트 주의 — `${...}` 금지.** 워크플로 소스의 `command` 문자열은 호스트가
> `${...}` 보간을 먼저 적용한다(예: `${settings.folder}`). 따라서 셸의 파라미터
> 확장 `${var}`·`${var:-default}`를 쓰면 엔진이 표현식으로 해석해 *invalid expression*
> 오류가 난다. `/bin/sh -c` 스크립트에서는 **중괄호 없이** `$var`, 산술 `$((...))`,
> 기본값은 `[ -z "$x" ] && x=0` 형태로, 문자열 자르기는 `sed`로 쓴다. 명령 자체가
> 최종적으로 유효한 **JSON 한 줄**을 stdout으로 내면 workflow가 그걸 파싱한다.
> GUI 앱은 최소 PATH로 뜨므로 하위 도구는 **절대 경로**(`/usr/bin/…`)를 권장한다.

### `refresh`

| 필드 | 설명 |
| --- | --- |
| `onOpen` | 팝업이 열릴 때 stale 여부를 보고 새로고침한다. |
| `interval` | 초 단위 반복 실행 주기. `null`이면 반복 실행하지 않는다. |
| `staleAfterSec` | 마지막 성공 snapshot이 stale로 간주되는 시간. |
| `deadlineField` | v0.1 예약 필드. M1에서는 adapter가 반환하는 `nextRefreshAtMs`가 deadline 새로고침을 대체한다. |
| `watchPaths` | FSEvents 감시 경로 목록. 변경 이벤트는 250ms debounce 후 처리한다. |
| `runInBackground` | 팝업이 닫힌 동안에도 interval 실행을 허용할지 여부. 닫힌 상태에서는 완화된 주기를 사용한다. |
| `popupOnly` | `true`이면 화면에 보이는 `onOpen`과 사용자 수동 Refresh만 허용한다. interval/deadline/watch/wake/event 자동 실행은 차단한다. |

### `statusItem`

메뉴바 승격 정책이다. 승격된 위젯은 BarShelf 마크 옆에 살아 있는 값을 그린다.

```json
{
  "mode": "text",
  "icon": "cpu.fill"
}
```

| 필드 | 설명 |
| --- | --- |
| `mode` | `none`은 메뉴바에 넣지 않는다. `text`는 status label만, `icon`은 아이콘만, `dynamic`은 둘 다. `none`이 아니면 *승격 가능*해져 메뉴바 선택 목록에 오르지만, **사용자가 켜기 전에는 아무것도 표시되지 않는다**. 켜는 곳은 BarShelf 아이콘 우클릭의 **Menu Bar ▸** 또는 위젯 설정의 Menu Bar 섹션이다. |
| `icon` | status item 아이콘(SF Symbol 이름). 없으면 manifest의 `icon`을 쓴다. 사용자가 SF Symbol 이름이나 **이모지**로 덮어쓰거나 아예 끌 수 있다. |
| `label` | 값 앞에 그릴 기본 텍스트(`CPU 23%`의 `CPU`). 워크플로의 `status.prefix`가 이보다 우선하고, 사용자 설정이 둘 다 이긴다. |
| `style` | `inline`은 값 옆에, `stacked`는 값 **위에** 작게 라벨을 둔다(시스템 모니터가 메뉴바 높이에 두 줄을 넣는 방식). `metrics`는 최대 두 개의 독립 metric을 나란히 그리는 전용 status item이다. |
| `presentation` | 작성자 기본 표시값. `showValues`, `showUnits`, `precision`(0–3), `color`(`automatic`/`monochrome`/semantic tint), `width`(`auto`=`digits`자리만큼 폭 예약, 기본 / `fixed`=`valueWidth` 32–120pt / `fit`=글자에 맞춤), `digits`(1–6, 기본 2), `alignment`(행 정렬), `numberAlignment`(`right` 기본: 마지막 자리·단위 고정 / `left`: 라벨과 왼쪽 맞춤), `weight`, `size`, stable metric id의 `metricOrder`, `metricOverrides`를 둔다. 사용자 설정과 각 refresh의 status.presentation이 더 우선한다. |
| `profiles` | 0.7.13부터. `true`면 `status.metrics`의 각 항목을 별도 프로필(계정, 호스트 등)로 본다. 메뉴 막대를 **클러스터**로 표시할 때 프로필마다 칩이 하나씩 생기고, 칩 이름은 metric의 `label`이다(최대 8개). 텍스트·항목 표시에서는 아무것도 바뀌지 않는다. |
| `labelFrom` | 스키마 호환용. 현재 런타임은 읽지 않는다. |
| `tooltipFrom` | 스키마 호환용. 현재 런타임은 읽지 않는다. |

표시 규칙:

- structured metric은 `id`, `number`, `format`, `unit`, `precision`을 사용할 수 있다.
  `format`은 `decimal`, `percent`(0–100), `bytes`, `bytesPerSecond`이고 byte는 SI 1000 단위다.
  `number: null`은 알 수 없는 값이며 0으로 바뀌지 않는다. `value`는 텍스트 상태에 쓴다.
- 기본값 우선순위는 사용자 설정 → render/workflow `status.presentation` →
  manifest `statusItem.presentation`이다. 따라서 CPU, RAM, Power처럼 한 위젯의
  여러 측정값도 사용자가 숨김·순서·라벨·tint를 독립적으로 고를 수 있다.

- 메뉴바에 나오는 글자는 위젯이 이미 계산하는 값이다 — workflow의 `status.label`,
  script의 `host.render` status. 그래서 `labelFrom`/`tooltipFrom`으로 고를 것이
  남지 않는다.
- `status.label`은 `view`와 같은 컨텍스트에서 평가되므로 **`settings.*`를 읽을 수
  있다**. 작성자가 manifest에 `settings`를 노출하면 사용자가 메뉴바 표시 내용을
  직접 고를 수 있다 — 번들 `system`/`sensors` 위젯이 그 예다. 자세한 패턴은
  [`WORKFLOW.md`의 메뉴바 승격](WORKFLOW.md#메뉴바-승격).
- label을 가진 위젯들은 BarShelf 마크와 **status item 하나를 공유**한다
  (`✦ 42% · 61% · 58°`). BarShelf 창의 메뉴 막대 페이지나 위젯 설정에서 자기
  아이템으로 분리할 수 있다. `icon` 모드는 아이콘을 글자 줄에 섞을 수 없으므로 항상 자기 아이템을 쓴다.
- 공유 스트립의 좌우 순서는 BarShelf 창 메뉴 막대 페이지의 ← → 버튼(또는 위젯
  설정 Menu Bar 탭의 Move Left / Move Right)으로 바꾼다. 자기 아이템을 쓰는 위젯은 macOS가 제공하는 ⌘-드래그로 옮긴다.
- 0.7.13부터: BarShelf 창 ▸ **Menu Bar** ▸ **Show widgets as: Cluster**(위젯 표시 방식: 클러스터)를 고르면 승격된 위젯이 BarShelf
  아이콘 옆에 겹친 작은 원형 칩으로 그려진다. 포인터를 올리면 펼쳐지고, 잠시
  머무르면 값이 보이며, 클릭하면 위젯의 클릭 동작(기본: 카드)이 그 칩에서 열린다.
  칩에는 percent metric의 비율이 링으로, `danger` tint가 빨간 점으로 나타난다.
- 최대 5개까지 승격된다. 이 상한은 그리기 전에 적용되므로, 넘친 위젯이 보이지도 않으면서 닫힌 팝업 폴링 면제를 들고 있는 일은 없다. label은 한 줄로 합쳐 14자에서 자른다.
- 작성자가 `mode`를 선언해도 그것만으로 켜지지 않는다. 업데이트가 사용자의 메뉴바를 말없이 차지하고 배터리를 더 쓰게 만들지 않기 위해서다.
- 승격된 위젯은 팝업이 닫혀 있어도 자기 `refresh.interval`로 계속 돈다.
  `runInBackground` 요구와 5초/60초 하한을 면제받고(고유 하한 1초), 앱 설정의
  "닫혀 있을 때 일시정지"에는 여전히 걸린다. 그때 멈춘 값은 메뉴바에서 흐리게
  표시된다 — 멈춘 숫자가 실시간인 척하지 않게 하기 위해서다.

### `permissions`

| 필드 | 설명 |
| --- | --- |
| `exec` | 위젯이 실행할 수 있는 명령 allowlist. `source.command`와 선언적 `run` 액션이 이 목록과 매칭되어야 한다. |
| `network` | 예약. 네트워크 접근 선언용 배열. |
| `readPaths` | 파일 접근의 유일한 정식 권한 선언. `fs.directory`, 파일 썸네일·드래그·열기/Finder 표시가 접근할 수 있는 루트 경로 배열이다. `fs.directory` 목록과 `watch: true` 감시는 승인된 디렉터리 핸들에 묶여 심볼릭 링크 교체로 다른 위치를 가리킬 수 없다. |
| `storage` | script storage quota와 secret 허용 여부 선언. 스키마의 정식 형식은 `{ "maxBytes": 1048576, "secrets": false }`다. |
| `system` | workflow `system` source가 읽을 수 있는 측정 그룹 배열: `cpu`, `memory`, `disk`, `sensors`, `network`, `processes`. 선언하지 않은 그룹을 읽으면 refresh가 실패한다. 서브프로세스도 파일 접근도 없으므로 `exec`/`readPaths`는 필요 없다. `processes`는 source의 `metrics`에 이름을 적었을 때만 샘플링한다. |
| `reminders` | BarShelf 0.7.48+. `true`이면 workflow `reminders` source가 끝내지 않은 미리 알림을 EventKit으로 읽는다. macOS는 카드가 열려 있거나 카드의 `refresh` 버튼을 눌렀을 때 한 번 묻는다. 출력은 `{ count, items: [{ title, kind, date, time }] }`이고, 위젯은 민감 위젯으로 취급된다(출력 로그·렌더 캐시 없음). |
| `calendar` | BarShelf 0.7.48+. `true`이면 workflow `calendar` source가 다가오는 일정 중 가장 먼저 시작하는(진행 중 포함) 일정 하나를 EventKit으로 읽는다. macOS는 카드가 열려 있거나 카드의 `refresh` 버튼을 눌렀을 때 한 번 묻는다. 위젯은 민감 위젯으로 취급된다. |
| `notifications` | `true`이면 script 런타임의 `host.notify.show` 요청을 허용한다. |
| `quitApps` | `true`이면 `quitApp` 액션을 허용한다. 앱 실행(`openApp`)은 권한이 필요 없지만, 종료는 작업을 잃을 수 있으므로 선언하고 다른 권한과 함께 승인받아야 한다. 승인 후에도 종료할 때마다 사용자에게 묻는다. |
| `env` | 호스트가 읽거나 source 명령 탐색에 사용할 수 있는 환경 변수 이름. |
| `keychain` | Keychain 조회 허용 여부. otpeek vault password 주입에 사용한다. |

이전 초안의 `permissions.files` 형식은 런타임에서 구현된 적이 없으며 이제
명시적으로 거부된다. 파일 읽기 권한은 반드시 `permissions.readPaths`로 선언한다.

`permissions.exec[]`:

| 필드 | 설명 |
| --- | --- |
| `command` | 허용할 실행 파일 이름. 예: `aas`, `otpeek`. |
| `allowedArgs` | 허용할 argv tail 패턴 목록. 각 항목은 문자열 배열이고, `"*"`는 정확히 인자 1개를 매칭한다. |
| `env` | 이 명령에 주입할 수 있는 환경 변수 이름. |
| `maxOutputBytes` | stdout 최대 바이트 수. 초과 시 실패 처리한다. |
| `sensitiveOutput` | `true`면 stdout 로그와 디스크 캐시 저장을 금지한다. |
| `purpose` | 이 명령이 하는 일을 짧게 쓴 문구(예: "배터리 잔량 읽기"). 권한 요청에 명령줄 대신 보이고, 정확한 명령은 "자세히"에 들어간다. `localizations`로 번역하며 권한 해시에는 들어가지 않는다. |

예:

```json
{
  "command": "otpeek",
  "allowedArgs": [["list", "--json"], ["code", "*", "--json"]],
  "env": ["OTPEEK_VAULT_PASSWORD"],
  "maxOutputBytes": 1048576,
  "sensitiveOutput": true
}
```

### `settings`

설정 선언은 BarShelf 창 인스펙터의 General 탭 입력 항목으로 자동 변환된다 (카드의 설정 버튼이나 우클릭 ▸ Settings…로 연다). 바꾸면 바로 저장된다. 저장된 값은 App Support에 유지되고, workflow에서는 `${settings.key}` 보간으로, script 위젯에서는 runtime context로 전달된다.

```json
[
  { "key": "limit", "title": "Maximum accounts", "type": "integer", "default": 6, "min": 1, "max": 12 },
  { "key": "favoritesOnly", "title": "Favorites only", "type": "boolean", "default": true },
  { "key": "folder", "title": "Folder", "type": "directory", "default": "~/Downloads", "permission": "recent-folder" },
  { "key": "viewMode", "title": "View mode", "type": "enum", "default": "grid", "options": ["grid", "list"] }
]
```

지원 타입은 `string`, `integer`, `boolean`, `enum`, `directory`다. `number`, `select`, `path`는 기존 manifest 호환을 위해 계속 디코딩할 수 있다.

`secret`(0.7.56)은 xbar·SwiftBar 플러그인 위젯(`source.output: "xbar"`)에만 쓰는 비밀번호·토큰 입력이다. 값은 설정 파일이나 내보내기에 들어가지 않고 키체인에 저장되며, 그 플러그인의 환경 변수로만 전달된다. `secret` 설정이 있는 위젯은 민감한 위젯으로 다룬다. 다른 위젯에는 저절로 전달되지 않지만, `permissions.keychain`이 있는 스크립트 위젯은 자기 키체인 값을 읽는 `host.secret.get`으로 읽을 수 있다.

`string` 설정의 `lookup`은 호스트가 주는 입력 도우미다. `"place"`는 도시 검색으로 장소 이름과 `lat`/`lon` 설정을 함께 채운다. `"app"`(0.7.47)은 앱 선택기(열린 앱, 설치된 앱, 응용 프로그램 폴더)를 보여 주고 고른 앱의 번들 ID를 저장한다. 이를 쓰는 위젯은 `minHostVersion`을 `0.7.47` 이상으로 선언한다. `"labelKey"`에 다른 문자열 설정의 키를 주면 그 설정이 앱의 표시 이름이 된다. 비워 두면 고른 앱의 이름을 앱 언어로 보여 주고(메모), 설정 화면은 그 설정을 선택기 아래 "사용자 지정 이름"으로만 보여 준다. 같은 `labelKey`는 `directory` 설정(Finder가 보여 주는 폴더 이름, 다운로드)과 웹사이트 주소 설정(호스트, github.com)에도 쓸 수 있다. 이때 이름 설정의 기본값은 비워 둔다. `lookup`을 모르는 호스트는 일반 텍스트 필드를 보여 준다.

## 팝업 UX 계약

| 기능 | 계약 |
| --- | --- |
| Pin | `bucket.pinned: true`이면 위젯은 최초 상태에서 모든 페이지 상단의 pinned 영역에 들어간다. 사용자가 카드 우클릭 메뉴에서 pin을 토글하면 저장된 사용자 설정이 manifest 기본값보다 우선한다. Pinned 영역은 최대 2행을 목표로 한다. |
| Search | 팝업에서 `Command-F` 또는 타이핑 시작으로 검색 오버레이를 연다. 현재 snapshot 기준으로 위젯 이름, UINode `text`, 안정적 `id`를 매칭한다. 위/아래로 결과를 이동하고 Enter는 해당 노드의 action이 있으면 실행한다. |
| Settings | `settings[]` 선언으로 자동 폼을 만든다. 값 변경은 위젯 reload에 반영되고 workflow의 `${settings.key}` 보간에 사용된다. |
| Drag-out | UINode에 `drag: { "filePath": "/path/to/file" }`가 있으면 Finder와 다른 앱으로 파일을 드래그할 수 있다. |

## UINode 공통 필드

모든 노드는 다음 공통 필드를 가질 수 있다.

```json
{
  "id": "stable-row-id",
  "type": "text",
  "hidden": false,
  "accessibilityLabel": "Usage 72 percent",
  "accessibility": {
    "label": "Usage",
    "hint": "Shows current account usage",
    "value": "72 percent"
  },
  "style": {
    "padding": { "horizontal": 10, "vertical": 8 },
    "spacing": 8,
    "width": "fill",
    "height": 24,
    "alignment": "leading",
    "background": "secondary",
    "foreground": "primary"
  },
  "drag": { "filePath": "/Users/me/Downloads/report.pdf" }
}
```

반복 row/tile에는 안정적인 `id`를 권장한다. 호스트는 identity와 액션 routing에 이 값을 사용할 수 있다.

`menuBarCard`(0.7.46)는 메뉴 막대 항목이 여는 카드에서의 표시를 정한다. `"only"`면 그 카드에만, `"hide"`면 그 카드를 뺀 모든 곳(팝업 페이지, 고정 영역, Dock)에 그린다. 비어 있거나 없으면 양쪽 모두에 그린다. 페이지에는 짧은 카드를 두고 모든 값은 메뉴 막대 카드에서 보여 줄 때 쓴다(System 위젯의 "CPU와 메모리" 카드). 검색과 데스크톱 위젯은 페이지 쪽 트리를 본다. 뷰의 루트 노드에 붙인 `menuBarCard`는 무시된다(루트는 늘 그린다). 이 필드를 쓰는 위젯은 `minHostVersion`을 `0.7.46` 이상으로 선언해야 한다.

`desktopRole`(0.6.1)은 데스크톱 위젯에서 이 노드가 무엇인지 알려 준다. 팝업은 무시한다.

- `item`: 사용자가 고를 수 있는 항목 하나. 하나라도 있으면 표시한 노드만 항목이 된다.
- `title`, `subtitle`, `value`, `detail`, `status`: 그 칸에 이 노드의 첫 텍스트를 쓴다.
- `hide`: 데스크톱 위젯에서 빼고, 공유 폴더에도 쓰지 않는다.
`drag.filePath`는 파일 row/tile 같은 반복 노드에 붙이면 가장 자연스럽다.

### 접근성 (`accessibilityLabel`)

`accessibilityLabel`은 모든 노드에 붙일 수 있는 옵셔널 문자열로, 그 노드의 VoiceOver 라벨을
명시적으로 지정한다. 지정하지 않으면 호스트의 기본 동작이 유지된다 — 순수 장식용 심볼은
VoiceOver에서 숨겨지고, 파일 썸네일은 파일명으로 읽힌다.

의미가 있는데 텍스트가 없는 요소(아이콘 버튼, 상태 심볼, 진행률 링 등)에 붙이면 좋다.

```json
{
  "type": "button",
  "icon": "trash",
  "accessibilityLabel": "Delete download",
  "action": { "type": "run", "command": ["rm", "/tmp/x"] }
}
```

```json
{
  "type": "image",
  "source": { "kind": "sfSymbol", "name": "wifi.slash" },
  "tint": "danger",
  "accessibilityLabel": "Offline"
}
```

라벨은 사람이 화면을 보지 않고도 이해할 수 있는 짧은 명사구가 좋다("Delete download",
"72% used"). 장식용 요소에는 굳이 붙이지 않는다.

`image` 노드는 VoiceOver에 이미지(AXImage)로 읽힌다. 라벨이 없으면 보이는 것이 이름이
된다 — SF Symbol은 심볼 이름, `brand`는 브랜드 이름(Claude, Codex), `monogram`과 `url`은
모노그램 글자. 바로 옆 텍스트가 이미 같은 것을 말하는 아이콘(섹션 제목이 "Claude"인 행마다
붙은 Claude 마크 등)에는 빈 라벨 `"accessibilityLabel": ""`을 붙여 장식으로 표시한다.
VoiceOver가 같은 이름을 두 번 읽지 않도록 그 이미지는 접근성 트리에서 빠진다.

```json
{
  "type": "image",
  "source": { "kind": "brand", "name": "claude" },
  "accessibilityLabel": ""
}
```

## UINode 노드 예제

### `vstack`, `hstack`, `zstack`, `scroll`, `divider`, `spacer`

```json
{
  "type": "vstack",
  "spacing": 8,
  "children": [
    {
      "type": "hstack",
      "spacing": 6,
      "children": [
        { "type": "text", "role": "title", "text": "Agents" },
        { "type": "spacer" },
        { "type": "badge", "text": "Live", "tone": "good" }
      ]
    },
    { "type": "divider" },
    {
      "type": "scroll",
      "axis": "vertical",
      "child": { "type": "text", "text": "Scrollable content" }
    }
  ]
}
```

카드 안에서 텍스트·`spacer`·텍스트만으로 된 `hstack`(앞에 이미지 하나는 허용)은 한 줄에 다 들어가지 않으면 값을 이름 아래로 내린다. 값은 잘리지 않는다. 기본 글자 크기에서는 값을 온전히 두고도 이름이 줄의 절반 이상을 차지할 수 있으면 한 줄로 두고 이름만 줄인다(긴 미리 알림 제목 옆의 "내일"). 단, 기본 글자 크기에서 이름이나 값에 `lineLimit: 1`이 있는 줄(목록의 컨테이너, 프로세스, 기기 같은)은 목록이 고르게 보이도록 예전처럼 한 줄로 두고 잘라 보인다. 값이 이름 아래로 내려가길 원하는 목록(미리 알림의 마감일)은 값에 `lineLimit`을 두지 않는다. 크게·아주 크게에서는 `lineLimit`과 상관없이 값을 내린다. 버튼, `action`, `drag`, 두 번째 `spacer`, 숨긴 자식, 직접 지정한 `alignment`가 있는 줄은 이 규칙을 쓰지 않는다.

텍스트가 줄바꿈될 때 숫자와 단위는 떨어지지 않는다. 숫자 뒤의 공백 다음에 글자나 단위 기호(`°`, `%`, `µ`)가 오면("3 h", "2.4 MB", "20 seconds") 그 공백에서 줄을 바꾸지 않고, 월 이름과 날짜("Nov 28")도 붙여 두며, " · " 구분자가 줄의 맨 앞에 오지 않는다. 한국어는 단어 사이에서만 줄을 바꾼다("3시간 10분", "초미세먼지"는 음절 사이에서 끊기지 않는다). 위젯이 쓴 텍스트와 VoiceOver가 읽는 내용은 그대로다.

설명 문장(오류 설명, 안내, 요약)에는 `lineLimit`을 두지 않는다. 큰 글자 크기와 반폭 카드에서 문장이 잘리기 때문이다. `lineLimit`은 목록의 이름처럼 잘려도 되는 짧은 라벨에만 쓴다.

버튼과 `spacer`만으로 된 줄은 모든 글자 크기에서 버튼 이름을 줄이지 않는다. 한 줄에 다 들어가면 나란히 두고, 아니면 버튼을 위아래로 쌓는다(양쪽에 `spacer`가 있으면 가운데, 앞에만 있으면 오른쪽 정렬, `spacer`가 없으면 부모의 정렬을 따른다). 텍스트 옆에 버튼이 있거나 줄이나 그 일부에 `action`이 있는 `hstack`(텍스트·이미지·`badge`·버튼·`spacer`로만 된 줄)은 모든 글자 크기에서 단어 중간에서 줄바꿈하지 않는다. 한 줄에 다 들어가면 그대로 두고, 단어가 모두 온전히 들어가면 첫 `spacer` 앞의 텍스트만 단어 사이에서 줄바꿈하고 뒤의 값과 버튼은 한 줄로 둔다. 그것도 안 되면 첫 `spacer` 뒤의 부분(값, 버튼)을 이름 아래로 내린다. 앞의 이미지 하나는 옆에 남는다. 이름 텍스트가 `lineLimit: 1`인 줄(목록의 프로세스, 파일 같은)은 목록이 고르게 보이도록 예전처럼 한 줄로 두고 잘라 보인다.

첫 자식이 `empty`인 `vstack`(오류·빈 상태)은 그 아래의 설명 줄과 버튼도 `empty`처럼 가운데 맞춘다.

### `text`

```json
{
  "type": "text",
  "text": "72",
  "role": "title",
  "size": 40,
  "fill": "accent",
  "monospacedDigit": true,
  "lineLimit": 1
}
```

`role` 권장값은 `title`, `body`, `caption`, `code`, `label`이다. `code`와 숫자 UI에는 `monospacedDigit`를 같이 쓰면 흔들림이 적다.

- `size` — 폰트 포인트 크기를 지정해 role 기본값을 덮어쓴다. 네이티브 위젯식 **큰 숫자/헤드라인**에 쓴다(예: 배터리 `80%`, 캘린더 날짜).
- `fill` — 시맨틱 컬러를 주면 텍스트를 **채워진 원 위에 흰 글자**로 그린다(예: 캘린더의 오늘 강조). `foreground` 대신 대비색이 자동 적용된다.
- `foreground` — 문자열 필드라 `${if(...)}`로 상태색을 넣을 수 있다.

### `image`

```json
{
  "type": "image",
  "source": { "kind": "sfSymbol", "name": "key.fill" },
  "size": 18,
  "tint": "secondary"
}
```

`source.kind`는 `sfSymbol`, `fileIcon`, `fileThumbnail`, `url`, `brand`, `monogram`을 사용할 수 있다.

`sfSymbol` 이미지의 `height`는 심볼을 그리는 상자의 높이(pt)다. 글리프 크기를 정하는 `size`와 다르다. 모양이 다른 심볼(해, 구름, 눈)을 한 줄에 늘어놓을 때 같은 높이를 주면 아래 글자의 위치가 맞는다. 카드 글자 크기 단계만큼 함께 커진다. 0 이하, 200 초과, 숫자가 아닌 값은 무시한다. `width`(0.7.47)는 같은 상자의 너비다. 목록의 행마다 폭이 다른 심볼(창, 캘린더, 별)을 앞에 둘 때 같은 너비를 주면 뒤의 글자가 같은 x에서 시작한다. 규칙은 `height`와 같다. 숫자가 아닌 `height`·`width`(예: `"fill"`)는 뷰 트리를 실패시키지 않고 무시한다. `width`를 쓰는 위젯은 `minHostVersion`을 `0.7.47` 이상으로 선언한다.

파일 썸네일은 호스트 썸네일 서비스가 해석한다. `fileThumbnail`은 캐시 무효화를 위해 `path`와 `modifiedAt`을 함께 제공한다. 이 경로는 반드시 승인된 `permissions.readPaths` 안에 있어야 한다.

```json
{
  "type": "image",
  "source": {
    "kind": "fileThumbnail",
    "path": "/Users/me/Downloads/report.pdf",
    "modifiedAt": 1783442400000
  },
  "size": 54
}
```

### `list`

```json
{
  "type": "list",
  "spacing": 2,
  "items": [
    {
      "id": "row-1",
      "type": "hstack",
      "children": [
        { "type": "text", "text": "First item" },
        { "type": "spacer" },
        { "type": "badge", "text": "OK", "tone": "good" }
      ]
    }
  ]
}
```

`searchPlaceholder`를 지정하면 호스트가 보이는 텍스트를 기준으로 로컬 검색 필드를 제공한다.

### `grid`

```json
{
  "type": "grid",
  "columns": 7,
  "spacing": 2,
  "size": 74,
  "items": {
    "forEach": "$.sources.files.items",
    "as": "file",
    "template": { "type": "text", "text": "${string(file.name)}" }
  }
}
```

`columns`가 정수면 그 열 수로 고정하고(예: 캘린더 7열), 생략하면 `size`(타일 최소 너비)에 맞춰 자동 줄바꿈한다. 셀은 각 열에서 가운데 정렬된다. `items`는 배열이나 `forEach` 템플릿(스태시바식 파일 격자·캘린더 그리드)일 수 있다.

표 형태는 현재 별도 `table` 노드가 아니라 `list` 안의 `hstack` 행으로 구성한다.

### `progress`

정적 progress:

```json
{
  "type": "progress",
  "style": "linear",
  "value": 0.72,
  "label": "72%",
  "tint": "warning"
}
```

Countdown progress:

```json
{
  "type": "progress",
  "style": "ring",
  "countdown": { "from": 1783442400000, "until": 1783442430000 },
  "labelFrom": "remainingSeconds",
  "tintRules": [
    { "whenRemainingLtSeconds": 10, "tint": "danger" }
  ]
}
```

`countdown.from`과 `countdown.until`은 Unix epoch milliseconds이다. Countdown은 `value` 대신 사용할 수 있으며, 팝업이 열려 있는 동안 호스트가 1초 tick으로 자체 새로고침한다. 코드나 스크립트를 매초 다시 실행하지 않는다.

누적(stacked) progress — 한 막대에 여러 부분을 이어 그린다(예: CPU user + system):

```json
{
  "type": "progress",
  "style": "linear",
  "label": "CPU",
  "segments": [
    { "value": 0.32, "tint": "accent", "label": "User" },
    { "value": 0.12, "tint": "warning", "label": "System" }
  ]
}
```

`segments`는 linear 스타일 전용이며, 있으면 `value`는 무시한다. 각 `value`는
0.0~1.0이고 왼쪽부터 차례로 그린다. 합계는 1로 잘린다 — 넘치는 부분은 남은
만큼만 그리고 그 뒤 부분은 그리지 않는다. 음수는 0이다. `tint`가 없는 부분은
노드의 `tint`(없으면 accent)를 단계적으로 옅게 그린다. VoiceOver 값은 부분마다
`label`과 비율("User 32%, System 12%")을 읽는다. `segments`가 없으면 기존 `value`
동작 그대로다.

### `sparkline`

```json
{
  "type": "sparkline",
  "values": "${storage.cpuHistory}",
  "min": 0,
  "max": 100,
  "tint": "accent",
  "height": 34
}
```

작은 추세선: 선 아래 옅은 영역을 채우고 마지막 점을 강조한다.

| 필드 | 설명 |
| --- | --- |
| `values` | 숫자 배열, 오래된 것부터. 필수. `"${…}"` 하나로 된 문자열은 배열 타입을 그대로 유지하므로 workflow 식(`storage`, `sources`)의 배열을 바로 넘길 수 있다. 숫자 문자열은 숫자로 읽고, 그 밖의 항목(`null` 등)은 건너뛴다. 값이 하나면 수평선, 없으면 옅은 기준선만 그린다. |
| `min` / `max` | 아래/위 끝의 값. 생략하면 데이터 범위에 폭의 10%씩 여유를 둔다. 범위를 벗어난 값은 끝에 붙는다. |
| `tint` | 선 색(다른 노드와 같은 색 이름). 생략하면 중립적인 primary를 옅게 그린다. |
| `height` | 높이(pt). 기본 34, Compact 밀도에서는 다른 노드처럼 줄어든다. |

도형만으로 그리므로 오프스크린(ImageRenderer, 데스크톱 위젯 스냅샷)에서도
똑같이 렌더링된다. `accessibilityLabel`이 없으면 VoiceOver 레이블은 "Trend from
첫 값 to 마지막 값, low 최저, high 최고" 요약이고, 레이블을 주면 그 요약이 값이 된다.

### `button`

```json
{
  "type": "button",
  "title": "Refresh",
  "icon": "arrow.clockwise",
  "role": "normal",
  "action": { "type": "refresh" }
}
```

### `section`, `card`, `badge`, `banner`, `empty`

```json
{
  "type": "section",
  "title": "Security",
  "children": [
    { "type": "badge", "text": "TOTP", "tone": "neutral" },
    { "type": "banner", "tone": "warning", "text": "Showing cached data" },
    { "type": "empty", "icon": "key.slash", "title": "No TOTP accounts", "subtitle": "Add accounts in otpeek." }
  ]
}
```

`section`은 card가 아니라 header가 있는 unframed group으로 렌더링된다.

`card`는 반복 항목이나 작은 상태 묶음을 위한 framed group이다. `tone`/`tint`는
배경 wash와 border 색에 쓰이며, 내부에는 일반 UINode `children`을 넣는다.
Script 위젯에서는 같은 구조를 직접 쓰는 대신 SDK의 `ui.metricCard`,
`ui.meterRow`, `ui.stat`, `ui.header` helper로 흔한 product UI 패턴을 만들 수 있다.

```json
{
  "type": "card",
  "tone": "warning",
  "spacing": 6,
  "children": [
    { "type": "text", "role": "body", "text": "personal" },
    { "type": "progress", "style": "linear", "value": 0.88, "tint": "warning" }
  ]
}
```

### `none`

```json
{
  "type": "none"
}
```

`none`은 `EmptyView`에 해당한다. Workflow 조건 분기는 템플릿의 `switch` 연산으로 최종 UINode를 선택한 뒤 렌더링한다.

## 액션

| 액션 | 필드 | 설명 |
| --- | --- | --- |
| `event` | `id`, `payload` | script/workflow runtime으로 이벤트를 전달하기 위한 예약 액션. |
| `copyText` | `value`, `toast`, `clearAfterSec`, `expiresAt` | 텍스트를 클립보드에 복사한다. `clearAfterSec`가 있으면 클립보드 관리 앱이 저장하지 않도록 비밀로 표시하고(0.7.50+), 같은 clipboard changeCount일 때만 자동 삭제한다. `expiresAt`(epoch ms)이 지나면 버튼이 흐려지고, 누르면 복사하지 않고 위젯을 새로고침한다(0.7.50+). |
| `openURL` | `url` | 기본 브라우저로 URL을 연다. |
| `openFile` | `path` | 파일을 기본 앱으로 연다. |
| `revealFile` | `path` | Finder에서 파일을 표시한다. |
| `openApp` | `value` | 앱을 실행한다. bundle id(`com.apple.iCal`), 표시 이름(`Activity Monitor`), 또는 `.app` 전체 경로를 받는다. |
| `quitApp` | `value` | 실행 중인 앱을 종료한다. bundle id 또는 pid(숫자나 숫자 문자열)를 받는다. `permissions.quitApps: true`가 필요하고, 매번 "Quit <앱>?" 확인(기본 버튼은 취소)을 거친다. 일반 종료(`terminate`)만 보내므로 앱이 저장 여부를 물을 수 있고, 강제 종료는 하지 않는다. 앱이 아닌 pid(데몬, 헬퍼, CLI)와 BarShelf 자신은 거부한다. |
| `run` | `command`, `thenRefresh` | manifest `permissions.exec` allowlist와 매칭되는 명령만 실행한다. |
| `refresh` | 없음 | 현재 위젯을 수동 새로고침한다. |
| `openSettings` | 없음 | 이 위젯의 설정을 연다. 다른 위젯의 설정은 열 수 없다. 값을 먼저 정해야 하는 위젯의 빈 화면에 쓴다. 쓰는 위젯은 `minHostVersion`을 `0.7.53` 이상으로 선언한다. |

### 위젯 전체를 클릭 가능하게 (native widget처럼)

`action`은 `button`뿐 아니라 **어떤 노드에도** 붙일 수 있다. 컨테이너(뷰의 루트 `vstack`/`card` 등)에 `action`을 붙이면 위젯 카드 전체가 탭 대상이 되어, 실제 iOS/macOS 위젯처럼 "클릭 → 앱/페이지 열기"가 동작한다. 안쪽 행·타일에 개별 `action`이 있으면 그 탭이 우선한다(가장 안쪽 제스처가 이긴다).

```json
{
  "view": {
    "action": { "type": "openApp", "value": "com.apple.iCal" },
    "type": "vstack",
    "children": [ /* ... */ ]
  }
}
```

`openURL`/`openFile`/`revealFile`/`openApp`은 사용자가 직접 클릭해 여는 host 액션이므로 별도의 `permissions.exec` 권한이 필요 없다. `quitApp`은 예외로 `permissions.quitApps`가 필요하다.

`system` source의 `processes` 행에서 바로 종료 버튼을 만들 수 있다:

```json
{
  "type": "button",
  "title": "Quit",
  "hidden": "${not(row.isApp)}",
  "action": { "type": "quitApp", "value": "${row.pid}" }
}
``` 번들 위젯 예: Today/Calendar→Calendar 앱, System→활성 상태 보기, Stock→Yahoo Finance, Weather→날씨 앱.

`run` 예:

```json
{
  "type": "button",
  "title": "Switch to work",
  "action": {
    "type": "run",
    "command": ["aas", "switch", "work"],
    "thenRefresh": true
  }
}
```

위 액션은 다음 권한과 매칭될 때만 실행된다.

```json
{
  "permissions": {
    "exec": [
      {
        "command": "aas",
        "allowedArgs": [["switch", "*"]],
        "maxOutputBytes": 65536,
        "sensitiveOutput": false
      }
    ]
  }
}
```

## 새로고침 모델

BarShelf은 cache-first로 동작한다. 팝업이 열리면 마지막 성공 snapshot을 먼저 표시하고, stale이면 백그라운드 새로고침을 시작한다. 새로고침 실패 시 마지막 성공 snapshot을 유지하고 오류 banner/card를 표시한다.

| 트리거 | 설명 |
| --- | --- |
| `onOpen` | 팝업이 열릴 때 `staleAfterSec` 기준으로 새로고침한다. |
| `manual` | 사용자가 `refresh` 액션을 실행할 때 새로고침한다. |
| `interval` | `refresh.interval` 초 단위로 새로고침한다. 팝업이 열려 있을 때 최소 5초 간격을 둔다. |
| `deadline` | adapter/viewtree 결과의 `nextRefreshAtMs` 시각에 정확히 1회 새로고침한다. 팝업이 닫히면 취소하고 다시 열릴 때 재평가한다. |
| `watch` | `refresh.watchPaths`를 FSEvents로 감시한다. 이벤트는 250ms debounce하고, 닫힌 상태에서는 pending으로 기록한 뒤 열릴 때 처리한다. |
| `wake` | sleep wake 후 stale 위젯을 일괄 새로고침한다. |

공통 정책:

- 한 위젯의 동시 새로고침은 하나로 coalesce한다.
- 연속 실패는 15초, 60초, 300초 cap의 지수 백오프로 완화한다.
- 성공하면 실패 백오프를 리셋한다.
- `popupOnly=true` 위젯은 visible `onOpen` 이외의 모든 자동 트리거를 무시한다.
- Countdown progress는 host tick으로만 새로고침하므로 스크립트 재실행이 필요 없다.

## 민감 데이터 규칙

`permissions.exec[].sensitiveOutput=true`인 명령의 stdout은 로그에 남기지 않는다. Sensitive 위젯 snapshot은 디스크 캐시에 저장하지 않고 메모리에만 둔다.

OTP, access token, 계정별 사용량처럼 민감할 수 있는 값은 다음 원칙을 따른다.

- source와 adapter의 민감 stdout은 `sensitiveOutput: true`로 선언한다.
- OTP 복사 버튼에는 `copyText.clearAfterSec`를 지정한다.
- Keychain secret은 `permissions.keychain: true`와 command-level `env` 선언이 있을 때만 자식 프로세스 env로 주입한다.
- 클립보드 자동 삭제는 사용자가 그 사이 다른 내용을 복사하지 않았을 때만 수행한다.

## 예제 1: hello viewtree

가장 단순한 위젯은 `output=viewtree` 명령이 UINode JSON을 stdout으로 출력한다.

저장소의 실제 샘플은 [`examples/hello/widget.json`](../examples/hello/widget.json)과 [`examples/hello/hello.sh`](../examples/hello/hello.sh)에 있다. 설치용 위젯에서는 아래처럼 `permissions.exec` allowlist를 명시하는 것을 권장한다.

```json
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.barshelf.hello",
  "name": "Hello",
  "version": "0.1.0",
  "icon": "hand.wave",
  "bucket": { "group": "Demo", "order": 10, "size": "S" },
  "entry": { "kind": "exec" },
  "source": {
    "kind": "exec",
    "command": ["./hello.sh"],
    "timeoutMs": 5000,
    "output": "viewtree"
  },
  "refresh": {
    "onOpen": true,
    "interval": 60,
    "staleAfterSec": 60,
    "deadlineField": null,
    "watchPaths": [],
    "runInBackground": false
  },
  "statusItem": { "mode": "none" },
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
```

stdout 예:

```json
{
  "type": "vstack",
  "spacing": 8,
  "children": [
    { "type": "text", "role": "title", "text": "Hello BarShelf" },
    { "type": "text", "role": "caption", "text": "Rendered from a JSON view tree." },
    {
      "type": "button",
      "title": "Copy greeting",
      "action": { "type": "copyText", "value": "Hello BarShelf", "toast": "Copied" }
    }
  ]
}
```

## 예제 2: aas data + adapter

`aas usage --json`은 raw data를 출력하고, 내장 `aas-usage` adapter가 UINode로 변환한다.

```json
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.barshelf.aas-usage",
  "name": "aas Usage",
  "version": "0.1.0",
  "icon": "gauge",
  "bucket": { "group": "Agents", "order": 20, "size": "M" },
  "entry": { "kind": "exec" },
  "source": {
    "kind": "exec",
    "command": ["aas", "usage", "--json"],
    "discover": ["$AAS_BIN", "~/.cargo/bin/aas", "/opt/homebrew/bin/aas", "/usr/local/bin/aas", "PATH"],
    "timeoutMs": 25000,
    "output": "data",
    "adapter": "aas-usage"
  },
  "refresh": {
    "onOpen": true,
    "interval": null,
    "staleAfterSec": 600,
    "deadlineField": null,
    "watchPaths": [],
    "runInBackground": false
  },
  "statusItem": { "mode": "none" },
  "permissions": {
    "exec": [
      {
        "command": "aas",
        "allowedArgs": [["usage", "--json"], ["switch", "*"]],
        "env": [],
        "maxOutputBytes": 1048576,
        "sensitiveOutput": false
      }
    ],
    "network": [],
    "readPaths": [],
    "env": ["AAS_BIN"],
    "keychain": false
  },
  "settings": []
}
```

워크스루:

1. 호스트가 `discover` 순서대로 `aas` 실행 파일을 찾는다.
2. `source.command`가 `permissions.exec`의 `command=aas`, `allowedArgs=["usage","--json"]`와 매칭되는지 확인한다.
3. stdout data를 `aas-usage` adapter로 넘긴다.
4. adapter가 provider/account card와 usage progress UINode, 선택적 `statusText`를 반환한다.
5. 별도 버튼에서 `run` 액션을 추가하려면 해당 argv를 `permissions.exec[].allowedArgs`에 명시해야 한다. 예를 들어 `["aas", "switch", "work"]`는 `["switch", "*"]` 패턴이 있을 때만 실행되고, `thenRefresh`가 `true`면 다시 새로고침한다.

## 예제 3: otpeek

otpeek 위젯은 TOTP 계정을 조회한 뒤 각 계정의 코드를 병렬로 가져오고, countdown ring은 host가 매초 새로고침한다.

```json
{
  "$schema": "https://barshelf.jiun.dev/schema/widget-0.1.json",
  "schemaVersion": 1,
  "id": "dev.barshelf.otpeek",
  "name": "OTPeek",
  "version": "0.1.0",
  "icon": "lock.shield",
  "bucket": { "group": "Security", "order": 10, "size": "M" },
  "entry": { "kind": "exec" },
  "source": {
    "kind": "exec",
    "command": ["otpeek", "list", "--json"],
    "discover": ["$OTPEEK_BIN", "~/.cargo/bin/otpeek", "/opt/homebrew/bin/otpeek", "/usr/local/bin/otpeek", "PATH"],
    "timeoutMs": 8000,
    "output": "data",
    "adapter": "otpeek"
  },
  "refresh": {
    "onOpen": true,
    "interval": null,
    "staleAfterSec": 35,
    "deadlineField": null,
    "watchPaths": [],
    "runInBackground": false
  },
  "statusItem": { "mode": "none" },
  "permissions": {
    "exec": [
      {
        "command": "otpeek",
        "allowedArgs": [["list", "--json"], ["code", "*", "--json"]],
        "env": ["OTPEEK_VAULT_PASSWORD"],
        "maxOutputBytes": 1048576,
        "sensitiveOutput": true
      }
    ],
    "network": [],
    "readPaths": [],
    "env": ["OTPEEK_BIN"],
    "keychain": true
  },
  "settings": [
    { "key": "limit", "title": "Maximum accounts", "type": "integer", "default": 6, "min": 1, "max": 12 },
    { "key": "favoritesOnly", "title": "Favorites only", "type": "boolean", "default": true }
  ]
}
```

Keychain에 vault password를 저장하려면 다음 명령을 사용한다.

```bash
security add-generic-password -s dev.barshelf -a otpeek-vault-password -w
```

adapter가 생성하는 row 예:

```json
{
  "id": "github:me@example.com",
  "type": "hstack",
  "spacing": 10,
  "children": [
    { "type": "image", "source": { "kind": "sfSymbol", "name": "key.fill" }, "size": 18, "tint": "secondary" },
    {
      "type": "vstack",
      "spacing": 2,
      "style": { "width": "fill" },
      "children": [
        { "type": "text", "role": "body", "lineLimit": 1, "text": "GitHub" },
        { "type": "text", "role": "caption", "lineLimit": 1, "truncation": "middle", "text": "me@example.com" }
      ]
    },
    {
      "type": "progress",
      "style": "ring",
      "countdown": { "from": 1783442400000, "until": 1783442430000 },
      "labelFrom": "remainingSeconds",
      "tintRules": [{ "whenRemainingLtSeconds": 10, "tint": "danger" }]
    },
    { "type": "text", "role": "code", "monospacedDigit": true, "text": "728 419" },
    {
      "type": "button",
      "icon": "doc.on.doc",
      "tooltip": "Copy code",
      "action": { "type": "copyText", "value": "728419", "toast": "Copied", "clearAfterSec": 30 }
    }
  ]
}
```

워크스루:

1. 호스트가 `$OTPEEK_BIN`, `~/.cargo/bin/otpeek`, Homebrew 경로, `PATH` 순서로 `otpeek`을 찾는다.
2. `otpeek list --json` stdout은 secret을 포함할 수 있으므로 `sensitiveOutput: true`로 취급한다.
3. `permissions.keychain=true`이면 `dev.barshelf` service의 `otpeek-vault-password` account를 조회하고, 값이 있으면 `OTPEEK_VAULT_PASSWORD` env로 주입한다.
4. adapter는 TOTP 계정만 필터링하고 각 계정에 대해 `otpeek code <id> --json`을 병렬 실행한다.
5. row는 issuer/accountName, countdown ring, 그룹핑된 코드, `copyText.clearAfterSec=30`, `expiresAt=validUntil+5초` 액션을 포함한다.
6. adapter는 `nextRefreshAtMs = min(validUntil) + 250`을 반환해 다음 TOTP boundary에서 정확히 다시 실행되게 한다.
7. otpeek 미설치 또는 vault password 오류는 다른 위젯에 영향을 주지 않고 오류 카드로 표시한다.
