#!/usr/bin/env python3
"""代码形状棘轮 —— 文件 / 类型 / 函数 三级行数上限。

为什么要有这道判据：
    屎山不是一次写成的，是每天「就加两行」长成的。存量已经长的部分不可能
    一天砍完，但可以让它**只能变小、不能变大**。这道棘轮只做两件事：
      ① 新写的东西不许超硬顶（文件 800 / 类型 400 / 函数 120）；
      ② 已经超了的老东西按基线锁死，涨一行就判红并点名。

行数口径 = **有效行**（去掉空行与注释）。判据（任一不满足即 exit 1）：
    R1 单个 Swift 文件有效行数    ≤ max(800, 基线值)
    R2 单个类型（struct/class/enum/extension/protocol/actor）有效行数 ≤ max(400, 基线值)
    R3 单个函数有效行数           ≤ max(120, 基线值)
    R4 基线里的条目消失不判红（拆小是允许的方向），但基线文件不许凭空删条目
       —— 用 --write-baseline 覆盖时会把消失的条目一并清掉，属显式行为。

用法：
    python3 Scripts/check-code-shape.py            # 判红 / 判绿
    python3 Scripts/check-code-shape.py --report   # 只列现状，不判红
    python3 Scripts/check-code-shape.py --write-baseline --confirm   # 重写基线（收窄时用）
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "Scripts" / "code-shape-baseline.json"

LIMIT_FILE = 800
LIMIT_TYPE = 400
LIMIT_FUNC = 120

SCAN_ROOTS = ("App", "Core", "CLI", "Plugins", "Platform", "Tools")
SKIP_PREFIX = ("Vendor/", "Tests/", "TestsUISnapshot/", "TestsPlatform/")

TYPE_RE = re.compile(
    r"^\s*(?:@\w+\s+)*(?:public |private |internal |fileprivate |final |indirect )*"
    r"(struct|class|enum|extension|protocol|actor)\s+([A-Za-z_][\w.]*)"
)
FUNC_RE = re.compile(
    r"^\s*(?:@\w+\s+)*(?:public |private |internal |fileprivate |static |mutating |"
    r"override |final |nonisolated |@\w+ )*func\s+([A-Za-z_][\w]*)"
)


def strip_noise(line: str) -> str:
    """去掉字符串字面量与 // 注释，保留结构字符，避免被引号里的花括号骗。"""
    out = []
    i, n, in_str = 0, len(line), False
    while i < n:
        ch = line[i]
        if in_str:
            if ch == "\\":
                i += 2
                continue
            if ch == '"':
                in_str = False
        else:
            if ch == '"':
                in_str = True
            elif ch == "/" and i + 1 < n and line[i + 1] == "/":
                break
            else:
                out.append(ch)
        i += 1
    return "".join(out)


def swift_files(root: Path) -> list[str]:
    try:
        listed = subprocess.run(
            ["git", "-C", str(root), "ls-files", "*.swift"],
            capture_output=True, text=True, check=True,
        ).stdout.split()
    except subprocess.CalledProcessError:
        listed = [p.relative_to(root).as_posix() for p in root.rglob("*.swift")]
    return [
        f for f in listed
        if f.split("/")[0] in SCAN_ROOTS and not f.startswith(SKIP_PREFIX)
    ]


def effective_flags(raw: list[str]) -> list[bool]:
    """标出「有效行」：非空、且不是注释。

    为什么按有效行而不按物理行计数：这个仓的规范要求每段代码写清「为什么」，
    注释占全仓 21%。把注释算进上限，结果是**越守规范越容易被判红**，
    判据就会被人用「少写两句注释」绕过 —— 那不是我们想要的优化方向。
    """
    flags, in_block = [], False
    for line in raw:
        s = line.strip()
        if in_block:
            if "*/" in s:
                in_block = False
                tail = s.split("*/", 1)[1].strip()
                flags.append(bool(tail) and not tail.startswith("//"))
            else:
                flags.append(False)
            continue
        if s.startswith("/*"):
            if "*/" not in s:
                in_block = True
            else:
                tail = s.split("*/", 1)[1].strip()
                flags.append(bool(tail) and not tail.startswith("//"))
            continue
        flags.append(bool(s) and not s.startswith("//"))
    return flags


