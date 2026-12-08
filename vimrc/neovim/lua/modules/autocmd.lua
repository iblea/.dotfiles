local api = vim.api
local cmd = vim.cmd
local augroup = api.nvim_create_augroup
local autocmd = api.nvim_create_autocmd


local function set_ft_option(ft, option, value)
  vim.api.nvim_create_autocmd("FileType", {
    pattern = ft,
    -- group = vim.api.nvim_create_augroup('FtOptions', {}),
    -- desc = ('set option "%s" to "%s" for this filetype'):format(option, value),
    callback = function()
      vim.opt_local[option] = value
    end
  })
end


local function set_ft_tabsize_2(ft)
  vim.api.nvim_create_autocmd("FileType", {
    pattern = ft,
    -- group = vim.api.nvim_create_augroup('FtOptions', {}),
    -- desc = ('set option "%s" to "%s" for this filetype'):format(option, value),
    callback = function()
      vim.opt_local['tabstop'] = 2
      vim.opt_local['shiftwidth'] = 2
      vim.opt_local['softtabstop'] = 2
    end
  })
end



-- expand tab
set_ft_option({'lua', 'python'}, 'expandtab', true)

-- tab size 2
set_ft_tabsize_2({'lua'})

-- comment
set_ft_option({'python'}, 'commentstring', '# %s')
set_ft_option({'lua'}, 'commentstring', '-- %s')

-- 원래 [[, ]](ftplugin 재정의 포함)는 [x, ]x로 이동, [[, ]]는 [m, ]m(메서드 이동)으로 대체
-- markdown은 [[, ]] 헤더 이동 유지
local bracket_jump_desc = "BracketMethodJump"
autocmd("FileType", {
  group = augroup("BracketMethodJump", { clear = true }),
  callback = function(args)
    local buf = args.buf
    for _, keys in ipairs({ { "[[", "[x", "[m" }, { "]]", "]x", "]m" } }) do
      local orig, moved, method = keys[1], keys[2], keys[3]
      for _, mode in ipairs({ "n", "x", "o" }) do
        -- ftplugin 버퍼 로컬 매핑은 복제, 없으면 vim 기본 동작 연결 (직접 건 매핑은 제외, :e 재로드 대비)
        local m = vim.fn.maparg(orig, mode, false, true)
        if m.buffer == 1 and m.desc ~= bracket_jump_desc then
          m.lhs, m.lhsraw, m.lhsrawalt = moved, moved, nil
          vim.fn.mapset(mode, false, m)
        else
          vim.keymap.set(mode, moved, orig, { buffer = buf })
        end
        -- remap 사용 이유: python 등 ftplugin이 재정의한 버퍼 로컬 [m, ]m 호출
        if args.match ~= "markdown" then
          vim.keymap.set(mode, orig, method, { buffer = buf, remap = true, desc = bracket_jump_desc })
        end
      end
    end
  end,
})


