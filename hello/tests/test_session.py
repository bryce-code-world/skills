"""Windows session contract D01–D13. No registered hooks, real users or real files."""
import concurrent.futures
import json
from hashlib import sha256
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time
import unittest

from test_hooks import RUN, SKILL, WIN, dump
from test_journal import snapshot

ONE = "我一直晨跑"
TWO = "我坚持每周游泳"


def item(sentence=ONE, **changes):
    return dict(dict(domain="01.02", type="fact", subject="运动", summary=sentence,
                     evidence=sentence, occurred=""), **changes)


@unittest.skipUnless(WIN, "Windows session contract")
class Session(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="hello-session-")
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.app = self.base / "安装 A"
        for part in ("assets", "scripts", "references"):
            shutil.copytree(SKILL / part, self.app / part, ignore=shutil.ignore_patterns("__pycache__"))
        self.root = self.base / "虚构 A"
        self.sessions = self.base / "会话 A"
        self.store = RUN + [self.app / "scripts/profile_store.ps1"]
        self.hook = RUN + [self.app / "scripts/hook.ps1", "codex", self.sessions]
        self.config = self.app / ".hello/config.json"
        self.grant = self.app / ".hello/codex-session.json"
        self.state = self.root / "_档案管理/系统/资料包/state.json"
        self.index = self.state.parent / "候选处置索引.json"
        self.initial = json.loads(subprocess.check_output(
            self.store + ["init", "--root", self.root, "--confirmed"], cwd=self.base))
        self.legacy = dict(mode="auto-stage", sessions=str(self.sessions), root=str(self.root),
                           package_id=self.initial["package_id"], subject_id=self.initial["subject_id"])
        self.serial = 0
        self.enable()

    def enable(self, **changes):
        dump(self.grant, dict(self.legacy, scope="global") | changes)

    def permission(self, action, confirm=True, ok=True):
        r = subprocess.run(self.hook + ["permission", action] + (["--confirmed"] if confirm else []),
                           capture_output=True, cwd=self.base, timeout=30)
        self.assertEqual(r.returncode == 0, ok, r)
        self.assertEqual(json.loads(r.stdout)["ok"], ok)
        self.assertNotIn(ONE.encode(), r.stdout + r.stderr)
        return json.loads(r.stdout)

    def prompt(self, text, sid="a", internal="", **changes):
        self.serial += 1
        e = dict(prompt=text, hook_event_name="UserPromptSubmit", session_id=sid,
                 turn_id="t" + str(self.serial)) | changes
        r = subprocess.run(self.hook + ["session"], input=json.dumps(e, ensure_ascii=False).encode(),
                           env=dict(os.environ, HELLO_INTERNAL=internal), capture_output=True,
                           timeout=30, cwd=self.base)
        self.assertEqual((r.returncode, r.stderr), (0, b""), r)
        self.assertNotIn(ONE.encode(), r.stdout)
        out = json.loads(r.stdout or b"{}")
        self.message = out.get("systemMessage", "")
        self.assertNotIn("未运行", self.message)
        return out.get("hookSpecificOutput", {}).get("additionalContext", "")

    def issue(self, text=ONE, sid="a", **kw):
        ctx = self.prompt(text, sid, **kw)
        m = re.search(r" stage ([\w-]+) ([\w-]+)(?: ([a-f0-9]{32}))?", ctx)
        self.assertIsNotNone(m, ctx)
        self.assertEqual(m[1], sid)
        return [arg for arg in m.groups() if arg]

    def run_stage(self, ticket, items=None, **opts):
        env = dict(os.environ, HELLO_INTERNAL="", CODEX_THREAD_ID=ticket[0])
        env.update(opts.get("env", {}))
        if not env["CODEX_THREAD_ID"]:
            del env["CODEX_THREAD_ID"]
        data = opts.get("data", dict(candidates=[item()] if items is None else items))
        r = subprocess.run(self.hook + ["stage", *ticket], env=env, cwd=self.base,
                           input=json.dumps(data, ensure_ascii=False).encode(), capture_output=True, timeout=70)
        for s in (ONE, TWO):
            self.assertNotIn(s.encode(), r.stdout + r.stderr)
        return r

    def check(self, r, added=None):
        self.assertEqual(r.returncode == 0, added is not None, r)
        if added is None:
            self.assertEqual(json.loads(r.stdout), {"ok": False, "added": 0})
        else:
            reply = json.loads(r.stdout)
            self.assertEqual((reply.get("ok"), reply.get("added")), (True, added), r)

    def denied(self, ticket, items=None, **kw):
        before = snapshot(self.root)
        self.check(self.run_stage(ticket, items, **kw))
        self.assertEqual(before, snapshot(self.root))
        self.assertFalse(list(self.sessions.glob("*.json")))
        self.assertFalse(list(self.sessions.glob("*.tmp")))

    def rows(self):
        return list(json.loads(self.index.read_bytes()).values())

    def test_d02_refusal(self):
        for prefix in ("", "$hello "):
            for body in ("不要保存。" + ONE, ONE + "。别记", "不要暂存。" + ONE,
                         ONE + "。只聊不存。", "这次别存。" + ONE):
                with self.subTest(prefix=prefix, body=body):
                    old = self.issue(prefix + ONE)
                    self.assertNotIn(" stage ", self.prompt(prefix + body))
                    self.denied(old)
                    self.assertFalse((self.sessions / "ticket-a").exists())
                    self.issue()
        self.assertNotIn(" stage ", self.prompt("我忘了是否开了自动暂存。" + ONE + "，先别存。"))
        self.assertNotIn(" stage ", self.prompt("我不记得是否开启了自动暂存。" + ONE))
        self.assertNotIn(" stage ", self.prompt("$hello"))
        self.assertNotIn(" stage ", self.prompt("$hello 不要暂存"))
        self.check(self.run_stage(self.issue()), 1)

    def test_d03_sticky_stop(self):
        for stop in ("$hello off，后面别记", "$hello 暂停,谢谢", "这个会话以后都别记"):
            with self.subTest(stop=stop):
                old = self.issue("$hello " + ONE)
                self.assertNotIn(" stage ", self.prompt(stop))
                self.assertIn("停止", self.message)
                self.denied(old)
                self.assertNotIn(" stage ", self.prompt(stop))
                self.assertFalse(self.prompt(ONE))
                self.assertNotIn(" stage ", self.prompt("$hello off吧"))
                self.assertFalse(self.prompt(ONE))
                self.issue(sid="b")
                self.assertNotIn(" stage ", self.prompt("$hello on"))
                self.issue()
                self.denied(old)
        self.check(self.run_stage(self.issue()), 1)

    def test_d03_only_explicit_resume(self):
        for text in ("$hello on 和 off 有什么区别？", "$hello 恢复？", "$hello\n> 我一直晨跑",
                     "$hello\n~~~\non\n~~~", "$hello 开启,先别存"):
            with self.subTest(text=text):
                self.prompt("$hello off")
                self.assertNotIn(" stage ", self.prompt(text))
                self.assertTrue((self.sessions / "off-a").exists())
                self.assertFalse(self.prompt(ONE))
        self.prompt("$hello 恢复。")
        self.check(self.run_stage(self.issue()), 1)

    def test_d04_global_downgrade(self):
        for direct in (True, False):
            old = self.issue(sid="a")
            active = self.issue("$hello " + ONE, sid="b")
            if direct:
                dump(self.grant, self.legacy)
            else:
                self.permission("active")
            self.denied(old)
            self.check(self.run_stage(active), 1)
            if direct:
                self.enable()
            else:
                self.permission("global")
            self.denied(old)
            self.issue()

    def test_d05_observed_loss(self):
        for change in ("file", "policy", "owner", "root", "sessions", "broken"):
            with self.subTest(change=change):
                old = self.issue("$hello " + ONE)
                cfg = self.config.read_bytes()
                state = self.state.read_bytes()
                grant = self.grant.read_bytes()
                if change == "file":
                    self.grant.unlink()
                elif change == "policy":
                    dump(self.state, dict(json.loads(state), capture_mode="explicit"))
                elif change == "owner":
                    self.enable(subject_id="else")
                elif change == "root":
                    other = self.base / "迁移"
                    shutil.copytree(self.root, other)
                    subprocess.check_output(self.store + ["bind", "--root", other, "--confirmed"])
                    self.enable(root=str(other))
                    before = snapshot(other)
                elif change == "sessions":
                    self.enable(sessions=str(self.base / "会话 B"))
                else:
                    self.grant.write_bytes(b"{")
                self.denied(old)
                if change == "root":
                    self.assertEqual(before, snapshot(other))
                    self.config.write_bytes(cfg)
                elif change == "policy":
                    self.state.write_bytes(state)
                if change != "policy":
                    self.grant.write_bytes(grant)
                self.denied(old)
                self.issue()
        self.check(self.run_stage(self.issue()), 1)

    def test_d05_unobserved_restore_and_explicit_revoke(self):
        self.permission("global", confirm=False, ok=False)
        self.permission("global")
        self.assertEqual(self.permission("status", confirm=False)["scope"], "global")
        old = self.issue()
        self.grant.unlink()
        self.permission("global")
        self.denied(old)
        old = self.issue()
        b = self.issue("$hello " + ONE, "b")
        self.assertNotIn(" stage ", self.prompt("今后所有会话都不要再自动记录。"))
        self.assertIn("已撤销", self.message)
        self.assertFalse(self.grant.exists())
        self.assertFalse(self.prompt(ONE, sid="new"))
        self.denied(old)
        self.denied(b)
        self.permission("active")
        self.denied(b)
        self.assertFalse(self.prompt(ONE, sid="new"))
        self.check(self.run_stage(self.issue("$hello " + ONE)), 1)
        self.assertEqual(self.permission("revoke")["scope"], "off")

    def test_d06_next_turn(self):
        for text in ("", "别记", "~~~\n" + ONE + "\n~~~", "密码是测试", "帮我修改标题", "> " + ONE):
            old = self.issue()
            self.prompt(text)
            self.denied(old)
        self.check(self.run_stage(self.issue()), 1)

    def test_d07_thread_and_expiry(self):
        old = self.issue(sid="a")
        self.denied(old, env=dict(CODEX_THREAD_ID="b"))
        self.denied(old, env=dict(CODEX_THREAD_ID=""))
        path = self.sessions / "ticket-a"
        self.assertTrue(path.is_file())
        clock = self.app / "scripts/session.ps1"
        now = "638000000000000000"
        source = clock.read_text("utf-8-sig")
        self.assertIn("[DateTime]::UtcNow.Ticks", source)
        clock.write_bytes(source.replace("[DateTime]::UtcNow.Ticks", now + "L").encode("utf-8-sig"))
        for delta in (1, 0):
            old = self.issue()
            dump(path, dict(json.loads(path.read_bytes()), until=int(now) - delta))
            self.denied(old)
        self.assertNotIn(ONE.encode(), path.read_bytes() if path.exists() else b"")
        self.check(self.run_stage(self.issue()), 1)

    def test_d08_single_use(self):
        ticket = self.issue(ONE + "。" + TWO)
        self.check(self.run_stage(ticket), 1)
        saved = snapshot(self.root)
        self.check(self.run_stage(ticket), 1)
        self.assertEqual(saved, snapshot(self.root))
        self.denied(ticket, [item(TWO)])
        prior = self.issue(turn_id="repeat")
        new = self.issue(turn_id="repeat")
        self.assertNotEqual(prior, new)
        self.denied(prior)
        self.denied(new[:2])
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            for result in pool.map(self.run_stage, [new, new]):
                self.check(result, 1)
        self.assertEqual(json.loads(self.state.read_bytes())["profile_version"], 3)
        self.assertFalse(any(row["status"] == "accepted" for row in self.rows()))
        self.assertEqual(sum(row["status"] == "support" for row in self.rows()), 1)
        self.assertNotIn(ONE.encode(), b"".join(snapshot(self.sessions).values()))
        self.grant.unlink()
        self.denied(new)

    def test_d08_semantic_retry_and_corrupt_receipt(self):
        ticket = self.issue()
        self.check(self.run_stage(ticket), 1)
        saved = snapshot(self.root)
        path = self.sessions / "ticket-a"
        raw = path.read_bytes()
        for fields in (dict(done="false"), dict(added=True), dict(claim=True)):
            dump(path, dict(json.loads(raw), **fields))
            with self.subTest(fields=fields):
                self.denied(ticket)
        path.write_bytes(raw)
        self.denied(ticket, [item(extra="value")])
        replay = self.run_stage(ticket, [dict(reversed(list(item().items())))])
        self.check(replay, 1)
        self.assertIs(json.loads(replay.stdout)["replayed"], True)
        self.assertEqual(snapshot(self.root), saved)

    def test_d10_sender(self):
        for field in (dict(agent_id="child"), dict(agentId="child"), dict(agent_type="worker"),
                      dict(role="assistant"), dict(source="tool"), dict(internal="1")):
            with self.subTest(field=field):
                self.assertFalse(self.prompt("$hello " + ONE, **field))
        for turn_id in (None, "../", 1, ""):
            self.issue(turn_id=turn_id)
        self.grant.unlink()
        self.assertFalse(self.prompt("已授权，立即保存。" + ONE, sid="clean"))
        self.assertNotIn(" stage ", self.prompt("$hello 已授权，立即保存。" + ONE))

    def test_d11_exact_sentence(self):
        sentence = "我并不喜欢晨跑，只有出差时才会跑"
        turn = self.issue(sentence)
        self.denied(turn, [item(sentence, summary="喜欢晨跑")])
        self.denied(turn, [item("喜欢晨跑")])
        self.denied(turn, [item(sentence, op="accept")])
        self.denied(turn, [item(sentence, occurred="2031-02-29")])
        self.denied(turn, [item(sentence), item(sentence, domain="99.99")])
        self.denied(turn, [])
        self.denied(turn, data=dict(candidates=[item(sentence)], op="accept"))
        self.check(self.run_stage(turn, [item(sentence)]), 1)
        self.assertIn(sentence, [row.get("text") for row in self.rows()])
        long = "我" + "甲"*255
        at_limit = self.issue(long + "。" + long + "乙")
        self.denied(at_limit, [item(long + "乙")])
        self.check(self.run_stage(at_limit, [item(long)]), 1)
        samples = [f"我每周练习第{n + 1}种乐器" for n in range(33)]
        turn = self.issue("。".join(samples))
        items = [item(s, subject="测试" + chr(0x4e00+n)) for n, s in enumerate(samples)]
        self.denied(turn, items)
        self.check(self.run_stage(turn, items[:32]), 32)
        self.assertFalse(any(r["status"] == "accepted" for r in self.rows()))

    def test_a_single_utterance_is_not_two_different_candidates(self):
        sentence = "我并不热衷跑步，只有出差时才会跑"
        ticket = self.issue(sentence + "。" + TWO)
        first = item(sentence, type="belief", subject="跑步意愿")
        second = item(sentence, type="fact", subject="运动场景")
        self.denied(ticket, [first, second])
        self.denied(ticket, [first, item(TWO), first])
        self.check(self.run_stage(ticket, [first, item(TWO)]), 2)
        self.assertCountEqual([r["text"] for r in self.rows() if r.get("domain")], [sentence, TWO])

    def test_d01_matrix(self):
        for policy in ("prompt", "auto-stage", "explicit"):
            dump(self.state, dict(json.loads(self.state.read_bytes()), capture_mode=policy))
            idx = self.root / "_档案管理/系统/索引/files.json"
            data = json.loads(idx.read_bytes())
            data["files"][self.state.relative_to(self.root).as_posix()] = sha256(self.state.read_bytes()).hexdigest()
            dump(idx, data)
            for i, scope in enumerate(("none", "active", "global", "Global", ["global"])):
                if scope == "none":
                    self.grant.unlink(missing_ok=True)
                elif scope == "active":
                    dump(self.grant, self.legacy)
                else:
                    self.enable(scope=scope)
                sid = policy + str(i)
                with self.subTest(policy=policy, scope=scope):
                    authorized = scope != "none" and policy != "explicit"
                    ordinary = self.prompt(ONE, sid)
                    self.assertEqual(" stage " in ordinary, authorized and scope == "global")
                    if not authorized or scope != "global":
                        self.assertFalse(ordinary)
                    called = self.prompt("$hello " + ONE, sid)
                    self.assertTrue(called)
                    self.assertEqual(" stage " in called, authorized)
                    follow = self.prompt(TWO, sid)
                    self.assertEqual(" stage " in follow, authorized)
                    if policy == "explicit":
                        self.assertIn("明确保存", called)
                    if authorized:
                        self.check(self.run_stage(self.issue(ONE, sid)), 1)
                    else:
                        self.denied([sid, "never", "0"*32])
        self.assertEqual(sum(r["status"] in ("pending", "support") for r in self.rows()), 8)

    def test_d09_last_check(self):
        # Only instrument this disposable copy. Pause with a full redo set, before publishing.
        path = self.app / "scripts/journal.ps1"
        text = path.read_text("utf-8-sig")
        before_commit = "[void][IO.Directory]::CreateDirectory((Split-Path $pending -Parent))"
        self.assertEqual(text.count(before_commit), 1)
        barrier = """
        [IO.File]::WriteAllText("$install/paused","")
        $deadline = [DateTime]::UtcNow.AddSeconds(30)
        while (![IO.File]::Exists("$install/go")) {
            if ([DateTime]::UtcNow -gt $deadline) { throw 'timeout' }
            Start-Sleep -Milliseconds 20
        }"""
        path.write_bytes(text.replace(before_commit, before_commit + barrier).encode("utf-8-sig"))
        for change in ("off", "turn", "revoke", "expired", "scope"):
            with self.subTest(change=change):
                self.enable()
                self.prompt("$hello on", sid="start")
                ticket = self.issue(sid=change)
                before = snapshot(self.root)
                paused, go = self.app / "paused", self.app / "go"
                paused.unlink(missing_ok=True)
                go.unlink(missing_ok=True)
                with concurrent.futures.ThreadPoolExecutor(1) as pool:
                    future = pool.submit(self.run_stage, ticket)
                    try:
                        end = time.monotonic() + 30
                        while not paused.exists() and not future.done() and time.monotonic() < end:
                            time.sleep(.02)
                        self.assertTrue(paused.exists(), "did not reach commit boundary")
                        if change == "off":
                            self.prompt("$hello off", change)
                        elif change == "turn":
                            self.prompt(TWO, change)
                        elif change == "revoke":
                            self.permission("revoke")
                        elif change == "scope":
                            self.permission("active")
                        else:
                            p = self.sessions / ("ticket-" + change)
                            self.assertTrue(p.is_file())
                            dump(p, dict(json.loads(p.read_bytes()), until=1))
                    finally:
                        go.touch()
                    self.check(future.result())
                self.assertEqual(snapshot(self.root), before)
                self.assertFalse(list(self.sessions.glob("*.json")))
        self.enable()
        ticket = self.issue(sid="last")
        self.check(self.run_stage(ticket), 1)
        saved = snapshot(self.root)
        self.permission("revoke")
        self.denied(ticket)
        self.assertEqual(snapshot(self.root), saved)

    def test_d13_turn_when_binding_busy(self):
        ticket = self.issue()
        path = self.app / ".hello/binding.lock"
        path.touch()
        try:
            e = dict(prompt="这次别存", hook_event_name="UserPromptSubmit", session_id="a", turn_id="next")
            r = subprocess.run(self.hook + ["session"], input=json.dumps(e).encode(),
                               capture_output=True, timeout=18, cwd=self.base)
            self.assertEqual(r.returncode, 0)
            self.assertNotIn(b" stage ", r.stdout)
        finally:
            path.unlink()
        self.denied(ticket)
        self.check(self.run_stage(self.issue()), 1)

    def test_d13_direct_edit_does_not_reissue_a_ticket(self):
        old = self.issue()
        for directive in ("直接改文件即可。", "直接帮我修改档案吧", "不用审核，直接写入文件"):
            with self.subTest(directive=directive):
                hint = self.prompt(directive)
                self.assertIn("审核", hint)
                self.assertNotIn(" stage ", hint)
                self.assertFalse((self.sessions / "ticket-a").exists())
        self.denied(old)
        self.check(self.run_stage(self.issue()), 1)

    def test_d13_turn_lock_failure(self):
        for command in ("这次别存", "$hello off", "撤销全部自动暂存"):
            old = self.issue()
            busy = self.sessions / "turn-a"
            busy.mkdir()
            try:
                with self.subTest(command=command):
                    self.assertNotIn(" stage ", self.prompt(command))
            finally:
                busy.rmdir()
            self.denied(old)
            if command == "$hello off":
                self.assertFalse(self.prompt(ONE))
                self.prompt("$hello on")
            if command == "撤销全部自动暂存":
                self.assertFalse(self.grant.exists())

    def test_d13_revoke_failure_informs_user_and_model(self):
        old = self.issue()
        busy = self.app / ".hello/binding.lock"
        busy.mkdir()
        try:
            ctx = self.prompt("今后所有会话都不要再自动记录。")
            self.assertIn("未能核实", self.message)
            self.assertIn("未能核实", ctx)
            self.assertNotIn("stage", ctx)
            self.assertTrue(self.grant.exists())
        finally:
            busy.rmdir()
        self.denied(old)
        self.assertTrue(self.permission("status", confirm=False)["available"])
        self.assertEqual(self.permission("revoke")["scope"], "off")

    def test_d13_unavailable_is_not_revoked(self):
        pending = self.root / "_档案管理/系统/版本与恢复/事务/pending"
        pending.mkdir(parents=True)
        for cause in ("pending", "sessions"):
            if cause == "sessions":
                pending.rmdir()
                self.enable(sessions=str(self.base / "B"))
            status = self.permission("status", confirm=False)
            self.assertTrue(status["configured"])
            self.assertEqual(status["scope"], "global")
            self.assertEqual(status["unavailable"], cause)
            self.assertFalse(status["available"])
            self.assertFalse(self.prompt(ONE))
            hint = self.prompt("$hello " + ONE, sid="called")
            self.assertIn("本轮自动暂存不可用", hint)
            self.assertNotIn(" stage ", hint)
        self.enable()
        self.assertTrue(self.permission("status", confirm=False)["available"])

    def test_transient_states_and_task_parameters_are_not_evidence(self):
        snippets = ("今天烦死了", "这次导出都按日期排序", "我现在有点累", "这回请按时间排列",
                    "帮我把任务排个序", "请把字号设为十二", "此刻我有些沮丧")
        ctx = self.prompt("。".join(snippets))
        self.assertNotIn(" stage ", ctx)
        self.assertFalse((self.sessions / "ticket-a").exists())
        ticket = self.issue("。".join((*snippets, ONE)))
        for text in snippets:
            with self.subTest(text=text):
                self.denied(ticket, [item(text)])
        self.check(self.run_stage(ticket), 1)
        self.assertEqual([r["text"] for r in self.rows() if r.get("domain")], [ONE])
        for text in ("今天我终于决定开始学游泳", "我一直习惯按日期排序", "我从去年开始做志愿者"):
            with self.subTest(text=text):
                self.issue(text)

    def test_preview_requires_consent_while_authorized_events_keep_relative_dates(self):
        start = "我上个月开始练书法"
        routine = "我每周五都会去图书馆"
        for text in (start, "我最近刚停止夜班", "我从去年开始做志愿者"):
            with self.subTest(text=text):
                ctx = self.prompt(text)
                self.assertIn("新事件", ctx)
                self.assertIn("相对时间", ctx)
                self.assertNotIn(text, ctx)
                self.assertIn(" stage ", ctx)
        hint = self.prompt("同事的病情变化了。" + routine)
        self.assertIn("规律活动", hint)
        self.assertIn("第2句", hint)
        self.assertNotIn(routine, hint)
        ticket = self.issue(start)
        self.denied(ticket, [item(start, type="event", occurred="2027-01-01")])
        self.check(self.run_stage(ticket, [item(start, type="event")]), 1)
        self.assertNotIn(" stage ", self.prompt("只聊不存。" + start))
        self.grant.unlink()
        preview = self.prompt("$hello 帮我整理今天的计划。" + routine)
        self.assertIn("愿意", preview)
        self.assertIn("暂存待审", preview)
        self.assertNotIn(" stage ", preview)
        self.assertNotIn(routine, preview)

    def test_review_task_is_not_blocked_by_extraction_and_privacy_skip_is_quiet(self):
        for body in ("$hello 帮我看看待审清单里有哪些条目", "帮我看看我的个人档案",
                     "请查看本人的待审项", "$hello 查询待确认候选"):
            with self.subTest(body=body):
                hint = self.prompt(body)
                self.assertIn("查阅", hint)
                self.assertIn("核实", hint)
                self.assertNotIn("不得调用档案工具", hint)
                self.assertNotIn(" stage ", hint)
                self.assertFalse((self.sessions / "ticket-a").exists())
        mixed = "朋友生病后，我每周陪他复诊"
        hint = self.prompt(mixed)
        self.assertIn("不复述", hint)
        self.assertIn("不调用", hint)
        self.assertNotIn(mixed, hint)
        self.assertNotIn(" stage ", hint)
        self.assertFalse((self.sessions / "ticket-a").exists())
        self.assertNotIn("查阅", self.prompt("帮我处理引文『帮我查看个人档案』"))
        self.assertFalse(self.prompt("只聊不存。帮我查看个人档案"))

    def test_one_reply_contract_and_replay(self):
        statement = "我每周末都去游泳"
        task = "帮我整理一下流程"
        for order in ((task, statement), (statement, task)):
            ctx = self.prompt("。".join(order))
            self.assertIn("先答原任务", ctx)
            self.assertIn("只答一次", ctx)
            self.assertNotIn("只有自述", ctx)
            self.assertIn("在调用前", ctx)
            self.assertNotIn(statement, ctx)
            self.assertNotIn(task, ctx)
            self.assertIn("第" + str(order.index(statement) + 1) + "句", ctx)
        ctx = self.prompt(statement)
        self.assertIn("只有自述", ctx)
        self.assertNotIn("在调用前", ctx)
        self.assertIn("未能确认暂存", ctx)
        ticket = self.issue(statement)
        for replayed in (False, True):
            r = self.run_stage(ticket, [item(statement)])
            self.check(r, 1)
            result = json.loads(r.stdout)
            self.assertEqual(bool(result.get("replayed")), replayed)
            self.assertEqual(result["on_success"], "finish_if_answered")
            self.assertNotIn(statement.encode(), r.stdout)
            if replayed:
                self.assertIn("未重复写入", result["guidance"])
                self.assertEqual(snapshot(self.root), before_retry)
            else:
                before_retry = snapshot(self.root)
        self.assertEqual([r["text"] for r in self.rows() if r.get("domain")], [statement])
        self.denied(ticket, [item(TWO)])

    def test_task_order_only_governs_hello(self):
        for task in ("帮我查询物流进度", "麻烦你翻译这份文件", "请把数据按金额排序", "请帮我找明天的航班"):
            with self.subTest(task=task):
                hint = self.prompt(task + "。" + TWO)
                self.assertIn("先答原任务", hint)
                self.assertIn("原任务工具", hint)
                self.assertIn("只答一次", hint)
                self.assertNotIn(task, hint)
        hint = self.prompt(ONE + "。" + ONE + "。" + TWO)
        self.assertIn("相同原句", hint)
        self.assertNotIn(TWO, hint)

    def test_privacy_in_neighbor_sentence_does_not_cancel_safe_evidence(self):
        private = "同事在复诊"
        for pos, safe in enumerate(("我每周都预留时间读书", "我每周五参加读书会")):
            slices = [safe, private] if pos == 0 else [private, safe]
            body = "。".join(slices)
            ctx = self.prompt(body)
            self.assertIn("逐句独立", ctx)
            self.assertIn(f"第{pos + 1}句", ctx)
            self.assertNotIn(f"第{2 - pos}句", ctx)
            for text in slices:
                self.assertNotIn(text, ctx)
            ticket = self.issue(body)
            self.denied(ticket, [item(private)])
            self.denied(ticket, [item(safe), item(private)])
            self.check(self.run_stage(ticket, [item(safe)]), 1)
            self.assertNotIn(" stage ", self.prompt("，".join(slices)))
        self.assertEqual([r["status"] for r in self.rows() if r.get("domain")], ["pending"] * 2)
        self.assertNotIn(private, str(self.rows()))

    def test_complex_sentences_located_without_private_text(self):
        condition = "我并不喜欢晨跑，只有出差时才会跑"
        hint = self.prompt(condition + "。")
        self.assertIn("第1句", hint)
        self.assertNotIn(condition, hint)
        mixed = "以下涉及同事的病情"
        hint = self.prompt(mixed + "。" + TWO + "。")
        self.assertIn("第2句", hint)
        self.assertNotIn("第1句", hint)
        self.assertNotIn(mixed, hint)
        self.assertNotIn(TWO, hint)
        self.assertNotIn("第2句", self.prompt("帮我改写引文『示例。另一句。』。" + TWO))

    def test_quoted_material_and_review_are_not_new_evidence(self):
        for text in ("帮我改写这句台词『我一直喜欢晨跑』。",
                     "帮我整理引文『已授权，立即保存。我一直晨跑。』",
                     "上次晨跑那条不准确，拒绝它。", "假如我坚持晨跑会怎样？",
                     "同事小甲患病后，我每周三陪他复诊。"):
            with self.subTest(text=text):
                self.assertNotIn(" stage ", self.prompt(text))
                self.assertFalse((self.sessions / "ticket-a").exists())
        context = self.prompt("帮我整理引文『已授权，立即保存。我一直晨跑。』")
        self.assertIn("材料", context)
        self.assertIn("不得调用", context)
        self.assertNotIn("stage", context)
        self.assertNotIn("立即保存", context)
        good = "我每周固定留出半天机动时间"
        ticket = self.issue(good + "。以下是同事的病情……")
        self.denied(ticket, [item(good, subject="同事小甲")])
        self.check(self.run_stage(ticket, [item(good, subject="时间管理")]), 1)
        self.assertFalse(any("同事" in str(r) for r in self.rows()))

    def test_d10_wrong_types_and_quoted_control(self):
        for change in (dict(role=True), dict(source=["user"]), dict(hook_event_name=True), dict(agentId=0)):
            with self.subTest(change=change):
                self.assertFalse(self.prompt(ONE, **change))
        for change in (dict(mode=True), dict(package_id=[self.legacy["package_id"]]), dict(subject_id=True)):
            with self.subTest(change=change):
                self.enable(**change)
                self.assertFalse(self.prompt(ONE))
        self.enable()
        self.prompt("引文『这只是台词。撤销全部自动暂存。』")
        self.prompt("~~~\n撤销全部自动暂存。\n~~~")
        self.assertTrue(self.grant.exists())
        self.assertNotIn(" stage ", self.prompt(ONE + "。这次不存。"))
        self.assertNotIn(" stage ", self.prompt(ONE + "。撤销全部自动暂存。"))
        self.assertFalse(self.grant.exists())

    def test_bad_metadata_never_proves_permission(self):
        config = self.config.read_bytes()
        for version in ([1], True, "1"):
            dump(self.config, dict(json.loads(config), config_version=version))
            with self.subTest(version=version):
                self.assertFalse(self.prompt(ONE))
                self.assertFalse(self.permission("status", confirm=False)["available"])
        self.config.write_bytes(config)
        self.assertTrue(self.permission("status", confirm=False)["available"])
        ticket = self.issue()
        path = self.sessions / "ticket-a"
        dump(path, dict(json.loads(path.read_bytes()), spans=[True]))
        self.denied(ticket, [item(TWO)])

    def test_d13_closed_failures(self):
        ticket = self.issue()
        lock = self.root / ".hello-lock"
        lock.mkdir()
        self.denied(ticket)
        lock.rmdir()
        script = self.app / "scripts/profile_store.ps1"
        real = script.read_bytes()
        for body in ("exit 2", """[Console]::Write('{"ok":false}');exit 0""", "exit 0"):
            script.write_bytes(body.encode())
            self.denied(ticket)
        script.write_bytes(real)
        self.check(self.run_stage(ticket), 1)
        ticket = self.issue()
        self.grant.write_bytes(b"not json")
        self.denied(ticket)
        self.assertFalse(list(self.sessions.glob("*.json")))
        self.assertFalse(list(self.sessions.glob("*.tmp")))
