-- 기본값, 병합, 산문 판정
local M = {}

M.defaults = {
  state_dir = vim.fn.stdpath("state") .. "/annot",
  tmux_cmd = { "tmux" },
  shells = { "sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "nu" },
  prose_filetypes = { "markdown", "text", "rst", "org", "tex", "asciidoc", "" },
  summary_width = 40,
  quote_max_lines = 10,
  quote_keep_lines = 5,
  enter_delay_ms = 150,
  send_template = "다음 파일의 리뷰 코멘트를 읽고 반영해: {path}",
}

local current = vim.deepcopy(M.defaults)

-- 사용자 옵션을 기본값 위에 병합 (리스트는 통째로 교체)
function M.setup(opts)
  current = vim.tbl_extend("force", vim.deepcopy(M.defaults), opts or {})
  return current
end

function M.get()
  return current
end

function M.is_prose(ft)
  return vim.tbl_contains(current.prose_filetypes, ft or "")
end

return M
