"""Offline contract tests. All bindings, providers and input are disposable."""
import json
import os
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
        status = json.loads(subprocess.check_output(RUN + [self.app / "scripts" / ("profile_store." + EXT),
                                                          "init", "--root", self.root, "--confirmed"]))
        self.cli = self.run_dir / ("mock." + EXT)
        self.cli.write_text("""
if ($env:HELLO_INTERNAL -ne '1') {exit 2}
[Console]::InputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
[IO.File]::AppendAllText("$PSScriptRoot/calls", ($args -join ' ') + [Environment]::NewLine)
[IO.File]::WriteAllText("$PSScriptRoot/input", [Console]::In.ReadToEnd())
if (Test-Path "$PSScriptRoot/revoke") { [IO.File]::WriteAllText("$PSScriptRoot/grant.json", '{}') }
[Console]::Write([IO.File]::ReadAllText("$PSScriptRoot/result"))
""" if WIN else """#!/bin/sh
set -eu
[ "$HELLO_INTERNAL" = 1 ]
d=$(dirname "$0")
printf '%s\\n' "$*" >> "$d/calls"
cat > "$d/input"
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
        r = subprocess.run(RUN + [self.app / "scripts" / ("hook." + EXT), host, self.run_dir],
                           input=json.dumps(event, ensure_ascii=False).encode(), capture_output=True,
                           env=dict(os.environ, HELLO_INTERNAL=internal), timeout=60, cwd=self.base)
        self.assertEqual((r.returncode, r.stdout.strip(), r.stderr), (0, b"", b""), r)

    def rows(self):
        return json.loads((self.root / "09-档案管理/02-审核与核实/候选处置索引.json").read_bytes())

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

    def test_hook_gates(self):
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
        self.assertFalse((self.run_dir / "calls").exists())
        self.assertEqual(before, self.rows())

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
