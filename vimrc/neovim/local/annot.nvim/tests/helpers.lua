-- 테스트 공용 헬퍼
local H = {}

-- 임시 디렉토리 생성
function H.tmpdir()
  local d = vim.fn.tempname()
  vim.fn.mkdir(d, "p")
  return d
end

function H.write(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

function H.read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

-- 버퍼 정리, annot 모듈 언로드, 격리 설정으로 재설정
function H.reset(opts)
  vim.cmd("silent! %bwipeout!")
  for name in pairs(package.loaded) do
    if name == "annot" or name:match("^annot%.") then
      package.loaded[name] = nil
    end
  end
  local cfg = vim.tbl_extend("force", {
    state_dir = H.tmpdir(),
    tmux_cmd = { "tmux", "-L", "annot-test-guard-" .. vim.fn.getpid() },
  }, opts or {})
  -- TODO(Task 7): require("annot").setup(cfg)
  return require("annot.config").setup(cfg)
end

function H.open(path)
  vim.cmd("silent edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

function H.eq(a, b, msg)
  if not vim.deep_equal(a, b) then
    error(("%s\n expected: %s\n actual:   %s"):format(msg or "eq 실패", vim.inspect(b), vim.inspect(a)), 2)
  end
end

function H.ok(cond, msg)
  if not cond then
    error(msg or "ok 실패", 2)
  end
end

return H
