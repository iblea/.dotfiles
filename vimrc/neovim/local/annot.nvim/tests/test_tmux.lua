local H = require("tests.helpers")

local has_tmux = vim.fn.executable("tmux") == 1

-- 격리 서버 + 반드시 정리
local function with_server(fn)
  if not has_tmux then
    return
  end
  H.reset()
  local srv = H.tmux_server()
  local ok, err = pcall(fn, srv, require("annot.tmux"))
  srv.kill()
  if not ok then
    error(err, 0)
  end
end

local T = {}

T.test_resolve_forms = function()
  with_server(function(s, tmux)
    local a = tmux.describe(s.agent)
    local sh = tmux.describe(s.shell)
    H.ok(a and sh, "describe 실패")
    H.eq(tmux.resolve(s.agent), s.agent)
    H.eq(tmux.resolve("." .. a.slot), s.agent)
    H.eq(tmux.resolve(a.window_index .. "." .. a.slot), s.agent)
    H.eq(tmux.resolve(a.session .. ":" .. a.window_index .. "." .. a.slot), s.agent)
    H.eq(tmux.resolve(tostring(sh.window_index)), s.shell)
  end)
end

T.test_resolve_missing_target = function()
  with_server(function(s, tmux)
    local a = tmux.describe(s.agent)
    for _, input in ipairs({ a.window_index .. ".9", "99", ".9", "%9999", "abc" }) do
      local id, err = tmux.resolve(input)
      H.eq(id, nil, input)
      H.ok(type(err) == "string" and err ~= "", "에러 문자열 없음: " .. input)
    end
  end)
end

T.test_resolve_exact_session = function()
  with_server(function(s, tmux)
    local a = tmux.describe(s.agent)
    local me = tmux.describe(s.self)
    local wp = me.window_index .. "." .. me.slot -- 추가 세션 "10" 에도 존재하는 번호
    -- 추가 세션 "10" 이 있는 상태에서 접두 일치/패턴으로 다른 세션이 잡히면 안 됨
    local other = "1"
    for _, input in ipairs({ other .. ":" .. wp, other .. "*:" .. wp, "1*:" .. wp }) do
      local id, err = tmux.resolve(input)
      H.eq(id, nil, input)
      H.ok(type(err) == "string" and err ~= "", "에러 문자열 없음: " .. input)
    end
    H.eq(tmux.resolve(a.session .. ":" .. wp), s.self)
    H.eq(tmux.resolve(a.session_id .. ":" .. wp), s.self)
  end)
end

-- 세션 활성 window가 nvim window가 아니어도 .P / W.P 는 nvim pane($TMUX_PANE) 기준 해석
T.test_resolve_anchored_to_self = function()
  with_server(function(s, tmux)
    local a = tmux.describe(s.agent)
    local me = tmux.describe(s.self)
    local sh = tmux.describe(s.shell)
    local _, code = tmux.run({ "select-window", "-t", sh.window_id })
    H.eq(code, 0)
    local active = vim.trim((tmux.run({ "display-message", "-p", "-t", me.session_id, "#{window_id}" })))
    H.eq(active, sh.window_id, "활성 window가 쉘 window로 전환")
    H.eq(tmux.resolve("." .. a.slot), s.agent)
    H.eq(tmux.resolve("." .. me.slot), s.self)
    H.eq(tmux.resolve(a.window_index .. "." .. a.slot), s.agent)
    H.eq(tmux.resolve(me.window_index .. "." .. me.slot), s.self)
    -- tmux가 클라이언트 pane을 모르는 경우 (TMUX_PANE 없는 tmux_cmd): 기본 세션은 최근 세션 "10"
    local cfg = require("annot.config").get()
    cfg.tmux_cmd = vim.list_extend({ "env", "-u", "TMUX_PANE" }, vim.deepcopy(s.cmd))
    local twin = vim.trim((tmux.run({ "split-window", "-d", "-t", "=10:" .. a.window_index, "-P", "-F", "#{pane_id}", "sleep 600" })))
    H.eq(tmux.describe(twin).wp, a.wp, "세션 10에 같은 W.P pane 필요")
    H.eq(vim.trim((tmux.run({ "display-message", "-p", "#{session_name}" }))), "10", "기본 세션이 nvim 세션이 아님")
    H.eq(tmux.resolve(a.wp), s.agent)
    H.eq(tmux.resolve("." .. a.slot), s.agent)
  end)
end

-- 번호는 tmux pane_index가 아닌 고정 번호(@pane_slot)로 해석 (renumber로 둘이 어긋난 상태)
T.test_resolve_uses_slot = function()
  with_server(function(s, tmux)
    s.slot("renumber " .. s.agent .. " 0")
    local raw = vim.trim((tmux.run({ "display-message", "-p", "-t", s.agent, "#{pane_index} #{@pane_slot}" })))
    H.eq(raw, "1 0", "pane_index와 고정 번호가 어긋난 상태 필요")
    local a = tmux.describe(s.agent)
    local w = a.window_index
    H.eq(tmux.resolve(".0"), s.agent)
    H.eq(tmux.resolve(".1"), s.self)
    H.eq(tmux.resolve(w .. ".0"), s.agent)
    H.eq(tmux.resolve(w .. ".1"), s.self)
    H.eq(tmux.resolve(a.session .. ":" .. w .. ".0"), s.agent)
    H.eq(tmux.resolve(a.session_id .. ":" .. w .. ".1"), s.self)
    -- 표시와 입력 기본값도 고정 번호
    H.eq(a.wp, w .. ".0")
    H.eq(a.label, a.session .. ":" .. w .. ".0")
  end)
