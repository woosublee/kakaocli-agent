#!/bin/zsh
# 설치본 제거. 기본은 미리보기, 실제 제거는 --yes. 설정과 예약 목록(~/.kakaocli)은 남긴다.
H="${HOME:?}"; D="$H/.local/opt/kakaocli"; B="$H/.local/bin"; A="$H/Library/LaunchAgents"
echo "제거 대상: $B/kakaocli, $B/kakao-daily, 예약 작업 $A/local.kakaocli.{schedule,daily}.plist, $D"
[[ "$1" == "--yes" ]] || { echo "미리보기입니다. 제거하려면: $0 --yes"; exit 0; }
for N in local.kakaocli.schedule local.kakaocli.daily; do
  launchctl bootout "gui/$(id -u)/$N" 2>/dev/null
  rm -f "${A:?}/${N:?}.plist"
done
[[ "$(readlink "$B/kakaocli")" == "$D/kakaocli-safe" ]] && rm "${B:?}/kakaocli"
[[ "$(readlink "$B/kakao-daily")" == "$D/kakao-daily" ]] && rm "${B:?}/kakao-daily"
cd "$H" && rm -r "${H:?}/.local/opt/kakaocli"
echo "완료. 시스템 설정의 전체 디스크 접근 권한과 손쉬운 사용 목록에서 kakaocli를 직접 지워 주세요."
echo "설정과 예약 목록은 $H/.kakaocli에 남아 있습니다. sqlcipher가 필요 없으면: brew uninstall sqlcipher"
