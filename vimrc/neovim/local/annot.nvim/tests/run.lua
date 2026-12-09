-- 테스트 러너: tests/test_*.lua 실행, arg[1]은 파일명 부분 문자열 필터

-- 사용자 tmux 보호 (tmux 안전장치)
vim.env.TMUX = nil
vim.env.TMUX_PANE = nil

local script = debug.getinfo(1, "S").source:sub(2)
local root = vim.fn.fnamemodify(script, ":p:h:h")
vim.opt.rtp:prepend(root)
package.path = root .. "/?.lua;" .. root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local filter = arg and arg[1] or nil
local pass, fail = 0, 0

local files = vim.fn.glob(root .. "/tests/test_*.lua", false, true)
table.sort(files)
for _, file in ipairs(files) do
  local name = vim.fn.fnamemodify(file, ":t:r")
  if not filter or filter == "" or name:find(filter, 1, true) then
    local ok, tests = pcall(dofile, file)
    if not ok then
      fail = fail + 1
      print(("FAIL %s (load): %s"):format(name, tostring(tests)))
    else
      local names = vim.tbl_keys(tests)
      table.sort(names)
      for _, tname in ipairs(names) do
        local tok, err = pcall(tests[tname])
        if tok then
          pass = pass + 1
        else
          fail = fail + 1
          print(("FAIL %s.%s: %s"):format(name, tname, tostring(err)))
        end
      end
    end
  end
end

print(("PASS %d FAIL %d"):format(pass, fail))
if fail > 0 then
  os.exit(1)
end
os.exit(0)