def scan(root: Path) -> dict:
    files, types, funcs = {}, {}, {}
    for rel in swift_files(root):
        path = root / rel
        try:
            raw = path.read_text(errors="ignore").splitlines()
        except OSError:
            continue
        eff = effective_flags(raw)
        files[rel] = sum(eff)
        clean = [strip_noise(l) for l in raw]

        def extent(start: int) -> tuple[int, int] | None:
            depth, opened = 0, False
            for j in range(start, len(clean)):
                for ch in clean[j]:
                    if ch == "{":
                        depth += 1
                        opened = True
                    elif ch == "}":
                        depth -= 1
                        if opened and depth == 0:
                            return j - start + 1, sum(eff[start:j + 1])
            return None

        for i, line in enumerate(clean):
            m = TYPE_RE.match(line)
            if m and "{" in line:
                span = extent(i)
                if span:
                    types[f"{rel}::{m.group(2)}@{i + 1}"] = span[1]
                continue
            m = FUNC_RE.match(line)
            if m:
                span = extent(i)
                if span:
                    funcs[f"{rel}::{m.group(1)}@{i + 1}"] = span[1]
    return {"files": files, "types": types, "funcs": funcs}


def load_baseline() -> dict:
    if BASELINE.exists():
        data = json.loads(BASELINE.read_text())
        return {k: data.get(k, {}) for k in ("files", "types", "funcs")}
    return {"files": {}, "types": {}, "funcs": {}}


def check(now: dict, base: dict) -> list[tuple[str, str, int, int, int]]:
    bad = []
    for kind, limit in (("files", LIMIT_FILE), ("types", LIMIT_TYPE), ("funcs", LIMIT_FUNC)):
        for key, value in now[kind].items():
            allowed = max(limit, base[kind].get(key, limit))
            if value > allowed:
                bad.append((kind, key, value, allowed, limit))
    bad.sort(key=lambda r: -(r[2] - r[3]))
    return bad


def main(argv: list[str]) -> int:
    report_only = "--report" in argv
    if "--write-baseline" in argv:
        if "--confirm" not in argv:
            print("拒绝：重写基线必须显式带 --confirm（基线是刹车，不是油门）")
            return 2
        now = scan(ROOT)
        BASELINE.write_text(json.dumps(
            {k: dict(sorted(v.items())) for k, v in now.items()},
            ensure_ascii=False, indent=1, sort_keys=True,
        ) + "\n")
        print(f"基线已写入 {BASELINE.relative_to(ROOT)}："
              f"文件 {len(now['files'])} · 类型 {len(now['types'])} · 函数 {len(now['funcs'])}")
        return 0

    now, base = scan(ROOT), load_baseline()
    bad = check(now, base)

    over_file = sum(1 for v in now["files"].values() if v > LIMIT_FILE)
    over_type = sum(1 for v in now["types"].values() if v > LIMIT_TYPE)
    over_func = sum(1 for v in now["funcs"].values() if v > LIMIT_FUNC)
    print(f"扫描 {len(now['files'])} 个产品 Swift 文件 · "
          f"超硬顶：文件 {over_file} / 类型 {over_type} / 函数 {over_func}")

    if report_only:
        print("\n-- 超硬顶最多的 10 个文件 --")
        for k, v in sorted(now["files"].items(), key=lambda kv: -kv[1])[:10]:
            if v > LIMIT_FILE:
                print(f"  {v:6} 行  {k}")
        print("\n-- 最长的 10 个函数 --")
        for k, v in sorted(now["funcs"].items(), key=lambda kv: -kv[1])[:10]:
            if v > LIMIT_FUNC:
                print(f"  {v:6} 行  {k}")
        return 0

    if not bad:
        print("绿：没有文件 / 类型 / 函数越过硬顶或基线")
        return 0

    print(f"\n红：{len(bad)} 处越过硬顶或基线（只许变小，不许变大）")
    for kind, key, value, allowed, limit in bad[:40]:
        why = "基线" if allowed > limit else "硬顶"
        print(f"  [{kind}] {value} 行 > 允许 {allowed}（{why}）  {key}")
    if len(bad) > 40:
        print(f"  …另有 {len(bad) - 40} 处")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
