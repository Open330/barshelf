## 설치 전에 준비하기

**OTP 코드**는 OTPeek 보관함의 시간 기반 일회용 비밀번호(TOTP)를 남은 시간과 함께 표시합니다. 복사 버튼으로 코드를 복사할 수 있습니다. 이 페이지가 설치하는 고정 위젯 버전은 **0.1.0**입니다. 매니페스트에는 최소 BarShelf 버전 표기가 없습니다. [고정 매니페스트](https://github.com/Open330/barshelf/blob/30e609d8ca438677f15cbe21867b8d30e892a3f5/Tests/fixtures/otpeek.widget.json)

OTPeek 설치 안내에서 **Rust core & CLI**를 열고 `otpeek` CLI를 설치하세요. 설치 스크립트를 사용한다면 `OTPEEK_BIN_DIR="$HOME/.cargo/bin"`을 지정해 BarShelf가 찾는 위치에 설치할 수 있습니다. 기본 위치의 CLI 보관함에 사용할 TOTP 계정이 있는지 확인하세요. [OTPeek CLI 설치와 보관함 설정](https://github.com/jiunbae/otpeek/blob/ef3bb736580478a8ca8309442b7fb2082c0f51c8/README.md#quick-start)

BarShelf가 보관함을 열 수 있도록 macOS 키체인에 서비스 `dev.barshelf`, 계정 `otpeek-vault-password`의 일반 암호 항목을 만드세요. 터미널에서 아래 명령을 실행하고 프롬프트에 OTPeek 보관함의 마스터 비밀번호를 입력하세요. [BarShelf v0.7.45 키체인 구현](https://github.com/Open330/barshelf/blob/v0.7.45/Sources/MenubucketApp/KeychainStore.swift)

```sh
security add-generic-password \
  -s dev.barshelf \
  -a otpeek-vault-password -w
```

이 페이지의 **설치 방법**에서 BarShelf로 설치하는 버튼을 누르세요. 웹 설치 버튼과 패키지 다운로드는 같은 고정 .mbw를 사용합니다. 앱 안의 갤러리는 제작자의 main 브랜치를 사용합니다. 앱 갤러리에서 설치할 때는 해당 설치 화면의 권한을 확인하세요. 첫 실행 시 BarShelf에서 위젯의 접근 요청을 확인하세요. 위젯은 `otpeek`으로 계정 목록과 코드를 조회하고, BarShelf는 키체인에서 읽은 보관함 비밀번호를 CLI에 전달합니다. **Show service icons**는 기본으로 켜져 있습니다. 서비스 아이콘을 표시할 때 계정의 발급처나 이름에서 추정한 도메인을 `www.google.com`으로 보낼 수 있습니다. 위젯 설정에서 **Show service icons**를 끄면 아이콘을 조회하지 않고 코드만 확인할 수 있습니다. [고정된 위젯 매니페스트](https://github.com/Open330/barshelf/blob/30e609d8ca438677f15cbe21867b8d30e892a3f5/Tests/fixtures/otpeek.widget.json) · [v0.7.45 OTP 어댑터](https://github.com/Open330/barshelf/blob/v0.7.45/Sources/MenubucketCore/OtpeekAdapter.swift)

이 패키지는 [공개 BarShelf 위젯 스키마](/schema/widget-0.1.json)를 사용합니다. 제작자의 앱 갤러리 매니페스트에는 이전 스키마 호스트가 남아 있습니다. 두 매니페스트의 스키마 검증에는 여기 연결한 스키마를 사용하세요.

## 로컬 매니페스트로 설치하기

[같은 고정 매니페스트](https://raw.githubusercontent.com/Open330/barshelf/30e609d8ca438677f15cbe21867b8d30e892a3f5/Tests/fixtures/otpeek.widget.json)를 새 폴더 `otpeek-widget` 안에 `widget.json`이라는 이름으로 저장하세요. 상위 폴더에서 `barshelf install ./otpeek-widget`을 실행합니다. CLI를 다른 폴더에 압축 해제했다면 실행 파일의 전체 경로를 사용하세요. 설치 뒤 앱에서 권한을 확인합니다. [CLI 설치 안내](/guides/cli/)

## 코드가 보이지 않을 때

- **명령을 찾을 수 없으면** 터미널에서 `command -v otpeek`으로 설치 위치를 확인하세요. BarShelf는 `OTPEEK_BIN`, `~/.cargo/bin/otpeek`, `/opt/homebrew/bin/otpeek`, `/usr/local/bin/otpeek`, `PATH` 순으로 찾습니다. 터미널에서만 찾을 수 있다면 BarShelf가 찾는 위치에도 CLI가 있는지 확인한 뒤 카드에서 **새로고침**을 누르세요. [명령 탐색 순서](https://github.com/Open330/barshelf/blob/30e609d8ca438677f15cbe21867b8d30e892a3f5/Tests/fixtures/otpeek.widget.json)
- **보관함을 열 수 없으면** 키체인 접근 앱에서 서비스와 계정 이름이 일치하는지 확인하고, 비밀번호를 바꿨다면 기존 항목을 갱신하세요. 위젯 접근을 거부했다면 **BarShelf 설정 → 개인정보 보호**에서 확인한 뒤 새로고침하세요. [권한과 문제 해결](/guides/permissions-and-troubleshooting/)
- **No TOTP accounts**가 표시되면 CLI 보관함에 TOTP 계정이 있는지 확인하세요. **No matching accounts**가 표시되면 위젯 설정에서 **즐겨찾기만 표시**(`Favorites only`)를 끄고 폴더 이름을 비운 뒤 새로고침하세요. [v0.7.45 빈 상태와 필터 동작](https://github.com/Open330/barshelf/blob/v0.7.45/Sources/MenubucketCore/OtpeekAdapter.swift)
