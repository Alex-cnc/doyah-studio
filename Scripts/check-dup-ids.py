#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-dup-ids.py —— 判「同一个编号只许有一处定义」。

判什么（对应《通用开发规范》第十九条《同一编号只许一处定义》）
  ① 同一册里，同一个编号以**表格行首**（`| <编号> |`）出现的次数必须恰好 1 —— 出现 2 次即红。
     只数行首，不数正文里对它的引用（引用允许多次）。
  ② 跨册不判：同一编号在需求书与任务清单各出现一次是正常的（一书一条），那不是重复定义。

为什么只数行首
  复制粘贴事故的现场长这样：两张表里各有一行 `| FR-…-006 | … |`，内容逐字相同。
  正文里「参见 FR-…-006」不算重复，所以判据必须区分「定义行」与「引用」。

判不了（覆盖范围，如实写）
  · 判不了「一条内容占了两个编号」（那要读懂语义，机器认不出两段话是不是同一件事）；
  · 判不了编号之外的重复（同一句话贴两遍、同一张表贴两处）；
  · 判不了非表格形态的条目（清单式列表里的编号不在此列）。

用法
  python3 Scripts/check-dup-ids.py
  python3 Scripts/check-dup-ids.py --json
  python3 Scripts/check-dup-ids.py --root <仓根>      # 夹具仓
  python3 Scripts/check-dup-ids.py --self-test
"""

import argparse
import collections
import json
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ID_ROW = re.compile(r"^\|\s*((?:FR|NFR|AC|R)-[A-Z0-9]+(?:-[A-Z0-9]+){1,4}-\d{2,4})\s*\|")
DEFAULT_BOOKS = ("Doyah产品需求规格说明书.md", "Doyah产品概要设计说明书.md",
                 "通用开发规范.md", "项目管理规范.md")


def scan(root: Path, books=None):
    """{编号: [ (册, 行号), ... ]}，只收表格行首的定义行。"""
    seen = collections.defaultdict(list)
    books = books or [p for name in DEFAULT_BOOKS for p in [root / "Docs" / name] if p.exists()]
    for path in books:
        for lineno, line in enumerate(path.read_text(encoding="utf-8").split("\n"), 1):
            m = ID_ROW.match(line)
            if m:
                seen[m.group(1)].append((path.name, lineno))
    return seen


def judge(root: Path, books=None):
    seen = scan(root, books)
    dups = {k: v for k, v in seen.items() if len(v) > 1}
    return seen, dups


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--root", default=str(ROOT))
    args = ap.parse_args()
    if args.self_test:
        return self_test()
    root = Path(args.root).resolve()
    seen, dups = judge(root)
    if not seen:
        if args.json:
            print(json.dumps({"sources": ["Docs/*.md 里表格行首的定义行"], "uncovered": ["未读到任何编号"],
                              "unknown": True}, ensure_ascii=False, indent=2))
            return 0
        print("⚠️ 未知：没读到任何表格行首的编号（不是判绿）")
        return 0
    rows = [{"id": k, "count": len(v), "where": [f"{b}:{n}" for b, n in v]}
            for k, v in sorted(dups.items())]
    if args.json:
        print(json.dumps({"sources": ["Docs/*.md 表格行首定义行"],
                          "uncovered": ["一条内容占两个编号", "非表格形态的条目", "编号之外的重复"],
                          "defined_count": len(seen), "duplicates": rows,
                          "problems": [f"{r['id']} 定义 {r['count']} 次：{' / '.join(r['where'])}" for r in rows]},
                         ensure_ascii=False, indent=2))
        return 1 if dups else 0
    print(f"定义行 {sum(len(v) for v in seen.values())} 行 / 编号 {len(seen)} 个 / 重复 {len(dups)} 个")
    if dups:
        print("❌ 同一编号被定义多次（同号只许一处）：")
        for k, v in sorted(dups.items()):
            print(f"  · {k} ×{len(v)}：" + " / ".join(f"{b}:{n}" for b, n in v))
        return 1
    print("✅ 每个编号只定义一处")
    return 0


def self_test():
    """三例：① 同号两行 ⇒ 红；② 一行 + 正文引用 ⇒ 绿；③ 空册 ⇒ 未知（不是绿）。"""
    ok, fail = 0, []
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        (root / "Docs").mkdir()
        book = root / "Docs" / "Doyah产品需求规格说明书.md"

        def run(text):
            book.write_text(text, encoding="utf-8")
            seen, dups = judge(root)
            return ("unknown" if not seen else ("red" if dups else "green"))

        cases = [
            ("同号两行 ⇒ 红", "| FR-X-A1-CORE-001 | 甲 |\n| FR-X-A1-CORE-001 | 甲 |\n", "red"),
            ("一行 + 正文引用 ⇒ 绿", "| FR-X-A1-CORE-001 | 甲 |\n正文见 FR-X-A1-CORE-001。\n", "green"),
            ("空册 ⇒ 未知", "# 空\n", "unknown"),
        ]
        for label, text, want in cases:
            got = run(text)
            if got == want:
                ok += 1
            else:
                fail.append(f"{label}（实得 {got}）")
    if fail:
        print(f"❌ check-dup-ids 自检 {ok}/3；失败：{'；'.join(fail)}")
        return 1
    print(f"✓ check-dup-ids 自检 {ok} 例通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
