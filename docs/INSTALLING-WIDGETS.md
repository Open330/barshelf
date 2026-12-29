# 위젯 설치하기

BarShelf의 URL 설치 v1은 GitHub 저장소, 직접 아카이브, 딥링크를 같은 설치 파이프라인으로 처리한다. 설치된 위젯은 `~/Library/Application Support/barshelf/widgets/<manifest.id>/`에 복사되고, 앱이 실행 중이면 hot reload로 자동 반영된다.

관련 문서:

- 처음 시작하기: [`docs/GETTING-STARTED.md`](GETTING-STARTED.md)
- 제작자 배포 가이드: [`docs/PUBLISHING.md`](PUBLISHING.md)
- manifest 스펙: [`docs/WIDGET-SPEC.md`](WIDGET-SPEC.md)

## 지원 URL

### GitHub 저장소

저장소 전체를 설치한다.

```text
https://github.com/example/barshelf-widgets
```

특정 branch 또는 저장소 안의 하위 디렉터리만 설치할 수도 있다.

```text
https://github.com/example/barshelf-widgets/tree/main/widgets/clock
```

BarShelf은 GitHub API를 사용하지 않고, GitHub URL을 다음 다운로드 URL로 변환한다.

```text
https://codeload.github.com/{user}/{repo}/zip/refs/heads/{branch}
```

branch가 없으면 `main`을 먼저 시도하고, 실패하면 `master`를 폴백한다. `/tree/{branch}/{subdir}` URL이면 압축 해제 후 해당 `subdir` 안에서만 위젯을 찾는다.

### 직접 아카이브

`.zip` 또는 `.mbw` 아카이브 URL을 직접 설치할 수 있다.

```text
https://example.com/menu-widgets.zip
https://example.com/clock.mbw
```

아카이브를 임시 디렉터리에 풀고, repo 루트, 서브디렉터리, 멀티 위젯 저장소를 모두 지원하기 위해 `widget.json`을 포함한 모든 디렉터리를 후보로 찾는다.

### 딥링크

웹사이트나 README 버튼은 `barshelf://install?url=<percent-encoded-url>` 형식을 사용한다.

```text
barshelf://install?url=https%3A%2F%2Fgithub.com%2Fexample%2Fbarshelf-widgets
```

앱 번들의 `Info.plist`에는 `barshelf` URL 스킴이 등록되고, `AppDelegate.application(_:open:)` 진입점이 URL을 같은 설치 흐름으로 넘긴다.

## 설치 경로

### 갤러리에서 URL로 설치

1. 팝업의 ⋯ 메뉴 → **Add Widget…** 으로 BarShelf 창의 갤러리를 연다.
2. 위쪽의 **Install from URL…** 을 누른다.
3. GitHub 저장소, GitHub에 있는 xbar·SwiftBar 플러그인 스크립트(0.7.56부터), `.zip`, `.mbw` URL 중 하나를 붙여 넣는다.
4. 설치 확인 화면에서 위젯 이름, 버전, 요구 권한을 확인하고 설치한다.

### 딥링크로 설치

브라우저에서 `barshelf://install?url=...` 링크를 열면 BarShelf이 설치 확인 화면을 표시한다. 링크 안의 `url` 값은 반드시 percent-encoded URL이어야 한다.

### CLI로 설치

GUI 없이 설치하고 종료하려면 앱 번들 안의 실행 파일을 사용한다.

```bash
barshelf install https://github.com/example/barshelf-widgets
```

로컬 빌드 산출물에서 실행할 때는 다음처럼 경로를 붙인다.

```bash
dist/barshelf install https://github.com/example/barshelf-widgets
```

CLI 모드는 설치 확인 다이얼로그를 띄우지 않고 진행하며, 권한 요약을 stdout에 출력한다. 설치 성공은 exit code `0`, 실패는 exit code `1`로 종료한다. 이 명령은 향후 `barshelf` CLI의 기반이다.

## 설치 중 확인하는 내용

각 후보 디렉터리는 먼저 `widget.json` manifest로 디코딩된다. `id`와 `schemaVersion`은 필수이며, 스키마는 [`schema/widget-0.1.json`](../schema/widget-0.1.json)을 따른다.

설치 확인 화면은 위젯별로 다음 정보를 보여준다.

- 위젯 이름과 버전
- exec 권한: 실행할 command와 허용 인자 패턴
- Keychain 권한: `permissions.keychain: true` 여부
- 알림 권한: `permissions.notifications: true` 여부

기존 위젯과 같은 `manifest.id`를 설치하면 새 설치가 아니라 업데이트로 표시된다. 파일은 `~/Library/Application Support/barshelf/widgets/<manifest.id>/`에 복사된다.

설치가 끝나면 완료 알림에 성공한 위젯 수와 실패 사유가 표시된다. 단일 위젯을 설치했을 때는 완료 알림 대신 팝업이 자동으로 열리고 방금 설치한 위젯 페이지로 이동해 강조 표시된다.

갤러리에서도 설치된 위젯의 새 버전이 온라인 위젯 목록에 올라오면 카드 버튼이 **Update**로 바뀐다. 버전이 같으면 기존처럼 "Installed" 상태와 Reinstall 버튼이 표시된다.

