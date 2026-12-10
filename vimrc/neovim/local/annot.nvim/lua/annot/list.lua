-- 코멘트 목록 float + 미리보기 (spec 5.6)
local config = require("annot.config")
local render = require("annot.render")
local store = require("annot.store")
local track = require("annot.track")

local M = {}

local api = vim.api

local SYMBOLS = { pending = "●", sent = "○", archived = "⊘" }

local function notify(msg, level)
  require("annot.actions").notify(msg, level)
end

-- 목록 항목 수집 (정렬: path, archived 뒤, start_line)
function M.items(opts)
  local files = {}
  if opts.all then
    files = store.list_all()
  elseif opts.path then
    local d = store.read(opts.path)
    if d then
      d.path = d.path or opts.path
      files = { d }
    end
  end
  local res = {}
  local width = config.get().summary_width
  for _, d in ipairs(files) do
    local shown = opts.all and vim.fn.fnamemodify(d.path, ":~:.") or vim.fn.fnamemodify(d.path, ":t")
    for _, c in ipairs(d.comments) do
      local sym = SYMBOLS[c.status] or SYMBOLS.pending
      res[#res + 1] = {
        path = d.path,
        comment = c,
        symbol = sym,
        label = ("%s %s:%d  %s"):format(sym, shown, c.range.start_line, render.summary(c.body, width)),
      }
    end
  end
  table.sort(res, function(a, b)
    if a.path ~= b.path then
      return a.path < b.path
    end
    local aa, ba = a.comment.status == "archived", b.comment.status == "archived"
    if aa ~= ba then
      return ba
    end
    return a.comment.range.start_line < b.comment.range.start_line
  end)
  return res
end

