"""Schema 4. Local binding is installation state, never part of the profile."""
from __future__ import annotations

import hashlib
import json
import os
import re
import stat
import tempfile
import uuid
from contextlib import contextmanager
from pathlib import Path

INSTALL = Path(__file__).resolve().parents[1]
CONFIG = INSTALL / ".hello/config.json"
SCHEMA = INSTALL / "assets/directory-schema.json"
ADMIN = "09-档案管理/04-资料包管理/"
MANIFEST = ADMIN + "manifest.json"
STATE = ADMIN + "state.json"
INDEX = ADMIN + "索引/files.json"
IDS = ("package_id", "subject_id")
READ = {"resolve-root", "status", "validate"}


def check(condition, message):
    if not condition:
        raise ValueError(message)


def safe(path):
    """Reject links (including NTFS junctions) before reading or writing."""
    try:
        info = path.lstat()
    except FileNotFoundError:
        return
    check(not stat.S_ISLNK(info.st_mode) and
          not getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT,
          f"Linked path: {path}")


def read_json(path):
    try:
        obj = json.loads(path.read_bytes().decode("utf-8"))
    except (ValueError, OSError) as exc:
        raise ValueError(f"Cannot read JSON: {path}") from exc
    check(isinstance(obj, dict), f"Expected JSON object: {path}")
    return obj


