
if ! grep -q "$HOME/.local/bin" <<< "$PATH"; then
export PATH="$HOME/.local/bin:$PATH"
fi
if ! grep -q "$HOME/.dotfiles/bin" <<< "$PATH"; then
export PATH="$HOME/.dotfiles/bin:$PATH"
export PATH="$HOME/.dotfiles/bin/git:$PATH"
export PATH="$HOME/.dotfiles/bin/posix:$PATH"
fi
if [ -f $HOME/.envpath ]; then
  # . ~/.envpath
  source ~/.envpath
fi


if [ -n "$(command -v tmux)" ]; then
  # vscode terminal: 부모 tmux 세션에서 상속받은 환경변수 초기화
  if [[ "$TERM_PROGRAM" != "tmux" ]]; then
    unset TMUX
    # ssh_connection 또는 ssh_client 변수가 있을 경우 ssh 상태라고 간주함.
    if [ -n "$SSH_CONNECTION" ] || [ -n "$SSH_CLIENT" ]; then
      # vscode remote ssh 상태일 가능성을 배제할 수 없음.
      if [[ "$TERM_PROGRAM" = "vscode" ]]; then
        unset LC_TMUX
      else
        # /tmp/tmux socket 정리 (활성 세션이 없는 소켓만 제거, 백그라운드)
        {
          for _sock in /tmp/local-tmux-*-*.sock(N); do
            [ -e "$_sock" ] || continue
            [ -n "$LC_TMUX_SOCKET" ] && [ "$_sock" = "$LC_TMUX_SOCKET" ] && continue
            timeout 1 tmux -S "$_sock" list-sessions &>/dev/null && continue
            rm -f "$_sock"
          done
        } &!
      fi
    else
      # ssh 상태가 아닌 경우 정리
      unset LC_TMUX
    fi
  fi
  
  # auto start tmux
  if [ -n "$(which tmux)" ] && [ -z "$TMUX" ] && [ -z "$LC_TMUX" ] && [ -t 0 ] && [ -t 1 ]; then
    # env > /tmp/envprint.log
    # vscode shell integration cwd signal
    _tmux_extra_args=""
    if [ "$TERM_PROGRAM" = "vscode" ]; then
      export TERM_VSCODE=1
      printf '\e]633;A\a'
      printf '\e]633;P;Cwd=%s\a' "$PWD"
      printf '\e]633;B\a'
    fi
    export LC_TMUX=1
    _sname="st_$(basename "$SHELL")_$(date +%s)_$$"
    exec tmux -L "sock_${_sname}" -f "$HOME/.dotfiles/tmux/tmux.aiagent.conf" new-session -s "$_sname"
  fi
fi

# into /etc/zsh/zshrc (vscode terminal)
# # Useful support for interacting with Terminal.app or other terminal programs
# if [ -r "/etc/zsh/zshrc_$TERM_PROGRAM" ]; then
#     . "/etc/zsh/zshrc_$TERM_PROGRAM"
# else
#     . "/etc/zsh/zshrc_default"
# fi

# /etc/zsh/zshrc_default / zshrc_vscode
# source $HOME/.zshrc

# Enable Powerlevel10k instant prompt. Should stay close to the top of ~/.zshrc.
# Initialization code that may require console input (password prompts, [y/n]
# confirmations, etc.) must go above this block; everything else may go below.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
    source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

# If you come from bash you might have to change your $PATH.
# export PATH=$HOME/bin:/usr/local/bin:$PATH

# Path to your oh-my-zsh installation.
# need mkdir ~/.zsh
# ### install oh-my-zsh
# curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh | /bin/bash -
# mv ~/.oh-my-zsh ~/.zsh/
# ### install powerlevel10k (p10k)
# git clone --depth=1 https://github.com/romkatv/powerlevel10k.git $HOME/.zsh/.oh-my-zsh/custom/themes/powerlevel10k
export ZSH="$HOME/.zsh/.oh-my-zsh"
export TERM=xterm-256color


# zsh-syntax-highlighting plugin
if [ ! -d $ZSH/custom/plugins/zsh-syntax-highlighting/ ]; then
  git clone https://github.com/zsh-users/zsh-syntax-highlighting.git $ZSH/custom/plugins/zsh-syntax-highlighting
