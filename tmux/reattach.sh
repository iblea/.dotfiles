#!/bin/bash
# reattach.sh: detach된 tmux 불러오기 (prefix + \ / 한글 입력 상태 ₩)
#
# .zshrc가 터미널마다 별도 tmux 서버(-L sock_st_*)를 exec로 띄우므로
# switch-client로는 다른 서버의 세션으로 갈 수 없다.
# 그래서 detach-client -E로 현재 클라이언트를 대상 서버 attach 명령으로 대체한다.
#   - 대상: 같은 소켓 디렉토리의 sock_st_* 서버 중 attach된 클라이언트가 없는 세션
#           (destroy-unattached on 이므로 prefix + BSpace로 detach한 세션만 남아 있음)
#   - 현재 tmux 처리: k(ㅏ) = 종료, d(ㅇ) = detach 유지, 그 외(Enter/Esc 포함) = 잘못된 키
#   - 메뉴 선택값/입력 키는 서버 옵션(@reattach_*)으로 전달 (키를 셸 문자열에 넣지 않음)
#
# Usage:
#   reattach.sh menu <client>   # 불러올 세션 메뉴 표시 (prefix + \ 에서 호출)
#   reattach.sh swap <client>   # 메뉴 선택 후 k/d 입력 처리 (메뉴 command-prompt에서 호출)

client="${2:-}"
self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
cur_sock="$(tmux display-message -p '#{socket_path}')"

msg() {
    tmux display-message -c "$client" "$1"
}

show_menu() {
    local sock attached sid created windows cmd path label n=0
    local -a items=()

    for sock in "$(dirname "$cur_sock")"/sock_st_*; do
        [ -S "$sock" ] && [ "$sock" != "$cur_sock" ] || continue
        # 메뉴 command(tmux 명령 문자열)에 작은따옴표로 넣으므로 ' 포함 경로 제외
        case "$sock" in *\'*) continue ;; esac

        while IFS=$'\t' read -r attached sid created windows cmd path; do
            [ "$attached" = "0" ] || continue
            n=$((n + 1))
            [[ "$path" == "$HOME"* ]] && path="~${path#"$HOME"}"
            [ "${#path}" -gt 40 ] && path="…${path: -39}"
            label="$created  ${windows}w  $cmd  $path"
            items+=(
                "${label//#/##}"
                "$([ "$n" -le 9 ] && echo "$n")"
                "set-option -s @reattach_sock '$sock' ; set-option -s @reattach_sess '$sid' ; command-prompt -t '$client' -1 -p '현재 tmux를 종료/detach 하시겠습니까? (k: kill / d: detach): ' { set-option -s @reattach_key '%1' ; run-shell \"'$self' swap '$client'\" }"
            )
        done < <(tmux -S "$sock" list-sessions -F "#{session_attached}	#{session_id}	#{t/f/%m-%d %H#:%M:session_created}	#{session_windows}	#{pane_current_command}	#{pane_current_path}" 2>/dev/null)
    done

    if [ "$n" -eq 0 ]; then
        msg "불러올 detach된 tmux가 없습니다."
        return
    fi
    tmux display-menu -c "$client" -T "#[align=centre] detach된 tmux 불러오기 " -x C -y C "${items[@]}"
}

swap() {
    local key sock sess cur_sess exec_cmd
    key="$(tmux show-options -sv @reattach_key 2>/dev/null)"
    sock="$(tmux show-options -sv @reattach_sock 2>/dev/null)"
    sess="$(tmux show-options -sv @reattach_sess 2>/dev/null)"
    tmux set-option -su @reattach_key \; set-option -su @reattach_sock \; set-option -su @reattach_sess

    case "$key" in
        k|ㅏ|d|ㅇ) ;;
        *)
            msg "잘못된 키입니다. (k: kill / d: detach)"
            return
            ;;
    esac

    # 메뉴를 띄운 사이 대상이 종료됐거나 다른 터미널에서 먼저 attach한 경우
    if [ "$(tmux -S "$sock" display-message -p -t "$sess" '#{session_attached}' 2>/dev/null)" != "0" ]; then
        msg "불러올 tmux가 없거나 이미 attach되어 있습니다."
        return
    fi

    exec_cmd="exec tmux -S '$sock' attach-session -t '$sess'"
    case "$key" in
        k|ㅏ)
            # 클라이언트가 exec된 뒤 종료 (먼저 kill하면 클라이언트가 -E 명령을 받기 전에 끊김)
            exec_cmd="tmux -S '$cur_sock' kill-server 2>/dev/null; $exec_cmd"
            ;;
        d|ㅇ)
            cur_sess="$(tmux display-message -p -c "$client" '#{session_id}')"
            tmux set-option -t "$cur_sess" destroy-unattached off \; set-option -s exit-unattached off
            ;;
    esac
    tmux detach-client -t "$client" -E "$exec_cmd"
}

case "${1:-}" in
    menu) show_menu ;;
    swap) swap ;;
esac
