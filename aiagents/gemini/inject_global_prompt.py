#!/usr/bin/env python3
"""Inject ~/.dotfiles/prompt/global_prompt.md on Antigravity SessionStart."""

import json
import sys
from pathlib import Path

PROMPT_PATH = Path.home() / ".dotfiles" / "prompt" / "global_prompt.md"


def main() -> int:
    # Drain stdin so the hook runner does not hit a broken pipe.
    sys.stdin.read()

    try:
        content = PROMPT_PATH.read_text(encoding="utf-8")
    except OSError:
        print("{}")
        return 0

    if not content.strip():
        print("{}")
        return 0

    payload = {
        "injectSteps": [
            {
                "systemMessage": {
                    "systemMessage": content,
                }
            }
        ]
    }
    print(json.dumps(payload, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