fi

# zsh-autosuggestions plugin
if [ ! -d $ZSH/custom/plugins/zsh-autosuggestions/ ]; then
  git clone https://github.com/zsh-users/zsh-autosuggestions $ZSH/custom/plugins/zsh-autosuggestions/
fi

if [ ! -d $ZSH/custom/plugins/git-open/ ]; then
  # git clone https://github.com/paulirish/git-open.git $ZSH/custom/plugins/git-open/
  git clone https://github.com/iblea/git-open.git $ZSH/custom/plugins/git-open/
fi




# Set name of the theme to load --- if set to "random", it will
# load a random theme each time oh-my-zsh is loaded, in which case,
# to know which specific one was loaded, run: echo $RANDOM_THEME
# See https://github.com/ohmyzsh/ohmyzsh/wiki/Themes
export ZSH_THEME="powerlevel10k/powerlevel10k"

# Set list of themes to pick from when loading at random
# Setting this variable when ZSH_THEME=random will cause zsh to load
# a theme from this variable instead of looking in $ZSH/themes/
# If set to an empty array, this variable will have no effect.
# ZSH_THEME_RANDOM_CANDIDATES=( "robbyrussell" "agnoster" )

# Uncomment the following line to use case-sensitive completion.
# CASE_SENSITIVE="true"

# Uncomment the following line to use hyphen-insensitive completion.
# Case-sensitive completion must be off. _ and - will be interchangeable.
# HYPHEN_INSENSITIVE="true"

# Uncomment one of the following lines to change the auto-update behavior
# zstyle ':omz:update' mode disabled  # disable automatic updates
# zstyle ':omz:update' mode auto      # update automatically without asking
# zstyle ':omz:update' mode reminder  # just remind me to update when it's time

# Uncomment the following line to change how often to auto-update (in days).
# zstyle ':omz:update' frequency 13

# Uncomment the following line if pasting URLs and other text is messed up.
# DISABLE_MAGIC_FUNCTIONS="true"

# Uncomment the following line to disable colors in ls.
# DISABLE_LS_COLORS="true"

# Uncomment the following line to disable auto-setting terminal title.
DISABLE_AUTO_TITLE="true"

if [ -n "$(command -v tmux)" ]; then
  # Claude Code 서브쉘에서 tmux pane option 설정
  if [[ -n "$AIAGENTCODE" ]] && [[ -n "$TMUX" ]]; then
    tmux set-option -p @is_aiagent_code 1 2>/dev/null
  fi
fi

# Uncomment the following line to enable command auto-correction.
# ENABLE_CORRECTION="true"

# Uncomment the following line to display red dots whilst waiting for completion.
# You can also set it to another string to have that shown instead of the default red dots.
# e.g. COMPLETION_WAITING_DOTS="%F{yellow}waiting...%f"
# Caution: this setting can cause issues with multiline prompts in zsh < 5.7.1 (see #5765)
# COMPLETION_WAITING_DOTS="true"

# Uncomment the following line if you want to disable marking untracked files
# under VCS as dirty. This makes repository status check for large repositories
# much, much faster.
# DISABLE_UNTRACKED_FILES_DIRTY="true"

# Uncomment the following line if you want to change the command execution time
# stamp shown in the history command output.
# You can set one of the optional three formats:
# "mm/dd/yyyy"|"dd.mm.yyyy"|"yyyy-mm-dd"
# or set a custom format using the strftime function format specifications,
# see 'man strftime' for details.
# HIST_STAMPS="mm/dd/yyyy"

# Would you like to use another custom folder than $ZSH/custom?
# ZSH_CUSTOM=/path/to/new-custom-folder

# Which plugins would you like to load?
# Standard plugins can be found in $ZSH/plugins/
# Custom plugins may be added to $ZSH_CUSTOM/plugins/
# Example format: plugins=(rails git textmate ruby lighthouse)
# Add wisely, as too many plugins slow down shell startup.


plugins=(
  "git"
  "git-open"
  "zsh-syntax-highlighting"
  "zsh-autosuggestions"
)


# User configuration

# export MANPATH="/usr/local/man:$MANPATH"

