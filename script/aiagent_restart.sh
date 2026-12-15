#!/bin/bash
# dld / cld / gld / ald 공통 재시작 처리 (source 전용)
# agent 입력창에서 `! <wrapper> restart [cc]` 로 사용, cc는 화면 정리 후 재시작
# `! restartai [cc]` 는 현재 wrapper를 찾아 같은 명령 실행
#
# wrapper에서 정의할 항목
#   get_session_id <agent PID>  현재 세션 ID 출력
#   start_agent                 최초 실행 (OTHER_OPTS 사용)
#   resume_agent <세션 ID>      세션 재개 (RESTART_OPTS 사용)
#   OPTS_DROP                   재시작 시 제외할 옵션 (대화 선택, 첫 프롬프트 등)
#   OPTS_ONE / OPTS_MANY        값을 1개 / 여러 개 받는 옵션

# 실행 중인 wrapper별 표식 파일: <wrapper 이름>.restart.<wrapper PID>, 내용이 있으면 재시작 요청
RESTART_DIR="$HOME/.cache/aiagent"

# 가장 가까운 wrapper 탐색: 표식 파일 = RESTART_FILE, 그 직속 자식(agent) PID = AGENT_PID
# 환경변수를 `!` 셸에 넘기지 않는 agent가 있어 조상 프로세스로 확인
find_wrapper() {
    local ppid
    AGENT_PID=$$
    while [ "${AGENT_PID:-0}" -gt 1 ]; do
        ppid=$(ps -o ppid= -p "$AGENT_PID" | tr -d ' ')
        RESTART_FILE=$(compgen -G "$RESTART_DIR/*.restart.$ppid") && return 0
        AGENT_PID=$ppid
    done
    return 1
}

# 재시작 요청을 기록하고 현재 agent 종료
request_restart() {
    local name="${0##*/}"
    if [ $# -gt 1 ] || { [ $# -eq 1 ] && [[ "$1" != "cc" ]] && [[ "$1" != "-cc" ]]; }; then
        echo "usage: $name restart [cc]"
        exit 1
    fi

    if ! find_wrapper || [[ "$RESTART_FILE" != "$RESTART_DIR/$name.restart."* ]]; then
        echo "${name}로 실행한 agent 안에서만 사용 가능 (! $name restart)"
        exit 1
    fi

    local session_id
    session_id=$(get_session_id "$AGENT_PID")
    if [ -z "$session_id" ]; then
        echo "현재 세션 ID를 찾지 못함"
        exit 1
    fi

    printf '%s\n%s\n' "${1#-}" "$session_id" > "$RESTART_FILE" || exit 1
    kill -TERM "$AGENT_PID" || { : > "$RESTART_FILE"; exit 1; }
    exit 0
}

# 재시작 시 다시 넘길 인자를 RESTART_OPTS로 선별, 옵션 값이 아닌 인자(프롬프트)는 제외
set_restart_opts() {
    local arg
    local keep=0    # 뒤따르는 값 중 유지할 개수
    RESTART_OPTS=()
    for arg in "$@"; do
        case "$arg" in
            --)
                break ;;
            -*)
                keep=0
                [[ " $OPTS_DROP " = *" ${arg%%=*} "* ]] && continue
                [[ " $OPTS_ONE " = *" $arg "* ]] && keep=1
                [[ " $OPTS_MANY " = *" $arg "* ]] && keep=999
                ;;
            *)
                [ $keep -gt 0 ] || continue
                ((keep--)) ;;
        esac
        RESTART_OPTS+=("$arg")
    done
}

# agent 실행, 재시작 요청이 있으면 같은 세션으로 재실행
run_agent() {
    local ret clear_opt session_id tty_state file
    local restart_file="$RESTART_DIR/${0##*/}.restart.$$"
    mkdir -p "$RESTART_DIR"
    # 강제 종료된 wrapper의 표식 정리
    for file in "$RESTART_DIR"/*.restart.*; do
        kill -0 "${file##*.}" 2>/dev/null || rm -f "$file"
    done
    : > "$restart_file"
    tty_state=$(/bin/stty -g 2>/dev/null)

    start_agent
    ret=$?
    while [ -s "$restart_file" ]; do
        { read -r clear_opt; read -r session_id; } < "$restart_file"
        : > "$restart_file"
        # 터미널 설정을 되돌리지 않고 종료하는 agent 대응
        [ -n "$tty_state" ] && /bin/stty "$tty_state"
        if [ "$clear_opt" = "cc" ]; then
            clear;clear
        fi
        set_restart_opts "${OTHER_OPTS[@]}"
        resume_agent "$session_id"
        ret=$?
    done
    rm -f "$restart_file"
    return $ret
}
