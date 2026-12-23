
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



# ~/.bashrc: executed by bash(1) for non-login shells.
# see /usr/share/doc/bash/examples/startup-files (in the package bash-doc)
# for examples

# If not running interactively, don't do anything
case $- in
    *i*) ;;
      *) return;;
esac

SHELL=/bin/bash
export SSLKEYLOGFILE=$HOME/sslkeylog.log

# don't put duplicate lines or lines starting with space in the history.
# See bash(1) for more options
HISTCONTROL=ignoreboth

# append to the history file, don't overwrite it
shopt -s histappend

# for setting history length see HISTSIZE and HISTFILESIZE in bash(1)
HISTSIZE=1000
HISTFILESIZE=2000

# check the window size after each command and, if necessary,
# update the values of LINES and COLUMNS.
shopt -s checkwinsize

# If set, the pattern "**" used in a pathname expansion context will
# match all files and zero or more directories and subdirectories.
#shopt -s globstar

# make less more friendly for non-text input files, see lesspipe(1)
[ -x /usr/bin/lesspipe ] && eval "$(SHELL=/bin/sh lesspipe)"

# set variable identifying the chroot you work in (used in the prompt below)
if [ -z "${debian_chroot:-}" ] && [ -r /etc/debian_chroot ]; then
    debian_chroot=$(cat /etc/debian_chroot)
fi

if [[ -n "$AIAGENTCODE" ]] && [[ -n "$TMUX" ]]; then
  tmux set-option -p @is_aiagent_code 1 2>/dev/null
fi


# set a fancy prompt (non-color, unless we know we "want" color)
case "$TERM" in
    xterm-color|*-256color) color_prompt=yes;;
esac

# uncomment for a colored prompt, if the terminal has the capability; turned
# off by default to not distract the user: the focus in a terminal window
# should be on the output of commands, not on the prompt
#force_color_prompt=yes

if [ -n "$force_color_prompt" ]; then
    if [ -x /usr/bin/tput ] && tput setaf 1 >&/dev/null; then
    # We have color support; assume it's compliant with Ecma-48
    # (ISO/IEC-6429). (Lack of such support is extremely rare, and such
    # a case would tend to support setf rather than setaf.)
    color_prompt=yes
    else
    color_prompt=
    fi
fi

if [ "$color_prompt" = yes ]; then
    if [ -d "/opt/homebrew/" ]; then
        PS1='\[\033[01;32m\]\u@macbook\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ '
    else
        PS1='${debian_chroot:+($debian_chroot)}\[\033[01;32m\]\u@\h\[\033[00m\]:\[\033[01;34m\]\w\[\033[00m\]\$ '
    fi
else
    if [ -d "/opt/homebrew/" ]; then
        PS1='\u@macbook:\w\$ '
    else
        PS1='${debian_chroot:+($debian_chroot)}\u@\h:\w\$ '
    fi
fi
unset color_prompt force_color_prompt

# If this is an xterm set the title to user@host:dir
case "$TERM" in
xterm*|rxvt*)
    PS1="\[\e]0;${debian_chroot:+($debian_chroot)}\u@\h: \w\a\]$PS1"
    ;;
*)
    ;;
esac

# enable color support of ls and also add handy aliases
if [ -x /usr/bin/dircolors ]; then
    test -r ~/.dircolors && eval "$(dircolors -b ~/.dircolors)" || eval "$(dircolors -b)"
    alias ls='ls --color=auto'
    #alias dir='dir --color=auto'
    #alias vdir='vdir --color=auto'

    alias grep='grep --color=auto'
    alias fgrep='fgrep --color=auto'
    alias egrep='egrep --color=auto'
fi

# colored GCC warnings and errors
#export GCC_COLORS='error=01;31:warning=01;35:note=01;36:caret=01;32:locus=01:quote=01'

# some more ls aliases
alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'

# Add an "alert" alias for long running commands.  Use like so:
#   sleep 10; alert
alias alert='notify-send --urgency=low -i "$([ $? = 0 ] && echo terminal || echo error)" "$(history|tail -n1|sed -e '\''s/^\s*[0-9]\+\s*//;s/[;&|]\s*alert$//'\'')"'

# enable programmable completion features (you don't need to enable
# this, if it's already enabled in /etc/bash.bashrc and /etc/profile
# sources /etc/bash.bashrc).
if ! shopt -oq posix; then
    if [ -f /usr/share/bash-completion/bash_completion ]; then
        . /usr/share/bash-completion/bash_completion
    elif [ -f /etc/bash_completion ]; then
        . /etc/bash_completion
    fi
fi

if [ -d $HOME/.dotfiles/env_custom/ ]; then
    files=( $(find $HOME/.dotfiles/env_custom/ -type f -not -name '.gitkeep') )
    for file in $files; do
        . $file
    done
    unset files
fi

export HISTORY_IGNORE='(l|ls|ll|lea|fg)'

ZOXIDE_PATH=$(command -v zoxide)
if [ -n "$ZOXIDE_PATH" ]; then
    export _ZO_DATA_DIR="$HOME/.local/share/zoxide"
    export _ZO_ECHO=1
    export _ZO_MAXAGE=10000
    if [ ! -d "$_ZO_DATA_DIR" ]; then
        mkdir -p "$_ZO_DATA_DIR"
    fi
    eval "$($ZOXIDE_PATH init bash --cmd cd --hook prompt)"
fi
unset ZOXIDE_PATH


# Alias definitions.
# You may want to put all your additions into a separate file like
# ~/.bash_aliases, instead of adding them here directly.
# See /usr/share/doc/bash-doc/examples in the bash-doc package.

if [ -f ~/.aliases ]; then
    . ~/.aliases
fi

# tmux 안(TERM=tmux-256color)에서도 셸 통합 표식 출력
export ENABLE_SHELL_INTEGRATION_WITH_TMUX=Yes
if [ -f "$HOME/.dotfiles/script/shell_integration.bash" ]; then
    source "$HOME/.dotfiles/script/shell_integration.bash"
else
    if [ -f "$HOME/.dotfiles/script/install_shell_integrated.sh" ]; then
        $HOME/.dotfiles/script/install_shell_integrated.sh
        if [ -f "$HOME/.dotfiles/script/shell_integration.bash" ]; then
            source "$HOME/.dotfiles/script/shell_integration.bash"
        fi
    fi
fi

# bindkey
if [ -f "$HOME/.dotfiles/bindkey/bindkey.sh" ]; then
    source $HOME/.dotfiles/bindkey/bindkey.sh
fi

# ssh-agent
if [ -f "$HOME/.dotfiles/script/ssh-agent-init.sh" ]; then
    source $HOME/.dotfiles/script/ssh-agent-init.sh
fi

if [ -n "$(command -v rbenv)"]; then
	eval "$(rbenv init - --no-rehash bash)"
fi

