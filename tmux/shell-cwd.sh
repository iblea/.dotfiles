#!/bin/bash
# shell-cwd.sh: pane 셸(#{pane_pid})의 cwd를 pane 옵션 @shell_cwd에 기록
#
# #{pane_current_path}는 포그라운드 프로세스 기준이라 nvim 실행 중이면 nvim의 cwd가 잡힘
# 새 window/pane을 nvim이 아닌 셸 경로에서 열기 위해 셸 프로세스 cwd를 직접 조회
# 조회 실패 시 #{pane_current_path}로 대체
#
# 사용: run-shell "shell-cwd.sh #{pane_id}" \; new-window -c "#{@shell_cwd}"

pane_id="$1"
pid="$(tmux display-message -p -t "$pane_id" '#{pane_pid}')"

if [ -e "/proc/$pid/cwd" ]; then
    cwd="$(readlink "/proc/$pid/cwd" 2>/dev/null)"
else
    cwd="$(lsof -a -w -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')"
fi
[ -d "$cwd" ] || cwd="$(tmux display-message -p -t "$pane_id" '#{pane_current_path}')"

tmux set-option -p -t "$pane_id" @shell_cwd "$cwd"
