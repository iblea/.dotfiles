-- 버퍼별 extmark 위치 추적, 보관 판정, 코멘트 CRUD
local config = require("annot.config")
local context = require("annot.context")
local render = require("annot.render")
local store = require("annot.store")

local M = {}

local api = vim.api
local ns = api.nvim_create_namespace("annot_track")

-- 버퍼별 상태: { path = 실경로, data = FileData|nil, marks = { [id] = extmark_id },
--   stat = 버퍼 내용이 디스크와 일치하던 시점의 파일 stat }
local state = {}

-- 파일 stat 요약 (mtime + 크기), 파일 없으면 nil
local function stat_of(path)
  local s = vim.uv.fs_stat(path)
  return s and ("%d:%d:%d"):format(s.mtime.sec, s.mtime.nsec, s.size) or nil
end

-- 버퍼 위치를 디스크 기준으로 믿을 수 없음: 미저장 수정 또는 로드/저장 이후 디스크 변경(재로드 전)
local function untrusted(bufnr, st)
  if vim.bo[bufnr].modified then
    return true
  end
  local cur = stat_of(st.path)
  return cur == nil or cur ~= st.stat
end

local function line_text(bufnr, lnum)
  return api.nvim_buf_get_lines(bufnr, lnum - 1, lnum, false)[1]
end

local function find(data, id)
  for _, c in ipairs(data and data.comments or {}) do
    if c.id == id then
      return c
    end
  end
end

local function quote_of(bufnr, r)
  local lines
  if r.start_col == nil then
    lines = api.nvim_buf_get_lines(bufnr, r.start_line - 1, r.end_line, false)
  else
    lines = api.nvim_buf_get_text(bufnr, r.start_line - 1, r.start_col, r.end_line - 1, r.end_col, {})
  end
  return table.concat(lines, "\n")
end

-- 다음 줄 0열에서 끝나는 문자 단위 범위를 앞 줄 끝으로 정규화 (내용 없는 줄 포함 방지)
local function normalize(bufnr, r)
  if r.start_col ~= nil and r.end_col == 0 and r.end_line > r.start_line then
    r.end_line = r.end_line - 1
    r.end_col = #(line_text(bufnr, r.end_line) or "")
  end
  return r
end

-- extmark 배치: 줄 단위는 다음 줄 0열까지(줄바꿈 포함), 문자 단위는 end_col 미포함
local function place(bufnr, st, c)
  local r = c.range
  local opts = { invalidate = true }
  local col = r.start_col or 0
  if r.start_col == nil then
    opts.end_row, opts.end_col = r.end_line, 0
  else
    opts.end_row, opts.end_col = r.end_line - 1, r.end_col
  end
  if st.marks[c.id] then
    api.nvim_buf_del_extmark(bufnr, ns, st.marks[c.id])
    st.marks[c.id] = nil
  end
  -- 버퍼 범위 밖이면 미배치 (틀린 위치 표시 방지)
  local ok, id = pcall(api.nvim_buf_set_extmark, bufnr, ns, r.start_line - 1, col, opts)
  if ok then
    st.marks[c.id] = id
  end
end

-- extmark 현재 범위, 범위 전체 삭제 시 nil
local function mark_range(bufnr, c, mark_id)
  local p = api.nvim_buf_get_extmark_by_id(bufnr, ns, mark_id, { details = true })
  if not p[1] then
    return nil
  end
  local d = p[3]
  local sr, sc, er, ec = p[1], p[2], d.end_row, d.end_col
  -- invalid 또는 시작이 끝에 도달(여러 줄 삭제는 invalid 미설정) → 삭제
  if d.invalid or sr > er or (sr == er and sc >= ec) then
    return nil
  end
  if c.range.start_col == nil then
    return { start_line = sr + 1, end_line = ec == 0 and er or er + 1 }
  end
  return normalize(bufnr, { start_line = sr + 1, start_col = sc, end_line = er + 1, end_col = ec })
end

