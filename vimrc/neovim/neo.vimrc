
" vim script lua embedded highlight
autocmd FileType vim lua vim.treesitter.start()
lua << EOF
vim.g.ts_highlight_lua = true
EOF
let g:vimsyn_embed = 'lPr'  " support embedded lua, python and ruby

" 구문 강조 사용
if has("syntax")
    syntax on
endif

set directory=.

lua << EOF
package.path = package.path .. ';' .. os.getenv("HOME") .. '/.dotfiles/vimrc/neovim/?.lua'
require('luainit')
EOF


if !empty(glob($HOME."/.dotfiles/vimrc/.vs.vimrc"))
	source $HOME/.dotfiles/vimrc/.vs.vimrc
endif

" winfixwidth/winfixheight 해제 후 창 크기 균등화 (.vs.vimrc의 <Leader>v override)
lua << EOF
vim.keymap.set({"n", "v"}, "<Leader>v", function()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    pcall(vim.api.nvim_set_option_value, "winfixwidth", false, { win = win })
    pcall(vim.api.nvim_set_option_value, "winfixheight", false, { win = win })
  end
  vim.cmd("wincmd =")
end, { desc = "Equalize window sizes (clear winfixwidth/height)" })
EOF

" :w!! sudo 저장 (nvim의 :! 은 tty가 없어 sudo -S 로 비밀번호 전달)
lua << EOF
vim.api.nvim_create_user_command("SudoWrite", function()
  local path = vim.fn.expand("%:p")
  if path == "" then
    vim.notify("SudoWrite: 파일 이름 없음", vim.log.levels.ERROR)
    return
  end
  local pw = vim.fn.inputsecret("[sudo] password: ")
  if pw == "" then
    return
  end
  -- 버퍼를 임시 파일에 저장 (fileformat/eol 보존, alternate 파일 유지)
  local tmp = vim.fn.tempname()
  vim.cmd("silent keepalt write! " .. vim.fn.fnameescape(tmp))
  -- stdin은 비밀번호 전용, 내용은 임시 파일에서 복사 (비밀번호가 파일에 섞이는 것 방지)
  local out = vim.fn.system({ "sudo", "-S", "-p", "", "cp", tmp, path }, pw .. "\n")
  vim.fn.delete(tmp)
  if vim.v.shell_error ~= 0 then
    vim.notify("SudoWrite 실패: " .. out, vim.log.levels.ERROR)
    return
  end
  -- 디스크 변경 경고(W11) 방지용 재로드, 읽기 불가 파일은 재로드 시 버퍼가 비므로 수정 플래그만 해제
  if vim.fn.filereadable(path) == 1 then
    vim.cmd("silent edit!")
  else
    vim.bo.modified = false
  end
end, { desc = "Write current buffer with sudo" })
EOF
cnoreabbrev <expr> w!! getcmdtype() == ":" && getcmdline() ==# "w!!" ? "SudoWrite" : "w!!"

if has("gui_running")
	source $HOME/.dotfiles/vimrc/gui.vimrc
	" lua require("gui_init")
	" set columns=120
	set sessionoptions+=winsize,winpos
endif

if isdirectory("/opt/homebrew/")
	set clipboard=unnamed
endif

let g:open_path = getcwd()
if fnamemodify(g:open_path, ':t') == '.git'
	let g:open_path = fnamemodify(g:open_path, ':h')
endif
if exists(":term")
	"set termsize=20x0
	"set termwinsize=20x0
	func! SPterm()
		:term
		call feedkeys("source ~/.zshrc\<CR>", 'n')
		" call feedkeys("\<c-w>\<c-p>\<c-w>\=5\<c-w>+", 'n')
	endfunc
	func! VSterm_cw()
		vert term
		call feedkeys("source ~/.zshrc\<CR>", 'n')
		" call feedkeys("\<c-w>\<c-p>\<c-w>\=30\<c-w>>", 'n')
	endfunc
	func! VSterm()
		vert term
		silent call feedkeys("cd ".g:open_path."\<CR>source ~/.zshrc\<CR>")
	endfunc

	nnoremap <silent> <c-n><c-y> <ESC>:silent call SPterm()<CR>
	nnoremap <silent> <c-n><c-t> <ESC>:silent call VSterm_cw()<CR>
	nnoremap <silent> \t <ESC>:silent call VSterm()<CR>
	tnoremap <C-@> <ESC>
	tnoremap <S-@> <Space>
	tnoremap <S-Space> <Space>
	tnoremap <c-g> <c-w><c-w>
	" tnoremap <c-f> <c-w><c-w>
	tnoremap <c-k> <c-\><c-n>
	tnoremap <c-x> <c-\><c-n>
	tnoremap <c-j> <c-w><c-p>
	tnoremap <c-l> <c-\><c-n><ESC>:suspend<CR>
	tnoremap <S-CR> \<CR>
	tnoremap <C-CR> \<CR>
	tnoremap <M-CR> \<CR>
	tnoremap <A-CR> \<CR>
	let COLORTERM = 'truecolor'