end

-- 고정 번호가 중복되거나 없는 pane은 추측 없이 거부
T.test_resolve_ambiguous_or_missing_slot = function()
  with_server(function(s, tmux)
    tmux.run({ "set-option", "-p", "-t", s.agent, "@pane_slot", "0" })
    local id, err = tmux.resolve(".0")
    H.eq(id, nil, "중복 번호")
    H.ok(type(err) == "string" and err ~= "", "에러 문자열 없음")
    tmux.run({ "set-option", "-p", "-u", "-t", s.agent, "@pane_slot" })
    H.eq(tmux.resolve(".0"), s.self)
    H.eq((tmux.resolve(".1")), nil, "번호 없는 pane을 pane_index로 해석하면 안 됨")
  end)
end

T.test_validate = function()
  with_server(function(s, tmux)
    local ok = tmux.validate(s.agent)
    H.eq(ok, true)
    local ok2, why2 = tmux.validate(s.self)
    H.eq(ok2, false)
    H.ok(why2 and why2:find("자기 자신"), tostring(why2))
    local ok3, why3 = tmux.validate(s.shell)
    H.eq(ok3, false)
    H.ok(why3 and why3:find("에이전트"), tostring(why3))
    local ok4 = tmux.validate("%9999")
    H.eq(ok4, false)
    tmux.run({ "copy-mode", "-t", s.agent })
    local ok5, why5 = tmux.validate(s.agent)
    H.eq(ok5, false)
    H.ok(why5 and why5:find("copy"), tostring(why5))
    -- allow_mode: copy-mode 통과, 그 외 모드는 거부
    H.eq(tmux.validate(s.agent, { allow_mode = true }), true)
    tmux.run({ "send-keys", "-t", s.agent, "-X", "cancel" })
    tmux.run({ "clock-mode", "-t", s.agent })
    local ok6, why6 = tmux.validate(s.agent, { allow_mode = true })
    H.eq(ok6, false)
    H.ok(why6 and why6:find("copy"), tostring(why6))
    tmux.run({ "send-keys", "-t", s.agent, "-X", "cancel" })
  end)
end

-- 종료된(dead) pane, 입력이 꺼진 pane 거부
T.test_validate_dead_and_input_off = function()
  with_server(function(s, tmux)
    -- 격리 서버 전역: 명령 종료 후에도 pane 유지
    tmux.run({ "set-option", "-g", "remain-on-exit", "on" })
    local dead = vim.trim((tmux.run({ "split-window", "-d", "-t", s.self, "-P", "-F", "#{pane_id}", "true" })))
    local is_dead = vim.wait(3000, function()
      return vim.trim((tmux.run({ "display-message", "-p", "-t", dead, "#{pane_dead}" }))) == "1"
    end, 50)
    H.ok(is_dead, "dead pane 대기: " .. dead)
    local ok1, why1 = tmux.validate(dead)
    H.eq(ok1, false)
    H.ok(why1 and why1:find("종료"), tostring(why1))
    tmux.run({ "select-pane", "-d", "-t", s.agent })
    local ok2, why2 = tmux.validate(s.agent)
    H.eq(ok2, false)
    H.ok(why2 and why2:find("입력"), tostring(why2))
    tmux.run({ "select-pane", "-e", "-t", s.agent })
    H.eq(tmux.validate(s.agent), true)
  end)
end

-- 새 pane 생성 후 프로그램 이름 대기
local function spawn(tmux, s, shell_cmd, match)
  local id = vim.trim((tmux.run({ "split-window", "-d", "-t", s.self, "-P", "-F", "#{pane_id}", shell_cmd })))
  vim.wait(3000, function()
    local i = tmux.describe(id)
    return i and i.cmd:match(match) ~= nil
  end, 50)
  return id
end

local function has(list, pat)
  for _, n in ipairs(list or {}) do
    if n:match(pat) then
      return true
    end
  end
  return false
end

-- 포그라운드 그룹 대기 (ps 반영 지연)
local function fg_has(tmux, id, pat)
  return vim.wait(3000, function()
    return has(tmux.foreground(id), pat)
  end, 50)
end

T.test_validate_allowlist_direct = function()
  with_server(function(s, tmux)
    H.ok(fg_has(tmux, s.agent, "cat$"), vim.inspect(tmux.foreground(s.agent)))
    H.eq(tmux.validate(s.agent), true)
  end)
end

