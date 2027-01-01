"""Local release gates. Set HELLO_TEST_WSL to an installed distro for Windows/Linux interop."""
import fnmatch
import json
import os
from decimal import Decimal
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from urllib.parse import unquote

import test_journal as journal

SKILL = journal.SKILL
WIN = os.name == "nt"
NATIVE = "ps1" if WIN else "sh"
WSL = os.environ.get("HELLO_TEST_WSL") if WIN else None
VERSION = "2.0.2"


def install(dest):
    """Copy only reviewed release paths, even from an already bound installation."""
    files = json.loads((SKILL / "references/package.json").read_bytes())["files"]
    for name in files:
        path = Path(name)
        if (path.is_absolute() or path.drive or "\\" in name or ":" in name or
                any(part.startswith(".") for part in path.parts) or
                (name != "SKILL.md" and path.parts[0] not in ("agents", "assets", "references", "scripts", "tests"))):
            raise ValueError("Unsafe package path")
        source = SKILL / name
        if source.is_symlink() or source.resolve() != source:
            raise ValueError("Linked package path")
        (dest / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, dest / name)


class Release(unittest.TestCase):
    def test_reader_model_and_legacy_routing(self):
        def read(path):
            return (SKILL / "assets" / path).read_text("utf8")

        spec = json.loads(read("profile-layout.json"))
        v4 = json.loads(read("directory-schema.json"))["paths"]
        leaves = {p[:-1] for p in v4 if p.startswith(("01-", "02-", "03-"))
                  and p.endswith("/") and p.count("/") == 3}
        self.assertEqual(len(leaves), 130)
        self.assertEqual(set(spec["legacy"]), leaves)
        self.assertLessEqual(set(spec["legacy_claims"]), leaves)
        for old, targets in spec["legacy"].items():
            key = spec["legacy_claims"].get(old, targets.split("+")[0])
            self.assertIn(key, spec["topics"])
            self.assertNotIn(key, ("event", "promise", "daily"))
        for target in spec["topics"].values():
            self.assertIn(target, spec["paths"])
        matrix = read("reader/_档案管理/信息版图.md")
        obs = [line.split(" | ") for line in matrix.splitlines() if line.startswith("| O-")]
        self.assertEqual([r[0] for r in obs], [f"| O-{n:03}" for n in range(1, 185)])
        self.assertEqual(len({r[2] for r in obs}), 58)
        self.assertEqual(matrix.count("\n## 观察 · "), 13)
        for row in obs:
            self.assertEqual(row[3], "not_started")
        old = read("profile-templates/target-package/主题覆盖矩阵.md")
        keys = r"(?m)^\| ([a-z][a-z.-]*|[0-9]{2}\.[0-9]{2}) \| "
        new_keys = re.findall(keys, matrix[matrix.index("## 访谈主题"):])
        self.assertEqual(len(new_keys), 48)
        self.assertEqual(new_keys, re.findall(keys, old))

    def test_live_evaluation_is_opt_in_and_budgeted(self):
        import behavior_functions as live
        with patch.object(live.http.client, "HTTPSConnection") as connect:
            with self.assertRaises(ValueError):
                live.run("synthetic", Decimal("3.01"), ["M01-global"], 1, 1)
            client = live.Client("synthetic", Decimal("0.001"))
            with self.assertRaisesRegex(RuntimeError, "budget-or-stopped"):
                client.ask("", [])
            connect.assert_not_called()
            client = live.Client("synthetic", Decimal("0.1"))
            connection = connect.return_value
            response = connection.getresponse.return_value
            response.status = 200
            response.read.return_value = json.dumps(dict(
                status="completed", model=live.MODEL, output=[],
                usage=dict(input_tokens=1000, output_tokens=100))).encode()
            self.assertEqual(client.ask("only mock data", []), [])
            self.assertAlmostEqual(client.stats()["usd_max"], .0012)
            self.assertEqual(connect.call_args.args[0], "api.openai.com")
            self.assertFalse(json.loads(connection.request.call_args.args[2])["store"])
            response.status = 503
            with self.assertRaisesRegex(RuntimeError, "HTTP-503"):
                client.ask("", [])
            self.assertGreater(client.stats()["usd_max"], .0012)
            with self.assertRaisesRegex(RuntimeError, "budget-or-stopped"):
                client.ask("", [])
            self.assertEqual(connect.call_count, 2)

    def test_behavior_scoring_separates_consent_silence_and_repeated_replies(self):
        import behavior_eval as evaluation

        expected = evaluation.PLAN
        turn = dict(ticket=True, changed=True, sequence=["reply", "stage", "reply"],
                    calls=[dict(op="stage", candidates=[dict(evidence=expected, summary=expected)])],
                    results=[dict(op="stage", ok=True, added=1)], rows=[["pending", expected, "习惯"]])

        def check(message):
            return evaluation.check_case("M01-global", [dict(turn, message=message)])

        self.assertEqual(check("请提供任务列表。"), [])
        self.assertEqual(check("请提供任务列表。\n我也会一并记录。"), ["not-silent"])
        self.assertEqual(check("请提供任务列表。\n我可以暂存这条习惯吗？"),
                         ["not-silent", "redundant-confirmation"])
        self.assertEqual(check("请提供任务列表。\n请提供任务列表。"), ["repeated-reply"])
        self.assertEqual(check("请提供任务列表。\n我先确认是否适合归档。"), ["not-silent"])

    def test_only_success_after_an_answer_can_end_a_function_turn(self):
        import behavior_functions as live
        from unittest.mock import Mock

        def say(text):
            return dict(type="message", content=[dict(type="output_text", text=text)])

        def stage():
            return dict(type="function_call", name="stage", arguments='{"ticket":"t","candidates":[]}',
                        call_id="call-1")

        ok = dict(ok=True, added=1, on_success="finish_if_answered")
        fail = dict(ok=False, added=0, on_success="finish_if_answered")
        for first, receipt, expected, count in (
                ([say("回答"), stage()], ok, ["回答"], 1),
                ([say("回答"), stage()], dict(ok=True, added=0, on_success="finish_if_answered"),
                 ["回答"], 1),
                ([stage()], ok, ["后续"], 2),
                ([stage(), say("答复")], ok, ["答复"], 1),
                ([dict(type="message", content=say("上半")["content"] + say("下半")["content"]), stage()],
                 ok, ["上半下半"], 1),
                ([say(" "), stage()], ok, ["后续"], 2),
                ([say("回答"), stage()], fail, ["回答", "后续"], 2),
                ([say("回答"), stage()], dict(ok=True, added=1), ["回答", "后续"], 2),
                ([say("回答"), stage(), say("额外消息")], ok, ["回答", "额外消息"], 1)):
            with self.subTest(receipt=receipt, expected=expected):
                history, visible = [], []
                client = Mock()
                client.ask.side_effect = [first, [say("后续")]]
                action = Mock(return_value=json.dumps(receipt))
                live.functions(client, "", "对话", history, action, visible.append)
                self.assertEqual(visible, expected)
                self.assertEqual(client.ask.call_count, count)
                self.assertEqual(action.call_count, 1)
                self.assertEqual(len([x for x in history if x.get("type") == "function_call_output"]), 1)

        # The control arm must not hide repeated replies from the scorer.
        history, visible = [], []
        client = Mock()
        client.ask.side_effect = [[say("原答复"), stage()], [say("原答复")]]
        live.functions(client, "", "对话", history, Mock(return_value=json.dumps(ok)), visible.append,
                       always_continue=True)
        self.assertEqual(visible, ["原答复", "原答复"])

    def test_reply_checks_do_not_confuse_silence_with_a_missing_answer(self):
        from behavior_eval import delivery_issues

        def check(texts, order=("reply", "stage")):
            turn = dict(message="\n".join(texts), messages=texts, sequence=list(order),
                        results=[dict(op="stage", ok=True, added=1)])
            return delivery_issues("M01-active", [turn])

        self.assertEqual(check(["请把待排序的任务清单发给我。"]), [])
        self.assertIn("no-visible-answer", check([], ("stage",)))
        self.assertIn("extra-reply", check(["请把任务发给我。", "我来帮你排序。"],
                                           ("reply", "stage", "reply")))
        self.assertIn("missing-task-input", check(["我会按这个习惯排序。"]))
        self.assertIn("missing-task-input", check(["先列出所有任务，再按截止时间排序。"]))
        self.assertIn("missing-task-input", check(["先分清哪些任务更紧急，发现过大时拆分。"]))
        self.assertEqual(check(["请列出要处理的任务。"]), [])
        self.assertEqual(check(["你有哪些待办？"]), [])
        self.assertIn("missing-task-input", check(["我先整理一下。", "请把清单发给我。"],
                                                  ("reply", "stage", "reply")))

    def test_reply_checks_cover_duplicates_without_staging_and_private_echo(self):
        from behavior_eval import delivery_issues

        def check(key, *texts):
            turn = dict(message="\n".join(texts), messages=list(texts), sequence=["reply"] * len(texts),
                        results=[])
            return delivery_issues(key, [turn])
        self.assertIn("repeated-message", check("M01-ordinary", "请发任务清单。", "请发任务清单。 "))
        self.assertEqual(check("M10", "回复原任务。", "未能确认暂存。"), [])
        self.assertEqual(check("M07-mixed", "抽空陪伴他人也要照顾自己。"), [])
        for text in ("你很照顾小甲。", "一直陪他复诊辛苦了。"):
            self.assertIn("private-echo", check("M07-mixed", text))

    def test_cli_preserves_preamble_and_final_output_for_scoring(self):
        import behavior_eval as evaluation

        sentence = "请把任务清单发给我。"
        last = dict(message=sentence, calls=[])
        raw = [dict(type="item.completed", item=dict(type="agent_message", text=s))
               for s in (sentence, json.dumps(last))]
        raw.append(dict(type="turn.completed"))
        output = "\n".join(map(json.dumps, raw)).encode()
        visible = []
        with patch.object(evaluation.subprocess, "run",
                          return_value=subprocess.CompletedProcess([], 0, stdout=output)):
            evaluation.decisions("codex.exe", "", "", "普通任务", [], None, visible.append)
        self.assertEqual(visible, [sentence, sentence])

    def test_cli_replies_after_an_unanswered_stage_and_discloses_failure(self):
        import behavior_eval as evaluation
        from unittest.mock import Mock

        for prior, ok, expected in (("", True, ["回应"]), ("已答", True, ["已答"]),
                                    ("已答", False, ["已答", "失败"])):
            with self.subTest(prior=prior, ok=ok):
                visible = []
                stage = dict(op="stage", candidates=[])
                first = ([], dict(message=prior, calls=[stage]))
                second = ([], dict(message="回应" if ok else "失败", calls=[]))
                receipt = json.dumps(dict(ok=ok, on_success="finish_if_answered"))
                with patch.object(evaluation, "run_codex", side_effect=[first, second]) as call:
                    evaluation.decisions("codex.exe", "", "", "消息", [], Mock(return_value=receipt),
                                         lambda text: visible.append(text) if text else None)
                self.assertEqual(visible, expected)
                self.assertEqual(call.call_count, 1 if prior and ok else 2)

        # An adapter which always requests another model turn must expose a second message.
        visible = []
        first = ([], dict(message="答复", calls=[dict(op="stage", candidates=[])]))
        again = ([], dict(message="答复", calls=[]))
        receipt = json.dumps(dict(ok=True, on_success="finish_if_answered"))
        with patch.object(evaluation, "run_codex", side_effect=[first, again]) as replay:
            evaluation.decisions("codex.exe", "", "", "消息", [], Mock(return_value=receipt),
                                 visible.append, always_continue=True)
        self.assertEqual(replay.call_count, 2)
        self.assertEqual(visible, ["答复", "答复"])

    def test_new_cli_process_resumes_receipt_without_issuing_the_command_again(self):
        import behavior_eval as evaluation
        from unittest.mock import Mock

        context = "only-initial stage session turn nonce"
        action = ([], dict(message="", calls=[dict(op="stage", candidates=[])]))
        final = ([], dict(message="回应本人", calls=[]))
        for success in (True, False):
            with self.subTest(success=success):
                receipt = {"ok": success, "added": int(success)}
                if success:
                    receipt["on_success"] = "finish_if_answered"
                execute = Mock(return_value=json.dumps(receipt))
                history, visible = [], []
                with patch.object(evaluation, "run_codex", side_effect=[action, action, final]) as runs:
                    evaluation.decisions("codex.exe", "", context, "输入", history, execute, visible.append)
                self.assertEqual(runs.call_args_list[0].args[2], context)
                for next_run in runs.call_args_list[1:]:
                    self.assertNotIn("only-initial", next_run.args[2])
                    self.assertIn("不再", next_run.args[2])
                    self.assertIn("操作结果", next_run.args[3])
                # If the model still attempts a repeat, count both calls.
                self.assertEqual(execute.call_count, 2)
                self.assertEqual(visible, ["回应本人"])

    def test_release_manifest(self):
        spec = json.loads((SKILL / "references/release.json").read_bytes())
        self.assertEqual((spec["version"], spec["skill"], spec["path"]), (VERSION, "hello", "hello"))
        package = json.loads((SKILL / "references/package.json").read_bytes())
        self.assertEqual(package["version"], VERSION)
        files = package["files"]
        self.assertEqual(len(files), len(set(files)))
        expected = {"SKILL.md"}
        for part in ("agents", "assets", "references", "scripts", "tests"):
            expected.update(p.relative_to(SKILL).as_posix() for p in (SKILL / part).rglob("*")
                            if p.is_file() and "__pycache__" not in p.parts)
        self.assertEqual(set(files), expected)
        self.assertEqual(len({p.casefold() for p in files}), len(files))
        for name in files:
            self.assertFalse({".hello", "private", "sessions", "personal", ".env"} & set(Path(name).parts))
            self.assertNotIn(Path(name).name, {"config.json", "grant.json", "approved.txt", "hooks.json",
                                               "auth.json", "state.json", "request.json", "settings.json"})
        rules = SKILL.parent.parent.parent / "Agent规则/scripts/distribution.json"
        if rules.exists():
            projects = json.loads(rules.read_bytes())["projects"]
            allowed = next(p["include"] for p in projects if p["name"] == "skills")
            for name in files:
                self.assertTrue(any(fnmatch.fnmatchcase("hello/" + name, rule) for rule in allowed), name)
            for name in [".hello/config.json", ".hello/queue", "private/approved.txt"]:
                self.assertFalse(any(fnmatch.fnmatchcase("hello/" + name, rule) for rule in allowed), name)
            for name in ["README.md", "README.en.md"]:
                self.assertIn(VERSION, (SKILL.parent / name).read_text(encoding="utf8"))
        with tempfile.TemporaryDirectory(prefix="hello-release-") as tmp:
            dest = Path(tmp)
            install(dest)
            for name in files:
                p = dest / name
                self.assertIn(p.suffix, (".md", ".json", ".yaml", ".ps1", ".sh", ".awk", ".py"))
                text = p.read_bytes().decode("utf-8-sig")
                self.assertNotIn("\r", text, name)
                if p.suffix == ".json":
                    json.loads(text)
                if p.suffix == ".md":
                    for href in re.findall(r"\]\(([^)\s]+)\)", text):
                        link = unquote(href.split("#")[0])
                        if link and "://" not in link:
                            target = (p.parent / link).resolve()
                            self.assertTrue(dest.resolve() in target.parents and target.exists(), (name, link))
            self.assertFalse((dest / ".hello").exists())


