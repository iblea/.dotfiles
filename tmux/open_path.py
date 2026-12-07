#!/usr/bin/env python3
# tmux copy-mode 커서 아래 파일 경로를 찾아 nvim으로 열기 (열 위치는 입력창으로 선택)
#   open_path.py <pane_id> [client]                  : 커서 위치 경로 해석 후 입력창 (후보가 여럿이면 메뉴 먼저)
#   open_path.py --pick <index> <pane_id> [client]   : 메뉴에서 고른 후보로 입력창
#   open_path.py --place                             : 입력창 응답대로 열기
#     번호 = 같은 window의 해당 고정 번호(@pane_slot) pane, 셸이 대기 중일 때만
#     j = 아래 분할, k = 오른쪽 분할, w = 현재 window 바로 다음 번호에 새 window, 빈 값 = j
#
# 줄이 잘린 경로 판정 순서
#   1. 커서 아래 OSC 8 file:// 하이퍼링크
#   2. 터미널(tmux)이 접은 줄: capture-pane -J 결과로 확정
#   3. 프로그램이 직접 개행한 줄: 앞뒤 줄 조각을 이어 붙인 후보 중 실제 파일만 채택,
#      여러 개면 "줄이 출력 폭 끝까지 찼는지"로 판정
#   4. 그래도 못 가리면 메뉴

import json
import os
import re
import shlex
import subprocess
import sys
import unicodedata
from collections import namedtuple
from urllib.parse import unquote, urlparse

Target = namedtuple("Target", "path line")
Decision = namedtuple("Decision", "action targets reason")
Logical = namedtuple("Logical", "text first last")

CONTEXT_ROWS = 30   # 커서 위아래로 읽을 줄 수
MAX_EXTEND = 4      # 위·아래로 이어 붙일 최대 줄 수
SLACK = 2           # "꽉 참" 판정 여유 칸 (넓은 문자·애매한 폭 문자)
GAP = 4             # 출력 폭 상한 추정치와의 허용 차이

SEPARATORS = frozenset(" \t`\"'<>|│┃║")
LEAD_STRIP = "([{<"
TRAIL_STRIP = ")]}>,;.!?:"
LINE_SUFFIX = re.compile(r":(\d+)(?:[-:,]\d+)?$")

FULL, NOT_FULL, UNKNOWN = "full", "not_full", "unknown"


# ---------- 문자 폭 ----------

def cell_width(ch):
    if unicodedata.combining(ch):
        return 0
    return 2 if unicodedata.east_asian_width(ch) in ("W", "F") else 1


def text_width(s):
    return sum(cell_width(c) for c in s)


def col_to_index(s, col):
    acc = 0
    for i, ch in enumerate(s):
        w = cell_width(ch)
        if acc + w > col:
            return i
        acc += w
    return None


# ---------- 토큰 / 경로 ----------

def is_sep(ch):
    return ch in SEPARATORS or ch.isspace()


def blank(s):
    return all(is_sep(c) for c in s)


def parse_target(token, cwd, home):
    s = token.lstrip(LEAD_STRIP).rstrip(TRAIL_STRIP)
    line = None
    m = LINE_SUFFIX.search(s)
    if m:
        line = int(m.group(1))
        s = s[:m.start()]
    if not s:
        return None
    if s == "~" or s.startswith("~/"):
        s = home + s[1:]
    return Target(os.path.normpath(os.path.join(cwd, s)), line)


def hyperlink_path(uri):
    if not uri:
        return None
    u = urlparse(uri)
    return unquote(u.path) if u.scheme == "file" else None


# ---------- 논리 줄 (터미널이 접은 줄 합치기) ----------

def _nonspace(s):
    return "".join(c for c in s if not c.isspace())


def _nth_nonspace_index(s, n):
    k = 0
    for i, c in enumerate(s):
        if not c.isspace():
            if k == n:
                return i
            k += 1
    return None


