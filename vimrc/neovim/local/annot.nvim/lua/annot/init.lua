-- 플러그인 진입점: 설정, autocmd, :Annot 명령 등록
local config = require("annot.config")
local render = require("annot.render")
local track = require("annot.track")

local M = {}

local api = vim.api

-- 버퍼별 TextChanged 디바운스 타이머
local timers = {}

local function stop_timer(bufnr)
  local t = timers[bufnr]
  if t then
    t:stop()
    t:close()
    timers[bufnr] = nil
  end
end

local function debounced_redraw(bufnr)
  stop_timer(bufnr)
  local t = vim.uv.new_timer()
  timers[bufnr] = t
  t:start(
    100,
    0,
    vim.schedule_wrap(function()
      -- 대기 중 교체·정리된 타이머는 무시
      if timers[bufnr] ~= t then
        return
      end
      stop_timer(bufnr)
      if api.nvim_buf_is_valid(bufnr) then
        track.redraw(bufnr)
      end
    end)
  )
end

-- 실제 파일 후보 버퍼 (buftype 빈 값, scheme:// 아님)
local function attachable(bufnr)
  local name = api.nvim_buf_get_name(bufnr)
  return vim.bo[bufnr].buftype == "" and name ~= "" and not name:match("^%a[%w+.-]*://")
end

-- 하위 명령 이름 (완성 순서)
local SUBCOMMANDS = { "add", "del", "send", "rm", "toggle", "list", "show" }

-- 하위 명령 실행: actions 모듈에 동작이 없으면 미구현 안내
local function run(opts)
  local sub = opts.fargs[1]
  local actions = require("annot.actions")
  if not sub or not vim.tbl_contains(SUBCOMMANDS, sub) then
    actions.notify("사용법: :Annot " .. table.concat(SUBCOMMANDS, "|"), vim.log.levels.WARN)
    return
  end
  if type(actions[sub]) ~= "function" then
    actions.notify(sub .. ": not implemented", vim.log.levels.WARN)
    return
  end
  -- send 대상은 하나만 (여러 개면 어느 pane인지 모호)
  if sub == "send" and #opts.fargs > 2 then
    actions.notify("사용법: :Annot send [target]", vim.log.levels.WARN)
    return
  end
  -- 하위 명령 에러는 traceback 대신 알림
  local ok, err = pcall(function()
    -- send/list는 선택 인자만 전달
    if sub == "send" then
      actions.send(opts.fargs[2])
    elseif sub == "list" then
      actions.list(opts.fargs[2] == "all")
    else
      actions[sub](opts)
    end
  end)
  if not ok then
    actions.notify((tostring(err):gsub("^annot: ", "")), vim.log.levels.ERROR)
  end
end

local function complete(arglead, cmdline)
  local parts = vim.split(vim.trim(cmdline), "%s+")
  local nargs = #parts - (cmdline:match("%s$") and 0 or 1)
  if nargs <= 1 then
    return vim.tbl_filter(function(s)
      return vim.startswith(s, arglead)
    end, SUBCOMMANDS)
  end
  if nargs == 2 and parts[2] == "list" and vim.startswith("all", arglead) then
    return { "all" }
  end
  return {}
end

function M.setup(opts)
  config.setup(opts)
  render.setup_highlights()

  local group = api.nvim_create_augroup("annot", { clear = true })
  api.nvim_create_autocmd({ "BufReadPost", "FileChangedShellPost" }, {
    group = group,
    callback = function(args)
      if attachable(args.buf) then
        track.attach(args.buf)
      end
    end,
  })
  api.nvim_create_autocmd("BufWritePost", {
    group = group,
    callback = function(args)
      if attachable(args.buf) then
        track.on_write(args.buf, args.match)
      end
    end,
  })
  api.nvim_create_autocmd("TextChanged", {
    group = group,
    callback = function(args)
      if attachable(args.buf) then
        debounced_redraw(args.buf)
      end
    end,
  })
  api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(args)
      stop_timer(args.buf)
      track.detach(args.buf)
    end,
  })
  -- 커서 줄 코멘트 팝업 자동 표시 (show_on_hold 활성 시)
  api.nvim_create_autocmd("CursorHold", {
    group = group,
    callback = function(args)
      if not config.get().show_on_hold or not attachable(args.buf) or args.buf ~= api.nvim_get_current_buf() then
        return
      end
      require("annot.actions").show_on_hold()
    end,
  })
  api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = function()
      render.setup_highlights()
    end,
  })

  api.nvim_create_user_command("Annot", run, { nargs = "*", range = true, complete = complete })

  -- 이미 열린 실제 파일 버퍼 attach
  for _, bufnr in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(bufnr) and attachable(bufnr) then
      track.attach(bufnr)
    end
  end
end

return M
