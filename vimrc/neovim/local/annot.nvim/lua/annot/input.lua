-- 코멘트 입력 float
local M = {}

-- opts: { title, initial, on_save(text) }
function M.open(opts)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "acwrite"
  vim.bo[buf].filetype = "markdown"
  vim.bo[buf].bufhidden = "wipe"
  vim.api.nvim_buf_set_name(buf, "annot://comment/" .. buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(opts.initial or "", "\n", { plain = true }))
  vim.bo[buf].modified = false

  -- 화면 하단 배치
  local width = math.max(20, math.floor(vim.o.columns * 0.6))
  local height = math.min(8, math.max(3, vim.o.lines - 6))
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    title = " " .. (opts.title or "") .. " ",
    title_pos = "left",
    width = width,
    height = height,
    row = math.max(0, vim.o.lines - height - 4),
    col = math.floor((vim.o.columns - width) / 2),
  })
  vim.wo[win].wrap = true

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end

  -- 직전 저장 실패 여부 (실패 후 :q 는 E37 로 막아 본문 보존)
  local failed = false

  local function save(from_write)
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    vim.bo[buf].modified = false
    local ok, err = pcall(opts.on_save, text)
    failed = not ok
    if not ok then
      -- 창·본문 유지, 미저장 표시 후 에러 알림
      vim.bo[buf].modified = true
      vim.notify("annot: 코멘트 저장 실패, 입력창 유지 (:q! 로 버림): " .. tostring(err), vim.log.levels.ERROR)
      return
    end
    if from_write then
      -- :wq 가 이어서 창을 닫으므로 지연 닫기 (선행 닫기 시 마지막 창이 닫혀 종료됨)
      vim.schedule(close)
    else
      -- insert 모드 해제 후 닫기 (원래 창에 insert 모드 유출 방지)
      vim.cmd("stopinsert")
      close()
    end
  end

  local group = vim.api.nvim_create_augroup("annot_input_" .. buf, { clear = true })
  vim.api.nvim_create_autocmd("BufWriteCmd", {
    group = group,
    buffer = buf,
    callback = function()
      save(true)
    end,
  })
  -- :q 시 E37 방지 (저장 실패 직후는 제외)
  vim.api.nvim_create_autocmd("QuitPre", {
    group = group,
    buffer = buf,
    callback = function()
      if not failed then
        vim.bo[buf].modified = false
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    callback = function()
      vim.api.nvim_del_augroup_by_id(group)
    end,
  })

  vim.keymap.set({ "n", "i" }, "<C-s>", function()
    save(false)
  end, { buffer = buf, desc = "annot: 코멘트 저장" })
  vim.keymap.set("n", "q", close, { buffer = buf, nowait = true, desc = "annot: 취소" })

  return { buf = buf, win = win }
end

return M
