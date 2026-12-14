#!/usr/bin/env bash
# 2인 홀덤 CLI: 실행 후 입력 창에서 명령 입력, 상대 차례엔 자동 대기 후 화면 갱신
# 사용법: holdem.sh [-p 1p|2p] [-y]   (holdem.sh -h), 종료 Ctrl+C
set -u

BASE=${HOLDEM_BASE:-https://holdem.iasdf.com}
read -r -a CURL_OPTS <<< "${HOLDEM_CURL_OPTS:-}"
P=${HOLDEM_PLAYER:-1p}
YES=0

help_cmds() {
  cat <<EOF
명령
  (엔터)           화면 새로고침
  k | cc | check   체크
  c  | call        콜
  b  | bet N       벳   (N = 이번 라운드 총액, 숫자 필수)
  r  | raise N     레이즈 (N = 이번 라운드 총액 raise to, 숫자 필수)
  f  | fold        폴드
  a  | all         올인
  new              다음 판 (판 종료 후) / 새 게임 (게임 종료 후)
  next             연습 판 다음 카드
  skip             현재 판 무효화(낸 칩 반환) + 새 판   (확인 질문)
  reset [칩] [sb]  전체 초기화 (기본 200칩, sb 1)        (확인 질문)
  h  | help        이 도움말
EOF
}

usage() {
  cat <<EOF
사용법: $(basename "$0") [-p 1p|2p] [-y]

  실행하면 명령 입력 창으로 진입. 종료: Ctrl+C (또는 Ctrl+D)
  상대 차례엔 자동 대기, 상대가 움직이면 화면을 지우고 새 상태 출력 (대기 중에도 명령 입력 가능)

$(help_cmds)

옵션
  -p 1p|2p   좌석 (기본 1p, 환경변수 HOLDEM_PLAYER)
  -y         skip/reset 확인 질문 생략
환경변수: HOLDEM_BASE (기본 https://holdem.iasdf.com), HOLDEM_CURL_OPTS (curl 추가 옵션)
EOF
}

die_usage() { echo "오류: $1" >&2; echo >&2; usage >&2; exit 2; }
bad() { echo "오류: $1" >&2; }
quit() { echo; exit 0; }

# ---------- 인자 ----------
while [ $# -gt 0 ]; do
  case "$1" in
    -p) [ $# -ge 2 ] || die_usage "-p 뒤에 1p 또는 2p 필요"; P=$2; shift 2 ;;
    -y) YES=1; shift ;;
    -h|--help|help) usage; exit 0 ;;
    -*) die_usage "모르는 옵션: $1" ;;
    *) die_usage "명령은 실행 후 입력 창에서 입력 (입력: $1)" ;;
  esac
done
[ "$P" = 1p ] || [ "$P" = 2p ] || die_usage "좌석은 1p 또는 2p (입력: $P)"
OPP=1p; [ "$P" = 1p ] && OPP=2p

is_num() { [[ ${1:-} =~ ^[0-9]+$ ]]; }

# ---------- 통신 ----------
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT
trap quit INT

fetch() {   # $1 = BASE 뒤 경로, 리다이렉트 따라감 (결과는 $TMP), 실패 시 1
  if ! curl -sSL "${CURL_OPTS[@]}" -o "$TMP" "$BASE/$1"; then
    echo "오류: 서버에 연결 못 함 ($BASE)" >&2
    return 1
  fi
}
field() { sed -n "s/^$1: //p" "$TMP" | head -n1; }
current_token() { fetch "${P}txt" || return; field token; }

confirm() {
  [ "$YES" = 1 ] && return 0
  printf '%s [y/N] ' "$1"
  read -r ans || ans=
  [ "$ans" = y ] || [ "$ans" = Y ]
}

# ---------- 출력 ----------
if [ -t 1 ]; then R=$'\e[31m'; Y=$'\e[33m'; D=$'\e[2m'; X=$'\e[0m'; else R=; Y=; D=; X=; fi

SHOWN=   # 화면에 그린 상태의 changed seq (비우면 다음 루프에서 다시 그림)
MSG=     # 다음 화면에 띄울 서버 거부 사유

show() {   # $TMP의 {P}txt를 간단히 출력
  local turn stage pos hand board pot me opp mb ob tc legal k v
  turn=$(field turn); stage=$(field stage); pos=$(field position)
  if [ -z "$stage" ]; then
    echo "$turn"
    return
  fi
  hand=$(field hand); board=$(field board); pot=$(field pot)
  me=$(field my_chips); opp=$(field opp_chips); mb=$(field my_bet); ob=$(field opp_bet)
  tc=$(field to_call); legal=$(field legal)

  echo "[$P · $pos · $stage]"
  echo "${Y}▶ $turn${tc:+ · 콜 $tc}${X}"
  echo "hand : $hand"
  [ -n "$board" ] && echo "board: $board"
  echo "pot $pot | 나 $me${mb:+ (bet $mb)} | 상대 $opp${ob:+ (bet $ob)}"
  [ -n "$legal" ] && echo "legal: $legal"
  for k in practice reveal result last_result; do
    v=$(field "$k")
    [ -n "$v" ] && echo "$k: $v"
  done
  echo "${D}--- log${X}"
  sed -n '/^log:$/,$p' "$TMP" | sed '1d; s/^/  /'
}

