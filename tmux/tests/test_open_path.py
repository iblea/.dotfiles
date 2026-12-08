import os
import sys
import tempfile
import unittest
from urllib.parse import quote

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import open_path as op  # noqa: E402

HOME = "/nonexistent-home"


def T(path, line=None):
    return op.Target(path, line)


class Tree:
    # 테스트용 임시 파일 트리
    def __init__(self, case):
        tmp = tempfile.TemporaryDirectory()
        case.addCleanup(tmp.cleanup)
        self.root = os.path.realpath(tmp.name)

    def file(self, rel):
        p = os.path.join(self.root, rel)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        open(p, "w").close()
        return p

    def mkdir(self, rel):
        p = os.path.join(self.root, rel)
        os.makedirs(p, exist_ok=True)
        return p


def resolve(rows, cur_row, cur_col, cwd, joined=None, hyperlink=""):
    return op.resolve(rows, rows if joined is None else joined, cur_row, cur_col, cwd, HOME, hyperlink)


class ImageExample(unittest.TestCase):
    # 출력 폭에서 강제 개행된 경로, 첫 줄 단독은 실제 디렉터리
    def setUp(self):
        self.t = Tree(self)
        self.t.mkdir("iam/common")
        self.java = self.t.file("iam/common/job/DeviceRegWaitJob.java")
        prefix = "G226 (No.795·1254) "
        self.rows = [
            "(b) 예시: 예외를 삼키는 게 맞는 곳 (Quartz 배치)",
            "",
            prefix + self.t.root + "/iam/common",
            "/job/DeviceRegWaitJob.java:46-75",
            "",
            "1분마다 도는 단말 자동등록 Job이야.",
            "\"로그만 남기고 삼키기\"야.",
        ]
        self.path_col = len(prefix)  # '·' 1칸

    def test_cursor_on_first_fragment_opens_joined_file(self):
        d = resolve(self.rows, 2, self.path_col + 3, self.t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(self.java, 46)]))

    def test_cursor_on_second_fragment_opens_joined_file(self):
        d = resolve(self.rows, 3, 2, self.t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(self.java, 46)]))

    def test_cursor_on_non_path_word_finds_no_file(self):
        d = resolve(self.rows, 2, 1, self.t.root)  # "G226"
        self.assertEqual(d.action, "missing")


class ConsecutiveWrappedPaths(unittest.TestCase):
    # 잘린 경로 두 개가 연달아 나오는 경우: 2개로 분리
    def setUp(self):
        self.t = Tree(self)
        self.a = self.t.file("src/path/to/xxx/proj/a.java")
        self.b = self.t.file("src/path/to/zzz/path/test.java")
        r = self.t.root
        self.rows = [r + "/src/path/to/xxx", "/proj/a.java", r + "/src/path/to/zzz/", "path/test.java"]

    def test_each_row_resolves_to_its_own_file(self):
        want = {0: self.a, 1: self.a, 2: self.b, 3: self.b}
        for row, path in want.items():
            with self.subTest(row=row):
                d = resolve(self.rows, row, 3, self.t.root)
                self.assertEqual((d.action, d.targets), ("open", [T(path)]))


class AmbiguousBoundary(unittest.TestCase):
    # 단독 조각(Foo)과 이은 경로(FooBar.java)가 둘 다 실제 파일
    def setUp(self):
        self.t = Tree(self)
        self.foo = self.t.file("a/Foo")
        self.foobar = self.t.file("a/FooBar.java")
        self.p = self.t.root + "/a/Foo"
        self.w = len(self.p)

    def test_full_row_backed_by_prose_width_joins(self):
        # 문장 줄 폭 w-3 + 다음 단어 5칸 -> 출력 폭 <= w+2 -> 경로 줄은 꽉 참
        rows = [self.p, "Bar.java", "", "a" * (self.w - 3), "bbbbb"]
        d = resolve(rows, 0, 2, self.t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(self.foobar)]))

    def test_short_row_next_to_wider_prose_stays_alone(self):
        rows = [self.p, "Bar.java", "", "a" * (self.w + 10), "bb"]
        d = resolve(rows, 0, 2, self.t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(self.foo)]))

    def test_no_width_evidence_asks_with_menu(self):
        d = resolve([self.p, "Bar.java"], 0, 2, self.t.root)
        self.assertEqual(d.action, "menu")
        self.assertCountEqual(d.targets, [T(self.foo), T(self.foobar)])


