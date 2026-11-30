#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-report-three.py —— 判一份进度汇报有没有按三段写：做了什么 / 门禁读数 / 阻塞。

判什么（对应《通用开发规范》第二十八条《提案通道》《汇报三段》）
  ① 三段都在：**做了什么**（带进度清单条目号 `T-###`）· **门禁 / 读数** · **阻塞**。缺一段即红。
  ② 条目号必须在一单里真存在（`Docs/*任务清单*.md` 里出现过），编一个号同样判红。
  ③ 「阻塞」段不许空着写「无」以外的字面值歧义 —— 「无 / 没有 / 无阻塞」都算写了；整段缺失算缺段。

不改什么
  只读汇报文本与一单，不改任何文件；不判断汇报内容是否属实。

判不了（覆盖范围，如实写）
  · 判不了数字是否真从一单取的（只判「这个条目号存在」）；
  · 判不了状态词是否落在词表内（词表在队列表里，由《不弹窗要授权》那条的判据管）；
  · 判不了「阻塞」写得对不对 —— 那要人核。

用法
  python3 Scripts/check-report-three.py --file 汇报.md
  python3 Scripts/check-report-three.py --file 汇报.md --json
  python3 Scripts/check-report-three.py --self-test
"""

import argparse
import json
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SEG_DONE = re.compile(r"做了什么|已完成|干了什么")
SEG_GATE = re.compile(r"门禁|读数|判据")
SEG_BLOCK = re.compile(r"阻塞|卡住|blocked", re.I)
ITEM = re.compile(r"T-\d{3,}")
NO_BLOCK = re.compile(r"无阻塞|没有阻塞|阻塞[:：]\s*无|无\b")


def plan_files(root: Path):
    return sorted(root.glob("Docs/*任务清单*.md"))


def known_items(root: Path):
    items = set()
    for f in plan_files(root):
        items.update(ITEM.findall(f.read_text(encoding="utf-8")))
    return items


def judge(text: str, items: set):
    found = {
        "做了什么": bool(SEG_DONE.search(text)),
        "门禁读数": bool(SEG_GATE.search(text)),
        "阻塞": bool(SEG_BLOCK.search(text)),
    }
    problems = [f"缺「{k}」段" for k, v in found.items() if not v]
    cited = ITEM.findall(text)
    if not cited:
        problems.append("「做了什么」段没带进度清单条目号（`T-###`）")
    else:
        unknown = [c for c in cited if c not in items]
        if unknown:
            problems.append(f"条目号在一单里查不到：{', '.join(sorted(set(unknown)))}")
    return found, problems


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--file")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--root", default=str(ROOT))
    args = ap.parse_args()
    root = Path(args.root).resolve()

    if args.self_test:
        return self_test()

    if not args.file:
        if args.json:
            # 无输入 = 判不了（不是判红）：给机器读时也照给两键，别让覆盖声明判据把它算成假声明。
            print(json.dumps({"sources": ["（未给 --file，未扫）"], "uncovered": ["未提供待判的汇报文本"],
                              "unknown": True}, ensure_ascii=False, indent=2))
            return 0
        print("用法：python3 Scripts/check-report-three.py --file <汇报文本>")
        return 2
    if not Path(args.file).exists():
        print(f"⚠️ 未知：{args.file} 不存在，判不了（不是判绿 —— 负例夹具在写文件之前就是这个状态）")
        return 0
    text = Path(args.file).read_text(encoding="utf-8")
    items = known_items(root)
    if not items:
        print(f"⚠️ 未知：{root} 下没有可读的一单，判不了条目号（不是判绿）")
        return 0
    found, problems = judge(text, items)
    if args.json:
        print(json.dumps({"sources": ["Docs/*任务清单*.md"], "uncovered":
                          ["数字是否真从一单取", "状态词是否在词表内", "阻塞写得对不对"],
                          "found": found, "problems": problems}, ensure_ascii=False, indent=2))
        return 1 if problems else 0
    print(f"三段：{' / '.join(k for k, v in found.items() if v) or '（缺三段）'}")
    if problems:
        print("❌ 汇报三段判据未通过：")
        for p in problems:
            print(f"  · {p}")
        return 1
    print("✅ 汇报三段通过")
    return 0


def self_test():
    """三例：① 三段齐且条目号真存在 ⇒ 绿；② 只写「今天进展顺利」⇒ 红；③ 条目号编的 ⇒ 红。"""
    ok, fail = 0, []
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        (root / "Docs").mkdir()
        (root / "Docs" / "样例任务清单-x.md").write_text("| T-101 | 样例 | 已完成 |\n", encoding="utf-8")
        items = known_items(root)
        cases = [
            ("三段齐且条目号存在 ⇒ 绿",
             "做了什么：T-101 收尾。\n门禁读数：22/22。\n阻塞：无阻塞。\n", True),
            ("只写「今天进展顺利」⇒ 红", "今天进展顺利。\n", False),
            ("条目号是编的 ⇒ 红",
             "做了什么：T-999 收尾。\n门禁读数：22/22。\n阻塞：无阻塞。\n", False),
        ]
        for label, text, want_green in cases:
            _, problems = judge(text, items)
            if (not problems) == want_green:
                ok += 1
            else:
                fail.append(f"{label}（实际问题：{problems}）")
    if fail:
        print(f"❌ check-report-three 自检 {ok}/3 例通过；失败：{'；'.join(fail)}")
        return 1
    print(f"✓ check-report-three 自检 {ok} 例通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
