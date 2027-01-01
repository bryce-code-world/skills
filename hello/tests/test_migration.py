"""Migration never binds, edits, or removes the source or an existing destination."""
import json
import os
import subprocess
import sys
from pathlib import Path
import unittest
from unittest.mock import patch

import test_journal as j
from test_layout5 import ADMIN, REVIEW


class CopyTests(unittest.TestCase):
    setUp = j.Journal.setUp
    cli = j.Journal.cli
    call = j.Journal.call
    approve = j.Journal.approve
    rows = j.Journal.rows

    def move(self, *args, ok=True):
        result = subprocess.run([sys.executable, "-B", "-X", "utf8", self.app / "scripts/migrate_reader.py",
                                 "--root", self.root, "--destination", self.base / "新档案", *args],
                                capture_output=True, timeout=120)
        self.assertEqual(result.stderr, b"")
        data = json.loads(result.stdout)
        self.assertEqual((result.returncode, data["ok"]), (0, True) if ok else (2, False), data)
        return data

    def test_batch_and_fail_closed(self):
        self.call("turn", **j.TURN)
        self.approve(j.ITEM)
        self.call("turn", **dict(j.TURN, turn="T-0002"))
        self.call("mark", id="values", status="confirmed_minimum", evidence="C-1")
        self.call("propose", **dict(j.ITEM, entity="CL-2", id="C-2", title="待核对"))
        self.call("turn", **dict(j.TURN, turn="T-0003"))
        self.call("withdraw", id=j.SOURCE[:-1]+"3", reason="private")
        old = self.root
        dest = self.base / "新档案"
        cfg = self.app / ".hello/config.json"
        original_cfg = cfg.read_bytes()
        initial = self.move()
        self.assertFalse(dest.exists())
        self.move("--apply", "--expected", initial["fingerprint"], ok=False)
        raw = old / "05-原始资料/09-其他授权材料/旧包/年份待核实/虚构/凭据示例.md"
        raw.parent.mkdir(parents=True)
        raw.write_bytes(b"x\r\ny\r\n")
        session = old / "06-访谈记录/2031/2031-04-01-01"
        session.mkdir()
        (session / "对谈.md").write_bytes("# 试读\n\n## Q37\n\n[样本](../../../05-原始资料/09-其他授权材料/旧包/年份待核实/虚构/凭据示例.md#L1-L2)\n".encode())
        note = old / j.TOPIC / "已有正文.md"
        note.write_bytes("# 片段\n\n[当时的原话](../../../06-访谈记录/2031/2031-04-01-01/对谈.md#q37)\n".encode())
        self.move(ok=False)
        # A shell started with the plain C locale must still accept Chinese interview names.
        with patch.dict(os.environ, LC_ALL="C"):
            self.cli("rebuild-index", "--confirmed")
        before = j.snapshot(old)
        self.move("--apply", "--confirmed", "--expected", initial["fingerprint"], ok=False)
        self.assertFalse(dest.exists())
        token = self.move()["fingerprint"]
        outcome = self.move("--apply", "--confirmed", "--expected", token)
        self.assertEqual(outcome["source_files"], len(before))
        self.assertEqual(outcome["mapped_files"], len(before))
        self.assertEqual(j.snapshot(old), before)
        self.assertEqual(cfg.read_bytes(), original_cfg)
        self.assertEqual(next(dest.rglob("凭据示例.md")).read_bytes(), raw.read_bytes())
        self.assertEqual(len(list((dest / "10-原件与访谈/访谈/2031").glob("*.md"))), 2)
        self.move("--apply", "--confirmed", "--expected", token, ok=False)
        self.root = dest
        bound = self.cli("bind", "--confirmed")
        for key in ("subject_id", "package_id"):
            self.assertEqual(bound[key], json.loads(original_cfg)[key])
        self.assertEqual(self.call("resume")["pending"], ["C-2"])
        self.assertEqual(self.call("context", id="CL-1")["text"], "甲")
        self.assertEqual(self.call("coverage")["states"]["values"], "confirmed_minimum")
        self.assertEqual(json.loads((dest / REVIEW).read_bytes())[j.SOURCE[:-1]+"3"]["status"], "withdrawn")
        token = self.call("preview", id="C-2")["review"]
        self.call("accept", id="C-2", review=token, previous="new")
        self.call("withdraw", id=j.SOURCE, reason="不再使用")
        self.call("context", id="CL-2", ok=False)
        self.cli("validate")
        self.root = old
        self.cli("bind", "--confirmed")
        self.cli("validate")
        self.assertEqual(j.snapshot(old), before)

    def test_no_silent_loss_or_stale_links(self):
        self.call("turn", **j.TURN)
        self.approve(j.ITEM)
        page = self.root / self.rows()["C-1"]["path"]
        first = page.read_bytes()
        page.write_bytes(first + "\n手补的旁注\n".encode())
        self.cli("rebuild-index", "--confirmed")
        self.move(ok=False)
        page.write_bytes(first)
        note = page.parent / "另一页.md"
        note.write_bytes(("# 试读\n\n[原文](" + page.name + "#L3)\n").encode())
        self.cli("rebuild-index", "--confirmed")
        self.move(ok=False)
        note.write_bytes(("# 试读\n\n[原文](" + page.name + "#missing)\n").encode())
        self.cli("rebuild-index", "--confirmed")
        info = self.move()
        self.move("--apply", "--expected", info["fingerprint"], "--confirmed", ok=False)
        self.assertFalse((self.base / "新档案").exists())

    def test_busy_or_existing_target(self):
        marker = self.root / ".hello-lock"
        marker.mkdir()
        self.move(ok=False)
        marker.rmdir()
        token = self.move()["fingerprint"]
        dest = self.base / "新档案"
        dest.mkdir()
        (dest / "未授权.md").write_bytes(b"stop")
        self.move("--apply", "--confirmed", "--expected", token, ok=False)
        self.assertEqual(j.snapshot(dest), {Path("未授权.md"): b"stop"})


if __name__ == "__main__":
    unittest.main()
