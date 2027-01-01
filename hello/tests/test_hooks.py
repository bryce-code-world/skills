"""Offline contract tests. All bindings, providers and input are disposable."""
import json
import os
import re
import time
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

TEXT = "我从去年开始喜欢晨跑"
ITEM = dict(domain="01.02", type="fact", subject="运动", summary="喜欢晨跑", evidence=TEXT, occurred="")
SKILL = Path(__file__).resolve().parents[1]
WIN = os.name == "nt"
EXT = "ps1" if WIN else "sh"
RUN = ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"] if WIN else ["sh"]


def dump(path, obj):
    path.write_bytes(json.dumps(obj, ensure_ascii=False).encode())


class Hooks(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="hello hooks ")
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.app = self.base / "安装"
        self.root = self.base / "虚构 资料"
        self.run_dir = self.base / "private"
        self.run_dir.mkdir(mode=0o700)
        for part in ("assets", "scripts", "references"):
            shutil.copytree(SKILL / part, self.app / part)
        self.schema = "5" if self._testMethodName.endswith("_reader") else "4"
        status = json.loads(subprocess.check_output(RUN + [self.app / "scripts" / ("profile_store." + EXT),
                                                          "init", "--schema", self.schema, "--root", self.root, "--confirmed"]))
        self.cli = self.run_dir / ("mock." + EXT)
        self.cli.write_text("""
if ($env:HELLO_INTERNAL -ne '1') {exit 2}
[Console]::InputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
[IO.File]::AppendAllText("$PSScriptRoot/calls", ($args -join ' ') + [Environment]::NewLine)
[IO.File]::WriteAllText("$PSScriptRoot/input", [Console]::In.ReadToEnd())
if (Test-Path "$PSScriptRoot/transient") { Remove-Item -LiteralPath "$PSScriptRoot/transient"; exit 75 }
if (Test-Path "$PSScriptRoot/slow") { Start-Sleep -Seconds 12 }
if (Test-Path "$PSScriptRoot/revoke") { [IO.File]::WriteAllText("$PSScriptRoot/grant.json", '{}') }
[Console]::Write([IO.File]::ReadAllText("$PSScriptRoot/result"))
""" if WIN else """#!/bin/sh
set -eu
[ "$HELLO_INTERNAL" = 1 ]
d=$(dirname "$0")
printf '%s\\n' "$*" >> "$d/calls"
cat > "$d/input"
if [ -f "$d/transient" ]; then rm "$d/transient"; exit 75; fi
if [ -f "$d/slow" ]; then exec sleep 12; fi
if [ -f "$d/revoke" ]; then echo '{}' > "$d/grant.json"; fi
cat "$d/result"
""", encoding="utf8")
        self.cli.chmod(0o700)
        self.policy = dict(state="enabled", transport="local-isolated", origin="personal",
                           package_id=status["package_id"], subject_id=status["subject_id"],
                           root=str(self.root), cwd=str(self.base), cli=str(self.cli),
                           revision="v1", session="a", excluded="no", host="codex")
        (self.run_dir / "approved.txt").write_bytes(TEXT.encode())
        self.configure()

    def configure(self, **changes):
        self.policy.update(changes)
        dump(self.run_dir / "grant.json", self.policy)
        result = dict(candidates=[ITEM])
        if self.policy["host"] != "codex":
            result = dict(event="result", type="result", structured_output=result)
        dump(self.run_dir / "result", result)

    def event(self, kind="submit", session="a", turn=1, text=TEXT, internal="", **changes):
        host = self.policy["host"]
        if host == "agy":
            event = dict(hookEventName="PreInvocation" if kind == "submit" else kind,
                         conversationId=session, rootConversationId=session, lastUserInput=text,
                         invocationNum=0, initialNumSteps=turn, executionNum=0, fullyIdle=True,
                         terminationReason="NO_TOOL_CALL", continuationActive=False)
        else:
            event = dict(hook_event_name="UserPromptSubmit" if kind == "submit" else kind,
                         session_id=session, stop_hook_active=False)
            event["turn_id" if host == "codex" else "prompt_id"] = str(turn)
            if kind == "submit":
                event.update(prompt=text)
        event.update(cwd=str(self.base))
        event.update(changes)
        r = subprocess.run(RUN + [self.app / "scripts" / ("hook." + EXT), host, self.run_dir, *getattr(self, "managed", [])],
                           input=json.dumps(event, ensure_ascii=False).encode(), capture_output=True,
                           env=dict(os.environ, HELLO_INTERNAL=internal), timeout=60, cwd=self.base)
        self.assertEqual((r.returncode, r.stdout.strip(), r.stderr), (0, b"", b""), r)

    def rows(self):
        return json.loads((self.root / "09-档案管理/02-审核与核实/候选处置索引.json").read_bytes())

    def control(self, action):
        self.managed = ["managed"]
        result = subprocess.check_output(RUN + [self.app / "scripts" / ("runtime." + EXT),
                                                self.policy["host"], self.run_dir, action], timeout=50)
        self.assertNotIn(TEXT.encode(), result)
        return json.loads(result)

    def lifecycle(self, host):
        self.configure(host=host, dispatch="manual")
        registered = self.control("register")
        self.assertTrue(registered["enabled"])
        self.assertEqual((registered["last_success"], registered["last_trigger"]), ("", ""))
        fragment = self.run_dir / ("hello-" + host) / "hooks.json"
        events = json.loads(fragment.read_bytes())["hooks"]
        self.assertIn("PreInvocation" if host == "agy" else "UserPromptSubmit", events)
        self.assertIn("managed", events["Stop"][0]["hooks"][0]["command"])
        self.event()
        self.event("Stop")
        self.assertEqual(self.control("drain")["success"], 1)
        self.assertFalse(self.control("pause")["enabled"])
        self.event(turn=2)
        self.assertTrue(self.control("resume")["enabled"])
        self.event("Stop", turn=2)
        self.assertEqual(self.control("status")["backlog"], 0)
        self.event(turn=3)
        self.event("Stop", turn=3)
        moved = self.base / "迁移副本"
        shutil.copytree(self.root, moved)
        store = RUN + [self.app / "scripts" / ("profile_store." + EXT), "bind", "--root"]
        subprocess.check_output(store + [moved, "--confirmed"])
        self.assertEqual(self.control("drain")["backlog"], 0)
        self.assertEqual(self.control("status")["success"], 1)
        self.assertFalse(self.control("status")["enabled"])
        subprocess.check_output(store + [self.root, "--confirmed"])
        self.assertFalse(self.control("close")["enabled"])
        self.assertFalse((self.run_dir / "approved.txt").exists())
        self.assertFalse(self.control("resume")["enabled"])
        self.assertTrue(fragment.exists())
        self.assertFalse(self.control("unregister")["registered"])
        self.assertFalse(fragment.exists())
        self.assertEqual(len((self.run_dir / "calls").read_bytes().splitlines()), 1)

    @unittest.skipUnless(WIN, "Codex session mode uses Windows PowerShell")
    def test_codex_session(self):
        markers = self.run_dir / "markers"

        def send(prompt, sid="a", **extra):
            event = dict(prompt=prompt, session_id=sid, hook_event_name="UserPromptSubmit", **extra)
            out = subprocess.check_output(RUN + [self.app / "scripts/hook.ps1", "codex", markers, "session"],
                                          input=json.dumps(event).encode())
            return json.loads(out) if out else {}

        self.assertFalse(send("提到 $hello"))
        self.assertFalse(send("$hello", "../x"))
        self.assertFalse(send("$hello", agent_id="child"))
        self.assertFalse(markers.exists())
        self.assertIn("hookSpecificOutput", send(r"[$hello](C:\test\hello\SKILL.md) 你好"))
        self.assertFalse(send(TEXT, "b"))
        result = send(TEXT)["hookSpecificOutput"]
        self.assertNotIn(TEXT, result["additionalContext"])
        self.assertEqual((markers / "active-a").read_bytes(), b"")
        self.assertIn("systemMessage", send("$hello off"))
        self.assertFalse(send(TEXT))
        self.assertIn("hookSpecificOutput", send("$hello"))

    @unittest.skipUnless(WIN, "Windows session staging")
    def test_codex_session_stage_reader(self):
        self.test_codex_session_stage()

    @unittest.skipUnless(WIN, "Windows session staging")
    def test_codex_session_stage(self):
        markers = self.run_dir / "markers"
        cmd = RUN + [self.app / "scripts/hook.ps1", "codex", markers]
        admin = self.root / "09-档案管理/02-审核与核实"
        inbox = admin / "待确认信息.md"
        index = admin / "候选处置索引.json"
        overview = self.root / "个人全景档案.md"
        if self.schema == "5":
            inbox = self.root / "_档案管理/待确认.md"
            index = self.root / "_档案管理/系统/资料包/候选处置索引.json"
            overview = self.root / "随手记.md"
        original = overview.read_bytes()
        grant = self.app / ".hello/codex-session.json"
        permission = dict(mode="auto-stage", sessions=str(markers), **{
            k: self.policy[k] for k in ("root", "package_id", "subject_id")})

        tickets = {}

        def submit(prompt, turn, sid="a", **extra):
            event = dict(hook_event_name="UserPromptSubmit", session_id=sid, turn_id=turn, prompt=prompt, **extra)
            data = subprocess.check_output(cmd + ["session"], input=json.dumps(event).encode())
            ctx = json.loads(data or b"{}").get("hookSpecificOutput", {}).get("additionalContext", "")
            match = re.search(r" stage [\w-]+ [\w-]+ ([0-9a-f]{32})", ctx)
            if match:
                tickets[turn] = match[1]
            return ctx

        def stage(turn, ok=False, item=dict(ITEM, summary=TEXT), sid="a"):
            result = subprocess.run(cmd + ["stage", sid, turn, tickets.get(turn, "0"*32)], capture_output=True,
                                    env=dict(os.environ, CODEX_THREAD_ID=sid),
                                    input=json.dumps(dict(candidates=[item])).encode(), timeout=50)
            self.assertNotIn(TEXT.encode(), result.stdout + result.stderr)
            self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
            self.assertEqual(json.loads(result.stdout)["ok"], ok)

        dump(grant, permission)
        self.assertFalse(submit(TEXT, "t0"))
        stage("t0")
        dump(grant, dict(permission, scope="global"))
        self.assertIn("stage", submit(TEXT, "first", "b"))
        dump(grant, permission)
        stage("first", sid="b")
        self.assertFalse(submit(TEXT, "next", "b"))
        dump(grant, dict(permission, scope="global"))
        self.assertFalse(submit(TEXT, "agent", "b", agent_id="child"))
        self.assertFalse(submit("别记录。"+TEXT, "skip", "b"))
        stage("skip", sid="b")
        self.assertFalse(submit("```text\n"+TEXT+"\n```", "code", "b"))
        self.assertIn("stage", submit(TEXT, "normal", "b"))
        stage("normal", True, sid="b")
        self.assertIn(ITEM["summary"], inbox.read_text(encoding="utf8"))
        self.assertFalse(submit("$hello off", "stop", "b"))
        stage("normal", sid="b")
        self.assertFalse(submit(TEXT, "later", "b"))
        self.assertNotIn("stage", submit("$hello on", "resume", "b"))
        self.assertIn("stage", submit(TEXT, "later2", "b"))
        dump(grant, permission)
        context = submit("$hello " + TEXT + "。", "t1")
        self.assertIn("stage", context)
        self.assertNotIn(TEXT, context)
        self.assertNotIn(TEXT.encode(), (markers / "active-a").read_bytes())
        stage("t1", sid="b")
        stage("t1", item=dict(ITEM, evidence="其他内容"))
        stage("t1", item=dict(ITEM, summary=TEXT, op="accept"))
        self.assertEqual(len(json.loads(index.read_bytes())), 2)
        stage("t1", True)
        self.assertIn(ITEM["summary"], inbox.read_text(encoding="utf8"))
        submit(TEXT, "t2")
        stage("t1")
        stage("t2", True)
        rows = json.loads(index.read_bytes())
        self.assertEqual(sum(r["status"] == "pending" for r in rows.values()), 1)
        self.assertFalse(any(r["status"] == "accepted" for r in rows.values()))
        self.assertEqual(original, overview.read_bytes())
        submit("密码" + TEXT, "t3")
        stage("t3", item=dict(ITEM, evidence="密码" + TEXT))
        submit(TEXT, "t4")
        dump(grant, dict(permission, package_id="foreign"))
        stage("t4")
        dump(grant, permission)
        submit("$hello off", "t5")
        stage("t4")
        self.assertFalse(submit(TEXT, "t6"))

    def test_lifecycle_codex(self):
        self.lifecycle("codex")

    def test_lifecycle_agy(self):
        self.lifecycle("agy")

    def test_lifecycle_claude(self):
        self.lifecycle("claude")

    def test_runtime_queue_reader(self):
        self.test_runtime_queue()

    def test_runtime_queue(self):
        self.configure(dispatch="manual")
        self.assertTrue(self.control("register")["registered"])
        self.event()
        self.event("Stop")
        self.event("Stop")
        self.assertEqual(self.control("status")["backlog"], 1)
        self.assertFalse((self.run_dir / "calls").exists())
        (self.run_dir / "transient").touch()
        info = self.control("drain")
        self.assertEqual(info["success"], 1, info)
        self.assertEqual(info["attempts"], 2)
        self.assertGreater(info["pending"], 0)
        self.event()
        self.event("Stop")
        self.event(turn=2, internal="1")
        self.event("Stop", turn=2)
        self.assertEqual(self.control("drain")["attempts"], 2)
        self.assertEqual(len((self.run_dir / "calls").read_bytes().splitlines()), 2)
        self.assertTrue(self.control("status")["last_success"])
        self.assertFalse(self.control("unregister")["registered"])
        self.assertFalse((self.run_dir / "approved.txt").exists())

    def test_runtime_gaps(self):
        self.configure(dispatch="manual")
        self.control("register")
        self.event()
        self.event(turn=2)
        self.event("Interrupt", turn=2)
        self.event(turn=3)
        self.event("Stop", turn=3)
        self.control("pause")
        self.event(turn=4)
        self.control("resume")
        self.event("Stop", turn=4)
        self.event(turn=5)
        self.event("Stop", turn=5)
        self.configure(revision="new")
        info = self.control("drain")
        self.assertGreaterEqual(info["gaps"], 4, info)
        self.assertEqual(info["backlog"], 0)
        self.assertFalse((self.run_dir / "calls").exists())
        self.event(turn=6)
        self.event("Stop", turn=6)
        (self.app / ".hello/config.json").unlink()
        self.assertGreaterEqual(self.control("drain")["gaps"], 5)
        self.assertFalse((self.run_dir / "calls").exists())

    def test_runtime_timeout(self):
        self.configure(dispatch="manual", timeout=2)
        self.control("register")
        (self.run_dir / "slow").touch()
        self.event()
        self.event("Stop")
        info = self.control("drain")
        self.assertEqual(info["attempts"], 2, info)
        self.assertEqual(info["failure"], "timeout")
        self.assertEqual(self.rows(), {})
        self.assertEqual(info["gaps"], 1)
        self.assertFalse(list(self.run_dir.rglob("request.json")))

    def test_runtime_cleanup(self):
        self.configure(host="claude", dispatch="manual")
        self.control("register")
        self.event()
        self.event("Stop")
        queue = self.run_dir / "hello-claude"
        self.assertNotIn(TEXT.encode(), b"".join(f.read_bytes() for f in queue.iterdir() if f.is_file()))
        (queue / "expires").write_text("1", encoding="ascii")
        info = self.control("drain")
        self.assertFalse(info["enabled"])
        self.assertEqual(info["failure"], "expired")
        self.assertFalse((self.run_dir / "approved.txt").exists())
        self.assertFalse((self.run_dir / "calls").exists())
        (queue / "hooks.json").write_bytes(b"{}")
        self.assertFalse(self.control("status")["registered"])
        self.control("unregister")
        self.assertEqual((queue / "hooks.json").read_bytes(), b"{}")

    def test_runtime_recovery(self):
        self.configure(host="agy", dispatch="manual")
        self.control("register")
        self.event()
        queue = self.run_dir / "hello-agy"
        os.utime(queue / "a.active", (1, 1))
        self.assertEqual(self.control("drain")["failure"], "missing_stop")
        self.event(turn=2)
        self.event("Stop", turn=2)
        job = queue / "a.2"
        job.mkdir()
        (job / "request.json").write_text("interrupted", encoding="ascii")
        if not WIN:
            lock = queue / "worker.lock"
            lock.mkdir()
            (lock / "pid").write_text("999999999", encoding="ascii")
        info = self.control("drain")
        self.assertEqual(info["success"], 1, info)
        self.assertEqual(info["backlog"], 0)
        self.assertFalse(job.exists())
        self.assertIn("agy/a/2", str(self.rows()))

    def test_runtime_async(self):
        self.control("register")
        self.event()
        self.event("Stop")
        for _ in range(30):
            info = self.control("status")
            if info["success"]:
                break
            time.sleep(.4)
        self.assertEqual(info["success"], 1, info)
        self.assertIn("codex/a/1", str(self.rows()))

    def test_hook_sessions(self):
        for host, flag in [("codex", "--ephemeral"), ("agy", "--disable-slash-commands"),
                           ("claude", "--no-session-persistence")]:
            for session, turn in [("a", 1), ("a", 2), ("b", 1)]:
                self.configure(host=host, session=session)
                self.event(session=session, turn=turn)
                self.event(session=session, turn=turn, invocationNum=1)
                self.event("Stop", session, turn)
                self.event("Stop", session, turn)
                self.assertIn(f"{host}/{session}/{turn}", str(self.rows()))
                args = (self.run_dir / "calls").read_text(encoding="utf8").splitlines()[-1]
                self.assertIn(flag, args)
                self.assertNotIn(TEXT, args)
                data = (self.run_dir / "input").read_text(encoding="utf8")
                for value in (TEXT, "01.02", "03.01", "candidates"):
                    self.assertIn(value, data)
        self.assertEqual(len((self.run_dir / "calls").read_bytes().splitlines()), 9)
        self.assertIn("喜欢晨跑", str(self.rows()))
        self.assertNotIn(TEXT.encode(), b"".join(p.read_bytes() for p in (self.app / ".hello").rglob("*") if p.is_file()))

    @unittest.skipIf(WIN, "POSIX hook parser")
    def test_native_event_and_status(self):
        def parse(mode, payload, expected):
            run = subprocess.run(["awk", "-v", "host=codex", "-v", "app="+str(self.app),
                                  "-v", "dir="+str(self.run_dir), "-v", "mode="+mode,
                                  "-f", self.app/"scripts/hook.awk"],
                                 input=json.dumps(payload, ensure_ascii=False).encode(), capture_output=True)
            if expected is None:
                self.assertEqual((run.returncode, run.stdout), (1, b""), run)
            else:
                self.assertEqual((run.returncode, run.stdout.strip()), (0, expected), run)
        status = {k: self.policy[k] for k in ("root", "package_id", "subject_id")}
        status.update(ok=True, profile_version=1, progress_version=1, capture_mode="prompt")
        parse("status", status, b"1 1")
        parse("status", dict(status, capture_mode="explicit"), None)
        event = dict(hook_event_name="UserPromptSubmit", session_id="a", turn_id="x",
                     cwd=str(self.base), prompt=TEXT)
        parse("event", event, b"UserPromptSubmit a x")
        parse("event", dict(event, role="assistant"), None)
        parse("event", dict(event, prompt="跳过"), b"cancel a")
        parse("request", dict(candidates=[]), b"")

    def test_hook_gates(self):
        # A silent exit is also what a broken runner looks like. Prove the route works first.
        self.event(turn=50)
        self.assertTrue((self.run_dir / "codex-a.active").is_file())
        self.event("Stop", turn=50)
        self.assertIn("codex/a/50", str(self.rows()))
        original = self.policy.copy()
        before = self.rows()
        for changes in [dict(state="paused"), dict(state="off"), dict(state=""), dict(excluded="yes"),
                        dict(transport="external"), dict(subject_id="other"), dict(origin="unknown")]:
            self.configure(**(dict(original, **changes)))
            self.event()
            self.event("Stop")
        self.configure(**original)
        for changes in [dict(session="b"), dict(internal="1"), dict(agent_id="x"), dict(cwd="other"),
                        dict(role="assistant"), dict(turn_id=""), dict(text="他说喜欢晨跑"),
                        dict(text="假如我喜欢晨跑"), dict(text="我现在很烦"), dict(text="将字号设为12")]:
            self.event(**changes)
        self.event("Stop")
        self.event()
        self.event("Interrupt")
        self.event("Stop")
        self.event(turn=2)
        self.configure(revision="v2")
        self.event("Stop", turn=2)
        self.configure(host="agy")
        self.event(rootConversationId="")
        self.event("Stop")
        (self.app / ".hello/config.json").unlink()
        self.event()
        self.event("Stop")
        self.assertEqual(len((self.run_dir / "calls").read_bytes().splitlines()), 1)
        self.assertEqual(before, self.rows())

    @unittest.skipUnless(WIN, "Windows queue and schema 5")
    def test_pending_queue_reader(self):
        pending = self.root / "_档案管理/系统/版本与恢复/事务/pending"
        pending.mkdir(parents=True)
        self.event()
        self.assertFalse((self.run_dir / "codex-a.active").exists())
        pending.rmdir()
        self.event(turn=2)
        self.assertTrue((self.run_dir / "codex-a.active").is_file())

    def test_hook_revocation_and_replay(self):
        before = self.rows()
        (self.run_dir / "revoke").touch()
        self.event()
        self.event("Stop")
        self.assertEqual(before, self.rows())
        (self.run_dir / "revoke").unlink()
        self.configure(revision="v2")
        self.event()
        self.event("Stop")
        self.assertEqual(before, self.rows())
        self.assertEqual(len((self.run_dir / "calls").read_bytes().splitlines()), 1)
        self.event(turn=2)
        self.event("Stop", turn=2, stop_hook_active=True)
        self.assertEqual(before, self.rows())
        self.configure(host="agy")
        self.event(turn=3)
        self.event("Stop", turn=3, fullyIdle=False)
        self.assertEqual(before, self.rows())
        self.configure(host="claude")
        self.event(prompt_id=None)
        self.event("Stop", prompt_id=None)
        self.assertEqual(len((self.run_dir / "calls").read_bytes().splitlines()), 1)

    def test_hook_invalid_output(self):
        before = self.rows()
        for i, obj in enumerate([dict(candidates=[]), dict(candidates=[ITEM], op="approve"),
                                 dict(candidates=[dict(ITEM, evidence="无依据")]),
                                 dict(candidates=[dict(ITEM, domain="99.99")]), "broken"]):
            dump(self.run_dir / "result", obj)
            self.event(turn=i)
            self.event("Stop", turn=i)
            self.assertEqual(before, self.rows())
        self.assertEqual(len((self.run_dir / "calls").read_bytes().splitlines()), 5)
        self.assertFalse(list(self.run_dir.rglob("request.json")))
