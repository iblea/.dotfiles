#!/bin/bash
# mdview: live-preview.nvim을 headless nvim으로 기동하는 마크다운 브라우저 프리뷰
#
# 사용법
#   mdview.sh start [-o] <file.md>     서버 기동 및 URL 출력 (-o: 브라우저 오픈), 실행 중이면 기존 URL 출력
#   mdview.sh restart [-o] <file.md>   기존 서버 종료 후 같은 포트로 재기동
#   mdview.sh stop [<file.md>|--all]   서버 종료
#   mdview.sh list [--all]             실행 중인 서버 목록 (PID OWNER PORT URL FILE)
#
# 종료 조건: md 파일 삭제 / 기동한 Claude 세션(CLAUDE_PID) 종료 / stop 명령
# 범위: Claude 세션 안에서는 그 세션이 띄운 서버만, 일반 터미널에서는 전체 (--all: 항상 전체)
# 외부 수정(Claude, 다른 에디터) 반영: 0.5초 주기 checktime → TextChanged → 브라우저 갱신

set -u

STATE_DIR="/tmp/mdview-$(id -u)"
PLUGIN_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/nvim/lazy/live-preview.nvim"
PORT_BASE=5501
PORT_START=$PORT_BASE # restart 시 기존 포트로 변경
OWNER="${CLAUDE_PID:-}"

