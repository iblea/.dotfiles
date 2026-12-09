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

  test_ctrl_s_mapped = function()
    local t = open("a")
    vim.api.nvim_buf_call(t.buf, function()
      H.ok(vim.fn.maparg("<C-s>", "n") ~= "", "n 매핑")
      H.ok(vim.fn.maparg("<C-s>", "i") ~= "", "i 매핑")
    end)
  end,
}
