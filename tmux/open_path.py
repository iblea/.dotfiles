#!/usr/bin/env python3
# tmux copy-mode 커서 아래 파일 경로를 찾아 nvim으로 열기 (열 위치는 입력창으로 선택)
#   open_path.py <pane_id> [client]                  : 커서 위치 경로 해석 후 입력창 (후보가 여럿이면 메뉴 먼저)
#   open_path.py --pick <index> <pane_id> [client]   : 메뉴에서 고른 후보로 입력창
#   open_path.py --place                             : 입력창 응답대로 열기
#   open_path.py --retry                             : 못 찾은 경로를 입력받은 pane 번호의 작업 디렉터리 기준으로 재시도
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
MAX_WORDS = 3       # 공백을 넘어 한쪽으로 붙일 최대 단어 수
JOINS = ("", " ")   # 줄 경계 이음: 그대로 / 공백 자리에서 줄바꿈된 경우 공백 복원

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


def _left_spans(text, start):
    # start에서 왼쪽으로 공백만 사이에 둔 단어를 하나씩 더 붙인 시작 위치들
    res, s = [], start
    while len(res) < MAX_WORDS:
        g = s
        while g > 0 and text[g - 1] in " \t":
            g -= 1
        if g == s or g == 0 or is_sep(text[g - 1]):
            break
        w = g
        while w > 0 and not is_sep(text[w - 1]):
            w -= 1
        res.append(w)
        s = w
    return res


def _right_spans(text, end):
    # end에서 오른쪽으로 공백만 사이에 둔 단어를 하나씩 더 붙인 끝 위치들
    res, e = [], end
    while len(res) < MAX_WORDS:
        g = e
        while g < len(text) and text[g] in " \t":
            g += 1
        if g == e or g >= len(text) or is_sep(text[g]):
            break
        w = g
        while w < len(text) and not is_sep(text[w]):
            w += 1
        res.append(w)
        e = w
    return res


def _tail_options(t):
    # 위 줄 끝 조각 후보 [(시작 위치, 조각)]: 마지막 단어부터 공백 넘어 확장
    e = len(t)
    while e > 0 and is_sep(t[e - 1]):
        e -= 1
    if e == 0:
        return []
    s = e
    while s > 0 and not is_sep(t[s - 1]):
        s -= 1
    return [(st, t[st:e]) for st in [s] + _left_spans(t, s)]


def _head_options(t):
    # 아래 줄 첫 조각 후보 [(끝 위치, 조각)]: 첫 단어부터 공백 넘어 확장
    s = 0
    while s < len(t) and is_sep(t[s]):
        s += 1
    if s >= len(t):
        return []
    e = s
    while e < len(t) and not is_sep(t[e]):
        e += 1
    return [(en, t[s:en]) for en in [e] + _right_spans(t, e)]


def _dir_ok(s, cwd, home):
    # 완성된 디렉터리 부분(마지막 '/' 앞)이 실제로 있어야 뒤에 더 붙일 의미가 있음
    p = s.lstrip(LEAD_STRIP)
    k = p.rfind("/")
    if k <= 0:
        return True
    d = p[:k]
    if d == "~" or d.startswith("~/"):
        d = home + d[1:]
    return os.path.isdir(os.path.join(cwd, d))


def _up_chains(logicals, li, start):
    # 위 줄로 이어 붙이는 경우들 [(key, 앞에 붙일 문자열)], key = ((줄, 시작, 이음), ...) 가까운 줄부터
    out = [((), "")]
    if not blank(logicals[li].text[:start]):
        return out

    def rec(j, key, prefix):
        if j < 0 or len(key) >= MAX_EXTEND:
            return
        t = logicals[j].text
        for st, piece in _tail_options(t):
            for join in JOINS:
                k, p = key + ((j, st, join),), piece + join + prefix
                out.append((k, p))
                if blank(t[:st]):
                    rec(j - 1, k, p)

    rec(li - 1, (), "")
    return out


def _down_chains(logicals, li, end, base, cwd, home):
    # 아래 줄로 이어 붙이는 경우들 [(key, 완성 문자열)], 없는 디렉터리로 가는 가지는 버림
    out = [((), base)]
    if not blank(logicals[li].text[end:]):
        return out

    def rec(j, key, s):
        if j >= len(logicals) or len(key) >= MAX_EXTEND:
            return
        t = logicals[j].text
        for en, piece in _head_options(t):
            for join in JOINS:
                s2 = s + join + piece
                if not _dir_ok(s2, cwd, home):
                    continue
                k = key + ((j, en, join),)
                out.append((k, s2))
                if blank(t[en:]):
                    rec(j + 1, k, s2)

    rec(li + 1, (), base)
    return out