class SoftWrap(unittest.TestCase):
    # 터미널이 접은 줄은 tmux의 -J 결과로 확정
    def setUp(self):
        self.t = Tree(self)
        self.foo = self.t.file("a/Foo")
        self.foobar = self.t.file("a/FooBar.java")

    def test_wrapped_inside_path_joins_without_menu(self):
        r0 = "see " + self.t.root + "/a/Foo"
        rows = [r0, "Bar.java now"]
        joined = [r0 + "Bar.java now"]
        d = resolve(rows, 1, 2, self.t.root, joined=joined)
        self.assertEqual((d.action, d.targets), ("open", [T(self.foobar)]))

    def test_wrap_at_space_keeps_paths_apart(self):
        r0 = "x " + self.t.root + "/a/Foo"
        rows = [r0, " Bar.java"]
        joined = [r0 + " Bar.java"]
        d = resolve(rows, 0, len(r0) - 1, self.t.root, joined=joined)
        self.assertEqual((d.action, d.targets), ("open", [T(self.foo)]))


class SpacesInPath(unittest.TestCase):
    # 공백이 들어간 경로: 공백을 넘어 단어를 붙인 후보 중 실제 파일만 채택
    def setUp(self):
        self.t = Tree(self)
        self.md = self.t.file("checking_kisa/1. 정적진단/still_alive_iam_old/catch_exception_classify_iam_old.md")
        self.head = self.t.root + "/checking_kisa/1."
        self.tail = "정적진단/still_alive_iam_old/catch_exception_classify_iam_old.md"

    def test_one_line_cursor_on_either_fragment(self):
        row = f"결과: {self.head} {self.tail} 참고"
        for name, col in (("앞 조각", text_width_of(row, self.head) + 3), ("뒤 조각", text_width_of(row, self.tail) + 3)):
            with self.subTest(fragment=name):
                d = resolve([row], 0, col, self.t.root)
                self.assertEqual((d.action, d.targets), ("open", [T(self.md)]))

    def test_wrapped_at_the_space(self):
        # 줄바꿈이 공백 자리에서 일어나 공백이 사라진 경우
        rows = [f"결과: {self.head}", f"{self.tail} 참고"]
        for row, col in ((0, text_width_of(rows[0], self.head) + 3), (1, 3)):
            with self.subTest(row=row):
                d = resolve(rows, row, col, self.t.root)
                self.assertEqual((d.action, d.targets), ("open", [T(self.md)]))

    def test_wrapped_fragment_above_also_has_space(self):
        x = self.t.file("my dir/sub dir/x.md")
        rows = [f"보기: {self.t.root}/my dir/sub", "dir/x.md"]
        d = resolve(rows, 1, 2, self.t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(x)]))

    def test_quoted_path_with_space(self):
        x = self.t.file("my dir/x.md")
        row = f'open "{self.t.root}/my dir/x.md" now'
        d = resolve([row], 0, text_width_of(row, "dir/x.md") + 1, self.t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(x)]))

    def test_with_and_without_space_both_files_asks(self):
        a = self.t.file("a.md")
        xa = self.t.file("x a.md")
        d = resolve(["see x a.md"], 0, 7, self.t.root)
        self.assertEqual(d.action, "menu")
        self.assertCountEqual(d.targets, [T(a), T(xa)])


def text_width_of(row, part):
    # row 안 part 시작 위치의 셀 열
    return op.text_width(row[:row.index(part)])


class CursorColumn(unittest.TestCase):
    def test_wide_characters_use_cell_columns(self):
        t = Tree(self)
        a = t.file("A.java")
        row = "가나다라마바사아자차 A.java 끝"  # 한글 10자 = 20칸, 'A'는 21번 칸
        d = resolve([row], 0, 21, t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(a)]))

    def test_cursor_on_space_opens_nothing(self):
        t = Tree(self)
        t.file("A.java")
        d = resolve(["A.java  B"], 0, 7, t.root)
        self.assertEqual(d.action, "none")


