-- tmux 대상 해석, 전송 직전 검증, 전송 (모든 호출은 쉘 없이 인자 배열)
local config = require("annot.config")

local M = {}

M.last_pane = nil
-- last_pane 전송 시점의 에이전트 이름 키 (프로그램 교체 감지용)
M.last_agent = nil

-- pane 번호는 tmux pane_index가 아닌 고정 번호(@pane_slot, ~/.dotfiles/tmux/pane-slot.sh) 사용
local FMT = table.concat({
  "#{pane_id}", "#{session_id}", "#{session_name}", "#{window_id}", "#{window_index}",
  "#{@pane_slot}", "#{pane_current_command}", "#{pane_current_path}", "#{pane_in_mode}",
  "#{pane_dead}", "#{pane_input_off}", "#{pane_tty}", "#{pane_mode}",
}, "\t")

-- $TMUX, $TMUX_PANE 둘 다 필요
function M.available()
  return (vim.env.TMUX or "") ~= "" and (vim.env.TMUX_PANE or "") ~= ""
end

-- tmux 실행 (stdout, 종료 코드)
function M.run(args, stdin)
  local cmd = vim.list_extend(vim.deepcopy(config.get().tmux_cmd), args)
  local ok, res = pcall(function()
    return vim.system(cmd, { stdin = stdin, text = true }):wait()
  end)
  if not ok then
    return tostring(res), -1
  end
  return res.stdout or "", res.code
end

-- FMT 출력 한 줄 해석 (형식이 맞지 않으면 nil)
local function parse(line)
  local f = vim.split(line, "\t", { plain = true })
  if #f ~= 13 or f[1]:sub(1, 1) ~= "%" then
    return nil
  end
  return {
    id = f[1],
    session_id = f[2],
    session = f[3],
    window_id = f[4],
    window_index = tonumber(f[5]),
    slot = tonumber(f[6]),
    wp = f[5] .. "." .. f[6],
    label = f[3] .. ":" .. f[5] .. "." .. f[6],
    cmd = f[7],
    cwd = f[8],
    in_mode = f[9] ~= "0",
    dead = f[10] == "1",
    input_off = f[11] == "1",
    tty = f[12],
    mode = f[13],
  }
end

-- 대상 정보 조회 (출력 형식이 맞지 않으면 nil)
function M.describe(target)
  local out, code = M.run({ "display-message", "-p", "-t", target, FMT })
  if code ~= 0 then
    return nil
  end
  return parse((out:gsub("\n$", "")))
end

