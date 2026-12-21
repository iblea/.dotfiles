#!/bin/bash

curpath="$(pwd)"

script_path=$(dirname "$(realpath "${BASH_SOURCE[0]}")")


echo "This script overwrite agnets file."
echo "so backup your file first if needed."
echo "WARNING: ~/.claude/ , ~/.antigravity 와 같이 에이전트 설정 경로에 위치한 상태에서 프롬프트를 실행시키십시오."
printf "continue? (y/n): "
stty -echo -icanon 2>/dev/null
answer=$(dd bs=1 count=1 2>/dev/null)
stty echo 2>/dev/null
echo
if [[ "$answer" = "Y" ]]; then
  answer="y"
fi
if [[ "$answer" != "y" ]]; then
  exit 1
fi



ln -s "$HOME/.dotfiles/aiagents/gemini/config/hooks.json" "$curpath/config/hooks.json"
# ln -s "$HOME/.dotfiles/aiagents/gemini/config/mcp_config.json" "$curpath/config/mcp_config.json"
ln -s "$HOME/.dotfiles/aiagents/gemini/cli/keybindings.json" "$curpath/cli/keybindings.json"
ln -s "$HOME/.dotfiles/aiagents/gemini/cli/themes" "$curpath/cli/themes"
# ln -s "$HOME/.dotfiles/aiagents/gemini/statusline-command.sh"

ln -s "$HOME/.dotfiles/prompt/agents"
ln -s "$HOME/.dotfiles/prompt/skills"

echo
echo
echo "If you want to copy setting file, execute below command."
echo "cp -r $script_path/cli/settings.json ./cli"
echo "vimdiff $script_path/cli/settings.json ./cli/settings.json"
echo
echo "If you want to copy mcp file, execute below command."
echo "cp -r $script_path/config/mcp_config.json ./config"
echo "vimdiff $script_path/config/mcp_config.json ./config/mcp_config.json"
echo
echo "done!"

