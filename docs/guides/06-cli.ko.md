# BarShelf CLI 설치 및 위젯 패키징

v0.7.45 독립 CLI를 준비하고 워크플로 템플릿을 만든 뒤 완성한 .mbw 패키지를 검증하세요.

## 독립 CLI 설치하기

macOS 14 이상을 사용하는 Apple Silicon Mac에서 [barshelf-cli-0.7.45-arm64.tar.gz](https://github.com/Open330/barshelf/releases/download/v0.7.45/barshelf-cli-0.7.45-arm64.tar.gz)를 받아 `~/Downloads`에 저장하세요. 다른 곳에 저장했다면 아래 압축 파일 경로를 바꾸세요. 새 임시 디렉터리에 압축을 풀고 그 위치에서 `./barshelf`를 실행하세요.

```sh
practice_dir="$(mktemp -d)"
cd "$practice_dir"
archive=barshelf-cli-0.7.45-arm64.tar.gz
tar -xzf "$HOME/Downloads/$archive"
./barshelf --version
```

## 워크플로 만들고 패키징하기

`barshelf 0.7.45`가 표시되면 같은 디렉터리에서 다음 명령을 실행하세요.

```sh
./barshelf new hello-shelf --kind workflow
./barshelf validate ./hello-shelf
./barshelf pack ./hello-shelf -o hello-shelf.mbw
./barshelf validate ./hello-shelf.mbw
```

- `new`는 `hello-shelf/widget.json`과 `hello-shelf/workflow.json`을 만들고 `validate: OK`로 시작하는 줄을 출력합니다.
- 두 `validate` 명령 모두 성공하면 `valid: 1 widget(s)`로 시작하는 줄을 표시합니다.
- `pack`은 `packed 3 file(s) →` 뒤에 `hello-shelf.mbw`의 경로를 출력합니다. 아카이브에는 두 JSON 파일과 `manifest.sha256`이 들어 있습니다.

기본 템플릿은 `~/Downloads`의 파일을 나열하며 `widget.json`에 해당 폴더의 읽기 권한을 선언합니다. 화면 구성은 `workflow.json`에 있습니다. 검증에서 오류가 나오면 표시된 파일을 수정하고 폴더를 다시 검증한 뒤 패키징과 아카이브 검증을 반복하세요. `.mbw`는 위젯 폴더와 같은 상위 디렉터리에 두세요.

현재 터미널 세션의 다른 폴더에서도 `barshelf`를 실행하려면 `export PATH="$practice_dir:$PATH"`를 실행하세요.

## 선택 사항으로 설치하고 테스트하기

이 확인 단계에는 [BarShelf v0.7.45 앱 ZIP](https://github.com/Open330/barshelf/releases/download/v0.7.45/BarShelf-0.7.45-arm64.zip)을 사용하세요. 같은 디렉터리에서 `./barshelf install ./hello-shelf.mbw`를 실행하세요. 터미널에서 직접 실행하면 권한 요약이 표시되고 설치 여부를 묻습니다. 비대화형 입력에서는 권한 요약을 출력한 뒤 설치를 진행합니다. 위젯 실행 권한은 설치 후 BarShelf에서 별도로 묻습니다. 처음 설치에 성공하면 `done: 1 installed, 0 failed`가 표시됩니다. BarShelf 팝업에서 **Hello Shelf**를 찾아 접근을 요청할 때 선언된 폴더 읽기 권한을 허용하세요. 카드를 새로고침해 다운로드 폴더의 최근 파일이나 파일이 없다는 안내가 표시되는지 확인하세요. 이렇게 설치된 위젯의 실제 표시 결과를 확인할 수 있습니다.

[거부한 위젯 권한 다시 허용하기](/guides/permissions-and-troubleshooting/#restore-access-ko).

[위젯 빌더의 공개 JSON 실습으로 돌아가기](/guides/build-a-widget/).
