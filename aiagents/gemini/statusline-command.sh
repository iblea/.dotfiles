#!/bin/bash

# Read Antigravity CLI context from stdin
input=$(cat)
# printf '%s\n' "$input" > /tmp/agy_statusline_debug.json

# ── Extract information from stdin JSON ──
IFS=$'\t' read -r model effort cycle_mode cwd transcript_path ctx_used ctx_remaining ctx_size plan_tier < <(
    printf '%s' "$input" | jq -r '[
        "_" + (.model.display_name // ""),
        "_" + (.model.effort // .effort.level // ""),
        "_" + (.cycle_mode // ""),
        "_" + (.workspace.current_dir // .cwd // ""),
        "_" + (.transcript_path // ""),
        "_" + ((.context_window.used_percentage // "") | tostring),
        "_" + ((.context_window.remaining_percentage // "") | tostring),
        "_" + ((.context_window.context_window_size // 0) | tostring),
        "_" + (.plan_tier // "")
    ] | @tsv' 2>/dev/null
)
model="${model#_}"
effort="${effort#_}"
cycle_mode="${cycle_mode#_}"
cwd="${cwd#_}"
transcript_path="${transcript_path#_}"
ctx_used="${ctx_used#_}"
ctx_remaining="${ctx_remaining#_}"
ctx_size="${ctx_size#_}"
plan_tier="${plan_tier#_}"

[ -z "$model" ] && model="Antigravity"
if [ -z "$cycle_mode" ] || [ "$cycle_mode" = "null" ]; then
    cycle_mode="default"
fi
[ -z "$cwd" ] && cwd="$PWD"

# display_name 끝에 붙은 "(XHigh)" 등이 effort 와 일치하면 중복 제거
if [ -n "$effort" ] && [ "$effort" != "null" ]; then
    suffix="${model##*\(}"
    if [ "$suffix" != "$model" ] && [ "${suffix%\)}" != "$suffix" ]; then
        inner=$(printf '%s' "${suffix%\)}" | tr '[:upper:]' '[:lower:]')
        effort_lower=$(printf '%s' "$effort" | tr '[:upper:]' '[:lower:]')
        if [ "$inner" = "$effort_lower" ]; then
            model="${model% (*}"
        fi
    fi
fi

# ── Extract quota from stdin JSON (.quota.<bucket>.remaining_fraction / reset_in_seconds) ──
# 현재 활성 모델 계열(gemini vs claude/gpt) 버킷 우선 매칭 후, 5h/weekly 분리
IFS=$'\t' read -r five_hour five_reset_sec five_reset_ts seven_day seven_reset_sec seven_reset_ts < <(
    printf '%s' "$input" | jq -r '
        (.quota // {} | to_entries) as $all |
        (.model.id // .model.display_name // "" | ascii_downcase) as $m |
        (if ($m | test("claude|opus|sonnet|haiku|gpt")) then "claude|gpt|anthropic|openai"
         elif ($m | test("gemini|orchestrator|neon|carbon|argon|hydrogen")) then "gemini"
         else "" end) as $fam |
        (if $fam != "" then
            ([$all[] | select(.key | ascii_downcase | test($fam))] | if length > 0 then . else $all end)
         else $all end) as $entries |
        def active_first:
            sort_by([
                (if (.value.remaining_fraction // 1) < 1 then 0 else 1 end),
                (if (.value.reset_in_seconds // 0) > 0 then 0 else 1 end)
            ]);
        def pick_five:
            ([$entries[] | select(.key | ascii_downcase | test("5h|five|hour"))] | active_first | first)
            // ([$entries[] | select((.key | ascii_downcase | test("week|7d|seven") | not) and .value.reset_in_seconds != null and .value.reset_in_seconds <= 21600)] | active_first | first);
        def pick_week:
            ([$entries[] | select(.key | ascii_downcase | test("week|7d|seven"))] | active_first | first)
            // ([$entries[] | select((.key | ascii_downcase | test("5h|five|hour") | not) and .value.reset_in_seconds != null and .value.reset_in_seconds > 21600)] | active_first | first);
        def used_pct(e):
            if e == null or e.value.remaining_fraction == null then ""
            else (((1 - e.value.remaining_fraction) * 100) | tostring)
            end;
        def reset_sec(e):
            if e == null or e.value.reset_in_seconds == null then ""
            else (e.value.reset_in_seconds | tostring)
            end;
        def reset_ts(e):
            if e == null or e.value.reset_time == null then ""
            else (e.value.reset_time | tostring)
            end;
        (pick_five) as $f |
        (pick_week) as $w |
        [
            "_" + used_pct($f),
            "_" + reset_sec($f),
            "_" + reset_ts($f),
            "_" + used_pct($w),
            "_" + reset_sec($w),
            "_" + reset_ts($w)
        ] | @tsv
    ' 2>/dev/null
)
five_hour="${five_hour#_}"
five_reset_sec="${five_reset_sec#_}"
five_reset_ts="${five_reset_ts#_}"
seven_day="${seven_day#_}"
seven_reset_sec="${seven_reset_sec#_}"
seven_reset_ts="${seven_reset_ts#_}"

# ── ANSI Colors ──
C_RESET="\033[0m"
C_DIM="\033[2m"
C_RED="\033[31m"
C_GREEN="\033[32m"
C_YELLOW="\033[33m"
C_BLUE="\033[34m"
C_MAGENTA="\033[35m"
C_CYAN="\033[36m"
C_GRAY="\033[38;5;249m"
C_DARK_GRAY="\033[38;5;237m"
C_PATH="\033[38;5;67m"
C_SKY="\033[38;5;117m"
C_ORANGE="\033[38;5;208m"

# ── Git status symbols ──
GIT_SYM_STASH="*"      # stash count
GIT_SYM_STAGED="+"     # staged files
GIT_SYM_MODIFIED="!"   # modified (unstaged) files
GIT_SYM_UNTRACKED="?"  # untracked files
GIT_SYM_CONFLICT="~"   # conflicted files

VIRTUAL_CTX_K=0      # 1M 모델에서 가상 컨텍스트 제한 (K 토큰 단위, 0이면 실제 1M 기준 사용)
PATH_TRUNCATE_LEFT=40

KERNEL_TYPE=$(uname -s)

# ── Helper: colored bar (10 chars) ──
render_bar() {
    local percent=${1:-0}
    local color="$2"
    local width=10
    local filled=$(( (percent * width) / 100 ))
    [ "$filled" -gt "$width" ] && filled=$width
    [ "$filled" -lt 0 ] && filled=0
    local empty=$(( width - filled ))
    local bar="" ebar=""
    for ((i=0; i<filled; i++)); do bar+="█"; done
    for ((i=0; i<empty; i++)); do ebar+="░"; done
    echo "${color}${bar}${C_DIM}${ebar}${C_RESET}"
}

colored_bar() {
    local percent=${1:-0}
    local color
    if [ "$percent" -ge 85 ] 2>/dev/null; then
        color="$C_RED"
    elif [ "$percent" -ge 60 ] 2>/dev/null; then
        color="$C_YELLOW"
    else
        color="$C_GREEN"
    fi
    render_bar "$percent" "$color"
}

get_remaining_color() {
    local remaining=${1:-100}
    if [ "$remaining" -lt 10 ] 2>/dev/null; then
        echo "$C_RED"
    elif [ "$remaining" -le 40 ] 2>/dev/null; then
        echo "$C_YELLOW"
    else
        echo "$C_GREEN"
    fi
}

# ── Helper: parse ISO8601 timestamp (UTC Z 지원) to epoch ──
parse_iso_to_epoch() {
    local ts="$1"
    [ -z "$ts" ] || [ "$ts" = "null" ] && return
    local stripped="${ts%%.*}"
    local is_utc=0
    case "$ts" in
        *Z|*+00:00|*-00:00) is_utc=1 ;;
    esac
    stripped="${stripped%%Z}"
    stripped="${stripped%%+*}"
    local epoch
    epoch=$(date -d "$ts" +%s 2>/dev/null)
    if [ -n "$epoch" ]; then
        echo "$epoch"
        return
    fi
    if [ "$is_utc" -eq 1 ]; then
        epoch=$(TZ=UTC /bin/date -j -f "%Y-%m-%dT%H:%M:%S" "$stripped" +%s 2>/dev/null)
    else
        epoch=$(/bin/date -j -f "%Y-%m-%dT%H:%M:%S" "$stripped" +%s 2>/dev/null)
    fi
    if [ -n "$epoch" ]; then
        echo "$epoch"
        return
    fi
    epoch=$(python3 -c "from datetime import datetime; print(int(datetime.fromisoformat('${ts}'.replace('Z','+00:00')).timestamp()))" 2>/dev/null)
    [ -n "$epoch" ] && echo "$epoch"
}

# ── Format remaining reset duration from seconds ──
format_duration_seconds() {
    local diff_s="$1"
    [ -z "$diff_s" ] || [ "$diff_s" = "null" ] && return
    [ "$diff_s" -le 0 ] 2>/dev/null && return
    local diff_m=$(( (diff_s + 59) / 60 ))
    if [ "$diff_m" -lt 60 ]; then
        echo "${diff_m}m"
    else
        local h=$((diff_m / 60))
        local m=$((diff_m % 60))
        if [ "$m" -gt 0 ]; then
            echo "${h}h ${m}m"
        else
            echo "${h}h"
        fi
    fi
}

format_reset_display() {
    local sec="$1"
    local ts="$2"
    if [ -n "$sec" ] && [ "$sec" != "null" ]; then
        format_duration_seconds "$sec"
        return
    fi
    [ -z "$ts" ] || [ "$ts" = "null" ] && return
    local reset_epoch now
    reset_epoch=$(parse_iso_to_epoch "$ts")
    [ -z "$reset_epoch" ] && return
    now=$(date +%s)
    format_duration_seconds $((reset_epoch - now))
}

format_quota_part() {
    local pct="$1"
    local reset_disp="$2"
    if [ -z "$pct" ] || [ "$pct" = "null" ]; then
        echo "${C_GRAY}?${C_RESET}"
        return
    fi
    local pct_int
    pct_int=$(LC_NUMERIC=C printf "%.0f" "$pct" 2>/dev/null)
    local out="${C_PATH}${pct_int}%${C_RESET}"
    if [ -n "$reset_disp" ]; then
        out+=" ${C_GRAY}(${reset_disp})${C_RESET}"
    fi
    echo "$out"
}

# ── Calculate session duration from Antigravity transcript (.created_at / .timestamp) ──
get_session_duration() {
    [ -z "$transcript_path" ] || [ ! -f "$transcript_path" ] && return
    local first_ts
    first_ts=$(head -20 "$transcript_path" 2>/dev/null | jq -r '.created_at // .timestamp // empty' 2>/dev/null | head -1)
    [ -z "$first_ts" ] && return
    local start_epoch now
    start_epoch=$(parse_iso_to_epoch "$first_ts")
    [ -z "$start_epoch" ] && return
    now=$(date +%s)
    local diff_s=$((now - start_epoch))
    [ "$diff_s" -lt 0 ] && diff_s=0
    local mins=$((diff_s / 60))
    if [ "$mins" -lt 1 ]; then
        echo "<1m"
    elif [ "$mins" -lt 60 ]; then
        echo "${mins}m"
    else
        local h=$((mins / 60))
        local m=$((mins % 60))
        echo "${h}h ${m}m"
    fi
}

# ── Get Antigravity CLI process memory (PID:MB) ──
get_agy_memory() {
    local pid=$$
    local agy_pid=""
    while [ "$pid" -gt 1 ] 2>/dev/null; do
        pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
        [ -z "$pid" ] && break
        [ "$pid" -le 1 ] && break
        local cmd base
        cmd=$(ps -o comm= -p "$pid" 2>/dev/null)
        base="${cmd##*/}"
        case "$base" in
            agy|antigravity|node|bun)
                agy_pid="$pid"
                ;;
        esac
    done
    [ -z "$agy_pid" ] && return
    local all_pids="$agy_pid"
    local queue="$agy_pid"
    while [ -n "$queue" ]; do
        local next_queue=""
        for p in $queue; do
            local children
            children=$(pgrep -P "$p" 2>/dev/null)
            if [ -n "$children" ]; then
                all_pids="$all_pids $children"
                next_queue="$next_queue $children"
            fi
        done
        queue=$(echo "$next_queue" | xargs)
    done
    local kb=0 p
    if [ "$KERNEL_TYPE" = "Darwin" ]; then
        local args=""
        for p in $all_pids; do args="$args -p $p"; done
        kb=$(footprint $args --noCategories -f bytes 2>/dev/null \
            | awk '/phys_footprint:/{s+=$2} END{print int(s/1024)}')
    else
        local pss
        for p in $all_pids; do
            pss=$(awk '/^Pss:/{print $2}' "/proc/$p/smaps_rollup" 2>/dev/null)
            [ -n "$pss" ] && kb=$((kb + pss))
        done
    fi
    local mb=$((kb / 1024))
    echo "${agy_pid}:${mb}"
}

get_memory_color() {
    local mb=$1
    if [ "$mb" -lt 500 ] 2>/dev/null; then
        echo "$C_GREEN"
    elif [ "$mb" -lt 1000 ] 2>/dev/null; then
        echo "$C_YELLOW"
    elif [ "$mb" -lt 2000 ] 2>/dev/null; then
        echo "$C_MAGENTA"
    else
        echo "$C_RED"
    fi
}

# ── Helper: effort level color (low/medium=회색, high=하늘, xhigh=노랑, max=빨강) ──
get_effort_color() {
    case "$1" in
        low|medium)      echo "$C_GRAY" ;;
        high)            echo "$C_SKY" ;;
        xhigh)           echo "$C_YELLOW" ;;
        max)             echo "$C_RED" ;;
        *)               echo "$C_GRAY" ;;
    esac
}

# ── Helper: 실행 모드 색상 (default=회색, accept-edits=하늘, auto=초록, plan=마젠타) ──
get_mode_color() {
    case "$1" in
        auto)            echo "$C_GREEN" ;;
        accept-edits)    echo "$C_SKY" ;;
        plan)            echo "$C_MAGENTA" ;;
        *)               echo "$C_GRAY" ;;
    esac
}

# ════════════════════════════════════════════
# Collect data
# ════════════════════════════════════════════

# CWD display (abbreviate home, truncate left if > $PATH_TRUNCATE_LEFT chars)
if [[ "$cwd" == "$HOME"* ]]; then
    cwd_display="~${cwd#$HOME}"
else
    cwd_display="$cwd"
fi
if [ "${#cwd_display}" -gt "$PATH_TRUNCATE_LEFT" ]; then
    truncated_len=$((PATH_TRUNCATE_LEFT - 3))
    cwd_display="...${cwd_display:(-$truncated_len)}"
fi

# Git branch + status
git_branch=""
git_stash=0
git_staged=0
git_modified=0
git_untracked=0
git_conflict=0
if git -C "$cwd" rev-parse --git-dir >/dev/null 2>&1; then
    git_branch=$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null || \
                 git -C "$cwd" describe --tags --exact-match 2>/dev/null || \
                 git -C "$cwd" rev-parse --short HEAD 2>/dev/null)
    git_stash=$(git -C "$cwd" stash list 2>/dev/null | wc -l | tr -d ' ')
    git_staged=$(git -C "$cwd" diff --cached --name-only 2>/dev/null | wc -l | tr -d ' ')
    git_modified=$(git -C "$cwd" diff --name-only 2>/dev/null | wc -l | tr -d ' ')
    git_untracked=$(git -C "$cwd" ls-files --others --exclude-standard 2>/dev/null | wc -l | tr -d ' ')
    git_conflict=$(git -C "$cwd" diff --name-only --diff-filter=U 2>/dev/null | wc -l | tr -d ' ')
fi

# Memory
mem_info=$(get_agy_memory)
agy_pid=""
mem_mb=""
if [ -n "$mem_info" ]; then
    agy_pid="${mem_info%%:*}"
    mem_mb="${mem_info##*:}"
fi

# Quota reset display
five_reset_display=$(format_reset_display "$five_reset_sec" "$five_reset_ts")
seven_reset_display=$(format_reset_display "$seven_reset_sec" "$seven_reset_ts")

# Session duration
session_dur=$(get_session_duration)

# ════════════════════════════════════════════
# LINE 1: 🧠 Model | 💪 Effort | Mode | Git | Path | RAM (PID)
# ════════════════════════════════════════════
line1="🧠 ${C_CYAN}${model}${C_RESET}"

if [ -n "$effort" ] && [ "$effort" != "null" ]; then
    effort_color=$(get_effort_color "$effort")
    line1+=" | ${effort_color}💪 ${effort}${C_RESET}"
fi

mode_color=$(get_mode_color "$cycle_mode")
line1+=" | ${mode_color}${cycle_mode}${C_RESET}"

if [ -n "$SSH_TTY" ] && [ -n "$SSH_CONNECTION" ]; then
    line1+=" | ${C_ORANGE}SSH${C_RESET}"
fi

if [ -n "$git_branch" ]; then
    line1+=" | ${C_MAGENTA}${git_branch}${C_RESET}"
    git_status_parts=""
    [ "$git_stash" -gt 0 ] 2>/dev/null && git_status_parts+="${GIT_SYM_STASH}${git_stash} "
    [ "$git_staged" -gt 0 ] 2>/dev/null && git_status_parts+="${GIT_SYM_STAGED}${git_staged} "
    [ "$git_modified" -gt 0 ] 2>/dev/null && git_status_parts+="${GIT_SYM_MODIFIED}${git_modified} "
    [ "$git_untracked" -gt 0 ] 2>/dev/null && git_status_parts+="${GIT_SYM_UNTRACKED}${git_untracked} "
    [ "$git_conflict" -gt 0 ] 2>/dev/null && git_status_parts+="${GIT_SYM_CONFLICT}${git_conflict} "
    if [ -n "$git_status_parts" ]; then
        git_status_parts="${git_status_parts% }"
        line1+=" ${C_YELLOW}(${git_status_parts})${C_RESET}"
    fi
else
    line1+=" | ${C_GRAY}X${C_RESET}"
fi

line1+=" | ${C_PATH}${cwd_display}${C_RESET}"

if [ -n "$mem_mb" ] && [ "$mem_mb" != "0" ]; then
    mem_color=$(get_memory_color "$mem_mb")
    line1+=" | ${mem_color}${mem_mb}MB${C_RESET} ${C_GRAY}(${agy_pid})${C_RESET}"
fi

# ════════════════════════════════════════════
# LINE 2: 5h | Weekly | Context Bar % | IDE | Duration | HH:MM:SS
# ════════════════════════════════════════════
line2=""
line2_parts=()

line2_parts+=("$(format_quota_part "$five_hour" "$five_reset_display")")
line2_parts+=("$(format_quota_part "$seven_day" "$seven_reset_display")")

# Context bar + remaining %
if [ -z "$ctx_used" ] || [ "$ctx_used" = "null" ]; then
    ctx_used=0
fi
if [ -z "$ctx_remaining" ] || [ "$ctx_remaining" = "null" ]; then
    ctx_remaining=100
fi
ctx_used_int=$(LC_NUMERIC=C printf "%.0f" "$ctx_used" 2>/dev/null)
ctx_remaining_int=$(LC_NUMERIC=C printf "%.0f" "$ctx_remaining" 2>/dev/null)

if ( [[ "$model" == *"[1m]"* ]] || [ "${ctx_size:-0}" -ge 1000000 ] 2>/dev/null ) && [ "$VIRTUAL_CTX_K" -gt 0 ] 2>/dev/null; then
    virtual_used=$(( ctx_used_int * 1000 / VIRTUAL_CTX_K ))
    virtual_remaining=$(( 100 - virtual_used ))
    [ "$virtual_remaining" -lt 0 ] && virtual_remaining=0
    bar_val=$virtual_used
    [ "$bar_val" -gt 100 ] && bar_val=100
    if [ "$virtual_used" -ge 100 ]; then
        ctx_bar=$(render_bar "$ctx_used_int" "$C_DARK_GRAY")
        line2_parts+=("${ctx_bar} ${C_RED}0%${C_RESET} ${C_YELLOW}-(${ctx_remaining_int}%)${C_RESET}")
    else
        ctx_bar=$(colored_bar "$bar_val")
        local_ctx_color=$(get_remaining_color "$virtual_remaining")
        line2_parts+=("${ctx_bar} ${local_ctx_color}${virtual_remaining}%${C_RESET}")
    fi
else
    ctx_bar=$(colored_bar "$ctx_used_int")
    local_ctx_color=$(get_remaining_color "$ctx_remaining_int")
    line2_parts+=("${ctx_bar} ${local_ctx_color}${ctx_remaining_int}%${C_RESET}")
fi

# IDE integration status (Antigravity / VS Code 내장 터미널 여부)
if [ -n "$VSCODE_IPC_HOOK_CLI" ] || [ -n "$VSCODE_INJECTION" ] || [ "$TERM_VSCODE" = "1" ] || [ "$TERM_PROGRAM" = "vscode" ]; then
    line2_parts+=("${C_GREEN}IDE${C_RESET}")
else
    line2_parts+=("${C_GRAY}NO IDE${C_RESET}")
fi

# Session duration
if [ -z "$session_dur" ]; then
    session_dur="0m"
fi
line2_parts+=("${C_GRAY}${session_dur}${C_RESET}")

# Current time
time_display=$(date "+%H:%M:%S")
line2_parts+=("${C_GRAY}${time_display}${C_RESET}")

# Join line2 parts with " | "
for i in "${!line2_parts[@]}"; do
    if [ "$i" -gt 0 ]; then
        line2+=" | "
    fi
    line2+="${line2_parts[$i]}"
done

# ════════════════════════════════════════════
# Output
# ════════════════════════════════════════════
echo -e "${line1}\n${line2}"