# You may need to manually set your language environment
# export LANG=en_US.UTF-8
if [ -z "$( locale -a 2>/dev/null | grep "${LC_ALL}" )" ]; then
  export LC_ALL=""
fi

# Preferred editor for local and remote sessions
# if [[ -n $SSH_CONNECTION ]]; then
#   export EDITOR='vim'
# else
#   export EDITOR='mvim'
# fi

# Compilation flags
# export ARCHFLAGS="-arch x86_64"

# Set personal aliases, overriding those provided by oh-my-zsh libs,
# plugins, and themes. Aliases can be placed here, though oh-my-zsh
# users are encouraged to define aliases within the ZSH_CUSTOM folder.
# For a full list of active aliases, run `alias`.
#
# Example aliases
# alias zshconfig="mate ~/.zshrc"
# alias ohmyzsh="mate ~/.oh-my-zsh"
# source ~/powerlevel10k/powerlevel10k.zsh-theme

# export setting
export HISTFILE="$HOME/.zsh/.zsh_history"
export LESS=-FRX

if [ -d /mnt/c/Users/ghkd0 ]; then
  export WINHOME=/mnt/c/Users/ghkd0
  export SSLKEYLOGFILE=$WINHOME/sslkeylog.log
else
  export SSLKEYLOGFILE=$HOME/sslkeylog.log
fi

GITSTATUS_CACHE_DIR="$HOME/.zsh/.gitstatus"
if [ ! -d "$GITSTATUS_CACHE_DIR" ]; then
  mkdir -p "$GITSTATUS_CACHE_DIR"
fi

# ruby
# export GEM_HOME=$HOME/gems
# export PATH=$HOME/gems/bin:$PATH


# setopt autolist
# setopt noautomenu


# git ssh (passwd modify user)
# git config --global core.sshCommand "ssh -i $HOME/.ssh/id_rsa -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no"
# gitssh_path=$HOME/.ssh/.gitssh.sh
#
# if [[ ! -f $gitssh_path ]]; then
#     touch $gitssh_path
#     echo -e "#/bin/bash" >> $gitssh_path
#     echo "" >> $gitssh_path
#     echo "ssh -F ~/.ssh/config -i ~/.ssh/id_rsa \$*" >> $gitssh_path
# fi
#
# if [[ ! -x $gitssh_path ]]; then
#     chmod 755 $gitssh_path
# fi

# export GIT_SSH=$gitssh_path
# GIT_SSH_COMMAND='ssh -i $HOME/.ssh/id_rsa -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no'

# oh-my-zsh options
DISABLE_MAGIC_FUNCTIONS=true

# oh-my-zsh
if ! (declare -f -F "is_plugin" > /dev/null); then
  source $ZSH/oh-my-zsh.sh
fi

# remove oh-my-zsh options variables
unset DISABLE_MAGIC_FUNCTIONS

# p10k
if [[ ! -v POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS ]]; then
  [[ -f ~/.zsh/.p10k.zsh ]] && source ~/.zsh/.p10k.zsh
  # [[ ! -f ~/.zsh/.p10k.zsh ]] || source ~/.zsh/.p10k.zsh
fi


if [ -d $HOME/.dotfiles/env_custom/ ]; then
  local files=( $(find $HOME/.dotfiles/env_custom/ -type f -not -name '.gitkeep' -not -name 'java.backup') )
  for file in $files; do
    . $file
  done
fi

ZOXIDE_PATH=$(command -v zoxide)
if [ -n "$ZOXIDE_PATH" ]; then
  export _ZO_DATA_DIR="$HOME/.local/share/zoxide"
  export _ZO_ECHO=1
  export _ZO_MAXAGE=10000
  if [ ! -d "$_ZO_DATA_DIR" ]; then
    mkdir -p "$_ZO_DATA_DIR"
  fi
  eval "$($ZOXIDE_PATH init zsh --cmd cd --hook prompt)"
fi
unset ZOXIDE_PATH

