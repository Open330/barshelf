## Bitwarden CLI 준비하기

BarShelf v0.7.45 카탈로그에 포함된 Bitwarden 위젯 **0.5.2**는 **BarShelf 0.7.30 이상**이 필요합니다. Bitwarden CLI를 설치하세요. Homebrew를 사용한다면 `brew install bitwarden-cli`로 설치할 수 있습니다. 터미널에서 `bw --version`으로 CLI가 설치됐는지 확인하세요. 로그인은 위젯 카드에서 진행합니다. 터미널에 이미 로그인되어 있다면 그 프로필의 서버와 이메일을 제안값으로 불러올 수 있습니다. [Bitwarden CLI 안내](https://bitwarden.com/help/cli/)

## 설치하고 BarShelf에서 로그인하기

1. 이 페이지의 **설치 방법**을 여세요. 수동으로 설치하려면 [v0.7.45 Bitwarden 패키지](https://raw.githubusercontent.com/Open330/barshelf/8b32913a9c179751e4864ed5699bd82548b8ca01/registry/packages/v0.7.45/bitwarden.mbw)를 받은 뒤 다운로드한 폴더에서 `barshelf install ./bitwarden.mbw`를 실행하세요. [BarShelf CLI 안내](/guides/cli/)
2. BarShelf에서 위젯의 접근 요청을 확인하고 승인하세요. 패키지는 CLI 상태 확인을 위한 `/bin/sh` 실행, 잠금 해제와 항목 사용을 위한 Bitwarden 보관함 접근, 동기화 지연 알림을 선언합니다. 실제 알림 표시 여부는 macOS의 BarShelf 알림 설정에서 따로 제어합니다. [권한과 문제 해결](/guides/permissions-and-troubleshooting/)
3. 카드에서 **로그인**을 누르세요. BarShelf 로그인 창에서 서버와 이메일을 확인하세요. 터미널 로그인 정보가 미리 채워질 수 있고, bitwarden.com을 쓴다면 서버 칸을 비워 두면 됩니다. 창에 마스터 비밀번호를 입력하고 **로그인**을 누르세요.
4. 2단계 로그인 창이 뜨면 인증 방법을 고르고 코드를 입력하세요. 이메일 2단계 인증 코드를 새로 받으려면 **이메일**을 선택하고 코드 칸을 비운 채 계속하세요. 2단계 로그인을 설정하지 않은 계정에서 Bitwarden이 이메일로 새 기기를 확인하는 경우 **API 키 사용…**을 선택한 뒤, Bitwarden 웹 보관함에서 개인 API 키를 확인해 창의 안내에 따라 입력하세요.

## 잠긴 보관함 다시 열기

카드에서 **잠금 해제**를 누르고 BarShelf 창에 마스터 비밀번호를 입력하세요. **앞으로 8시간 동안 Touch ID로 다시 열기** 옵션을 켜 둬서 **Touch ID로 열기**가 표시되면 지문을 사용하거나 **비밀번호 사용**을 누르세요. 보관함은 10분간 사용하지 않거나 잠금 해제 후 한 시간이 지나면 잠깁니다. 화면 잠금과 Mac 잠자기 때도 잠깁니다. 잠금을 풀면 BarShelf의 보관함 사본이 동기화됩니다.

Touch ID로 다시 열기를 켜면 유휴 시간 초과, 화면 잠금 또는 잠자기 때 BarShelf는 세션을 메모리에 봉인합니다. BarShelf가 사용하는 별도 Bitwarden CLI 프로필은 마지막 비밀번호 입력부터 최대 8시간 동안 잠금 해제 상태를 유지할 수 있습니다. 카드에서 **잠그기**를 누르면 이 프로필도 즉시 잠깁니다. BarShelf를 종료하거나 등록된 지문이 바뀌거나 8시간이 지나면 프로필이 잠깁니다.

- CLI를 찾지 못하거나 응답하지 않으면 터미널에서 `command -v bw`와 `bw status`를 확인한 뒤 카드를 새로고침하세요. 접근을 거부했다면 **BarShelf 설정 → 개인정보 보호**에서 위젯을 확인하세요.
- 카드에 **로그인**이 표시되면 다시 로그인하세요. 계정이나 서버를 바꾸려면 보관함을 잠근 뒤 **로그아웃…**을 누르고 확인한 다음 새 계정으로 로그인하세요. BarShelf는 자체 CLI 프로필을 사용하므로 터미널 로그인은 유지됩니다.