-- 쓰기 결과로 메모리 갱신, 사라지거나 보관된 코멘트의 extmark 제거
local function sync(bufnr, st, data)
  st.data = data
  local live = {}
  for _, c in ipairs(data and data.comments or {}) do
    if c.status ~= "archived" then
      live[c.id] = true
    end
  end
  for id, mark_id in pairs(st.marks) do
    if not live[id] then
      api.nvim_buf_del_extmark(bufnr, ns, mark_id)
      st.marks[id] = nil
    end
  end
end

-- 보관 대상 처리: sent 는 삭제, 그 외는 archived (삭제한 개수 반환)
local function retire(d, should)
  local kept, removed = {}, 0
  for _, c in ipairs(d.comments) do
    if should(c) and c.status == "sent" then
      removed = removed + 1
    else
      if should(c) then
        c.status = "archived"
      end
      kept[#kept + 1] = c
    end
  end
  d.comments = kept
  return removed
end

local function notify_removed(n)
  if n > 0 then
    vim.notify(("annot: 전송된 코멘트 %d개 정리"):format(n), vim.log.levels.INFO)
  end
end

-- 추적 상태 확보 (미추적 또는 파일명 변경 시 attach)
local function ensure(bufnr)
  local st = state[bufnr]
  if st and st.path ~= store.realpath(api.nvim_buf_get_name(bufnr)) then
    st = nil
  end
  if not st then
    M.attach(bufnr)
    st = state[bufnr]
  end
  if not st then
    error("annot: 추적할 수 없는 버퍼", 0)
  end
  return st
end

-- 연산 하나 저장 후 메모리 갱신
local function commit(bufnr, st, fn)
  local data = store.update(st.path, fn)
  sync(bufnr, st, data)
  return data
end

function M.path(bufnr)
  return state[bufnr] and state[bufnr].path
end

function M.detach(bufnr)
  if api.nvim_buf_is_valid(bufnr) then
    api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
    render.clear(bufnr)
  end
  state[bufnr] = nil
end

-- 로드/재로드 처리 (spec 7장)
function M.attach(bufnr)
  if not api.nvim_buf_is_loaded(bufnr) then
    return
  end
  M.detach(bufnr)
  local name = api.nvim_buf_get_name(bufnr)
  local path = vim.bo[bufnr].buftype == "" and name ~= "" and store.realpath(name) or nil
  if not path then
    return
  end
  -- 해시 계산 전 stat 기록 (사이 변경은 다음 add에서 dirty 처리)
  local st = { path = path, marks = {}, stat = stat_of(path) }
  state[bufnr] = st
  -- JSON 없으면 해시 계산 없이 추적만
  local data = store.read(path)
  if data then
    local hash = store.file_hash(path)
    -- 버퍼가 디스크와 다르면(modified) 저장된 위치 신뢰 불가
    local modified = vim.bo[bufnr].modified
    local function stale(d, c)
      return c.status ~= "archived" and (d.file_hash ~= hash or modified or c.dirty)
    end
    local need = data.file_hash ~= hash
    for _, c in ipairs(data.comments) do
      need = need or stale(data, c)
    end
    if need then
      -- 디스크 최신 JSON 기준 재판정
      local removed = 0
      data = store.update(path, function(d)
        removed = retire(d, function(c)
          return stale(d, c)
        end)
        d.file_hash = hash
      end)
      notify_removed(removed)
    end
  end
  st.data = data
  for _, c in ipairs(data and data.comments or {}) do
    if c.status ~= "archived" then
      place(bufnr, st, c)
    end
  end
  M.redraw(bufnr)
end

-- BufWritePost 처리: 위치 반영, 삭제 범위·모르는 코멘트 보관, file_hash 갱신
-- written: 실제로 쓴 파일 (<amatch>), 버퍼 파일이 아니면 무시
function M.on_write(bufnr, written)
  local st = state[bufnr]
  if not st then
    return
  end
  -- 다른 파일로 쓰기(:w other, cpo+=+ 로 modified 해제된 경우 포함): 이 파일 위치 갱신 생략
  if written and store.realpath(written) ~= store.realpath(api.nvim_buf_get_name(bufnr)) then
    return
  end
  -- :saveas 등으로 대상 파일 변경 시 새 경로로 재추적
  if st.path ~= store.realpath(api.nvim_buf_get_name(bufnr)) then
    M.attach(bufnr)
    return
  end
  -- 다른 파일로 쓰기(:w other): 버퍼가 이 파일 디스크 내용과 불일치
  if vim.bo[bufnr].modified then
    return
  end
  -- 저장 직후 버퍼 = 디스크: stat 갱신
  st.stat = stat_of(st.path)
  -- JSON 없음: 해시 계산 생략, 표시 정리
  if not vim.uv.fs_stat(store.json_path(st.path)) then
    sync(bufnr, st, nil)
    M.redraw(bufnr)
    return
  end
  local ranges = {}
  for id, mark_id in pairs(st.marks) do
    local c = find(st.data, id)
    ranges[id] = c and mark_range(bufnr, c, mark_id) or false
  end
  local hash = store.file_hash(st.path)
  local removed = 0
  commit(bufnr, st, function(d)
    local changed = d.file_hash ~= hash
    for _, c in ipairs(d.comments) do
      local r = ranges[c.id]
      if c.status ~= "archived" and r then
        c.range = r
        c.dirty = false
      end
    end
    -- 범위 삭제 또는 이 버퍼가 모르는 코멘트(내용 변경 시) 보관, sent 는 삭제
    removed = retire(d, function(c)
      local r = ranges[c.id]
      return c.status ~= "archived" and not r and (r == false or changed)
    end)
    d.file_hash = hash
  end)
  notify_removed(removed)
  M.redraw(bufnr)
end

-- 표시 중 코멘트 (시작 줄 순, range는 extmark 현재 위치)
function M.visible(bufnr)
  local st = state[bufnr]
  local res = {}
  if not st or not api.nvim_buf_is_loaded(bufnr) then
    return res
  end
  for i, c in ipairs(st.data and st.data.comments or {}) do
    local mark_id = st.marks[c.id]
    if c.status ~= "archived" and mark_id then
      local r = mark_range(bufnr, c, mark_id)
      if r then
        res[#res + 1] = { comment = c, range = r, i = i }
      end
    end
  end
  table.sort(res, function(a, b)
    if a.range.start_line ~= b.range.start_line then
      return a.range.start_line < b.range.start_line
    end
    if a.range.end_line ~= b.range.end_line then
      return a.range.end_line < b.range.end_line
    end
    return a.i < b.i
  end)
  for _, it in ipairs(res) do
    it.i = nil
  end
  return res
end

-- line 포함 코멘트 (줄 수 적은 순, 동률이면 시작 줄 늦은 순)
function M.find_at(bufnr, line)
  local res = {}
  for _, it in ipairs(M.visible(bufnr)) do
    if it.range.start_line <= line and line <= it.range.end_line then
      res[#res + 1] = it
    end
  end
  table.sort(res, function(a, b)
    local la = a.range.end_line - a.range.start_line
    local lb = b.range.end_line - b.range.start_line
    if la ~= lb then
      return la < lb
    end
    return a.range.start_line > b.range.start_line
  end)
  return res
end

function M.find_exact(bufnr, range)
  for _, it in ipairs(M.visible(bufnr)) do
    local r = it.range
    if
      r.start_line == range.start_line
      and r.end_line == range.end_line
      and r.start_col == range.start_col
      and r.end_col == range.end_col
    then
      return it
    end
  end
end

function M.add(bufnr, range, body)
  local st = ensure(bufnr)
  local now = store.now()
  local r = vim.deepcopy(range)
  local c = {
    id = store.new_id(),
    range = r,
    quote = quote_of(bufnr, r),
    context = context.get(bufnr, r),
    body = body,
    status = "pending",
    dirty = untrusted(bufnr, st),
    created_at = now,
    updated_at = now,
  }
  commit(bufnr, st, function(d)
    -- 첫 코멘트: 현재 디스크 해시 기록
    if not d.file_hash then
      d.file_hash = store.file_hash(st.path)
    end
    table.insert(d.comments, c)
  end)
  place(bufnr, st, c)
  M.redraw(bufnr)
  return c
end

function M.modify(bufnr, id, body)
  local st = ensure(bufnr)
  commit(bufnr, st, function(d)
    local c = find(d, id)
    if c then
      c.body = body
      if c.status == "sent" then
        c.status = "pending"
      end
      c.updated_at = store.now()
    end
  end)
  M.redraw(bufnr)
end

function M.delete(bufnr, id)
  local st = ensure(bufnr)
  commit(bufnr, st, function(d)
    for i, c in ipairs(d.comments) do
      if c.id == id then
        table.remove(d.comments, i)
        break
      end
    end
  end)
  M.redraw(bufnr)
end

-- 보관 코멘트를 line 한 줄 범위로 재부착
function M.reattach(bufnr, id, line)
  local st = ensure(bufnr)
  local r = { start_line = line, end_line = line }
  local quote, ctx = quote_of(bufnr, r), context.get(bufnr, r)
  local dirty = untrusted(bufnr, st)
  local target
  local data = commit(bufnr, st, function(d)
    target = find(d, id)
    if target then
      target.range = r
      target.quote = quote
      target.context = ctx
      target.status = "pending"
      target.dirty = dirty
      target.updated_at = store.now()
    end
  end)
  if data and target then
    place(bufnr, st, target)
  end
  M.redraw(bufnr)
end

function M.mark_sent(bufnr, ids, pane_id, export_path)
  local st = ensure(bufnr)
  local set = {}
  for _, id in ipairs(ids) do
    set[id] = true
  end
  local now = store.now()
  commit(bufnr, st, function(d)
    for _, c in ipairs(d.comments) do
      -- 다른 인스턴스가 보관한 코멘트는 되살리지 않음
      if set[c.id] and c.status ~= "archived" then
        c.status = "sent"
        c.sent_at = now
        c.sent_to = pane_id
        c.export_path = export_path
        c.updated_at = now
      end
    end
  end)
  M.redraw(bufnr)
end

-- 파일 코멘트 전부 삭제 (JSON 삭제 + 표시 제거)
function M.clear(bufnr)
  local st = ensure(bufnr)
  commit(bufnr, st, function(d)
    d.comments = {}
  end)
  M.redraw(bufnr)
end

function M.redraw(bufnr)
  if not api.nvim_buf_is_loaded(bufnr) then
    return
  end
  if not state[bufnr] then
    render.clear(bufnr)
    return
  end
  render.draw(bufnr, M.visible(bufnr), {
    expanded = render.expanded,
    prose = config.is_prose(vim.bo[bufnr].filetype),
  })
end

function M.redraw_all()
  for bufnr in pairs(state) do
    if api.nvim_buf_is_valid(bufnr) then
      M.redraw(bufnr)
    else
      state[bufnr] = nil
    end
  end
end

-- '< '> 마크로 범위 계산: V·블록은 줄 단위, v는 마지막 문자 끝 byte까지(미포함)
function M.range_from_visual(bufnr, vmode)
  local s = api.nvim_buf_get_mark(bufnr, "<")
  local e = api.nvim_buf_get_mark(bufnr, ">")
  if s[1] > e[1] or (s[1] == e[1] and s[2] > e[2]) then
    s, e = e, s
  end
  if vmode ~= "v" then
    return { start_line = s[1], end_line = e[1] }
  end
  local sline = line_text(bufnr, s[1]) or ""
  local eline = line_text(bufnr, e[1]) or ""
  local scol = math.min(s[2], #sline)
  local ecol = math.min(e[2], #eline)
  if ecol < #eline then
    -- 마지막 문자 시작 byte + 그 문자 byte 길이
    ecol = ecol + vim.str_utf_end(eline, ecol + 1) + 1
  end
  -- 빈 줄 하나만 선택: 줄 단위
  if s[1] == e[1] and scol >= ecol then
    return { start_line = s[1], end_line = e[1] }
  end
  return normalize(bufnr, { start_line = s[1], start_col = scol, end_line = e[1], end_col = ecol })
end

return M
