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
    H.eq(tmux.resolve("." .. a.pane_index), s.agent)
    H.eq(tmux.resolve(a.window_index .. "." .. a.pane_index), s.agent)
    H.eq(tmux.resolve(a.session .. ":" .. a.window_index .. "." .. a.pane_index), s.agent)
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
    local wp = me.window_index .. "." .. me.pane_index -- 추가 세션 "10" 에도 존재하는 번호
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
    H.eq(tmux.resolve("." .. a.pane_index), s.agent)
    H.eq(tmux.resolve("." .. me.pane_index), s.self)
    H.eq(tmux.resolve(a.window_index .. "." .. a.pane_index), s.agent)
    H.eq(tmux.resolve(me.window_index .. "." .. me.pane_index), s.self)
    -- tmux가 클라이언트 pane을 모르는 경우 (TMUX_PANE 없는 tmux_cmd): 기본 세션은 최근 세션 "10"
    local cfg = require("annot.config").get()
    cfg.tmux_cmd = vim.list_extend({ "env", "-u", "TMUX_PANE" }, vim.deepcopy(s.cmd))
    local twin = vim.trim((tmux.run({ "split-window", "-d", "-t", "=10:" .. a.window_index, "-P", "-F", "#{pane_id}", "sleep 600" })))
    H.eq(tmux.describe(twin).wp, a.wp, "세션 10에 같은 W.P pane 필요")
    H.eq(vim.trim((tmux.run({ "display-message", "-p", "#{session_name}" }))), "10", "기본 세션이 nvim 세션이 아님")
    H.eq(tmux.resolve(a.wp), s.agent)
    H.eq(tmux.resolve("." .. a.pane_index), s.agent)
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
    H.ok(why3 and why3:find("쉘"), tostring(why3))
    local ok4 = tmux.validate("%9999")
    H.eq(ok4, false)
    tmux.run({ "copy-mode", "-t", s.agent })
    local ok5, why5 = tmux.validate(s.agent)
    H.eq(ok5, false)
    H.ok(why5 and why5:find("copy"), tostring(why5))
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
