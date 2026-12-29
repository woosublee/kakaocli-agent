# Changelog

### v0.7.0 - woosublee 포크 (2026-12)
- 읽기: 오픈채팅 발신자, 방 이름, 방과 메시지 종류, 삭제 메시지 숨김, 여러 키워드와 기간 검색
- 보내기: 방을 확인한 뒤 백그라운드로 보내고 DB로 확인. 받는 방은 `--chat-id`, `--chat`, `--me`로 지정(원본의 `send "이름" "문구"` 형식은 바뀜)
- 예약: `schedule` 명령과 launchd 작업, 매일 고정 문구(`kakao-daily`), 링크 목록 옮기기
- 설치, 제거 스크립트(`local/`), 새로 쓴 Claude Code 스킬
- 받은 파일(`kakao_getfile.py`)과 사진(`kakao_getimage.py`) 저장

### v0.5.0 - Chat Harvest (Phase 4)
- `harvest` command: bulk-capture chat display names and load message history
- Vision framework OCR to locate "View Previous Chats" button
- CGEvent-based clicking for reliable UI interaction
- CGWindow API for paywall popup detection
- Auto-dismiss Talk Drive Plus paywall dialogs
- MetadataStore: persistent chatId → displayName at `~/.kakaocli/metadata.json`
- `query` command: raw read-only SQL queries against the decrypted database

### v0.4.1 - Robust Auto-Login
- Fix credential storage: switch from Security framework to `security` CLI
- Fix state detection: use status bar menu when AX window is not visible
- Fix login transition: non-aggressive polling avoids interfering with login flow

### v0.4.0 - App Lifecycle & Login (Phase 3.5)
- `login` command: store/check/clear credentials (macOS Keychain)
- AppLifecycle: auto-launch KakaoTalk, auto-login via AX automation
- `ensureReady()` called before all send operations

### v0.3.0 - Agent Integration (Phase 3)
- `sync` command with `--follow` for real-time NDJSON message streaming
- Webhook support: `--webhook <url>` POSTs new message batches
- AGENTS.md: AI agent integration instructions

### v0.2.0 - UI Automation (Phase 2)
- Send messages via macOS Accessibility API
- `send` command with chat name matching
- `--me` flag for self-chat (나와의 채팅) via badge detection
- `inspect` command to dump UI element tree

### v0.1.0 - Database Reader (Phase 1)
- SQLCipher database decryption (PBKDF2-SHA256, cipher_default_compatibility=3)
- Auto-detect device UUID, user ID, container path
- `auth`, `chats`, `messages`, `search`, `schema`, `status` commands
- JSON output for all read commands