render() {   # $1 = changed seq. 화면 지우고 새 상태 출력
  fetch "${P}txt" || return
  [ -t 1 ] && clear
  show
  [ -n "$MSG" ] && echo "${R}오류: $MSG${X}"
  MSG=
  SHOWN=$1
}

send() {   # $1 = BASE 뒤 경로. 결과는 다음 화면에 반영, 거부 사유는 MSG로
  fetch "$1" || return
  MSG=$(field error)
  SHOWN=
}

act() {   # $1 = action, $2 = size(선택)
  local tok
  tok=$(current_token) || return
  send "bet?player=$P&action=$1${2:+&size=$2}&token=$tok&fmt=txt"
}

# ---------- 명령 ----------
dispatch() {   # $1 = 명령, $2 $3 = 인자
  local cmd=${1:-} n=${2:-} n2=${3:-} tok
  case "$cmd" in
    "")            SHOWN= ;;
    k|cc|check)    act check ;;
    c|call)        act call ;;
    b|bet)         is_num "$n" || { bad "bet 뒤에 숫자(이번 라운드 총액)가 필요 (예: b 4)"; return; }; act bet "$n" ;;
    r|raise)       is_num "$n" || { bad "raise 뒤에 숫자(이번 라운드 총액)가 필요 (예: r 12)"; return; }; act raise "$n" ;;
    f|fold)        act fold ;;
    a|all|allin)   act all ;;
    new|newgame)   tok=$(current_token) && send "newgame?token=$tok&from=$P&fmt=txt" ;;
    next)          tok=$(current_token) && send "next?token=$tok&from=$P&fmt=txt" ;;
    skip)
      confirm "현재 판을 무효로 하고(낸 칩 반환) 새 판을 시작할까?" || { echo "취소"; return; }
      tok=$(current_token) && send "skip?token=$tok&from=$P&fmt=txt" ;;
    reset)
      [ -z "$n" ] || is_num "$n" || { bad "reset 칩은 숫자 (예: reset 200 1)"; return; }
      [ -z "$n2" ] || [ "$n2" = 1 ] || [ "$n2" = 2 ] || { bad "reset sb는 1 또는 2"; return; }
      confirm "모든 칩과 기록을 지우고 새로 시작할까? (칩 ${n:-200}, 최초 SB ${n2:-1}p)" || { echo "취소"; return; }
      send "reset?from=$P&fmt=txt${n:+&chips=$n}${n2:+&sb=$n2}" ;;
    h|help|\?)     help_cmds ;;
    *)             bad "모르는 명령: $cmd (h: 도움말)" ;;
  esac
}

run_line() {   # $1 = 입력 한 줄
  local w
  [ -n "$1" ] && history -s "$1"
  read -r -a w <<< "$1"
  dispatch "${w[0]:-}" "${w[1]:-}" "${w[2]:-}"
}

ask() {   # $1 = 프롬프트 꼬리표(선택). 명령 한 줄 입력 후 실행
  local line
  read -e -r -p "holdem $P${1:+ [$1]}> " line || quit
  run_line "$line"
}

wait_opp() {   # seq가 바뀌거나 명령이 입력될 때까지 대기
  local line rc
  echo "${D}⏳ 상대($OPP) 차례 대기 중... (명령 입력 가능, Ctrl+C 종료)${X}"
  while :; do
    read -t 1 -r line; rc=$?
    [ "$rc" = 0 ] && { run_line "$line"; return; }
    [ "$rc" -gt 128 ] || quit   # 타임아웃이 아니면 EOF
    fetch changed 2>/dev/null || continue
    [ "$(field seq)" != "$SHOWN" ] && return
  done
}

# ---------- 메인 루프 ----------
while :; do
  S=; Q=
  if fetch changed; then S=$(head -n1 "$TMP"); Q=$(field seq); fi
  [ -n "$Q" ] && [ "$Q" != "$SHOWN" ] && render "$Q"
  case "$S" in
    "$P")          ask ;;
    "$OPP")        wait_opp ;;
    practice)      ask "연습 판 · next" ;;
    *' gg')        ask "게임 종료 · new/reset" ;;
    *' win'|draw)  ask "판 종료 · new" ;;
    none)          ask "게임 없음 · reset" ;;
    *)             ask ;;
  esac
done
