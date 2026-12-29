#!/usr/bin/env python3
"""대화방에서 받은 사진을 저장한다. 방을 열지 않고, 크기와 (기록돼 있으면) 해시를 원본과 대조한다.

  kakao_getimage.py <방 ID> <저장 폴더>                가장 최근 사진 메시지 하나(묶음 사진이면 전부)
  kakao_getimage.py <방 ID> <저장 폴더> --last 3       최근 사진 메시지 3개
  kakao_getimage.py <방 ID> <저장 폴더> --id 12345     그 번호의 메시지. 번호는 messages --json의 id
"""
import argparse, hashlib, json, os, subprocess, sys
from datetime import datetime
from urllib.parse import urlparse

CLI = os.path.expanduser("~/.local/opt/kakaocli/bin/kakaocli")
p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
p.add_argument("chat", type=int); p.add_argument("folder")
which = p.add_mutually_exclusive_group()
which.add_argument("--last", type=int, default=1); which.add_argument("--id", type=int)
a = p.parse_args()

# 2는 사진 한 장, 27은 묶음 사진. 삭제된 메시지는 번호가 달라 빠진다
only = f"AND logId={a.id}" if a.id is not None else ""
done = subprocess.run([CLI, "query", f"SELECT logId, type, sentAt, attachment FROM NTChatMessage WHERE chatId={a.chat} "
                       f"AND type IN (2, 27) {only} ORDER BY sentAt DESC, logId DESC LIMIT {max(a.last, 1)}"],
                      capture_output=True, text=True)
if done.returncode: sys.exit(f"kakaocli 실패: {done.stderr.strip()}")
rows = json.loads(done.stdout)
if not rows: sys.exit("그 방에서 사진을 찾지 못함")

folder = os.path.expanduser(a.folder)
os.makedirs(folder, exist_ok=True)
failed = 0
for log_id, kind, sent, attachment in reversed(rows):
    d = json.loads(attachment)
    urls = [d["url"]] if kind == 2 else d["imageUrls"]
    sizes = [d.get("s")] if kind == 2 else d.get("sl") or []
    hashes = [d.get("cs")] if kind == 2 else d.get("csl") or []
    for i, url in enumerate(urls):
        size, digest = (x[i] if i < len(x) else None for x in (sizes, hashes))
        ext = os.path.splitext(urlparse(url).path)[1].lower()
        if ext not in (".jpg", ".jpeg", ".png", ".webp", ".gif", ".heic"): ext = ".jpg"
        name = f"{datetime.fromtimestamp(int(sent)):%Y%m%d_%H%M}_{log_id}" + (f"_{i + 1}" if len(urls) > 1 else "") + ext
        path = os.path.join(folder, name)
        if os.path.exists(path): print(f"이미 있음: {path}"); continue
        if not url.startswith("https://talk.kakaocdn.net/"): print(f"예상과 다른 첨부 주소라 받지 않음: {name}"); failed += 1; continue
        got = subprocess.run(["curl", "-sS", "-f", "--max-time", "60", url], capture_output=True)
        if got.returncode: print(f"내려받기 실패(보관 기간이 지났을 수 있음): {name}"); failed += 1; continue
        if (size and len(got.stdout) != int(size)) or (digest and hashlib.sha1(got.stdout).hexdigest().upper() != digest.upper()):
            print(f"크기나 해시가 원본과 달라 저장하지 않음: {name}"); failed += 1; continue
        with open(path, "xb") as f: f.write(got.stdout)
        checked = " ".join(n for n, v in (("크기", size), ("해시", digest)) if v)
        print(f"저장: {path} ({len(got.stdout)}바이트, {checked + ' 일치' if checked else '대조할 기록 없음'})")
sys.exit(1 if failed else 0)
