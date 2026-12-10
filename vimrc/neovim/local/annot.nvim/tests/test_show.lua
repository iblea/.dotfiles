local H = require("tests.helpers")

local T = {}

local function setup(name, text, cfg)
  H.reset(cfg)
  local path = H.tmpdir() .. "/" .. name
  H.write(path, text)
  local buf = H.open(path)
  local t = { buf = buf, path = path, notes = {}, track = require("annot.track") }
  vim.notify = function(msg, level)
    t.notes[#t.notes + 1] = { msg = msg, level = level }
  end
  return t
end

local MD = "# 제목\nl2\nl3\nl4\nl5\n"

local function floats()
  local n = 0
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(w).relative ~= "" then
      n = n + 1
    end
  end
  return n
end

local function float_win()
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(w).relative ~= "" then
      return w
    end
  end
end

local function float_lines()
  return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(float_win()), 0, -1, false)
end

local function has(lines, s)
  for _, l in ipairs(lines) do
    if l == s then
      return true
    end
  end
  return false
end

T.test_show_none = function()
  local t = setup("a.md", MD)
  vim.cmd("2")
  vim.cmd("Annot show")
  H.eq(floats(), 0)
  H.eq(t.notes[#t.notes].msg, "annot: 코멘트 없음")
  -- 보관 코멘트는 표시 안 함
  t.track.add(t.buf, { start_line = 2, end_line = 2 }, "old")
  local store = require("annot.store")
  store.update(t.track.path(t.buf), function(d)
    d.comments[1].status = "archived"
  end)
  t.track.attach(t.buf)
  vim.cmd("Annot show")
  H.eq(floats(), 0)
end

T.test_show_single = function()
  local t = setup("a.md", MD)
  t.track.add(t.buf, { start_line = 2, end_line = 3 }, "본문1\n본문2")
  vim.cmd("2")
  vim.cmd("Annot show")
  H.eq(floats(), 1)
  H.eq(vim.bo[vim.api.nvim_win_get_buf(float_win())].filetype, "markdown")
  local ls = float_lines()
  H.ok(has(ls, "● 미전송 · L2-3 · § 제목"), vim.inspect(ls))
  H.ok(has(ls, "> l2") and has(ls, "> l3"), vim.inspect(ls))
  H.ok(has(ls, "본문1") and has(ls, "본문2"), vim.inspect(ls))
end

T.test_show_source_fence = function()
  local t = setup("a.lua", "local a = 1\nlocal b = 2\n")
  t.track.add(t.buf, { start_line = 1, end_line = 1 }, "x")
  vim.cmd("1")
  vim.cmd("Annot show")
  local ls = float_lines()
  H.ok(has(ls, "```lua") and has(ls, "local a = 1") and has(ls, "```"), vim.inspect(ls))
end

T.test_show_multiple = function()
  local t = setup("a.md", MD)
  t.track.add(t.buf, { start_line = 2, end_line = 4 }, "넓음")
  t.track.add(t.buf, { start_line = 3, end_line = 3 }, "좁음")
  vim.cmd("3")
  vim.cmd("Annot show")
  local ls = float_lines()
  local text = table.concat(ls, "\n")
  -- markdown 스타일링이 --- 를 가로선(─)으로 치환
  H.ok(has(ls, "---") or text:find("───", 1, true), text)
  local narrow = text:find("L3", 1, true)
  local wide = text:find("L2-4", 1, true)
  H.ok(narrow and wide and narrow < wide, text)
end

T.test_show_sent_header = function()
  local t = setup("a.md", MD)
  local id = t.track.add(t.buf, { start_line = 2, end_line = 2 }, "b").id
  t.track.mark_sent(t.buf, { id }, "%17", "/tmp/x.md")
  vim.cmd("2")
  vim.cmd("Annot show")
  local joined = table.concat(float_lines(), "\n")
  H.ok(joined:match("○ 전송됨 → %%17 · %d%d%-%d%d %d%d:%d%d"), joined)
end

T.test_show_again_focuses = function()
  local t = setup("a.md", MD)
  t.track.add(t.buf, { start_line = 2, end_line = 2 }, "b")
  local src = vim.api.nvim_get_current_win()
  vim.cmd("2")
  vim.cmd("Annot show")
  local fw = float_win()
  vim.api.nvim_set_current_win(src)
  vim.cmd("Annot show")
  H.eq(vim.api.nvim_get_current_win(), fw)
end

T.test_show_closes_on_move = function()
  local t = setup("a.md", MD)
  t.track.add(t.buf, { start_line = 2, end_line = 2 }, "b")
  vim.cmd("2")
  require("annot.actions").show({ focus = false })
  H.eq(floats(), 1)
  vim.cmd("4")
  vim.api.nvim_exec_autocmds("CursorMoved", {})
  -- 닫기는 vim.schedule 경유
  vim.wait(500, function()
    return floats() == 0
  end)
  H.eq(floats(), 0)
end

T.test_show_on_hold = function()
  local t = setup("a.md", MD, { show_on_hold = true })
  t.track.add(t.buf, { start_line = 2, end_line = 2 }, "b")
  local src = vim.api.nvim_get_current_win()
  vim.cmd("4")
  vim.cmd("doautocmd CursorHold")
  H.eq(floats(), 0)
  H.eq(#t.notes, 0)
  vim.cmd("2")
  vim.cmd("doautocmd CursorHold")
  H.eq(floats(), 1)
  H.eq(vim.api.nvim_get_current_win(), src)
  -- 이미 열려 있으면 중복 표시 없음
  vim.cmd("doautocmd CursorHold")
  H.eq(floats(), 1)

  local t2 = setup("b.md", MD)
  t2.track.add(t2.buf, { start_line = 2, end_line = 2 }, "b")
  vim.cmd("2")
  vim.cmd("doautocmd CursorHold")
  H.eq(floats(), 0)
end

-- 자식 nvim에서 TZ를 지정해 local_time 실행
local function local_time_in(tz, utc)
  local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
  local script = vim.fn.tempname() .. ".lua"
  H.write(
    script,
    ('package.path = %q .. "/lua/?.lua;" .. %q .. "/lua/?/init.lua;" .. package.path\n'):format(root, root)
      .. ('io.write(require("annot.actions").local_time(%q) or "nil")\n'):format(utc)
  )
  local r = vim.system({ "nvim", "--clean", "--headless", "-l", script }, { env = { TZ = tz }, text = true }):wait()
  return r.stdout
end

T.test_local_time_dst = function()
  H.eq(local_time_in("America/New_York", "2026-07-01T12:00:00Z"), "07-01 08:00")
  H.eq(local_time_in("America/New_York", "2026-03-08T06:30:00Z"), "03-08 01:30")
  H.eq(local_time_in("America/New_York", "2026-12-01T12:00:00Z"), "12-01 07:00")
  H.eq(local_time_in("Asia/Seoul", "2026-07-01T12:00:00Z"), "07-01 21:00")
  H.eq(local_time_in("UTC", "2026-07-01T12:00:00Z"), "07-01 12:00")
end

T.test_show_sent_no_time = function()
  local t = setup("a.md", MD)
  local id = t.track.add(t.buf, { start_line = 2, end_line = 2 }, "b").id
  t.track.mark_sent(t.buf, { id }, "%17", "/tmp/x.md")
  require("annot.store").update(t.track.path(t.buf), function(d)
    d.comments[1].sent_at = nil
  end)
  t.track.attach(t.buf)
  vim.cmd("2")
  vim.cmd("Annot show")
  H.ok(has(float_lines(), "○ 전송됨 → %17 · L2 · § 제목"), vim.inspect(float_lines()))
end

return T
