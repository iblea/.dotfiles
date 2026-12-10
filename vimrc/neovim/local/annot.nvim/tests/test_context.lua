local H = require("tests.helpers")

-- 스크래치 버퍼 생성 (줄, filetype)
local function buf(lines, ft)
  H.reset()
  local b = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(b, 0, -1, false, lines)
  vim.bo[b].filetype = ft
  return b
end

return {
  test_markdown_heading = function()
    local b = buf({ "# A", "x", "## B", "```", "# not", "```", "y" }, "markdown")
    H.eq(require("annot.context").get(b, { start_line = 7, end_line = 7 }), "## B")
  end,
  test_markdown_no_heading = function()
    local b = buf({ "foo", "bar" }, "markdown")
    H.eq(require("annot.context").get(b, { start_line = 2, end_line = 2 }), "")
  end,
  test_lua_function = function()
    local b = buf({ "local function foo()", "  return 1", "end" }, "lua")
    H.eq(require("annot.context").get(b, { start_line = 2, end_line = 2 }), "foo")
  end,
  test_lua_skips_call = function()
    local b = buf({ "function M.bar()", "  x()", "end" }, "lua")
    H.eq(require("annot.context").get(b, { start_line = 2, start_col = 2, end_line = 2 }), "M.bar")
  end,
  test_c_declarator = function()
    local b = buf({ "int main(void) {", "  return 0;", "}" }, "c")
    H.eq(require("annot.context").get(b, { start_line = 2, end_line = 2 }), "main")
  end,
  test_no_parser = function()
    local b = buf({ "class A {}", "x" }, "java")
    H.eq(require("annot.context").get(b, { start_line = 2, end_line = 2 }), "")
    b = buf({ "hello" }, "text")
    H.eq(require("annot.context").get(b, { start_line = 1, end_line = 1 }), "")
  end,
}
