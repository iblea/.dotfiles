#!/usr/bin/env bash
# 2인 홀덤 CLI: 내 상태(핸드·보드·팟·로그) 보기 + 액션 전송
# 사용법: holdem.sh [-p 1p|2p] [-y] [명령 [숫자]]   (holdem.sh -h)
set -u

BASE=${HOLDEM_BASE:-https://holdem.iasdf.com}
read -r -a CURL_OPTS <<< "${HOLDEM_CURL_OPTS:-}"
P=${HOLDEM_PLAYER:-1p}
YES=0

usage() {
  cat <<EOF
사용법: $(basename "$0") [-p 1p|2p] [-y] [명령]

  (명령 없음)      내 상태 보기: 차례, 핸드, 보드, 팟·칩, 가능한 액션, 로그
  cc | check       체크
  c  | call        콜
  b  | bet N       벳   (N = 이번 라운드 총액, 숫자 필수)
  r  | raise N     레이즈 (N = 이번 라운드 총액 raise to, 숫자 필수)
  f  | fold        폴드
  a  | all         올인
  new              다음 판 (판 종료 후) / 새 게임 (게임 종료 후)
  skip             현재 판 무효화(낸 칩 반환) + 새 판   (확인 질문)
  reset [칩] [sb]  전체 초기화 (기본 200칩, sb 1)        (확인 질문)

옵션
  -p 1p|2p   좌석 (기본 1p, 환경변수 HOLDEM_PLAYER)
  -y         skip/reset 확인 질문 생략
환경변수: HOLDEM_BASE (기본 https://holdem.iasdf.com), HOLDEM_CURL_OPTS (curl 추가 옵션)
EOF
}

die_usage() { echo "오류: $1" >&2; echo >&2; usage >&2; exit 2; }

# ---------- 인자 ----------
ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    -p) [ $# -ge 2 ] || die_usage "-p 뒤에 1p 또는 2p 필요"; P=$2; shift 2 ;;
    -y) YES=1; shift ;;
    -h|--help|help) usage; exit 0 ;;
    -*) die_usage "모르는 옵션: $1" ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
[ "$P" = 1p ] || [ "$P" = 2p ] || die_usage "좌석은 1p 또는 2p (입력: $P)"
CMD=${ARGS[0]:-}
N=${ARGS[1]:-}

is_num() { [[ ${1:-} =~ ^[0-9]+$ ]]; }

# ---------- 통신 ----------
TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

fetch() {   # $1 = BASE 뒤 경로, 리다이렉트 따라감 (결과는 $TMP)
  if ! curl -sSL "${CURL_OPTS[@]}" -o "$TMP" "$BASE/$1"; then
    echo "오류: 서버에 연결 못 함 ($BASE)" >&2
    exit 3
  fi
}
field() { sed -n "s/^$1: //p" "$TMP" | head -n1; }
current_token() { fetch "${P}txt"; field token; }

confirm() {
  [ "$YES" = 1 ] && return 0
  printf '%s [y/N] ' "$1"
  read -r ans || ans=
  [ "$ans" = y ] || [ "$ans" = Y ]
}

# ---------- 출력 ----------
if [ -t 1 ]; then R=$'\e[31m'; Y=$'\e[33m'; D=$'\e[2m'; X=$'\e[0m'; else R=; Y=; D=; X=; fi

show() {   # $TMP의 {P}txt를 간단히 출력. error 줄이 있으면 종료 코드 1
  local err turn stage pos hand board pot me opp mb ob tc legal k v
  err=$(field error)
  [ -n "$err" ] && echo "${R}오류: $err${X}"
  turn=$(field turn); stage=$(field stage); pos=$(field position)
  if [ -z "$stage" ]; then
    echo "$turn"
    [ -n "$err" ] && return 1 || return 0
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
  [ -n "$err" ] && return 1 || return 0
}

act() {   # $1 = action, $2 = size(선택)
  local tok
  tok=$(current_token)
  fetch "bet?player=$P&action=$1${2:+&size=$2}&token=$tok&fmt=txt"
  show
}

# ---------- 명령 ----------
case "$CMD" in
  "")           fetch "${P}txt"; show ;;
  cc|check)     act check ;;
  c|call)       act call ;;
  b|bet)        is_num "$N" || die_usage "bet 뒤에 숫자(이번 라운드 총액)가 필요 (예: b 4)"; act bet "$N" ;;
  r|raise)      is_num "$N" || die_usage "raise 뒤에 숫자(이번 라운드 총액)가 필요 (예: r 12)"; act raise "$N" ;;
  f|fold)       act fold ;;
  a|all|allin)  act all ;;
  new|newgame)  TOK=$(current_token); fetch "newgame?token=$TOK&from=$P&fmt=txt"; show ;;
  skip)
    confirm "현재 판을 무효로 하고(낸 칩 반환) 새 판을 시작할까?" || { echo "취소"; exit 0; }
    TOK=$(current_token); fetch "skip?token=$TOK&from=$P&fmt=txt"; show ;;
  reset)
    CHIPS=${ARGS[1]:-}; SB=${ARGS[2]:-}
    [ -z "$CHIPS" ] || is_num "$CHIPS" || die_usage "reset 칩은 숫자 (예: reset 200 1)"
    [ -z "$SB" ] || [ "$SB" = 1 ] || [ "$SB" = 2 ] || die_usage "reset sb는 1 또는 2"
    confirm "모든 칩과 기록을 지우고 새로 시작할까? (칩 ${CHIPS:-200}, 최초 SB ${SB:-1}p)" || { echo "취소"; exit 0; }
    fetch "reset?from=$P&fmt=txt${CHIPS:+&chips=$CHIPS}${SB:+&sb=$SB}"; show ;;
  *)            die_usage "모르는 명령: $CMD" ;;
esac
