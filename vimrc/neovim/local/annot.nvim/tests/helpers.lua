-- 테스트 공용 헬퍼
local H = {}

-- 이전 테스트가 덮어쓴 전역 함수 복원용 원본 보관 (최초 로드 시 1회)
local orig = _G.__annot_test_orig
if not orig then
  orig = { notify = vim.notify, select = vim.ui.select, input = vim.ui.input }
  _G.__annot_test_orig = orig
end

-- pane 고정 번호(@pane_slot) 관리 스크립트 (tmux.aiagent.conf hook과 동일)
local SLOT_SH = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h:h:h:h") .. "/tmux/pane-slot.sh"

-- 임시 디렉토리 생성
function H.tmpdir()
  local d = vim.fn.tempname()
  vim.fn.mkdir(d, "p")
  return d
end

function H.write(path, text)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

function H.read(path)
  local f = io.open(path, "rb")
  if not f then
    return nil
  end
  local s = f:read("*a")
  f:close()
  return s
end

-- 버퍼 정리, annot 모듈 언로드, 격리 설정으로 재설정
function H.reset(opts)
  vim.notify, vim.ui.select, vim.ui.input = orig.notify, orig.select, orig.input
  vim.cmd("silent! %bwipeout!")
  for name in pairs(package.loaded) do
    if name == "annot" or name:match("^annot%.") then
      package.loaded[name] = nil
    end
  end
  local cfg = vim.tbl_extend("force", {
    state_dir = H.tmpdir(),
    tmux_cmd = { "tmux", "-L", "annot-test-guard-" .. vim.fn.getpid() },
  }, opts or {})
  require("annot").setup(cfg)
  return require("annot.config").get()
end

-- 격리 tmux 서버 생성 (self / agent(cat) / shell pane), 반드시 kill() 호출
function H.tmux_server()
  local name = "annot-test-" .. vim.fn.getpid()
  local cmd = { "tmux", "-L", name }
  local out = vim.fn.tempname()
  local function t(args)
    local full = vim.list_extend(vim.deepcopy(cmd), args)
    local r = vim.system(full, { text = true, env = { TMUX_SRV = name } }):wait()
    return vim.trim(r.stdout or ""), r.code, r.stderr
  end
  local srv = { cmd = cmd, out = out }
  -- 격리 서버 안에서 pane-slot.sh 실행 (run-shell이 TMUX를 격리 서버로 지정)
  function srv.slot(args)
    local _, code, err = t({ "run-shell", SLOT_SH .. " " .. args })
    assert(code == 0, "pane-slot.sh " .. args .. " 실패: " .. (err or ""))
  end
  function srv.kill()
    -- kill 전 소켓 경로 확인, kill 후 소켓 파일 삭제 (격리 소켓 이름일 때만)
    local sock = t({ "display-message", "-p", "#{socket_path}" })
    t({ "kill-server" })
    if sock:match("/annot%-test%-%d+$") then
      os.remove(sock)
    end
    vim.env.TMUX = nil
    vim.env.TMUX_PANE = nil
  end
  local ok, err = pcall(function()
    local full = { "tmux", "-L", name, "-f", "/dev/null", "new-session", "-d", "-x", "200", "-y", "50", "sleep 600" }
    local r = vim.system(full, { text = true, env = { TMUX_SRV = name } }):wait()
    assert(r.code == 0, "tmux new-session 실패: " .. (r.stderr or ""))
    for _, hook in ipairs({ "after-split-window", "after-new-window", "after-new-session" }) do
      t({ "set-hook", "-g", hook, "run-shell '" .. SLOT_SH .. " sync'" })
    end
    srv.slot("sync")
    srv.self = t({ "list-panes", "-t", "0", "-F", "#{pane_id}" })
    srv.agent = t({ "split-window", "-d", "-P", "-F", "#{pane_id}", "cat > " .. out })
    local sess = t({ "display-message", "-p", "-t", srv.self, "#{session_id}" })
    -- 세션 이름 오매칭 회귀 시험용 추가 세션 (이름이 숫자)
    t({ "new-session", "-d", "-s", "10", "sleep 600" })
    srv.shell = t({ "new-window", "-d", "-t", sess .. ":", "-P", "-F", "#{pane_id}", "sh" })
    local ready = vim.wait(3000, function()
      return t({ "display-message", "-p", "-t", srv.agent, "#{pane_current_command}" }):match("cat$") ~= nil
    end, 50)
    assert(ready, "agent pane이 cat 상태가 되지 않음")
  end)
  if not ok then
    srv.kill()
    error(err, 2)
  end
  require("annot.config").get().tmux_cmd = cmd
  -- 테스트에서는 cat pane이 에이전트 역할 (coreutils 설치 시 gcat)
  require("annot.config").get().agents = { "cat", "gcat" }
  vim.env.TMUX = "annot-test"
  vim.env.TMUX_PANE = srv.self
  return srv
end

function H.open(path)
  vim.cmd("silent edit " .. vim.fn.fnameescape(path))
  return vim.api.nvim_get_current_buf()
end

function H.eq(a, b, msg)
  if not vim.deep_equal(a, b) then
    error(("%s\n expected: %s\n actual:   %s"):format(msg or "eq 실패", vim.inspect(b), vim.inspect(a)), 2)
  end
end

function H.ok(cond, msg)
  if not cond then
    error(msg or "ok 실패", 2)
  end
end

return H
