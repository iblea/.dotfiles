local H = require("tests.helpers")

local T = {}

local function now()
  return "2026-12-09T00:00:00Z"
end

local function comment(id, line, status, body, quote)
  return {
    id = id,
    range = { start_line = line, end_line = line },
    quote = quote or ("quote" .. line),
    context = "",
    body = body or ("body" .. id),
    status = status,
    dirty = false,
    created_at = now(),
    updated_at = now(),
  }
end

-- 파일 생성 + 코멘트 JSON 직접 기록 (open 여부는 호출자 결정)
local function mkfile(name, comments)
  local store = require("annot.store")
  local path = H.tmpdir() .. "/" .. name
  H.write(path, "l1\nl2\nl3\nl4\nl5\nl6\n")
  local rp = store.realpath(path)
  store.update(rp, function(d)
    d.path = rp
    d.version = 1
    d.file_hash = store.file_hash(rp)
    d.comments = comments
  end)
  return path, rp
end

local function keys(k)
  vim.api.nvim_feedkeys(vim.keycode(k), "x", false)
end

local function setup_one(comments)
  H.reset()
  local path, rp = mkfile("a.txt", comments)
  local buf = H.open(path)
  vim.notify = function() end
  return { path = path, rp = rp, buf = buf, win = vim.api.nvim_get_current_win(), store = require("annot.store") }
end

T.test_items_symbols_order = function()
  local t = setup_one({
    comment("c1", 5, "archived"),
    comment("c2", 4, "sent"),
    comment("c3", 2, "pending"),
  })
  local items = require("annot.list").items({ all = false, path = t.rp })
  H.eq(#items, 3)
  H.eq(items[1].symbol, "●")
  H.eq(items[2].symbol, "○")
  H.eq(items[3].symbol, "⊘")
  H.eq(items[3].comment.id, "c1")
  H.ok(items[1].label:find("a.txt:2", 1, true), items[1].label)
  H.ok(items[1].label:find("bodyc3", 1, true), items[1].label)
end

T.test_items_all = function()
  H.reset()
  local _, rp1 = mkfile("a.txt", { comment("c1", 1, "pending") })
  local _, rp2 = mkfile("b.txt", { comment("c2", 2, "pending") })
  local items = require("annot.list").items({ all = true })
  H.eq(#items, 2)
  local seen = {}
  for _, it in ipairs(items) do
    seen[it.path] = true
  end
  H.ok(seen[rp1] and seen[rp2], "두 path 모두 필요")
end

T.test_preview = function()
  local t = setup_one({ comment("c1", 2, "pending", "내 본문", "인용 텍스트") })
  local r = require("annot.list").open({ all = false, origin_win = t.win })
  local lines = vim.api.nvim_buf_get_lines(r.preview_buf, 0, -1, false)
  local text = table.concat(lines, "\n")
  H.ok(text:find("인용 텍스트", 1, true), text)
  H.ok(text:find("내 본문", 1, true), text)
  keys("q")
  H.ok(not vim.api.nvim_win_is_valid(r.win), "목록 창 닫힘")
  H.ok(not vim.api.nvim_win_is_valid(r.preview_win), "미리보기 창 닫힘")
end

T.test_enter_jumps = function()
  local t = setup_one({ comment("c1", 4, "pending") })
  vim.api.nvim_win_set_cursor(t.win, { 1, 0 })
  local r = require("annot.list").open({ all = false, origin_win = t.win })
  keys("<CR>")
  H.eq(vim.api.nvim_win_get_cursor(t.win)[1], 4)
  H.ok(not vim.api.nvim_win_is_valid(r.win), "이동 후 닫힘")
end

T.test_enter_archived_no_jump = function()
  local t = setup_one({ comment("c1", 4, "archived") })
  vim.api.nvim_win_set_cursor(t.win, { 2, 0 })
  local r = require("annot.list").open({ all = false, origin_win = t.win })
  keys("<CR>")
  H.eq(vim.api.nvim_win_get_cursor(t.win)[1], 2)
  H.ok(vim.api.nvim_win_is_valid(r.win), "목록 유지")
  keys("q")
end

-- <CR> 로 다른 파일을 여는 사이 보관된 코멘트(디스크 변경): 옛 JSON 줄로 이동하지 않고 안내
T.test_enter_archived_during_edit_no_jump = function()
  H.reset()
  local path_a = mkfile("a.txt", { comment("c1", 4, "pending") })
  local path_cur = mkfile("cur.txt", {})
  H.open(path_cur)
  local win = vim.api.nvim_get_current_win()
  local notes = {}
  vim.notify = function(msg, level)
    notes[#notes + 1] = { msg = msg, level = level }
  end
  local r = require("annot.list").open({ all = true, origin_win = win })
  -- 목록이 열린 뒤 a.txt 가 밖에서 바뀜 (크기 변경)
  H.write(path_a, "x1\nx2\nx3\nx4\nx5\nx6\nx7\n")
  keys("<CR>")
  H.ok(not vim.api.nvim_win_is_valid(r.win), "목록 닫힘")
  H.eq(vim.fn.fnamemodify(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)), ":t"), "a.txt")
  H.eq(vim.api.nvim_win_get_cursor(win)[1], 1, "옛 줄로 이동하지 않음")
  local warned = false
  for _, n in ipairs(notes) do
    if n.level == vim.log.levels.WARN and n.msg:find("보관", 1, true) then
      warned = true
    end
  end
  H.ok(warned, vim.inspect(notes))
end

T.test_delete_key = function()
  local t = setup_one({ comment("c1", 2, "pending"), comment("c2", 4, "pending") })
  local r = require("annot.list").open({ all = false, origin_win = t.win })
  H.eq(vim.api.nvim_buf_line_count(r.buf), 2)
  keys("d")
  local d = t.store.read(t.rp)
  H.eq(#d.comments, 1)
  H.eq(d.comments[1].id, "c2")
  H.eq(vim.api.nvim_buf_line_count(r.buf), 1)
  keys("q")
end

T.test_reattach_key = function()
  local t = setup_one({ comment("c1", 2, "archived") })
  vim.api.nvim_win_set_cursor(t.win, { 6, 0 })
  require("annot.list").open({ all = false, origin_win = t.win })
  keys("r")
  local c = t.store.read(t.rp).comments[1]
  H.eq(c.status, "pending")
  H.eq(c.range.start_line, 6)
  H.eq(c.range.end_line, 6)
  if vim.bo.filetype == "annot-list" then
    keys("q")
  end
end

T.test_reattach_other_file_rejected = function()
  H.reset()
  local _, rp_other = mkfile("other.txt", { comment("c1", 2, "archived") })
  local path = mkfile("cur.txt", { comment("c2", 1, "pending") })
  H.open(path)
  local win = vim.api.nvim_get_current_win()
  vim.notify = function() end
  local store = require("annot.store")
  local r = require("annot.list").open({ all = true, origin_win = win })
  -- 보관 항목(other.txt)으로 이동
  local target
  for i, line in ipairs(vim.api.nvim_buf_get_lines(r.buf, 0, -1, false)) do
    if line:find("⊘", 1, true) then
      target = i
    end
  end
  H.ok(target, "보관 항목 존재")
  vim.api.nvim_win_set_cursor(r.win, { target, 0 })
  keys("r")
  H.eq(store.read(rp_other).comments[1].status, "archived")
  if vim.api.nvim_win_is_valid(r.win) then
    keys("q")
  end
end

return T