# ### install fd
# https://github.com/sharkdp/fd/releases
# wget --no-check-certificate -O fd_pkg.deb <url>
# sudo dpkg -i fd_pkg.deb && rm -f fd_pkg.deb
# curl -sL $(curl -s https://api.github.com/repos/sharkdp/fd/releases/latest | grep -o 'https://.*fd-musl_.*_arm64\.deb') -o fd-musl_arm64.deb
# curl -sL $(curl -s https://api.github.com/repos/sharkdp/fd/releases/latest | grep -o 'https://.*fd-musl_.*_amd64\.deb') -o fd-musl_amd64.deb
#
# ### install fzf
# git clone --depth 1 https://github.com/junegunn/fzf.git ~/.zsh/.fzf
# ~/.zsh/.fzf/install
# ---------
if [ "$(command -v fzf)" = "" ]; then
  if [ -d $HOME/.zsh/.fzf/ ]; then
    # if [[ ! "$PATH" == *${HOME}/.zsh/.fzf/bin* ]]; then fi
    if ! grep -q "$HOME/.zsh/.fzf/bin" <<< "$PATH"; then
      export PATH="$HOME/.zsh/.fzf/bin:$PATH"
    fi
  fi
fi
if [ -n "$(command -v fzf)" ]; then
  # export FZF_DEFAULT_OPTS='--color=bg+:#293739,bg:#1B1D1E,border:#808080,spinner:#E6DB74,hl:#7E8E91,fg:#F8F8F2,header:#7E8E91,info:#A6E22E,pointer:#A6E22E,marker:#F92672,fg+:#F8F8F2,prompt:#F92672,hl+:#F92672'
  export FZF_DEFAULT_OPTS='--color=bg+:#293739,bg:#1B1D1E,border:#808080,spinner:#E6DB74,hl:#F92672,fg:#F8F8F2,header:#7E8E91,info:#A6E22E,pointer:#A6E22E,marker:#F92672,fg+:#F8F8F2,prompt:#F92672,hl+:#F92672'
  # Auto-completion
  # ---------------
  if [ -d $HOME/.zsh/.fzf/ ]; then
    [[ $- == *i* ]] && source "$HOME/.zsh/.fzf/shell/completion.zsh" 2> /dev/null
    # Key bindings
    source "$HOME/.zsh/.fzf/shell/key-bindings.zsh"
  elif [ -d /opt/homebrew/ ]; then
    WHICH_CMD=$(/bin/bash -c "which which")
    fzf_bin_path=$($WHICH_CMD "fzf")
    fzf_sympath=$(greadlink -f $fzf_bin_path)
    fzf_realpath=$(dirname $(dirname $fzf_sympath))

    [[ $- == *i* ]] && source "$fzf_realpath/shell/completion.zsh" 2> /dev/null
    # Key bindings
    source "$fzf_realpath/shell/key-bindings.zsh"
  fi

  # fzf file search command
  # -----------------------
  if [ "$(command -v fd)" != "" ]; then
    # export FZF_DEFAULT_COMMAND='fd --type file --follow --hidden --no-ignore'
    # ignore binary file
    export FZF_DEFAULT_COMMAND='fd --type file --follow --hidden --no-ignore -X grep -lI .'
    # .git 디렉토리를 제외하고 검색
    # export FZF_DEFAULT_COMMAND='fd --type file --follow --hidden --no-ignore --exclude .git'
    # export FZF_DEFAULT_COMMAND='fd --type file --follow --hidden --no-ignore --color=always --exclude .git'
  else
    # export FZF_DEFAULT_COMMAND=''
    # export FZF_DEFAULT_COMMAND='find . -type f'
    # ignore binary file
    export FZF_DEFAULT_COMMAND='find . -type f -exec grep -lI . {} \;'
  fi
  export FZF_CTRL_T_COMMAND="$FZF_DEFAULT_COMMAND"
fi




# alias file
if ! (declare -f -F "fualias" > /dev/null); then
  if [ -f ~/.aliases ]; then
    . ~/.aliases
  fi
fi

# wgetrc - --no-check-certificate option default
if [ ! -f $HOME/.wgetrc ]; then
  echo "check_certificate = off" >> ~/.wgetrc
fi

