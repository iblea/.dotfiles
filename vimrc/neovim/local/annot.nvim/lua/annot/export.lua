-- export 마크다운 생성 및 파일 쓰기
local config = require("annot.config")

local M = {}

-- 인용 줄 목록 (제한 초과 시 앞 N줄 + 생략 표시 + 뒤 N줄)
local function quote_lines(quote)
  local cfg = config.get()
  local lines = vim.split(quote, "\n", { plain = true })
  local max, keep = cfg.quote_max_lines, cfg.quote_keep_lines
  if #lines <= max then
    return lines
  end
  local out = {}
  for i = 1, keep do
    out[#out + 1] = lines[i]
  end
  out[#out + 1] = ("…(%d줄 생략)…"):format(#lines - keep * 2)
  for i = #lines - keep + 1, #lines do
    out[#out + 1] = lines[i]
  end
  return out
end

-- 인용 안 최장 백틱 연속 + 1 (최소 3)
local function fence_for(lines)
  local n = 2
  for _, l in ipairs(lines) do
    for run in l:gmatch("`+") do
      n = math.max(n, #run)
    end
  end
  return string.rep("`", n + 1)
end

local function label(range)
  if range.start_line == range.end_line then
    return "L" .. range.start_line
  end
  return ("L%d-%d"):format(range.start_line, range.end_line)
end

-- 헤딩 context의 # 제거 후 § 접두
local function context_text(ctx)
  if ctx:sub(1, 1) == "#" then
    return "§ " .. ctx:gsub("^#+%s*", "")
  end
  return ctx
end

-- 인용 블록 줄 목록 (markdown은 > 인용, 그 외는 filetype 펜스 코드블록)
function M.quote_block(quote, filetype)
  local ql = quote_lines(quote)
  local out = {}
  if filetype == "markdown" then
    for _, l in ipairs(ql) do
      out[#out + 1] = "> " .. l
    end
  else
    local fence = fence_for(ql)
    out[#out + 1] = fence .. filetype
    vim.list_extend(out, ql)
    out[#out + 1] = fence
  end
  return out
end

M.label = label
M.context_text = context_text

function M.build(src, now)
  local comments = vim.deepcopy(src.comments)
  table.sort(comments, function(a, b)
    return a.range.start_line < b.range.start_line
  end)
  local out = {
    "# Review comments",
    "- File: " .. src.path,
    "- Sent: " .. os.date("%Y-%m-%d %H:%M:%S", now),
  }
  for i, cm in ipairs(comments) do
    local head = ("## %d. %s"):format(i, label(cm.range))
    if cm.context and cm.context ~= "" then
      head = head .. " · " .. context_text(cm.context)
    end
    out[#out + 1] = ""
    out[#out + 1] = head
    vim.list_extend(out, M.quote_block(cm.quote, src.filetype))
    out[#out + 1] = ""
    out[#out + 1] = cm.body
  end
  return table.concat(out, "\n") .. "\n"
end

-- state_dir/out 아래 기록 (기존 파일 덮어쓰기 금지, -2/-3 접미)
function M.write(content, source_path, now)
  local dir = config.get().state_dir .. "/out"
  vim.fn.mkdir(dir, "p")
  local name = vim.fn.fnamemodify(source_path, ":t"):gsub("[%s%%%c]", "_")
  local base = ("%s/%s-%s"):format(dir, name, os.date("%Y%m%d-%H%M%S", now))
  local path = base .. ".md"
  local n = 1
  while vim.uv.fs_stat(path) do
    n = n + 1
    path = ("%s-%d.md"):format(base, n)
  end
  local f = assert(io.open(path, "wb"))
  f:write(content)
  f:close()
  return path
end

return M
