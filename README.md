# kakaocli

맥용 카카오톡의 대화를 읽고, 검색하고, 확인된 방에만 메시지를 보내는 CLI.
Claude Code 같은 AI 에이전트에게 "카톡 새 얘기 정리해 줘", "이 방에 이렇게 답장해 줘"를 맡길 수 있다.

> A fork of [silver-flight-group/kakaocli](https://github.com/silver-flight-group/kakaocli) (MIT) for KakaoTalk on macOS.
> It adds verified background sending, scheduling, daily messages, link relays and a Claude Code skill. Documentation is in Korean.

## 원본에서 달라진 점

- **읽기:** 오픈채팅 발신자와 방 이름, 메시지 종류, 답장 원문, 파일명을 보여 준다. 삭제된 메시지는 내용을 숨긴다. 이름이 겹치는 방은 후보 ID를 보여 주고 멈춘다. 여러 낱말과 기간으로 검색한다.
- **보내기:** 카카오톡을 앞으로 띄우거나 키보드, 마우스를 움직이지 않는다. 방을 확인한 뒤 보내고, 보냈는지 DB로 확인한다.
- **예약과 자동 전송:** 한 번 예약, 매일 고정 문구, 다른 방의 링크 목록 옮기기.
- **Claude Code 스킬:** 새 대화 모아 읽기, 월별 로그, 받은 파일과 사진 저장, 확인받고 보내기.
- **안전장치:** 평소 쓰는 명령은 나와의 채팅으로만 보낼 수 있다.

## 설치

macOS 14 이상, 맥용 카카오톡(로그인된 상태), Xcode 명령줄 도구, Homebrew가 필요하다.

```bash
xcode-select --install          # 이미 있으면 생략
brew install sqlcipher
git clone https://github.com/woosublee/kakaocli-agent.git
cd kakaocli-agent
local/build.sh test             # 테스트
local/install.sh                # 빌드, 서명, 설치, 예약 작업 등록(반복 실행 가능)
```

| 위치 | 내용 |
|---|---|
| `~/.local/bin/kakaocli` | 평소 쓰는 명령. 다른 사람에게 보내기 같은 위험한 기능을 막음 |
| `~/.local/opt/kakaocli/bin/kakaocli` | 실제 실행 파일. 확인을 마친 메시지를 다른 방에 보낼 때만 직접 씀 |
| `~/.kakaocli` | 예약 목록, 설정(`daily.json`, `relay.json`, `rooms.json`), 로그 |
| launchd `local.kakaocli.schedule` | 30초마다 예약을 확인해 보냄 |
| launchd `local.kakaocli.daily` | 0시에 고정 문구를 대기열에 넣음. 설정이 없으면 아무 일도 하지 않음 |

`~/.local/bin`이 PATH에 없으면 추가한다.

### macOS 권한

시스템 설정 > 개인정보 보호 및 보안에서 켠다.

- **전체 디스크 접근 권한:** 대화 DB 읽기에 필요하다.
- **손쉬운 사용:** 보내기에 필요하다.

터미널에서 직접 실행할 때는 **터미널 앱**에, 예약과 자동 전송에는 **`~/.local/opt/kakaocli/bin/kakaocli`**에 두 권한을 각각 켠다.
창에서 `Cmd+Shift+G`를 누르면 숨은 폴더의 경로를 입력할 수 있다. 자동화 허용을 물으면 카카오톡만 고르고 "항상 허용"으로 둔다.

같은 인증서로 서명해 다시 설치하면 권한이 유지된다. 개발자 인증서가 없으면 임시 서명되므로, 다시 설치한 뒤 권한을 새로 켜야 할 수 있다.

### 확인

```bash
kakaocli chats --limit 10
kakaocli send --me "테스트"
```

### 제거

```bash
~/.local/opt/kakaocli/uninstall.sh         # 미리보기
~/.local/opt/kakaocli/uninstall.sh --yes   # 제거. ~/.kakaocli의 설정은 남김
```

## 읽기

방을 열지 않으므로 읽음 처리되지 않는다. 화면이 잠겨 있어도 된다. 모두 `--json`을 붙일 수 있다.

```bash
kakaocli chats                                          # 방 목록과 ID
kakaocli messages --chat "방 이름" --since 24h          # 이름이 여러 방과 겹치면 후보 ID를 보여 주고 멈춤
kakaocli messages --chat-id 123 --since "2026-12-18 09:00"
kakaocli messages --chat-id 123 --before 456            # 456번 메시지보다 앞의 대화
kakaocli search 견적 계약 --since 7d --exclude-channels  # 하나라도 들어 있으면 나옴. 채널(광고) 제외
```

## 보내기

```bash
kakaocli send --me "문구"                                # 나와의 채팅
kakaocli send --chat-id 123 --dry-run "문구"             # 방을 찾을 수 있는지만 확인
~/.local/opt/kakaocli/bin/kakaocli send --chat-id 123 "문구"   # 다른 방. 방과 문구를 확인한 뒤에만
```

- 화면의 방 이름이 DB에서 한 방에만 해당하고, 연 창에 그 방의 최근 메시지가 보여야 보낸다. 같은 이름의 방은 마지막 메시지로 구분한다.
- 채팅창은 잠깐 열렸다 닫힌다. 이때 그 방의 메시지가 읽음 처리될 수 있다.
- 쓰다 만 글이 있으면 건드리지 않고 멈춘다.
- 확인되지 않으면 종료 코드 2로 끝나고 다시 보내지 않는다. 카카오톡에서 직접 확인한다.
- **화면이 잠겨 있으면 보낼 수 없다.** macOS가 잠긴 동안 카카오톡 창을 감춘다.

## 예약

```bash
kakaocli schedule add --me --at "2026-12-20 09:00" "문구"   # 18:30(오늘), +30m도 가능
~/.local/opt/kakaocli/bin/kakaocli schedule add --chat-id 123 --at 18:30 "문구"   # 다른 방
kakaocli schedule list
kakaocli schedule cancel 3
```

예약한 시각에서 2분이 지나면 보내지 않고 알림을 띄운다. 맥이 켜져 있고 화면 잠금이 풀려 있어야 한다.

## 매일 같은 문구 보내기

```bash
cp examples/daily.json ~/.kakaocli/daily.json   # 방 ID, 이름, 문구를 고친다
kakao-daily --list                # 오늘 나갈 문구
kakao-daily --list 2027-01-01     # 그날 나갈 문구
kakao-daily --test                # 나와의 채팅으로만 보내 확인
```

| 항목 | 뜻 |
|---|---|
| `until` | 이 시각까지 못 보내면 그날은 보내지 않음 |
| `rooms` | 보낼 방의 `id`와 `name`. `kakaocli chats`에서 확인 |
| `text` | 문구. 줄바꿈은 `\n` |
| `days` | 보내는 요일(0=일 … 6=토). 없으면 매일 |
| `last` | 보내는 마지막 날. 없으면 계속 |

- 설정만 고치면 다음 0시부터 적용된다. 다시 설치하지 않아도 된다.
- 첫 줄이 같은 메시지를 그날 그 방에 이미 보냈으면 건너뛴다. 그래서 같은 방의 문구는 첫 줄이 서로 달라야 한다.
- 0시가 아닌 시각에 보내려면 `local/local.kakaocli.daily.plist`의 `Hour`, `Minute`와 설정의 `until`을 함께 바꾸고 `local/install.sh`를 다시 실행한다.

## 다른 방의 링크 목록 옮기기

정한 사람이 매일 한 방에 올리는 링크 목록을 다른 방에 그대로 보낸다. 올린 사람과 두 방에 양해를 구하고 쓴다.

```bash
kakaocli messages --chat-id 123 --since 24h --json   # sender_id가 올린 사람의 ID
cp examples/relay.json ~/.kakaocli/relay.json        # 고친 뒤 저장하면 바로 적용
```

| 항목 | 뜻 |
|---|---|
| `name` | 규칙 이름. 규칙마다 하루 한 번만 옮김 |
| `fromChat`, `sender` | 글이 올라오는 방 ID, 올리는 사람 ID |
| `toChat`, `toName` | 보낼 방 ID와 이름 |
| `linkPrefix` | 모든 링크의 앞부분. 그 뒤에는 영문과 숫자만 허용 |
| `linkCount` | 링크 개수. 정확히 맞아야 함 |
| `from`, `until` | 확인하는 시간대 |

번호와 정해진 주소의 링크로만 이루어진 글만 옮긴다. 모양이 다르면 알림만 띄우고, 글이 없으면 아무 일도 하지 않는다.

## 내 스크립트에서 보내기

크롤러나 정기 작업의 결과를 보낼 때는 대기열에 넣는다. 이 명령은 macOS 권한이 필요 없고, 실제 확인과 전송은 예약 작업이 한다.

```bash
~/.local/opt/kakaocli/bin/kakaocli schedule queue \
  --chat-id 123 --name "방 이름" --until 00:30 \
  --once-per-day "오늘의 링크" -- "오늘의 링크
https://example.com/today"
```

- `--until`까지 못 보내면 보내지 않는다. 카카오톡을 쓰는 중이거나 화면이 잠겨 있으면 그때까지 기다린다.
- `--once-per-day`에 적은 말로 시작하는 메시지를 오늘 그 방에 이미 보냈으면 건너뛴다. 직접 보낸 것도 포함한다.
- `--rehearse`를 붙이면 방 확인까지만 하고 보내지 않는다.

## Claude Code에서 쓰기

```bash
mkdir -p ~/.claude/skills
ln -s "$PWD/skills/kakaocli" ~/.claude/skills/kakaocli
cp examples/rooms.json ~/.kakaocli/rooms.json       # 자주 볼 방을 적는다
```

그다음 Claude Code에 말하면 된다.

| 이렇게 말하면 | 하는 일 |
|---|---|
| "카톡 새 얘기 정리해 줘" | `rooms.json`의 방에서 지난번 이후 대화를 모두 읽고, 할 일부터 요약하고 로그에 기록 |
| "프로젝트 방에서 견적 얘기 찾아 줘" | 방과 기간을 좁혀 검색 |
| "홍길동한테 내일 2시 괜찮다고 답장해 줘" | 앞뒤 대화를 읽고 문구를 만들어 방 이름과 함께 보여 준 뒤, 확인하면 한 번만 전송 |
| "내일 아침 9시에 이 방에 보내 줘" | 확인받고 예약 |
| "방금 올라온 PDF 받아 줘" | 방을 열지 않고 내려받아 원본과 크기, 해시를 대조 |
| "방금 올라온 사진 봐 줘" | 사진을 내려받아 직접 보고 내용을 설명. 묶음 사진은 전부 |

`rooms.json` 항목:

| 항목 | 뜻 |
|---|---|
| `rooms` | 새 대화를 모아 볼 방의 ID와 표시할 이름 |
| `people_pattern` | 연락처를 `홍 길동 과장님`처럼 일정한 형태로 저장했다면, 그 형태의 정규식. 맞는 1:1 방과 단체방이 자동으로 포함됨. 필요 없으면 지움 |
| `log_dir` | 월별 로그를 둘 폴더. 옵시디언 vault 안의 폴더도 된다. 로그의 `synced_until`이 다음에 읽을 시작점이 됨 |

스크립트만 따로 쓸 수도 있다.

```bash
python3 skills/kakaocli/kakao_new.py rooms
python3 skills/kakaocli/kakao_new.py new --since 2026-12-01
python3 skills/kakaocli/kakao_getfile.py 123 "자료.pdf" ~/Downloads
python3 skills/kakaocli/kakao_getimage.py 123 ~/Downloads             # 가장 최근 사진. --last 3, --id 456도 가능
```

읽은 대화와 사진은 사용하는 AI 서비스로 전송된다. 필요한 방과 기간만 읽고, 회사 대화라면 회사의 AI 도구 사용 기준을 먼저 확인한다.
다른 에이전트는 [AGENTS.md](AGENTS.md)를 따르면 된다.

## 알려진 한계

- 카카오톡 26.8.0, macOS 27.4, Apple Silicon에서 확인했다. 카카오톡 26.10에서 사용자 ID 위치가 바뀌어 DB를 못 읽는다는 보고가 있다([openkakao-cli #93](https://github.com/JungHoonGhae/openkakao-cli/issues/93)). 업데이트 전에 확인한다.
- 이 맥의 카카오톡이 로그인돼 있어야 새 메시지를 받고 보낼 수 있다.
- 글자만 보낼 수 있다. 사진과 파일은 받을 수만 있다.
- 카카오 서버의 보관 기간이 지난 사진과 파일은 받지 못한다. 동영상 받기는 아직 없다.
- `status`는 1분 넘게 걸릴 수 있다.
- `login`, `harvest`, `inspect`, `sync`는 원본 기능이다. 이 포크에서 검토하거나 고치지 않아 평소 쓰는 명령에서는 막아 둔다.

## 주의

카카오와 관련 없는 비공식 도구이며, "카카오톡"은 카카오의 상표다. 내 컴퓨터에 저장된 내 대화를 읽기 전용으로 읽고 맥용 카카오톡 화면을 자동화할 뿐, 카카오 서버의 API를 호출하거나 앱을 고치지 않는다(받은 파일과 사진 저장은 첨부 주소에서 내려받는다).
자동 전송을 과하게 쓰면 계정이 제한될 수 있다. 광고나 대량 발송에 쓰지 않는다. 사용에 따른 책임은 사용자에게 있다.

## 만든 사람과 라이선스

[MIT](LICENSE). 원본은 Silver Flight Group의 [Brian ByungHyun Shin](https://github.com/brianshin22)이 만들었고, DB 복호화 방식은 [blluv의 연구](https://gist.github.com/blluv/8418e3ef4f4aa86004657ea524f2de14)에 바탕을 둔다.
백그라운드 보내기 방식은 [openkakao-cli](https://github.com/JungHoonGhae/openkakao-cli)를 참고했다. 고지는 [NOTICE](NOTICE)에 있다.
이 포크의 수정은 [Claude Code](https://claude.com/claude-code)와 함께 만들었다. 변경 이력은 [CHANGELOG.md](CHANGELOG.md).
