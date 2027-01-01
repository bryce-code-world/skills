"""Optional offline schema 4 -> 5 copy. No in-place edits, rebinding or cleanup of source."""
from __future__ import annotations

import argparse
from collections import Counter, defaultdict
from copy import deepcopy
from hashlib import sha256
import json
import os
from pathlib import Path, PurePosixPath
import posixpath
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.parse import unquote

import layout4 as old

APP = Path(__file__).resolve().parents[1]
SPEC = old.read_json(APP / "assets/profile-layout.json")
V4 = "09-档案管理/"
SYS = "_档案管理/系统/资料包/"
MANIFEST = SYS + "manifest.json"
STATE = SYS + "state.json"
REVIEW = SYS + "候选处置索引.json"
MAP = SYS + "迁移记录.json"
INDEX = "_档案管理/系统/索引/files.json"
HISTORY = "_档案管理/系统/版本与恢复/迁移/第4版/"
MATRIX = "_档案管理/信息版图.md"
ORIGINAL = "10-原件与访谈/原件/"
SESSIONS = "10-原件与访谈/访谈/"
CATALOG = "10-原件与访谈/资料索引.md"
PROBE = "09-判断与验证/待探索的问题.md"
LINE = "07-经历与变化/人生时间线.md"
DELTA = "07-经历与变化/变化记录.md"
LOG = "_档案管理/变更记录.md"
V4_REVIEW = V4 + "02-审核与核实/候选处置索引.json"
V4_MATRIX = V4 + "01-访谈与回访/主题覆盖矩阵.md"
MAPPED = {
    old.MANIFEST: MANIFEST, old.STATE: STATE, old.INDEX: INDEX,
    V4_REVIEW: REVIEW, V4_MATRIX: MATRIX,
    "README.md": HISTORY + "使用说明.md",
    "个人全景档案.md": "07-经历与变化/回顾/迁移前的个人全景.md",
    "人生时间线.md": LINE,
    "个人信息版图.md": HISTORY + "原信息版图.md",
    "04-人生经历/个人变化日志.md": DELTA,
    V4 + "03-来源与权限/档案更新日志.md": LOG,
    V4 + "03-来源与权限/资料索引.md": CATALOG,
    V4 + "03-来源与权限/授权与隐私设置.md": "_档案管理/授权与撤回.md",
    V4 + "02-审核与核实/待确认信息.md": "_档案管理/待确认.md",
    V4 + "02-审核与核实/未知与冲突.md": "_档案管理/未知与冲突.md",
    V4 + "01-访谈与回访/访谈进度.md": "_档案管理/访谈与回访.md",
    V4 + "01-访谈与回访/回访计划.md": "_档案管理/访谈与回访.md",
}
MARK = "<!-- hello:journal -->"
LINK = re.compile(r"\]\(([^)\n]+)\)")
YEAR = re.compile(r"^\d{4}$")
KEY = re.compile(r"^(C|S)-[a-zA-Z0-9_-]+$")


class Invalid(ValueError):
    """Fixed diagnostics only. Never echo a path, identifier or private text."""


def require(condition, code):
    if not condition:
        raise Invalid(code)


def plain(path):
    for p in reversed([path, *path.parents]):
        old.safe(p)
    return path


def bound_path(value):
    require(value.strip() and ".." not in Path(value).parts, "unsafe path")
    path = plain(Path(value).absolute())
    require(path.parent != path and path != APP and APP not in path.parents and
            path not in APP.parents, "installation overlap")
    return path


def inventory(root):
    require(root.is_dir() and not os.path.lexists(root / ".hello-lock") and
            not os.path.lexists(root / old.ADMIN / "事务/pending"), "missing or busy source")
    old.metadata(root, None)
    files = old.inventory(root, old.schema(), migration=True)
    index = old.read_json(root / old.INDEX)
    require(index.get("schema_version") == 4 and files == index.get("files"), "source index mismatch")
    files[old.INDEX] = old.digest(root / old.INDEX)
    return files


