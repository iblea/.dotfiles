#!/bin/bash
# pane-copy.sh: 다른 pane의 파일/디렉토리를 현재 pane 셸의 현재 디렉토리로 복사 (prefix + p에서 호출)
#
# 입력: "<pane>:<경로>" (전역 옵션 @copy_src로 전달, 경로의 따옴표·공백이 셸에서 깨지지 않게)
#   pane 표기는 goto-window-pane.sh와 동일 ("2", "2.2", "2 2", ".2")
#   상대 경로는 보내는 pane 셸의 현재 디렉토리 기준
# 실제 복사는 bin/tmcp (로컬·ssh pane 모두 그 셸의 계정·현재 디렉토리 사용)
#
# Usage: pane-copy.sh <받는 pane_id> <client>

dst="$1"
client="$2"
input="$(tmux show-options -gqv @copy_src)"

# -l: 경로·에러 문구의 #{}, #() 해석 방지
msg() { tmux display-message -l -c "$client" -d 5000 "$1" 2>/dev/null; }
fail() { msg "복사 실패: $1"; exit 0; }

# AI 에이전트 pane 여부 (런처 때문에 pane_current_command는 bash로 보여 tmcp가 셸로 오인)
# @is_aiagent_code는 런처가 설정, 직접 실행한 에이전트는 포그라운드 프로세스로 확인
is_agent() {
    [ "$(tmux show-options -pqv -t "$1" @is_aiagent_code)" = 1 ] && return 0
    ps -t "$(tmux display-message -p -t "$1" '#{pane_tty}')" -o pgid=,tpgid=,args= |
        awk '$1 == $2' | grep -qE '[ /](claude|codex|gemini|[acdg]ld)( |$)'
}

case "$input" in
    *:*) ;;
    *) fail "<pane>:<경로> 형식 아님 ($input)" ;;
esac
spec="$(printf '%s' "${input%%:*}" | sed 's/^ *//; s/ *$//' | tr -s ' ' '.')"
path="${input#*:}"

# pane 표기 → pane_id (단축키 실행에서는 tmcp가 ".N"의 기준 창을 알 수 없음)
case "$spec" in
    .*)  win="$(tmux display-message -p -t "$dst" '#I')"; slot="${spec#.}" ;;
    *.*) win="${spec%%.*}"; slot="${spec#*.}" ;;
    *)   win="$spec"; slot="$(tmux show-options -gv pane-base-index)" ;;
esac
src="$(tmux list-panes -s -t "$dst" -F '#{window_index} #{@pane_slot} #{pane_id}' |
    awk -v w="$win" -v s="$slot" '$1 == w && $2 == s { print $3; exit }')"
[ -n "$src" ] || fail "pane 없음 ($spec)"

is_agent "$src" && fail "보내는 pane이 AI 에이전트 실행 중 ($spec)"
is_agent "$dst" && fail "현재 pane이 AI 에이전트 실행 중"

# TMUX_PANE 제거: 받는 pane을 tmcp 자신의 위치로 오인하면 ssh가 아닌 로컬에 저장됨
if out="$(env -u TMUX_PANE "$HOME/.dotfiles/bin/tmcp" "$src:$path" "$dst" 2>&1)"; then
    msg "복사 완료: $input"
else
    fail "$(printf '%s\n' "$out" | tail -n 1)"
fi