class RelativeAndHome(unittest.TestCase):
    def test_relative_path_uses_pane_cwd(self):
        t = Tree(self)
        c = t.file("src/C.java")
        d = resolve(["edit src/C.java:12 now"], 0, 7, t.root)
        self.assertEqual((d.action, d.targets), ("open", [T(c, 12)]))


class Hyperlink(unittest.TestCase):
    def setUp(self):
        self.t = Tree(self)
        self.a = self.t.file("dir with space/A.java")

    def test_file_hyperlink_wins_over_text(self):
        link = "file://" + quote(self.a)
        d = resolve(["click here"], 0, 1, self.t.root, hyperlink=link)
        self.assertEqual((d.action, d.targets), ("open", [T(self.a)]))

    def test_line_number_taken_from_text_of_same_file(self):
        link = "file://" + quote(self.a)
        row = "dir with space/A.java:9"
        d = resolve([row], 0, len(row) - 3, self.t.root, hyperlink=link)
        self.assertEqual((d.action, d.targets), ("open", [T(self.a, 9)]))

    def test_non_file_hyperlink_falls_back_to_text(self):
        b = self.t.file("B.java")
        d = resolve(["B.java"], 0, 1, self.t.root, hyperlink="https://example.com/")
        self.assertEqual((d.action, d.targets), ("open", [T(b)]))


class ParseTarget(unittest.TestCase):
    def test_table(self):
        cases = [
            ("a.java", ("/w/a.java", None)),
            ("a.java:46-75", ("/w/a.java", 46)),
            ("a.java:12:5", ("/w/a.java", 12)),
            ("(a.java:7).", ("/w/a.java", 7)),
            ("/abs/b.py:3,", ("/abs/b.py", 3)),
            ("~/x.txt", ("/h/x.txt", None)),
            ("./src/c.c", ("/w/src/c.c", None)),
            ("a.java:", ("/w/a.java", None)),
            ("", None),
            ("()", None),
            (":12", None),
        ]
        for token, want in cases:
            with self.subTest(token=token):
                got = op.parse_target(token, "/w", "/h")
                self.assertEqual(got, None if want is None else T(*want))


class LocateCursorRow(unittest.TestCase):
    def test_keeps_guess_when_it_matches(self):
        self.assertEqual(op.locate_cursor_row(["a", "x", "x"], 1, "x"), 1)

    def test_moves_to_nearest_matching_row(self):
        rows = ["target", "a", "b", "c", "d", "target2", "target"]
        self.assertEqual(op.locate_cursor_row(rows, 4, "target"), 6)

    def test_keeps_guess_when_nothing_matches(self):
        self.assertEqual(op.locate_cursor_row(["a", "b"], 1, "zzz"), 1)


SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "open_path.py")

FAKE_TMUX = r'''#!/usr/bin/env python3
import json, os, sys
d = os.environ["FAKE_TMUX_DIR"]
args = sys.argv[1:]
with open(os.path.join(d, "log"), "a") as f:
    f.write(json.dumps(args) + "\n")
def out(name):
    p = os.path.join(d, name)
    if os.path.exists(p):
        sys.stdout.write(open(p).read())
if args[0] == "display-message" and "-p" in args:
    out({"#{pane_current_path}": "cwd", "#{window_id}": "window_id"}.get(args[-1], "display"))
elif args[0] == "capture-pane":
    out("capture_J" if "-J" in args else "capture")
elif args[0] == "show-options":
    out("opt" + args[-1])
elif args[0] == "list-panes":
    out("panes")
fail = os.path.join(d, "fail_" + args[0])
if os.path.exists(fail):
    sys.stderr.write(open(fail).read())
    sys.exit(1)
'''


