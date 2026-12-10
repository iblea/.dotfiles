local H = require("tests.helpers")

local T = {}

-- 임시 파일 열기 + input.open stub (on_save 즉시 호출, initial 기록)
local function setup(text)
  H.reset()
  local path = H.tmpdir() .. "/f.txt"
  H.write(path, text or "l1\nl2\nl3\nl4\nl5\nl6\n")
  local buf = H.open(path)
  local store = require("annot.store")
  local t = { buf = buf, path = path, rp = store.realpath(path), store = store, inputs = {}, notes = {} }
  t.next_text = "본문"
  require("annot.input").open = function(opts)
    t.inputs[#t.inputs + 1] = opts
    opts.on_save(t.next_text)
  end
  -- 경고 출력 캡처
  vim.notify = function(msg, level)
    t.notes[#t.notes + 1] = { msg = msg, level = level }
  end
  return t
end

local function comments(t)
  local d = t.store.read(t.rp)
  return d and d.comments or {}
end

local function visual(from, to)
  vim.cmd(("normal! %dGV%dG\27"):format(from, to))
end

T.test_add_normal = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  local cs = comments(t)
  H.eq(#cs, 1)
  H.eq(cs[1].range.start_line, 3)
  H.eq(cs[1].range.end_line, 3)
  H.eq(cs[1].body, "본문")
end

T.test_add_same_line_modifies = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  t.next_text = "수정"
  vim.cmd("Annot add")
  H.eq(t.inputs[2].initial, "본문")
  local cs = comments(t)
  H.eq(#cs, 1)
  H.eq(cs[1].body, "수정")
end

T.test_add_empty_deletes = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  t.next_text = "  \n"
  vim.cmd("Annot add")
  H.eq(t.store.read(t.rp), nil)
  -- 새 코멘트에 공백 본문이면 아무것도 만들지 않음
  vim.cmd("4")
  vim.cmd("Annot add")
  H.eq(t.store.read(t.rp), nil)
end

T.test_add_visual_exact = function()
  local t = setup()
  visual(2, 4)
  vim.cmd("'<,'>Annot add")
  t.next_text = "수정"
  vim.cmd("'<,'>Annot add")
  H.eq(t.inputs[2].initial, "본문")
  local cs = comments(t)
  H.eq(#cs, 1)
  H.eq(cs[1].body, "수정")
  H.eq(cs[1].range.start_line, 2)
  H.eq(cs[1].range.end_line, 4)
end

T.test_add_visual_overlap_adds = function()
  local t = setup()
  visual(2, 4)
  vim.cmd("'<,'>Annot add")
  visual(3, 3)
  vim.cmd("'<,'>Annot add")
  H.eq(#comments(t), 2)
end

T.test_add_rejects_nonfile = function()
  local t = setup()
  vim.cmd("enew")
  vim.bo.buftype = "nofile"
  vim.cmd("Annot add")
  H.eq(t.store.read(t.rp), nil)
  H.eq(#t.inputs, 0)
  H.eq(t.notes[1].level, vim.log.levels.WARN)
end

T.test_add_rejects_unsaved_new_file = function()
  local t = setup()
  local newpath = H.tmpdir() .. "/new.txt"
  H.open(newpath)
  vim.cmd("Annot add")
  H.eq(#t.inputs, 0)
  H.eq(t.store.read(t.store.realpath(newpath)), nil)
  H.ok(t.notes[1].msg:find("먼저 저장", 1, true), "먼저 저장 안내 없음")
end

T.test_del_single_and_multi = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  vim.cmd("Annot del")
  H.eq(t.store.read(t.rp), nil)
  -- 겹친 2개 → 선택
  visual(2, 4)
  vim.cmd("'<,'>Annot add")
  visual(3, 3)
  vim.cmd("'<,'>Annot add")
  H.eq(#comments(t), 2)
  vim.cmd("3")
  local seen
  vim.ui.select = function(items, opts, cb)
    seen = { items = items, opts = opts }
    cb(items[2], 2)
  end
  vim.cmd("Annot del")
  H.eq(#seen.items, 2)
  H.ok(type(seen.opts.format_item(seen.items[1])) == "string")
  local cs = comments(t)
  H.eq(#cs, 1)
  -- find_at 은 좁은 것(3-3)이 1번째, 넓은 것(2-4)이 2번째 → 2-4 삭제
  H.eq(cs[1].range.start_line, 3)
end

T.test_rm_confirm = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  local actions = require("annot.actions")
  local prompt
  actions.confirm = function(msg)
    prompt = msg
    return false
  end
  vim.cmd("Annot rm")
  H.eq(#comments(t), 1)
  H.eq(prompt, "이 파일 코멘트 1개(보관 0개 포함)를 모두 지울까?")
  actions.confirm = function()
    return true
  end
  vim.cmd("Annot rm")
  H.eq(t.store.read(t.rp), nil)
end

T.test_toggle = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  vim.cmd("Annot toggle")
  H.eq(require("annot.render").expanded, true)
  local marks = vim.api.nvim_buf_get_extmarks(t.buf, -1, 0, -1, { details = true })
  local found = false
  for _, m in ipairs(marks) do
    if m[4].virt_lines then
      found = true
    end
  end
  H.ok(found, "본문 virt_lines 없음")
end

T.test_autocmd_external_change = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  H.write(t.path, "x1\nx2\nx3\n")
  vim.cmd("silent edit!")
  H.eq(comments(t)[1].status, "archived")
end

T.test_setup_attaches_open_buffers = function()
  local t = setup()
  vim.cmd("3")
  vim.cmd("Annot add")
  local sd = require("annot.config").get().state_dir
  H.reset({ state_dir = sd })
  -- setup 이전 상태 재현: autocmd 제거 후 버퍼 열기
  vim.api.nvim_del_augroup_by_name("annot")
  local buf = H.open(t.path)
  local ns = require("annot.render").ns
  H.eq(#vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}), 0)
  require("annot").setup({ state_dir = sd, tmux_cmd = { "tmux", "-L", "annot-test-guard-" .. vim.fn.getpid() } })
  H.ok(#vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {}) > 0, "setup 후 render extmark 없음")
end

T.test_add_runs_checktime_first = function()
  local t = setup()
  local old = vim.o.autoread
  vim.o.autoread = true
  -- 디스크 변경 (mtime 갱신 보장을 위해 잠시 대기)
  vim.uv.sleep(1100)
  H.write(t.path, "NEW1\nNEW2\nNEW3\n")
  vim.cmd("2")
  vim.cmd("Annot add")
  vim.o.autoread = old
  local cs = comments(t)
  H.eq(#cs, 1)
  H.eq(cs[1].quote, "NEW2")
end

-- 입력창 열기만 하고 on_save 보관 (저장 시점 직접 제어)
local function capture_input()
  local saves = {}
  require("annot.input").open = function(opts)
    saves[#saves + 1] = opts.on_save
  end
  return saves
end

local function has_note(t, level, needle)
  for _, n in ipairs(t.notes) do
    if n.level == level and n.msg:find(needle, 1, true) then
      return true
    end
  end
  return false
end

-- 입력창 열린 동안 버퍼 편집: 옛 범위로 추가하지 않고 본문은 무명 레지스터로
T.test_add_rejected_when_buffer_edited = function()
  local t = setup()
  local saves = capture_input()
  vim.cmd("3")
  vim.cmd("Annot add")
  vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
  vim.fn.setreg('"', "")
  saves[1]("편집 후 본문")
  H.eq(t.store.read(t.rp), nil)
  H.eq(vim.fn.getreg('"'), "편집 후 본문")
  H.ok(has_note(t, vim.log.levels.WARN, "레지스터"), vim.inspect(t.notes))
end

-- 입력창 열린 동안 autoread 재로드: 새 내용에 옛 줄 번호로 추가하지 않음
T.test_add_rejected_after_reload = function()
  local t = setup()
  local saves = capture_input()
  local old = vim.o.autoread
  vim.o.autoread = true
  vim.cmd("3")
  vim.cmd("Annot add")
  -- 크기 변경으로 checktime 감지 보장
  H.write(t.path, "x1\nx2\nl1\nl2\nl3\nl4\nl5\nl6\n")
  vim.cmd("checktime")
  vim.o.autoread = old
  H.eq(vim.api.nvim_buf_get_lines(t.buf, 0, 1, false)[1], "x1", "재로드 필요")
  vim.fn.setreg('"', "")
  saves[1]("재로드 후 본문")
  H.eq(t.store.read(t.rp), nil)
  H.eq(vim.fn.getreg('"'), "재로드 후 본문")
  H.ok(has_note(t, vim.log.levels.WARN, "레지스터"), vim.inspect(t.notes))
  -- 버퍼 변경 없는 추가와 수정(id 있음)은 그대로 동작
  vim.cmd("3")
  vim.cmd("Annot add")
  saves[2]("새 본문")
  H.eq(#comments(t), 1)
  vim.cmd("Annot add")
  saves[3]("수정 본문")
  H.eq(comments(t)[1].body, "수정 본문")
end

-- :Annot send 대상 인자 2개 이상: 사용법 안내, send 미호출
T.test_send_extra_args_rejected = function()
  local t = setup()
  local actions = require("annot.actions")
  local got = {}
  actions.send = function(target)
    got[#got + 1] = target
  end
  vim.cmd("Annot send 2 1")
  H.eq(#got, 0)
  H.ok(has_note(t, vim.log.levels.WARN, "send [target]"), vim.inspect(t.notes))
  -- 대상 하나는 그대로 전달
  vim.cmd("Annot send 2.1")
  H.eq(got, { "2.1" })
end

-- 하위 명령 에러: Lua traceback 대신 "annot: " 접두 ERROR 알림
T.test_dispatch_error_notified = function()
  local t = setup()
  local actions = require("annot.actions")
  actions.toggle = function()
    error("boom", 0)
  end
  local ok, err = pcall(vim.cmd, "Annot toggle")
  H.ok(ok, "에러 전파 없음: " .. tostring(err))
  H.eq(t.notes[#t.notes], { msg = "annot: boom", level = vim.log.levels.ERROR })
  -- 이미 annot: 접두가 있는 메시지는 접두 중복 없음
  actions.toggle = function()
    error("annot: 추적할 수 없는 버퍼", 0)
  end
  vim.cmd("Annot toggle")
  H.eq(t.notes[#t.notes], { msg = "annot: 추적할 수 없는 버퍼", level = vim.log.levels.ERROR })
end

return T
