"""python3 .githooks/test_check_public.py: real pushes between throwaway repositories."""

import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
ENV = {**{k: v for k, v in os.environ.items() if not k.startswith("GIT_")}, "GIT_CONFIG_GLOBAL": os.devnull,
       "GIT_CONFIG_NOSYSTEM": "1"}


class Push(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        self.repo = self.root / "repo"
        self.run_git("init", "-q", "--bare", str(self.root / "remote"), cwd=self.root)
        self.run_git("init", "-q", "-b", "main", str(self.repo), cwd=self.root)
        for key, value in (("user.name", "T"), ("user.email", "t@example.invalid"), ("core.hooksPath", ".githooks")):
            self.run_git("config", key, value)
        self.run_git("remote", "add", "origin", str(self.root / "remote"))
        (self.repo / ".githooks").mkdir()
        for name in ("pre-push", "check-public.py"):
            shutil.copy2(HERE / name, self.repo / ".githooks" / name)
        (self.root / "items.tsv").write_text("7001\t甲乙\n", encoding="utf-8")
        (self.root / "private.json").write_text(json.dumps({
            "patterns": [{"name": "the host", "regex": r"sink\.home\.invalid"}], "files": ["*secret-plan.json"],
            "items": "items.tsv"}), encoding="utf-8")
        self.run_git("config", "checkpublic.private", str(self.root / "private.json"))
        self.commit("a.txt", "one\n")

    def run_git(self, *args, cwd=None, ok=True):
        done = subprocess.run(("git", *args), cwd=cwd or self.repo, env=ENV, capture_output=True, text=True)
        if ok:
            self.assertEqual(done.returncode, 0, done.stderr)
        return done

    def commit(self, name, text, message="A change"):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        self.run_git("add", "-A")
        self.run_git("commit", "-q", "-m", message)

    def push(self):
        return self.run_git("push", "-q", "origin", "HEAD:main", ok=False)

    def refused(self, *words):
        done = self.push()
        self.assertNotEqual(done.returncode, 0, "the push went through")
        for word in words:
            self.assertIn(word, done.stderr)
        self.assertEqual(self.run_git("ls-remote", "origin").stdout, "")
        return done.stderr

    def test_a_clean_push_goes_through(self):
        self.commit("b.txt", "7001 is a number, and 甲 is a character\n")
        self.assertEqual(self.push().returncode, 0)

    def test_an_id_beside_its_characters_even_on_the_next_line(self):
        self.commit("b.json", '{"id": 7001,\n "characters": "甲乙"}\n')
        self.refused("[wanikani]", "b.json", "7001")

    def test_a_private_word_is_found_and_not_repeated(self):
        self.commit("b.txt", "http://sink.home.invalid/\n")
        self.assertNotIn("home.invalid", self.refused("[private] the host"))

    def test_a_line_taken_out_again_is_still_found(self):
        self.commit("b.txt", "at 192.168" + ".7.9\n")
        self.commit("b.txt", "gone\n")
        self.refused("[address]")

    def test_a_line_that_starts_with_plus_signs(self):
        self.commit("b.txt", "++ sink.home.invalid\n")
        self.refused("the host")

    def test_messages_authors_and_file_names(self):
        self.commit("b.txt", "x\n", message="Point at sink.home.invalid")
        self.refused("its message or author")
        self.run_git("reset", "-q", "--hard", "HEAD~1")
        self.commit("plans/secret-plan.json", "{}\n")
        self.refused("a private file")
        self.run_git("reset", "-q", "--hard", "HEAD~1")
        self.commit("store.sqlite", "x")
        self.refused("[file]")

    def test_a_merge_that_adds_a_line_of_its_own(self):
        self.run_git("switch", "-q", "-c", "side")
        self.commit("a.txt", "side\n")
        self.run_git("switch", "-q", "main")
        self.commit("a.txt", "main\n")
        self.run_git("merge", "-q", "side", ok=False)
        (self.repo / "a.txt").write_text("sink.home.invalid\n", encoding="utf-8")
        self.run_git("commit", "-q", "-am", "Merge")
        self.refused("the host")

    def test_what_the_remote_has_is_not_checked_again(self):
        self.assertEqual(self.push().returncode, 0)
        self.commit("b.txt", "fine\n")
        self.assertIn("1 commit checked", self.push().stderr)

    def test_allow_json_excuses_one_rule_in_one_file(self):
        self.commit("b.txt", "7001 甲乙\n")
        self.commit(".githooks/allow.json", json.dumps([{"file": "b.txt", "rule": "wanikani", "why": "made up"}]))
        self.assertEqual(self.push().returncode, 0)

    def test_without_the_private_list_nothing_is_pushed(self):
        (self.root / "private.json").unlink()
        self.refused("cannot be read")
        self.run_git("config", "--unset", "checkpublic.private")
        self.refused("no private list is set")

    def test_the_whole_tree_from_a_folder_inside_it(self):
        self.commit("b.txt", "sink.home.invalid\n")
        self.commit("sub/c.txt", "fine\n")
        done = subprocess.run(("python3", str(self.repo / ".githooks" / "check-public.py"), "--tree"),
                              cwd=self.repo / "sub", env=ENV, capture_output=True, text=True)
        self.assertEqual(done.returncode, 1)
        self.assertIn("b.txt", done.stderr)

    def test_the_whole_tree(self):
        self.commit("b.txt", "7001 甲乙\n")
        done = subprocess.run((".githooks/check-public.py", "--tree"), cwd=self.repo, env=ENV, capture_output=True, text=True)
        self.assertEqual(done.returncode, 1)
        self.assertIn("b.txt: [wanikani]", done.stderr)


if __name__ == "__main__":
    unittest.main()