if [ -n "$(command -v nvim)" ]; then
  local nvim_tmp=$(nvim -V1 -v | grep "\$VIM:" | awk -F '\\$VIM: ' '{ print $2 }')
  if [ -z "$nvim_tmp" ]; then
    nvim_tmp=$(echo "${nvim_tmp:1:$(expr ${#nvim_tmp} - 2)}")
    if [ -n "$nvim_tmp" ]; then
      export VIMPATH=$nvim_tmp
    fi
  fi
  nvim_tmp=$(echo "${nvim_tmp:1:$(expr ${#nvim_tmp} - 2)}")
  if [ -n "$nvim_tmp" ]; then
    export VIMPATH=$nvim_tmp
  fi
fi

# tmux 안(TERM=tmux-256color)에서도 셸 통합 표식 출력
export ENABLE_SHELL_INTEGRATION_WITH_TMUX=Yes
if [ -f "$HOME/.dotfiles/script/shell_integration.zsh" ]; then
  source "$HOME/.dotfiles/script/shell_integration.zsh"
else
  $HOME/.dotfiles/script/install_shell_integrated.sh
  if [ -f "$HOME/.dotfiles/script/shell_integration.zsh" ]; then
    source "$HOME/.dotfiles/script/shell_integration.zsh"
  fi
fi
# p10k가 C/D 표식을 직접 출력하는 경우 중복 출력 방지
if (( $+functions[p10k] )) && [[ "$POWERLEVEL9K_TERM_SHELL_INTEGRATION" == "true" ]]; then
  shell_integration_before_cmd_executes() { : }
  shell_integration_after_cmd_executes() { shell_integration_print_state_data }
fi


# bindkey
if [ -f "$HOME/.dotfiles/bindkey/bindkey.sh" ]; then
  source $HOME/.dotfiles/bindkey/bindkey.sh
fi
# M-h: 입력 중인 줄 보존(push-line) 후 ll 실행 (oh-my-zsh의 M-l -> ls 방식)
bindkey -s "\eh" "^q ll\n"
# 단독 입력된 UTF-8 continuation 바이트(0x80-0xBF) 무시
# (ESC/Alt 뒤 한글 입력 시 남는 깨진 바이트의 <ffffffff> 표시 방지)
_ignore-stray-byte() { }
zle -N _ignore-stray-byte
bindkey -R "\M-^@-\M-?" _ignore-stray-byte

# ssh-agent
if [ -f "$HOME/.dotfiles/script/ssh-agent-init.sh" ]; then
  source $HOME/.dotfiles/script/ssh-agent-init.sh
fi



bindkey -M menuselect '^M' .accept-line

setopt menu_complete
# zmodload -i zsh/complist
autoload predict-on
# predict-on
unsetopt menucomplete

export CLICOLOR=1


typeset -g GITSTATUS_NUM_THREADS=8


# ls, fg 및 관련 alias들을 히스토리에서 제외
# typeset -g HISTORY_IGNORE="(ls|ls *|ll|ll *|la|la *|l|l *|lea|lea *|fg|fg *)"

HISTORY_IGNORES=(
  '^l([[:space:]]*)?$'
  '^ls([[:space:]]*)?$'
  '^ll([[:space:]]*)?$'
  '^lea([[:space:]]*)?$'
  '^fg([[:space:]].*)?$'
)

zshaddhistory() {
  emulate -L zsh
  setopt extendedglob

  # [[ $1 != (ls[[:space:]]#|fg[[:space:]]#)$'\n' ]]
  local ls_pattern="ls[[:space:]]#"
  local fg_pattern="fg[[:space:]]#"
  local ignore_pattern="($ls_pattern|$fg_pattern)"

  # 명령어가 패턴과 일치하는지 확인
  # [[ $1 != ${ignore_pattern}$'\n' ]]

  cmd="$1"
  for ignore in "${HISTORY_IGNORES[@]}" ; do
    if [[ "${cmd%$'\n'}" =~ $ignore ]]; then
      return 1
    fi
  done
  return 0
}



autoload -Uz add-zsh-hook
_reset_mouse_mode() {
  [[ -t 1 && $TERM != dumb ]] || return   # 터미널 아니거나 dumb 터미널이면 스킵
  printf '\e[?1000l\e[?1002l\e[?1003l\e[?1006l'
}
add-zsh-hook precmd _reset_mouse_mode

