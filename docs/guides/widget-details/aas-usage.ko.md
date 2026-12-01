## 설치하고 첫 결과 확인하기

aas CLI를 설치한 뒤 사용량을 볼 코딩 에이전트 계정을 설정합니다. 터미널에서 `aas usage --json`을 실행해 사용량 데이터가 나오는지 확인하세요. BarShelf에 위젯을 추가하고 `aas usage --json` 실행 권한을 확인합니다.

권한 링크는 검토한 위젯 0.4.0 매니페스트를 엽니다. 이 매니페스트는 `aas usage --json` 실행과 `AAS_BIN` 환경 변수를 선언합니다. 설치 링크는 제작자의 브랜치를 따릅니다. 제작자가 파일을 갱신하면 실제 설치 화면에서 권한을 확인하세요.

## BarShelf가 aas를 찾지 못할 때

터미널에서 `command -v aas`를 실행해 설치 경로를 확인하세요. 위젯은 아래 순서대로 실행 파일을 찾습니다.

1. `AAS_BIN`에 지정한 경로.
2. `~/.local/bin/aas`, `~/bin/aas`, `~/.cargo/bin/aas`.
3. Homebrew 경로인 `/opt/homebrew/bin/aas`와 `/usr/local/bin/aas`.
4. BarShelf가 사용하는 PATH.

터미널에서 위 경로와 다른 설치 위치가 나오면 그 목록의 경로 중 하나에 설치하거나 BarShelf에서 `AAS_BIN`을 읽을 수 있게 설정하세요. 오류 카드에서 **다시 시도**를 누르거나 카드의 **새로고침**을 실행합니다. aas가 실행되는데 계정이 보이지 않으면 터미널의 명령으로 CLI가 확인할 수 있는 계정과 데이터를 확인하세요. [명령 탐색 워크플로 원본](https://github.com/Open330/aas/blob/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json)

## 남은 사용량과 초기화 시간 읽기

- 각 사용량 항목은 해당 기간의 잔여율을 표시합니다. 예를 들어 `usedPct: 25`이면 `75% left`가 표시되고 막대는 사용한 25%를 나타냅니다. 헤더와 메뉴 막대 상태에는 aas가 반환한 잔여율 중 가장 낮은 값(`worstRemainingPct`)이 정수로 반올림되어 표시됩니다.
- `CACHED`는 aas가 해당 계정에 대해 저장해 둔 조회 결과를 반환했다는 뜻입니다(`cached: true`). JSON에 `fetchedAtMs`가 있으면 그 결과를 가져온 시각을 확인할 수 있습니다. 새로고침해도 `aas usage --json`을 다시 실행하므로 aas가 캐시를 반환할 수 있습니다.
- `reset`은 위젯을 갱신할 때 항목의 미래 `resetMs`까지 남은 시간을 계산한 표시입니다. 24시간 미만은 시간, 24시간 이상은 일 단위로 소수점 한 자리까지 반올림합니다. 예를 들어 `reset 1.5d`는 제공된 초기화 예정 시각까지 약 36시간이 남았다는 뜻입니다. 시각이 누락되었거나 이미 지났으면 남은 시간을 표시하지 않습니다.
- `worstRemainingPct`가 없거나 null이면 헤더에 `100% left`, 상태에 `100%`가 표시됩니다. 사용량 항목이 없는 계정에는 `No usage meters reported`가 표시되며, 이 요약과 함께 보일 수 있습니다. 항목이 있어도 `usedPct`가 없거나 null이면 워크플로가 사용률을 0%로 대체해 `100% left`를 표시합니다. 이때 실제 잔여율은 미확인 상태입니다.

`aas usage --json`을 실행해 `worstRemainingPct`와 계정의 `cached`, `fetchedAtMs`, `meters`를 확인하세요. 확인하려는 기간의 항목에서 `usedPct`에 실제 숫자가 있는지와 `resetMs`를 확인합니다. 두 시각은 Unix 밀리초 단위입니다. 항목이나 수치가 빠져 있으면 제공자의 사용량 페이지에서 확인하세요.

## 고정된 두 파일 검증하기

고정된 [widget.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/widget.json)과 [workflow.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json)을 원래 파일명 그대로 같은 폴더에 저장하세요. 매니페스트의 `entry.main`은 `workflow.json`을 가리킵니다. [v0.7.45 CLI](/guides/cli/)의 압축을 푼 디렉터리에서 다음 명령으로 두 파일을 내려받아 검증할 수 있습니다.

```sh
mkdir -p aas-usage
src=https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage
curl -fLsS "$src/widget.json" -o aas-usage/widget.json &&
  curl -fLsS "$src/workflow.json" -o aas-usage/workflow.json &&
  ./barshelf --version &&
  ./barshelf validate ./aas-usage
```

공개 CLI에서 `barshelf 0.7.45`와 `valid: 1 widget(s) — .`가 출력되고 종료 코드 0을 반환했습니다.

## 공식 JSON 스키마로 검증하기

CLI는 내장 검증기로 두 파일을 확인합니다. JSON Schema로 직접 검증하려면 Ajv에 현재 공식 스키마를 명시하세요. 원본의 `$schema`에는 이전 주소인 `https://barshelf.dev/schema/widget-0.1.json`과 `https://barshelf.dev/schema/workflow-0.1.json`이 들어 있습니다. `-s`로 현재 스키마를 지정하면 이전 호스트에 연결할 수 없어도 원본 파일을 검증할 수 있습니다. [위젯 스키마](/schema/widget-0.1.json) · [워크플로 스키마](/schema/workflow-0.1.json)

Node.js와 npm이 설치되어 있다면 같은 디렉터리에서 다음 명령을 실행하세요.

```sh
schema=https://barshelf.jiun.dev/schema
curl -fLsS "$schema/widget-0.1.json" -o widget-0.1.json &&
  curl -fLsS "$schema/workflow-0.1.json" -o workflow-0.1.json &&
  npx --yes ajv-cli@5.0.0 validate --spec=draft7 --strict=false \
    -s widget-0.1.json -d aas-usage/widget.json &&
  npx --yes ajv-cli@5.0.0 validate --spec=draft7 --strict=false \
    -s workflow-0.1.json -d aas-usage/workflow.json
```