endif

function! Get_visual_selection()
    " Why is this not a built-in Vim script function?!
    let [lnum1, col1] = getpos("'<")[1:2]
    let [lnum2, col2] = getpos("'>")[1:2]
    let lines = getline(lnum1, lnum2)
    let lines[-1] = lines[-1][: col2 - (&selection == 'inclusive' ? 1 : 2)]
    let lines[0] = lines[0][col1 - 1:]
    return join(lines, "\n")
endfunction

" Find Word
" 오름차순 1,2,3,4,5
func! N_find_word_asc()
    let l:toplinenum=winsaveview().topline
    call feedkeys("*N\<ESC>:call winrestview({'topline' : ".l:toplinenum."})\<CR>:\<BS>", 'n')
    if has("clipboard")
        let @+ = expand('<cword>')
    endif
    let @" = expand('<cword>')
    let @/ = '\<'.expand('<cword>').'\>'
endfunc

" 내림차순 5,4,3,2,1
func! N_find_word_desc()
    let l:toplinenum=winsaveview().topline
    call feedkeys("#N\<ESC>:call winrestview({'topline' : ".l:toplinenum."})\<CR>:\<BS>", 'n')
    if has("clipboard")
        let @+ = expand('<cword>')
    endif
    let @" = expand('<cword>')
    let @/ = '\<'.expand('<cword>').'\>'
endfunc

func! V_find_word_asc()
    let l:newWord = Get_visual_selection()
    if has("nvim")
        let @+ = expand('<cword>')
    endif
    let l:newWord = substitute(l:newWord, "\\", "\\\\\\\\", "g")
    let @/ = l:newWord
endfunc

nnoremap <silent> # <ESC>:call N_find_word_asc()<CR>
vnoremap <silent> # <ESC>:call V_find_word_asc()<CR>
nnoremap <silent> * <ESC>:call N_find_word_desc()<CR>
nnoremap F <ESC>:call Prev_window()<CR>

inoremap <C-a> <HOME>
inoremap <C-d> <END>

func! Prev_window()
    let l:curnr=winnr()
    if l:curnr==1
        let l:curnr=winnr('$')
    else
        let l:curnr=l:curnr-1
    endif
    execute l:curnr." wincmd w"
endfunc

" get SynColor(SynGroup) in cursor
" call SynStack() or call SynGroup()
function! SynStackVim()
    if !exists("*synstack")
        return
    endif
    echo map(synstack(line('.'), col('.')), 'synIDattr(v:val, "name")')
endfunc

function! SynGroupVim()
    let l:s = synID(line('.'), col('.'), 1)
    echo synIDattr(l:s, 'name') . ' -> ' . synIDattr(synIDtrans(l:s), 'name')
endfun

func! WinEnterFunction()
    let l:dir = expand('%:p:h')
    let l:filename = expand('%:t')
    if l:dir =~# '^/private/var/folders/'
          \ || l:dir =~# '^/var/folders/'
          \ || l:dir =~# '^/tmp'
          \ || l:dir =~# '^/private/tmp'
          \ || l:dir =~# ('^' . expand('$HOME/.codex/editor'))
          \ || l:dir =~# ('^' . expand('$HOME/.claude/editor'))
          \ || l:dir =~# ('^' . expand('$HOME/.dotfiles/.tmp/note') . '\(/\|$\)')
        return
    endif
    if l:dir =~# '/\.local/share/nvim/leetcode'
        return
    endif
    " silent! execute 'cd' l:dir
    silent! execute 'cd' expand('%:p:h')
endfunc

if has("autocmd")
    au BufWinEnter,WinEnter * call WinEnterFunction()
	autocmd TermOpen * call s:TermOpenHandler()
endif

func! s:TermOpenHandler()
	let l:prev_ft = getbufvar(bufnr('#'), '&filetype')
	let l:cwd = getcwd()
	if l:prev_ft == 'gitcommit' && fnamemodify(l:cwd, ':t') == '.git'
		call feedkeys("cd ".shellescape(fnamemodify(l:cwd, ':h'))."\<CR>", 'n')
	endif
	startinsert
endfunc

iabbrev utk ultrathink
" iabbrev utk<Tab> ultrathink

nnoremap <silent> <Leader>q <ESC>:RenderMarkdown toggle<CR>