-- 경로가 같은 추적 중 로드 버퍼 탐색
local function tracked_buf(path)
  for _, b in ipairs(api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(b) and track.path(b) == path then
      return b
    end
  end
end

local function win_buf_path(win)
  if not api.nvim_win_is_valid(win) then
    return nil
  end
  return track.path(api.nvim_win_get_buf(win))
end

local function close(s)
  for _, w in ipairs({ s.win, s.preview_win }) do
    if w and api.nvim_win_is_valid(w) then
      pcall(api.nvim_win_close, w, true)
    end
  end
end

local function current_item(s)
  if not api.nvim_win_is_valid(s.win) then
    return nil
  end
  return s.items[api.nvim_win_get_cursor(s.win)[1]]
end

-- 미리보기 갱신 (인용 + 빈 줄 + 본문)
local function update_preview(s)
  local it = current_item(s)
  local lines = {}
  if it then
    vim.list_extend(lines, vim.split(it.comment.quote or "", "\n", { plain = true }))
    lines[#lines + 1] = ""
    vim.list_extend(lines, vim.split(it.comment.body or "", "\n", { plain = true }))
  end
  vim.bo[s.preview_buf].modifiable = true
  api.nvim_buf_set_lines(s.preview_buf, 0, -1, false, lines)
  vim.bo[s.preview_buf].modifiable = false
end

-- 항목 재수집 후 목록·미리보기 갱신 (비면 닫음)
local function refresh(s)
  s.items = M.items(s.opts)
  if #s.items == 0 then
    close(s)
    return
  end
  local lines = {}
  for i, it in ipairs(s.items) do
    lines[i] = it.label
  end
  vim.bo[s.buf].modifiable = true
  api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
  vim.bo[s.buf].modifiable = false
  local row = math.min(api.nvim_win_get_cursor(s.win)[1], #lines)
  api.nvim_win_set_cursor(s.win, { row, 0 })
  update_preview(s)
end

local function jump(s)
  local it = current_item(s)
  if not it then
    return
  end
  local c = it.comment
  if c.status == "archived" then
    notify("보관된 코멘트는 이동 불가, r 로 현재 커서 줄에 재부착", vim.log.levels.WARN)
    return
  end
  local origin = s.origin_win
  close(s)
  if not api.nvim_win_is_valid(origin) then
    return
  end
  api.nvim_set_current_win(origin)
  if win_buf_path(origin) ~= it.path and store.realpath(api.nvim_buf_get_name(api.nvim_win_get_buf(origin))) ~= it.path then
    vim.cmd("edit " .. vim.fn.fnameescape(it.path))
  end
  local buf = api.nvim_win_get_buf(origin)
  -- 표시 중인 extmark 현재 위치로만 이동 (열면서 보관·미표시된 코멘트는 옛 JSON 줄로 이동하지 않음)
  for _, v in ipairs(track.visible(buf)) do
    if v.comment.id == c.id then
      local line = math.max(1, math.min(v.range.start_line, api.nvim_buf_line_count(buf)))
      api.nvim_win_set_cursor(origin, { line, v.range.start_col or 0 })
      return
    end
  end
  notify("코멘트가 보관되었거나(파일 변경) 표시 중이 아니라 이동 생략, list 에서 확인", vim.log.levels.WARN)
end

local function delete(s)
  local it = current_item(s)
  if not it then
    return
  end
  local buf = tracked_buf(it.path)
  if buf then
    track.delete(buf, it.comment.id)
  else
    store.update(it.path, function(d)
      for i, c in ipairs(d.comments) do
        if c.id == it.comment.id then
          table.remove(d.comments, i)
          break
        end
      end
    end)
  end
  refresh(s)
end

local function reattach(s)
  local it = current_item(s)
  if not it then
    return
  end
  if it.comment.status ~= "archived" then
    notify("보관 항목만 재부착 가능", vim.log.levels.WARN)
    return
  end
  local origin = s.origin_win
  if not api.nvim_win_is_valid(origin) or win_buf_path(origin) ~= it.path then
    notify("재부착은 같은 파일을 연 창에서만 가능", vim.log.levels.WARN)
    return
  end
  local ob = api.nvim_win_get_buf(origin)
  track.reattach(ob, it.comment.id, api.nvim_win_get_cursor(origin)[1])
  refresh(s)
end

function M.open(opts)
  local origin = opts.origin_win or api.nvim_get_current_win()
  local s = {
    opts = { all = opts.all, path = win_buf_path(origin) },
    origin_win = origin,
    buf = api.nvim_create_buf(false, true),
    preview_buf = api.nvim_create_buf(false, true),
  }
  s.items = M.items(s.opts)

  local cols, rows = vim.o.columns, vim.o.lines
  local height = math.max(3, math.min(#s.items + 0, 12, rows - 8))
  local total = math.max(40, math.floor(cols * 0.8))
  local lw = math.floor(total * 0.5)
  local row = math.max(0, math.floor((rows - height - 4) / 2))
  local col = math.max(0, math.floor((cols - total) / 2))
  s.preview_win = api.nvim_open_win(s.preview_buf, false, {
    relative = "editor",
    row = row,
    col = col + lw + 2,
    width = total - lw - 2,
    height = height,
    style = "minimal",
    border = "rounded",
    title = " preview ",
    focusable = false,
  })
  s.win = api.nvim_open_win(s.buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = lw,
    height = height,
    style = "minimal",
    border = "rounded",
    title = opts.all and " annot (all) " or " annot ",
  })
  vim.wo[s.win].cursorline = true
  vim.wo[s.preview_win].wrap = true
  vim.bo[s.buf].filetype = "annot-list"
  vim.bo[s.buf].bufhidden = "wipe"
  vim.bo[s.preview_buf].bufhidden = "wipe"

  local function map(k, fn)
    vim.keymap.set("n", k, fn, { buffer = s.buf, nowait = true, silent = true })
  end
  map("<CR>", function()
    jump(s)
  end)
  map("d", function()
    delete(s)
  end)
  map("r", function()
    reattach(s)
  end)
  map("q", function()
    close(s)
  end)
  map("<Esc>", function()
    close(s)
  end)

  local group = api.nvim_create_augroup("annot_list_" .. s.buf, { clear = true })
  api.nvim_create_autocmd("CursorMoved", {
    group = group,
    buffer = s.buf,
    callback = function()
      update_preview(s)
    end,
  })
  -- 목록 버퍼가 사라지면 미리보기도 함께 정리
  api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = s.buf,
    callback = function()
      close(s)
    end,
  })

  refresh(s)
  return { buf = s.buf, win = s.win, preview_buf = s.preview_buf, preview_win = s.preview_win }
end

return M
