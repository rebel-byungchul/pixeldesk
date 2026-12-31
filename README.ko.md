# PixelDesk

[English](README.md)

**남는 미니 모니터를 픽셀 AI 대시보드로 바꿔 주는 macOS 앱.** 별도 기기나 펌웨어가 필요 없다. 작은 화면을 꽂으면 시계, 시스템 상태, AI 사용 한도(Claude, Codex, agy, Cursor, Copilot, Grok, DeepSeek, Qwen, MiniMax, Muse)를 보여주고, 캐릭터가 CPU 사용률에 맞춰 걸어 다닌다. 모니터가 없으면 작은 창으로 쓸 수 있다.

![PixelDesk](docs/demo.gif)

모니터 모양에 맞춰 배치가 바뀐다. 3:2, 16:9, 1920x480 같은 가로형, 480x1920 같은 세로형을 모두 채운다.

![가로형, 3:2, 세로형 모니터](docs/monitors.png)

## 준비물
- macOS 13 이상, Apple 칩 또는 인텔. macOS 27과 Apple 칩에서 확인했다. 그보다 오래된 버전과 인텔은 빌드만 되고 아직 실제로 써 보지는 못했다.
- 보고 싶은 서비스의 공식 CLI(명령은 [아래](#숫자의-출처) 참고). DeepSeek는 CLI가 없어 API 키가 필요하다. 흔한 설치 위치(`~/.local/bin`, Homebrew, npm, nvm, bun, volta 등)는 알아서 찾는다. 다른 폴더라면 설정 > 일반에 입력한다.
- `jq`: 말풍선을 쓸 때만 필요하다. 최신 macOS에는 들어 있고, 없으면 `brew install jq`

## 설치
### 내려받기
1. [PixelDesk.zip](https://github.com/rebel-byungchul/pixeldesk/releases/latest/download/PixelDesk.zip)을 받아 압축을 풀고 PixelDesk를 응용 프로그램 폴더로 옮긴다.
2. Apple 공증을 받지 않은 앱이라 처음에는 macOS가 막는다. 한 번 연 뒤 시스템 설정 > 개인정보 보호 및 보안에서 **그래도 열기**를 누르거나, 다음을 실행한다.
   ```sh
   xattr -dr com.apple.quarantine /Applications/PixelDesk.app
   ```
3. 저절로 켜지게 하려면 설정 > 일반에서 **로그인할 때 자동 실행**을 켠다.

이 파일은 여기 있는 소스로 [GitHub Actions](.github/workflows/release.yml)가 테스트하고 만든다. 업데이트할 때는 PixelDesk를 종료하고 앱을 바꿔 넣는다.

### 직접 빌드하기
Command Line Tools(`xcode-select --install`)만 있으면 된다. Xcode는 필요 없다.
```sh
git clone https://github.com/rebel-byungchul/pixeldesk.git
cd pixeldesk
./install.sh
```
빌드해서 `~/Applications`에 설치하고, 지금과 로그인할 때마다 실행한다. 다시 실행하면 업데이트된다.

지우려면 설정의 작업 상태 표시를 모두 끈 뒤 다음을 실행한다.
```sh
launchctl bootout gui/$(id -u)/local.pixeldesk
rm -r ~/Library/LaunchAgents/local.pixeldesk.plist ~/Applications/PixelDesk.app # 또는 /Applications/PixelDesk.app
```
추가한 계정의 로그인은 설정에서 제거해야 지워진다.

## 사용
위젯을 오른쪽 클릭해 **설정…**을 고르거나, 켜져 있는 앱을 다시 연다.

![설정 창](docs/settings.png)

- **일반**: 로그인할 때 자동 실행, 표시할 곳(연결된 모니터나 끌어서 옮길 수 있는 작은 창). 도트 크기는 모두 같고, 배치가 늘어나 화면을 채운다. 고른 모니터를 빼면 숨고 다시 꽂으면 돌아온다. 정한 시간에 화면을 어둡게 하거나(검은 막을 덮으며 모니터 백라이트는 그대로다), 한도가 80%, 95%를 넘거나 많이 쓴 한도가 초기화될 때 macOS 알림을 받을 수도 있다.
- **위젯**: 12시간제·24시간제, 상태 줄 네 칸에 보여줄 항목. CPU, 메모리, GPU, 다운로드, 업로드, 디스크 사용량, 디스크 읽기, 디스크 쓰기, 스왑, 배터리, 발열 단계, 켜진 시간 중에서 고르거나 비워 둔다. 고른 항목만 측정한다. **데모 모드**는 사진과 영상을 찍을 때 계정 이름, 사용량, 프로젝트 이름을 예시로 바꾼다.
- **계정**: 추가, 제거, 표시, 이름 바꾸기, 로그인. 계정마다 상태와 한도, 조회에 실패한 이유가 나온다. 한 화면에 다 들어가지 않으면 8초마다 쪽을 넘긴다.
- **캐릭터**: Claude Code, Codex, agy 작업을 둘 이상 함께 돌리면 작업마다 캐릭터가 하나씩 나와 프로젝트 이름을 달고 다닌다. 일하는 동안은 왔다 갔다 하고, 승인이 필요하면 손을 흔들고, 끝나면 기뻐한다. 고른 캐릭터가 맨 앞이고 나머지가 차례로 나온다. 고를 수 있는 것은 Claude 마스코트, 고양이, 강아지, 오리, 슬라임, 유령, 공룡, 로봇이다.

### 작업 상태 표시
설정 > 캐릭터 > **작업 상태 표시**에서 CLI마다 켠다. 따로 로그인한 계정의 작업도 함께 나온다.

| CLI | 훅을 넣는 파일 | 보이는 것 |
|---|---|---|
| Claude Code | `~/.claude/settings.json` | 작업 중, 승인·답변 대기, 완료 |
| Codex | `~/.codex/hooks.json` | 위와 같다. 단, `codex`를 실행해 `/hooks`를 입력하고 PixelDesk 훅을 승인해야 한다 |
| agy | `~/.gemini/config/hooks.json` | 작업 중과 완료. agy는 승인 대기를 알려주지 않는다 |

다른 훅과 설정은 그대로 두고 파일 옆에 백업을 만든다. 이름 색으로 CLI를 구분한다. Claude Code는 주황, Codex는 흰색, agy는 파랑이다.

![캐릭터](docs/characters.png)

앱은 시스템 언어가 한국어면 한국어, 아니면 영어로 나온다.

### 계정
- 설정 > 계정에서 **+**를 누르고 서비스를 고른 뒤, 두 가지 방식 중 하나를 고른다. CLI가 있는 서비스는 모두 같은 방식을 쓴다.
  - **터미널에서 쓰는 계정**: 명령에 이미 로그인된 계정을 그대로 보여준다. 따로 로그인하지 않아도 되고, 서비스마다 하나다.
  - **다른 계정으로 로그인**: PixelDesk에만 보관하는 로그인이다. 터미널 계정은 바뀌지 않고 원하는 만큼 추가할 수 있다. Claude, Codex, MiniMax만 되고, 나머지는 로그인을 하나만 저장할 수 있다.
- DeepSeek는 CLI가 없어 API 키를 넣는다. 키는 macOS 키체인에 저장하고 `api.deepseek.com`에만 보낸다.
- agy 다음에 나오는 서비스는 코드를 보여주거나 질문을 하는 경우가 있어 터미널 창에서 로그인한다.
- 팀 계정은 조직 이름, 나머지는 `CLAUDE`, `CODEX` 같은 서비스 이름으로 표시한다. 조직 이름이 모두 같은 말로 시작하면 그 부분은 뺀다(`Acme-North`, `Acme-South` → `NORTH`, `SOUTH`). 설정의 **이름**에서 짧은 이름을 직접 정할 수도 있다(영문, 숫자).

### 다른 계정에서 대화 이어서 하기 (베타)
한 계정의 한도를 다 썼을 때 다른 계정으로 이어서 할 수 있다. 설정 > 일반에서 켠 뒤, 위젯을 오른쪽 클릭해 **대화 이어서 하기 (베타)**에서 최근 사흘 동안 쓴 Claude Code 대화와 옮길 계정을 고른다. 복사본이 터미널에서 열리고 원래 대화는 바뀌지 않는다.
- Claude Code에서 다른 Claude 계정이나 Codex로 옮길 수 있다. `claude --resume`과 Codex의 자체 가져오기 기능을 쓴다. Codex에서 Claude로는 안 된다.
- 대화 전체를 고른 계정으로 보내므로, 다른 조직의 계정이면 옮겨도 되는지 먼저 확인한다. 긴 대화는 처음부터 다시 읽느라 그 계정의 한도를 꽤 쓴다.
- 저절로 옮겨지는 일은 없다. Codex로는 주고받은 내용 위주로 넘어가고, Claude 설정은 넘어가지 않는다.
- 따로 로그인한 Claude 계정에서 이어간 대화는 그 계정 폴더에 저장되고, 계정을 제거하면 함께 휴지통으로 간다.

### 화면 읽기
| 표시 | 뜻 |
|---|---|
| `OK?` / `DONE!` / 점 세 개 | 작업이 승인·답변 대기 / 완료(클릭하거나 10분 지나면 사라짐) / 작업 중. 프로젝트 폴더 이름이 함께 나온다. |
| `SERVER?` / `SERVER!` / 흐린 `SERVER` | 작업이 둘 이상일 때의 승인·답변 대기 / 완료 / 작업 중. 자리가 모자라면 승인이 필요한 작업의 이름부터 보여준다. |
| `SSD` / `RD` / `WR` / `SWP` | 디스크 사용량 / 초당 디스크 읽기와 쓰기 / 스왑 사용량 |
| `BAT` / `TMP` / `UP` | 배터리(전원 연결 중이면 파란색) / macOS가 알려주는 발열 단계(`OK`, `WARM`, `HOT`, `MAX`, 온도가 아님) / 켜진 시간 |
| 깜빡이는 한도 | 방금 80% 또는 95%를 넘음 |
| 색종이 | 절반 넘게 쓴 한도가 초기화됨 |
| `LOGIN` / `NO CLI` / `ERR` | 설정에서 로그인 필요 / CLI를 찾지 못함 / 조회 실패 |
| `5H` / `WEEK` / `MONTH`(`MO`) | 한도의 기간. 한도가 여럿이면 가장 많이 쓴 것을 보여주고, 나머지는 설정에 나온다. |
| `$12.34` | DeepSeek는 잔액, Cursor 회사 요금제는 한도를 알려주지 않아 이번 달에 쓴 금액 |
| 흐린 값 / `RESET` | 여러 번 연속으로 갱신되지 않음(Claude는 15분) / 초기화 시각이 지남 |

캐릭터는 CPU가 한가하면 졸고, 80%를 넘으면 뛴다.

## 숫자의 출처
조회는 토큰을 소비하지 않고, 위젯이 숨거나 화면이 꺼진 동안은 모두 멈춘다. 앱은 로그인 토큰을 직접 읽지 않고 공식 CLI만 실행한다. 직접 입력하는 DeepSeek API 키만 예외다.

숫자가 그대로인 계정은 간격을 최대 3배까지 늘려(길어도 15분) 덜 조회하고, 숫자가 바뀌면 바로 원래 간격으로 돌아온다. 네트워크 속도는 2초마다, 오가는 것이 거의 없으면 6초마다 잰다.

| 서비스 | 출처 | 간격 |
|---|---|---|
| Claude | `claude -p /usage` | 3분 |
| Codex | `codex app-server`의 `account/rateLimits/read` (주간 한도, 없으면 가장 긴 한도) | 3분 |
| agy | `agy usage --json` | 3분 |
| Grok | `grok agent stdio`의 `x.ai/billing`, 또는 `grok usage --json` | 6분 |
| Qwen | `qwencloud subscription tokenplan status` | 6분 |
| MiniMax | `mmx quota show` | 6분 |
| Muse | `muse usage --json` | 6분 |
| Copilot | `copilot --headless`의 `account.getQuota` | 15분 |
| DeepSeek | `GET api.deepseek.com/user/balance` | 15분 |
| Cursor | 뒤에서 여는 `cursor-agent`의 `/usage` 화면 | 30분 |

Copilot, Grok, DeepSeek, Qwen, MiniMax, Muse는 새로 넣은 것으로, 유료 계정이 아니라 예시 응답으로 시험했다. `ERR`가 나오면 [이슈](https://github.com/rebel-byungchul/pixeldesk/issues)로 알려 주면 된다.

훅은 세션 ID, 상태, 프로젝트 폴더 이름(전체 경로 제외)만 이 Mac에 저장하고 대화 내용은 저장하지 않는다.

## 개발
`./build.sh` 후 `build/PixelDesk.app/Contents/MacOS/PixelDesk --snapshot out.png demo -demo claude:3,codex:1`로 예시 데이터를 한 장 그려 볼 수 있다.

`./test.sh`는 임시 폴더에서 테스트를 돌리며, 로그인이나 설정을 건드리지 않는다. GitHub에서도 푸시와 풀 리퀘스트마다 자동으로 돌린다.

## 라이선스
[MIT](LICENSE). 표시하는 서비스들과 관계없는 비공식 프로젝트이며, 각 이름과 로고의 권리는 해당 회사에 있다.
