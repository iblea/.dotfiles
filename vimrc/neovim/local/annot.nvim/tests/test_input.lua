local H = require("tests.helpers")

-- 입력창 열기, on_save 호출 기록
local function open(initial)
  H.reset()
  local input = require("annot.input")
  local t = { saved = {} }
  local r = input.open({
    title = "t",
    initial = initial or "",
    on_save = function(text)
      table.insert(t.saved, text)
    end,
  })
  t.buf, t.win = r.buf, r.win
  return t
end

return {
  test_initial_text = function()
    local t = open("a\nb")
    H.eq(vim.api.nvim_buf_get_lines(t.buf, 0, -1, false), { "a", "b" })
    H.eq(vim.api.nvim_get_current_win(), t.win)
    H.eq(vim.bo[t.buf].filetype, "markdown")
    H.eq(vim.bo[t.buf].buftype, "acwrite")
  end,

  test_write_saves = function()
    local t = open("")
    vim.api.nvim_buf_set_lines(t.buf, 0, -1, false, { "x", "y" })
    vim.cmd("write")
    H.eq(t.saved, { "x\ny" })
    vim.wait(200, function()
      return not vim.api.nvim_win_is_valid(t.win)
    end)
    H.ok(not vim.api.nvim_win_is_valid(t.win), "win 닫힘")
  end,

  test_wq_saves_once = function()
    local t = open("")
    vim.api.nvim_buf_set_lines(t.buf, 0, -1, false, { "x" })
    H.ok(pcall(vim.cmd, "wq"), "wq 오류 없음")
    H.eq(t.saved, { "x" })
    H.ok(not vim.api.nvim_win_is_valid(t.win), "win 닫힘")
  end,

  test_q_cancels = function()
    local t = open("a")
    vim.api.nvim_feedkeys("q", "x", false)
    H.eq(#t.saved, 0)
    H.ok(not vim.api.nvim_win_is_valid(t.win), "win 닫힘")
  end,

  test_quit_no_error = function()
    local t = open("a")
    vim.api.nvim_buf_set_lines(t.buf, 0, -1, false, { "changed" })
    H.ok(pcall(vim.cmd, "quit"), "quit 오류 없음")
    H.eq(#t.saved, 0)
    H.ok(not vim.api.nvim_win_is_valid(t.win), "win 닫힘")
  end,

  test_ctrl_s_normal = function()
    H.reset()
    local orig = vim.api.nvim_get_current_win()
    local t = open("a")
    vim.api.nvim_buf_set_lines(t.buf, 0, -1, false, { "n1", "n2" })
    vim.api.nvim_feedkeys(vim.keycode("<C-s>"), "x", false)
    H.eq(t.saved, { "n1\nn2" })
    H.ok(not vim.api.nvim_win_is_valid(t.win), "win 닫힘")
    H.eq(vim.api.nvim_get_mode().mode, "n")
    H.eq(vim.api.nvim_get_current_win(), orig)
  end,

  test_ctrl_s_insert = function()
    local t = open("a")
    local orig = vim.fn.win_getid(vim.fn.winnr("#"))
    local obuf = vim.api.nvim_win_get_buf(orig)
    vim.api.nvim_feedkeys(vim.keycode("i<C-s>x"), "x", false)
    H.eq(t.saved, { "a" })
    H.ok(not vim.api.nvim_win_is_valid(t.win), "win 닫힘")
    H.eq(vim.api.nvim_get_mode().mode, "n")
    H.eq(vim.api.nvim_get_current_win(), orig)
    H.eq(vim.api.nvim_buf_get_lines(obuf, 0, -1, false), { "" }, "원래 버퍼에 입력 유출 없음")
  end,

  -- on_save 에러: 창·본문 유지(modified), 에러 알림, :q 로 조용히 버려지지 않음
  test_save_error_keeps_text = function()
    H.reset()
    local notes = {}
    vim.notify = function(msg, level)
      notes[#notes + 1] = { msg = msg, level = level }
    end
    local calls = 0
    local r = require("annot.input").open({
      title = "t",
      initial = "",
      on_save = function()
        calls = calls + 1
        error("annot.store: 쓰기 실패", 0)
      end,
    })
    vim.api.nvim_buf_set_lines(r.buf, 0, -1, false, { "소중한 본문" })
    local ok, err = pcall(vim.cmd, "write")
    H.ok(ok, "에러 전파 없음: " .. tostring(err))
    vim.wait(100)
    H.ok(vim.api.nvim_win_is_valid(r.win), "창 유지")
    H.eq(vim.api.nvim_buf_get_lines(r.buf, 0, -1, false), { "소중한 본문" })
    H.ok(vim.bo[r.buf].modified, "modified 유지")
    H.eq(notes[1] and notes[1].level, vim.log.levels.ERROR)
    H.ok(vim.startswith(notes[1].msg, "annot: ") and notes[1].msg:find("쓰기 실패", 1, true), notes[1].msg)
    -- :q 는 E37 로 거부 (본문 보존)
    H.eq(pcall(vim.cmd, "quit"), false)
    H.ok(vim.api.nvim_win_is_valid(r.win), ":q 후 창 유지")
    -- <C-s> 도 같은 처리
    vim.api.nvim_feedkeys(vim.keycode("<C-s>"), "x", false)
    H.eq(calls, 2)
    H.ok(vim.api.nvim_win_is_valid(r.win), "<C-s> 후 창 유지")
    H.ok(vim.bo[r.buf].modified, "modified 유지")
    -- 명시적 취소 q 는 닫음
    vim.api.nvim_feedkeys("q", "x", false)
    H.ok(not vim.api.nvim_win_is_valid(r.win), "q 로 닫힘")
  end,
}
