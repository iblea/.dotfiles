-- 코멘트 위치 설명: markdown 헤딩 또는 treesitter 정의 이름
local M = {}

local KEYWORDS = { "function", "method", "class", "struct", "interface", "enum", "namespace", "impl", "constructor" }
local SUFFIXES = { "_declaration", "_definition", "_specifier", "_item" }

-- markdown: 가장 가까운 상위 헤딩 (코드 펜스 내부 제외)
local function markdown_heading(bufnr, line)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, line, false)
  -- 위에서 아래로 펜스 상태 계산
  local fenced, heading = false, nil
  for _, l in ipairs(lines) do
    if l:match("^```") or l:match("^~~~") then
      fenced = not fenced
    elseif not fenced and l:match("^#+%s") and #l:match("^#+") <= 6 then
      heading = l
    end
  end
  return heading or ""
end

-- 정의 노드 판정
local function is_definition(t)
  local kw, sfx = false, false
  for _, k in ipairs(KEYWORDS) do
    if t:find(k, 1, true) then
      kw = true
      break
    end
  end
  for _, s in ipairs(SUFFIXES) do
    if t:sub(-#s) == s then
      sfx = true
      break
    end
  end
  return kw and sfx
end

-- 정의 노드 이름 추출
local function node_name(node, bufnr)
  local function text(n)
    return vim.treesitter.get_node_text(n, bufnr)
  end
  local name = node:field("name")[1]
  if name then
    return text(name)
  end
  -- declarator 필드 추적
  local cur = node:field("declarator")[1]
  while cur do
    if cur:type():find("identifier", 1, true) then
      return text(cur)
    end
    cur = cur:field("declarator")[1]
  end
  return (text(node):match("[^\n]*"):sub(1, 40))
end

---@param bufnr integer
---@param range annot.Range
---@return string
function M.get(bufnr, range)
  if vim.bo[bufnr].filetype == "markdown" then
    return markdown_heading(bufnr, range.start_line)
  end
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, nil, { error = false })
  if not ok or not parser then
    return ""
  end
  pcall(function()
    parser:parse()
  end)
  local row = range.start_line - 1
  local col = range.start_col
  if not col then
    local l = vim.api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
    col = (l:find("%S") or 1) - 1
  end
  local okn, node = pcall(vim.treesitter.get_node, { bufnr = bufnr, pos = { row, col } })
  if not okn then
    return ""
  end
  while node do
    if is_definition(node:type()) then
      return node_name(node, bufnr)
    end
    node = node:parent()
  end
  return ""
end

return M
