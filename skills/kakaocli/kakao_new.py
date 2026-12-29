#!/usr/bin/env python3
"""정해 둔 방들의 새 대화를 모아 보여 준다(읽기 전용, 방을 열지 않아 읽음 처리 안 됨).

  kakao_new.py new                      로그의 synced_until 이후 전부
  kakao_new.py new --since 2026-12-01   지정 시각부터
  kakao_new.py rooms                    대상 방 목록과 마지막 대화 시각

설정: ~/.kakaocli/rooms.json (예시는 저장소의 examples/rooms.json)
"""
import argparse, glob, json, os, re, subprocess, sys, unicodedata
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime

CLI = os.path.expanduser("~/.local/bin/kakaocli")
CONFIG = os.path.expanduser("~/.kakaocli/rooms.json")
LIMIT = 2000
if not os.path.exists(CONFIG): sys.exit(f"설정 없음: {CONFIG}")
with open(CONFIG, encoding="utf-8") as f: config = json.load(f)
# 이름은 바뀔 수 있어 방은 ID로 찾는다
ROOMS = {int(i): name for i, name in config.get("rooms", {}).items()}
# 이 형태의 이름으로 저장된 사람과의 방(1:1, 그런 사람들만 있는 단체방)도 자동으로 넣는다. 없으면 쓰지 않음
PERSON = config.get("people_pattern")
PEOPLE = re.compile(rf"(?:{PERSON})(?:, (?:{PERSON}))*") if PERSON else None
LOGS = os.path.expanduser(config["log_dir"]) if config.get("log_dir") else None

def cli(*args):
    r = subprocess.run([CLI, *args, "--json"], capture_output=True, text=True)
    if r.returncode: sys.exit(f"kakaocli 실패: {r.stderr.strip()}")
    return json.loads(r.stdout)

def target_rooms():
    found = {c["id"]: unicodedata.normalize("NFC", c["display_name"] or "") for c in cli("chats", "--limit", "5000")}
    return {**ROOMS, **{i: f"[개인] {n}" for i, n in found.items() if i not in ROOMS and PEOPLE and PEOPLE.fullmatch(n)}}

def synced_until():
    found = []
    for path in glob.glob(os.path.join(glob.escape(LOGS), "*.md")) if LOGS else []:
        with open(path, encoding="utf-8") as f: m = re.search(r"^synced_until:\s*(\S+)", f.read(2000), re.M)
        if m: found.append(datetime.fromisoformat(m[1]).astimezone())
    return max(found, default=None)

def new(since):
    start = datetime.fromisoformat(since).astimezone() if since else synced_until()
    if not start: sys.exit("로그가 없음. --since YYYY-MM-DD 로 시작 시각을 지정")
    newest, total, quiet = start, 0, []
    names = target_rooms()
    read = lambda room: cli("messages", "--chat-id", str(room), "--since", start.strftime("%Y-%m-%d %H:%M"), "--limit", str(LIMIT))
    with ThreadPoolExecutor(4) as pool: every = list(pool.map(read, names))
    for name, found in zip(names.values(), every):
        if len(found) >= LIMIT: print(f"!! {name}: {LIMIT}건 한도에 걸림. 기간을 나눠 다시 조회")
        rows = []
        for m in reversed(found):
            at = datetime.fromisoformat(m["timestamp"].replace("Z", "+00:00")).astimezone()
            if at <= start: continue
            newest = max(newest, at)
            if m["type"] == "system": continue
            rows.append((at, m))
        if not rows: quiet.append(name); continue
        print(f"\n## {name} ({len(rows)}건)")
        day = None
        for at, m in rows:
            if at.date() != day: day = at.date(); print(f"### {day} ({'월화수목금토일'[at.weekday()]})")
            body = "(삭제된 메시지)" if m.get("deleted") else m.get("file_name") and f"[파일] {m['file_name']}" or m.get("text") or f"[{m['type']}]"
            if m["type"] in ("photo", "photos") and not m.get("deleted"): body = f"[사진 #{m['id']}]"  # 번호는 kakao_getimage.py --id
            reply = f"  ↩ {m['reply_to'][:60]!r}" if m.get("reply_to") else ""
            print(f"{at:%H:%M} {'나' if m['is_from_me'] else m.get('sender', '?')}: {body}{reply}")
        total += len(rows)
    if quiet: print(f"\n새 대화 없음: {', '.join(quiet)}")
    # 초까지 적어야 같은 분에 온 글을 다음번에 놓치지 않는다
    print(f"\n합계 {total}건, {start:%Y-%m-%dT%H:%M:%S} 이후. 로그에 적을 값 → synced_until: {newest:%Y-%m-%dT%H:%M:%S}")

def rooms():
    last = {c["id"]: c for c in cli("chats", "--limit", "5000")}
    for room, name in target_rooms().items():
        c = last.get(room)
        print(room, name, "| 방을 찾을 수 없음" if not c else f"| 현재 이름 {c['display_name']} | 마지막 {c.get('last_message_at')}")

p = argparse.ArgumentParser(); p.add_argument("command", choices=["new", "rooms"]); p.add_argument("--since")
a = p.parse_args(); new(a.since) if a.command == "new" else rooms()
