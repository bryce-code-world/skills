"""Public entry points, disposable installations, fictional profiles only."""
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import test_journal as j

APP = j.SKILL
ADMIN = Path("_档案管理/系统/资料包")
REVIEW = ADMIN / "候选处置索引.json"
TOPIC = "06-内心与偏好/价值次序与底线.md"
TURN = dict(j.TURN, subject="绘画练习")
ITEM = dict(j.ITEM, topic="value")
S = j.SOURCE


class Reader(unittest.TestCase):
    cli = j.Journal.cli
    call = j.Journal.call
    approve = j.Journal.approve
    extract = j.Journal.extract

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="hello-reader-")
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.app = self.base / "虚构 安装"
        self.root = self.base / "档案 A"
        self.request = self.base / "request.json"
        self.adapter = os.environ.get("HELLO_TEST_ADAPTER", "py")
        for name in ("assets", "scripts"):
            j.shutil.copytree(APP / name, self.app / name)
        self.cli("init", "--confirmed")
        self.version = self.progress = 1

    def doc(self, rel):
        return (self.root / rel).read_text("utf8")

    def rows(self):
        return json.loads((self.root / REVIEW).read_bytes())

    def test_start_small_and_track_evidence(self):
        self.assertEqual(self.cli("status")["schema_version"], 5)
        self.assertEqual({p.name for p in self.root.iterdir()}, {"首页.md", "随手记.md", "_档案管理"})
        self.assertNotIn("系统/", self.doc("首页.md"))
        self.assertIn("O-184", self.doc("_档案管理/信息版图.md"))
        note = self.root / "随手记.md"
        note.write_bytes("不读取的私人笔记".encode())
        self.assertEqual(self.call("resume")["pending"], [])
        states = self.call("coverage")["states"]
        self.assertEqual(len(states), 232)
        self.call("mark", id="O-184", status="confirmed_minimum", evidence="C-404", ok=False)
        self.call("mark", id="O-184", status="declined")
        self.assertEqual(self.call("coverage")["states"]["O-184"], "declined")
        self.assertEqual(note.read_text("utf8"), "不读取的私人笔记")
        self.assertFalse(any("私人笔记" in str(data) for p, data in j.snapshot(self.root).items()
                             if p.name != "随手记.md"))
        self.cli("validate")

    def test_session_shared_page_changes_and_withdrawal(self):
        self.call("turn", **TURN)
        self.call("turn", **dict(TURN, turn="T-0002", text="选择二"))
        turns = list((self.root / "10-原件与访谈/访谈/2031").glob("*.md"))
        self.assertEqual(len(turns), 1)
        self.assertIn("绘画练习", turns[0].name)
        self.assertIn(S, turns[0].read_text("utf8"))
        self.assertIn("T-0002", turns[0].read_text("utf8"))
        self.approve(dict(ITEM, occurred="2031-03-02"), interrupt=True)
        self.approve(dict(ITEM, id="C-2", entity="CL-2", title="另外一条", text="乙",
                          source=S[:-1] + "2"))
        self.call("mark", id="O-001", status="confirmed_minimum", evidence="C-1")
        self.assertEqual(self.doc(TOPIC).count("另外一条"), 1)
        self.assertIn("C-1", self.doc(TOPIC))
        self.assertNotIn("text", self.rows()["C-1"])
        self.assertEqual(self.call("context", id="CL-1")["text"], "甲")
        self.approve(dict(ITEM, id="C-3", previous="C-1", occurred="2032-01-01",
                          text="后来改成丙", kind="reality"))
        self.assertEqual(self.call("asof", id="CL-1", date="2031-04-01")["text"], "甲")
        self.assertIn("现实变化", self.doc("07-经历与变化/变化记录.md"))
        self.call("withdraw", id=S, reason="不再使用")
        self.assertNotIn("后来改成丙", self.doc(TOPIC))
        for k in (S, "C-1", "C-3"):
            self.assertNotIn("text", self.rows()[k])
        self.assertEqual(self.call("context", id="CL-2")["text"], "乙")
        self.assertEqual(self.call("coverage")["states"]["O-001"], "stale")
        self.call("context", id="CL-1", ok=False)
        self.cli("validate")

    def test_hand_edit_never_overwritten_or_silently_trusted(self):
        self.call("turn", **TURN)
        self.approve(ITEM)
        doc = self.root / TOPIC
        doc.write_bytes(doc.read_bytes() + "直接手记".encode())
        before = j.snapshot(self.root)
        self.cli("validate", ok=False)
        self.cli("rebuild-index", "--confirmed", ok=False)
        self.call("context", id="CL-1", ok=False)
        self.call("withdraw", id=S, reason="test", ok=False)
        self.assertEqual(before, j.snapshot(self.root))

    def review(self, *args, ok=True):
        cmd = [sys.executable, "-B", "-X", "utf8", self.app / "scripts/review_edit.py",
               "--root", self.root, *args]
        result = subprocess.run(cmd, cwd=self.base, capture_output=True, timeout=90)
        self.assertEqual(result.stderr, b"")
        data = json.loads(result.stdout)
        self.assertEqual((result.returncode, data["ok"]), (0, True) if ok else (2, False), data)
        return data

    def test_reviewed_hand_edits_preserve_managed_body(self):
        self.call("turn", **TURN)
        self.approve(ITEM)
        doc = self.root / TOPIC
        old = self.base / "核对前.md"
        old.write_bytes(doc.read_bytes())
        doc.write_bytes(old.read_bytes().replace("甲".encode(), "手改过".encode()))
        self.review("--file", TOPIC, "--before", old, ok=False)
        doc.write_bytes(old.read_bytes() + "私人补记".encode())
        args = ["--file", TOPIC]
        token = self.review(*args)["fingerprint"]
        self.review(*args, "--apply", "--expected", token, ok=False)
        doc.write_bytes(doc.read_bytes() + "有新变化".encode())
        self.review(*args, "--apply", "--confirmed", "--expected", token, ok=False)
        more = "01-生活与健康/连续记录/练习-2031.csv"
        (self.root / more).parent.mkdir(parents=True)
        (self.root / more).write_bytes("日期,单位,记录\n".encode())
        self.review(*args, ok=False)
        batch = [*args, "--file", more]
        token = self.review(*batch)["fingerprint"]
        reply = self.review(*batch, "--apply", "--confirmed", "--expected", token)
        self.version = reply["profile_version"]
        self.assertIn("私人补记", self.doc(TOPIC).split("<!-- hello:journal -->")[0])
        self.assertEqual(self.call("context", id="CL-1")["text"], "甲")
        old.write_bytes(doc.read_bytes())
        doc.write_bytes(old.read_bytes().replace("私人补记".encode(), "更正补记".encode()))
        self.review(*args, ok=False)
        token = self.review(*args, "--before", old)["fingerprint"]
        self.version = self.review(*args, "--before", old, "--apply", "--confirmed",
                                   "--expected", token)["profile_version"]
        self.call("withdraw", id=S, reason="test")
        self.assertIn("更正补记", self.doc(TOPIC))
        self.assertNotIn("<!-- hello:entry", self.doc(TOPIC))
        self.assertNotIn("私人补记", self.doc(ADMIN / "手工核对.json"))
        self.cli("validate")

    def test_recovery_checks_unrelated_changes(self):
        self.call("turn", **TURN, interrupt=True, ok=False)
        permissions = self.root / "_档案管理/使用说明.md"
        before = permissions.read_bytes()
        permissions.write_bytes(before + b"unreviewed")
        self.call("recover", ok=False)
        self.assertTrue(permissions.read_bytes().endswith(b"unreviewed"))
        permissions.write_bytes(before)
        self.call("recover")
        self.cli("validate")

    def test_original_and_private_output_dependencies(self):
        src = self.base / "两张便笺.txt"
        src.write_bytes("甲\r\n乙\r\n".encode())
        data = dict(legacy=src, category="手记", year="2031", name=src.name,
                    sha256=sha256(src.read_bytes()).hexdigest())
        self.call("original", **dict(data, sha256="0"*64), ok=False)
        self.call("original", **dict(data, name="../不允许.txt"), ok=False)
        reply = self.call("original", **data)
        self.assertEqual(src.read_bytes(), (self.root / reply["path"]).read_bytes())
        self.assertIn(reply["source"], self.doc("10-原件与访谈/资料索引.md"))
        self.call("original", **data, ok=False)
        self.approve(dict(ITEM, sensitivity="high", scope="private", source=reply["source"]))
        out = self.base / "草稿.md"
        out.write_bytes(b"# Draft\n")
        usage = dict(legacy=out, name=out.name, purpose="回顾", edition="第一稿", audience="self",
                     feedback="待本人核对", evidence="C-1", sha256=sha256(out.read_bytes()).hexdigest())
        self.call("output", **dict(usage, audience="other"), ok=False)
        self.call("output", **dict(usage, evidence="C-999"), ok=False)
        result = self.call("output", **usage)
        self.assertEqual((self.root / result["path"]).read_bytes(), out.read_bytes())
        note = "11-应用成果/回顾/第一稿/说明.md"
        self.assertIn(reply["source"], self.doc(note))
        self.assertIn("第一稿", self.doc("首页.md"))
        self.call("output", **usage, ok=False)
        self.call("withdraw", id=reply["source"], reason="不再使用")
        self.assertIn("已失效", self.doc(note))
        self.assertEqual((self.root / reply["path"]).read_bytes(), src.read_bytes())
        self.call("output", **dict(usage, edition="第二稿"), ok=False)
        self.cli("validate")

    def test_cross_year_commitment(self):
        self.call("turn", **TURN)
        item = dict(ITEM, topic="promise", title="轮值", occurred="2031-12-27",
                    phase="promised", due="2032-01-18", text="周日轮一次")
        self.approve(item)
        self.approve(dict(item, id="C-2", phase="blocked", previous="C-1",
                          occurred="2032-01-11", kind="reality", text="需要换班"))
        self.assertIn("需要换班", self.doc("08-目标与约定/事项与约定/2031.md"))
        self.assertFalse((self.root / "08-目标与约定/事项与约定/2032.md").exists())
        self.assertIn("受阻", self.doc("08-目标与约定/进行中.md"))
        self.assertNotIn("需要换班", self.doc("首页.md"))
        self.call("propose", **dict(ITEM, topic="project", title="..", id="C-7", entity="CL-3"), ok=False)
        self.cli("validate")

    def observation(self, num, chance, text="选择甲", occurred=None):
        occurred = occurred or datetime.now(timezone.utc).date().isoformat()
        sid = self.call("turn", **dict(TURN, turn="T-"+str(num), text=text))["source"]
        self.approve(dict(ITEM, entity=f"E-{num}", id=f"C-{num}", topic="event", title=f"绘画{num}",
                          text=text, occurred=occurred, source=sid, occurrence=chance))
        return sid

    def test_no_training_leakage_and_two_tests_after_revision(self):
        left = self.observation(1, "A-1")
        right = self.observation(2, "A-2")
        sample = dict(id="X-1", kind="04", left=left, right=right, difference="环境变了",
                      support="两次都先问", counter="有紧急时限", hypothesis="可能先问")
        self.call("explore", **dict(sample, right=left), ok=False)
        self.call("explore", **sample)
        self.call("reflect", id="X-1", decision="endorsed")
        original = dict(id="J-1", title="意见有分歧时怎么选", exploration="X-1",
                        first="C-1", second="C-2", conditions="备选不止一种",
                        hypothesis="总会委托选择", criterion="最后由谁决定", confidence="中")
        self.call("rule", **dict(original, second="C-1"), ok=False)
        self.call("rule", **original)
        p = dict(id="P-1", rule="J-1", opportunity="A-3", mode="initial",
                 inputs="同一活动", expected="委托", baseline="自己")
        self.call("predict", **dict(p, opportunity="A-1"), ok=False)
        self.call("assess", id="J-1", decision="pause", reason="暂缓")
        self.call("predict", **p, ok=False)
        self.call("assess", id="J-1", decision="resume", reason="本人同意恢复")
        self.call("predict", **dict(p, id="P-0", opportunity="A-0"))
        self.observation(0, "A-0", "自己", occurred="2001-03-03")
        self.call("reveal", id="P-0", event="C-0", actual="自己", quality="observed", ok=False)
        self.call("reveal", id="P-0", quality="known")
        self.call("predict", **p)
        self.call("predict", **dict(p, expected="自己"), ok=False)
        self.call("reveal", id="P-1", event="C-1", actual="自己", quality="observed", ok=False)
        self.observation(3, "A-3", "自己")
        self.call("reveal", id="P-1", event="C-3", actual="委托", quality="observed", ok=False)
        self.call("reveal", id="P-1", event="C-3", actual="自己", quality="observed")
        self.call("propose", **dict(ITEM, entity="E-3", id="C-31", topic="event", title="绘画3",
                                    previous="C-3", text="补充", occurred="2031-03-02",
                                    occurrence="A-31"), ok=False)
        self.call("revise", id="J-2", previous="J-1", basis="P-1", reason="席位有限时不再委托",
                  conditions="同一活动席位有限", hypothesis="有限时自己选择", confidence="中", criterion="最后由谁决定")
        again = dict(p, id="P-2", rule="J-2", mode="repair", original="委托", expected="自己")
        self.call("predict", **again, ok=False)
        self.call("predict", **dict(again, opportunity="A-4"))
        self.call("predict", **dict(again, id="P-20", opportunity="A-20", expected="委托", mode="preserve"))
        s4 = self.observation(4, "A-4", "自己")
        self.call("reveal", id="P-2", event="C-4", actual="自己", quality="observed")
        self.approve(dict(ITEM, id="C-20", entity="E-20", topic="event", title="重复来源",
                          occurred="2031-03-02", source=s4, text="委托", occurrence="A-20"))
        self.call("reveal", id="P-20", event="C-20", actual="委托", quality="observed", ok=False)
        self.call("reveal", id="P-20", quality="missing")
        self.assertIn("还需保留原有表现", self.doc("09-判断与验证/等待复验.md"))
        self.assertNotIn("还需纠正旧错", self.doc("09-判断与验证/等待复验.md"))
        self.call("assess", id="J-2", decision="retain", reason="仅一个新样本", ok=False)
        self.call("predict", **dict(again, id="P-3", opportunity="A-5", expected="委托", mode="preserve"))
        self.observation(5, "A-5", "委托")
        self.call("reveal", id="P-3", event="C-5", actual="委托", quality="prompted")
        self.call("assess", id="J-2", decision="retain", reason="受提示不算通过", ok=False)
        self.call("predict", **dict(again, id="P-4", opportunity="A-6", expected="委托", mode="preserve"))
        self.observation(6, "A-6", "委托")
        self.call("reveal", id="P-4", event="C-6", actual="委托", quality="observed")
        self.call("assess", id="J-2", decision="retain", reason="只在同类活动中暂用")
        page = "09-判断与验证/判断/意见有分歧时怎么选.md"
        for word in ("J-1", "J-2", "P-4", "只在同类活动中暂用"):
            self.assertIn(word, self.doc(page))
        self.assertEqual(len(list((self.root / "09-判断与验证/检验").rglob("*.md"))), 6)
        self.call("withdraw", id=S.split("-T-")[0] + "-T-6", reason="复验依据撤回")
        self.assertNotIn("只在同类活动中暂用", self.doc(page))
        self.call("assess", id="J-2", decision="retain", reason="已失去复验", ok=False)
        self.call("withdraw", id=left, reason="来源撤回")
        self.assertIn("已失效", self.doc(page))
        self.assertNotIn("总会委托选择", self.doc(page))
        self.assertNotIn("可能先问", self.doc("09-判断与验证/待探索的问题.md"))
        self.call("predict", **dict(again, id="P-5", opportunity="A-7"), ok=False)
        self.cli("validate")


if __name__ == "__main__":
    unittest.main()
