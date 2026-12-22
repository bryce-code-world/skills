"""Check the distributable schema against the design's annotated trees."""
import json
import re
import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parents[1]
DESIGN = SKILL.parents[1] / "00-SKILL研究/自我认知skill/个人资料目录结构设计.md"


def design_paths():
    paths = {}
    for tree in re.findall(r"```text\n(.*?)\n```", DESIGN.read_text(encoding="utf8"), re.S):
        parents = []
        for line in tree.splitlines():
            name, duty = line.split("# ", 1)
            indent = re.match(r"(?:[| ]   )*(?:[|`]-- )?", name).end()
            level = indent // 4
            name = name[indent:].strip()
            parents[level:] = [name]
            path = "".join(parents)
            if path.startswith("personal/"):
                path = path[len("personal/"):]
            if path:
                if path in paths and paths[path] != duty:
                    raise ValueError(path)
                paths[path] = duty
    return paths


class SchemaTest(unittest.TestCase):
    def test_cognitive_patterns(self):
        paths = json.loads((SKILL / "assets/directory-schema.json").read_bytes())["paths"]
        prefix = "02-心理世界/06-认知与思维模式/"
        self.assertEqual({p[len(prefix):] for p in paths if p.startswith(prefix)}, {
            "", "01-思考方式/", "02-学习方式/", "03-信息判断/", "04-决策模式/",
            "05-风险偏好/", "06-AI协作偏好/",
        })
        self.assertFalse(any(p.startswith("02-心理世界/06-思维与决策/") for p in paths))
        self.assertIn("03-精神世界/03-价值观/03-价值冲突与取舍/", paths)

    def test_structure(self):
        schema = json.loads((SKILL / "assets/directory-schema.json").read_bytes())
        paths = schema["paths"]
        self.assertEqual(len([p for p in paths if re.fullmatch(r"0[1-9]-.+?/", p) and p.count("/") == 1]), 9)
        if DESIGN.is_file():
            self.assertEqual(design_paths(), paths)
        for path, duty in paths.items():
            self.assertTrue(duty.strip(), path)
            self.assertFalse(".." in path or path.startswith("/"), path)
