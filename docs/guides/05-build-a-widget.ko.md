# BarShelf 위젯 만들기

위젯 빌더에서 GitHub의 공개 상태 API를 연결하고 카드에 표시할 필드를 고르세요. 빌더 실습에는 BarShelf v0.7.45 앱을 사용합니다. 별도의 터미널 실습에서는 v0.7.45 독립 CLI로 위젯 아카이브를 만들고 검증합니다.

## 공개 JSON 서비스 연결하기

BarShelf를 열기 전에 터미널에서 엔드포인트의 응답을 확인할 수 있습니다.

```sh
curl -fsS https://www.githubstatus.com/api/v2/status.json
```

확인 당시 엔드포인트는 HTTP 200과 JSON을 반환했습니다. 아래는 응답의 상태 필드 두 개를 발췌한 예입니다. 설명과 상태 코드는 GitHub 서비스 상태에 따라 달라질 수 있습니다.

```json
{
  "status": {
    "indicator": "none",
    "description": "All Systems Operational"
  }
}
```

1. BarShelf 팝업에서 **위젯 추가…**를 선택한 뒤 갤러리에서 **위젯 만들기…**를 누르세요.
2. **데이터 출처**에서 **HTTP JSON**을 선택하세요. **HTTPS JSON 엔드포인트**에 `https://www.githubstatus.com/api/v2/status.json`을 입력하고 **헤더(선택 사항)**는 비워 둔 채 **미리보기 가져오기**를 누르세요. **JSON 준비됨**이 나타나면 응답에 `status.description`이 있는지 확인하고 **계속**을 누르세요.
3. **표시**에서 **단일 값**을 고르세요. **값 필드** 메뉴에는 `page`, `status` 같은 최상위 키가 나옵니다. **또는 사용자 지정 필드 경로 입력**에 `status.description`을 입력하세요. **캡션(선택 사항)**에는 `GitHub 서비스 상태`를 입력하세요. **실시간 미리보기**에서 캡션 위에 응답의 설명이 표시됩니다. 정상 상태 예에서는 **GitHub 서비스 상태** 위에 **All Systems Operational**이 보입니다.
4. **계속**을 누르세요. **이름 및 위치**에서 **위젯 이름**으로 `GitHub Status API`를 입력하고 **페이지**를 고른 뒤 **만들기 → 팝업에서 보기**를 누르세요. 새 카드에서 권한을 요청하면 `www.githubstatus.com`에 대한 네트워크 접근을 확인하고 허용하세요. 저장된 카드에는 이 호스트에 대한 접근 권한만 필요합니다. 첫 새로고침에 성공하면 현재 상태 설명과 입력한 캡션이 표시되는지 확인하세요.

### 미리보기나 새로고침 실패 확인하기

- **미리보기 가져오기**에 실패하면 HTTPS 주소와 인터넷 연결을 확인하고 curl 명령을 다시 실행하세요. HTTP 오류나 HTML 로그인 페이지에서는 실습에 필요한 JSON을 얻을 수 없습니다. 응답이 지연되거나 HTTP 429가 나오면 잠시 기다렸다 다시 시도하세요.
- 가져오기는 성공했는데 값이 비어 있으면 필드 경로를 확인하세요. 실습으로 `status.descripton`을 잠시 입력해 미리보기에서 값이 사라지는지 확인하세요. 카드를 만들기 전에 `status.description`으로 되돌리세요.
- 미리보기는 동작하지만 저장된 카드가 권한을 기다리면 카드의 권한 요청을 확인하세요. 이미 거부했다면 **설정 → 개인정보 보호**에서 해당 위젯의 접근 권한을 다시 확인한 뒤 카드에서 **새로고침**하세요. [권한 및 문제 해결](/guides/permissions-and-troubleshooting/)

### 로그인이 필요한 서비스