def encode(obj):
    return (json.dumps(obj, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode()


def replace(path, obj):
    fd, tmp = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as out:
            out.write(encode(obj))
            out.flush()
            os.fsync(out.fileno())
        os.replace(tmp, path)
    finally:
        Path(tmp).unlink(missing_ok=True)


def identity(obj, path):
    for key in IDS:
        check(isinstance(obj.get(key), str) and re.fullmatch(r"[a-z0-9-]{1,80}", obj[key]),
              f"Invalid {key}: {path}")
    return {key: obj[key] for key in IDS}


def binding():
    safe(CONFIG.parent)
    safe(CONFIG)
    if not CONFIG.exists():
        return None
    cfg = read_json(CONFIG)
    identity(cfg, CONFIG)
    check(cfg.get("config_version") == 1 and isinstance(cfg.get("profile_root"), str)
          and Path(cfg["profile_root"]).is_absolute(), f"Invalid binding: {CONFIG}")
    return cfg


def metadata(root, cfg):
    for part in (root / "09-档案管理", root / ADMIN, root / MANIFEST, root / STATE):
        safe(part)
    check(not (root / ADMIN / "事务/pending").exists(), "Interrupted journal; recover first.")
    manifest = read_json(root / MANIFEST)
    check(manifest.get("schema_version") == 4, f"Unsupported version: {MANIFEST}")
    ids = identity(manifest, MANIFEST)
    if cfg:
        check(ids == identity(cfg, CONFIG), "Package or subject mismatch; binding unchanged.")
    state = read_json(root / STATE)
    check(identity(state, STATE) == ids and state.get("schema_version") == 4 and
          state.get("capture_mode") in ("prompt", "explicit", "auto-stage") and
          all(type(state.get(k)) is int and state[k] >= 1 for k in ("profile_version", "progress_version")),
          f"Invalid state: {STATE}")
    return dict(schema_version=4, **ids, **{k: state[k] for k in
                ("capture_mode", "profile_version", "progress_version")})


def schema():
    spec = read_json(SCHEMA)
    paths = spec["paths"]
    check(spec["schema_version"] == 4 and all(
        key and "\\" not in key and not key.startswith("/") and ":" not in key
        and ".." not in key.split("/") for key in paths), "Invalid directory schema")
    return spec


def templates(spec, ids):
    files = {}
    for name, duty in spec["paths"].items():
        if name == spec["change_log"] or name.endswith("/") or "<" in name:
            continue
        if name.endswith(".md"):
            text = f"# {Path(name).stem}\n\n{duty}\n"
            if name == "README.md":
                text += "\n" + "".join(f"- {p} — {d}\n" for p, d in spec["paths"].items()
                                      if p.endswith("/") and p.count("/") == 1)
            if name.endswith("/主题覆盖矩阵.md"):
                text = (INSTALL / "assets/profile-templates/target-package/主题覆盖矩阵.md").read_text(encoding="utf-8")
            files[name] = text.encode()
        else:
            files[name] = encode({})
    files[MANIFEST] = encode(dict(schema_version=4, **ids))
    files[STATE] = encode(dict(schema_version=4, **ids, capture_mode="prompt",
                               profile_version=1, progress_version=1))
    return files


def path_rules(spec):
    # Only a terminal topic may hold content. Dynamic suffixes have explicit depth.
    dirs, leaves = set(), set()
    tokens = {"年份": r"(?:[0-9]{4}|年份待核实)", "序号": r"[0-9]+",
              "会话编号": r"[0-9]{4}-[0-9]{2}-[0-9]{2}[\w.-]*", "轮次编号": r"[\w-]+"}

    def pattern(path):
        return "".join(tokens.get(s[1:-1], r"[^/<>]+") if s.startswith("<") else re.escape(s)
                       for s in re.split(r"(<[^>]+>)", path))

    for path in spec["paths"]:
        if path != spec["change_log"] and not path.endswith("/") and "<" not in path:
            continue
        if path.endswith("/") and not any(x != path and x.startswith(path) for x in spec["paths"]):
            for prefix, suffix in spec["suffixes"].items():
                if path.startswith(prefix):
                    path += suffix
            if not path.startswith(ADMIN):
                leaves.add(pattern(path) + r"[^/]+")
        elif path.endswith(".md"):
            leaves.add(pattern(path))
        parts = path.split("/")[:-1]
        for depth in range(1, len(parts) + 1):
            dirs.add(pattern("/".join(parts[:depth])))
    return re.compile("|".join(sorted(dirs))), re.compile("|".join(sorted(leaves)))


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def inventory(root, spec, *, migration=False):
    directories, documents = path_rules(spec)
    required = {x for x in spec["paths"] if x != spec["change_log"] and "<" not in x and
                (not x.endswith("/") or x.count("/") == 1)}
    hashes = {}
    issues = []

    def scan(folder):
        for item in folder.iterdir():
            safe(item)
            path = item.relative_to(root).as_posix()
            if path == ".hello-lock":
                continue
            if item.is_dir():
                if migration and path in (".backups", "历史版本"):
                    # Old directory skeletons have no content. Never ignore a file or link.
                    def empty(folder):
                        for child in folder.iterdir():
                            safe(child)
                            check(child.is_dir(), "Nonempty historical folder")
                            empty(child)
                    empty(item)
                    continue
                required.discard(path + "/")
                if directories.fullmatch(path):
                    scan(item)
                else:
                    issues.append("Unknown directory: " + path)
                continue
            if not item.is_file() or item.stat().st_nlink > 1:
                issues.append("Unsafe file: " + path)
                continue
            if path == INDEX:
                continue
            if path not in required and not documents.fullmatch(path):
                issues.append("Unknown file: " + path)
                continue
            required.discard(path)
            if path.endswith(".json") and path.startswith("09-"):
                read_json(item)
            if path.endswith(".md") and not path.startswith(("05-", "08-")):
                try:
                    data = item.read_bytes()
                    if not data.decode("utf-8").strip() or b"\r" in data or b"\0" in data:
                        issues.append("Invalid Markdown: " + path)
                except UnicodeError:
                    issues.append("Invalid UTF-8: " + path)
            hashes[path] = digest(item)

    scan(root)
    issues.extend("Missing: " + name for name in sorted(required))
    check(not issues, "; ".join(issues))
    return hashes


def verify(root, spec, rebuild=False):
    files = inventory(root, spec)
    index = root / INDEX
    if rebuild:
        index.parent.mkdir(mode=0o700, exist_ok=True)
        replace(index, {"schema_version": 4, "files": files})
    else:
        data = read_json(index)
        old = data.get("files")
        check(data.get("schema_version") == 4 and isinstance(old, dict), f"Invalid index: {INDEX}")
        changed = sorted(k for k in old.keys() | files.keys() if old.get(k) != files.get(k))
        check(not changed, "Index mismatch: " + ", ".join(changed))
    return len(files)


def create(root, spec):
    ids = {key: uuid.uuid4().hex for key in IDS}
    files = templates(spec, ids)
    created = []
    try:
        for path in spec["paths"]:
            if path.endswith("/") and path.count("/") == 1:
                (root / path).mkdir(mode=0o700)
                created.append(root / path)
        for name, data in files.items():
            path = root / name
            if not path.parent.exists():
                path.parent.mkdir(mode=0o700)
                created.append(path.parent)
            with path.open("xb") as out:
                created.append(path)
                out.write(data)
        index = root / INDEX
        index.parent.mkdir(mode=0o700)
        created.append(index.parent)
        verify(root, spec, rebuild=True)
        created.append(index)
        return [p.relative_to(root).as_posix() for p in created]
    except Exception:
        for path in reversed(created):
            if path.is_dir():
                path.rmdir()
            else:
                path.unlink()
        raise


@contextmanager
def writer(root):
    lock = root / ".hello-lock"
    try:
        lock.mkdir(mode=0o700)
    except FileExistsError as exc:
        raise ValueError("Profile space is busy; retry later.") from exc
    try:
        yield
    finally:
        lock.rmdir()


def execute(command, root, cfg, confirmed):
    created = []
    if command not in READ:
        check(confirmed, "Requires --confirmed after user authorization.")
    if cfg and command != "bind":
        check(Path(cfg["profile_root"]) == root, "Path differs from binding; verify with bind.")
    if command == "init" and not cfg:
        root.mkdir(mode=0o700, parents=True, exist_ok=True)
        with writer(root):
            if any(p.name != ".hello-lock" for p in root.iterdir()):
                raise ValueError("Nonempty directory; use bind for an existing schema 4 package.")
            created = create(root, schema())
    info = metadata(root, cfg)
    if command in ("status", "resolve-root"):
        return info
    if command == "rebuild-index":
        check(cfg, "Bind the package before rebuilding its index.")
        with writer(root):
            metadata(root, cfg)
            info["file_count"] = verify(root, schema(), rebuild=True)
    else:
        check(not (root / ".hello-lock").exists(), "Profile space is busy.")
        info["file_count"] = verify(root, schema())
    if command in ("init", "bind"):
        new = dict(config_version=1, profile_root=str(root), **identity(info, MANIFEST))
        if cfg != new:
            replace(CONFIG, new)
        info["created"] = created
    return info


def run(command, explicit, confirmed):
    cfg = binding()
    check(explicit is not None or command in READ, "Mutating commands require an explicit --root.")
    raw = explicit if explicit is not None else (cfg or {}).get("profile_root", "")
    check(raw.strip(), "No profile bound; specify --root.")
    path = Path(raw).expanduser().absolute()
    safe(path)
    root = path.resolve()
    check(root != INSTALL and INSTALL not in root.parents and root not in INSTALL.parents,
          "Profile and installation must be separate.")
    if command in ("init", "bind"):
        try:
            check(confirmed, "Requires --confirmed after user authorization.")
            CONFIG.parent.mkdir(mode=0o700, exist_ok=True)
            lock = CONFIG.parent / "binding.lock"
            lock.mkdir(mode=0o700)
        except OSError as exc:
            raise ValueError(f"Cannot write binding in {CONFIG.parent} (busy or read-only)") from exc
        try:
            result = execute(command, root, binding(), confirmed)
        finally:
            lock.rmdir()
    else:
        result = execute(command, root, cfg, confirmed)
    return dict(ok=True, command=command, root=str(root), **result)
