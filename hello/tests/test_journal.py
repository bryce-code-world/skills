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
        self.cli("init", "--schema", "4", "--confirmed")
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
        if op not in ("resume", "preview", "context", "plan", "coverage", "asof"):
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

    def approve(self, item, interrupt=False):
        self.call("propose", **item)
        token = self.call("preview", id=item["id"])["review"]
        args = dict(id=item["id"], previous=item["previous"], review=token)
        self.call("accept", **args, interrupt=interrupt, ok=not interrupt)
        if interrupt:
            self.call("resume", ok=False)
            self.call("recover")
            before = snapshot(self.root)
            self.call("accept", **args, ok=False)
            self.assertEqual(before, snapshot(self.root))

    def extract(self, items, *, medium="chat", locator="mock/1", excerpt="我体重68 kg",
                quality="personal", **kwargs):
        return self.call("extract", candidates=items, medium=medium, locator=locator,
                         excerpt=excerpt, quality=quality, **kwargs)

    metric = dict(domain="01.02", type="fact", subject="体重", summary="68 kg",
                  evidence="体重68 kg", occurred="")
    checks = Path("09-档案管理/02-审核与核实/未知与冲突.md")

    def test_revisit_brief_scope(self):
        self.call("turn", **dict(TURN, text="我会画工程图，还在学习渲染。"))
        self.approve(dict(ITEM, text="会画工程图，还在学习渲染", occurred="2022-08-01"))
        self.approve(dict(ITEM, id="C-2", entity="CL-2", scope="private", text="未授权经历",
                          title="私有资料", occurred="2022-08-01"))
        self.approve(dict(ITEM, id="C-3", entity="CL-3", sensitivity="high", text="敏感资料",
                          title="敏感记录", occurred="2022-08-01"))
        cfg = json.loads((self.app / ".hello/config.json").read_bytes())
        args = dict(package_id=cfg["package_id"], owner=cfg["subject_id"], audience="local-ai",
                    purpose="安排绘图练习", expires="2099-01-01")
        brief = self.call("brief", id="CL-1", **args)
        self.assertEqual(brief["source"], SOURCE)
        self.assertEqual(brief["profile_version"], self.version)
        self.assertIn("学习渲染", brief["text"])
        for key in ("limit", "confirmed", "purpose", "audience", "expires"):
            self.assertTrue(brief[key])
        for entity, secret in [("CL-2", "未授权经历"), ("CL-3", "敏感资料")]:
            self.assertNotIn(secret, str(brief))
            self.call("brief", id=entity, ok=False, **args)

    def test_revisit_calendar(self):
        first = self.call("revisit", trigger="first", since="2024-01-31")
        self.assertEqual(first["due"], "2024-02-29")
        self.assertIn("situation", first["verify"])
        quarter = self.call("revisit", trigger="quarterly", since="2024-11-30")
        self.assertEqual(quarter["due"], "2025-02-28")
        self.call("revisit", trigger="quarterly", since="2025-02-29", ok=False)
        self.call("revisit", trigger="other", ok=False)

    def test_revisit(self):
        self.call("turn", **TURN)
        self.approve(dict(ITEM, occurred="2020-01-01"))
        self.call("mark", id="values", status="confirmed_minimum", evidence="C-1")
        self.call("propose", **dict(ITEM, id="C-2", previous="C-1", kind="cognition",
                                    occurred="2021-02-01", text="优先学习"))
        self.assertIn("C-2", self.call("revisit", trigger="first")["pending"])
        self.call("accept", id="C-2", previous="C-1", review=self.call("preview", id="C-2")["review"])
        self.assertIn("values", self.call("revisit", trigger="quarterly")["verify"])
        self.assertIn("C-2", self.call("revisit", trigger="major")["changes"])
        self.approve(dict(ITEM, id="C-3", previous="C-2", occurred="2021-02-02", text="优先阅读"))
        for name, value in [("个人全景档案", "优先阅读"), ("人生时间线", "2021-02-02"),
                            ("个人信息版图", "values"), ("09-档案管理/01-访谈与回访/回访计划", "C-3")]:
            body = (self.root / (name + ".md")).read_text(encoding="utf8")
            self.assertIn(value, body)
            self.assertNotIn("优先学习", body)
        self.assertIn("stale", (self.root / "个人信息版图.md").read_text(encoding="utf8"))
        cfg = json.loads((self.app / ".hello/config.json").read_bytes())
        args = dict(id="CL-1", package_id=cfg["package_id"], owner=cfg["subject_id"],
                    audience="local-ai", purpose="练习", expires="2099-01-01")
        before = snapshot(self.root)
        brief = self.call("brief", **args)
        self.assertEqual(brief["text"], "优先阅读")
        self.assertEqual(brief["candidate"], "C-3")
        self.assertNotIn(TURN["text"], str(brief))
        self.assertEqual(self.call("reflection", **dict(args, audience="self"))["before"], "甲")
        for bad in [dict(owner="other"), dict(expires="2001-01-01"), dict(version=1), dict(audience="public")]:
            self.call("brief", ok=False, **dict(args, **bad))
        self.call("brief", ok=False, authorize=False, **args)
        self.assertEqual(snapshot(self.root), before)
        self.call("withdraw", id="CL-1", reason="撤回")
        self.call("brief", ok=False, **args)
        self.assertNotIn("优先阅读", (self.root / "个人全景档案.md").read_text(encoding="utf8"))

    def test_extract_validation(self):
        before = snapshot(self.root)
        for bad in [None, {}, "bad", [dict(self.metric, entity="CL-1")],
                    [dict(self.metric, domain="01.11")], [dict(self.metric, type="advice")],
                    [dict(self.metric, occurred="2021-02-29")], [dict(self.metric, subject=3)],
                    [dict(self.metric, summary="98 kg")], [self.metric, dict(self.metric, evidence="不存在")]]:
            self.extract(bad, ok=False)
        self.extract([], quality="general", excerpt="通用知识")
        self.extract([self.metric], quality="general", ok=False)
        self.extract([self.metric], authorize=False, ok=False)
        self.extract([])
        self.assertEqual(before, snapshot(self.root))

    def test_extract_report(self):
        report = self.base / "虚构体检.csv"
        report.write_bytes("2022-06-01,体重68 kg\n2023-06-01,体重69 kg\n".encode())
        scan = self.base / "副本.csv"
        shutil.copyfile(report, scan)
        a = dict(self.metric, occurred="2022-06-01", evidence="2022-06-01,体重68 kg")
        b = dict(a, occurred="2023-06-01", summary="69 kg", evidence="2023-06-01,体重69 kg")
        def submit(file, data, **kw):
            return self.extract(data, medium="table", locator="sheet1:R1-R2", legacy=file,
                                excerpt="2022-06-01,体重68 kg 2023-06-01,体重69 kg", **kw)
        submit(report, [dict(a, occurred=b["occurred"])], ok=False)
        submit(report, [a,b])
        before = snapshot(self.root)
        submit(scan, [a,b])
        self.assertEqual(before, snapshot(self.root))
        rows = self.rows()
        self.assertEqual(len([x for x in rows if x.startswith("S-")]), 1)
        self.assertEqual(sorted((r["occurred"],r["text"]) for r in rows.values() if r.get("domain")),
                         [("2022-06-01","68 kg"),("2023-06-01","69 kg")])
        submit(scan, [dict(b, summary="80 kg", evidence="体重80 kg")], ok=False)
        self.assertFalse(list((self.root / "05-原始资料").rglob("*.csv")))
        self.cli("validate")

    def test_extract_d12_disposition(self):
        first = self.extract([self.metric])
        candidate, = self.call("resume")["pending"]
        frozen = snapshot(self.root)
        self.call("skip", id=candidate)
        self.assertEqual(snapshot(self.root), frozen)
        self.assertEqual(self.call("resume")["pending"], [candidate])
        self.call("reject", id=candidate, reason="表述不准确")
        changed = dict(self.metric, summary="重68 kg")
        self.assertEqual(self.extract([changed])["added"], 0)
        self.assertEqual(self.call("resume")["pending"], [])
        other = self.extract([changed], locator="mock/2")
        self.assertNotEqual(first["source"], other["source"])
        later, = self.call("resume")["pending"]
        self.assertNotEqual(later, candidate)
        self.extract([changed], locator="mock/3")
        self.assertEqual(len(self.call("preview", id=later)["support"]), 1)
        self.assertFalse(any(row["status"] == "accepted" for row in self.rows().values()))
        self.call("withdraw", id=other["source"], reason="撤回该来源")
        frozen = snapshot(self.root)
        self.extract([changed], locator="mock/2", ok=False)
        self.assertEqual(frozen, snapshot(self.root))

    def test_extract_merge(self):
        files = ["个人全景档案.md","04-人生经历/个人变化日志.md","09-档案管理/01-访谈与回访/主题覆盖矩阵.md"]
        self.call("turn", **dict(TURN, text="我的测量值为68 kg"))
        before = snapshot(self.root)
        self.extract([self.metric])
        cid, = self.call("resume")["pending"]
        self.extract([dict(self.metric, evidence="测量值为68 kg")], medium="interview",
                     source=SOURCE, locator="T-0001", excerpt="我的测量值为68 kg")
        self.assertEqual(self.call("resume")["pending"], [cid])
        self.assertEqual(self.call("preview", id=cid)["support"][0]["source"], SOURCE)
        self.extract([dict(self.metric, summary="70 kg", evidence="体重70 kg")],
                     locator="mock/2", excerpt="我体重70 kg")
        other, = set(self.call("resume")["pending"])-{cid}
        self.assertIn(cid, (self.root / self.checks).read_text(encoding="utf8"))
        req = dict(ITEM, id=cid, source=self.rows()[cid]["source"], text="68 kg", title="体重",
                   topic="01-物理世界/02-身体健康/04-体检与检查", occurred="未知", scope="private", sensitivity="high")
        self.call("propose", **req, ok=False)
        self.call("reject", id=other, reason="有误")
        self.extract([dict(self.metric, summary="70 kg", evidence="体重70 kg")],
                     locator="mock/2", excerpt="我体重70 kg")
        self.assertEqual(self.call("resume")["pending"], [cid])
        self.call("propose", **dict(req, scope="context"), ok=False)
        for path in files:
            self.assertEqual(before.get(Path(path)), snapshot(self.root).get(Path(path)))
        self.approve(req)
        self.call("context", id="CL-1", ok=False)
        self.assertEqual(self.rows()[cid]["status"], "accepted")
        self.assertNotIn(None, self.rows()[cid].values(), "portable index accepts no JSON nulls")
        self.cli("validate")

    def test_extract_paraphrase(self):
        meaning = dict(domain="03.03", type="belief", subject="职业取舍", occurred="",
                       summary="时间更重要", evidence="对我而言时间更重要")
        self.extract([meaning], excerpt=meaning["evidence"])
        cid, = self.call("resume")["pending"]
        alt = dict(meaning, summary="先看自由时间", evidence="我先看自由时间")
        self.extract([alt], excerpt=alt["evidence"], locator="mock/2", equivalent=cid)
        self.assertEqual([cid], self.call("resume")["pending"])
        proof = self.call("preview", id=cid)["support"][0]
        self.assertEqual(proof["evidence"], alt["evidence"])
        self.call("withdraw", id=proof["source"], reason="撤回补充")
        self.assertEqual([], self.call("preview", id=cid)["support"])
        self.call("withdraw", id=self.rows()[cid]["source"], reason="撤回")
        self.assertEqual([], self.call("resume")["pending"])
        self.extract([meaning], excerpt=meaning["evidence"], ok=False)

    def test_extract_existing(self):
        self.call("turn", **dict(TURN, text="原记录体重66 kg"))
        self.approve(dict(ITEM, text="66 kg", title="体重", occurred="未知",
                          topic="01-物理世界/02-身体健康/04-体检与检查"))
        self.extract([self.metric])
        cid, = self.call("resume")["pending"]
        self.assertIn(cid, (self.root/self.checks).read_text(encoding="utf8"))
        self.assertEqual("C-1", self.call("preview", id=cid)["after"]["related"])
        self.assertEqual(self.call("context", id="CL-1")["text"], "66 kg")
        self.call("reject", id=cid, reason="误读")
        self.assertNotIn(cid, (self.root/self.checks).read_text(encoding="utf8"))

    def test_extract_scan(self):
        original = self.base / "报告扫描件.bin"
        original.write_bytes(b"\0fixture\xff")
        duplicate = self.base / "扫描副本.bin"
        shutil.copyfile(original, duplicate)
        args = dict(medium="image", locator="虚构报告A/第1页", excerpt="体重68 kg")
        self.extract([self.metric], legacy=original, **args, ok=False)
        self.extract([self.metric], legacy=original, **args, verified="yes")
        before = snapshot(self.root)
        self.extract([self.metric], legacy=duplicate, **args, verified="yes")
        self.assertEqual(before, snapshot(self.root))
        self.assertEqual(len(self.rows()), 2)
        self.extract([self.metric], medium="text", legacy=duplicate, excerpt="体重68 kg", ok=False)
        self.assertEqual(before, snapshot(self.root))

    def test_extract_sources(self):
        for medium in ["document","image","text"]:
            file = self.base / medium
            file.write_bytes((medium+" 体重68 kg").encode())
            if medium=="image":
                self.extract([], medium=medium, legacy=file, locator="p2", quality="unreadable", excerpt="")
                self.assertIn("p2", (self.root / self.checks).read_text(encoding="utf8"))
            else:
                self.extract([self.metric], medium=medium, legacy=file, locator="p1", excerpt="体重68 kg", verified="yes")
        cid, = self.call("resume")["pending"]
        self.call("reject", id=cid, reason="不采纳")
        self.extract([self.metric], medium="text", legacy=file, locator="p1", excerpt="体重68 kg")
        self.assertEqual(self.call("resume")["pending"], [])
        self.cli("validate")

    def test_history_move(self):
        log = self.root / "04-人生经历/个人变化日志.md"
        self.call("turn", **dict(TURN, text="虚构：2020年元旦起住青城，2023年5月1日搬到白城。"))
        home = dict(ITEM, topic="01-物理世界/09-生活与环境/01-居住环境",
                    title="住所", text="青城", occurred="2020-01-01")
        self.approve(home)
        self.assertFalse(log.exists())
        move = dict(home, id="C-2", previous="C-1", text="白城", kind="reality", occurred="2023-05-01")
        for day in ("2019-01-01", "2023-02-29", "2020-01-01"):
            self.call("propose", **dict(move, occurred=day), ok=False)
        self.approve(move, interrupt=True)
        self.assertEqual(self.rows()["C-1"]["until"], "2023-05-01")
        body = log.read_text(encoding="utf8")
        self.assertEqual(body.count("青城 → 白城"), 1)
        self.assertIn("原因 未知", body)
        before = snapshot(self.root)
        for day, value in [("2019-12-31", None), ("2023-04-30", "青城"), ("2023-05-01", "白城")]:
            self.assertEqual(self.call("asof", id="CL-1", date=day).get("text"), value)
        self.assertEqual(self.call("context", id="CL-1")["text"], "白城")
        self.assertNotIn("C-1 ", (self.root / "个人全景档案.md").read_text(encoding="utf8"))
        self.assertEqual(before, snapshot(self.root))
        self.call("withdraw", id="CL-1", reason="撤回")
        self.call("context", id="CL-1", ok=False)
        self.assertNotIn("text", self.call("asof", id="CL-1", date="2021-01-01"))
        self.assertNotIn("白城", log.read_text(encoding="utf8"))
        self.cli("validate")

    def test_history_values(self):
        log = self.root / "04-人生经历/个人变化日志.md"
        self.call("turn", **dict(TURN, text="虚构：原先收入优先，后来想照顾家人，时间优先。"))
        first = dict(ITEM, topic="03-精神世界/03-价值观/02-价值优先级",
                     title="职业取舍", text="收入优先", occurred="2018-01-01")
        self.approve(first)
        self.approve(dict(first, kind="correction", previous="C-1", id="C-2", occurred="2019-01-01"))
        self.assertFalse(log.exists())
        self.assertNotIn("text", self.call("asof", id="CL-1", date="2018-10-10"))
        source = self.call("turn", **dict(TURN, turn="T-0002", text="2022年元旦起，照顾家人，时间优先"))["source"]
        self.approve(dict(first, previous="C-2", id="C-3", kind="cognition", source=source,
                          cause="照顾家人", text="时间优先", occurred="2022-01-01"))
        self.assertEqual(self.call("asof", id="CL-1", date="2021-12-31")["text"], "收入优先")
        self.assertEqual(self.call("asof", id="CL-1", date="2022-01-01")["text"], "时间优先")
        self.assertIn("原因 照顾家人", log.read_text(encoding="utf8"))
        self.call("withdraw", id=SOURCE, reason="停用旧来源")
        self.assertNotIn("收入优先", log.read_text(encoding="utf8"))
        self.assertNotIn("text", self.call("asof", id="CL-1", date="2021-12-31"))
        self.assertEqual(self.call("context", id="CL-1")["text"], "时间优先")
        self.cli("validate")

    def test_history_revision(self):
        log = self.root / "04-人生经历/个人变化日志.md"
        self.call("turn", **dict(TURN, text="虚构：2019年收入优先，改为自由优先，年份从2021更正为2022。"))
        self.approve(dict(ITEM, text="收入优先", occurred="2019-01-01"))
        change = dict(ITEM, previous="C-1", kind="cognition", text="自由优先", occurred="2021-02-01", id="C-2")
        self.approve(change)
        self.approve(dict(change, previous="C-2", id="C-3", kind="correction", occurred="2022-02-01"))
        self.assertEqual(self.call("asof", id="CL-1", date="2021-06-01")["text"], "收入优先")
        self.assertEqual(self.rows()["C-1"]["until"], "2022-02-01")
        self.assertEqual(log.read_text(encoding="utf8").count("H-C-2"), 1)
        self.assertNotIn("2021-02-01", log.read_text(encoding="utf8"))
        self.call("asof", id="CL-1", date="2022-02-29", ok=False)
        self.cli("validate")

    def test_history_backfill(self):
        self.call("turn", **dict(TURN, text="虚构：2012年毕业，2019年入职，目前住海城。"))
        self.approve(dict(ITEM, occurred="2020-01-01", text="海城"))
        for n, year, title in [(2, 2019, "入职"), (3, 2012, "毕业")]:
            self.approve(dict(ITEM, id=f"C-{n}", entity=f"E-{n}", title=title, text=title,
                              topic=f"04-人生经历/02-重要事件/{year}", occurred=f"{year}-06-01", kind="supplement"))
        timeline = (self.root / "人生时间线.md").read_text(encoding="utf8")
        self.assertLess(timeline.index("毕业"), timeline.index("入职"))
        self.approve(dict(ITEM, id="C-4", previous="C-3", entity="E-3", title="毕业", text="毕业",
                          topic="04-人生经历/02-重要事件/2013", occurred="2013-06-01", kind="correction"))
        timeline = (self.root / "人生时间线.md").read_text(encoding="utf8")
        self.assertIn("2013-06-01", timeline)
        self.assertNotIn("2012", timeline)
        self.assertEqual(self.call("context", id="CL-1")["text"], "海城")
        self.assertFalse((self.root / "04-人生经历/个人变化日志.md").exists())
        self.cli("validate")

    def test_coverage_map(self):
        template = self.app / "assets/profile-templates/target-package/主题覆盖矩阵.md"
        matrix = self.root / "09-档案管理/01-访谈与回访/主题覆盖矩阵.md"
        self.assertEqual(matrix.read_bytes(), template.read_bytes())
        spec = json.loads((self.app / "assets/directory-schema.json").read_bytes())
        paths = {p for p in spec["paths"] if p[:2] in ("01","02","03") and p.count("/") == 2}
        domains, topics, mapped = set(), set(), set()
        for line in template.read_text(encoding="utf8").splitlines():
            if not line.startswith("| "):
                continue
            cells = line.split(" | ")
            if cells[2] == "领域":
                domains.add(cells[1] + "/")
                mapped.update(cells[4].split(","))
            elif cells[2] in ("基线必答", "可长期补充"):
                topics.add(cells[0][2:])
        self.assertEqual((len(topics), len(domains)), (17, 31))
        self.assertEqual(mapped, topics)
        self.assertEqual(domains, paths)
        before = snapshot(self.root)
        info = self.call("coverage")
        self.assertEqual(set(info["states"]), topics | {p[:2]+"."+p.split("/")[1][:2] for p in paths})
        self.assertEqual(set(info["states"].values()), {"not_started"})
        self.assertFalse(info["baseline_ready"])
        self.assertFalse(info["coverage_complete"])
        self.assertEqual(before, snapshot(self.root))

    def test_coverage_evidence(self):
        matrix = self.root / "09-档案管理/01-访谈与回访/主题覆盖矩阵.md"
        matrix.write_bytes("# 主题覆盖矩阵\n\n主题编号、覆盖状态和最低证据\n".encode())
        self.cli("rebuild-index", "--confirmed")
        previous = matrix.read_bytes()
        self.assertEqual(self.call("coverage")["states"]["situation"], "not_started")
        self.assertEqual(matrix.read_bytes(), previous)
        self.call("mark", id="situation", status="confirmed_minimum", evidence="C-1", ok=False)
        self.call("mark", id="health", status="declined", authorize=False, ok=False)
        self.call("mark", id="fake", status="declined", ok=False)
        self.call("turn", **TURN)
        self.call("propose", **ITEM)
        self.call("mark", id="situation", status="confirmed_minimum", evidence="C-1", ok=False)
        token = self.call("preview", id="C-1")["review"]
        self.call("accept", id="C-1", previous="new", review=token)
        self.call("mark", id="situation", status="confirmed_minimum", evidence="C-1")
        for key in ("chapters", "work", "capability"):
            self.call("mark", id=key, status="not_applicable")
        self.call("mark", id="health", status="declined")
        self.call("mark", id="values", status="conflicted", evidence=SOURCE)
        self.call("mark", id="03.06", status="deepened", evidence="C-1")
        info = self.call("coverage")
        self.assertTrue(info["baseline_ready"])
        self.assertFalse(info["coverage_complete"])
        for key, value in {"health": "declined", "work": "not_applicable", "values": "conflicted",
                           "emotion": "not_started", "03.06": "deepened", "03.05": "not_started"}.items():
            self.assertEqual(info["states"][key], value)
        self.call("withdraw", id=SOURCE, reason="撤回")
        info = self.call("coverage")
        self.assertFalse(info["baseline_ready"])
        self.assertEqual(info["states"]["03.06"], "stale")
        self.cli("validate")

    def test_exploration(self):
        self.call("turn", **dict(TURN, text="我想自己安排周末。"))
        other = self.call("turn", **dict(TURN, turn="T-0002", text="我主动接了周末班。"))["source"]
        item = dict(id="X-1", kind="03", left=SOURCE, right=other, difference="希望自主，却主动排班",
                    support="上月曾拒绝加班", counter="这次主动报名", hypothesis="可能偏好固定作息")
        self.call("explore", **dict(item, right=SOURCE), ok=False)
        self.call("explore", **item, authorize=False, ok=False)
        self.call("explore", **item)
        path = self.root / "07-认知探索/03-言行差异/X-1-对照.md"
        for field in ("left", "right", "difference", "support", "counter", "hypothesis"):
            self.assertIn(item[field], path.read_text(encoding="utf8"))
        self.call("reflect", id="X-1", decision="unknown")
        self.assertIn("unknown", path.read_text(encoding="utf8"))
        self.call("reflect", id="X-1", decision="corrected", response="是想和同事换班")
        self.assertIn("是想和同事换班", path.read_text(encoding="utf8"))
        self.call("reflect", id="X-1", decision="denied")
        self.call("reflect", id="X-1", decision="endorsed", ok=False)
        self.call("context", id="X-1", ok=False)
        self.call("propose", **dict(ITEM, source="X-1"), ok=False)
        self.assertEqual(self.call("resume")["question"], "")
        self.assertNotIn(item["hypothesis"], (self.root / "个人全景档案.md").read_text(encoding="utf8"))
        self.call("explore", **dict(item, id="X-2", kind="06", hypothesis="可能在意同事之间的互助"))
        self.call("withdraw", id=SOURCE, reason="撤回")
        self.call("reflect", id="X-2", decision="endorsed", ok=False)
        self.cli("validate")

    def test_decline_stops_cursor(self):
        self.call("turn", **TURN, focus="health")
        self.call("mark", id="health", status="declined")
        paused = self.call("resume")
        self.assertEqual((paused["question"], paused["streak"]), ("", 0))
        self.assertEqual(self.call("coverage")["states"]["health"], "declined")

    def test_declined_domain(self):
        self.call("turn", **TURN, focus="values")
        self.call("mark", id="03.06", status="declined")
        self.assertEqual(self.call("resume")["question"], "")
        states = self.call("coverage")["states"]
        self.assertEqual((states["values"], states["03.06"]), ("not_started", "declined"))

    def test_interview_pacing(self):
        self.call("turn", **TURN, focus="missing", ok=False)
        for n in range(1, 7):
            fields = dict(TURN, turn=f"T-{n:04}", focus="values")
            result = self.call("turn", **fields)
            self.assertEqual(result["streak"], n)
            self.assertEqual(result["checkpoint"], n == 6)
        self.call("turn", **fields)
        self.assertEqual(self.call("resume")["streak"], 6)
        self.assertTrue(self.call("resume")["checkpoint"])
        self.call("turn", **dict(TURN, turn="T-0007", focus="emotion"))
        self.assertEqual(self.call("resume")["streak"], 1)
        self.call("pause")
        paused = self.call("resume")
        self.assertEqual((paused["question"], paused["streak"]), ("", 0))
        self.cli("validate")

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