v0.7.45의 **HTTP JSON**은 HTTPS GET 요청을 보내며 고정 요청 헤더를 입력할 수 있습니다. 헤더 값은 `workflow.json`에 평문으로 저장됩니다. 이 필드에는 API 토큰이나 비밀번호를 넣지 마세요. 로그인 상태에서 JSON을 출력하는 CLI가 있다면 데이터 출처에서 **명령 실행**을 고르고 필요한 명령의 실행을 승인하세요. 개발자 받은편지함도 CLI의 로그인 세션을 재사용합니다. 맞춤 로그인이나 토큰 갱신이 필요하면 스크립트 위젯을 작성하고, 네트워크 호출에는 승인된 클라이언트 명령을, 위젯이 관리하는 비밀 값에는 키체인 기반 SDK API를 사용하세요. [개발자 받은편지함](/widgets/developer-inbox/) · [v0.7.45 제작 명세](https://github.com/Open330/barshelf/blob/v0.7.45/docs/AGENTS.md#6-script-layer-deno--barshelf-sdk)

## 로컬 텍스트 카드 만들기

1. BarShelf 팝업에서 **위젯 추가…**를 선택한 뒤 갤러리에서 **위젯 만들기…**를 누르세요.
2. **데이터 출처**에서 **고정 텍스트**를 선택하고 **텍스트** 필드에 `릴리스 체크리스트 확인하기`라고 입력하세요. **계속**을 누르세요.
3. **표시** 단계의 **실시간 미리보기**에 입력한 문장이 나타나는지 확인한 뒤 **계속**을 다시 누르세요.
4. **이름 및 위치**에서 위젯 이름으로 `Release Note`를 입력하고 **페이지**를 고르세요. **만들기**를 누른 뒤 **팝업에서 보기**를 눌러 선반에 카드가 추가됐는지 확인하세요.

고정 텍스트는 Mac에 저장됩니다. 이 예제에는 네트워크 접속, 명령 실행, 폴더 접근 권한이 필요하지 않습니다. 만든 뒤 **Finder에서 보기**를 선택하면 생성된 `widget.json`과 `workflow.json`을 확인할 수 있습니다. 입력한 이름으로 생성된 ID가 기존 위젯 ID와 겹치면 이름을 바꿔 다시 시도하세요.

## CLI로 워크플로 생성하고 패키징하기

[v0.7.45 릴리스](https://github.com/Open330/barshelf/releases/tag/v0.7.45)에서 `barshelf-cli-0.7.45-arm64.tar.gz`를 받으세요. 아래 명령은 파일을 `~/Downloads`에 저장했다고 가정합니다. 다른 곳에 저장했다면 `tar` 명령에 파일의 전체 경로를 넣으세요. 새 작업 디렉터리에 압축을 풀고 그 위치에서 `./barshelf`로 실행하세요.

```sh
practice_dir="$(mktemp -d "${TMPDIR:-/tmp}/barshelf-practice.XXXXXX")"
cd "$practice_dir"
tar -xzf "$HOME/Downloads/barshelf-cli-0.7.45-arm64.tar.gz"
./barshelf --version
```

`barshelf 0.7.45`가 표시되면 같은 디렉터리에서 다음 명령을 실행하세요.

```sh
./barshelf new hello-shelf --kind workflow
./barshelf validate ./hello-shelf
./barshelf pack ./hello-shelf -o hello-shelf.mbw
./barshelf validate ./hello-shelf.mbw
```

- `new`는 `hello-shelf/widget.json`과 `hello-shelf/workflow.json`을 만들고 `validate: OK`로 시작하는 줄을 출력합니다.
- 두 `validate` 명령 모두 `valid: 1 widget(s) — .`를 출력합니다.
- `pack`은 `packed 3 file(s) →` 뒤에 `hello-shelf.mbw`의 경로를 출력합니다. 아카이브에는 두 JSON 파일과 `manifest.sha256`이 들어 있습니다.

기본 템플릿은 `~/Downloads`의 파일을 나열하며 `widget.json`에 해당 폴더의 읽기 권한을 선언합니다. 화면 구성은 `workflow.json`에 있습니다. 검증에서 오류가 나오면 표시된 파일을 수정하고 폴더를 다시 검증한 뒤 패키징과 아카이브 검증을 반복하세요. `.mbw`는 위젯 폴더와 같은 상위 디렉터리에 두세요.

현재 터미널 세션의 다른 폴더에서도 `barshelf`를 실행하려면 `export PATH="$practice_dir:$PATH"`를 실행하세요.

### 선택 사항으로 설치하고 테스트하기

BarShelf 앱을 사용할 수 있다면 같은 디렉터리에서 `./barshelf install ./hello-shelf.mbw`를 실행하세요. 설치를 확인하기 전에 권한 요약을 살펴보세요. 처음 설치에 성공하면 `done: 1 installed, 0 failed`가 표시됩니다. BarShelf 팝업에서 **Hello Shelf**를 찾아 접근을 요청할 때 선언된 폴더 읽기 권한을 허용하세요. 카드를 새로고침해 다운로드 폴더의 최근 파일이나 파일이 없다는 안내가 표시되는지 확인하세요. 이렇게 설치된 위젯의 실제 표시 결과를 확인할 수 있습니다.
