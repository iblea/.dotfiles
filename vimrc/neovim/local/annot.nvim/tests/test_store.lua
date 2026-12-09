local H = require("tests.helpers")

local function setup_file(name, text)
  H.reset()
  local dir = H.tmpdir()
  local p = dir .. "/" .. name
  H.write(p, text or "a\nb\nc\n")
  local store = require("annot.store")
  return store, store.realpath(p), p, dir
end

local function mk(store, id, body)
  return {
    id = id,
    range = { start_line = 1, end_line = 2 },
    quote = "q",
    context = "",
    body = body or id,
    status = "pending",
    dirty = false,
    created_at = store.now(),
    updated_at = store.now(),
  }
end

local function ids(data)
  local r = {}
  for _, c in ipairs(data.comments) do
    r[#r + 1] = c.id
  end
  table.sort(r)
  return r
end

return {
  test_roundtrip = function()
    local store, rp = setup_file("a.md")
    local data = store.update(rp, function(d)
      table.insert(d.comments, mk(store, "x1"))
    end)
    local back = store.read(rp)
    H.eq(back, data, "read == update 결과")
    H.eq(back.version, 1)
    H.eq(back.path, rp)
    H.eq(back.comments[1].id, "x1")
  end,

  test_no_tmp_left = function()
    local store, rp = setup_file("a.md")
    store.update(rp, function(d)
      table.insert(d.comments, mk(store, "x1"))
    end)
    local dir = require("annot.config").get().state_dir
    H.eq(vim.fn.glob(dir .. "/*.tmp", false, true), {}, "tmp 파일 없음")
  end,

  test_merge_from_disk = function()
    local store, rp = setup_file("a.md")
    store.update(rp, function(d) table.insert(d.comments, mk(store, "A")) end)
    local d2 = store.update(rp, function(d) table.insert(d.comments, mk(store, "B")) end)
    H.eq(ids(d2), { "A", "B" })
    store.update(rp, function(d)
      for i, c in ipairs(d.comments) do
        if c.id == "A" then
          table.remove(d.comments, i)
          break
        end
      end
    end)
    local d3 = store.update(rp, function(d) table.insert(d.comments, mk(store, "C")) end)
    H.eq(ids(d3), { "B", "C" })
  end,

  test_delete_when_empty = function()
    local store, rp = setup_file("a.md")
    store.update(rp, function(d) table.insert(d.comments, mk(store, "A")) end)
    H.ok(vim.uv.fs_stat(store.json_path(rp)), "json 존재")
    local r = store.update(rp, function(d) d.comments = {} end)
    H.eq(r, nil)
    H.ok(not vim.uv.fs_stat(store.json_path(rp)), "json 삭제됨")
  end,

  test_write_failure_keeps_json = function()
    local store, rp = setup_file("a.md")
    store.update(rp, function(d) table.insert(d.comments, mk(store, "A")) end)
    local before = H.read(store.json_path(rp))
    local orig = vim.uv.fs_write
    vim.uv.fs_write = function(_, data) return #data - 1 end -- 짧은 쓰기 모사
    local ok = pcall(store.update, rp, function(d) table.insert(d.comments, mk(store, "B")) end)
    vim.uv.fs_write = orig
    H.ok(not ok, "에러 발생")
    H.eq(H.read(store.json_path(rp)), before, "기존 JSON 유지")
    local dir = require("annot.config").get().state_dir
    H.eq(vim.fn.glob(dir .. "/*.tmp", false, true), {}, "tmp 없음")
  end,

  test_json_path_symlink = function()
    local store, rp, p, dir = setup_file("a.md")
    local link = dir .. "/link.md"
    vim.uv.fs_symlink(p, link)
    H.eq(store.json_path(store.realpath(link)), store.json_path(rp))
  end,

  test_file_hash = function()
    local store, _, _, dir = setup_file("a.md")
    H.write(dir .. "/1", "a\n")
    H.write(dir .. "/2", "a\n")
    H.write(dir .. "/3", "a\r\n")
    local h1, h2, h3 = store.file_hash(dir .. "/1"), store.file_hash(dir .. "/2"), store.file_hash(dir .. "/3")
    H.ok(h1 and h1 == h2, "같은 내용 같은 해시")
    H.ok(h1 ~= h3, "CRLF 다른 해시")
    H.eq(store.file_hash(dir .. "/none"), nil)
  end,

  test_list_all = function()
    local store, rp1 = setup_file("a.md")
    local dir = H.tmpdir()
    H.write(dir .. "/b.md", "x\n")
    local rp2 = store.realpath(dir .. "/b.md")
    store.update(rp1, function(d) table.insert(d.comments, mk(store, "A")) end)
    store.update(rp2, function(d) table.insert(d.comments, mk(store, "B")) end)
    local all = store.list_all()
    H.eq(#all, 2)
    local paths = { all[1].path, all[2].path }
    table.sort(paths)
    local exp = { rp1, rp2 }
    table.sort(exp)
    H.eq(paths, exp)
  end,

  test_is_prose = function()
    H.reset()
    local c = require("annot.config")
    H.ok(c.is_prose("markdown") and c.is_prose("text") and c.is_prose(""), "prose")
    H.ok(not c.is_prose("java") and not c.is_prose("cpp"), "code")
  end,
}
