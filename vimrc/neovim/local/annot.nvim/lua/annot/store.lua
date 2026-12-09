-- 코멘트 JSON 저장소: 읽기, 연산 적용, 원자적 쓰기

---@class annot.Range
---@field start_line integer   -- 1-based
---@field start_col integer|nil -- 0-based byte, nil이면 줄 단위
---@field end_line integer     -- 1-based, 포함
---@field end_col integer|nil   -- 0-based byte, 미포함(exclusive), nil이면 줄 단위
---@class annot.Comment  -- spec 6.2 필드 그대로
---@field id string, range annot.Range, quote string, context string, body string
---@field status "pending"|"sent"|"archived", dirty boolean
---@field created_at string, updated_at string, sent_at string|nil, sent_to string|nil, export_path string|nil
---@class annot.FileData { version: 1, path: string, file_hash: string|nil, comments: annot.Comment[] }

local config = require("annot.config")

local M = {}

local uv = vim.uv

function M.realpath(path)
  return uv.fs_realpath(path)
end

function M.json_path(realpath)
  return config.get().state_dir .. "/" .. vim.fn.sha256(realpath) .. ".json"
end

-- 디스크 바이트 전체 읽기
local function read_bytes(path)
  local fd = uv.fs_open(path, "r", 438)
  if not fd then
    return nil
  end
  local stat = uv.fs_fstat(fd)
  local data = stat and uv.fs_read(fd, stat.size, 0) or nil
  uv.fs_close(fd)
  return data
end

-- 디스크 바이트 해시 (NUL 포함 시 sha256() E976 회피 위해 모든 파일을 base64 후 해시)
function M.file_hash(realpath)
  local data = read_bytes(realpath)
  if not data then
    return nil
  end
  return vim.fn.sha256(vim.base64.encode(data))
end

-- JSON 없음: nil, 디코드 불가: nil, "corrupt"
function M.read(realpath)
  local raw = read_bytes(M.json_path(realpath))
  if not raw or raw == "" then
    return nil
  end
  local ok, data = pcall(vim.json.decode, raw)
  if not ok or type(data) ~= "table" then
    return nil, "corrupt"
  end
  data.comments = data.comments or {}
  return data
end

-- 디스크 최신 JSON 재로드 후 fn 적용, 임시 파일 쓰기 + rename
function M.update(realpath, fn)
  local data, err = M.read(realpath)
  local jp = M.json_path(realpath)
  if err == "corrupt" then
    -- 손상 JSON은 덮어쓰기·삭제 전 별도 이름으로 보관 (보관 실패 시 중단)
    local bak = jp .. ".corrupt-" .. os.date("%Y%m%d-%H%M%S")
    local rok, rerr = uv.fs_rename(jp, bak)
    if not rok then
      error("annot.store: 손상 JSON 보관 실패: " .. tostring(rerr), 0)
    end
    vim.notify("annot: 코멘트 JSON 손상, " .. bak .. " 로 보관 후 빈 상태로 진행", vim.log.levels.WARN)
  end
  data = data or { version = 1, path = realpath, comments = {} }
  fn(data)
  if #data.comments == 0 then
    uv.fs_unlink(jp)
    return nil
  end
  vim.fn.mkdir(config.get().state_dir, "p")
  local tmp = jp .. "." .. vim.fn.getpid() .. ".tmp"
  local encoded = vim.json.encode(data)
  -- 쓰기 실패 시 tmp 삭제 후 에러 (기존 JSON 보존)
  local function fail(msg)
    uv.fs_unlink(tmp)
    error("annot.store: " .. msg, 0)
  end
  local fd, oerr = uv.fs_open(tmp, "w", 420)
  if not fd then
    fail("tmp 열기 실패: " .. tostring(oerr))
  end
  local written, werr = uv.fs_write(fd, encoded, 0)
  local cok, cerr = uv.fs_close(fd)
  if not written or written ~= #encoded then
    fail("쓰기 실패: " .. tostring(werr or ("짧은 쓰기 " .. tostring(written))))
  end
  if not cok then
    fail("close 실패: " .. tostring(cerr))
  end
  local rok, rerr = uv.fs_rename(tmp, jp)
  if not rok then
    fail("rename 실패: " .. tostring(rerr))
  end
  return data
end

function M.list_all()
  local res = {}
  local files = vim.fn.glob(config.get().state_dir .. "/*.json", false, true)
  for _, jp in ipairs(files) do
    local raw = read_bytes(jp)
    local ok, data = pcall(vim.json.decode, raw or "")
    if ok and type(data) == "table" and data.path then
      data.comments = data.comments or {}
      res[#res + 1] = data
    end
  end
  return res
end

function M.new_id()
  return ("%x%x%x"):format(os.time(), uv.hrtime() % 0xffffff, math.random(0, 0xffffff))
end

function M.now()
  return os.date("!%Y-%m-%dT%H:%M:%SZ")
end

return M