" TMUX_AIAGENT_IDE_NVIM=1 환경: 종료 명령 시 버퍼만 정리하고 nvim 유지
" save: w 계열 - 저장 후 정리, force: ! 계열 - 미저장 무시, all: a 계열 - 모든 창/버퍼 정리
if $TMUX_AIAGENT_IDE_NVIM == "1"
  function! s:ClaudeSmartQuit(save, force, all)
    if a:save
      if a:all
        execute a:force ? 'silent! wa!' : 'wa'
      else
        execute a:force ? 'silent! w!' : 'w'
      endif
    endif

    let l:wins = filter(nvim_list_wins(), {_, w -> nvim_win_get_config(w).relative == ""})
    if !a:all && len(l:wins) > 1
      execute a:force ? 'quit!' : 'quit'
      return
    endif

    if a:all && len(l:wins) > 1
      only!
    endif

    let l:bufs = filter(nvim_list_bufs(), {_, b -> getbufvar(b, "&buflisted") && bufname(b) != ""})
    if len(l:bufs) >= 1
      enew!
      let l:new_buf = bufnr('%')
      for b in nvim_list_bufs()
        if b != l:new_buf && buflisted(b)
          execute 'silent! bwipeout! ' . b
        endif
      endfor
    else
      quit!
    endif
  endfunction
  cnoreabbrev <expr> q getcmdtype() == ":" && getcmdline() ==# "q" ? "call <SID>ClaudeSmartQuit(0,0,0)" : "q"
  cnoreabbrev <expr> q! getcmdtype() == ":" && getcmdline() ==# "q!" ? "call <SID>ClaudeSmartQuit(0,1,0)" : "q!"
  cnoreabbrev <expr> wq getcmdtype() == ":" && getcmdline() ==# "wq" ? "call <SID>ClaudeSmartQuit(1,0,0)" : "wq"
  cnoreabbrev <expr> wq! getcmdtype() == ":" && getcmdline() ==# "wq!" ? "call <SID>ClaudeSmartQuit(1,1,0)" : "wq!"
  cnoreabbrev <expr> qa getcmdtype() == ":" && getcmdline() ==# "qa" ? "call <SID>ClaudeSmartQuit(0,0,1)" : "qa"
  cnoreabbrev <expr> qa! getcmdtype() == ":" && getcmdline() ==# "qa!" ? "call <SID>ClaudeSmartQuit(0,1,1)" : "qa!"
  cnoreabbrev <expr> wqa getcmdtype() == ":" && getcmdline() ==# "wqa" ? "call <SID>ClaudeSmartQuit(1,0,1)" : "wqa"
  cnoreabbrev <expr> wqa! getcmdtype() == ":" && getcmdline() ==# "wqa!" ? "call <SID>ClaudeSmartQuit(1,1,1)" : "wqa!"
endif

" AIAGENT_TMP_EDITOR=1: 자동 저장 후 exit code 10으로 종료
" AIAGENT_TMP_EDITOR=2: 전체 내용 클립보드 복사 후 exit code 10으로 강제종료
if $AIAGENT_TMP_EDITOR == "1" || $AIAGENT_TMP_EDITOR == "2"
  function! s:AiAgentQuit()
    if line('$') == 1 && getline(1) == ''
      cquit 11
    endif
    if $AIAGENT_TMP_EDITOR == "2"
      if !empty($LC_TMUX)
        " OSC52로 시스템 클립보드에 복사
        " lua vim.api.nvim_chan_send(2, string.format('\027]52;c;%s\027\\', vim.base64.encode(table.concat(vim.fn.getline(1, vim.fn.line('$')), '\n'))))
        call system('tmux set-buffer -- ' . shellescape(join(getline(1, '$'), "\n")))
      elseif has('mac')
        call system('pbcopy', join(getline(1, '$'), "\n"))
      else
        let @+ = join(getline(1, '$'), "\n")
      endif
      cquit 11
    endif
    w
    cquit 10
  endfunction
  " claude code tmux - ctrl+g external editor keybindings
  cnoreabbrev <expr> qr getcmdtype() == ":" && getcmdline() ==# "qr" ? "call <SID>AiAgentQuit()" : "qr"
  cnoreabbrev <expr> a getcmdtype() == ":" && getcmdline() ==# "a" ? "call <SID>AiAgentQuit()" : "a"
  function! s:SmartQuit()
    if tabpagenr('$') == 1 && winnr('$') == 1
      call s:AiAgentQuit()
    else
      q
    endif
  endfunction
  cnoremap <expr> <CR> getcmdtype() == ":" && getcmdline() ==# "q" ? "\<C-u>call <SID>SmartQuit()\<CR>" : "\<CR>"
endif

noremap <C-@> <ESC>
inoremap <C-@> <ESC>

noremap <C-Space> <ESC>
inoremap <C-Space> <ESC>

set mouse=
