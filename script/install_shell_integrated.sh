#!/bin/bash

curpath=$(dirname "$(realpath $0)")
cd "$curpath"

# 원본의 iterm 변수·함수명을 일반 이름으로 치환
rename() {
    sed -E \
        -e 's/ITERM_(ENABLE_)?SHELL_INTEGRATION/\1SHELL_INTEGRATION/g' \
        -e 's/ITERM2?_/SHELL_INTEGRATION_/g' \
        -e 's/iterm2_/shell_integration_/g' \
        -e 's/iTerm2 Shell Integration not installed/Shell Integration not installed/' \
        "$1"
}

for sh in bash zsh; do
    tmp="${curpath}/shell_integration.${sh}.tmp"
    if curl -sfL "https://iterm2.com/shell_integration/${sh}" -o "$tmp"; then
        rename "$tmp" > "${curpath}/shell_integration.${sh}"
    fi
    rm -f "$tmp"
done
