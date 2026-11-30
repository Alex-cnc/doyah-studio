#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-commit-three.py —— 判提交信息有没有写清三件：改了什么 / 派生出口 / 验证命令与结果。

判什么（对应《通用开发规范》第三十三条《开工先看工作区，提交只加本片文件》《提交信息中文写清三件》）
  ① 三段都在：改了什么 · 派生出口 · 验证命令与结果。缺一段即红。
  ② 「验证」段必须带**命令**与**输出特征**（`rc=` / `Executed` / `✓` / `python3 Scripts/...`），
     只写「已跑」「测试通过」不算 —— 那正是本条要禁的「写了标题就算」。
  ③ 「派生出口」段必须写明派生件去了哪（`.build/derived/` / `Docs/` / 无需派生 之一），
     空着不算。

不改什么
  只读提交信息，不改提交、不重写历史。历史违规走基线棘轮（只许降），不追溯改写。

判不了（覆盖范围，如实写）
  · 判不了三段内容**属不属实**（「验证通过」是不是真跑过）—— 那要人核；
  · 判不了「派生出口」写得对不对（路径存在与否由 `check-doc-invariants.py` 管）；
  · 只认中文关键词形制，英文提交信息一律按「缺三段」计（本仓规矩是中文写清）。

用法
  python3 Scripts/check-commit-three.py                 # 判 HEAD 那条
  python3 Scripts/check-commit-three.py --file msg.txt  # 判一份提交信息草稿
  python3 Scripts/check-commit-three.py --scan 30       # 扫最近 30 条，对照基线棘轮
  python3 Scripts/check-commit-three.py --json
  python3 Scripts/check-commit-three.py --self-test
"""

import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "Scripts" / "commit-three-baseline.json"

SEGWHAT = re.compile(r"改了什么|一、")
SEGDERIVED = re.compile(r"派生出口")
SEGVERIFY = re.compile(r"验证")
CMD = re.compile(r"(rc=\d|Executed \d+ tests|python3 Scripts/|swift test|verify-all|\$ |✓ )")
DERIVED_OK = re.compile(r"(\.build/derived/|Docs/|无需派生|无派生)")


def git(args, cwd):
    p = subprocess.run(["git", *args], cwd=str(cwd), capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} 失败：{p.stderr.strip()[:120]}")
    return p.stdout


def judge(msg: str):
    """返回 (found: dict, missing: list, problems: list)。"""
    found = {
        "改了什么": bool(SEGWHAT.search(msg)),
        "派生出口": bool(SEGDERIVED.search(msg)),
        "验证命令与结果": bool(SEGVERIFY.search(msg)),
    }
    problems = []
    missing = [k for k, v in found.items() if not v]
    for k in missing:
        problems.append(f"缺「{k}」段")
    if found["验证命令与结果"] and not CMD.search(msg):
        problems.append("「验证」段没有命令与输出特征（只写「已跑 / 通过」不算）")
    if found["派生出口"]:
        line = next((l for l in msg.splitlines() if SEGDERIVED.search(l)), "")
        if not DERIVED_OK.search(msg) and len(line) < 12:
            problems.append("「派生出口」段没写派生件去了哪（`.build/derived/` / `Docs/` / 无需派生）")
    return found, missing, problems


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--file")
    ap.add_argument("--scan", type=int, default=0)
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--root", default=str(ROOT))
    args = ap.parse_args()
    root = Path(args.root).resolve()

    if args.self_test:
        return self_test()

    reports = []
    if args.file:
        if not Path(args.file).exists():
            if args.json:
                print(json.dumps({"sources": [args.file], "uncovered": ["文件不存在，未扫"], "unknown": True},
                                 ensure_ascii=False, indent=2))
                return 0
            print(f"⚠️ 未知：{args.file} 不存在，判不了（不是判绿）")
            return 0
        msg = Path(args.file).read_text(encoding="utf-8")
        found, missing, problems = judge(msg)
        reports.append({"ref": args.file, "found": found, "missing": missing, "problems": problems})
    elif args.scan:
        out = git(["log", "-n", str(args.scan), "--format=%H%x09%B%x1e"], root)
        for rec in out.split("\x1e"):
            rec = rec.strip("\n")
            if not rec.strip():
                continue
            sha, _, body = rec.partition("\t")
            found, missing, problems = judge(body)
            reports.append({"ref": sha.strip()[:10], "found": found,
                            "missing": missing, "problems": problems})
    else:
        body = git(["log", "-1", "--format=%B"], root)
        sha = git(["log", "-1", "--format=%H"], root).strip()[:10]
        found, missing, problems = judge(body)
        reports.append({"ref": sha, "found": found, "missing": missing, "problems": problems})

    bad = [r for r in reports if r["problems"]]
    base = {}
    if BASELINE.exists():
        base = json.loads(BASELINE.read_text(encoding="utf-8"))
    known = set(base.get("known_bad", []))
    problems = []
    if args.file or not args.scan:
        # 单条判定：直接按条文判红（草稿 / HEAD）
        problems = [f"{r['ref']}：{p}" for r in bad for p in r["problems"]]
    else:
        new_bad = [r["ref"] for r in bad if r["ref"] not in known]
        if new_bad:
            problems.append(f"新出现的三段不全提交 {len(new_bad)} 条（基线 {len(known)} 条只许降）："
                            f"{', '.join(new_bad[:8])}")

    if args.json:
        print(json.dumps({"sources": ["git log（提交信息）"], "uncovered":
                          ["三段内容是否属实", "派生出口写得对不对", "非中文提交信息"],
                          "reports": reports, "problems": problems}, ensure_ascii=False, indent=2))
        return 1 if problems else 0

    for r in reports:
        mark = "✓" if not r["problems"] else "✗"
        print(f" {mark} {r['ref']}: {' / '.join(k for k, v in r['found'].items() if v) or '（缺三段）'}")
        for p in r["problems"]:
            print(f"     · {p}")
    if problems:
        print("❌ 提交信息三段判据未通过：")
        for p in problems:
            print(f"  · {p}")
        return 1
    print(f"✅ 提交信息三段通过（{len(reports)} 条）")
    return 0


def self_test():
    """三例：① 三段齐且带命令 ⇒ 绿；② 缺派生出口 ⇒ 红；③ 只写「已跑」⇒ 红。"""
    good = ("改了什么：把 X 改成 Y。\n派生出口：`Docs/` 里那本册子同批改，无派生件。\n"
            "验证：`python3 Scripts/check-doc-numbers.py` rc=0。\n")
    no_derived = "改了什么：把 X 改成 Y。\n验证：`python3 Scripts/check-doc-numbers.py` rc=0。\n"
    weak = ("改了什么：把 X 改成 Y。\n派生出口：`Docs/`。\n验证：已跑，通过。\n")
    cases = [
        ("三段齐且带命令 ⇒ 绿", good, True),
        ("缺派生出口 ⇒ 红", no_derived, False),
        ("验证只写「已跑」⇒ 红", weak, False),
    ]
    ok, fail = 0, []
    with tempfile.TemporaryDirectory() as td:
        for label, msg, want_green in cases:
            f = Path(td) / "m.txt"
            f.write_text(msg, encoding="utf-8")
            found, missing, problems = judge(msg)
            green = not problems
            if green == want_green:
                ok += 1
            else:
                fail.append(f"{label}（实际问题：{problems}）")
    if fail:
        print(f"❌ check-commit-three 自检 {ok}/{len(cases)} 例通过；失败：{'；'.join(fail)}")
        return 1
    print(f"✓ check-commit-three 自检 {ok} 例通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