def build_logical(rows, joined):
    # -J 결과(joined)와 일반 캡처(rows)를 공백 제외 문자로 정렬
    # 반환: (논리 줄 목록, 행 -> (논리 줄 번호, 논리 줄 text 내 시작 위치))
    logicals, row_pos = [], {}
    r = 0
    for jl in joined:
        if r >= len(rows):
            break
        target = _nonspace(jl)
        first = r
        acc = _nonspace(rows[r])
        r += 1
        while len(acc) < len(target) and r < len(rows) and target.startswith(acc):
            acc += _nonspace(rows[r])
            r += 1
        if not target.startswith(acc):
            return _plain(rows)
        last = _nth_nonspace_index(jl, len(acc) - 1) if acc else None
        if acc == target:
            text = jl.rstrip()
        else:
            # 캡처 범위 끝에서 잘린 논리 줄
            text = "" if last is None else jl[:last + 1]
        li = len(logicals)
        logicals.append(Logical(text, first, r - 1))
        n = 0
        for k in range(first, r):
            idx = _nth_nonspace_index(text, n)
            if idx is not None and rows[k].strip():
                lead = len(rows[k]) - len(rows[k].lstrip())
                row_pos[k] = (li, idx - lead)
            n += len(_nonspace(rows[k]))
    if r < len(rows):
        return _plain(rows)
    return logicals, row_pos


def _plain(rows):
    logicals = [Logical(row.rstrip(), i, i) for i, row in enumerate(rows)]
    return logicals, {i: (i, 0) for i in range(len(rows))}


# ---------- 출력 폭 판정 (프로그램이 직접 개행한 줄) ----------

def _first_word_width(text):
    s = text.lstrip()
    end = 0
    while end < len(s) and not s[end].isspace():
        end += 1
    return text_width(s[:end])


def boundary_state(logicals, rows, upper):
    # logicals[upper]의 마지막 행이 출력 폭 끝까지 찼는지
    widths = [text_width(rows[lg.last].rstrip()) for lg in logicals]
    w = widths[upper]
    w_lo = max(widths)
    if w < w_lo - SLACK:
        return NOT_FULL
    # 다음 줄 첫 단어가 못 들어가서 넘어간 문장 줄 -> 출력 폭 상한
    bounds = []
    for i in range(len(logicals) - 1):
        if i == upper or not logicals[i].text.strip() or not logicals[i + 1].text.strip():
            continue
        ub = widths[i] + _first_word_width(logicals[i + 1].text)
        if ub >= w_lo:
            bounds.append(ub)
    if bounds and min(bounds) - w <= GAP:
        return FULL
    return UNKNOWN


# ---------- 후보 해석 ----------

def _token_bounds(text, i):
    if i is None or i >= len(text) or is_sep(text[i]):
        return None
    s = i
    while s > 0 and not is_sep(text[s - 1]):
        s -= 1
    e = i + 1
    while e < len(text) and not is_sep(text[e]):
        e += 1
    return s, e


def _cursor_token(logicals, row_pos, rows, cur_row, cur_col):
    if cur_row not in row_pos:
        return None
    li, off = row_pos[cur_row]
    ci = col_to_index(rows[cur_row], cur_col)
    if ci is None:
        return None
    b = _token_bounds(logicals[li].text, off + ci)
    return None if b is None else (li, b[0], b[1])


def _chain_up(logicals, li, start):
    ups = []
    if not blank(logicals[li].text[:start]):
        return ups
    j = li - 1
    while j >= 0 and len(ups) < MAX_EXTEND:
        t = logicals[j].text
        e = len(t)
        while e > 0 and is_sep(t[e - 1]):
            e -= 1
        if e == 0:
            break
        s = e
        while s > 0 and not is_sep(t[s - 1]):
            s -= 1
        ups.append((j, t[s:e]))
        if not blank(t[:s]):
            break
        j -= 1
    return ups


def _chain_down(logicals, li, end):
    downs = []
    if not blank(logicals[li].text[end:]):
        return downs
    j = li + 1
    while j < len(logicals) and len(downs) < MAX_EXTEND:
        t = logicals[j].text
        s = 0
        while s < len(t) and is_sep(t[s]):
            s += 1
        if s >= len(t):
            break
        e = s
        while e < len(t) and not is_sep(t[e]):
            e += 1
        downs.append((j, t[s:e]))
        if not blank(t[e:]):
            break
        j += 1
    return downs


