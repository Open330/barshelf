## 설치하고 첫 결과 확인하기

aas CLI를 설치한 뒤 사용량을 볼 코딩 에이전트 계정을 설정합니다. 터미널에서 `aas usage --json`을 실행해 사용량 데이터가 나오는지 확인하세요. BarShelf에 위젯을 추가하고 `aas usage --json` 실행 권한을 확인합니다.

권한 링크는 검토한 위젯 0.4.0 매니페스트를 엽니다. 이 매니페스트는 `aas usage --json` 실행과 `AAS_BIN` 환경 변수를 선언합니다. 설치 링크는 제작자의 브랜치를 따릅니다. 제작자가 파일을 갱신하면 실제 설치 화면에서 권한을 확인하세요. [BarShelf 위젯 스키마](/schema/widget-0.1.json).

## BarShelf가 aas를 찾지 못할 때

터미널에서 `command -v aas`를 실행해 설치 경로를 확인하세요. 위젯은 아래 순서대로 실행 파일을 찾습니다.

1. `AAS_BIN`에 지정한 경로.
2. `~/.local/bin/aas`, `~/bin/aas`, `~/.cargo/bin/aas`.
3. Homebrew 경로인 `/opt/homebrew/bin/aas`와 `/usr/local/bin/aas`.
4. BarShelf가 사용하는 PATH.

터미널에서 위 경로와 다른 설치 위치가 나오면 그 목록의 경로 중 하나에 설치하거나 BarShelf에서 `AAS_BIN`을 읽을 수 있게 설정하세요. 오류 카드에서 **다시 시도**를 누르거나 카드의 **새로고침**을 실행합니다. aas가 실행되는데 계정이 보이지 않으면 터미널의 명령으로 CLI가 확인할 수 있는 계정과 데이터를 확인하세요. [명령 탐색 워크플로 원본](https://github.com/Open330/aas/blob/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json)

계정별로 aas가 반환한 사용량 항목을 표시합니다. 계정마다 표시되는 기간이 다를 수 있고 사용량 데이터가 비어 있을 수도 있습니다. 공개 위젯 파일을 로컬에 받았다면 [v0.7.45 CLI](/guides/cli/)에서 `barshelf validate <폴더>`를 실행해 매니페스트와 워크플로를 함께 검증할 수 있습니다.

[widget.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/widget.json) · [workflow.json](https://raw.githubusercontent.com/Open330/aas/c94786d63e4353686ebb51b49ebb768a5bab5e5b/widgets/barshelf-aas-usage/workflow.json)