def _boundary(logicals, rows, upper, join):
    # logicals[upper]와 다음 줄 사이가 줄바꿈(잘림)인지
    #   이음 없음: 출력 폭 끝까지 찼는지 / 공백 이음: 다음 단어가 못 들어가서 넘어갔는지
    if join == "":
        return boundary_state(logicals, rows, upper)
    widths = [text_width(rows[lg.last].rstrip()) for lg in logicals]
    fw = _first_word_width(logicals[upper + 1].text)
    return FULL if widths[upper] + 1 + fw > max(widths) else NOT_FULL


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
    text = logicals[li].text
    token = text[start:end]

    # key = (같은 줄 시작, 같은 줄 끝, 위 줄 이음, 아래 줄 이음)
    files, seen = {}, {}
    for cs in [start] + _left_spans(text, start):
        for upk, prefix in _up_chains(logicals, li, cs):
            for ce in [end] + _right_spans(text, end):
                base = prefix + text[cs:ce]
                if not _dir_ok(base, cwd, home):
                    break  # 오른쪽 단어를 더 붙여도 디렉터리 부분은 그대로
                for dnk, s in _down_chains(logicals, li, ce, base, cwd, home):
                    if s not in seen:
                        t = parse_target(s, cwd, home)
                        seen[s] = t if t and os.path.isfile(t.path) else None
                    if seen[s]:
                        files[(cs, ce, upk, dnk)] = seen[s]

    if not files:
        return Decision("missing", [], "파일을 못 찾았어: " + token)
    uniq = []
    for key, t in files.items():
        if not any(_same_file(t.path, files[k].path) for k in uniq):
            uniq.append(key)
    if len(uniq) == 1:
        return Decision("open", [files[uniq[0]]], "")

    def extension(key, side):
        # key를 위/아래로 한 줄 더 이은 파일 후보의 마지막 이음
        cs, ce, upk, dnk = key
        for k in files:
            if k[:2] != (cs, ce):
                continue
            if side == "up" and k[3] == dnk and len(k[2]) == len(upk) + 1 and k[2][:len(upk)] == upk:
                return k[2][-1]
            if side == "down" and k[2] == upk and len(k[3]) == len(dnk) + 1 and k[3][:len(dnk)] == dnk:
                return k[3][-1]
        return None

    inner = {FULL: "ok", NOT_FULL: "bad", UNKNOWN: "unsure"}
    outer = {FULL: "bad", NOT_FULL: "ok", UNKNOWN: "unsure"}

    def status(key):
        _, _, upk, dnk = key
        marks = [inner[_boundary(logicals, rows, j, join)] for j, _, join in upk]
        marks += [inner[_boundary(logicals, rows, j - 1, join)] for j, _, join in dnk]
        ext = extension(key, "up")
        if ext:
            marks.append(outer[_boundary(logicals, rows, ext[0], ext[2])])
        ext = extension(key, "down")
        if ext:
            marks.append(outer[_boundary(logicals, rows, ext[0] - 1, ext[2])])
        if "bad" in marks:
            return "bad"
        return "unsure" if "unsure" in marks else "ok"

    ranked = sorted(uniq, key=lambda k: ["ok", "unsure", "bad"].index(status(k)))
    oks = [k for k in ranked if status(k) == "ok"]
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
    p = subprocess.run(["tmux", *args], capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError(f"tmux {' '.join(args[:3])} 실패: {p.stderr.strip() or p.returncode}")
    return p.stdout


def fmt_escape(s):
    return s.replace("#", "##")


def message(pane, text):
    # display-message는 메시지에 format과 strftime을 적용하므로 #와 % 보존 처리
    target = ["-t", pane] if pane else []
    tmux("display-message", *target, "-d", "3000", fmt_escape("open_path: " + text).replace("%", "%%"))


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
    if d.action in ("open", "menu"):
        return d
    root = git_root(ctx.cwd)
    if root and root != ctx.cwd:
        d2 = resolve(ctx.rows, ctx.joined, ctx.cur_row, ctx.cur_col, root, home, ctx.link)
        if d2.action in ("open", "menu"):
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


def ask(client, prompt, step):
    # 입력창 응답을 @open_path_answer에 넣고 이 스크립트의 step 단계 실행
    # 입력창 명령은 %1~%9를 응답으로 치환하므로 pane id(%5 등)는 넣지 않고 전역 옵션으로 전달
    run = self_command(step)
    if "%" in run:
        raise ValueError("스크립트 경로에 %가 있어 입력창 명령을 만들 수 없어")
    template = f'set-option -g @open_path_answer "%%%" ; run-shell -b \'{run}\''
    # -p는 쉼표로 여러 입력창을 나누므로 쉼표 제거
    tmux("command-prompt", *(["-t", client] if client else []), "-p", fmt_escape(prompt.replace(",", " ")), template)


def ask_place(pane, client, cwd, t):
    # 열 위치 입력창: 번호 = 해당 pane(셸일 때만), j = 아래, k = 오른쪽, w = 다음 window, 빈 값 = j
    tmux("set-option", "-g", "@open_path_pending",
         json.dumps({"pane": pane, "client": client, "cwd": cwd, "path": t.path, "line": t.line}))
    ask(client, label(t) + "  열 위치 [번호/j/k/w] (기본 j): ", "--place")


def ask_base(pane, client, reason):
    # 못 찾았을 때: 기준으로 삼을 pane 번호 입력창
    tmux("set-option", "-g", "@open_path_retry", json.dumps({"pane": pane, "client": client}))
    ask(client, reason + "  기준 pane 번호: ", "--retry")


def nvim_command(t):
    return shlex.join(["nvim", *([f"+{t.line}"] if t.line else []), "--", t.path])


def is_shell(command):
    name = os.path.basename(command.lstrip("-"))
    return name in SHELLS or name == os.path.basename(os.environ.get("SHELL", ""))


def window_of(pane):
    # window 자리(-t target-window)에는 pane id 대신 그 pane이 속한 window id 사용
    return tmux("display-message", "-p", "-t", pane, "#{window_id}").strip()


PaneInfo = namedtuple("PaneInfo", "id command in_mode path")


def find_pane(origin, slot):
    # origin과 같은 window에서 고정 번호(@pane_slot)가 slot인 pane, 없으면 None
    fmt = "\t".join(["#{pane_id}", "#{@pane_slot}", "#{pane_current_command}", "#{pane_in_mode}", "#{pane_current_path}"])
    for line in tmux("list-panes", "-t", window_of(origin), "-F", fmt).splitlines():
        pid, s, command, in_mode, path = line.split("\t", 4)
        if s.isdigit() and int(s) == int(slot):
            return PaneInfo(pid, command, in_mode, path)
    return None


def open_in_pane(origin, slot, cmd):
    # 해당 번호 pane에서 셸이 대기 중일 때만 명령 입력
    p = find_pane(origin, slot)
    if p is None:
        message(origin, f"{slot}번 pane이 없어서 안 열었어")
        return
    if not is_shell(p.command):
        message(origin, f"{slot}번 pane에서 {p.command} 실행 중이라 안 열었어")
        return
    if p.in_mode != "0":
        tmux("send-keys", "-t", p.id, "-X", "cancel")
    tmux("send-keys", "-t", p.id, "-l", cmd)
    tmux("send-keys", "-t", p.id, "Enter")
    tmux("select-pane", "-t", p.id)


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
        # new-window -t는 window만 받음 (pane id면 "can't specify pane here")
        tmux("new-window", "-a", "-t", window_of(pane), "-c", cwd, cmd)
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
    elif d.action == "missing":
        ask_base(pane, client, d.reason)
    else:
        message(pane, d.reason)


def retry():
    # 기준 pane 번호 응답: 그 pane 작업 디렉터리 기준으로 재해석, 빈 값/잘못된 값/못 찾으면 종료
    r = json.loads(tmux("show-options", "-g", "-v", "@open_path_retry"))
    answer = tmux("show-options", "-g", "-v", "@open_path_answer").strip()
    pane, client = r["pane"], r["client"]
    if not answer:
        message(pane, "pane 번호를 안 넣어서 종료")
        return
    if not answer.isdigit():
        message(pane, f"잘못된 pane 번호: {answer}")
        return
    base = find_pane(pane, answer)
    if base is None:
        message(pane, f"{answer}번 pane이 없어서 종료")
        return
    ctx = cursor_context(pane)
    if ctx is None:
        message(pane, "copy-mode가 끝나서 종료")
        return
    d = resolve_context(ctx._replace(cwd=base.path))
    if d.action == "open":
        ask_place(pane, client, base.path, d.targets[0])
    elif d.action == "menu":
        show_menu(pane, client, d.targets)
    else:
        message(pane, f"{answer}번 pane 기준({base.path})으로도 못 찾아서 종료")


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
        elif argv == ["--retry"]:
            retry()
        elif argv[:1] == ["--pick"] and len(argv) in (3, 4):
            pane = argv[2]
            pick(int(argv[1]), pane, argv[3] if len(argv) == 4 else None)
        elif len(argv) in (1, 2) and not argv[0].startswith("-"):
            pane = argv[0]
            main(pane, argv[1] if len(argv) == 2 else None)
        else:
            sys.exit("usage: open_path.py <pane_id> [client] | --pick N <pane_id> [client] | --place | --retry")
    except Exception as e:  # run-shell 출력 대신 tmux 메시지로 표시
        message(pane, f"오류: {e}")
