"""Run only against disposable installations and fictional data."""
import fnmatch
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SKILL = Path(__file__).resolve().parents[1]
ADMIN = Path("09-档案管理/04-资料包管理")
INDEX = ADMIN / "索引/files.json"


def contents(root):
    return {p.relative_to(root): p.read_bytes() if p.is_file() else None
            for p in root.rglob("*")}


class LayoutTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="hello-layout-")
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name).resolve()
        self.app = self.base / "测试 安装"
        self.install(self.app)
        self.config = self.app / ".hello/config.json"
        self.root = self.base / "虚构 档案"
        self.root.mkdir()

    def install(self, target):
        for name in ("assets", "scripts"):
            shutil.copytree(SKILL / name, target / name, dirs_exist_ok=True,
                            ignore=shutil.ignore_patterns("__pycache__"))

    def cli(self, op, root=None, *, ok=True, confirmed=True, adapter=None, app=None):
        adapter = adapter or os.environ.get("HELLO_TEST_ADAPTER", "py")
        script = (app or self.app) / "scripts" / ("profile_store." + adapter)
        prefix = {"py": [sys.executable, "-B", "-X", "utf8"],
                  "ps1": ["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File"],
                  "sh": [shutil.which("sh")]}[adapter]
        args = prefix + [str(script), op]
        if op == "init":
            args += ["--schema", "4"]
        if root is not None:
            args += ["--root", str(root)]
        if confirmed and op in ("init", "bind", "rebuild-index"):
            args += ["--confirmed"]
        env = dict(os.environ, HELLO_HOME=str(self.base / "unused"), PYTHONUTF8="1")
        proc = subprocess.run(args, env=env, cwd=self.base, capture_output=True, timeout=35)
        self.assertEqual(proc.stderr, b"")
        data = json.loads(proc.stdout)
        self.assertEqual((proc.returncode == 0, data["ok"]), (ok, ok), data)
        self.assertFalse((self.base / "unused").exists())
        return data

    def test_init_and_upgrade(self):
        self.cli("init", self.root, confirmed=False, ok=False)
        self.assertFalse(any(self.root.iterdir()))
        self.cli("init", self.root)
        self.assertEqual(self.cli("status")["schema_version"], 4)
        self.assertEqual(len([p for p in self.root.iterdir() if p.is_dir()]), 9)
        self.assertFalse(any((self.root / "01-物理世界").iterdir()))
        self.assertFalse((self.root / ".hello").exists())
        config = self.config.read_bytes()
        self.assertEqual(Path(json.loads(config)["profile_root"]), self.root)
        before = contents(self.root)
        self.assertEqual(self.cli("init", self.root)["created"], [])
        self.install(self.app)
        self.assertEqual(self.config.read_bytes(), config)
        self.cli("validate")
        self.assertEqual(contents(self.root), before)

    def test_move_then_reinstall(self):
        self.cli("init", self.root)
        config = self.config.read_bytes()
        moved = self.root.rename(self.base / "移动")
        self.cli("status", ok=False)
        self.cli("init", self.root, ok=False)
        self.assertFalse(self.root.exists())
        self.cli("bind", moved, ok=False, confirmed=False)
        self.assertEqual(self.config.read_bytes(), config)
        self.cli("bind", moved)
        self.assertEqual(Path(self.cli("resolve-root")["root"]), moved)
        new = self.base / "另一台设备"
        self.install(new)
        self.cli("bind", moved, app=new)
        self.assertEqual(self.cli("status", app=new)["subject_id"], self.cli("status")["subject_id"])

    def test_refuse_legacy_and_foreign(self):
        for file in (".hello-state", "manifest.json", "unrelated.txt"):
            path = self.root / file
            path.write_bytes(b"old data")
            self.cli("init", self.root, ok=False)
            self.cli("bind", self.root, ok=False)
            self.assertEqual(contents(self.root), {Path(file): b"old data"})
            path.unlink()
        self.cli("init", self.root)
        config = self.config.read_bytes()
        for field in ("subject_id", "package_id", "schema_version"):
            file = self.root / ADMIN / "manifest.json"
            old = file.read_bytes()
            file.write_bytes(json.dumps({**json.loads(old), field: "other"}).encode())
            before = contents(self.root)
            for op in ("status", "bind", "init", "rebuild-index"):
                self.cli(op, self.root, ok=False)
            self.assertEqual(contents(self.root), before)
            self.assertEqual(self.config.read_bytes(), config)
            file.write_bytes(old)

    def test_chinese_interview_path(self):
        self.cli("init", self.root)
        record = self.root / "06-访谈记录/2031/2031-04-01-复盘/对谈-一.md"
        record.parent.mkdir(parents=True)
        record.write_bytes("# 虚构\n".encode())
        self.cli("rebuild-index", self.root)
        self.cli("validate")
        record.rename(record.with_name("对谈.一.md"))
        self.cli("rebuild-index", self.root, ok=False)

    def test_status_validation_and_index(self):
        self.cli("init", self.root)
        doc = self.root / "个人全景档案.md"
        old = doc.read_bytes()
        doc.unlink()
        self.cli("status")
        self.assertIn(doc.name, str(self.cli("validate", ok=False)))
        doc.write_bytes(b"\xff")
        self.assertIn(doc.name, str(self.cli("validate", ok=False)))
        doc.write_bytes(old)
        directory = self.root / "01-物理世界/02-身体健康/07-睡眠与精力"
        directory.mkdir(parents=True)
        item = directory / "CL-0001-测试.md"
        item.write_bytes(b"# test\n")
        self.cli("rebuild-index", self.root)
        index = self.root / INDEX
        self.assertIn(item.name, str(json.loads(index.read_bytes())))
        index.unlink()
        self.assertIn(index.name, str(self.cli("validate", ok=False)))
        self.cli("rebuild-index", self.root)
        self.cli("validate")
        item.write_bytes(b"changed")
        self.assertIn(item.name, str(self.cli("validate", ok=False)))
        bad = directory.parent / "07-错误分类"
        bad.mkdir()
        self.assertIn(bad.name, str(self.cli("rebuild-index", self.root, ok=False)))

    def test_config_not_writable(self):
        (self.app / ".hello").write_bytes(b"blocked")
        self.cli("init", self.root, ok=False)
        self.assertFalse(any(self.root.iterdir()))

    def test_no_access_to_unrelated_tree(self):
        self.cli("init", self.root)
        data = self.root / "01-物理世界"
        if os.name == "nt":
            subprocess.run(["powershell", "-NoProfile", "-Command",
                            "New-Item -ItemType Junction -Path 'foreign' -Target '..' | Out-Null"],
                           cwd=data, check=True)
        else:
            (data / "foreign").symlink_to(self.base)
        before = self.config.read_bytes()
        self.cli("status")
        self.cli("validate", ok=False)
        self.cli("rebuild-index", self.root, ok=False)
        self.assertEqual(self.config.read_bytes(), before)

    def test_explicit_confirmation_and_missing_root(self):
        self.cli("init", ok=False)
        self.cli("bind", ok=False)
        self.cli("init", self.root)
        before = self.config.read_bytes()
        self.cli("bind", self.base / "missing", ok=False)
        self.cli("rebuild-index", self.root, confirmed=False, ok=False)
        self.assertEqual(self.config.read_bytes(), before)
        self.assertFalse((self.base / "missing").exists())

    def test_distribution(self):
        rules = SKILL.parent.parent.parent / "Agent规则/scripts/distribution.json"
        if not rules.exists():
            self.skipTest("Only in the source repository")
        config = json.loads(rules.read_bytes())
        entry = next(x for x in config["projects"] if x["name"] == "skills")
        def included(path):
            return any(fnmatch.fnmatchcase("hello/" + path, rule) for rule in entry["include"])
        self.assertFalse(included(".hello/config.json"))
        for file in ("SKILL.md", "scripts/layout4.py", "scripts/history.ps1", "scripts/history.awk",
                     "scripts/extraction.ps1", "scripts/extraction.awk", "references/extraction.md",
                     "assets/extraction.schema.json", "assets/directory-schema.json"):
            self.assertTrue(included(file), file)

    def test_concurrent_write_guard(self):
        self.cli("init", self.root)
        lock = self.root / ".hello-lock"
        lock.mkdir()
        before = contents(self.root)
        result = self.cli("rebuild-index", self.root, ok=False)
        self.assertIn("busy", result["error"].lower())
        self.assertEqual(contents(self.root), before)

    @unittest.skipIf(os.name == "nt" or getattr(os, "geteuid", lambda: 0)() == 0,
                     "requires unprivileged POSIX mode bits")
    def test_read_only_install(self):
        self.app.chmod(0o500)
        try:
            self.cli("init", self.root, ok=False)
            self.assertFalse(any(self.root.iterdir()))
            self.assertFalse(self.config.exists())
        finally:
            self.app.chmod(0o700)

    def check_adapter(self, name):
        self.cli("init", self.root, adapter=name)
        self.assertEqual(self.cli("status", adapter=name)["schema_version"], 4)
        self.cli("validate", self.root, adapter="py")
        self.cli("rebuild-index", self.root, adapter=name)
        self.cli("bind", self.root, adapter=name)
        self.cli("validate", adapter=name)

    def test_native_independence(self):
        for name in ("profile_store.sh", "profile_store.ps1"):
            code = (SKILL / "scripts" / name).read_text(encoding="utf-8-sig")
            self.assertNotIn("profile_store.py", code)

    def test_status_reads_only_metadata(self):
        self.cli("init", self.root)
        code = """
import sys, os
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import profile_store
def audit(event, args):
    if event in ('os.listdir', 'os.scandir', 'open') and isinstance(args[0], (str, bytes)):
        path = Path(os.fsdecode(args[0])).absolute()
        if Path(sys.argv[2]) in path.parents or str(path) == sys.argv[2]:
            assert event == 'open' and path.name in ('manifest.json','state.json'), (event,path)
sys.addaudithook(audit)
sys.exit(profile_store.main(['status']))
"""
        subprocess.run([sys.executable, "-B", "-c", code, str(self.app / "scripts"),
                        str(self.root)], check=True, stdout=subprocess.PIPE, cwd=self.base)

    def test_damaged_rebind(self):
        self.cli("init", self.root)
        before = self.config.read_bytes()
        copy = self.base / "copy"
        shutil.copytree(self.root, copy)
        (copy / "人生时间线.md").unlink()
        self.cli("bind", copy, ok=False)
        self.assertEqual(self.config.read_bytes(), before)
        self.cli("rebuild-index", ok=False)
        self.cli("init", "", ok=False)
        self.cli("init", "   ", ok=False)

    @unittest.skipUnless(shutil.which("powershell"), "Windows only")
    def test_ps1(self):
        self.check_adapter("ps1")

    @unittest.skipUnless(shutil.which("sh"), "POSIX shell required")
    def test_sh(self):
        self.check_adapter("sh")
