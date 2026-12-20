#!/bin/sh
# Inject ~/.dotfiles/prompt/global_prompt.md on Antigravity SessionStart.
set -eu

PROMPT_PATH="${HOME}/.dotfiles/prompt/global_prompt.md"

# Drain stdin so the hook runner does not hit a broken pipe.
cat >/dev/null

if [ "${AGY_NO_GLOBAL_PROMPT:-}" = "1" ]; then
  printf '{}\n'
  exit 0
fi

if [ ! -f "$PROMPT_PATH" ] || [ ! -r "$PROMPT_PATH" ]; then
  printf '{}\n'
  exit 0
fi

if command -v jq >/dev/null 2>&1; then
  if jq -Rsc '
    if test("[^[:space:]]") then
      {injectSteps: [{systemMessage: {systemMessage: .}}]}
    else
      {}
    end
  ' "$PROMPT_PATH" 2>/dev/null; then
    exit 0
  fi
fi

nl_count=$(($(wc -l < "$PROMPT_PATH")))

LC_ALL=C awk -v nl="$nl_count" '
function emit_escaped(s,    i, n, ch, buf) {
  n = length(s)
  buf = ""
  for (i = 1; i <= n; i++) {
    ch = substr(s, i, 1)
    buf = buf ((ch in ctrl) ? ctrl[ch] : ch)
    if (length(buf) >= 512) {
      printf "%s", buf
      buf = ""
    }
  }
  if (buf != "") {
    printf "%s", buf
  }
}
BEGIN {
  for (i = 1; i < 32; i++) {
    ctrl[sprintf("%c", i)] = sprintf("\\u%04x", i)
  }
  ctrl[sprintf("%c", 8)] = "\\b"
  ctrl[sprintf("%c", 9)] = "\\t"
  ctrl[sprintf("%c", 10)] = "\\n"
  ctrl[sprintf("%c", 12)] = "\\f"
  ctrl[sprintf("%c", 13)] = "\\r"
  ctrl["\""] = "\\\""
  ctrl["\\"] = "\\\\"
  non_ws = "[^ \t\r\f" sprintf("%c", 11) "]"
  started = 0
}
{
  if (!started) {
    if ($0 ~ non_ws) {
      started = 1
      printf "{\"injectSteps\":[{\"systemMessage\":{\"systemMessage\":\""
      for (k = 1; k < NR; k++) {
        emit_escaped(leading[k])
        printf "\\n"
        delete leading[k]
      }
      emit_escaped($0)
    } else {
      leading[NR] = $0
    }
    next
  }
  printf "\\n"
  emit_escaped($0)
}
END {
  if (!started) {
    print "{}"
    exit
  }
  if (NR == nl) {
    printf "\\n"
  }
  print "\"}}]}"
}
' "$PROMPT_PATH"
