#!/usr/bin/env python3
"""# 条文引用清单 / 外部引用形式校验（通用册重排的影响面判据）

## 为什么要有这个脚本
通用册的条号**每次合并/废止后整册重排**（第 83 条「废止与修订」）。重排一次，
册内互引和外部文档里的 `第N条` 全会漂。历史教训：2026-11-23 全册重排（122 → 84）
时靠人工 grep 找出影响面，漏了 AGENTS 头部「引条文一律用条号」这种自相矛盾。

## 它判什么
1. `--list`：列出**所有** `第N条` 引用，按文件分组，并标出「引用目标现在是哪条（标题）」。
   重排前先跑它，拿到的就是影响面清单；清单原样贴进提交信息。
2. `--check`：外部文件（除通用册本身之外的活书、AGENTS、Scripts）里**不许出现裸条号引用** ——
   必须写成「标题」形式（可带条号作定位）。条号会漂，标题不会；外部写裸条号 = 下次重排必漂。

## 覆盖范围（不判什么）
- 不判 `Docs/archive/**`、`Docs/frozen/**`（历史件与冻结件，按当时版本为准）
- 不判 `第N条` 出现在**引号或代码块里**（引用原文，逐字不动）
- 不判跨仓（Notes / Retro）副本 —— 那由三仓同源台账管

## 用法
    python3 Scripts/rule-refs.py --list          # 影响面清单
    python3 Scripts/rule-refs.py --check         # 外部裸条号 ⇒ 判红
    python3 Scripts/rule-refs.py --self-test     # 负例自检
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GENERAL = "Docs/通用开发规范.md"
SKIP_PREFIX = ("Docs/archive/", "Docs/frozen/", ".build/", "Scripts/archive/")
CN = "零一二三四五六七八九"
HEAD_RE = re.compile(r"^第([一二三四五六七八九十百零]+)条【(.+?)】", re.M)
REF_RE = re.compile(r"第([一二三四五六七八九十百零]+)条")


def cn2int(s: str) -> int:
    if s == "十":
        return 10
    total, num = 0, 0
    for ch in s:
        if ch in CN:
            num = CN.index(ch)
        elif ch == "十":
            total += (num or 1) * 10
            num = 0
        elif ch == "百":
            total += (num or 1) * 100
            num = 0
    return total + num


def titles(root: Path) -> dict[int, str]:
    text = (root / GENERAL).read_text(encoding="utf-8")
    return {cn2int(m.group(1)): m.group(2) for m in HEAD_RE.finditer(text)}


def tracked_docs(root: Path) -> list[Path]:
    out = subprocess.run(["git", "-C", str(root), "ls-files", "*.md", "*.py", "*.json"],
                         capture_output=True, text=True).stdout.split()
    if not out:      # 自检临时目录（不是 git 仓）⇒ 退回遍历
        out = [q.relative_to(root).as_posix() for q in sorted(root.rglob("*"))
               if q.suffix in (".md", ".py", ".json") and q.is_file()]
    keep = []
    for rel in out:
        if any(rel.startswith(p) for p in SKIP_PREFIX):
            continue
        if rel == "Scripts/rule-refs.py":      # 本脚本自检夹具里的「第N条」是造出来的，不算引用
            continue
        if rel.startswith("Docs/") or rel == "AGENTS.md" or rel.startswith("Scripts/"):
            keep.append(root / rel)
    return keep


def scan(root: Path) -> list[tuple[str, int, int, str]]:
    """(文件, 行号, 引用的条号, 整行)"""
    hits = []
    for path in tracked_docs(root):
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, FileNotFoundError):
            continue
        # `def self_test()` 之后是自检夹具：里面的「第N条」是造出来的样本，不是引用
        lines_all = text.split("\n")
        fixture_from = next((i for i, l in enumerate(lines_all, 1) if l.startswith("def self_test(")), None)
        for lineno, line in enumerate(lines_all, 1):
            if fixture_from is not None and lineno >= fixture_from:
                break
            if "`" in line:
                line = re.sub(r"`[^`]*`", "", line)     # 代码块里的不算
            if "「" in line:
                line_nc = re.sub(r"「[^」]*」", "", line)  # 引号引原文的不算
            else:
                line_nc = line
            for m in REF_RE.finditer(line_nc):
                if "rule-refs:fixture" in line:   # 自检夹具里造出来的条号，不算引用
                    continue
                hits.append((path.relative_to(root).as_posix(), lineno, cn2int(m.group(1)), line.strip()))
    return hits


def cmd_list(root: Path) -> int:
    t = titles(root)
    hits = scan(root)
    by_file: dict[str, list] = {}
    for f, ln, no, line in hits:
        by_file.setdefault(f, []).append((ln, no, line))
    print(f"影响面：{len(hits)} 处条号引用 · {len(by_file)} 个文件")
    for f in sorted(by_file):
        print(f"\n== {f}  ({len(by_file[f])} 处)")
        for ln, no, line in sorted(by_file[f]):
            ttl = t.get(no, "⚠️ 指向不存在的条号")
            print(f"  L{ln:<5} 第{no}条 → {ttl[:34]}")
    dead = sorted({no for _, _, no, _ in hits if no not in set(t)})
    if dead:
        print(f"\n⚠️ 指向已不存在的条号：{dead} —— 这些引用在重排后已经悬空，必须同批修")
        return 1
    return 0


BASELINE = "Scripts/rule-refs-baseline.json"


def _baseline(root: Path) -> dict:
    p = root / BASELINE
    if p.is_file():
        return json.loads(p.read_text(encoding="utf-8"))
    return {"total": None, "must_zero": ["AGENTS.md"]}


def cmd_check(root: Path) -> int:
    """外部文件里出现裸条号（同一行没跟标题）⇒ 判红。"""
    t = titles(root)
    bad = []
    for f, ln, no, line in scan(root):
        if f == GENERAL:
            continue
        ttl = t.get(no)
        if ttl is None:
            bad.append((f, ln, f"第{no}条 指向不存在的条号"))
            continue
        # 允许形式：条号后紧跟标题（或标题片段），或同行出现标题前缀
        snippet = ttl[:6]
        if snippet in line or ttl in line:
            continue
        bad.append((f, ln, f"第{no}条（{ttl[:18]}）是裸条号 —— 改成标题引用"))
    base = _baseline(root)
    for f in base.get("must_zero", []):
        n = sum(1 for b in bad if b[0] == f)
        if n:
            print(f"❌ `{f}` 必须 0 处裸条号，实有 {n} 处（它是活索引，最容易被读）")
            return 1
    if base.get("total") is not None and len(bad) > base["total"]:
        print(f"❌ 裸条号棘轮被推高：{len(bad)} > 基线 {base['total']}（只许降，降了要把基线改小）")
        return 1
    if base.get("total") is not None and bad:
        print(f"✅ 裸条号棘轮通过：{len(bad)} ≤ 基线 {base['total']}（只许降；先降先改基线，别留虚位）")
        return 0
    if not bad:
        print(f"✅ 外部引用形式通过：外部文件里没有裸条号引用（标题写法才有身份）")
        return 0
    print(f"❌ 外部裸条号 {len(bad)} 处（基线 {base.get('total')}，只许降；条号会随重排漂，外部只许用标题）：")
    for f, ln, why in bad[:20]:
        print(f"   · {f}:{ln} {why}")
    if len(bad) > 20:
        print(f"   … 其余 {len(bad) - 20} 处同形")
    return 1


def cmd_self_test() -> int:
    import tempfile
    ok = 0
    total = 0
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        (tmp / "Scripts").mkdir()
        (tmp / "Docs").mkdir()
        (tmp / "Docs" / "通用开发规范.md").write_text(
            "第一条【甲的条】\n（一）**归属环节**：全局\n", encoding="utf-8")
        # 例 1：外部写裸条号 ⇒ 必须红
        total += 1
        (tmp / "AGENTS.md").write_text("见第一条\n", encoding="utf-8")
        if cmd_check(tmp) == 1:
            ok += 1; print("✅ 例 1 裸条号 ⇒ 判红")
        # 例 2：外部写标题 ⇒ 必须绿
        total += 1
        (tmp / "AGENTS.md").write_text("见「甲的条」\n", encoding="utf-8")
        if cmd_check(tmp) == 0:
            ok += 1; print("✅ 例 2 标题写法 ⇒ 绿")
        # 例 3：指向不存在的条号 ⇒ 必须红
        total += 1
        (tmp / "AGENTS.md").write_text("见「甲的条」另见第九十九条\n", encoding="utf-8")
        if cmd_check(tmp) == 1:
            ok += 1; print("✅ 例 3 悬空条号 ⇒ 判红")
    print(f"自检 {ok}/{total} 达到预期")
    return 0 if ok == total else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    a = ap.parse_args()
    if a.self_test:
        return cmd_self_test()
    if a.list:
        return cmd_list(ROOT)
    if a.check:
        return cmd_check(ROOT)
    print(__doc__)
    return 0


if __name__ == "__main__":
    sys.exit(main())
