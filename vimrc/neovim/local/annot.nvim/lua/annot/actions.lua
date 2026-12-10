-- :Annot 하위 명령 동작 조립 (add / del / send / rm / toggle)
local config = require("annot.config")
local export = require("annot.export")
local render = require("annot.render")
local store = require("annot.store")
local tmux = require("annot.tmux")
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

-- 단어 입력 확인 (정확히 word 입력 시만 true, 빈 입력/Esc/<C-c>는 false)
function M.confirm_word(msg, word)
  local ok, answer = pcall(vim.fn.input, msg)
  return ok and vim.trim(answer or "") == word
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
  -- 입력 중 버퍼 변경(편집·재로드) 감지용
  local tick = vim.b[bufnr].changedtick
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
      elseif vim.b[bufnr].changedtick ~= tick then
        -- 범위가 바뀌기 전 내용 기준: 추가 거부, 본문은 무명 레지스터에 보관
        vim.fn.setreg('"', text)
        M.notify('입력 중 버퍼가 바뀌어 추가 취소, 본문은 " 레지스터에 보관', vim.log.levels.WARN)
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

-- 전송 후보 (pending만, range는 현재 extmark 위치)
local function pending_items(bufnr)
  local list = {}
  for _, it in ipairs(track.visible(bufnr)) do
    if it.comment.status == "pending" then
      local c = vim.deepcopy(it.comment)
      c.range = it.range
      list[#list + 1] = c
    end
  end
  return list
end

-- 대상 입력 (인자 우선, 없으면 입력창) 후 callback(input) 호출
local function ask_target(target, cb)
  if target and target ~= "" then
    return cb(target)
  end
  local opts = { prompt = "annot send (W | W.P | .P | %id, 빈 입력 = .1): " }
  local last = tmux.last_pane
  local info = last and tmux.describe(last)
  if info and info.id == last then
    -- 다른 세션 pane은 세션 포함 형식 (W.P는 nvim 세션 기준 해석)
    local me = tmux.describe(vim.env.TMUX_PANE)
    opts.default = (me and me.session_id == info.session_id) and info.wp or info.label
  end
  vim.ui.input(opts, cb)
end

-- 현재 파일의 pending 코멘트를 export 후 tmux pane에 전송 (spec 5.3)
function M.send(target)
  if not tmux.available() then
    M.notify("tmux 안에서만 전송 가능 ($TMUX, $TMUX_PANE 필요)", vim.log.levels.ERROR)
    return
  end
  -- 외부 변경 반영 (autoread 재로드 또는 경고) 후 수집
  pcall(vim.cmd, "checktime " .. api.nvim_get_current_buf())
  local bufnr = current_file()
  if not bufnr then
    return
  end
  if #pending_items(bufnr) == 0 then
    M.notify("보낼 pending 코멘트 없음")
    return
  end
  if vim.bo[bufnr].modified then
    if not M.confirm("저장하고 보낼까?") then
      M.notify("취소")
      return
    end
    -- 쓰기 에러 또는 조용한 중단(읽은 뒤 디스크 변경 경고에 n 등) 시 modified 유지
    local wok, werr = pcall(vim.cmd, "write")
    if vim.bo[bufnr].modified then
      local why = wok and "" or (": " .. (tostring(werr):match("E%d+:.*") or tostring(werr)))
      M.notify("저장 실패, 전송 취소" .. why, vim.log.levels.ERROR)
      return
    end
  end
  ask_target(target, function(input)
    if not input then
      M.notify("취소")
      return
    end
    -- 빈 입력은 .1 처리
    if vim.trim(input) == "" then
      input = ".1"
    end
    local pane_id, err = tmux.resolve(input)
    if not pane_id then
      M.notify(err, vim.log.levels.ERROR)
      return
    end
    local info = tmux.describe(pane_id)
    if not info then
      M.notify("pane 조회 실패: " .. pane_id, vim.log.levels.ERROR)
      return
    end
    -- 새 pane 또는 직전 전송 이후 실행 프로그램이 바뀐 pane은 확인
    if pane_id ~= tmux.last_pane or tmux.agent_key(pane_id) ~= tmux.last_agent then
      local msg = ("-> %s (%s, agent=%s, cwd=%s) 로 보내려면 send 입력: "):format(pane_id, info.label, tmux.agent_key(pane_id) or "-", info.cwd)
      if not M.confirm_word(msg, "send") then
        M.notify("취소")
        return
      end
    end
    local ok, why = tmux.validate(pane_id, { allow_mode = config.get().cancel_copy_mode })
    if not ok then
      M.notify("전송 거부: " .. why, vim.log.levels.ERROR)
      return
    end
    -- 저장 후 상태 기준 재수집
    local comments = pending_items(bufnr)
    if #comments == 0 then
      M.notify("보낼 pending 코멘트 없음")
      return
    end
    local src = track.path(bufnr)
    -- 줄 번호 디스크 기준 보장: 미저장 변경 또는 재로드 전 디스크 변경이면 중단
    local hash = store.file_hash(src)
    if vim.bo[bufnr].modified or not hash or hash ~= (store.read(src) or {}).file_hash then
      M.notify("버퍼가 디스크 내용과 다름, 전송 취소 (저장 또는 재로드 후 다시 전송)", vim.log.levels.ERROR)
      return
    end
    local now = os.time()
    local content = export.build({
      path = src,
      filetype = vim.bo[bufnr].filetype,
      comments = comments,
    }, now)
    local export_path = export.write(content, src, now)
    -- 함수형 치환 (경로의 % 문자 보호)
    local text = config.get().send_template:gsub("{path}", function()
      return export_path
    end)
    local sent, send_err, cancelled = tmux.send(pane_id, text)
    if not sent then
      M.notify("전송 실패: " .. send_err, vim.log.levels.ERROR)
      return
    end
    local ids = {}
    for _, c in ipairs(comments) do
      ids[#ids + 1] = c.id
    end
    track.mark_sent(bufnr, ids, pane_id, export_path)
    tmux.last_pane = pane_id
    tmux.last_agent = tmux.agent_key(pane_id)
    if cancelled then
      M.notify(cancelled .. " 해제 후 전송")
    end
    M.notify(("%s (%s) <- %s"):format(pane_id, info.label, export_path))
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

-- 코멘트 목록 float (all이면 전체 파일)
function M.list(all)
  local origin = api.nvim_get_current_win()
  local path
  if not all then
    local bufnr = api.nvim_get_current_buf()
    local ok, why = M.is_real_file(bufnr)
    if not ok then
      M.notify(why, vim.log.levels.WARN)
      return
    end
    path = track.path(bufnr) or store.realpath(api.nvim_buf_get_name(bufnr))
  end
  local list = require("annot.list")
  if #list.items({ all = all, path = path }) == 0 then
    M.notify("코멘트 없음")
    return
  end
  list.open({ all = all, origin_win = origin })
end

-- UTC `YYYY-MM-DDTHH:MM:SSZ` -> 로컬 `MM-DD HH:MM` (형식 불일치 시 nil)
function M.local_time(utc_str)
  local y, mo, d, h, mi, se = (utc_str or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)Z$")
  if not y then
    return nil
  end
  -- 필드를 로컬로 해석한 epoch에서 UTC 필드와의 차이만큼 보정 (DST는 해당 시각 기준)
  local t = os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = se })
  local ut = os.date("!*t", t)
  ut.isdst = os.date("*t", t).isdst
  return os.date("%m-%d %H:%M", t + os.difftime(t, os.time(ut)))
end

-- 팝업 헤더 (상태 기호, 범위, 전송 정보, context)
local function show_header(it)
  local c = it.comment
  local head
  if c.status == "sent" then
    head = "○ 전송됨 → " .. (c.sent_to or "?")
    local when = M.local_time(c.sent_at)
    if when then
      head = head .. " · " .. when
    end
  else
    head = "● 미전송"
  end
  head = head .. " · " .. export.label(it.range)
  if c.context and c.context ~= "" then
    head = head .. " · " .. export.context_text(c.context)
  end
  return head
end

-- 커서 줄 코멘트 전문 팝업 (gitsigns blame_line 방식, 재호출 시 float 포커스)
function M.show(opts)
  local focus = not (opts and opts.focus == false)
  local bufnr = api.nvim_get_current_buf()
  local ok, why = M.is_real_file(bufnr)
  if not ok then
    M.notify(why, vim.log.levels.WARN)
    return
  end
  if not track.path(bufnr) then
    track.attach(bufnr)
  end
  local items = track.find_at(bufnr, api.nvim_win_get_cursor(0)[1])
  if #items == 0 then
    M.notify("코멘트 없음")
    return
  end
  local ft = vim.bo[bufnr].filetype
  local lines = {}
  for i, it in ipairs(items) do
    if i > 1 then
      lines[#lines + 1] = "---"
    end
    lines[#lines + 1] = show_header(it)
    vim.list_extend(lines, export.quote_block(it.comment.quote, ft))
    lines[#lines + 1] = ""
    vim.list_extend(lines, vim.split(it.comment.body, "\n", { plain = true }))
  end
  vim.lsp.util.open_floating_preview(lines, "markdown", {
    focus_id = "annot_show",
    border = "rounded",
    title = " annot ",
    max_width = math.min(80, vim.o.columns - 4),
    focus = focus,
  })
end

-- CursorHold 자동 표시 (코멘트 없음·열린 팝업 있음이면 무시)
function M.show_on_hold()
  local bufnr = api.nvim_get_current_buf()
  if not M.is_real_file(bufnr) then
    return
  end
  if not track.path(bufnr) or #track.find_at(bufnr, api.nvim_win_get_cursor(0)[1]) == 0 then
    return
  end
  -- vim.lsp.util이 float 창에 기록하는 focus_id 변수로 열린 팝업 판정
  for _, win in ipairs(api.nvim_list_wins()) do
    if vim.w[win].annot_show then
      return
    end
  end
  M.show({ focus = false })
end

function M.toggle()
  render.expanded = not render.expanded
  track.redraw_all()
end

return M