## 권한 승인

URL 설치는 파일을 배치할 뿐 권한을 자동 승인하지 않는다. 설치 후 첫 실행 때 BarShelf의 기존 권한 승인 카드가 나타나며, 사용자가 승인해야 위젯이 실행된다.

업데이트에서 권한을 추가하거나 범위를 넓히면 다시 승인해야 한다. 새 권한이 기존에 승인한 범위 안에 들어오면 승인이 유지될 수 있다. 이 규칙은 같은 `manifest.id`의 업데이트에도 적용된다.

<!-- 스크린샷 자리: 권한 승인 카드의 exec/keychain/notifications 요약 -->

## 보안 제한

URL 설치 v1은 다음 제한을 적용한다.

- 다운로드 크기 제한: 128MB
- 압축 해제 후 총 크기 제한: 256MB
- zip entry의 `../` 경로 탈출 차단
- 심볼릭 링크 무시
- 자동 권한 승인 금지

## 문제 해결

### GitHub 저장소가 설치되지 않는다

branch를 지정하지 않은 URL은 `main`을 먼저 받고 실패하면 `master`를 시도한다. 저장소 기본 branch가 다른 이름이면 `/tree/{branch}` URL을 사용한다.

```text
https://github.com/example/barshelf-widgets/tree/release/widgets/clock
```

### 아카이브 안에 위젯이 여러 개 있다

정상이다. BarShelf은 `widget.json`을 포함한 모든 디렉터리를 찾아 멀티 위젯으로 설치한다. 특정 하위 디렉터리만 설치하려면 GitHub `/tree/{branch}/{subdir}` URL을 사용한다.

### 설치는 됐지만 위젯이 실행되지 않는다

갤러리에서 새로 설치한 기본 제공 위젯은 설치 창에서 **설치하고 허용**을 누를 때 승인된다(0.7.57부터). 그 밖의 위젯은 팝업에서 해당 위젯의 권한 승인 카드를 확인한다. `Approve`를 누르기 전에는 exec, Keychain, notifications 권한이 실행되지 않는다.

### 같은 위젯을 다시 설치하면 어떻게 되나

`manifest.id`가 같으면 `~/Library/Application Support/barshelf/widgets/<manifest.id>/` 위치를 업데이트한다. 권한 선언이 같으면 기존 승인 상태가 유지되고, 권한 선언이 바뀌면 다시 승인이 필요하다.

## 번들 위젯 자동 갱신

위젯의 동작은 `widget.json`과 `workflow.json`에 들어 있다 — 즉 **데이터**다.
소수점을 없애거나 경고 임계값을 옮기는 것은 코드 변경이 아니다. 그런데
첫 실행 시딩은 `.seeded-v1` 표식으로 한 번만 일어나기 때문에, 한 번 설치된
위젯은 처음 들어온 버전에 그대로 멈춰 있었다. 앱 릴리스에 고친 위젯을 실어
보내도 아무에게도 닿지 않았다.

BarShelf는 시작할 때, 위젯을 로드하기 직전에 **이미 설치된** 위젯 중 앱
번들이 더 높은 버전을 들고 있는 것만 교체한다. 범위는 일부러 좁다.

- 설치되어 있지 않은 위젯은 설치하지 않는다. 일부러 지운 위젯은 지워진 채로
  남는다.
- 디렉터리 이름이 아니라 `manifest.id`로 맞춘다. 시딩된 스타터는 폴더 이름
  (`today`)으로, 설치된 위젯은 id(`dev.barshelf.today`)로 들어 있기 때문이다.
- 심볼릭 링크는 건너뛴다. 복제한 위젯 사본이 그 형태인데, 실제 디렉터리를
  교체하면 모든 별칭이 새 사본을 가리키게 된다.
- 써 넣은 내용의 지문을 `.bundled-widgets.json`에 남기고, 파일이 그와 달라지면
  손대지 않는다. 직접 고친 위젯은 조용히 덮어쓰지 않는다. 갤러리의 명시적인
  "Update"는 그래도 덮어쓴다.
- 고친 것인지 알 수 없는 파일(`version`까지 바꿨거나 `.bundled-widgets.json`이
  없거나 깨진 경우)은 교체하기 전에 `widgets/` 옆의 `replaced-widgets/`에
  사본을 남긴다. 사본을 남길 수 없으면 교체하지 않는다. 0.7.49까지의 버전이
  이미 설치본으로 기록한 수정은 구분할 수 없어 사본을 남기지 않는다.

설정은 `prefs.json`에 위젯 id로 보관하므로 디렉터리를 통째로 교체해도 그대로
남는다. 교체는 설치와 같은 staging/backup 트랜잭션을 쓰므로, 실패하면 이전
위젯이 그대로 살아남는다.

개발 체크아웃(`./widgets/`가 있는 경우)에서는 동작하지 않는다.

### 개발 중인 `./widgets/`와 충돌한다

개발 모드에서는 현재 작업 디렉터리의 `./widgets/`가 사용자 설치 경로보다 먼저 로드된다. 같은 `manifest.id`가 양쪽에 있으면 `./widgets/` 쪽이 우선한다.
