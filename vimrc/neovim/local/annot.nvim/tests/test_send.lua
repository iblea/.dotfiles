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
      confirms = {}, inputs = {}, notes = {}, answer = true, input_reply = nil,
    }
    actions.confirm = function(msg)
      t.confirms[#t.confirms + 1] = msg
      return t.answer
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
    t.confirms = {}
    t.input_reply = wp
    t.actions.send()
    H.eq(#t.inputs, 1)
    H.eq(t.inputs[1].default, wp)
    H.eq(#t.confirms, 0)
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
    t.confirms = {}
    t.input_reply = t.wp(pane2)
    t.actions.send()
    H.eq(#t.confirms, 1)
    local info = t.tmux.describe(pane2)
    H.eq(t.confirms[1], ("-> %s (%s, cmd=%s, cwd=%s) 로 보낼까?"):format(pane2, info.label, info.cmd, info.cwd))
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
    t.add(2, "첫째")
    t.use_default = true
    t.actions.send()
    H.eq(#t.inputs, 1)
    H.eq(t.inputs[1].default, info.label)
    H.eq(t.tmux.resolve(t.inputs[1].default), pane3)
    H.eq(#t.confirms, 0)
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

return T
