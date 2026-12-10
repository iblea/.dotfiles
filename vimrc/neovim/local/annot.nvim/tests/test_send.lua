local H = require("tests.helpers")

local has_tmux = vim.fn.executable("tmux") == 1

local T = {}

local function ls(dir)
  return vim.fn.glob(dir .. "/**/*", false, true)
end

-- 격리 서버 + 파일 버퍼 + confirm/input stub 준비 (항상 kill)
local function with_env(opts, fn)
  if not has_tmux then
    return
  end
  opts = opts or {}
  local cfg = H.reset(opts.cfg)
  local srv = H.tmux_server()
  local ok, err = pcall(function()
    local path = H.tmpdir() .. "/" .. (opts.name or "f.txt")
    H.write(path, "l1\nl2\nl3\nl4\nl5\nl6\n")
    local buf = H.open(path)
    local actions = require("annot.actions")
    local t = {
      srv = srv, cfg = cfg, buf = buf, path = path, actions = actions,
      tmux = require("annot.tmux"), track = require("annot.track"), store = require("annot.store"),
      confirms = {}, words = {}, inputs = {}, notes = {}, answer = true, word_answer = true, input_reply = nil,
    }
    actions.confirm = function(msg)
      t.confirms[#t.confirms + 1] = msg
      return t.answer
    end
    actions.confirm_word = function(msg, word)
      t.words[#t.words + 1] = { msg = msg, word = word }
      return t.word_answer
    end
    vim.ui.input = function(o, cb)
      t.inputs[#t.inputs + 1] = o
      cb(t.use_default and o.default or t.input_reply)
    end
    vim.notify = function(msg, level)
      t.notes[#t.notes + 1] = { msg = msg, level = level }
    end
    function t.add(line, body)
      t.track.add(buf, { start_line = line, end_line = line }, body)
    end
    function t.data()
      return t.store.read(t.store.realpath(path))
    end
    function t.out()
      vim.wait(1500, function()
        return (H.read(srv.out) or "") ~= ""
      end, 50)
      return H.read(srv.out) or ""
    end
    function t.wp(pane)
      return t.tmux.describe(pane).wp
    end
    fn(t)
  end)
  srv.kill()
  if not ok then
    error(err, 0)
  end
end

T.test_send_basic = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.add(4, "둘째")
    t.actions.send(t.wp(t.srv.agent))
    local out = t.out()
    local files = vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true)
    H.eq(#files, 1)
    H.eq(out, "다음 파일의 리뷰 코멘트를 읽고 반영해: " .. files[1] .. "\n")
    local md = H.read(files[1])
    H.ok(md:find("첫째", 1, true) and md:find("둘째", 1, true), "export에 두 코멘트 필요")
    for _, c in ipairs(t.data().comments) do
      H.eq(c.status, "sent")
      H.eq(c.sent_to, t.srv.agent)
    end
    H.eq(t.tmux.last_pane, t.srv.agent)
  end)
end

T.test_send_nothing_pending = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.actions.send(t.wp(t.srv.agent))
    local first = t.out()
    local n = #t.notes
    t.actions.send(t.wp(t.srv.agent))
    vim.wait(400)
    H.eq(H.read(t.srv.out), first)
    H.ok(#t.notes > n, "안내 알림 필요")
    H.eq(#vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true), 1)
  end)
end

T.test_send_modified_cancel = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    vim.api.nvim_buf_set_lines(t.buf, 0, 1, false, { "changed" })
    H.ok(vim.bo[t.buf].modified, "수정 상태 필요")
    t.answer = false
    t.actions.send(t.wp(t.srv.agent))
    vim.wait(400)
    H.eq(#t.confirms, 1)
    H.ok(t.confirms[1]:find("저장하고 보낼까?", 1, true), t.confirms[1])
    H.eq(H.read(t.srv.out) or "", "")
    H.ok(vim.bo[t.buf].modified, "여전히 modified")
    H.eq(t.data().comments[1].status, "pending")
    H.eq(#vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true), 0)
  end)
end

T.test_send_default_and_skip_confirm = function()
  with_env(nil, function(t)
    local wp = t.wp(t.srv.agent)
    t.add(2, "첫째")
    t.actions.send(wp)
    t.out()
    t.add(3, "셋째")
    t.words = {}
    t.input_reply = wp
    t.actions.send()
    H.eq(#t.inputs, 1)
    H.eq(t.inputs[1].default, wp)
    H.eq(#t.words, 0)
    H.eq(#vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true), 2)
  end)
end

T.test_send_new_target_confirms = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.actions.send(t.wp(t.srv.agent))
    t.out()
    t.add(3, "셋째")
    local out2 = vim.fn.tempname()
    local pane2 = t.tmux.run({ "split-window", "-d", "-P", "-F", "#{pane_id}", "cat > " .. out2 })
    pane2 = vim.trim(pane2)
    vim.wait(1000, function()
      local i = t.tmux.describe(pane2)
      return i and i.cmd:match("cat$")
    end, 50)
    t.words = {}
    t.input_reply = t.wp(pane2)
    t.actions.send()
    H.eq(#t.words, 1)
    H.eq(t.words[1].word, "send")
    local info = t.tmux.describe(pane2)
    H.eq(t.words[1].msg, ("-> %s (%s, agent=%s, cwd=%s) 로 보내려면 send 입력: "):format(pane2, info.label, t.tmux.agent_key(pane2), info.cwd))
    vim.wait(1500, function()
      return (H.read(out2) or "") ~= ""
    end, 50)
    H.ok((H.read(out2) or ""):find("리뷰 코멘트", 1, true), "새 pane에 도착 필요")
    H.eq(t.tmux.last_pane, pane2)
  end)
end

T.test_send_rejects_shell = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.actions.send(t.wp(t.srv.shell))
    vim.wait(400)
    H.eq(t.data().comments[1].status, "pending")
    H.eq(H.read(t.srv.out) or "", "")
    H.eq(t.tmux.last_pane, nil)
    H.eq(#vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true), 0)
  end)
end

T.test_send_no_tmux = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    vim.env.TMUX = nil
    t.actions.send(t.wp(t.srv.agent))
    vim.wait(400)
    local err = false
    for _, n in ipairs(t.notes) do
      if n.level == vim.log.levels.ERROR then
        err = true
      end
    end
    H.ok(err, "에러 알림 필요")
    H.eq(H.read(t.srv.out) or "", "")
    H.eq(#ls(t.cfg.state_dir .. "/out"), 0)
    H.eq(t.data().comments[1].status, "pending")
  end)
end

T.test_send_default_other_session = function()
  with_env(nil, function(t)
    local out3 = vim.fn.tempname()
    local pane3 = vim.trim((t.tmux.run({ "new-window", "-d", "-t", "=10:", "-P", "-F", "#{pane_id}", "cat > " .. out3 })))
    H.ok(pane3:match("^%%%d+$"), "세션 10 pane 생성 실패: " .. pane3)
    vim.wait(1000, function()
      local i = t.tmux.describe(pane3)
      return i and i.cmd:match("cat$")
    end, 50)
    local info = t.tmux.describe(pane3)
    H.eq(info.session, "10")
    t.tmux.last_pane = pane3
    t.tmux.last_agent = t.tmux.agent_key(pane3)
    t.add(2, "첫째")
    t.use_default = true
    t.actions.send()
    H.eq(#t.inputs, 1)
    H.eq(t.inputs[1].default, info.label)
    H.eq(t.tmux.resolve(t.inputs[1].default), pane3)
    H.eq(#t.words, 0)
    vim.wait(1500, function()
      return (H.read(out3) or "") ~= ""
    end, 50)
    H.ok((H.read(out3) or ""):find("리뷰 코멘트", 1, true), "세션 10 pane에 도착 필요")
    H.eq(t.tmux.last_pane, pane3)
  end)
end

T.test_send_path_special_chars = function()
  local base = H.tmpdir()
  with_env({
    name = "my plan.md",
    cfg = { state_dir = base .. "/a %b 한글", send_template = "x {path} y%" },
  }, function(t)
    t.add(2, "첫째")
    t.actions.send(t.wp(t.srv.agent))
    local out = t.out()
    local files = vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true)
    H.eq(#files, 1)
    H.eq(out, "x " .. files[1] .. " y%\n")
    H.ok(not vim.fn.fnamemodify(files[1], ":t"):find("%s"), "export 이름에 공백 없음")
  end)
end

local function exports(t)
  return vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true)
end

local function has_note(t, level, needle)
  for _, n in ipairs(t.notes) do
    if n.level == level and n.msg:find(needle, 1, true) then
      return true
    end
  end
  return false
end

-- 전송 없음 확인: 출력 없음, export 없음, 코멘트 pending 유지
local function nothing_sent(t)
  vim.wait(400)
  H.eq(H.read(t.srv.out) or "", "", "agent pane 입력 없음")
  H.eq(#exports(t), 0, "export 파일 없음")
  for _, c in ipairs(t.data().comments) do
    H.eq(c.status, "pending")
  end
end

-- 저장하고 보낼까 y: 디스크에 쓴 뒤 저장된(디스크) 줄 번호로 export
T.test_send_save_yes_uses_saved_lines = function()
  with_env(nil, function(t)
    t.add(3, "셋째")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    t.actions.send(t.wp(t.srv.agent))
    t.out()
    H.ok(t.confirms[1]:find("저장하고 보낼까?", 1, true), vim.inspect(t.confirms))
    H.ok(not vim.bo[t.buf].modified, "저장됨")
    H.eq(H.read(t.path), "top\nl1\nl2\nl3\nl4\nl5\nl6\n")
    local files = exports(t)
    H.eq(#files, 1)
    H.ok(H.read(files[1]):find("\n## 1. L4\n", 1, true), H.read(files[1]))
    local c = t.data().comments[1]
    H.eq(c.status, "sent")
    H.eq(c.range.start_line, 4)
  end)
end

-- 저장 실패 (readonly): 에러 전파 없이 중단, 전송 없음
T.test_send_write_error_aborts = function()
  with_env(nil, function(t)
    t.add(3, "셋째")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    vim.bo[t.buf].readonly = true
    local ok, err = pcall(t.actions.send, t.wp(t.srv.agent))
    H.ok(ok, "에러 전파 없음: " .. tostring(err))
    H.eq(#t.confirms, 1)
    H.eq(#t.words, 0, "저장 실패 시 대상 확인 없음")
    H.ok(vim.bo[t.buf].modified, "여전히 modified")
    nothing_sent(t)
    H.eq(t.tmux.last_pane, nil)
    H.ok(has_note(t, vim.log.levels.ERROR, "저장 실패"), vim.inspect(t.notes))
  end)
end

-- 저장 확인 대기 중 디스크 변경 → :write 경고 질문에 n (조용한 중단): 전송 없음
T.test_send_write_declined_aborts = function()
  with_env(nil, function(t)
    t.add(3, "셋째")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    local agent_text = "a1\na2\nl1\nl2\nl3\nl4\nl5\nl6\n"
    t.actions.confirm = function(msg)
      t.confirms[#t.confirms + 1] = msg
      if msg:find("저장하고", 1, true) then
        H.write(t.path, agent_text)
        vim.api.nvim_feedkeys("n", "t", false)
      end
      return true
    end
    local ok, err = pcall(t.actions.send, t.wp(t.srv.agent))
    H.ok(ok, "에러 전파 없음: " .. tostring(err))
    H.eq(H.read(t.path), agent_text, "디스크 덮어쓰기 없음")
    H.ok(vim.bo[t.buf].modified, "여전히 modified")
    H.eq(#t.confirms, 1, "새 대상 확인까지 진행하지 않음")
    H.eq(#t.words, 0, "새 대상 확인까지 진행하지 않음")
    nothing_sent(t)
    H.eq(t.tmux.last_pane, nil)
  end)
end

-- 대상 입력 중 디스크 변경 (재로드 전, 버퍼 unmodified): 디스크와 다른 줄 번호라 전송 없음
T.test_send_stale_disk_aborts = function()
  with_env(nil, function(t)
    t.add(3, "셋째")
    local wp = t.wp(t.srv.agent)
    vim.ui.input = function(_, cb)
      H.write(t.path, "x1\nx2\nl1\nl2\nl3\nl4\nl5\nl6\n")
      cb(wp)
    end
    t.actions.send()
    H.ok(not vim.bo[t.buf].modified, "unmodified")
    nothing_sent(t)
    H.eq(t.tmux.last_pane, nil)
    H.ok(has_note(t, vim.log.levels.ERROR, "디스크"), vim.inspect(t.notes))
  end)
end

-- 대상 입력 중 버퍼 편집: 미저장 줄 번호로 전송 없음
T.test_send_modified_during_prompt_aborts = function()
  with_env(nil, function(t)
    t.add(3, "셋째")
    local wp = t.wp(t.srv.agent)
    vim.ui.input = function(_, cb)
      vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
      cb(wp)
    end
    t.actions.send()
    nothing_sent(t)
    H.eq(t.tmux.last_pane, nil)
  end)
end

-- send 시작 시 checktime: autoread 재로드로 옛 위치 코멘트 보관, 전송 없음
T.test_send_checktime_first = function()
  with_env(nil, function(t)
    t.add(3, "셋째")
    local old = vim.o.autoread
    vim.o.autoread = true
    -- 크기 변경으로 checktime 감지 보장
    H.write(t.path, "x1\nx2\nl1\nl2\nl3\nl4\nl5\nl6\n")
    local ok, err = pcall(t.actions.send, t.wp(t.srv.agent))
    vim.o.autoread = old
    H.ok(ok, tostring(err))
    H.eq(vim.api.nvim_buf_get_lines(t.buf, 0, 1, false)[1], "x1", "재로드됨")
    H.eq(t.data().comments[1].status, "archived")
    vim.wait(400)
    H.eq(H.read(t.srv.out) or "", "")
    H.eq(#exports(t), 0)
  end)
end

local function status_of(t, body)
  for _, c in ipairs(t.data().comments) do
    if c.body == body then
      return c.status
    end
  end
end

-- pane 명령이 기대 이름(접미 일치, gcat 등 포함)이 될 때까지 대기
local function wait_cmd(t, pane, cmd)
  return vim.wait(3000, function()
    local i = t.tmux.describe(pane)
    return i and i.cmd:match(cmd .. "$") ~= nil
  end, 50)
end

-- 새 대상 확인 거절: export·전송·상태 변경 없음, 기억된 대상 유지
T.test_send_new_target_rejected = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.actions.send(t.wp(t.srv.agent))
    local first_out = t.out()
    t.add(3, "셋째")
    local out2 = vim.fn.tempname()
    local pane2 = vim.trim((t.tmux.run({ "split-window", "-d", "-t", t.srv.self, "-P", "-F", "#{pane_id}", "cat > " .. out2 })))
    H.ok(wait_cmd(t, pane2, "cat"), "pane2 cat 대기")
    t.words = {}
    t.word_answer = false
    t.actions.send(t.wp(pane2))
    H.eq(#t.words, 1)
    H.ok(t.words[1].msg:find(pane2, 1, true), t.words[1].msg)
    vim.wait(400)
    H.eq(H.read(out2) or "", "", "새 pane 입력 없음")
    H.eq(H.read(t.srv.out), first_out, "기존 pane 추가 입력 없음")
    H.eq(#exports(t), 1, "새 export 없음")
    H.eq(status_of(t, "셋째"), "pending")
    H.eq(t.tmux.last_pane, t.srv.agent)
  end)
end

-- confirm_word: send 입력만 통과 (stub vim.fn.input)
T.test_confirm_word = function()
  local actions = require("annot.actions")
  local real = vim.fn.input
  local function run(reply)
    vim.fn.input = function()
      if type(reply) == "function" then
        return reply()
      end
      return reply
    end
    local ok, r = pcall(actions.confirm_word, "m", "send")
    vim.fn.input = real
    H.ok(ok, tostring(r))
    return r
  end
  H.eq(run("send"), true)
  H.eq(run("  send  "), true)
  H.eq(run("y"), false)
  H.eq(run(""), false)
  H.eq(run("SEND"), false)
  H.eq(run(function() error("Keyboard interrupt") end), false)
end

-- 빈 pane 입력 = .1
T.test_send_empty_input_means_dot1 = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.input_reply = ""
    t.actions.send()
    local want = t.tmux.resolve(".1")
    H.eq(want, t.srv.agent)
    H.eq(#t.words, 1)
    H.ok(t.words[1].msg:find(want, 1, true), t.words[1].msg)
    H.ok(t.out():find("리뷰 코멘트", 1, true), "agent pane 도착 필요")
    H.eq(t.tmux.last_pane, want)
  end)
end

T.test_send_nil_input_cancels = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.input_reply = nil
    t.actions.send()
    H.eq(#t.words, 0)
    nothing_sent(t)
    H.eq(t.notes[#t.notes].msg, "annot: 취소")
    H.eq(t.data().comments[1].status, "pending")
  end)
end

-- 직전 pane이라도 실행 프로그램이 바뀌었으면 확인, 거절 시 전송 없음
T.test_send_same_pane_cmd_changed_confirms = function()
  with_env(nil, function(t)
    local wp = t.wp(t.srv.agent)
    t.add(2, "첫째")
    t.actions.send(wp)
    t.out()
    H.eq(t.tmux.last_pane, t.srv.agent)
    -- 같은 pane id 에서 다른 프로그램(tee) 실행
    local out2 = vim.fn.tempname()
    local _, code = t.tmux.run({ "respawn-pane", "-k", "-t", t.srv.agent, "tee " .. out2 })
    H.eq(code, 0)
    H.ok(wait_cmd(t, t.srv.agent, "tee"), "tee 실행 대기")
    t.add(3, "셋째")
    t.words = {}
    t.word_answer = false
    t.actions.send(wp)
    H.eq(#t.words, 1, "cmd 변경 시 확인 필요")
    H.ok(t.words[1].msg:find("agent=-", 1, true), t.words[1].msg)
    vim.wait(400)
    H.eq(H.read(out2) or "", "", "거절 후 입력 없음")
    H.eq(#exports(t), 1, "새 export 없음")
    H.eq(status_of(t, "셋째"), "pending")
    H.eq(t.tmux.last_pane, t.srv.agent)
  end)
end

-- 런처형 pane: 쉘 리더 유지, 에이전트(cat -> tee)만 교체되어도 확인
T.test_send_launcher_agent_changed_confirms = function()
  with_env(nil, function(t)
    t.cfg.agents = { "cat", "gcat", "tee" }
    local o1, o2 = vim.fn.tempname(), vim.fn.tempname()
    local p = vim.trim((t.tmux.run({ "split-window", "-d", "-t", t.srv.self, "-P", "-F", "#{pane_id}", "sh -c 'cat > " .. o1 .. "; :'" })))
    H.ok(vim.wait(3000, function() return t.tmux.agent_key(p) ~= nil end, 50), "cat 에이전트 대기")
    t.add(2, "첫째")
    t.actions.send(t.wp(p))
    H.eq(#t.words, 1)
    H.eq(t.tmux.last_pane, p)
    t.words = {}
    local _, code = t.tmux.run({ "respawn-pane", "-k", "-t", p, "sh -c 'tee " .. o2 .. "; :'" })
    H.eq(code, 0)
    H.ok(vim.wait(3000, function() return t.tmux.agent_key(p) == "tee" end, 50), "tee 대기")
    t.add(3, "셋째")
    t.actions.send(t.wp(p))
    H.eq(#t.words, 1, "에이전트 교체 시 확인 필요")
    H.ok(t.words[1].msg:find("agent=tee", 1, true), t.words[1].msg)
  end)
end

-- Enter 직전 재검증 실패: Enter 미전송, 코멘트 pending 유지
T.test_send_revalidate_before_enter = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    local real, calls = t.tmux.validate, 0
    t.tmux.validate = function(id)
      calls = calls + 1
      if calls == 1 then
        return real(id)
      end
      return false, "교체됨"
    end
    t.actions.send(t.wp(t.srv.agent))
    t.tmux.validate = real
    H.eq(calls, 2)
    vim.wait(400)
    H.eq(t.data().comments[1].status, "pending")
    H.eq(t.tmux.last_pane, nil)
    -- 붙여넣기는 되었으나 Enter(개행) 없음
    local got = H.read(t.srv.out) or ""
    H.ok(not got:find("\n", 1, true), "Enter 미전송 필요: " .. vim.inspect(got))
    H.eq(#vim.fn.glob(t.cfg.state_dir .. "/out/*.md", false, true), 1)
  end)
end

local function pane_mode(t, pane)
  return vim.trim((t.tmux.run({ "display-message", "-p", "-t", pane, "#{pane_mode}" })))
end

-- copy-mode 대상: 해제 후 전송
T.test_send_cancels_copy_mode = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.tmux.run({ "copy-mode", "-t", t.srv.agent })
    H.eq(pane_mode(t, t.srv.agent), "copy-mode")
    t.actions.send(t.wp(t.srv.agent))
    local out = t.out()
    H.ok(out:find("다음 파일의 리뷰 코멘트를 읽고 반영해: ", 1, true), vim.inspect(out))
    H.eq(pane_mode(t, t.srv.agent), "")
    H.eq(t.data().comments[1].status, "sent")
    local found = false
    for _, n in ipairs(t.notes) do
      if n.msg:find("copy-mode 해제 후 전송", 1, true) then
        found = true
      end
    end
    H.ok(found, "copy-mode 해제 알림 필요: " .. vim.inspect(t.notes))
  end)
end

-- cancel_copy_mode = false: 기존대로 거부
T.test_send_copy_mode_disabled = function()
  with_env({ cfg = { cancel_copy_mode = false } }, function(t)
    t.add(2, "첫째")
    t.tmux.run({ "copy-mode", "-t", t.srv.agent })
    t.actions.send(t.wp(t.srv.agent))
    vim.wait(400)
    H.eq(H.read(t.srv.out) or "", "")
    H.eq(pane_mode(t, t.srv.agent), "copy-mode")
    H.eq(t.data().comments[1].status, "pending")
    t.tmux.run({ "send-keys", "-t", t.srv.agent, "-X", "cancel" })
  end)
end

-- copy-mode/view-mode 외 모드는 거부
T.test_send_rejects_other_mode = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.tmux.run({ "clock-mode", "-t", t.srv.agent })
    H.eq(pane_mode(t, t.srv.agent), "clock-mode")
    t.actions.send(t.wp(t.srv.agent))
    vim.wait(400)
    H.eq(H.read(t.srv.out) or "", "")
    H.eq(pane_mode(t, t.srv.agent), "clock-mode")
    H.eq(t.data().comments[1].status, "pending")
    t.tmux.run({ "send-keys", "-t", t.srv.agent, "-X", "cancel" })
  end)
end

-- 다른 검증에서 거부되는 pane은 copy-mode 해제 금지
T.test_send_no_cancel_when_rejected = function()
  with_env(nil, function(t)
    t.add(2, "첫째")
    t.tmux.run({ "copy-mode", "-t", t.srv.shell })
    t.actions.send(t.wp(t.srv.shell))
    vim.wait(400)
    H.eq(pane_mode(t, t.srv.shell), "copy-mode")
    H.eq(H.read(t.srv.out) or "", "")
    H.eq(t.data().comments[1].status, "pending")
  end)
end

return T
