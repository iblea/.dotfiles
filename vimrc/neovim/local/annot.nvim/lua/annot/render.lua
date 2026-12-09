-- 사인, 요약, 펼침 표시 (extmark)
local config = require("annot.config")

local M = {}

M.ns = vim.api.nvim_create_namespace("annot_render")
M.expanded = false

-- 하이라이트 그룹 기본 링크 등록
function M.setup_highlights()
  local links = {
    AnnotSign = "DiagnosticInfo",
    AnnotSignSent = "Comment",
    AnnotSummary = "DiagnosticVirtualTextInfo",
    AnnotSummarySent = "Comment",
    AnnotBody = "DiagnosticVirtualTextInfo",
  }
  for name, link in pairs(links) do
    vim.api.nvim_set_hl(0, name, { link = link, default = true })
  end
end

-- 첫 비어 있지 않은 줄, 표시 폭 초과 시 잘라서 … 부착
function M.summary(body, width)
  local first = ""
  for line in (body or ""):gmatch("[^\n]+") do
    if line:match("%S") then
      first = line
      break
    end
  end
  if vim.fn.strdisplaywidth(first) <= width then
    return first
  end
  local chars = vim.fn.strchars(first)
  for n = chars - 1, 0, -1 do
    local cut = vim.fn.strcharpart(first, 0, n) .. "…"
    if vim.fn.strdisplaywidth(cut) <= width then
      return cut
    end
  end
  return "…"
end

function M.clear(bufnr)
  if vim.api.nvim_buf_is_valid(bufnr) then
    vim.api.nvim_buf_clear_namespace(bufnr, M.ns, 0, -1)
  end
end

-- 기존 표시 제거 후 전체 재그리기
function M.draw(bufnr, items, opts)
  M.clear(bufnr)
  opts = opts or {}
  local nlines = vim.api.nvim_buf_line_count(bufnr)
  local width = config.get().summary_width
  for _, it in ipairs(items) do
    local c, r = it.comment, it.range
    if c.status ~= "archived" then
      local sent = c.status == "sent"
      local sign_hl = sent and "AnnotSignSent" or "AnnotSign"
      local sum_hl = sent and "AnnotSummarySent" or "AnnotSummary"
      local srow = math.min(r.start_line, nlines) - 1
      local erow = math.min(r.end_line, nlines) - 1
      for row = srow, erow do
        vim.api.nvim_buf_set_extmark(bufnr, M.ns, row, 0, {
          sign_text = row == srow and "◆" or "│",
          sign_hl_group = sign_hl,
        })
      end
      if opts.expanded then
        local vl = {}
        for i, line in ipairs(vim.split(c.body or "", "\n", { plain = true })) do
          vl[#vl + 1] = { { (i == 1 and "┊ ▸ " or "┊   ") .. line, "AnnotBody" } }
        end
        vim.api.nvim_buf_set_extmark(bufnr, M.ns, erow, 0, { virt_lines = vl })
      else
        local text = M.summary(c.body, width)
        if opts.prose and srow > 0 then
          vim.api.nvim_buf_set_extmark(bufnr, M.ns, srow, 0, {
            virt_lines = { { { "┊ ◆ " .. text, sum_hl } } },
            virt_lines_above = true,
          })
        else
          -- 소스 파일 또는 1행 시작 산문: 줄 끝 표시
          vim.api.nvim_buf_set_extmark(bufnr, M.ns, srow, 0, {
            virt_text = { { "  ◆ " .. text, sum_hl } },
            virt_text_pos = "eol",
          })
        end
      end
    end
  end
end

return M