class TmuxCli(unittest.TestCase):
    # 실제 tmux 대신 호출 인자를 기록하는 가짜 tmux로 CLI 동작 확인
    def setUp(self):
        self.t = Tree(self)
        self.fake = self.t.mkdir("fakebin")
        p = os.path.join(self.fake, "tmux")
        with open(p, "w") as f:
            f.write(FAKE_TMUX)
        os.chmod(p, 0o755)
        self.a = self.t.file("src/A.java")
        self.nvim = "nvim +46 -- " + self.a

    def put(self, name, text):
        with open(os.path.join(self.fake, name), "w") as f:
            f.write(text)

    def run_cli(self, *argv):
        import json
        import subprocess
        log = os.path.join(self.fake, "log")
        if os.path.exists(log):
            os.remove(log)
        env = dict(os.environ, PATH=self.fake + os.pathsep + os.environ["PATH"], FAKE_TMUX_DIR=self.fake)
        subprocess.run([sys.executable, SCRIPT, *argv], env=env, check=True, timeout=10)
        if not os.path.exists(log):
            return []
        with open(log) as f:
            return [json.loads(line) for line in f]

    def screen(self, rows, cy, cx, scroll=0, hist=10, height=40, mode="copy-mode", cwd=None):
        # rows: 캡처 범위(-hist부터) 줄들
        cwd = cwd or self.t.root
        cursor_line = rows[cy - scroll + hist] if mode else ""
        self.put("display", "\t".join([mode, str(cx), str(cy), str(scroll), str(hist), str(height),
                                       cwd, "", cursor_line]) + "\n")
        self.put("capture", "\n".join(rows) + "\n")
        self.put("capture_J", "\n".join(rows) + "\n")
        self.put("cwd", cwd + "\n")

    def pending(self, log):
        import json
        sets = [c for c in log if c[:3] == ["set-option", "-g", "@open_path_pending"]]
        self.assertEqual(len(sets), 1)
        return json.loads(sets[0][3])

    def prompt(self, log):
        calls = [c for c in log if c[0] == "command-prompt"]
        self.assertEqual(len(calls), 1)
        return calls[0]

    def messages(self, log):
        return [c for c in log if c[0] == "display-message" and "-p" not in c]

    def opened(self, log):
        return [c for c in log if c[0] in ("split-window", "new-window", "send-keys", "select-pane")]

    # ---------- C-s C-y: 경로 해석 후 입력창 ----------

    def test_copy_mode_asks_where_to_open(self):
        import re
        rows = [""] * 48            # 캡처 범위 -10..37
        rows[17] = "open src/A.java:46 now"
        self.screen(rows, cy=12, cx=7, scroll=5)
        log = self.run_cli("%5", "/dev/ttys001")
        self.assertIn(["capture-pane", "-p", "-t", "%5", "-S", "-10", "-E", "37"], log)
        self.assertEqual(self.pending(log), {"pane": "%5", "client": "/dev/ttys001", "cwd": self.t.root,
                                             "path": self.a, "line": 46})
        p = self.prompt(log)
        self.assertEqual(p[1:3], ["-t", "/dev/ttys001"])
        template = p[-1]
        self.assertEqual(template.count("%%%"), 1)
        self.assertIsNone(re.search(r"(?<!%)%[1-9]", template))   # pane id(%5)가 응답 자리로 치환되지 않게
        self.assertIn("--place", template)
        self.assertEqual(self.opened(log), [])

    def test_relative_path_falls_back_to_git_root(self):
        import subprocess
        a = self.t.file("proj/src/A.java")
        sub = self.t.mkdir("proj/sub")
        subprocess.run(["git", "init", "-q", os.path.join(self.t.root, "proj")], check=True)
        rows = [""] * 48
        rows[17] = "see src/A.java:3"
        self.screen(rows, cy=7, cx=5, cwd=sub)
        p = self.pending(self.run_cli("%5"))
        self.assertEqual((p["path"], p["line"]), (a, 3))

    def test_ambiguous_paths_show_menu_and_pick_asks_place(self):
        import json
        foo = self.t.file("a/Foo")
        foobar = self.t.file("a/FooBar.java")
        rows = [""] * 48
        rows[17] = self.t.root + "/a/Foo"
        rows[18] = "Bar.java"
        self.screen(rows, cy=7, cx=2)
        log = self.run_cli("%5", "/dev/ttys001")
        sets = [c for c in log if c[:4] == ["set-option", "-p", "-t", "%5"]]
        self.assertEqual(len(sets), 1)
        stored = [tuple(x) for x in json.loads(sets[0][5])]
        self.assertCountEqual(stored, [(foo, None), (foobar, None)])
        menu = [c for c in log if c[0] == "display-menu"][0]
        self.assertTrue(any("--pick 1 %5 /dev/ttys001" in a for a in menu))
        self.assertFalse([c for c in log if c[0] == "command-prompt"])

        self.put("opt@open_path_candidates", sets[0][5] + "\n")
        log = self.run_cli("--pick", "1", "%5", "/dev/ttys001")
        self.assertEqual(self.pending(log), {"pane": "%5", "client": "/dev/ttys001", "cwd": self.t.root,
                                             "path": stored[1][0], "line": None})
        self.prompt(log)

    def test_outside_copy_mode_only_shows_message(self):
        self.put("display", "\t".join(["", "0", "0", "0", "0", "40", self.t.root, "", ""]) + "\n")
        log = self.run_cli("%5")
        self.assertFalse([c for c in log if c[0] in ("capture-pane", "command-prompt")])
        self.assertTrue(self.messages(log))

    def test_missing_file_asks_base_pane_number(self):
        import json
        import re
        rows = [""] * 48
        rows[17] = "see src/B.java:7"
        self.screen(rows, cy=7, cx=5)
        log = self.run_cli("%5", "/dev/ttys001")
        sets = [c for c in log if c[:3] == ["set-option", "-g", "@open_path_retry"]]
        self.assertEqual(len(sets), 1)
        self.assertEqual(json.loads(sets[0][3]), {"pane": "%5", "client": "/dev/ttys001"})
        p = self.prompt(log)
        self.assertEqual(p[1:3], ["-t", "/dev/ttys001"])
        self.assertIn("--retry", p[-1])
        self.assertEqual(p[-1].count("%%%"), 1)
        self.assertIsNone(re.search(r"(?<!%)%[1-9]", p[-1]))
        self.assertFalse([c for c in log if c[:3] == ["set-option", "-g", "@open_path_pending"]])

    def test_cursor_on_blank_only_shows_message(self):
        rows = [""] * 48
        rows[17] = "    "
        self.screen(rows, cy=7, cx=1)
        log = self.run_cli("%5")
        self.assertFalse([c for c in log if c[0] == "command-prompt"])
        self.assertTrue(self.messages(log))

    # ---------- 기준 pane 번호 응답 처리 (--retry) ----------

    def retry(self, answer, base_has_file=True):
        import json
        base = self.t.mkdir("other")
        if base_has_file:
            self.b = self.t.file("other/src/B.java")
        rows = [""] * 48
        rows[17] = "see src/B.java:7"
        self.screen(rows, cy=7, cx=5)
        self.put("opt@open_path_retry", json.dumps({"pane": "%5", "client": "/dev/ttys001"}) + "\n")
        self.put("opt@open_path_answer", answer + "\n")
        self.put("panes", f"%5\t1\tclaude\t1\t{self.t.root}\n%9\t3\tzsh\t0\t{base}\n")
        self.put("window_id", "@3\n")
        return base, self.run_cli("--retry")

    def test_retry_uses_pane_cwd_then_asks_place(self):
        base, log = self.retry("3")
        self.assertEqual(self.pending(log), {"pane": "%5", "client": "/dev/ttys001", "cwd": base,
                                             "path": self.b, "line": 7})
        self.assertIn("--place", self.prompt(log)[-1])

    def test_retry_not_found_in_pane_cwd_ends(self):
        base, log = self.retry("3", base_has_file=False)
        self.assertFalse([c for c in log if c[0] == "command-prompt"])
        self.assertTrue(self.messages(log))

    def test_retry_empty_or_invalid_or_unknown_number_ends(self):
        for answer in ("", "x", "7"):
            with self.subTest(answer=answer):
                base, log = self.retry(answer)
                self.assertFalse([c for c in log if c[0] in ("command-prompt", "capture-pane")])
                self.assertTrue(self.messages(log))

    # ---------- 입력창 응답 처리 (--place) ----------

    def place(self, answer, panes=()):
        import json
        self.put("opt@open_path_pending", json.dumps({"pane": "%5", "client": "/dev/ttys001", "cwd": self.t.root,
                                                      "path": self.a, "line": 46}) + "\n")
        self.put("opt@open_path_answer", answer + "\n")
        self.put("panes", "".join("\t".join(p) + "\n" for p in panes))
        self.put("window_id", "@3\n")
        return self.run_cli("--place")

    def test_empty_answer_opens_below(self):
        log = self.place("")
        self.assertEqual(self.opened(log), [["split-window", "-v", "-t", "%5", "-c", self.t.root, self.nvim]])

    def test_j_opens_below(self):
        log = self.place("j")
        self.assertEqual(self.opened(log), [["split-window", "-v", "-t", "%5", "-c", self.t.root, self.nvim]])

    def test_k_opens_right(self):
        log = self.place("k")
        self.assertEqual(self.opened(log), [["split-window", "-h", "-t", "%5", "-c", self.t.root, self.nvim]])

    def test_w_opens_new_window_right_after_current(self):
        log = self.place("w")
        # new-window -t는 window만 받으므로 pane(%5)이 속한 window id로 지정
        self.assertIn(["display-message", "-p", "-t", "%5", "#{window_id}"], log)
        self.assertEqual(self.opened(log), [["new-window", "-a", "-t", "@3", "-c", self.t.root, self.nvim]])

    def test_pane_number_with_idle_shell_types_command(self):
        log = self.place("3", panes=[("%5", "1", "claude", "1", "/w"), ("%9", "3", "zsh", "0", "/w")])
        # list-panes -t도 window 자리라 pane(%5)이 속한 window id로 지정
        self.assertEqual([c[:3] for c in log if c[0] == "list-panes"], [["list-panes", "-t", "@3"]])
        self.assertEqual(self.opened(log), [["send-keys", "-t", "%9", "-l", self.nvim],
                                            ["send-keys", "-t", "%9", "Enter"],
                                            ["select-pane", "-t", "%9"]])

    def test_pane_number_in_copy_mode_leaves_mode_first(self):
        log = self.place("3", panes=[("%9", "3", "zsh", "1", "/w")])
        self.assertEqual(self.opened(log)[0], ["send-keys", "-t", "%9", "-X", "cancel"])
        self.assertIn(["send-keys", "-t", "%9", "-l", self.nvim], log)

    def test_pane_number_running_program_is_refused(self):
        for cmd in ("nvim", "vim", "claude", "ssh"):
            with self.subTest(cmd=cmd):
                log = self.place("3", panes=[("%9", "3", cmd, "0", "/w")])
                self.assertEqual(self.opened(log), [])
                self.assertTrue(self.messages(log))

    def test_missing_pane_number_is_refused(self):
        log = self.place("7", panes=[("%9", "3", "zsh", "0", "/w")])
        self.assertEqual(self.opened(log), [])
        self.assertTrue(self.messages(log))

    def test_invalid_answer_is_refused(self):
        log = self.place("x")
        self.assertEqual(self.opened(log), [])
        self.assertTrue(self.messages(log))

    def test_tmux_failure_message_includes_tmux_reason(self):
        self.put("fail_new-window", "can't specify pane here\n")
        log = self.place("w")
        msgs = self.messages(log)
        self.assertEqual(len(msgs), 1)
        self.assertIn("can't specify pane here", msgs[0][-1])

    def test_message_keeps_percent_from_time_expansion(self):
        # display-message는 메시지에 strftime을 적용해 %1이 1로 바뀌므로 %%로 전달
        self.put("fail_new-window", "bad target %1\n")
        log = self.place("w")
        self.assertIn("bad target %%1", self.messages(log)[0][-1])


if __name__ == "__main__":
    unittest.main()
