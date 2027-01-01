"""Privately review manual Markdown/CSV edits. Never adopts a fact or a grant."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import difflib
from hashlib import sha256
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

import layout4 as store
from migrate_reader import (APP, INDEX, Invalid, LOG, MANIFEST, MARK, REVIEW, SPEC, STATE, SYS,
                            bound_path, fingerprint, json_bytes, plain, require, snapshot, write)

PENDING = "_档案管理/系统/版本与恢复/事务/pending"
HISTORY = SYS + "手工核对.json"
PAGES = list(SPEC["topics"].values()) + [p for p in SPEC["paths"] if p.endswith(".csv")]
RESERVED = re.compile(r'(^/|//|[\\:*?"<>|\x00-\x1f]|(^|/)\.{1,2}(/|$)|[. ](/|$)|'
                      r'(^|/)(con|prn|aux|nul|com[0-9]|lpt[0-9])(\.|/|$))', re.I)


def allowed(name):
    if not name or RESERVED.search(name):
        return False
    for template in PAGES:
        pattern = re.escape(template).replace("<年>", r"([0-9]{4}|年份待核实)").replace(
            "<建立年>", r"([0-9]{4}|年份待核实)").replace("<年月>", r"[0-9]{4}-(0[1-9]|1[0-2])")
        if re.fullmatch(re.sub(r"<[^>]+>", "[^/<>]+", pattern), name):
            return True
    return False


def sha(data):
    return sha256(data).hexdigest()


def verified_head(content, original_hash, previous):
    """Identify an intact generated section by comparing to a known-good file."""
    if previous is not None:
        require(sha(previous) == original_hash, "wrong previous copy")
        return previous
    digest = sha256()
    pos = 0
    for line in content.splitlines(keepends=True):
        digest.update(line)
        pos += len(line)
        if digest.hexdigest() == original_hash:
            return content[:pos]
    return None


def normalize(raw, original_hash, previous, managed):
    clean = raw.decode("utf-8-sig").replace("\r\n", "\n").encode()
    require(clean.strip() and b"\r" not in clean and b"\0" not in clean, "invalid UTF-8 page")
    old = verified_head(clean, original_hash, previous) if original_hash else None
    marker = MARK.encode()
    if not managed and b"<!-- hello:" not in clean:
        require(old is None or b"<!-- hello:" not in old, "missing managed section")
        return clean, old
    require(old is not None and old.count(marker) == 1 and clean.count(marker) == 1,
            "compare against a verified previous copy")
    prefix, tail = clean.split(marker)
    before = old.split(marker)[1]
    require(b"<!-- hello:" not in prefix and tail.startswith(before), "use the correction workflow")
    extra = tail[len(before):].strip()
    require(b"<!-- hello:" not in extra, "invalid manual section")
    if extra:
        prefix = prefix.rstrip() + "\n\n## 手写补记（待核对）\n\n".encode() + extra + b"\n\n"
    return prefix + marker + before, old


def collect(root, names, previous, diff):
    cfg = store.binding()
    require(cfg and Path(cfg["profile_root"]) == root, "not bound to this profile")
    require(not os.path.lexists(plain(root / PENDING)), "recover first")
    inventory = snapshot(root)
    index = store.read_json(plain(root / INDEX))
    require(index.get("schema_version") == 5 and type(index.get("files")) is dict, "invalid index")
    trusted = index["files"]
    changed = {p for p in set(trusted) | set(inventory) if inventory.get(p) != trusted.get(p)}
    require(changed == set(names) and len(names) == len(changed) and changed <= inventory.keys(),
            "select exactly the changed pages, no deletions")
    require(all(allowed(n) for n in names) and len({n.casefold() for n in inventory}) == len(inventory),
            "unsupported or ambiguous page")
    ids = store.identity(cfg, store.CONFIG)
    manifest = store.read_json(root / MANIFEST)
    state = store.read_json(root / STATE)
    require(manifest == dict(ids, schema_version=5) and all(state.get(k) == v for k, v in manifest.items()),
            "different profile")
    rows = store.read_json(root / REVIEW)
    protected = {item.get("path") for item in rows.values() if item.get("confirmed")}
    pages, changes = {}, {}
    for name in sorted(names):
        current = plain(root / name).read_bytes()
        require(sha(current) == inventory[name], "changed during preview")
        prior = None
        if previous and name in trusted:
            p = plain(previous / name) if previous.is_dir() else previous
            prior = p.read_bytes()
        data, base = normalize(current, trusted.get(name), prior, name in protected)
        pages[name] = data
        changes[name] = {"previous": trusted.get(name, "-"), "seen": sha(current), "saved": sha(data)}
        if diff:
            before = base.decode("utf-8-sig") if base else ""
            lines = difflib.unified_diff(before.splitlines(), data.decode().splitlines(),
                                         "verified" if base else "no baseline", name, lineterm="")
            print("\n".join(lines), file=sys.stderr)
    token = fingerprint({"index": store.digest(root / INDEX), "selection": changes, "identity": ids})
    return token, inventory, state, pages, changes


def prepare(root, token, inventory, state, pages, changes):
    stamp = datetime.now(timezone.utc).isoformat(timespec="seconds")
    state["profile_version"] += 1
    version = state["profile_version"]
    log = store.read_json(root / HISTORY) if HISTORY in inventory else {}
    for n, (path, details) in enumerate(changes.items(), 1):
        key = f"v{version}-{n}"
        require(key not in log, "version mismatch")
        log[key] = dict(time=stamp, path=path, **details)
    pages[HISTORY] = json_bytes(log)
    pages[LOG] = (root / LOG).read_bytes() + (
        f"\n- {stamp} · v{version} · 本人核对手工内容 {len(changes)} 页，未授权为上下文。\n").encode()
    pages[STATE] = json_bytes(state)
    pending = plain(root / PENDING)
    pending.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=plain(root / ".hello-lock"), prefix="review-") as tmp:
        folder = plain(Path(tmp) / "stage")
        folder.mkdir(mode=0o700)
        plan = [state["package_id"] + " " + state["subject_id"]]
        for i, (name, data) in enumerate(pages.items(), 1):
            write(folder, str(i), data)
            plan.append(inventory.get(name, "-") + "\t" + sha(data) + "\t" + name)
        write(folder, "plan", ("\n".join(plan) + "\n").encode())
        actual = snapshot(root)
        require({k: v for k, v in actual.items() if not k.startswith(".hello-lock/")} == inventory and
                token == fingerprint({"index": store.digest(root / INDEX), "selection": changes,
                                      "identity": store.identity(store.binding(), store.CONFIG)}),
                "changed since preview")
        require(not os.path.lexists(plain(pending)), "recover first")
        folder.rename(pending)


def finish(root, state):
    if os.name == "nt":
        runner = [str(Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"),
                  "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(APP / "scripts/profile_store.ps1")]
    else:
        runner = ["/bin/sh", str(APP / "scripts/profile_store.sh")]
    with tempfile.TemporaryDirectory(prefix="hello-review-") as tmp:
        request = Path(tmp) / "request.json"
        for op in ("recover", "refresh"):
            request.write_bytes(json_bytes(dict(op=op, version=state["profile_version"],
                                                 progress=state["progress_version"])))
            out = subprocess.run(runner + ["journal", "--root", str(root), "--input", str(request),
                                           "--confirmed"], capture_output=True)
            require(out.returncode == 0 and json.loads(out.stdout)["ok"],
                    "manual transaction staged, run recover" if op == "recover" else
                    "manual edit saved, review version before refresh")
    return json.loads(out.stdout)["profile_version"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("--file", action="append", required=True, help="One relative path per changed page")
    parser.add_argument("--before", help="Verified previous page or tree, required for edits above a managed section")
    parser.add_argument("--show-diff", action="store_true", help="Show private differences on local stderr")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--expected")
    parser.add_argument("--confirmed", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    try:
        root = bound_path(args.root)
        prior = bound_path(args.before) if args.before else None
        require(root.is_dir() and not os.path.lexists(root / ".hello-lock"), "busy or missing profile")
        token, snapshot0, state, pages, changes = collect(root, args.file, prior, args.show_diff)
        result = dict(ok=True, reviewed=len(changes), fingerprint=token, applied=False,
                      normalized=sum(v["seen"] != v["saved"] for v in changes.values()))
        if args.apply:
            require(args.confirmed and token == args.expected, "confirm the current preview")
            with store.writer(root):
                prepare(root, token, snapshot0, state, pages, changes)
            result.update(applied=True, profile_version=finish(root, state))
        print(json.dumps(result))
        return 0
    except (ValueError, KeyError, TypeError, OSError, RuntimeError, subprocess.SubprocessError) as exc:
        print(json.dumps(dict(ok=False, error=str(exc) if isinstance(exc, Invalid) else type(exc).__name__)))
        return 2


if __name__ == "__main__":
    sys.exit(main())
