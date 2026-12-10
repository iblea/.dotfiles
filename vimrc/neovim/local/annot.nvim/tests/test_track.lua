local H = require("tests.helpers")

local LINES = {}
for i = 1, 10 do
  LINES[i] = "line " .. i
end

-- 임시 파일 생성, 열기, attach
local function setup(text)
  H.reset()
  local path = H.tmpdir() .. "/f.txt"
  H.write(path, text or (table.concat(LINES, "\n") .. "\n"))
  local buf = H.open(path)
  local track = require("annot.track")
  local store = require("annot.store")
  track.attach(buf)
  return { buf = buf, track = track, store = store, path = path, rp = store.realpath(path) }
end

-- :write 후 BufWritePost 처리 직접 호출
local function save(t)
  vim.cmd("silent write")
  t.track.on_write(t.buf)
end

-- 디스크에서 :edit! 재로드 후 attach
local function reload(t)
  vim.cmd("silent edit!")
  t.track.attach(t.buf)
end

local function by_id(t, id)
  for _, c in ipairs(t.store.read(t.rp).comments) do
    if c.id == id then
      return c
    end
  end
end

local function L(s, e)
  return { start_line = s, end_line = e or s }
end

local function render_marks(buf)
  return vim.api.nvim_buf_get_extmarks(buf, require("annot.render").ns, 0, -1, {})
end