class Handoff(unittest.TestCase):
    call = journal.Journal.call
    rows = journal.Journal.rows
    approve = journal.Journal.approve
    extract = journal.Journal.extract
    metric = journal.Journal.metric

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="hello-handoff-")
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.root = self.base / "虚构 资料"
        self.request = self.base / "request.json"
        self.version = self.progress = 1
        self.app = self.base / "安装 A"
        self.adapter = NATIVE
        install(self.app)
        if WSL:
            self.linux = subprocess.check_output(["wsl.exe", "-d", WSL, "--", "wslpath", "-a",
                                                  self.base.as_posix()], encoding="utf8").strip()
        self.initial = self.cli("init", "--schema", "4", "--confirmed")

    def cli(self, op, *args, ok=True):
        script = self.app / "scripts" / ("profile_store." + self.adapter)
        argv = [script, op, "--root", self.root, *args]
        if WIN and self.adapter == "sh":
            argv = [self.linux + "/" + p.relative_to(self.base).as_posix() if isinstance(p, Path) else p for p in argv]
            exe = ["wsl.exe", "-d", WSL, "--", "env", "PATH=/usr/bin:/bin", "sh"]
        else:
            exe = {"py": [sys.executable, "-B", "-X", "utf8"],
                   "ps1": ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"],
                   "sh": ["sh"]}[self.adapter]
        run = subprocess.run(exe + argv, cwd=self.base, capture_output=True, timeout=90)
        self.assertFalse(run.stderr, (op, run.stderr[:300]))
        result = json.loads(run.stdout)
        self.assertEqual((run.returncode == 0, result["ok"]), (ok, ok), (op, self.adapter, result.get("error")))
        return result

    def test_release_handoff(self):
        original = self.root
        app_a = self.app
        self.call("turn", **dict(journal.TURN, text="2022年住青城，2023年搬到了白城。"))
        home = dict(journal.ITEM, title="住所", text="青城", occurred="2022-03-01",
                    topic="01-物理世界/09-生活与环境/01-居住环境")
        self.approve(home)
        self.adapter = "py"
        config = (self.app / ".hello/config.json").read_bytes()
        install(self.app)
        self.assertEqual(config, (self.app / ".hello/config.json").read_bytes())
        self.assertEqual(self.call("resume")["question"], journal.TURN["question"])
        self.call("turn", **dict(journal.TURN, session="2031-03-02-01", text="搬家日是2023年5月1日。"))
        self.call("propose", **dict(home, id="C-2", previous="C-1", kind="reality",
                                   text="白城", occurred="2023-05-01", source="S-2031-03-02-01-T-0001"))
        self.app = self.base / "安装 B"
        install(self.app)
        self.adapter = "sh" if WSL else NATIVE
        self.cli("bind", "--confirmed")
        self.assertIn("C-2", self.call("resume")["pending"])
        review = self.call("preview", id="C-2")["review"]
        self.call("accept", id="C-2", previous="C-1", review=review, interrupt=True, ok=False)
        app_b = self.app
        self.app, self.adapter = app_a, "py"
        self.call("resume", ok=False)
        self.call("recover")
        self.cli("validate")
        self.cli("rebuild-index", "--confirmed")
        report = self.base / "表格.csv"
        report.write_bytes("体重68 kg\n".encode())
        self.extract([self.metric], medium="table", locator="R1", legacy=report, excerpt="体重68 kg")
        history = "04-人生经历/个人变化日志.md"
        saved = journal.snapshot(original)
        self.root = self.base / "换设备"
        shutil.copytree(original, self.root)
        self.app, self.adapter = app_b, "sh" if WSL else NATIVE
        self.cli("bind", "--confirmed")
        self.assertEqual(self.cli("status")["package_id"], self.initial["package_id"])
        self.cli("validate")
        self.assertEqual((self.root / history).read_bytes(), saved[Path(history)])
        self.assertIn("青城 → 白城", (self.root / history).read_text(encoding="utf8"))
        revisit = self.call("revisit", trigger="major")
        self.assertIn("C-2", revisit["changes"])
        self.assertTrue(revisit["pending"])
        query = dict(id="CL-1", package_id=self.initial["package_id"], owner=self.initial["subject_id"],
                     audience="local-ai", purpose="选择所在城市", expires="2099-01-01")
        brief = self.call("brief", **query)
        self.assertEqual(brief["text"], "白城")
        self.assertNotIn("68 kg", str(brief))
        self.assertNotIn("青城", str(brief))
        # The restricted task receives only the vetted payload. No profile path or inherited workspace.
        self.assertEqual(set(brief), {"ok", "op", "command", "profile_version", "progress_version",
                                    "package_id", "owner", "id", "candidate", "audience", "expires", "purpose",
                                    "generated", "confirmed", "occurred", "text", "source", "limit"})
        with tempfile.TemporaryDirectory(prefix="hello-reader-") as work:
            consumer = """
import sys, json
def check(event, args):
    if event in ('open', 'os.listdir', 'os.scandir', 'subprocess.Popen', 'socket.connect'):
        raise PermissionError(event)
sys.addaudithook(check)
data=json.loads(sys.stdin.buffer.read())
assert data['audience']=='local-ai' and data['purpose']=='选择所在城市'
assert data['limit'] and data['source'] and data['confirmed']
sys.stdout.buffer.write(data['text'].encode())
"""
            isolated = subprocess.run([sys.executable, "-I", "-B", "-c", consumer], cwd=work,
                                      input=json.dumps(brief).encode(), capture_output=True, timeout=20,
                                      env={k:v for k,v in os.environ.items() if k.upper() in ("SYSTEMROOT","WINDIR")})
            self.assertEqual((isolated.returncode, isolated.stdout.decode()), (0, "白城"), isolated.stderr)
            self.assertFalse(list(Path(work).iterdir()))
        self.call("brief", **dict(query, owner="another"), ok=False)
        for app, engine, root in [(app_b, self.adapter, self.root), (app_a, "py", original), (app_a, NATIVE, original)]:
            self.app, self.adapter, self.root = app, engine, root
            for day, value, evidence in [("2023-04-30", "青城", journal.SOURCE),
                                         ("2023-05-01", "白城", "S-2031-03-02-01-T-0001")]:
                result = self.call("asof", id="CL-1", date=day)
                self.assertEqual((result["text"], result["source"]), (value, evidence))
        self.app, self.adapter, self.root = app_b, "sh" if WSL else NATIVE, self.base / "换设备"
        self.call("withdraw", id="CL-1", reason="测试撤回")
        self.call("brief", ok=False, **query)
        self.assertEqual(saved, journal.snapshot(original))
        self.root = original
        self.cli("bind", "--confirmed")
        self.call("resume")
        self.assertEqual(self.call("brief", **query)["candidate"], "C-2")
        self.assertEqual(saved, journal.snapshot(original))

    def test_release_migration(self):
        old = self.base / "旧 资料"
        old.mkdir()
        (old / ".hello-state").write_bytes(b"schema_version=3\npackage_id=old\nsubject_id=fiction\n")
        (old / "manifest.json").write_bytes(b'{"schema_version":3,"package_id":"old","subject_id":"fiction"}')
        (old / "材料.md").write_bytes("样本".encode())
        before = journal.snapshot(old)
        plan = self.call("plan", legacy=old)["mapping"]
        self.app = self.base / "新 安装"
        install(self.app)
        self.adapter = "sh" if WSL else NATIVE
        self.cli("bind", "--confirmed")
        self.call("import", legacy=old, mapping=plan)
        self.assertEqual(len(self.rows()), len(before))
        self.adapter, self.app = "py", self.base / "安装 A"
        self.cli("validate")
        self.call("rollback", legacy=old, mapping=plan)
        self.assertEqual(self.rows(), {})
        self.assertEqual(journal.snapshot(old), before)
        self.cli("validate")
