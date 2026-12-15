#!/bin/bash
# pane-slot.sh: pane 고정 번호(@pane_slot) 관리
#
# tmux pane index는 레이아웃 순서라 split 위치에 따라 기존 pane 번호가 밀린다.
# (1.1/1.2 에서 1.1을 split하면 기존 1.2가 1.3으로 밀림)
# 그래서 pane마다 고정 번호를 pane 옵션(@pane_slot)으로 붙여 index 대신 사용한다.
#   - 기존 pane 번호는 유지, 새 pane은 window 안에서 비어 있는 가장 작은 번호
#   - 번호는 window마다 독립 (1.2 / 2.2 공존 가능)
#   - 시작 번호는 pane-base-index
#   - 번호를 부여한 window를 @pane_slot_win에 기록, 다른 window에서 옮겨 온 pane
#     (join-pane/move-pane/break-pane)은 새 pane 취급
#
# Usage:
#   pane-slot.sh sync                       # 번호 없는/중복 pane에 빈 번호 부여 (hook에서 호출)
#   pane-slot.sh swap <src-pane-id> <N|.N|W.N>
#     N   : src의 window를 N번 window와 swap
#     .N  : src pane을 같은 window의 N번 pane과 swap
#     W.N : src pane을 W번 window의 N번 pane과 swap
#   pane-slot.sh move <src-pane-id> <.N|W.N>[h|j|k|l]   # 접힌 pane은 접힌 채로 이동 (pane-fold.sh join)
#     .N  : src pane을 같은 window의 N번 pane 아래로 이동
#     W.N : src pane을 W번 window의 N번 pane 아래로 이동
#     끝의 h/j/k/l : 대상 pane의 왼쪽/아래/위/오른쪽 (생략 시 아래)
#     번호 생략(.j / W.l 등) : window 전체 기준 가장자리 (방향 필수)
#     점 없는 입력(N)은 window 번호와 혼동되므로 거부
#   pane-slot.sh renumber <src-pane-id> <y|N>   # src의 window 번호를 레이아웃 순서(pane_index)로 재정렬 (일회성)
#     y   : 전체를 레이아웃 순서대로 재정렬 (한글 입력 상태의 ㅛ 동일)
#     N   : src pane이 N번, 나머지는 남은 번호를 레이아웃 순서대로 부여
#     빈 값은 무시, 그 외 입력은 변경 없이 안내만 표시

sync_slots() {
    local base
    base="$(tmux show-options -gv pane-base-index 2>/dev/null)"

    # window별 index 순회: 이 window에서 부여된 유효/미중복 번호는 유지, 나머지는 빈 번호 중 가장 작은 값 부여
    # (linked window는 여러 session에 중복 출력되므로 pane_id 기준 1회만 처리)
    tmux list-panes -a -F '#{window_id}|#{pane_id}|#{@pane_slot}|#{@pane_slot_win}' 2>/dev/null |
    awk -F '|' -v base="${base:-0}" '
        $2 in seen { next }
        {
            seen[$2] = 1
            w = $1
            if (!(w in cnt)) wins[++nw] = w
            id[w, ++cnt[w]] = $2
            if ($4 == w && $3 ~ /^[0-9]+$/ && $3 >= base && !((w, $3 + 0) in used))
                used[w, $3 + 0] = 1
            else
                need[w, cnt[w]] = 1
        }
        END {
            for (i = 1; i <= nw; i++) {
                w = wins[i]
                s = base
                for (j = 1; j <= cnt[w]; j++) {
                    if (!((w, j) in need)) continue
                    while ((w, s) in used) s++
                    used[w, s] = 1
                    print w, id[w, j], s
                }
            }
        }' |
    while read -r win_id pane_id slot; do
        tmux set-option -p -t "$pane_id" @pane_slot "$slot" \; \
            set-option -p -t "$pane_id" @pane_slot_win "$win_id"
    done
}

swap_target() {
    local src="$1" input="$2" sess target slot dst src_win src_slot dst_win dst_slot
    sess="$(tmux display-message -p -t "$src" '#{session_id}')"

    # ".N" -> 현재 window의 N번 pane, "W.N" -> W번 window의 N번 pane
    case "$input" in
        .*)  target="$src"; slot="${input#.}" ;;
        *.*) target="${sess}:${input%%.*}"; slot="${input#*.}" ;;
        *)
            # "N" -> 현재 window를 N번 window와 swap (-d: 포커스는 현재 window를 따라감)
            tmux swap-window -d -s "$src" -t "${sess}:${input}" 2>/dev/null ||
                tmux display-message -d 2000 "swap failed: no such window [$input]"
            return
            ;;
    esac
    dst="$(tmux list-panes -t "$target" -F '#{@pane_slot} #{pane_id}' 2>/dev/null |
        awk -v s="$slot" 's != "" && $1 == s { n++; id = $2 } END { if (n == 1) print id }')"

    # 실패 시 run-shell이 view mode로 pane을 덮지 않도록 stderr 무시 + display-message로 알림
    if [ -z "$dst" ]; then
        tmux display-message -d 2000 "swap failed: no such pane [$input]"
        return
    fi

    read -r src_win src_slot <<< "$(tmux display-message -p -t "$src" '#{window_id} #{@pane_slot}')"
    read -r dst_win dst_slot <<< "$(tmux display-message -p -t "$dst" '#{window_id} #{@pane_slot}')"

    if [ "$src_win" = "$dst_win" ]; then
        # 같은 window: 번호가 pane을 따라 이동
        tmux swap-pane -s "$src" -t "$dst" 2>/dev/null
    else
        # 다른 window: 번호는 window마다 따로라서 들어온 pane이 나간 pane 번호를 이어받음
        # (sync hook이 중간 상태를 보지 않도록 swap과 번호 교환을 한 번의 명령 목록으로 처리)
        tmux swap-pane -s "$src" -t "$dst" \; \
            set-option -p -t "$src" @pane_slot "$dst_slot" \; set-option -p -t "$src" @pane_slot_win "$dst_win" \; \
            set-option -p -t "$dst" @pane_slot "$src_slot" \; set-option -p -t "$dst" @pane_slot_win "$src_win" 2>/dev/null
    fi
    [ $? -eq 0 ] || tmux display-message -d 2000 "swap failed: [$input]"
}

