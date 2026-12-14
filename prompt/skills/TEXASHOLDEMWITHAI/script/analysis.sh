#!/usr/bin/env bash
# 판 종료 후 복기: 진행자용 control(api?view=control)에서 양쪽 핸드·보드를 읽어 스트리트별 승률 출력
# 사용 가능 시점 (control은 양쪽 핸드와 패산 전체가 보이므로 제한)
#   판 진행 중(1p / 2p / practice): 누구든 거부
#   판 종료(1p win / 2p win / draw): 사람만 (경기 진행 중이므로 AI는 거부)
#   게임 종료(gg): 누구나
#   AI 판별: CLAUDECODE / AIAGENTCODE / AI_AGENT 환경변수 중 하나라도 값이 있으면 AI
# 사용법: analysis.sh
# 환경변수: HOLDEM_BASE (기본 https://holdem.iasdf.com), HOLDEM_CURL_OPTS (curl 추가 옵션)
# 종료 코드: 0 = 성공, 2 = 인자·데이터 오류, 3 = 서버 연결 실패, 4 = 지금은 사용 불가 (거부)
set -u

BASE=${HOLDEM_BASE:-https://holdem.iasdf.com}
read -r -a CURL_OPTS <<< "${HOLDEM_CURL_OPTS:-}"

usage() {
  cat <<EOF
사용법: $(basename "$0")

판 종료 후 control에서 1p·2p 핸드와 보드를 읽어 스트리트별 승률을 보여 준다.
  판 진행 중         : 거부
  판 종료 (newgame 전): 사람만 가능 (AI는 거부)
  게임 종료 (gg)     : 누구나 가능
환경변수: HOLDEM_BASE (기본 https://holdem.iasdf.com), HOLDEM_CURL_OPTS (curl 추가 옵션)
EOF
}

case "${1:-}" in
  '') ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

# control을 읽기 전에 계산 가능 여부부터 확인 (쓸데없는 control 열람 방지)
command -v python3 > /dev/null || { echo "오류: python3 없음 (analysis.sh 사용 불가)" >&2; exit 2; }

deny() { echo "거부: $1" >&2; exit 4; }
is_ai() { [ -n "${CLAUDECODE:-}${AIAGENTCODE:-}${AI_AGENT:-}" ]; }

CHG=$(mktemp); JSON=$(mktemp)
trap 'rm -f "$CHG" "$JSON"' EXIT

fetch() {   # $1 = BASE 뒤 경로, $2 = 저장 파일
  curl -sS --max-time 10 "${CURL_OPTS[@]}" -o "$2" "$BASE/$1" \
    || { echo "오류: 서버에 연결 못 함 ($BASE)" >&2; exit 3; }
}

# 1. control을 읽기 전 상태 확인
fetch changed "$CHG"
S=$(head -n1 "$CHG"); Q=$(sed -n 's/^seq: //p' "$CHG")
case $S in
  *' gg') ;;
  '1p win'|'2p win'|draw) is_ai && deny "경기 진행 중 ($S). AI는 게임 종료(gg) 후에만 사용 가능" ;;
  1p|2p|practice) deny "판 진행 중 ($S). 판이 끝난 뒤 실행" ;;
  none) deny "게임 없음 (none)" ;;
  *) deny "알 수 없는 상태 (${S:-응답 없음})" ;;
esac
[[ $Q =~ ^[0-9]+$ ]] || { echo "오류: changed 응답에 seq 없음" >&2; exit 3; }

# 2. control 읽기 → 1단계와 같은 seq일 때만 계산 (그 사이 새 판이 시작됐으면 holdem_eval.py가 중단)
fetch 'api?view=control' "$JSON"
python3 "$(dirname "$0")/holdem_eval.py" control "$JSON" "$Q"
