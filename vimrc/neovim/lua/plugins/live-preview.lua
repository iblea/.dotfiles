-- 브라우저 실시간 마크다운 프리뷰 (mermaid/KaTeX 로컬 번들, 외부 런타임 불필요)
-- :LivePreview start / close, nvim 종료 시 서버 자동 정리

-- PID로 다른 nvim의 RPC 소켓 탐색
-- (XDG_RUNTIME_DIR 사용 시 공유 run 디렉토리, 그 외 nvim.<user>/<랜덤>/ 하위)
local function find_nvim_socket(pid)
  local run = vim.fn.stdpath("run")
  local socks = vim.fn.glob(run .. "/nvim." .. pid .. ".*", false, true)
  if #socks == 0 then
    socks = vim.fn.glob(vim.fs.dirname(run) .. "/*/nvim." .. pid .. ".*", false, true)
  end
  return socks[1]
end

-- 포트 점유 선확인: 비어 있으면 true
-- 다른 nvim 점유 시 확인 후 RPC로 해당 프리뷰만 종료 (nvim 자체는 유지), 그 외 점유는 불가
-- (플러그인이 listen 실패를 무시해 기동 상태로 오인하는 문제 회피)
local function ensure_port_free(port)
  local utils = require("livepreview.utils")
  local me = vim.uv.os_getpid()
  local function others()
    return vim.tbl_filter(function(p) return p.pid ~= me end, utils.processes_listening_on_port(port))
  end
  local p = others()[1]
  if not p then
    return true
  end
  local sock = p.name == "nvim" and find_nvim_socket(p.pid)
  if not sock then
    vim.notify(("LivePreview: port %d is in use by %s (PID %d)"):format(port, p.name, p.pid), vim.log.levels.ERROR)
    return false
  end
  local msg = ("LivePreview: port %d is in use by nvim (PID %d).\nStop its preview and start here?"):format(port, p.pid)
  if vim.fn.confirm(msg, "&Yes\n&No", 2) ~= 1 then
    return false
  end
  local res = vim.system({
    vim.v.progpath, "--headless", "--clean", "--server", sock, "--remote-expr",
    'luaeval("(function() require([[livepreview]]).close() return 1 end)()")',
  }, { timeout = 3000 }):wait()
  -- 서버 close 비동기라 포트 해제 대기
  if res.code ~= 0 or not vim.wait(2000, function() return #others() == 0 end, 100) then
    vim.notify(("LivePreview: failed to stop the preview of nvim (PID %d)"):format(p.pid), vim.log.levels.ERROR)
    return false
  end
  return true
end

-- 서버 가동 중 + webroot 하위 파일이면 재시작 없이 브라우저만 오픈, 그 외 포트 선확인 후 start
-- (serverObj.webroot 등 플러그인 내부 API 의존)
local function open_preview()
  local lp = require("livepreview")
  local utils = require("livepreview.utils")
  local file = vim.api.nvim_buf_get_name(0)
  local rel = lp.is_running()
    and utils.supported_filetype(file)
    and utils.get_relative_path(file, lp.serverObj.webroot)
  if not rel then
    if ensure_port_free(require("livepreview.config").config.port) then
      vim.cmd("LivePreview start")
    end
    return
  end
  local cfg = require("livepreview.config").config
  utils.open_browser(("http://%s:%d/%s"):format(cfg.address, cfg.port, vim.uri_encode(rel)), cfg.browser)
end

return {
  "brianhuster/live-preview.nvim",
  cmd = "LivePreview",
  keys = {
    { "<leader>oi", open_preview, desc = "Open LivePreview" },
    { "<leader>ou", "<cmd>LivePreview close<cr>", desc = "Stop LivePreview" },
  },
}
