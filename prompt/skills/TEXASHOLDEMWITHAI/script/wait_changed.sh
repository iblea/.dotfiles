#!/usr/bin/env bash
# holdem changed 엔드포인트를 1초마다 폴링, 최대 60초 대기
# 사용법:
#   wait_changed.sh [2p]        2p(AI) 차례 대기 (기본)
#   wait_changed.sh <LAST_SEQ>  seq가 LAST_SEQ에서 바뀌면 종료
# 주소: 환경변수 BASE (기본 https://holdem.iasdf.com)
# 출력: 종료 시점의 changed 응답 (rc=6이면 3행이 analyze 줄, rc=5면 1·2행 + 3행에 감지한 제안 줄)
# 종료 코드:
#   0 = 2p 차례 (seq 모드: seq 바뀜)
#   1 = 60초 동안 해당 없음
#   2 = 인자 오류
#   3 = 판 종료 (1p win / 2p win / draw), 대기 중 seq가 바뀐 경우만
#   4 = 게임 종료 또는 게임 없음 (gg / none)
#   5 = 사람의 제안 (practice: offered / reveal: offered)
#   6 = 사람의 분석 요청 (changed 3행 analyze: 1p), 대기 중 seq가 바뀐 경우만 (남아 있는 지난 요청 무시)
set -u

B=${BASE:-https://holdem.iasdf.com}
TIMEOUT=60

usage() { echo "usage: $0 [2p | <LAST_SEQ>]" >&2; exit 2; }

[ $# -le 1 ] || usage
ARG=${1:-2p}
if [[ $ARG =~ ^[0-9]+$ ]]; then
  MODE=seq; LAST=$ARG
elif [ "$ARG" = 2p ]; then
  MODE=2p; LAST=   # 첫 응답의 seq로 설정
else
  usage
fi

F=$(mktemp); T=$(mktemp)
trap 'rm -f "$F" "$T"' EXIT

end=$((SECONDS + TIMEOUT))

# 남은 시간 안에서만 요청 (요청 하나 최대 3초)
fetch() {
  local rem=$((end - SECONDS))
  [ "$rem" -gt 0 ] && curl -s --max-time "$((rem < 3 ? rem : 3))" -o "$2" "$B/$1"
}

# 2ptxt에 사람의 제안이 있으면 그 줄을 P에 저장
offered() {
  fetch 2ptxt "$T" || return 1
  P=$(grep -E -m1 '^(practice|reveal): offered' "$T")
  [ -n "$P" ]
}

while [ $((end - SECONDS)) -gt 0 ]; do
  if fetch changed "$F"; then
    S=$(head -n1 "$F"); Q=$(sed -n 's/^seq: //p' "$F")
    if [ -n "$Q" ]; then
      rc=
      if [ "$MODE" = seq ]; then
        [ "$Q" != "$LAST" ] && rc=0
      else
        [ -z "$LAST" ] && LAST=$Q
        case $S in
          2p) rc=0 ;;
          *' gg'|none) rc=4 ;;
          1p) offered && rc=5 ;;
          '1p win'|'2p win'|draw)
            if [ "$Q" != "$LAST" ] && grep -q '^analyze: 1p' "$F"; then rc=6
            elif offered; then rc=5
            elif [ "$Q" != "$LAST" ]; then rc=3
            fi ;;
        esac
      fi
      if [ -n "$rc" ]; then
        if [ "$rc" = 5 ]; then head -n2 "$F"; echo "$P"; else cat "$F"; fi
        exit "$rc"
      fi
    fi
  fi
  sleep 1
done
exit 1
