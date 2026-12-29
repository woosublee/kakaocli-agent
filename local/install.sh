#!/bin/zsh
# 빌드, 서명, 설치. 여러 번 실행해도 안전하다.
#   --binary-only  실행 파일만 설치하고 예약 작업과 명령 연결은 건드리지 않음
# 서명 인증서를 직접 고르려면 KAKAOCLI_SIGN_IDENTITY에 인증서 이름이나 해시를 넣는다("-"는 임시 서명).
set -e
R="${0:A:h:h}"; D="$HOME/.local/opt/kakaocli"; U="gui/$(id -u)"
"$R/local/build.sh" build -c release --product kakaocli

# 같은 인증서와 식별자로 서명해야 다시 설치해도 macOS 권한이 유지된다
H="$KAKAOCLI_SIGN_IDENTITY"
for K in "Developer ID Application" "Apple Development"; do
  [[ -n "$H" ]] || H=$(security find-identity -v -p codesigning | awk -v k="$K" 'index($0, k) {print $2; exit}')
done
if [[ -z "$H" || "$H" == "-" ]]; then
  H="-"; echo "서명 인증서 없이 임시 서명합니다. 다시 설치할 때마다 macOS 권한을 새로 켜야 할 수 있습니다."
fi
mkdir -p "$D/bin"; cp "$R/.build/release/kakaocli" "$D/bin/.new"
codesign -f -s "$H" --identifier local.kakaocli --timestamp=none "$D/bin/.new"
codesign --verify "$D/bin/.new"; mv -f "$D/bin/.new" "$D/bin/kakaocli"
[[ "$1" == "--binary-only" ]] && { echo "실행 파일 설치 완료: $D/bin/kakaocli"; exit 0; }

install -m 755 "$R/local/kakaocli-safe" "$R/local/uninstall.sh" "$R/local/kakao-daily" "$D/"
mkdir -p "$HOME/.local/bin" "$HOME/Library/LaunchAgents"
ln -sfn "$D/kakaocli-safe" "$HOME/.local/bin/kakaocli"
ln -sfn "$D/kakao-daily" "$HOME/.local/bin/kakao-daily"
mkdir -p -m 700 "$HOME/.kakaocli"

T=$(mktemp -d)
for N in local.kakaocli.schedule local.kakaocli.daily; do
  A="$HOME/Library/LaunchAgents/$N.plist"
  sed "s#__HOME__#$HOME#g" "$R/local/$N.plist" > "$T/$N"; plutil -lint -s "$T/$N"
  if ! cmp -s "$T/$N" "$A" || ! launchctl print "$U/$N" >/dev/null 2>&1; then
    launchctl bootout "$U/$N" 2>/dev/null || true
    for i in {1..50}; do launchctl print "$U/$N" >/dev/null 2>&1 || break; sleep 0.1; done
    cp "$T/$N" "$A"; launchctl bootstrap "$U" "$A"
  fi
done
echo "설치 완료: $D"
[[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || echo "PATH에 $HOME/.local/bin을 추가해 주세요."
