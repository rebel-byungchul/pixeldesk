# PixelDesk

하기비스 미니 모니터(macOS 이름 `HDMI`, 1920x1280)용 픽셀 위젯. 시계, 시스템 상태, AI 사용량을 보여준다.

![예시 화면](docs/demo.png)

## 준비물
- macOS와 Command Line Tools(`xcode-select --install`). Xcode는 필요 없다.
- 사용량을 볼 서비스의 공식 CLI가 `~/.local/bin`에 있어야 한다: `claude`, `codex`, `agy`. 처음에는 설치된 서비스만 표시된다.
- 작업 상태 말풍선을 쓰려면 `jq`(`/usr/bin/jq`)와 아래 훅 설정

## 사용

- 설치/업데이트: `./install.sh` (`~/Applications`에 설치하고 로그인할 때 자동 실행)
- 위젯에서 오른쪽 클릭: Claude 계정 2개/Codex/agy 로그인, 표시할 계정 선택, 캐릭터 선택(Claude 마스코트/고양이), 새로고침, 종료 (Codex와 agy는 터미널 로그인을 공유)
- 다시 켜기: `open ~/Applications/PixelDesk.app`
- 다른 모니터에 띄우기: `defaults write local.pixeldesk screen "모니터 이름"` 후 다시 실행
- 디자인 확인: `build/PixelDesk.app/Contents/MacOS/PixelDesk --snapshot out.png [demo|empty]`

## 캐릭터
이 Mac의 CPU 사용률에 맞춰 걷는 속도와 다리 속도가 바뀐다. 평균 11% 미만이 10초쯤 이어지면 졸고(15% 이상이면 깸), 80% 이상이면 땀을 흘리며 뛴다(70% 미만이면 걷기).

## Claude Code 작업 상태와 알림
- 설정: `./install.sh` 실행 후 `hooks.example.json`의 항목을 `~/.claude/settings.json`의 `hooks`에 합친다(기존 훅은 지우지 말 것).
- 훅이 `hook.sh`를 실행해 세션별 상태만 저장한다. 말풍선 `OK?`는 승인·답변 대기, `DONE!`은 완료(10분 뒤 또는 클릭하면 사라짐), 점 세 개는 작업 중. 숫자는 세션 수.
- 한도가 80%, 95%를 넘으면 해당 칸이 1분간 깜빡이고, 절반 넘게 쓴 한도가 초기화되면 색종이가 15초간 날린다.
- `ERR`: 조회가 두 번 연속 실패했거나, 보여줄 값이 없는데 실패함.

## AI 사용량 출처 (3분마다, 토큰 소비 없음)
| 항목 | 출처 |
|---|---|
| Claude 1, 2 | 계정별 폴더(`~/Library/Application Support/PixelDesk/accounts/`)에 로그인해 둔 `claude -p /usage` |
| Codex | `codex app-server`의 `account/rateLimits/read` 중 주간 한도 |
| agy | `agy usage --json` |

15분 넘게 갱신되지 않은 값은 흐리게, 초기화 시각이 지난 값은 `RESET`으로 표시한다.

이름은 팀 계정이면 조직 이름, 개인 계정이면 `CLAUDE`, `CODEX`, `AGY`로 표시한다. 조직 이름은 로그인 정보에서 읽고, 조직들이 같은 말로 시작하면 그 부분은 뺀다(`Acme-North`, `Acme-South` → `NORTH`, `SOUTH`). 앱은 토큰을 읽지 않는다.

## 표시할 계정
오른쪽 클릭 → `표시할 계정`에서 Claude 1, Claude 2, Codex, agy를 켜고 끈다. 고른 개수에 맞춰 배치가 바뀌고, 끈 계정은 조회하지 않는다.

## 라이선스
[MIT](LICENSE)
