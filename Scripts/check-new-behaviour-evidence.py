#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""第五十二条《引用他的话与数字必须逐字》的接线层判据：新行为必须同批带用例（闭环第 21 项）。

## 为什么要有它（2026-11-22 按规范重跑时查出）

《通用开发规范》第五十二条《引用他的话与数字必须逐字》要求「新行为与新判据必须同批带用例；用例要能在**不修代码**的
前提下因行为退化而变红」，但它的判据原文只有「`swift test` 收尾行 0 失败 +【人判】反证一次」。
于是「新行为有没有配用例」这件事**没有机器判据**：仓里的 `count-evidence-assertions.py`
只是一个计数器（要喂日志），不在闭环里。

本条补的是**接线层**的粗判据，不是用例质量的判据：

    HEAD 相对父提交改了 `Core/` 或 `App/` 的 `.swift` 源码
      ⇒ 同一提交里必须有 `Tests/` 或 `TestsUISnapshot/` 的 `.swift` 改动
      ⇒ 没有就判红。

确实没有新行为（纯重构 / 文案 / 注释 / 只改生成物）时，在提交信息里写一行
`[无新行为] <理由>`，判据认这一行放行 —— **理由本身要人判**，判据只认"写了"。

## 覆盖范围（如实登记，别折成通过）

· 只判**有没有同批动测试文件**；判不了用例是否真能因行为退化变红（那要靠写用例的人反证一次，
  第五十二条《引用他的话与数字必须逐字》原文的人判），也判不了「改了测试但删了断言仍然绿」。
· 只判**本提交**（HEAD~1..HEAD）。跨多个提交慢慢补用例的节奏判不了。
· 初版提交（没有父提交）判不了，如实报「未知」，不报通过。

## 负例（写死在本文件的 `--self-test` 里）

改了 `Core/*.swift` 却一个测试文件都没动、提交信息也没写豁免 ⇒ **必须判红**。
"""

from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

SOURCE_ROOTS = ("Core/", "App/")
TEST_ROOTS = ("Tests/", "TestsUISnapshot/")
WAIVER = "[无新行为]"


def classify(paths: list[str]) -> tuple[list[str], list[str]]:
    """把改动文件分成（源码, 测试）两组。只看 `.swift`。"""
    src = [p for p in paths if p.endswith(".swift") and p.startswith(SOURCE_ROOTS)]
    tst = [p for p in paths if p.endswith(".swift") and p.startswith(TEST_ROOTS)]
    return src, tst


def judge(paths: list[str], message: str) -> tuple[str, str]:
    """判一次提交。返回 (verdict, 读数)；verdict ∈ {"pass", "fail"}。"""
    src, tst = classify(paths)
    if not src:
        return "pass", "本提交没动 Core/ 或 App/ 的 .swift 源码（源码 0 个）⇒ 第五十二条《引用他的话与数字必须逐字》不适用"
    if tst:
        return "pass", f"源码 {len(src)} 个 / 同批用例文件 {len(tst)} 个"
    if WAIVER in message:
        return "pass", (f"源码 {len(src)} 个 / 同批用例 0 个，但提交信息写了 {WAIVER}"
                        " ⇒ 按豁免放行（理由需人判）")
    return "fail", (f"源码 {len(src)} 个 / 同批用例 **0** 个 ⇒ 第五十二条《引用他的话与数字必须逐字》：新行为必须同批配用例；"
                    f"确实没有新行为，就在提交信息里写一行 {WAIVER} <理由>")


def git_lines(root: Path, *args: str) -> tuple[int, str]:
    proc = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True)
    return proc.returncode, proc.stdout


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=".")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    root = Path(args.root).resolve()
    rc, _ = git_lines(root, "rev-parse", "--verify", "HEAD~1")
    if rc != 0:
        print("ℹ️ 未知：本仓没有父提交（初版 / 浅克隆）⇒ 第五十二条《引用他的话与数字必须逐字》此项判不了，不报通过")
        return 0

    rc, out = git_lines(root, "diff", "--name-only", "HEAD~1", "HEAD")
    if rc != 0:
        print("❌ 判据自身失败：git diff 读不到（rc≠0）", file=sys.stderr)
        return 1
    paths = [line.strip() for line in out.splitlines() if line.strip()]

    rc, msg = git_lines(root, "log", "-1", "--pretty=%B")
    if rc != 0:
        print("❌ 判据自身失败：git log 读不到（rc≠0）", file=sys.stderr)
        return 1

    verdict, reading = judge(paths, msg)
    if verdict == "fail":
        print(f"❌ {reading}")
        return 1
    print(f"✅ 新行为—用例接线：{reading}")
    print("   覆盖范围：只判「有没有同批动测试文件」，判不了用例能不能红（第五十二条《引用他的话与数字必须逐字》人判那一半）")
    return 0


def self_test() -> int:
    cases: list[tuple[str, list[str], str, str]] = [
        ("源码 + 同批用例 ⇒ 放行",
         ["Core/AgentTaskList.swift", "Tests/AgentTaskListTests.swift"], "", "pass"),
        ("源码无同批用例 ⇒ **必红**（负例）",
         ["Core/AgentTaskList.swift"], "加了 update_tasks 工具", "fail"),
        ("源码无同批用例但写了豁免 ⇒ 放行",
         ["App/Views/Panel.swift"], "纯重构\n[无新行为] 只调了缩进", "pass"),
        ("只改文档 ⇒ 不适用",
         ["Docs/Doyah产品概要设计说明书.md", "dist/report.md"], "", "pass"),
        ("Core/ 下的非 .swift（台账 / 生成物）不算源码 ⇒ 不适用",
         ["Core/resource.json", "Scripts/x.py"], "", "pass"),
        ("TestsUISnapshot/ 也算同批用例",
         ["Core/AgentChat.swift", "TestsUISnapshot/AgentChatProbeTests.swift"], "", "pass"),
    ]
    failed = 0
    for label, paths, msg, expect in cases:
        got, reading = judge(paths, msg)
        ok = got == expect
        if not ok:
            failed += 1
        print(f"  {'✓' if ok else '✗'} {label} ⇒ {got}（预期 {expect}）｜{reading[:60]}")
    if failed:
        print(f"❌ 自测失败：{failed}/{len(cases)} 例不符", file=sys.stderr)
        return 1
    print(f"自测通过（{len(cases)} 例）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
