"""Integration tests: fictional packages and disposable installations only."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SKILL = Path(__file__).resolve().parents[1]
REVIEW = Path("09-档案管理/02-审核与核实/候选处置索引.json")
TOPIC = "03-精神世界/06-自由与责任/01-自由的含义"
TURN = dict(session="2031-03-01-01", turn="T-0001", text='虚构回答 "甲"', question="上次何时？",
            scope="context", sensitivity="low")
SOURCE = "S-2031-03-01-01-T-0001"
ITEM = dict(id="C-1", entity="CL-1", topic=TOPIC, source=SOURCE, text="甲", title="选择",
            scope="context", sensitivity="low", occurred="2031", previous="new")


def snapshot(root):
    return {p.relative_to(root): p.read_bytes() for p in root.rglob("*") if p.is_file()}


class Journal(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="hello-journal-")
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.app = self.base / "临时 安装"
        self.root = self.base / "虚构 资料"
        self.request = self.base / "request.json"
        self.adapter = os.getenv("HELLO_TEST_ADAPTER", "py")
        for part in ("assets", "scripts"):
            shutil.copytree(SKILL / part, self.app / part)
        self.cli("init", "--confirmed")
        self.version = self.progress = 1

    def cli(self, op, *args, ok=True):
        exe = {"ps1": ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"],
               "sh": ["sh"], "py": [sys.executable, "-B", "-X", "utf8"]}[self.adapter]
        cmd = exe + [self.app / "scripts" / ("profile_store." + self.adapter), op,
                     "--root", self.root, *args]
        run = subprocess.run(cmd, cwd=self.base, capture_output=True, timeout=90,
                             env=dict(os.environ, HELLO_HOME=str(self.base / "unused")))
        self.assertFalse((self.base / "unused").exists())
        self.assertEqual(run.stderr, b"")
        result = json.loads(run.stdout)
        self.assertEqual((run.returncode == 0, result["ok"]), (ok, ok), result)
        return result

    def call(self, op, *, ok=True, authorize=True, interrupt=False, legacy=None, **fields):
        args = ["--input", self.request]
        if legacy:
            args += ["--target", legacy]
        if op not in ("resume", "preview", "context", "plan"):
            if authorize:
                args.append("--confirmed")
            fields.setdefault("version", self.version)
            fields.setdefault("progress", self.progress)
        if interrupt:
            args.append("--simulate-failure")
        self.request.write_bytes(json.dumps(dict(op=op, **fields), ensure_ascii=False).encode())
        response = self.cli("journal", *args, ok=ok)
        if ok:
            self.version = response["profile_version"]
            self.progress = response["progress_version"]
        return response

    def rows(self):
        return json.loads((self.root / REVIEW).read_bytes())

    def test_cognitive_topic_upgrade(self):
        old = "02-心理世界/06-思维与决策/04-决策习惯"
        new = "02-心理世界/06-认知与思维模式/04-决策模式"
        schema = self.app / "assets/directory-schema.json"
        current = schema.read_bytes()
        # Stage a candidate under the previous topic, then upgrade only the installation.
        schema.write_bytes(current.replace((new + "/").encode(), (old + "/").encode()))
        self.call("turn", **TURN)
        self.call("propose", **dict(ITEM, topic=old))
        schema.write_bytes(current)
        before = snapshot(self.root)
        token = self.call("preview", id="C-1")["review"]
        self.call("accept", id="C-1", previous="new", review=token, ok=False)
        self.assertEqual(snapshot(self.root), before)
        self.assertFalse((self.root / old).exists())
        self.call("propose", **dict(ITEM, id="C-2", topic=old), ok=False)
        self.call("propose", **dict(ITEM, id="C-2", topic=new, text="我习惯先小范围试验。"))
        token = self.call("preview", id="C-2")["review"]
        self.call("accept", id="C-2", previous="new", review=token)
        self.assertEqual(self.rows()["C-2"]["path"], new + "/CL-1-选择.md")
        self.cli("validate")

    def test_review_and_interruption_guards(self):
        self.call("turn", **TURN)
        self.call("propose", **ITEM)
        before = snapshot(self.root)
        self.call("accept", id="C-1", previous="new", ok=False)
        self.call("accept", id="C-1", previous="new", review="wrong", ok=False)
        self.assertEqual(snapshot(self.root), before)
        token = self.call("preview", id="C-1")["review"]
        self.call("accept", id="C-1", previous="new", review=token, interrupt=True, ok=False)
        # A manual edit after an interruption must never be silently overwritten.
        first = self.root / TOPIC / "CL-1-选择.md"
        body = first.read_bytes()
        first.write_bytes(b"independent change")
        self.call("recover", ok=False)
        self.assertEqual(first.read_bytes(), b"independent change")
        first.write_bytes(body)
        self.call("recover")
        self.cli("validate")
        self.call("withdraw", id="CL-1", reason="撤回条目")
        self.call("context", id="CL-1", ok=False)
        self.assertEqual(self.call("resume")["question"], "")

    def test_resume_and_idempotence(self):
        before = snapshot(self.root)
        self.call("turn", authorize=False, ok=False, **TURN)
        self.assertEqual(before, snapshot(self.root))
        self.call("turn", **TURN)
        self.assertEqual(self.progress, 2)
        self.call("propose", **ITEM)
        before = snapshot(self.root)
        self.call("turn", **TURN, version=1, progress=1)
        self.call("turn", **dict(TURN, text="冲突"), ok=False)
        self.assertEqual(before, snapshot(self.root))
        self.assertEqual(len(list(self.root.rglob("T-0001.md"))), 1)
        self.call("skip", id="C-1")
        result = self.call("resume")
        self.assertEqual(result["pending"], ["C-1"])
        self.assertEqual(result["question"], TURN["question"])
        preview = self.call("preview", id="C-1")
        self.assertEqual(preview["after"]["text"], "甲")
        self.call("accept", id="C-1", previous="new", review=preview["review"])
        self.assertEqual(self.call("resume")["pending"], [])
        item = self.rows()["C-1"]
        self.assertEqual(item["status"], "accepted")
        self.assertTrue((self.root / item["path"]).is_file())
        self.cli("validate")

    def test_conflict_recovery_correction_withdrawal(self):
        self.call("turn", **TURN)
        self.call("propose", **ITEM)
        token = self.call("preview", id="C-1")["review"]
        before = snapshot(self.root)
        for stale in [dict(version=1), dict(progress=1), dict(authorize=False)]:
            self.call("accept", id="C-1", previous="new", review=token, ok=False, **stale)
        self.assertEqual(snapshot(self.root), before)
        self.call("accept", id="C-1", previous="new", review=token, interrupt=True, ok=False)
        self.call("resume", ok=False)
        self.cli("rebuild-index", "--confirmed", ok=False)
        self.call("recover")
        self.cli("validate")
        self.assertEqual(self.call("context", id="CL-1")["text"], "甲")
        self.call("propose", **dict(ITEM, id="C-2", previous="C-1", text="乙"))
        diff = self.call("preview", id="C-2")
        self.assertEqual((diff["before"]["text"], diff["after"]["text"]), ("甲", "乙"))
        self.call("accept", id="C-2", previous="new", review=diff["review"], ok=False)
        self.call("accept", id="C-2", previous="C-1", review=diff["review"])
        self.assertEqual(self.rows()["C-1"]["status"], "superseded")
        self.assertEqual(self.call("context", id="CL-1")["text"], "乙")
        output = self.root / "08-应用成果/04-AI协作背景包/P-1-测试/v1/说明.md"
        output.parent.mkdir(parents=True)
        output.write_bytes(b"CL-1\n")
        other = output.parent.parent / "v2/说明.md"
        other.parent.mkdir()
        other.write_bytes(b"CL-10\n")
        self.cli("rebuild-index", "--confirmed")
        self.call("withdraw", id=SOURCE, reason="撤回授权")
        self.call("context", id="CL-1", ok=False)
        self.assertIn("失效", output.read_text(encoding="utf-8"))
        self.assertEqual(other.read_bytes(), b"CL-10\n")
        self.assertNotIn("CL-1", (self.root / "个人全景档案.md").read_text(encoding="utf-8"))
        self.assertEqual(self.rows()["C-2"]["status"], "withdrawn")
        self.cli("validate")

    def test_permissions_and_types(self):
        self.call("turn", **dict(TURN, scope="private", sensitivity="high"))
        self.call("propose", **ITEM, ok=False)
        private = dict(ITEM, scope="private", sensitivity="high")
        self.call("propose", **dict(private, topic="../escape"), ok=False)
        self.call("propose", **dict(private, source="S-missing"), ok=False)
        self.call("propose", **dict(private, title="x"*61), ok=False)
        self.call("propose", **private)
        self.call("reject", id="C-1", reason="不准确")
        self.call("accept", id="C-1", previous="new", ok=False)
        for i, (key, folder) in enumerate([("E-1", "02-重要事件"), ("D-1", "03-重要决策")], 2):
            row = dict(private, id=f"C-{i}", entity=key, topic=f"04-人生经历/{folder}/2031")
            self.call("propose", **row)
            token = self.call("preview", id=row["id"])["review"]
            self.call("accept", id=row["id"], previous="new", review=token)
            self.call("context", id=key, ok=False)
            self.assertIn(key, (self.root / "人生时间线.md").read_text(encoding="utf-8"))
        self.cli("validate")

    def test_migration(self):
        old = self.base / "旧 档案"
        old.mkdir()
        (old / ".hello-state").write_bytes(b"schema_version=3\npackage_id=old-p\nsubject_id=old-s\n")
        (old / "manifest.json").write_bytes(b'{"schema_version":3,"package_id":"old-p","subject_id":"old-s"}')
        (old / "权威").mkdir()
        for n, status in enumerate(["confirmed", "draft"]):
            text = f"---\nclaim_id: CL-{n}\nstatus: {status}\nsource_refs: S-old\nallowed_uses: private\nsensitivity: high\n---\n旧资料\n"
            (old / f"权威/记录{n}.md").write_bytes(text.encode())
        extra = old / "未知.bin"
        extra.write_bytes(b"\x00\xff")
        before, empty = snapshot(old), snapshot(self.root)
        self.call("plan", legacy=self.root, ok=False)
        response = self.call("plan", legacy=old)
        plan = response["mapping"]
        self.assertEqual(set(response["destinations"]), set(plan))
        self.assertEqual((snapshot(old), snapshot(self.root)), (before, empty))
        self.assertEqual(len(plan), len(before))
        extra.write_bytes(b"changed")
        self.call("import", legacy=old, mapping=plan, ok=False)
        extra.write_bytes(b"\x00\xff")
        self.assertEqual(snapshot(self.root), empty)
        self.call("import", legacy=old, mapping=plan, interrupt=True, ok=False)
        self.assertEqual(snapshot(old), before)
        self.call("resume", ok=False)
        self.call("recover")
        rows = list(self.rows().values())
        self.assertEqual(len(rows), len(before))
        for row in rows:
            self.assertEqual((self.root / row["path"]).read_bytes(), before[Path(row["original"])])
            self.assertEqual(row["status"], "pending")
            self.assertEqual(row["path"], response["destinations"][row["original"]])
        for n, status in enumerate(["confirmed", "draft"]):
            row = next(x for x in rows if x.get("legacy_id") == f"CL-{n}")
            self.assertEqual((row["legacy_status"], row["legacy_scope"], row["legacy_source"]),
                             (status, "private", "S-old"))
        self.call("context", id="CL-1", ok=False)
        self.cli("validate")
        extra.write_bytes(b"later")
        self.call("rollback", legacy=old, mapping=plan, ok=False)
        extra.write_bytes(b"\x00\xff")
        self.call("rollback", legacy=old, mapping=plan)
        self.assertEqual(self.rows(), {})
        self.assertFalse(any(x.is_file() for x in (self.root / "05-原始资料").rglob("*")))
        self.assertEqual(snapshot(old), before)
        self.cli("validate")
