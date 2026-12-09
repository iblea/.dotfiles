-- tmux 대상 해석, 전송 직전 검증, 전송 (모든 호출은 쉘 없이 인자 배열)
local config = require("annot.config")

local M = {}

M.last_pane = nil
-- last_pane 전송 시점의 pane_current_command (프로그램 교체 감지용)
M.last_cmd = nil

local FMT = table.concat({
  "#{pane_id}", "#{session_id}", "#{session_name}", "#{window_id}", "#{window_index}",
  "#{pane_index}", "#{pane_current_command}", "#{pane_current_path}", "#{pane_in_mode}",
  "#{pane_dead}", "#{pane_input_off}",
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

-- 대상 정보 조회 (출력 형식이 맞지 않으면 nil)
function M.describe(target)
  local out, code = M.run({ "display-message", "-p", "-t", target, FMT })
  if code ~= 0 then
    return nil
  end
  local f = vim.split(out:gsub("\n$", ""), "\t", { plain = true })
  if #f ~= 11 or f[1]:sub(1, 1) ~= "%" then
    return nil
  end
  return {
    id = f[1],
    session_id = f[2],
    session = f[3],
    window_id = f[4],
    window_index = tonumber(f[5]),
    pane_index = tonumber(f[6]),
    wp = f[5] .. "." .. f[6],
    label = f[3] .. ":" .. f[5] .. "." .. f[6],
    cmd = f[7],
    cwd = f[8],
    in_mode = f[9] ~= "0",
    dead = f[10] == "1",
    input_off = f[11] == "1",
  }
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
    target = "=" .. input -- 세션 이름 정확 일치 (접두/패턴 일치 차단)
  else
    local me = self_pane and self_pane ~= "" and M.describe(self_pane)
    if not me then
      return nil, "nvim pane 조회 실패"
    end
    local p = input:match("^%.(%d+)$")
    local w, p2 = input:match("^(%d+)%.(%d+)$")
    local w_only = input:match("^(%d+)$")
    if p then
      want_p, target = tonumber(p), me.window_id .. "." .. p
    elseif w then
      want_w, want_p, target = tonumber(w), tonumber(p2), me.session_id .. ":" .. w .. "." .. p2
    else
      want_w, target = tonumber(w_only), me.session_id .. ":" .. w_only
    end
  end
  local info = M.describe(target)
  if not info then
    return nil, "pane 없음: " .. input
  end
  if want_s and info.session ~= want_s and info.session_id ~= want_s then
    return nil, "세션 불일치 (tmux가 다른 세션을 반환): " .. input
  end
  if (want_w and info.window_index ~= want_w) or (want_p and info.pane_index ~= want_p) then
    return nil, "대상 불일치 (tmux가 다른 pane을 반환): " .. input
  end
  return info.id
end

-- 전송 직전 검증 (false, 이유)
function M.validate(pane_id)
  local info = M.describe(pane_id)
  if not info or info.id ~= pane_id then
    return false, "pane이 없음: " .. tostring(pane_id)
  end
  if pane_id == vim.env.TMUX_PANE then
    return false, "nvim 자기 자신 pane"
  end
  if info.dead then
    return false, "프로그램이 종료된 pane"
  end
  if info.input_off then
    return false, "입력이 꺼진 pane"
  end
  if info.in_mode then
    return false, "copy-mode 상태 pane"
  end
  local cmd = info.cmd:gsub("^%-", "")
  if vim.tbl_contains(config.get().shells, cmd) then
    return false, "쉘이 실행 중인 pane (" .. cmd .. ")"
  end
  return true
end

-- 문장 붙여넣기 후 Enter
function M.send(pane_id, text)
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
  out, code = M.run({ "send-keys", "-t", pane_id, "Enter" })
  if code ~= 0 then
    return false, "send-keys 실패: " .. vim.trim(out)
  end
  return true
end

return M