-- window 안에서 고정 번호가 slot인 pane 정보 (없거나 번호 중복이면 nil)
local function find_slot(window, slot)
  local out, code = M.run({ "list-panes", "-t", window, "-F", FMT })
  if code ~= 0 then
    return nil
  end
  local found = {}
  for line in out:gmatch("[^\n]+") do
    local info = parse(line)
    if info and info.slot == slot then
      found[#found + 1] = info
    end
  end
  return #found == 1 and found[1] or nil
end

-- 입력을 pane id 로 확정 (pane id 또는 nil, 에러)
function M.resolve(input)
  input = vim.trim(input or "")
  if input == "" then
    return nil, "대상이 비어 있음"
  end
  if input:match("^%%%d+$") then
    local info = M.describe(input)
    if not info or info.id ~= input then
      return nil, "pane 없음: " .. input
    end
    return info.id
  end
  local self_pane = vim.env.TMUX_PANE
  local want_w, want_p, target, want_s
  local valid = input:match("^%.%d+$") or input:match("^%d+%.%d+$") or input:match("^%d+$")
    or input:match("^[^:]+:%d+%.%d+$")
  if not valid then
    return nil, "해석할 수 없는 대상: " .. input
  end
  local s_name, s_w, s_p = input:match("^([^:]+):(%d+)%.(%d+)$")
  if s_w then
    want_w, want_p = tonumber(s_w), tonumber(s_p)
    want_s = s_name
    target = "=" .. s_name .. ":" .. s_w -- 세션 이름 정확 일치 (접두/패턴 일치 차단)
  else
    local me = self_pane and self_pane ~= "" and M.describe(self_pane)
    if not me then
      return nil, "nvim pane 조회 실패"
    end
    local p = input:match("^%.(%d+)$")
    local w, p2 = input:match("^(%d+)%.(%d+)$")
    local w_only = input:match("^(%d+)$")
    if p then
      want_p, target = tonumber(p), me.window_id
    elseif w then
      want_w, want_p, target = tonumber(w), tonumber(p2), me.session_id .. ":" .. w
    else
      want_w, target = tonumber(w_only), me.session_id .. ":" .. w_only
    end
  end
  -- 번호가 있으면 해당 고정 번호 pane, 없으면(W) window의 활성 pane
  local info
  if want_p then
    info = find_slot(target, want_p)
  else
    info = M.describe(target)
  end
  if not info then
    return nil, "pane 없음: " .. input
  end
  if want_s and info.session ~= want_s and info.session_id ~= want_s then
    return nil, "세션 불일치 (tmux가 다른 세션을 반환): " .. input
  end
  if want_w and info.window_index ~= want_w then
    return nil, "대상 불일치 (tmux가 다른 pane을 반환): " .. input
  end
  return info.id
end

-- pane의 포그라운드 프로세스 그룹 이름 목록 (tty 불명 또는 ps 실패 시 nil)
function M.foreground(pane_id)
  local info = M.describe(pane_id)
  local tty = info and info.tty or ""
  if not tty:match("^/dev/.") then
    return nil
  end
  local ok, res = pcall(function()
    return vim.system({ "ps", "-t", (tty:gsub("^/dev/", "")), "-o", "pgid=,tpgid=,comm=" }, { text = true }):wait()
  end)
  if not ok or res.code ~= 0 then
    return nil
  end
  local names = {}
  for line in (res.stdout or ""):gmatch("[^\n]+") do
    local pgid, tpgid, comm = line:match("^%s*(%d+)%s+(%-?%d+)%s+(.-)%s*$")
    if pgid and pgid == tpgid and comm ~= "" then
      names[#names + 1] = vim.fs.basename(comm):gsub("^%-", "")
    end
  end
  return names
end

-- 포그라운드 이름 중 허용 목록과 일치하는 에이전트 이름 (정렬, 쉼표 결합), 없으면 nil
function M.agent_key(pane_id, names)
  names = names or M.foreground(pane_id)
  local found, seen = {}, {}
  for _, n in ipairs(names or {}) do
    if not seen[n] and vim.tbl_contains(config.get().agents, n) then
      seen[n] = true
      found[#found + 1] = n
    end
  end
  if #found == 0 then
    return nil
  end
  table.sort(found)
  return table.concat(found, ",")
end

-- 해제 가능한 모드 (그 외 모드는 항상 거부)
local CANCELABLE = { ["copy-mode"] = true, ["view-mode"] = true }

-- 전송 직전 검증 (false, 이유)
-- opts.allow_mode: copy-mode/view-mode 를 통과 (해제는 send 에서 수행)
function M.validate(pane_id, opts)
  local info = M.describe(pane_id)
  if not info or info.id ~= pane_id then
    return false, "pane이 없음: " .. tostring(pane_id)
  end
  local self_pane = vim.env.TMUX_PANE
  if (self_pane or "") == "" then
    return false, "$TMUX_PANE 없음"
  end
  if pane_id == self_pane then
    return false, "nvim 자기 자신 pane"
  end
  if info.dead then
    return false, "프로그램이 종료된 pane"
  end
  if info.input_off then
    return false, "입력이 꺼진 pane"
  end
  if info.in_mode and not (opts and opts.allow_mode and CANCELABLE[info.mode]) then
    return false, "copy-mode 상태 pane"
  end
  local names = M.foreground(pane_id)
  if not names then
    return false, "포그라운드 프로세스 조회 실패"
  end
  for _, n in ipairs(names) do
    if vim.tbl_contains(config.get().blockers, n) then
      return false, "대화형 프로그램 실행 중 (" .. n .. ")"
    end
  end
  if not M.agent_key(pane_id, names) then
    return false, "에이전트 프로세스 없음 (" .. table.concat(names, ", ") .. ")"
  end
  return true
end

-- 문장 붙여넣기 후 Enter (성공 시 true, nil, 해제한 모드 이름 또는 nil)
function M.send(pane_id, text)
  local cancelled
  if config.get().cancel_copy_mode then
    local info = M.describe(pane_id)
    if not info then
      return false, "pane 조회 실패: " .. pane_id
    end
    if info.in_mode then
      if not CANCELABLE[info.mode] then
        return false, "해제할 수 없는 모드: " .. info.mode
      end
      -- 다른 검증 통과 후에만 도달 (pane 모드 해제 후 재확인)
      local cout, ccode = M.run({ "send-keys", "-t", pane_id, "-X", "cancel" })
      if ccode ~= 0 then
        return false, "모드 해제 실패: " .. vim.trim(cout)
      end
      local after = M.describe(pane_id)
      if not after or after.in_mode then
        return false, "모드 해제 확인 실패"
      end
      cancelled = info.mode
    end
  end
  local buf = "annot-" .. vim.fn.getpid()
  local out, code = M.run({ "load-buffer", "-b", buf, "-" }, text)
  if code ~= 0 then
    return false, "load-buffer 실패: " .. vim.trim(out)
  end
  out, code = M.run({ "paste-buffer", "-p", "-d", "-b", buf, "-t", pane_id })
  if code ~= 0 then
    return false, "paste-buffer 실패: " .. vim.trim(out)
  end
  vim.uv.sleep(config.get().enter_delay_ms)
  -- Enter 직전 재검증 (지연 중 프로그램 교체 대비, 실패 시 Enter 미전송)
  local ok, why = M.validate(pane_id)
  if not ok then
    return false, "Enter 직전 검증 실패: " .. tostring(why)
  end
  out, code = M.run({ "send-keys", "-t", pane_id, "Enter" })
  if code ~= 0 then
    return false, "send-keys 실패: " .. vim.trim(out)
  end
  return true, nil, cancelled
end

return M
