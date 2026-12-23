#!/bin/bash
# copy-output.sh: 명령 하나의 출력만 복사 (셸이 출력하는 OSC 133 표식 기준)
#
# 표식: A = 프롬프트 시작, C = 출력 시작 (script/shell_integration.* 또는 p10k가 출력)
#   표식은 일반 출력으로 전달되므로 ssh/docker 안의 셸도 표식만 출력하면 동작
#   C가 없는 셸(sh, bash 4.4 미만)은 명령 줄 다음 줄부터를 출력으로 처리
#
# Usage:
#   copy-output.sh last  <pane_id> <client>   마지막 출력 복사
#   copy-output.sh above <pane_id> <client>   copy-mode 커서가 있는(또는 바로 위) 출력 복사
#   copy-output.sh mark  <pane_id> <client>   현재 셸에 표식 설정 입력 (그 셸이 끝날 때까지만 유지)

mode="$1"
pane="$2"
client="$3"

msg() { tmux display-message -c "$client" -d 3000 "$1" 2>/dev/null; }

if [ "$mode" = mark ]; then
    line=$(cat <<'EOF'
 if [ -n "$BASH_VERSION" ]; then PS0='\e]133;C\a'; PS1='\[\e]133;A\a\]'"$PS1"; elif [ -n "$ZSH_VERSION" ]; then PS1="%{$(printf '\033]133;A\007')%}$PS1"; preexec() { printf '\033]133;C\007'; }; else PS1="$(printf '\033]133;A\007')$PS1"; fi
EOF
)
    tmux send-keys -t "$pane" -l "$line"
    tmux send-keys -t "$pane" Enter
    exit 0
fi

# 줄 위치: 화면 첫 줄 = 0, 히스토리는 음수
POS='#{e|-:#{copy_cursor_y},#{scroll_position}}'
pos() { tmux display-message -p -t "$pane" "$POS"; }
move() { tmux send-keys -t "$pane" -X "$@" \; display-message -p -t "$pane" "$POS"; }

goto() {
    if [ "$1" -lt 0 ]; then
        tmux send-keys -t "$pane" -X top-line \; send-keys -t "$pane" -X goto-line "$((-$1))"
    else
        tmux send-keys -t "$pane" -X goto-line 0 \; send-keys -t "$pane" -X top-line
        [ "$1" -eq 0 ] || tmux send-keys -t "$pane" -X -N "$1" cursor-down
    fi
}

# $1번 줄을 포함해 위쪽에서 가장 가까운 표식의 줄 위치, 없으면 빈 값 ($2: -o면 C, 없으면 A)
find_mark() {
    local p
    goto "$(($1 - 1))"
    p=$(move next-prompt $2)
    [ "$p" = "$1" ] && { echo "$p"; return; }
    goto "$1"
    p=$(move previous-prompt $2)
    [ "$p" -lt "$1" ] && echo "$p"
}

# $1번 줄의 다음 줄 위치 (화면 폭 때문에 접힌 줄은 한 줄로 취급)
next_line() {
    goto "$1"
    tmux send-keys -t "$pane" -X end-of-line
    tmux send-keys -t "$pane" -X cursor-down
    move start-of-line
}

fail() {
    if [ "$mode" = last ]; then
        tmux send-keys -t "$pane" -X cancel
    else
        tmux send-keys -t "$pane" -X clear-selection
        goto "$cur"
    fi
    msg "$1"
    exit 0
}

if [ "$mode" = last ]; then
    [ "$(tmux display-message -p -t "$pane" '#{pane_in_mode}')" = 0 ] || tmux send-keys -t "$pane" -X cancel
    tmux copy-mode -t "$pane"
fi

cur=$(pos)
prompt=$(find_mark "$cur")
out=$(find_mark "$cur" -o)

start=
if [ -n "$out" ] && [ "$out" -gt "${prompt:--999999999}" ]; then
    start=$out
elif [ -n "$prompt" ]; then
    # C가 없어도 커서가 프롬프트(최대 2줄)보다 아래면 출력 안으로 판단
    # (C를 출력하지 않는 셸, 또는 첫 출력 줄을 지워 C도 함께 지운 프로그램)
    line=$(next_line "$prompt")
    [ "$cur" -gt "$(move end-of-line)" ] && start=$line
fi

if [ -n "$start" ]; then
    # 커서가 출력 안에 있는 경우
    goto "$start"
    end=$(move next-prompt)
    [ "$end" -gt "$start" ] || fail "복사 안 함: 명령이 실행 중이거나 표식 없는 셸 (prefix + S로 표식 설정)"
else
    # 커서가 프롬프트에 있는 경우: 출력이 있는 명령이 나올 때까지 위로 이동
    end=$prompt
    while :; do
        [ -n "$end" ] || fail "복사 안 함: 이전 출력이 없거나 표식 없는 셸 (prefix + S로 표식 설정)"
        prev=$(find_mark "$((end - 1))")
        out=$(find_mark "$((end - 1))" -o)
        if [ -n "$out" ] && [ "$out" -gt "${prev:--999999999}" ]; then
            start=$out
            break
        fi
        # 다음 프롬프트 줄에 C가 있으면 출력 없는 명령, 없으면 C가 없는 출력
        if [ -n "$prev" ] && [ "$(find_mark "$end" -o)" != "$end" ]; then
            start=$(next_line "$prev")
            [ "$start" -lt "$end" ] && break
        fi
        end=$prev
    done
fi

goto "$start"
tmux send-keys -t "$pane" -X begin-selection \; \
    send-keys -t "$pane" -X next-prompt \; \
    send-keys -t "$pane" -X cursor-up \; \
    send-keys -t "$pane" -X end-of-line

# 끝의 빈 줄 제외
while [ "$(tmux display-message -p -t "$pane" '#{copy_cursor_x}')" = 0 ]; do
    [ "$(pos)" -gt "$start" ] || fail "복사 안 함: 출력이 빈 줄뿐"
    tmux send-keys -t "$pane" -X cursor-up \; send-keys -t "$pane" -X end-of-line
done
lines=$(($(pos) - start + 1))

# vi 모드는 줄 끝까지 선택하면 개행도 복사하므로 마지막 글자까지만 선택
copy=copy-selection
[ "$mode" = last ] && copy=copy-selection-and-cancel
tmux send-keys -t "$pane" -X cursor-left \; send-keys -t "$pane" -X "$copy"
msg "출력 복사 완료 (${lines}줄)"
