#!/usr/bin/env python3
"""대화방에서 받은 파일을 저장한다. 방을 열지 않고, 크기와 (기록돼 있으면) 해시를 원본과 대조한다.

  kakao_getfile.py <방 ID> "<파일명>" <저장 폴더>
"""
import hashlib, json, os, subprocess, sys, unicodedata

CLI = os.path.expanduser("~/.local/opt/kakaocli/bin/kakaocli")
if len(sys.argv) != 4: sys.exit(__doc__)
chat, name, folder = int(sys.argv[1]), sys.argv[2], os.path.expanduser(sys.argv[3])
same = lambda a, b: unicodedata.normalize("NFC", a or "") == unicodedata.normalize("NFC", b)

done = subprocess.run([CLI, "query", "SELECT message, attachment FROM NTChatMessage "
                       f"WHERE chatId={chat} AND type=18 ORDER BY sentAt DESC LIMIT 200"], capture_output=True, text=True)
if done.returncode: sys.exit(f"kakaocli 실패: {done.stderr.strip()}")
info = next((json.loads(a) for m, a in json.loads(done.stdout) if same(m, name)), None)
if not info: sys.exit("최근 파일 200개 안에 그 이름이 없음")
if not info["url"].startswith("https://talk.kakaocdn.net/"): sys.exit("예상과 다른 첨부 주소라 받지 않음")

path = os.path.join(folder, os.path.basename(name))
if os.path.exists(path): sys.exit(f"이미 있음: {path}")
got = subprocess.run(["curl", "-sS", "-f", info["url"]], capture_output=True)
if got.returncode: sys.exit("내려받기 실패. 보관 기간이 지났을 수 있음")
digest = info.get("cs")  # 해시가 기록되지 않은 파일도 있음
if len(got.stdout) != int(info["size"]) or (digest and hashlib.sha1(got.stdout).hexdigest().upper() != digest.upper()):
    sys.exit("크기나 해시가 원본과 달라 저장하지 않음")
os.makedirs(folder, exist_ok=True)
with open(path, "xb") as f: f.write(got.stdout)
print(f"저장: {path} ({len(got.stdout)}바이트, {'크기와 해시 일치' if digest else '크기 일치, 해시 기록 없음'})")
