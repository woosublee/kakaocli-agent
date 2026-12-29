#!/bin/zsh
# 사용법: local/build.sh test | local/build.sh build -c release --product kakaocli
P=$(brew --prefix sqlcipher 2>/dev/null); cmd=$1; shift
[[ -d "$P/include" ]] || { echo "먼저 실행: brew install sqlcipher"; exit 1; }
cd "${0:A:h:h}" && exec swift $cmd "$@" -Xcc -I$P/include -Xcc -I$P/include/sqlcipher -Xcc -DSQLITE_HAS_CODEC -Xswiftc -I$P/include -Xlinker -L$P/lib
