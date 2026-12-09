-- :Annot 하위 명령 동작 조립 (add / del / rm / toggle)
local render = require("annot.render")
local store = require("annot.store")
local track = require("annot.track")

local M = {}

local api = vim.api

function M.notify(msg, level)
  vim.notify("annot: " .. msg, level or vim.log.levels.INFO)
end

-- 사용자 확인 (테스트에서 교체)
function M.confirm(msg)
  return vim.fn.confirm(msg, "&Yes\n&No", 2) == 1
end

-- 실제 파일 버퍼 판정: 거부 시 false + 사유
function M.is_real_file(bufnr)
  local name = api.nvim_buf_get_name(bufnr)
  if vim.bo[bufnr].buftype ~= "" or name == "" or name:match("^%a[%w+.-]*://") then
    return false, "실제 파일이 아닌 버퍼는 지원하지 않음"
  end
  if not vim.uv.fs_stat(name) then
    return false, "디스크에 파일이 없음, 먼저 저장 필요"
  end
  return true
end

-- 현재 버퍼가 추적 가능한 실제 파일인지 확인 (아니면 경고 후 nil)
local function current_file()
  local bufnr = api.nvim_get_current_buf()
  local ok, why = M.is_real_file(bufnr)
  if not ok then
    M.notify(why, vim.log.levels.WARN)
    return nil
  end
  if not track.path(bufnr) then
    track.attach(bufnr)
  end
  return bufnr
end

local function is_blank(text)
  return not text:match("%S")
end

-- 코멘트 범위 요약 (list 항목 표시)
local function range_label(r)
  if r.start_line == r.end_line then
    return "L" .. r.start_line
  end
  return ("L%d-%d"):format(r.start_line, r.end_line)
end

-- 추가 또는 수정 대상 범위 결정
local function target_range(bufnr, opts)
  if opts and opts.range == 2 then
    local s = api.nvim_buf_get_mark(bufnr, "<")[1]
    local e = api.nvim_buf_get_mark(bufnr, ">")[1]
    -- 마크가 명령 범위와 일치할 때만 비주얼 선택으로 취급
    if s == opts.line1 and e == opts.line2 then
      return track.range_from_visual(bufnr, vim.fn.visualmode())
    end
    return { start_line = opts.line1, end_line = opts.line2 }
  end
  local line = api.nvim_win_get_cursor(0)[1]
  return { start_line = line, end_line = line }
end

function M.add(opts)
  local bufnr = api.nvim_get_current_buf()
  -- 외부 변경 반영 (autoread 재로드 또는 경고) 후 범위 계산
  pcall(vim.cmd, "checktime " .. bufnr)
  if not current_file() then
    return
  end
  local range = target_range(bufnr, opts)
  local existing
  if opts and opts.range == 2 then
    existing = track.find_exact(bufnr, range)
  else
    existing = track.find_at(bufnr, range.start_line)[1]
  end
  local id = existing and existing.comment.id
  require("annot.input").open({
    title = ("annot %s"):format(range_label(existing and existing.range or range)),
    initial = existing and existing.comment.body or "",
    on_save = function(text)
      if not api.nvim_buf_is_valid(bufnr) then
        return
      end
      if is_blank(text) then
        -- 공백 본문 저장 = 삭제 (신규는 무시)
        if id then
          track.delete(bufnr, id)
        end
      elseif id then
        track.modify(bufnr, id, text)
      else
        track.add(bufnr, range, text)
      end
    end,
  })
end

function M.del()
  local bufnr = current_file()
  if not bufnr then
    return
  end
  local items = track.find_at(bufnr, api.nvim_win_get_cursor(0)[1])
  if #items == 0 then
    M.notify("커서 줄에 코멘트 없음")
    return
  end
  if #items == 1 then
    track.delete(bufnr, items[1].comment.id)
    return
  end
  vim.ui.select(items, {
    prompt = "삭제할 코멘트 선택",
    format_item = function(it)
      return ("%s  %s"):format(range_label(it.range), render.summary(it.comment.body, 40))
    end,
  }, function(choice)
    if choice and api.nvim_buf_is_valid(bufnr) then
      track.delete(bufnr, choice.comment.id)
    end
  end)
end

function M.rm()
  local bufnr = current_file()
  if not bufnr then
    return
  end
  local data = store.read(track.path(bufnr))
  local total = data and #data.comments or 0
  if total == 0 then
    M.notify("이 파일에 코멘트 없음")
    return
  end
  local archived = 0
  for _, c in ipairs(data.comments) do
    if c.status == "archived" then
      archived = archived + 1
    end
  end
  if M.confirm(("이 파일 코멘트 %d개(보관 %d개 포함)를 모두 지울까?"):format(total, archived)) then
    track.clear(bufnr)
  end
end

function M.toggle()
  render.expanded = not render.expanded
  track.redraw_all()
end

return M