return {
  test_add_basic = function()
    local t = setup()
    local c = t.track.add(t.buf, L(2, 3), "본문")
    local d = t.store.read(t.rp)
    H.eq(#d.comments, 1)
    local j = d.comments[1]
    H.eq(j.id, c.id)
    H.eq(j.status, "pending")
    H.eq(j.body, "본문")
    H.eq(j.quote, "line 2\nline 3")
    H.eq(j.dirty, false)
    H.eq(j.range, L(2, 3))
    H.eq(d.path, t.rp)
    H.eq(d.file_hash, t.store.file_hash(t.rp))
    local v = t.track.visible(t.buf)
    H.eq(#v, 1)
    H.eq(v[1].range, L(2, 3))
    H.ok(#render_marks(t.buf) > 0, "표시 없음")
  end,

  test_add_dirty_then_write = function()
    local t = setup()
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    local c = t.track.add(t.buf, L(3), "x")
    H.eq(by_id(t, c.id).dirty, true)
    save(t)
    local j = by_id(t, c.id)
    H.eq(j.dirty, false)
    H.eq(j.range, L(3))
    H.eq(t.store.read(t.rp).file_hash, t.store.file_hash(t.rp))
  end,

  test_write_shifts_range = function()
    local t = setup()
    local c = t.track.add(t.buf, L(3), "x")
    local last = t.track.add(t.buf, L(10), "마지막 줄")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    H.eq(t.track.visible(t.buf)[1].range, L(4))
    save(t)
    H.eq(by_id(t, c.id).range, L(4))
    H.eq(by_id(t, last.id).range, L(11))
  end,

  test_external_change_archives = function()
    local t = setup()
    local c = t.track.add(t.buf, L(2, 3), "x")
    H.write(t.path, "changed\n" .. table.concat(LINES, "\n") .. "\n")
    reload(t)
    H.eq(by_id(t, c.id).status, "archived")
    H.eq(t.store.read(t.rp).file_hash, t.store.file_hash(t.rp))
    H.eq(#t.track.visible(t.buf), 0)
    H.eq(#render_marks(t.buf), 0)
  end,

  test_dirty_discarded_archives = function()
    local t = setup()
    local keep = t.track.add(t.buf, L(5), "keep")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    local c = t.track.add(t.buf, L(3), "dirty")
    H.eq(by_id(t, c.id).dirty, true)
    reload(t)
    H.eq(by_id(t, c.id).status, "archived")
    H.eq(by_id(t, keep.id).status, "pending")
    local v = t.track.visible(t.buf)
    H.eq(#v, 1)
    H.eq(v[1].comment.id, keep.id)
    H.eq(v[1].range, L(5))
  end,

  test_deleted_range_archived_on_write = function()
    local t = setup()
    local c = t.track.add(t.buf, L(3, 4), "gone")
    local other = t.track.add(t.buf, L(6), "stay")
    vim.cmd("silent 3,4delete")
    -- 삭제된 범위는 저장 전에도 비표시
    H.eq(#t.track.visible(t.buf), 1)
    -- 삭제 지점에 새 입력 (이웃 줄 흡수 방지 확인)
    vim.api.nvim_buf_set_text(t.buf, 2, 0, 2, 0, { "typed " })
    H.eq(#t.track.visible(t.buf), 1)
    save(t)
    H.eq(by_id(t, c.id).status, "archived")
    H.eq(by_id(t, other.id).status, "pending")
    H.eq(by_id(t, other.id).range, L(4))
    H.eq(#t.track.visible(t.buf), 1)
  end,

  test_unknown_comment_archived = function()
    local t = setup()
    local mine = t.track.add(t.buf, L(2), "mine")
    local now = t.store.now()
    t.store.update(t.rp, function(d)
      table.insert(d.comments, {
        id = "X",
        range = L(5),
        quote = "line 5",
        context = "",
        body = "other",
        status = "pending",
        dirty = false,
        created_at = now,
        updated_at = now,
      })
    end)
    -- 다른 인스턴스 코멘트는 비표시
    H.eq(#t.track.visible(t.buf), 1)
    -- 내용 그대로 저장: 유지
    save(t)
    H.eq(by_id(t, "X").status, "pending")
    -- 내용 바꿔 저장: 보관
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    save(t)
    H.eq(by_id(t, "X").status, "archived")
    H.eq(by_id(t, mine.id).status, "pending")
    H.eq(by_id(t, mine.id).range, L(3))
  end,

  test_other_instance_save_not_archived = function()
    local t = setup()
    local c = t.track.add(t.buf, L(2), "x")
    local lines = vim.deepcopy(LINES)
    lines[8] = "edited by other"
    H.write(t.path, table.concat(lines, "\n") .. "\n")
    t.store.update(t.rp, function(d)
      d.file_hash = t.store.file_hash(t.rp)
    end)
    reload(t)
    H.eq(by_id(t, c.id).status, "pending")
    local v = t.track.visible(t.buf)
    H.eq(#v, 1)
    H.eq(v[1].range, L(2))
  end,

  test_find_at_narrowest = function()
    local t = setup()
    local wide = t.track.add(t.buf, L(2, 5), "wide")
    local narrow = t.track.add(t.buf, L(3), "narrow")
    local r = t.track.find_at(t.buf, 3)
    H.eq(#r, 2)
    H.eq(r[1].comment.id, narrow.id)
    H.eq(r[2].comment.id, wide.id)
    -- 줄 수 동률: 시작 줄 늦은 쪽 우선
    t.track.add(t.buf, L(7, 8), "a")
    local b = t.track.add(t.buf, L(8, 9), "b")
    H.eq(t.track.find_at(t.buf, 8)[1].comment.id, b.id)
    H.eq(#t.track.find_at(t.buf, 1), 0)
    H.eq(t.track.find_exact(t.buf, L(2, 5)).comment.id, wide.id)
    H.eq(t.track.find_exact(t.buf, L(2, 4)), nil)
  end,

  test_modify_sent_to_pending = function()
    local t = setup()
    local c = t.track.add(t.buf, L(2), "old")
    t.track.mark_sent(t.buf, { c.id }, "%17", "/tmp/out.md")
    local j = by_id(t, c.id)
    H.eq(j.status, "sent")
    H.eq(j.sent_to, "%17")
    H.eq(j.export_path, "/tmp/out.md")
    H.ok(j.sent_at, "sent_at 없음")
    t.track.modify(t.buf, c.id, "new")
    j = by_id(t, c.id)
    H.eq(j.status, "pending")
    H.eq(j.body, "new")
    H.eq(t.track.visible(t.buf)[1].comment.body, "new")
  end,

  test_reattach = function()
    local t = setup()
    local c = t.track.add(t.buf, L(2), "x")
    H.write(t.path, "changed\n" .. table.concat(LINES, "\n") .. "\n")
    reload(t)
    H.eq(by_id(t, c.id).status, "archived")
    t.track.reattach(t.buf, c.id, 6)
    local j = by_id(t, c.id)
    H.eq(j.status, "pending")
    H.eq(j.range, L(6))
    H.eq(j.quote, vim.api.nvim_buf_get_lines(t.buf, 5, 6, false)[1])
    local v = t.track.visible(t.buf)
    H.eq(#v, 1)
    H.eq(v[1].range, L(6))
  end,

  test_clear = function()
    local t = setup()
    t.track.add(t.buf, L(2), "a")
    t.track.add(t.buf, L(4, 5), "b")
    H.ok(#render_marks(t.buf) > 0, "표시 없음")
    t.track.clear(t.buf)
    H.eq(vim.uv.fs_stat(t.store.json_path(t.rp)), nil)
    H.eq(#render_marks(t.buf), 0)
    H.eq(#t.track.visible(t.buf), 0)
  end,

  test_range_from_visual_multibyte = function()
    local t = setup("가나다\nabc\n")
    vim.cmd("normal! gg0v2l\27")
    local r = t.track.range_from_visual(t.buf, "v")
    H.eq(r, { start_line = 1, start_col = 0, end_line = 1, end_col = 9 })
    local c = t.track.add(t.buf, r, "x")
    H.eq(by_id(t, c.id).quote, "가나다")
    vim.cmd("normal! ggVj\27")
    H.eq(t.track.range_from_visual(t.buf, "V"), L(1, 2))
  end,

  -- 수정된 버퍼에 attach: 디스크 기준 위치를 버퍼에 놓지 않고 보관
  test_attach_modified_buffer_archives = function()
    local t = setup()
    local c = t.track.add(t.buf, L(5), "x")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    t.track.attach(t.buf)
    H.eq(by_id(t, c.id).status, "archived")
    H.eq(#t.track.visible(t.buf), 0)
  end,

  -- 다른 파일로 쓰기(:w other, :saveas)는 이 파일 JSON 위치를 바꾸지 않음
  test_write_elsewhere_ignored = function()
    local t = setup()
    local c = t.track.add(t.buf, L(3), "x")
    local hash = t.store.read(t.rp).file_hash
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    local dir = vim.fn.fnamemodify(t.path, ":h")
    vim.cmd("silent write " .. vim.fn.fnameescape(dir .. "/other.txt"))
    t.track.on_write(t.buf)
    H.eq(by_id(t, c.id).range, L(3))
    H.eq(t.store.read(t.rp).file_hash, hash)
    vim.cmd("silent saveas " .. vim.fn.fnameescape(dir .. "/third.txt"))
    t.track.on_write(t.buf)
    H.eq(by_id(t, c.id).range, L(3))
    H.eq(t.track.path(t.buf), t.store.realpath(dir .. "/third.txt"))
    H.eq(#t.track.visible(t.buf), 0)
  end,

  -- 디스크가 외부 변경된(재로드 전) 버퍼에 첫 코멘트: dirty → 재로드 시 보관
  test_stale_buffer_first_comment_dirty = function()
    local t = setup()
    -- 크기 변경으로 stat 차이 보장
    H.write(t.path, "ins1\nins2\nins3\n" .. table.concat(LINES, "\n") .. "\n")
    local c = t.track.add(t.buf, L(5), "stale")
    H.eq(by_id(t, c.id).dirty, true)
    reload(t)
    H.eq(by_id(t, c.id).status, "archived")
    H.eq(#t.track.visible(t.buf), 0)
    -- reattach도 같은 판정
    H.write(t.path, "x\n" .. table.concat(LINES, "\n") .. "\n")
    t.track.reattach(t.buf, c.id, 2)
    H.eq(by_id(t, c.id).dirty, true)
  end,

  -- 다른 인스턴스가 저장하며 file_hash 갱신, 이 버퍼는 재로드 전: dirty → 재로드 시 보관
  test_stale_buffer_other_instance_saved_dirty = function()
    local t = setup()
    local keep = t.track.add(t.buf, L(1), "keep")
    H.write(t.path, "ins1\nins2\nins3\n" .. table.concat(LINES, "\n") .. "\n")
    t.store.update(t.rp, function(d)
      d.file_hash = t.store.file_hash(t.rp)
      for _, c in ipairs(d.comments) do
        c.range = L(4)
      end
    end)
    local c = t.track.add(t.buf, L(5), "stale")
    H.eq(by_id(t, c.id).dirty, true)
    reload(t)
    H.eq(by_id(t, c.id).status, "archived")
    local v = t.track.visible(t.buf)
    H.eq(#v, 1)
    H.eq(v[1].comment.id, keep.id)
    H.eq(v[1].range, L(4))
  end,

  -- 범위 끝 줄 삭제·바로 아래 줄 추가·끝의 빈 줄이 범위를 틀리게 만들지 않음
  test_tail_edits_keep_range = function()
    local t = setup("a1\na2\na3\na4\na5\n\na7\na8\na9\na10\n")
    local a = t.track.add(t.buf, L(2, 3), "a")
    local b = t.track.add(t.buf, L(5, 6), "b")
    local c = t.track.add(t.buf, L(8), "c")
    local d = t.track.add(t.buf, { start_line = 9, start_col = 1, end_line = 10, end_col = 2 }, "d")
    vim.cmd("silent 3delete")
    vim.cmd("normal! 7Gonew")
    vim.cmd("silent $delete")
    save(t)
    H.eq(by_id(t, a.id).range, L(2, 2))
    H.eq(by_id(t, b.id).range, L(4, 5))
    H.eq(by_id(t, c.id).range, L(7))
    H.eq(by_id(t, d.id).range, { start_line = 9, start_col = 1, end_line = 9, end_col = 2 })
  end,

  -- 손상 JSON 상태에서 원본 저장: JSON 삭제 대신 원본 바이트 보관
  test_corrupt_json_kept_on_write = function()
    local t = setup()
    t.track.add(t.buf, L(2), "keep me")
    local jp = t.store.json_path(t.rp)
    local raw = H.read(jp)
    local broken = raw:sub(1, #raw - 3)
    H.write(jp, broken)
    local notes = {}
    vim.notify = function(msg, level)
      notes[#notes + 1] = { msg = msg, level = level }
    end
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "z" })
    save(t)
    local bak = vim.fn.glob(jp .. ".corrupt-*", false, true)
    H.eq(#bak, 1)
    H.eq(H.read(bak[1]), broken)
    H.ok(notes[1] and notes[1].level == vim.log.levels.WARN, vim.inspect(notes))
  end,

  -- cpo+=+ 의 :w other (버퍼 unmodified 로 바뀜): BufWritePost 가 이 파일 JSON 위치를 바꾸지 않음
  test_write_other_cpo_plus_ignored = function()
    local t = setup("l1\nl2\ntarget\nl4\nl5\nl6\nl7\n")
    local c = t.track.add(t.buf, L(3), "c")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "new1", "new2" })
    local cpo = vim.o.cpoptions
    vim.o.cpoptions = cpo .. "+"
    local other = vim.fn.fnamemodify(t.path, ":h") .. "/other.txt"
    local ok, err = pcall(vim.cmd, "silent write " .. vim.fn.fnameescape(other))
    vim.o.cpoptions = cpo
    H.ok(ok, tostring(err))
    H.ok(not vim.bo[t.buf].modified, "cpo+ 로 modified 해제")
    H.eq(by_id(t, c.id).range, L(3))
    vim.cmd("silent edit!")
    local v = t.track.visible(t.buf)
    H.eq(#v, 1)
    H.eq(v[1].range, L(3))
    H.eq(vim.api.nvim_buf_get_lines(t.buf, 2, 3, false)[1], "target")
  end,

  -- NUL 바이트 포함 파일: 코멘트 추가 가능, 재로드 후 같은 해시로 유지
  test_nul_byte_file = function()
    local t = setup("a\0b\nline 2\n")
    local ok, err = pcall(t.track.add, t.buf, L(2), "nul")
    H.ok(ok, tostring(err))
    H.ok(t.store.read(t.rp).file_hash, "file_hash 기록")
    reload(t)
    H.eq(t.store.read(t.rp).comments[1].status, "pending")
    H.eq(#t.track.visible(t.buf), 1)
  end,
  -- 파일 변경 시 sent 는 삭제, pending 은 보관
  test_external_change_deletes_sent_keeps_pending = function()
    local t = setup()
    local p = t.track.add(t.buf, L(2), "pending")
    local sent = t.track.add(t.buf, L(5), "sent")
    t.track.mark_sent(t.buf, { sent.id }, "%17", "/tmp/out.md")
    local arch = t.track.add(t.buf, L(7), "old")
    t.store.update(t.rp, function(d)
      for _, c in ipairs(d.comments) do
        if c.id == arch.id then
          c.status = "archived"
        end
      end
    end)
    H.write(t.path, "changed\n" .. table.concat(LINES, "\n") .. "\n")
    local notes = {}
    vim.notify = function(msg, level)
      notes[#notes + 1] = { msg = msg, level = level }
    end
    reload(t)
    H.eq(by_id(t, p.id).status, "archived")
    H.eq(by_id(t, sent.id), nil)
    H.eq(by_id(t, arch.id).status, "archived")
    H.eq(#t.store.read(t.rp).comments, 2)
    H.eq(#notes, 1)
    H.eq(notes[1].msg, "annot: 전송된 코멘트 1개 정리")
    H.eq(notes[1].level, vim.log.levels.INFO)
  end,

  test_deleted_range_sent_removed = function()
    local t = setup()
    local c = t.track.add(t.buf, L(3, 4), "gone")
    local other = t.track.add(t.buf, L(6), "stay")
    t.track.mark_sent(t.buf, { c.id }, "%17", "/tmp/out.md")
    vim.cmd("silent 3,4delete")
    save(t)
    H.eq(by_id(t, c.id), nil)
    H.eq(by_id(t, other.id).status, "pending")
  end,

  test_unknown_sent_removed_on_hash_change = function()
    local t = setup()
    local mine = t.track.add(t.buf, L(2), "mine")
    local now = t.store.now()
    t.store.update(t.rp, function(d)
      table.insert(d.comments, {
        id = "X", range = L(5), quote = "line 5", context = "", body = "other",
        status = "sent", dirty = false, created_at = now, updated_at = now,
      })
    end)
    save(t)
    H.eq(by_id(t, "X").status, "sent")
    vim.api.nvim_buf_set_lines(t.buf, 0, 0, false, { "top" })
    save(t)
    H.eq(by_id(t, "X"), nil)
    H.eq(by_id(t, mine.id).status, "pending")
  end,

  test_last_sent_removed_deletes_json = function()
    local t = setup()
    local c = t.track.add(t.buf, L(2), "x")
    t.track.mark_sent(t.buf, { c.id }, "%17", "/tmp/out.md")
    H.write(t.path, "changed\n" .. table.concat(LINES, "\n") .. "\n")
    reload(t)
    H.eq(vim.uv.fs_stat(t.store.json_path(t.rp)), nil)
  end,
}