def _same_file(a, b):
    try:
        return os.path.samefile(a, b)
    except OSError:
        return False


def resolve(rows, joined, cur_row, cur_col, cwd, home, hyperlink=""):
    logicals, row_pos = build_logical(rows, joined)
    tok = _cursor_token(logicals, row_pos, rows, cur_row, cur_col)

    link = hyperlink_path(hyperlink)
    if link and os.path.isfile(link):
        line = None
        if tok:
            t = parse_target(logicals[tok[0]].text[tok[1]:tok[2]], cwd, home)
            if t and os.path.basename(t.path) == os.path.basename(link):
                line = t.line
        return Decision("open", [Target(link, line)], "hyperlink")

    if tok is None:
        return Decision("none", [], "커서 아래에 경로가 없어")
    li, start, end = tok
    token = logicals[li].text[start:end]
    ups = _chain_up(logicals, li, start)
    downs = _chain_down(logicals, li, end)

    files = {}
    for u in range(len(ups) + 1):
        for d in range(len(downs) + 1):
            s = "".join(p for _, p in reversed(ups[:u])) + token + "".join(p for _, p in downs[:d])
            t = parse_target(s, cwd, home)
            if t and os.path.isfile(t.path):
                files[(u, d)] = t

    if not files:
        return Decision("none", [], "파일을 못 찾았어: " + token)
    uniq = []
    for key, t in files.items():
        if not any(_same_file(t.path, files[k].path) for k in uniq):
            uniq.append(key)
    if len(uniq) == 1:
        return Decision("open", [files[uniq[0]]], "")

    def status(u, d):
        chain = [j for j, _ in reversed(ups[:u])] + [li] + [j for j, _ in downs[:d]]
        marks = []
        for upper in chain[:-1]:
            st = boundary_state(logicals, rows, upper)
            marks.append({FULL: "ok", NOT_FULL: "bad", UNKNOWN: "unsure"}[st])
        if u < len(ups) and (u + 1, d) in files:
            st = boundary_state(logicals, rows, ups[u][0])
            marks.append({FULL: "bad", NOT_FULL: "ok", UNKNOWN: "unsure"}[st])
        if d < len(downs) and (u, d + 1) in files:
            st = boundary_state(logicals, rows, chain[-1])
            marks.append({FULL: "bad", NOT_FULL: "ok", UNKNOWN: "unsure"}[st])
        if "bad" in marks:
            return "bad"
        return "unsure" if "unsure" in marks else "ok"

    ranked = sorted(uniq, key=lambda k: ["ok", "unsure", "bad"].index(status(*k)))
    oks = [k for k in ranked if status(*k) == "ok"]
    if len(oks) == 1:
        return Decision("open", [files[oks[0]]], "")
    return Decision("menu", [files[k] for k in ranked], "후보가 여러 개야")


def locate_cursor_row(rows, guess, cursor_line):
    # copy-mode 진입 뒤 새 출력으로 좌표가 밀린 경우 보정
    want = cursor_line.rstrip()
    if 0 <= guess < len(rows) and rows[guess].rstrip() == want:
        return guess
    best = None
    for i, r in enumerate(rows):
        if r.rstrip() == want and (best is None or abs(i - guess) < abs(best - guess)):
            best = i
    return guess if best is None else best


# ---------- tmux 연동 ----------

Context = namedtuple("Context", "cwd rows joined cur_row cur_col link")

FIELDS = ["pane_mode", "copy_cursor_x", "copy_cursor_y", "scroll_position", "history_size", "pane_height",
          "pane_current_path", "copy_cursor_hyperlink", "copy_cursor_line"]

SHELLS = {"zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh", "csh", "nu", "xonsh"}


def tmux(*args):
    return subprocess.run(["tmux", *args], capture_output=True, text=True, check=True).stdout