die() { echo "mdview: $*" >&2; exit 1; }
usage() { sed -n '4,8p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

abspath() { (cd "$(dirname "$1")" 2>/dev/null && echo "$(pwd -P)/$(basename "$1")"); }

open_url() {
  if [ "$(uname)" = "Darwin" ]; then open "$1"; else xdg-open "$1" >/dev/null 2>&1; fi
}

# info 파일 형식: pid \t owner \t port \t file \t url (owner 없으면 "-")
read_info() { IFS=$'\t' read -r I_PID I_OWNER I_PORT I_FILE I_URL < "$1"; }

# PID 재사용 오인 방지용 커맨드라인 확인
alive() { kill -0 "$1" 2>/dev/null && ps -p "$1" -o command= 2>/dev/null | grep -q "mdview.lua"; }

# 죽은 인스턴스 정리 후 살아있는 info 파일 목록 출력
instances() {
  local f
  for f in "$STATE_DIR"/*.info; do
    [ -e "$f" ] || continue
    read_info "$f"
    if alive "$I_PID"; then echo "$f"; else rm -f "$f"; fi
  done
}

# 현재 세션 소유 여부 (일반 터미널이면 항상 참)
in_scope() { [ -z "$OWNER" ] || [ "$I_OWNER" = "$OWNER" ]; }

write_lua() {
  cat > "$STATE_DIR/mdview.lua" <<'EOF'
-- mdview: live-preview.nvim 단독 headless 서버
local file  = vim.fn.expand("%:p")
local port  = tonumber(vim.env.MDVIEW_PORT)
local owner = tonumber(vim.env.MDVIEW_OWNER) -- "-"이면 nil → 세션 감시 생략
local info  = vim.env.MDVIEW_INFO

vim.opt.rtp:prepend(vim.env.MDVIEW_PLUGIN)
vim.o.autoread = true

local config = require("livepreview.config")
config.set({ port = port, dynamic_root = true, sync_scroll = false })
local lp = require("livepreview")

local function quit()
  pcall(lp.close)
  os.remove(info)
  os.remove((info:gsub("%.info$", ".log")))
  vim.cmd("qa!")
end

vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = function()
  lp.start(file, port)
  local url = ("http://%s:%d/%s"):format(config.config.address, port, vim.uri_encode(vim.fs.basename(file)))
  -- info 파일 생성 = 기동 완료 신호
  local fd = assert(io.open(info, "w"))
  fd:write(table.concat({ vim.fn.getpid(), vim.env.MDVIEW_OWNER, port, file, url }, "\t"), "\n")
  fd:close()

  -- 0.5초 주기: 소유 세션 종료 및 파일 삭제 감시, 외부 수정 반영
  local missing = 0
  vim.uv.new_timer():start(500, 500, vim.schedule_wrap(function()
    if owner and not vim.uv.kill(owner, 0) then return quit() end
    if not vim.uv.fs_stat(file) then
      missing = missing + 1
      if missing >= 2 then return quit() end -- 저장 중 순간 부재 오탐 방지
      return
    end
    missing = 0
    vim.cmd("silent! checktime")
  end))
end })
EOF
}

cmd_start() {
  local open=0
  [ "${1:-}" = "-o" ] && { open=1; shift; }
  [ $# -eq 1 ] || usage
  [ -f "$1" ] || die "파일 없음: $1"
  [ -d "$PLUGIN_DIR" ] || die "live-preview.nvim 없음: $PLUGIN_DIR"
  command -v nvim >/dev/null || die "nvim 없음"
  local file; file=$(abspath "$1")
  local f

  # 같은 세션 + 같은 파일이면 기존 서버 재사용
  for f in $(instances); do
    read_info "$f"
    if [ "$I_FILE" = "$file" ] && [ "$I_OWNER" = "${OWNER:--}" ]; then
      echo "$I_URL (already running, pid $I_PID)"
      [ $open -eq 1 ] && open_url "$I_URL"
      return 0
    fi
  done

  local port=$PORT_START
  while lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; do port=$((port + 1)); done

  mkdir -p "$STATE_DIR" && chmod 700 "$STATE_DIR"
  write_lua
  local info="$STATE_DIR/$port.info"
  rm -f "$info"
  MDVIEW_OWNER="${OWNER:--}" MDVIEW_PORT="$port" MDVIEW_INFO="$info" MDVIEW_PLUGIN="$PLUGIN_DIR" \
    nohup nvim --headless --noplugin -n -i NONE -u "$STATE_DIR/mdview.lua" "$file" \
    >"$STATE_DIR/$port.log" 2>&1 </dev/null &

  local i
  for i in $(seq 50); do
    [ -s "$info" ] && break
    sleep 0.1
  done
  [ -s "$info" ] || die "기동 실패 (log: $STATE_DIR/$port.log)"
  read_info "$info"
  echo "$I_URL"
  [ $open -eq 1 ] && open_url "$I_URL"
  return 0
}

cmd_restart() {
  local opt=""
  [ "${1:-}" = "-o" ] && { opt="-o"; shift; }
  [ $# -eq 1 ] || usage
  [ -f "$1" ] || die "파일 없음: $1"
  local file; file=$(abspath "$1")
  local f i

  # 같은 세션 + 같은 파일 서버 종료, 포트 해제 대기 (live-preview는 bind 실패를 무시하므로 필수)
  for f in $(instances); do
    read_info "$f"
    [ "$I_FILE" = "$file" ] && [ "$I_OWNER" = "${OWNER:--}" ] || continue
    kill "$I_PID" 2>/dev/null
    for i in $(seq 30); do alive "$I_PID" || break; sleep 0.1; done
    alive "$I_PID" && kill -9 "$I_PID" 2>/dev/null
    rm -f "$f" "${f%.info}.log"
    PORT_START=$I_PORT
  done
  cmd_start $opt "$1"
}

cmd_stop() {
  local target="" all=0 f n=0
  case "${1:-}" in
    --all) all=1 ;;
    "") ;;
    *) target=$(abspath "$1") ;;
  esac
  for f in $(instances); do
    read_info "$f"
    [ $all -eq 1 ] || in_scope || continue
    [ -z "$target" ] || [ "$I_FILE" = "$target" ] || continue
    kill "$I_PID" 2>/dev/null
    rm -f "$f" "${f%.info}.log"
    echo "stopped: $I_URL ($I_FILE)"
    n=$((n + 1))
  done
  [ $n -gt 0 ] || echo "mdview: 종료할 서버 없음"
}

cmd_list() {
  local all=0 f
  [ "${1:-}" = "--all" ] && all=1
  for f in $(instances); do
    read_info "$f"
    [ $all -eq 1 ] || in_scope || continue
    printf '%s\t%s\t%s\t%s\t%s\n' "$I_PID" "$I_OWNER" "$I_PORT" "$I_URL" "$I_FILE"
  done
}

case "${1:-}" in
  start) shift; cmd_start "$@" ;;
  restart) shift; cmd_restart "$@" ;;
  stop)  shift; cmd_stop "$@" ;;
  list)  shift; cmd_list "$@" ;;
  *) usage ;;
esac