-- 사용자 launcher 재현: 포그라운드 그룹 리더는 쉘, 그룹 안에 cat
T.test_validate_allowlist_wrapper = function()
  with_server(function(s, tmux)
    local w = spawn(tmux, s, "sh -c 'cat > " .. s.out .. ".w; :'", "sh$")
    H.ok(tmux.describe(w).cmd:match("sh$"), "pane_current_command가 쉘이어야 함: " .. tmux.describe(w).cmd)
    H.ok(fg_has(tmux, w, "cat$"), vim.inspect(tmux.foreground(w)))
    H.eq(tmux.validate(w), true)
  end)
end

T.test_validate_rejects_shell_only = function()
  with_server(function(s, tmux)
    local ok, why = tmux.validate(s.shell)
    H.eq(ok, false)
    H.ok(why:find("에이전트 프로세스 없음", 1, true) and why:find("sh", 1, true), tostring(why))
  end)
end

T.test_validate_rejects_non_agent_program = function()
  with_server(function(s, tmux)
    local p = spawn(tmux, s, "sleep 600", "sleep$")
    H.ok(fg_has(tmux, p, "^sleep$"), vim.inspect(tmux.foreground(p)))
    local ok, why = tmux.validate(p)
    H.eq(ok, false)
    H.ok(why:find("sleep", 1, true), tostring(why))
  end)
end

T.test_foreground_names = function()
  with_server(function(s, tmux)
    local w = spawn(tmux, s, "sh -c 'cat > " .. s.out .. ".w; :'", "sh$")
    H.ok(fg_has(tmux, w, "cat$"), vim.inspect(tmux.foreground(w)))
    local names = tmux.foreground(w)
    H.ok(has(names, "^sh$"), vim.inspect(names))
    H.ok(has(names, "cat$"), vim.inspect(names))
    H.eq(tmux.foreground("%9999"), nil)
  end)
end

T.test_validate_fails_closed_without_self = function()
  with_server(function(s, tmux)
    vim.env.TMUX_PANE = nil
    local ok, why = tmux.validate(s.agent)
    H.eq(ok, false)
    H.ok(why:find("TMUX_PANE", 1, true), tostring(why))
  end)
end

-- 허용 이름과 차단 이름이 같은 포그라운드 그룹에 있으면 거부
T.test_validate_rejects_blocker = function()
  with_server(function(s, tmux)
    require("annot.config").get().blockers = { "sleep" }
    local w = spawn(tmux, s, "sh -c 'sleep 600 & exec cat > " .. s.out .. ".b'", "cat$")
    H.ok(vim.wait(3000, function()
      local n = tmux.foreground(w)
      return has(n, "cat$") and has(n, "^sleep$")
    end, 50), vim.inspect(tmux.foreground(w)))
    local ok, why = tmux.validate(w)
    H.eq(ok, false)
    H.ok(why:find("대화형 프로그램 실행 중 (sleep)", 1, true), tostring(why))
  end)
end

-- 백그라운드 job(pgid ~= tpgid)은 에이전트로 보지 않음
T.test_validate_ignores_background_job = function()
  with_server(function(s, tmux)
    local p = spawn(tmux, s, "sh -i", "sh$")
    tmux.run({ "send-keys", "-t", p, "cat > " .. s.out .. ".j &", "Enter" })
    -- 백그라운드 cat이 ps에 보일 때까지 대기
    local seen = vim.wait(3000, function()
      local info = tmux.describe(p)
      local r = vim.system({ "ps", "-t", (info.tty:gsub("^/dev/", "")), "-o", "comm=" }, { text = true }):wait()
      return (r.stdout or ""):match("cat") ~= nil
    end, 50)
    H.ok(seen, "백그라운드 cat 필요")
    H.ok(not has(tmux.foreground(p), "cat$"), vim.inspect(tmux.foreground(p)))
    local ok, why = tmux.validate(p)
    H.eq(ok, false, tostring(why))
  end)
end

T.test_send = function()
  with_server(function(s, tmux)
    local text = "경로 /a b/c%.md"
    local ok, err = tmux.send(s.agent, text)
    H.ok(ok, tostring(err))
    local good = vim.wait(2000, function()
      return H.read(s.out) == text .. "\n"
    end, 50)
    H.ok(good, "out 불일치: " .. vim.inspect(H.read(s.out)))
  end)
end

-- 격리 서버 kill 후 소켓 파일 삭제 (죽은 소켓 누적 방지)
T.test_helper_kill_removes_socket = function()
  if not has_tmux then
    return
  end
  H.reset()
  local srv = H.tmux_server()
  local sock = vim.trim((require("annot.tmux").run({ "display-message", "-p", "#{socket_path}" })))
  srv.kill()
  H.ok(sock:match("/annot%-test%-%d+$"), sock)
  H.eq(vim.uv.fs_stat(sock), nil, "소켓 파일 삭제 필요: " .. sock)
end

T.test_available = function()
  H.reset()
  local tmux = require("annot.tmux")
  vim.env.TMUX = nil
  vim.env.TMUX_PANE = nil
  H.eq(tmux.available(), false)
  vim.env.TMUX = "x"
  H.eq(tmux.available(), false)
  vim.env.TMUX_PANE = "%1"
  H.eq(tmux.available(), true)
  vim.env.TMUX = nil
  vim.env.TMUX_PANE = nil
end

return T