def json_bytes(data):
    return (json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n").encode()


def fingerprint(files):
    return sha256(old.encode(files)).hexdigest()


def slug(text):
    return re.sub(r"[^\w -]", "", text.strip().lower()).replace(" ", "-")


def title(text):
    cleaned = re.sub(r'[\x00-\x1f/\\:*?"<>|#\[\]()%]', "·", text).strip(" .")
    require(bool(cleaned), "empty name")
    return cleaned[:60].strip(" .")


def short_label(name):
    return re.sub(r"（[^）]{1,8}）$", "", name).strip() or name


def url(src, dest, anchor=""):
    path = posixpath.relpath(dest, posixpath.dirname(src) or ".")
    for char in "% #()[]":
        path = path.replace(char, "%%%02X" % ord(char))
    return path + ("#" + anchor if anchor else "")


def local(src, link):
    if re.match(r"^(?:[a-zA-Z][\w+.-]*:|/|#)", link):
        return None
    path, _, anchor = link.strip("<>").partition("#")
    if not path:
        return None
    return posixpath.normpath(posixpath.join(posixpath.dirname(src), unquote(path))), unquote(anchor)


def route(entry):
    topic = entry["topic"]
    if entry["entity"].startswith(("E-", "D-")):
        year = topic.split("/")[-1]
        date = entry["occurred"]
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", date):
            date = year if YEAR.match(year) else "日期待核实"
        return f"07-经历与变化/事件/{year}/{date}-{title(entry['title'])}.md"
    if topic in SPEC["legacy_claims"]:
        path = SPEC["topics"][SPEC["legacy_claims"][topic]]
        return re.sub(r"<[^>]+>", lambda _: title(entry["title"]), path)
    return topic_file(topic, title(entry["title"]))


def topic_file(topic, label):
    key = SPEC["legacy"][topic].split("+")[0]
    if key in ("rule", "probe"):
        return PROBE
    if key == "original":
        key = "care"
    if key == "event":
        return "07-经历与变化/事件/年份待核实/日期待核实-" + label + ".md"
    return re.sub(r"<[^>]+>", lambda _: label, SPEC["topics"][key])


def data_matrix(path):
    rows = {}
    for line in path.read_text("utf-8-sig").splitlines():
        cells = line.split(" | ")
        if len(cells) == 7 and re.fullmatch(r"\| (?:[a-z][a-z.-]*|\d\d\.\d\d)", cells[0]):
            rows[cells[0]] = cells
    require(len(rows) in (0, 48), "unexpected old matrix")
    if not rows:
        require(path.read_text("utf-8-sig").strip() == "# 主题覆盖矩阵\n\n主题编号、覆盖状态和最低证据", "custom matrix")
    template = (APP / "assets/reader" / MATRIX).read_text("utf8").splitlines()
    for i, line in enumerate(template):
        cells = line.split(" | ")
        if cells[0] in rows:
            before = rows.pop(cells[0])
            for k in (3, 5, 6):
                cells[k] = before[k]
            template[i] = " | ".join(cells)
    require(not rows, "unknown matrix keys")
    return "\n".join(template) + "\n"


class Transfer:
    def __init__(self, root, related=()):
        self.root = root
        self.related = {}
        self.hints = defaultdict(set)
        for filename in related:
            hint = bound_path(filename)
            require(hint.is_file() and root.parent in hint.parents and root not in hint.parents and
                    not re.search(r'[\x00-\x1f<>:"\\|?*]', hint.relative_to(root.parent).as_posix()),
                    "invalid optional local reference")
            name = hint.name.casefold()
            require(name not in self.related, "ambiguous local reference")
            self.related[name] = "../" + hint.relative_to(root.parent).as_posix()
        self.hashes = inventory(root)
        self.before = old.read_json(root / V4_REVIEW)
        self.rows = deepcopy(self.before)
        self.manifest = old.read_json(root / old.MANIFEST)
        self.state = old.read_json(root / old.STATE)
        self.files = {}
        self.anchors = {}
        self.groups = defaultdict(list)
        self.sessions = {}
        self.footers = {}
        self.binary = set()
        self.redirects = defaultdict(list)
        self.report = Counter()
        self.report.update(source_files=len(self.hashes), source_records=len(self.rows))
        self.live = {}
        self.articles = defaultdict(list)
        self.reserved = set()
        self.auto = set()
        self._records()
        self._paths()
        self._route_rows()
        self._verify_managed()
        self._anchors()

    def _records(self):
        require(len({k.casefold() for k in self.rows}) == len(self.rows), "conflicting identifiers")
        for key, item in self.rows.items():
            require(KEY.fullmatch(key) and item.get("id") == key and item.get("status"), "invalid review record")
            if key.startswith("C-"):
                require(item.get("source") in self.rows, "orphan candidate")
                if item.get("entity") and item.get("topic"):
                    if item["status"] in ("accepted", "historical", "superseded", "withdrawn"):
                        if item["path"] in self.hashes:
                            self.live[item["path"]] = route(item)
            elif item.get("original"):
                require(item["path"] in self.hashes and item["hash"] == self.hashes[item["path"]], "source evidence mismatch")
            if item.get("status") == "pending":
                self.report["pending"] += 1

    def _paths(self):
        siblings = Counter(posixpath.dirname(f) for f in self.hashes)
        # An individual original stays a regular file. Retain a folder for related attachments.
        names = Counter()
        for path in self.hashes:
            a = path.split("/")
            if a[0].startswith("05-"):
                names[(a[1][3:], a[-3], a[-1].casefold())] += 1
        for path in sorted(self.hashes):
            p = PurePosixPath(path)
            a = p.parts
            kind = a[0][:2]
            if path in MAPPED:
                dest = MAPPED[path]
            elif path in self.live:
                dest = self.live[path]
                self.auto.add(path)
            elif kind in ("01", "02", "03"):
                dest = topic_file(str(p.parent), title(a[2][3:]))
            elif kind == "04":
                label = title(short_label(p.stem))
                if a[1].startswith("01-"):
                    dest = "07-经历与变化/人生阶段/" + title(re.sub(r"^\d+-", "", a[2])) + ".md"
                elif a[1].startswith("04-"):
                    dest = f"07-经历与变化/回顾/{label}.md"
                else:
                    day = a[-2] if YEAR.match(a[-2]) else "日期待核实"
                    dest = f"07-经历与变化/事件/{a[-2]}/{day}-{label}.md"
            elif kind == "05":
                category, year = a[1][3:], a[-3]
                group = a[-2] + "/" if siblings[str(p.parent)] > 1 or names[(category, year, p.name.casefold())] > 1 else ""
                dest = f"{ORIGINAL}{category}/{year}/{group}{p.name}"
                self.binary.add(path)
            elif kind == "06":
                session = a[-2]
                if session not in self.sessions:
                    name = re.sub(r"[-_][0-9a-f]{8}-[0-9a-f-]{27,}$", "", session[11:], flags=re.I)
                    if not name or name.isdigit():
                        name = "访谈"
                    base = f"{SESSIONS}{a[1]}/{session[:10]}-{title(name)}"
                    dest = base + ".md"
                    i = 1
                    while dest.casefold() in self.reserved:
                        i += 1
                        dest = f"{base}-{i}.md"
                    self.sessions[session] = dest
                dest = self.sessions[session]
            elif kind == "07":
                if a[1][:2] in ("07", "08"):
                    dest = "07-经历与变化/回顾/" + title(short_label(p.stem)) + ".md"
                else:
                    dest = PROBE
            elif kind == "08":
                dest = f"11-应用成果/{a[-3]}/{a[-2]}/{p.name}"
                if p.suffix.lower() != ".md":
                    self.binary.add(path)
            elif kind == "09" and path.startswith(old.ADMIN):
                require(a[3] in ("历史版本", "备份", "回收站") and len(a) == 6, "unsupported management file")
                dest = "_档案管理/系统/版本与恢复/" + "/".join(a[3:])
                self.binary.add(path)
            else:
                raise Invalid("unmapped source")
            require(dest in self.groups or dest.casefold() not in self.reserved, "case collision")
            require(not (dest in self.groups and (path in self.binary or kind == "08")), "file collision")
            self.reserved.add(dest.casefold())
            self.files[path] = dest
            self.groups[dest].append(path)
        self.report.update(mapped_files=len(self.files), originals=sum(f.startswith(ORIGINAL) for f in self.files.values()),
                           sessions=len(self.sessions))

    def _route_rows(self):
        for key, entry in self.rows.items():
            old_path = entry["path"]
            if key.startswith("S-") and not entry.get("medium") and not entry.get("original"):
                require(old_path in self.files and old_path.startswith("06-访谈记录/"), "invalid interview path")
                entry.update(path=self.files[old_path], session=old_path.split("/")[-2],
                             turn=PurePosixPath(old_path).stem, subject="访谈")
                self.auto.add(old_path)
                self.articles[entry["path"]].append(key)
            elif entry.get("entity") and entry.get("topic"):
                entry["path"] = route(entry)
                if entry["status"] in ("accepted", "historical"):
                    require(old_path in self.live and entry.get("text"), "incomplete formal record")
                    self.articles[entry["path"]].append(key)
            elif old_path in self.files and not entry.get("medium"):
                entry["path"] = self.files[old_path]

    def _verify_managed(self):
        # A stale, hand-extended or nonstandard source is not disposable just
        # because a structured record also references it.
        for path in self.auto:
            actual = (self.root / path).read_text("utf-8-sig").rstrip("\n")
            versions = [r for r in self.before.values() if r.get("path") == path]
            known = set()
            for item in versions:
                key = item["id"]
                if key.startswith("S-"):
                    known.add(f"# {key}\n\n{item['text']}")
                elif item.get("confirmed"):
                    src = self.before[item["source"]]
                    known.add(f"# {item['entity']} {item['title']}\n\n{item['text']}\n\n"
                              f"{item['topic']} · {item['occurred']} · {item['source']} · {key}\n"
                              f"讲述 {src['at']} · 确认 {item['confirmed']} · {item['sensitivity']} · {item['scope']}")
                    if item["status"] in ("withdrawn", "superseded") and re.fullmatch(
                            r"# " + re.escape(item["entity"]) + r" (?:年份已更正|已撤回) · [0-9TZ:.+-]+", actual):
                        known.add(actual)
            require(actual in known, "unreviewed edits in a managed article")

    def _anchors(self):
        for dest, group in self.groups.items():
            seen = set()
            for path in group:
                if not dest.endswith(".md") or path in self.binary or path in self.auto or path == V4_MATRIX:
                    continue
                parts = path.split("/")
                if parts[0][:2] in ("01", "02", "03"):
                    name = parts[2][3:]
                else:
                    name = short_label(PurePosixPath(path).stem)
                label = name
                n = 1
                while slug(label) in seen:
                    n += 1
                    label = name + " " + str(n)
                seen.add(slug(label))
                self.footers[path] = label
                if len(group) > 1:
                    self.anchors[path] = slug(label)

    def _rewrite(self, src, text, immutable=False):
        dest = self.files[src]

        def replace(match):
            link = match.group(1)
            parsed = local(src, link)
            if not parsed:
                return match[0]
            path, frag = parsed
            if path.startswith("../"):
                # Keep references outside the package relative to its final location.
                return "](" + url(dest, path, frag) + ")"
            if path not in self.files:
                if immutable:
                    self.report["original_unresolved"] += 1
                    hint = self.related.get(posixpath.basename(path).casefold())
                    if hint:
                        self.hints[dest].add(hint)
                        self.report["possible_matches"] += 1
                    return match[0]
                raise Invalid("missing internal reference")
            target = self.files[path]
            if re.fullmatch(r"L\d+(?:-L\d+)?", frag):
                require(path in self.binary, "line reference needs an immutable source")
            if immutable:
                self.redirects[dest].append((target, frag))
                return match[0]
            if frag:
                self.report["anchors"] += 1
            self.report["rewritten"] += 1
            if path == "README.md":
                target = "首页.md"
            if path == "个人信息版图.md":
                target = MATRIX
            return "](" + url(dest, target, frag or self.anchors.get(path, "")) + ")"

        return LINK.sub(replace, text)

    def _original_links(self):
        for path in sorted(self.binary):
            if path.startswith("05-") and path.lower().endswith(".md"):
                self._rewrite(path, (self.root / path).read_text("utf-8-sig", errors="replace"), True)
        self.report["original_links"] = sum(map(len, self.redirects.values()))

    def _catalog(self):
        sections = []
        for prefix, header in ((SESSIONS, "访谈"), (ORIGINAL, "原件")):
            group = None
            for name in sorted(p for p in self.groups if p.startswith(prefix)):
                key = posixpath.dirname(name[len(prefix):]).split("/")[:2]
                if key != group:
                    sections.append("\n### " + header + " · " + " · ".join(key) + "\n")
                    group = key
                label = posixpath.basename(name).replace("[", "【").replace("]", "】")
                links = [f"[{label}]({url(CATALOG, name)})"]
                for j, (target, anchor) in enumerate(dict.fromkeys(self.redirects[name]), 1):
                    links.append(f"[关联 {j}]({url(CATALOG, target, anchor)})")
                for j, hint in enumerate(sorted(self.hints[name]), 1):
                    links.append(f"[同名文件 {j}（待核）]({url(CATALOG, hint)})")
                sections.append("- " + "　".join(links))
        if self.report["original_unresolved"]:
            sections.append("\n旧原件中有 %d 处无法定位的引用，原文未改动。" % self.report["original_unresolved"])
        return "\n".join(sections)

    def _preserved(self, path):
        text = (self.root / path).read_text("utf-8-sig").strip()
        if path.startswith(V4) or path in ("人生时间线.md", "个人全景档案.md"):
            # Only drop the clearly delimited cache rebuilt from the verified records.
            text = text.split("\n" + MARK, 1)[0].rstrip()
        if self.files[path] == LOG:
            text = "\n".join(line.rstrip() for line in text.splitlines())
        if path == "04-人生经历/个人变化日志.md" and "<!-- hello:history -->" in text:
            text = text.replace("<!-- hello:history -->", "## 迁入时的历史与旁注")
        if path == "个人信息版图.md":
            text = text.replace(MARK, "## 迁移时的覆盖情况")
        require(MARK not in text, "manual text overlaps managed section")
        text = self._rewrite(path, text)
        dest = self.files[path]
        if path.startswith("08-"):
            return text
        if len(self.groups[dest]) > 1 or path.startswith(("01-", "02-", "03-", "06-", "07-")):
            # Retain original titles and all lower headings (including turn anchors).
            heading = self.footers[path]
            if text.startswith("# "):
                first, _, body = text.partition("\n")
                if first[2:].strip() == heading:
                    text = body.lstrip()
            # The imported article is the section. Its prior H1 is provenance,
            # not a new subsection before the reader gets to the actual content.
            if text.startswith("# "):
                first, _, body = text.partition("\n")
                text = body.lstrip() + "\n\n原题 · " + first[2:]
            text = re.sub(r"(?m)^(#{2,5}) ", r"#\1 ", text)
            return f"## {heading}\n\n{text}".rstrip()
        return text

    def _render(self, dest, group):
        lines = []
        topic = dest.startswith(("01-", "02-", "03-", "04-", "05-", "06-", "07-", "08-", "09-", SESSIONS))
        if topic or dest.startswith("_档案管理/") or dest == CATALOG:
            lines = ["# " + PurePosixPath(dest).stem,
                     "[返回首页](" + url(dest, "首页.md") + ")"]
        if topic and any(p not in self.auto for p in group):
            lines.append("> 迁入的既有记录保留当时的说法、依据与不确定性。目录调整不改变核实状态。")
        if len(group) > 1 and all(p in self.anchors for p in group):
            lines.append("　".join(f"[{self.footers[p]}](#{self.anchors[p]})" for p in group))
        if dest == CATALOG:
            lines.extend(["## 从来源查找", "原件保留原始字节。原件内引用仍指向旧目录时，可从下方的关联链接跳转。", self._catalog()])
        if dest.startswith(SESSIONS):
            lines.append("原会话编号 " + group[0].split("/")[-2])
        for src in group:
            if src in self.auto:
                continue
            body = self._preserved(src)
            if not body:
                continue
            if lines and body.startswith("# "):
                first, _, rest = body.partition("\n")
                if first[2:].strip() == PurePosixPath(dest).stem:
                    body = rest.lstrip()
                else:
                    body = re.sub(r"(?m)^(#{1,5}) ", r"#\1 ", body)
            if body:
                lines.append(body)
        if self.articles[dest]:
            lines.append(MARK)
        for key in self.articles[dest]:
            row = self.rows[key]
            st = row["status"]
            if key.startswith("S-"):
                lines.append(f"## {row['turn']} · {row['session']}")
                if st == "withdrawn":
                    lines.append("已停止使用 · " + key)
                    continue
                label = f"本人记录 · {row['at']}"
            else:
                lines.append("## " + row["title"])
                label = "记录 " + row["at"] + " · 确认 " + row["confirmed"] + " · " + row["entity"]
            lines.append(f"<!-- hello:entry {key} -->\n" + row.pop("text"))
            if key.startswith("C-"):
                through = " 至 " + row["until"] + " 前" if "until" in row else ""
                lines.append(row["occurred"] + through + " · 依据 " + row["source"])
            lines.append(f"{label} · {row['scope']} · {row['sensitivity']} · {key}")
        if not lines:
            lines.append("# " + PurePosixPath(dest).stem)
        return ("\n\n".join(v for v in lines if v).rstrip() + "\n").encode()

    def plan(self):
        self._original_links()
        material = {}
        for dest, group in self.groups.items():
            if dest in (MANIFEST, STATE, REVIEW, INDEX, MATRIX) or group[0] in self.binary:
                continue
            material[dest] = self._render(dest, group)
        for dest in SPEC["required"]:
            if dest.endswith(".md") and dest not in material:
                material[dest] = (APP / "assets/reader" / dest).read_bytes()
        guide = "_档案管理/使用说明.md"
        material[guide] += ("\n## 迁移前的资料\n\n"
                            "[原使用说明](系统/版本与恢复/迁移/第4版/使用说明.md)　"
                            "[原信息版图](系统/版本与恢复/迁移/第4版/原信息版图.md)\n\n"
                            "旧导航保留供核对，当前状态以本目录的记录为准。手工整理的历史内容不会自动成为可供 AI 使用的已确认条目。\n").encode()
        material[MATRIX] = data_matrix(self.root / V4_MATRIX).encode()
        material[STATE] = json_bytes(dict(self.state, schema_version=5))
        material[MANIFEST] = json_bytes(dict(self.manifest, schema_version=5))
        material[REVIEW] = json_bytes(self.rows)
        material[MAP] = json_bytes({"schema_version": 5, "previous_version": self.state["profile_version"],
                                    "hashes": self.hashes, "paths": self.files, "anchors": self.anchors})
        self.material = material
        require(set(self.files) == set(self.hashes), "incomplete mapping")
        self.report["fingerprint"] = fingerprint({"source": self.hashes, "hints": self.related}
                                                 if self.related else self.hashes)
        return dict(self.report)

    def publish(self, dest):
        dest.mkdir(mode=0o700)
        for name, data in self.material.items():
            write(dest, name, data)
        for name in self.binary:
            target = safe_output(dest, self.files[name])
            with (self.root / name).open("rb") as src, target.open("xb") as out:
                shutil.copyfileobj(src, out)
            require(old.digest(target) == self.hashes[name], "original mismatch")
        hashes = snapshot(dest)
        write(dest, INDEX, json_bytes({"schema_version": 5, "files": hashes}))
        refresh(dest, self.state)
        self.verify(dest)

    def verify(self, dest):
        require(self.hashes == inventory(self.root), "source changed")
        files = snapshot(dest)
        require(old.read_json(dest / INDEX) == {"schema_version": 5, "files": files}, "target index mismatch")
        require(all(n in files or n in (INDEX, "随手记.md") for n in self.files.values()), "missing target")
        require(old.read_json(dest / MANIFEST) == dict(self.manifest, schema_version=5), "identity mismatch")
        state = old.read_json(dest / STATE)
        for k, v in self.state.items():
            if k != "schema_version":
                require(state[k] == (v + 1 if k == "profile_version" else v), "state mismatch")
        migrated = old.read_json(dest / REVIEW)
        require(self.rows.keys() == migrated.keys(), "record count mismatch")
        for key, entry in self.rows.items():
            other = migrated[key]
            for field, val in entry.items():
                require(val == other.get(field, ""), "record changed")
            if "text" in self.before[key] and "text" not in other:
                body = (dest / entry["path"]).read_text("utf8")
                require(f"<!-- hello:entry {key} -->\n" + self.before[key]["text"] + "\n" in body, "lost body")
        for src in self.binary:
            require(self.hashes[src] == files[self.files[src]], "attachment mismatch")
        self.report.update(target_files=len(files) + 2)
        self.report.update(audit_links(dest, files))


def safe_output(folder, name):
    require(name and not re.search(r'(^/|//|[\\:\x00-\x1f]|(^|/)\.{1,2}(/|$)|[. ](/|$))', name), "unsafe destination")
    target = folder / name
    require(folder in target.resolve().parents, "outside destination")
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    return target


def write(folder, name, data):
    with safe_output(folder, name).open("xb") as stream:
        stream.write(data)


def snapshot(root):
    files = {}
    for p in root.rglob("*"):
        old.safe(p)
        rel = p.relative_to(root).as_posix()
        if p.is_file() and rel not in ("随手记.md", INDEX):
            require(p.stat().st_nlink == 1, "linked file")
            files[rel] = old.digest(p)
    return files


def audit_links(root, files):
    counts = Counter()
    heads = {}
    for rel in files:
        if rel.startswith(ORIGINAL) or not rel.endswith(".md"):
            continue
        for link in LINK.findall((root / rel).read_text("utf8")):
            parsed = local(rel, link)
            if not parsed:
                continue
            path, frag = parsed
            if path.startswith("../"):
                counts["external"] += 1
                continue
            require(path in files or path == "随手记.md", "broken internal link")
            counts["checked_links"] += 1
            if not frag:
                continue
            if path not in heads:
                lines = (root / path).read_text("utf-8-sig").splitlines()
                heads[path] = (len(lines), Counter(slug(re.sub(r"^#+ +", "", line)) for line in lines if line.startswith("#")))
            size, names = heads[path]
            line = re.fullmatch(r"L(\d+)(?:-L(\d+))?", frag)
            if line:
                require(0 < int(line[1]) <= int(line[2] or line[1]) <= size, "line outside original")
                counts["line_ranges"] += 1
            else:
                require(names[frag] == 1, "broken or ambiguous heading")
                counts["headings"] += 1
    return dict(counts)

def refresh(root, state):
    # Use the same native write path as subsequent edits, with a disposable binding.
    with tempfile.TemporaryDirectory(prefix="hello-copy-") as tmp:
        app = Path(tmp).resolve()
        for name in ("scripts", "assets"):
            shutil.copytree(APP / name, app / name, ignore=shutil.ignore_patterns("__pycache__"))
        request = app / "request.json"
        request.write_bytes(json_bytes(dict(op="refresh", version=state["profile_version"],
                                            progress=state["progress_version"])))
        if os.name == "nt":
            runner = [str(Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"),
                      "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", str(app / "scripts/profile_store.ps1")]
        else:
            runner = ["/bin/sh", str(app / "scripts/profile_store.sh")]
        for command in ("bind", "journal", "validate"):
            args = runner + [command, "--root", str(root)]
            if command != "validate":
                args.append("--confirmed")
            if command == "journal":
                args += ["--input", str(request)]
            result = subprocess.run(args, cwd=tmp, capture_output=True)
            require(result.returncode == 0 and json.loads(result.stdout)["ok"], "native " + command + " failed")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", required=True)
    parser.add_argument("--destination", required=True)
    parser.add_argument("--expected")
    parser.add_argument("--related", action="append", default=[],
                        help="Optional local file under the same parent. List as an unverified name match only.")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--confirmed", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    stage = "paths"
    try:
        root, dest = bound_path(args.root), bound_path(args.destination)
        require(root != dest and root not in dest.parents and dest not in root.parents, "overlapping paths")
        require(dest.parent.is_dir() and not os.path.lexists(dest), "use a new destination")
        stage = "inventory"
        transfer = Transfer(root, args.related)
        stage = "mapping"
        report = transfer.plan()
        if args.apply:
            require(args.confirmed and args.expected == report["fingerprint"], "confirmation or version missing")
            stage = "copy"
            scratch = Path(tempfile.gettempdir()).resolve()
            if scratch.stat().st_dev != dest.parent.stat().st_dev:
                scratch = dest.parent
            with tempfile.TemporaryDirectory(prefix=".hello-copy-", dir=scratch) as tmp:
                work = plain(Path(tmp).absolute())
                require(work.parent == scratch, "unsafe staging")
                prepared = work / "profile"
                transfer.publish(prepared)
                require(plain(prepared).parent == work and not os.path.lexists(plain(dest)), "target changed")
                prepared.rename(dest)
        print(json.dumps(dict(transfer.report, ok=True, copied=args.apply)))
        return 0
    except (ValueError, OSError, KeyError, TypeError, IndexError, RuntimeError, subprocess.SubprocessError) as exc:
        print(json.dumps(dict(ok=False, stage=stage, error=str(exc) if isinstance(exc, Invalid) else type(exc).__name__)))
        return 2


if __name__ == "__main__":
    sys.exit(main())
