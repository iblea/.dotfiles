-- 기본값, 병합, 산문 판정
local M = {}

M.defaults = {
  state_dir = vim.fn.stdpath("state") .. "/annot",
  tmux_cmd = { "tmux" },
  agents = { "claude", "codex" },
  -- 포그라운드 그룹에 있으면 전송 거부 (에디터, 페이저, 원격 접속, 권한 상승)
  blockers = { "vi", "vim", "nvim", "view", "nano", "emacs", "less", "more", "man", "ssh", "mosh", "mosh-client", "telnet", "sudo", "su", "doas" },
  prose_filetypes = { "markdown", "text", "rst", "org", "tex", "asciidoc", "" },
  summary_width = 40,
  quote_max_lines = 10,
  quote_keep_lines = 5,
  -- CursorHold 시 커서 줄 코멘트 팝업 자동 표시
  show_on_hold = false,
  enter_delay_ms = 150,
  -- 전송 대상이 copy-mode/view-mode 이면 해제 후 전송 (false 면 거부)
  cancel_copy_mode = true,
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
