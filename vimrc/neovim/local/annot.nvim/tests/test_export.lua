local H = require("tests.helpers")

local NOW = 1796000000
local SENT = os.date("%Y-%m-%d %H:%M:%S", NOW)
local STAMP = os.date("%Y%m%d-%H%M%S", NOW)

local function c(sl, el, quote, context, body)
  return { range = { start_line = sl, end_line = el }, quote = quote, context = context, body = body }
end

local function build(path, ft, comments)
  H.reset()
  return require("annot.export").build({ path = path, filetype = ft, comments = comments }, NOW)
end

local function lines(s)
  return vim.split(s, "\n", { plain = true })
end

return {
  test_markdown_format = function()
    local out = build("/p/plan.md", "markdown", { c(12, 14, "a\nb", "## 2. 저장", "본문") })
    H.eq(lines(out), {
      "# Review comments", "- File: /p/plan.md", "- Sent: " .. SENT, "",
      "## 1. L12-14 · § 2. 저장", "> a", "> b", "", "본문", "",
    })
  end,
  test_single_line_no_context = function()
    local out = build("/p/plan.md", "markdown", { c(30, 30, "x", "", "b") })
    H.ok(out:find("\n## 1. L30\n", 1, true), out)
  end,
  test_source_fence = function()
    local out = build("/p/A.java", "java", { c(1, 2, "int a;\nint b;", "foo", "b") })
    H.ok(out:find("## 1. L1-2 · foo\n```java\nint a;\nint b;\n```\n\nb\n", 1, true), out)
  end,
  test_empty_filetype_fence = function()
    local out = build("/p/x", "", { c(1, 1, "q", "", "b") })
    H.ok(out:find("\n```\nq\n```\n", 1, true), out)
  end,
  test_fence_grows = function()
    local out = build("/p/A.java", "java", { c(1, 1, "a ``` b", "", "b") })
    H.ok(out:find("\n````java\na ``` b\n````\n", 1, true), out)
  end,
  test_quote_truncate = function()
    local q = {}
    for i = 1, 12 do
      q[i] = "l" .. i
    end
    local out = build("/p/plan.md", "markdown", { c(1, 12, table.concat(q, "\n"), "", "b") })
    H.ok(out:find("> l5\n> …(2줄 생략)…\n> l8\n", 1, true), out)
    H.ok(not out:find("l6", 1, true) and not out:find("l7", 1, true), out)
    local src = build("/p/a.lua", "lua", { c(1, 12, table.concat(q, "\n"), "", "b") })
    H.ok(src:find("l5\n…(2줄 생략)…\nl8\n", 1, true), src)
  end,
  test_sorted = function()
    local out = build("/p/plan.md", "markdown", { c(40, 40, "x", "", "b40"), c(10, 10, "y", "", "b10") })
    H.ok(out:find("## 1. L10\n", 1, true), out)
    H.ok(out:find("## 2. L40\n", 1, true), out)
  end,
  test_write_name = function()
    local cfg = H.reset()
    local export = require("annot.export")
    local p1 = export.write("one", "/x/my plan.md", NOW)
    H.eq(p1, cfg.state_dir .. "/out/my_plan.md-" .. STAMP .. ".md")
    H.eq(H.read(p1), "one")
    local p2 = export.write("two", "/x/my plan.md", NOW)
    H.eq(p2, cfg.state_dir .. "/out/my_plan.md-" .. STAMP .. "-2.md")
    H.eq(H.read(p2), "two")
    H.eq(H.read(p1), "one")
  end,
}