def fmt_escape(s):
    return s.replace("#", "##")


def message(pane, text):
    target = ["-t", pane] if pane else []
    tmux("display-message", *target, "-d", "3000", fmt_escape("open_path: " + text))


def capture(pane, start, end, joined):
    out = tmux("capture-pane", "-p", *(["-J"] if joined else []), "-t", pane, "-S", str(start), "-E", str(end))
    return out[:-1].split("\n") if out.endswith("\n") else out.split("\n")


def git_root(cwd):
    try:
        p = subprocess.run(["git", "-C", cwd, "rev-parse", "--show-toplevel"],
                           capture_output=True, text=True, timeout=3)
    except (OSError, subprocess.SubprocessError):
        return None
    return p.stdout.strip() if p.returncode == 0 else None


def cursor_context(pane):
    # copy-mode 커서 주변 캡처, copy-mode가 아니면 None
    out = tmux("display-message", "-p", "-t", pane, "\t".join("#{%s}" % f for f in FIELDS))
    mode, cx, cy, sp, hs, ph, cwd, link, cline = out.rstrip("\n").split("\t", len(FIELDS) - 1)
    if mode != "copy-mode":
        return None
    row_abs = int(cy) - int(sp)
    start = max(row_abs - CONTEXT_ROWS, -int(hs))
    end = min(row_abs + CONTEXT_ROWS, int(ph) - 1)
    rows = capture(pane, start, end, joined=False)
    joined = capture(pane, start, end, joined=True)
    cur_row = locate_cursor_row(rows, row_abs - start, cline)
    return Context(cwd, rows, joined, cur_row, int(cx), link)


def resolve_context(ctx):
    # pane 작업 디렉터리 기준으로 못 찾으면 그 디렉터리의 git 루트 기준으로 재시도
    home = os.path.expanduser("~")
    d = resolve(ctx.rows, ctx.joined, ctx.cur_row, ctx.cur_col, ctx.cwd, home, ctx.link)
    if d.action != "none":
        return d
    root = git_root(ctx.cwd)
    if root and root != ctx.cwd:
        d2 = resolve(ctx.rows, ctx.joined, ctx.cur_row, ctx.cur_col, root, home, ctx.link)
        if d2.action != "none":
            return d2
    return d


def label(t):
    home = os.path.expanduser("~")
    p = "~" + t.path[len(home):] if t.path.startswith(home + "/") else t.path
    if len(p) > 70:
        p = "…" + p[-69:]
    return p + (f":{t.line}" if t.line else "")


def self_command(*args):
    # tmux 명령 문자열 안에 넣을 이 스크립트 실행 명령 ('/%는 따옴표·입력창 치환과 충돌)
    run = shlex.join([sys.executable, os.path.abspath(__file__), *args])
    if "'" in run:
        raise ValueError("스크립트 경로에 작은따옴표가 있어 tmux 명령을 만들 수 없어")
    return run


def show_menu(pane, client, targets):
    targets = targets[:9]
    tmux("set-option", "-p", "-t", pane, "@open_path_candidates", json.dumps([list(t) for t in targets]))
    args = ["display-menu", *(["-c", client] if client else []), "-t", pane, "-T", "open which file?",
            "-x", "P", "-y", "P"]
    for i, t in enumerate(targets):
        run = self_command("--pick", str(i), pane, *([client] if client else []))
        args += [fmt_escape(label(t)), str(i + 1), fmt_escape(f"run-shell -b '{run}'")]
    tmux(*args)


def ask_place(pane, client, cwd, t):
    # 열 위치 입력창: 번호 = 해당 pane(셸일 때만), j = 아래, k = 오른쪽, w = 다음 window, 빈 값 = j
    # 입력창 명령은 %1~%9를 응답으로 치환하므로 pane id(%5 등)는 넣지 않고 전역 옵션으로 전달
    tmux("set-option", "-g", "@open_path_pending",
         json.dumps({"pane": pane, "client": client, "cwd": cwd, "path": t.path, "line": t.line}))
    run = self_command("--place")
    if "%" in run:
        raise ValueError("스크립트 경로에 %가 있어 입력창 명령을 만들 수 없어")
    template = f'set-option -g @open_path_answer "%%%" ; run-shell -b \'{run}\''
    prompt = fmt_escape(label(t).replace(",", " ") + "  열 위치 [번호/j/k/w] (기본 j): ")
    tmux("command-prompt", *(["-t", client] if client else []), "-p", prompt, template)


