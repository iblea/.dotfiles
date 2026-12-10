local H = require("tests.helpers")

-- 스크래치 버퍼 생성 (10줄)
local function buf()
  H.reset()
  local b = vim.api.nvim_create_buf(false, true)
  local lines = {}
  for i = 1, 10 do
    lines[i] = "line " .. i
  end
  vim.api.nvim_buf_set_lines(b, 0, -1, false, lines)
  return b
end

local function item(s, e, body, status)
  return {
    comment = { id = "c1", body = body or "요약", status = status or "pending" },
    range = { start_line = s, end_line = e },
  }
end

local function marks(b)
  local render = require("annot.render")
  return vim.api.nvim_buf_get_extmarks(b, render.ns, 0, -1, { details = true })
end

local function trim(s)
  return vim.trim(s or "")
end

-- virt_lines 첫 청크 텍스트 추출
local function vtext(vl)
  local out = {}
  for i, l in ipairs(vl) do
    out[i] = l[1][1]
  end
  return out
end

return {
  test_summary = function()
    local render = require("annot.render")
    H.reset()
    H.eq(render.summary("첫 줄\n둘째", 40), "첫 줄")
    H.eq(render.summary("\n\n본문", 40), "본문")
    local s = render.summary(string.rep("가", 30), 40)
    H.ok(vim.fn.strdisplaywidth(s) <= 40, "폭 초과")
    H.ok(vim.endswith(s, "…"), "… 누락")
  end,
  test_prose_collapsed = function()
    local b = buf()
    local render = require("annot.render")
    render.draw(b, { item(3, 5) }, { expanded = false, prose = true })
    local signs, above = {}, nil
    for _, m in ipairs(marks(b)) do
      if m[4].sign_text then
        signs[m[2]] = trim(m[4].sign_text)
      end
      if m[4].virt_lines_above then
        above = m
      end
    end
    H.eq(signs, { [2] = "◆", [3] = "│", [4] = "│" })
    H.ok(above, "virt_lines_above 없음")
    H.eq(above[2], 2)
    H.eq(vtext(above[4].virt_lines), { "┊ ◆ 요약" })
  end,
  test_source_collapsed = function()
    local b = buf()
    local render = require("annot.render")
    render.draw(b, { item(3, 5) }, { expanded = false, prose = false })
    local found
    for _, m in ipairs(marks(b)) do
      if m[4].virt_text then
        found = m
      end
    end
    H.ok(found, "virt_text 없음")
    H.eq(found[2], 2)
    H.eq(found[4].virt_text_pos, "eol")
    H.eq(found[4].virt_text[1][1], "  ◆ 요약")
  end,
  test_expanded = function()
    local b = buf()
    local render = require("annot.render")
    render.draw(b, { item(3, 5, "l1\nl2") }, { expanded = true, prose = true })
    local vl
    for _, m in ipairs(marks(b)) do
      H.ok(not m[4].virt_text, "요약 extmark 존재")
      H.ok(not m[4].virt_lines_above, "요약 extmark 존재")
      if m[4].virt_lines then
        vl = m
      end
    end
    H.ok(vl, "virt_lines 없음")
    H.eq(vl[2], 4)
    H.eq(vtext(vl[4].virt_lines), { "┊ ▸ l1", "┊   l2" })
  end,
  test_sent_highlight = function()
    local b = buf()
    local render = require("annot.render")
    render.draw(b, { item(3, 3, "x", "sent") }, { expanded = false, prose = true })
    local sign, sum
    for _, m in ipairs(marks(b)) do
      if m[4].sign_text then
        sign = m[4].sign_hl_group
      end
      if m[4].virt_lines then
        sum = m[4].virt_lines[1][1][2]
      end
    end
    H.eq(sign, "AnnotSignSent")
    H.eq(sum, "AnnotSummarySent")
  end,
  test_archived_ignored = function()
    local b = buf()
    local render = require("annot.render")
    render.draw(b, { item(3, 5, "x", "archived") }, { expanded = false, prose = true })
    H.eq(#marks(b), 0)
  end,
  test_prose_first_line_fallback = function()
    local b = buf()
    local render = require("annot.render")
    render.draw(b, { item(1, 1) }, { expanded = false, prose = true })
    local found
    for _, m in ipairs(marks(b)) do
      H.ok(not m[4].virt_lines_above, "virt_lines_above 사용됨")
      if m[4].virt_text then
        found = m
      end
    end
    H.ok(found, "eol 요약 없음")
    H.eq(found[4].virt_text_pos, "eol")
    H.eq(found[4].virt_text[1][1], "  ◆ 요약")
  end,
  test_clear = function()
    local b = buf()
    local render = require("annot.render")
    render.draw(b, { item(3, 5) }, { expanded = false, prose = true })
    H.ok(#marks(b) > 0)
    render.clear(b)
    H.eq(#marks(b), 0)
  end,
}