move_target() {
    local src="$1" input="$2" sess win slot dir="" full="" target dst
    [ -z "$input" ] && return
    # 점 없는 입력("1")은 window 번호로 오인해 다른 window로 보내는 실수 방지를 위해 거부
    case "$input" in
        *.*) ;;
        *)
            tmux display-message -d 2000 "move failed: use .N[hjkl] or W.N[hjkl] [$input]"
            return
            ;;
    esac
    sess="$(tmux display-message -p -t "$src" '#{session_id}')"
    win="${input%%.*}"
    slot="${input#*.}"

    # 끝의 h/j/k/l -> 붙일 방향 (생략 시 join 기본값인 아래)
    case "$slot" in
        *[hjkl]) dir="${slot: -1}"; slot="${slot%?}" ;;
    esac

    # ".N" -> 현재 window, "W.N" -> W번 window
    if [ -z "$win" ]; then target="$src"; else target="${sess}:${win}"; fi

    if [ -z "$slot" ]; then
        # 번호 생략(".j", "2.l") -> window 전체 기준 가장자리, "." 단독 실수 방지로 방향 필수
        if [ -z "$dir" ]; then
            tmux display-message -d 2000 "move failed: no pane or direction [$input]"
            return
        fi
        full=f
        # -f는 레이아웃상 window 가장자리에 붙지만 pane 목록에는 dst 바로 뒤(-b면 앞)에 삽입됨
        # select-layout(@fold_base 복원)은 목록 순서대로 pane을 배치하므로 둘이 어긋나지 않게
        # 아래/오른쪽은 목록 마지막 pane, 위/왼쪽은 목록 첫 pane을 dst로 선택
        case "$dir" in
            h|k) dst="$(tmux list-panes -t "$target" -F '#{pane_id}' 2>/dev/null | grep -vxF -- "$src" | head -n 1)" ;;
            *)   dst="$(tmux list-panes -t "$target" -F '#{pane_id}' 2>/dev/null | grep -vxF -- "$src" | tail -n 1)" ;;
        esac
    else
        dst="$(tmux list-panes -t "$target" -F '#{@pane_slot} #{pane_id}' 2>/dev/null |
            awk -v s="$slot" 's != "" && $1 == s { n++; id = $2 } END { if (n == 1) print id }')"
    fi

    if [ -z "$dst" ]; then
        tmux display-message -d 2000 "move failed: no such pane [$input]"
        return
    fi
    "$(dirname "$0")/pane-fold.sh" join "$src" "$dst" "$dir" "$full"
}

renumber_slots() {
    # pane_index(레이아웃 트리 순서, pane-base-index부터 빈틈 없음) 순서로 고정 번호를 덮어씀
    # (sync hook이 중복 번호 중간 상태를 보지 않도록 한 번의 명령 목록으로 처리)
    # 완료 후 바뀐 번호(기존->새 번호)를 success 메시지로 알림
    local src="$1" input="$2" id idx win old i new next ids=() idxs=() olds=() args=() changes=()
    [ -z "$input" ] && return
    while read -r id idx win old; do
        ids+=("$id"); idxs+=("$idx"); olds+=("$old")
    done < <(tmux list-panes -t "$src" -F '#{pane_id} #{pane_index} #{window_id} #{@pane_slot}' 2>/dev/null)
    [ ${#ids[@]} -eq 0 ] && return
    win="$(tmux display-message -p -t "$src" '#{window_id}')"

    case "$input" in
        y|ㅛ) input="" ;;
        *)
            # 재정렬 후 존재하는 번호만 허용
            if ! printf '%s\n' "${idxs[@]}" | grep -qxF -- "$input"; then
                tmux display-message -d 2000 "renumber failed: use y or ${idxs[0]}-${idxs[${#idxs[@]}-1]}"
                return
            fi
            ;;
    esac

    # src는 입력 번호, 나머지는 입력 번호를 뺀 번호를 레이아웃 순서대로 부여
    next="${idxs[0]}"
    for i in "${!ids[@]}"; do
        if [ -n "$input" ] && [ "${ids[i]}" = "$src" ]; then
            new="$input"
        else
            [ "$next" = "$input" ] && next=$((next + 1))
            new="$next"
            next=$((next + 1))
        fi
        [ "${olds[i]}" != "$new" ] && changes+=("${olds[i]}->$new")
        [ ${#args[@]} -gt 0 ] && args+=(\;)
        args+=(set-option -p -t "${ids[i]}" @pane_slot "$new" \; set-option -p -t "${ids[i]}" @pane_slot_win "$win")
    done
    tmux "${args[@]}" \; display-message -d 2000 "success! ${changes[*]:-(already sorted)}"
}

case "$1" in
    sync) sync_slots ;;
    swap) swap_target "$2" "$3" ;;
    move) move_target "$2" "$3" ;;
    renumber) renumber_slots "$2" "$3" ;;
    *)
        echo "Usage: pane-slot.sh sync | swap <src-pane-id> <slot> | move <src-pane-id> <slot> | renumber <src-pane-id> <y|N>" >&2
        exit 1
        ;;
esac