def nvim_command(t):
    return shlex.join(["nvim", *([f"+{t.line}"] if t.line else []), "--", t.path])


def is_shell(command):
    name = os.path.basename(command.lstrip("-"))
    return name in SHELLS or name == os.path.basename(os.environ.get("SHELL", ""))


def open_in_pane(origin, slot, cmd):
    # 같은 window에서 고정 번호(@pane_slot)가 slot인 pane, 셸이 대기 중일 때만 명령 입력
    out = tmux("list-panes", "-t", origin, "-F", "#{pane_id}\t#{@pane_slot}\t#{pane_current_command}\t#{pane_in_mode}")
    for line in out.splitlines():
        pid, s, command, in_mode = line.split("\t")
        if s.isdigit() and int(s) == int(slot):
            break
    else:
        message(origin, f"{slot}번 pane이 없어서 안 열었어")
        return
    if not is_shell(command):
        message(origin, f"{slot}번 pane에서 {command} 실행 중이라 안 열었어")
        return
    if in_mode != "0":
        tmux("send-keys", "-t", pid, "-X", "cancel")
    tmux("send-keys", "-t", pid, "-l", cmd)
    tmux("send-keys", "-t", pid, "Enter")
    tmux("select-pane", "-t", pid)


def place():
    p = json.loads(tmux("show-options", "-g", "-v", "@open_path_pending"))
    answer = tmux("show-options", "-g", "-v", "@open_path_answer").strip()
    pane, cwd = p["pane"], p["cwd"]
    cmd = nvim_command(Target(p["path"], p["line"]))
    choice = answer or "j"
    if choice == "j":
        tmux("split-window", "-v", "-t", pane, "-c", cwd, cmd)
    elif choice == "k":
        tmux("split-window", "-h", "-t", pane, "-c", cwd, cmd)
    elif choice == "w":
        tmux("new-window", "-a", "-t", pane, "-c", cwd, cmd)
    elif choice.isdigit():
        open_in_pane(pane, choice, cmd)
    else:
        message(pane, f"잘못된 입력: {answer} (번호/j/k/w)")


def main(pane, client):
    ctx = cursor_context(pane)
    if ctx is None:
        message(pane, "copy-mode에서 커서를 경로 위에 두고 써")
        return
    d = resolve_context(ctx)
    if d.action == "open":
        ask_place(pane, client, ctx.cwd, d.targets[0])
    elif d.action == "menu":
        show_menu(pane, client, d.targets)
    else:
        message(pane, d.reason)


def pick(index, pane, client):
    data = tmux("show-options", "-p", "-v", "-t", pane, "@open_path_candidates")
    t = Target(*json.loads(data)[index])
    cwd = tmux("display-message", "-p", "-t", pane, "#{pane_current_path}").rstrip("\n")
    ask_place(pane, client, cwd, t)


if __name__ == "__main__":
    argv = sys.argv[1:]
    pane = None
    try:
        if argv == ["--place"]:
            place()
        elif argv[:1] == ["--pick"] and len(argv) in (3, 4):
            pane = argv[2]
            pick(int(argv[1]), pane, argv[3] if len(argv) == 4 else None)
        elif len(argv) in (1, 2) and not argv[0].startswith("-"):
            pane = argv[0]
            main(pane, argv[1] if len(argv) == 2 else None)
        else:
            sys.exit("usage: open_path.py <pane_id> [client] | --pick N <pane_id> [client] | --place")
    except Exception as e:  # run-shell 출력 대신 tmux 메시지로 표시
        message(pane, f"오류: {e}")
