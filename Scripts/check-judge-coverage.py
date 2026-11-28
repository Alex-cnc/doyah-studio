#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-judge-coverage.py —— 判「报缺失 / 报异常的判据，有没有同时说明扫了哪些源、哪些没扫」。

判什么（对应《通用开发规范》第四条《判据必须声明覆盖范围》）
  1. 登记面：两册规范各条（四）判据里点名的 `Scripts/<文件名>` —— 这些才是「判据物」，
     全仓 92 个脚本里没被条文点名的，不归本条管（它们不是判据物）。
  2. 声明面：判据物的源码里必须同时出现 `sources` 与 `uncovered` 两个键名
     （`--json` 输出给机器读的形态）—— 只写 `uncovered` 不算，那说明「哪些源」没交代。
  3. 实跑面：声明了的，真跑一次 `--json`，两个键必须都在输出里。声明了跑不出来 = 判红
     （「写了但没真输出」正是本条最容易出的假绿）。
  4. 棘轮：没声明的（pending）登记进基线，**只许降**；声明且实跑通过的，只许增。

不改什么
  不改判据本体：只读它们的 `--json` 输出，不传别的参数、不写任何文件。

判不了（覆盖范围，如实写）
  · 判不了「这个判据扫的面是不是**该扫的面**」—— 只判两键在不在、是不是真输出。
    面选得对不对，由《独立验收层：判「对」的依据不许被判方提供》那条的人判兜。
  · 判不了超时脚本的真实覆盖：跑不出来的按 `no-json` 计，不按「通过」计。
  · 跨仓判据物（其它仓的 Scripts/）不在扫描面内。

用法
  python3 Scripts/check-judge-coverage.py            # 判红 / 判绿，退出码 0 / 1
  python3 Scripts/check-judge-coverage.py --json     # 机器读：sources / uncovered / 每条判据物状态
  python3 Scripts/check-judge-coverage.py --self-test
  python3 Scripts/check-judge-coverage.py --list-pending
"""

import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "Scripts" / "judge-coverage-baseline.json"
SPEC_GLOB = "Docs/*规范.md"
JUDGE_REF = re.compile(r"`Scripts/([A-Za-z0-9_.\-]+\.py)`")
KEYS = ("sources", "uncovered")


def spec_files(root: Path):
    return sorted(root.glob(SPEC_GLOB))


def registry(root: Path):
    """条文点名的判据物 → 被哪几条条文点名。"""
    refs = {}
    for f in spec_files(root):
        for line in f.read_text(encoding="utf-8").splitlines():
            if "**判据**" not in line or "`Scripts/" not in line:
                continue
            for m in JUDGE_REF.finditer(line):
                refs.setdefault(m.group(1), set()).add(f.name)
    return refs


def declares(path: Path):
    src = path.read_text(encoding="utf-8", errors="ignore")
    return all(k in src for k in KEYS)


def runtime_keys(path: Path, timeout: int):
    """真跑一次 --json，取回顶层键；跑不出来返回 (None, 原因)。"""
    try:
        p = subprocess.run([sys.executable, str(path), "--json"],
                           cwd=str(path.parent.parent), capture_output=True,
                           text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, f"超时（>{timeout}s）"
    out = p.stdout.strip()
    if not out:
        return None, f"没有输出（rc={p.returncode}）"
    try:
        data = json.loads(out)
    except json.JSONDecodeError:
        return None, f"输出不是 JSON（rc={p.returncode}）"
    if not isinstance(data, dict):
        return None, "输出不是 JSON 对象"
    return data, None


def scan(root: Path, timeout: int = 30):
    refs = registry(root)
    rows = []
    for name in sorted(refs):
        path = root / "Scripts" / name
        row = {"script": name, "cited_by": sorted(refs[name]), "state": "", "detail": ""}
        if name == "check-judge-coverage.py":
            # 判据不能判自己（《独立验收层》）：本脚本既是被引用的判据物，又是判据本体 ——
            # 真跑自己会递归到超时。这里显式排除，并在读数里单列，别让它变成「已验证 1 个」的假绿。
            row.update(state="self", detail="判据本体不判自己（独立验收层），不计入 verified / pending")
            rows.append(row)
            continue
        if not path.exists():
            row.update(state="missing", detail="条文点名了，文件不存在")
        elif not declares(path):
            row.update(state="pending", detail="源码里没有同时声明 sources / uncovered")
        else:
            data, why = runtime_keys(path, timeout)
            if data is None:
                row.update(state="declared-only", detail=why or "")
            else:
                lacking = [k for k in KEYS if k not in data]
                row.update(state="verified" if not lacking else "declared-only",
                           detail="" if not lacking else f"实跑缺键：{', '.join(lacking)}")
        rows.append(row)
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--list-pending", action="store_true")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--timeout", type=int, default=30)
    ap.add_argument("--root", default=str(ROOT))
    args = ap.parse_args()

    if args.self_test:
        return self_test(args.root)

    root = Path(args.root).resolve()
    if not spec_files(root):
        # 空跑防护：读不到规范 = 判不了，不许报「发现」（负例夹具在写文件之前就是这状态）。
        print(f"⚠️ 未知：{root} 下没有 `Docs/*规范.md`，判不了（不是判绿）")
        return 0
    rows = scan(root, args.timeout)
    verified = [r["script"] for r in rows if r["state"] == "verified"]
    pending = [r["script"] for r in rows for _ in [0] if r["state"] == "pending"]
    broken = [r for r in rows if r["state"] in ("missing", "declared-only")]

    base = {}
    if BASELINE.exists():
        base = json.loads(BASELINE.read_text(encoding="utf-8"))
    base_verified = set(base.get("verified", []))
    base_pending = base.get("pending_count", len(pending))

    if args.list_pending:
        for r in rows:
            if r["state"] != "verified":
                print(f"{r['state']:14} {r['script']:38} {r['detail']}")
        return 0

    problems = []
    for r in broken:
        problems.append(f"{r['script']}：{r['detail']}（声明了两键却跑不出来 ⇒ 假的覆盖声明）")
    lost = sorted(base_verified - set(verified))
    if lost:
        problems.append(f"原本实跑通过、这次没通过的：{', '.join(lost)}（棘轮只许增）")
    if len(pending) > base_pending:
        problems.append(f"未声明的判据物 {len(pending)} 个 > 基线 {base_pending}（只许降）")

    if args.json:
        print(json.dumps({
            "sources": [(f.relative_to(root)).as_posix() for f in spec_files(root)],
            "uncovered": [r["script"] for r in rows if r["state"] != "verified"],
            "rows": rows,
            "verified": verified,
            "pending_count": len(pending),
            "baseline": {"verified": sorted(base_verified), "pending_count": base_pending},
            "problems": problems,
        }, ensure_ascii=False, indent=2))
        return 1 if problems else 0

    print(f"判据物 {len(rows)} 个（两册规范（四）判据里点名的）")
    print(f"  实跑两键齐：{len(verified)} 个 —— {', '.join(verified) if verified else '（无）'}")
    print(f"  未声明两键：{len(pending)} 个（基线 {base_pending}，只许降）")
    if broken:
        print(f"  声明了跑不出来：{len(broken)} 个 —— {', '.join(r['script'] for r in broken)}")
    if problems:
        print("❌ 判红：")
        for p in problems:
            print(f"  · {p}")
        return 1
    print("✅ 判据覆盖声明通过（两键齐 / 无假声明 / 未声明数未超基线）")
    return 0


def self_test(root_default):
    """三例：① 两键齐且真输出 ⇒ verified；② 只声明 uncovered ⇒ pending；③ 声明了但输出缺键 ⇒ declared-only（判红）。"""
    ok = 0
    fail = []
    with tempfile.TemporaryDirectory() as td:
        root = Path(td)
        (root / "Docs").mkdir()
        (root / "Scripts").mkdir()
        (root / "Docs" / "样例规范.md").write_text(
            "\n".join([
                "（四）**判据**：判据物：`Scripts/good.py`；【机判】样例。",
                "（四）**判据**：判据物：`Scripts/half.py`；【机判】样例。",
                "（四）**判据**：判据物：`Scripts/liar.py`；【机判】样例。",
            ]) + "\n", encoding="utf-8")
        good = ('import argparse, json\n'
                'ap = argparse.ArgumentParser(); ap.add_argument("--json", action="store_true")\n'
                'a = ap.parse_args()\n'
                'print(json.dumps({"sources": ["Docs/x.md"], "uncovered": [], "ok": True}))\n')
        half = ('import argparse, json\n'
                'ap = argparse.ArgumentParser(); ap.add_argument("--json", action="store_true")\n'
                'a = ap.parse_args()\n'
                'print(json.dumps({"uncovered": ["Docs/y.md"]}))\n')
        liar = ('import argparse, json\n'
                'ap = argparse.ArgumentParser(); ap.add_argument("--json", action="store_true")\n'
                'a = ap.parse_args()\n'
                'print(json.dumps({"verdict": "ok", "sources": [], "uncovered": []}) if 0 else json.dumps({"ok": True}))\n')
        for name, src in (("good.py", good), ("half.py", half), ("liar.py", liar)):
            (root / "Scripts" / name).write_text(src, encoding="utf-8")
        rows = {r["script"]: r for r in scan(root, timeout=30)}
        checks = [
            ("两键齐且真输出 ⇒ verified", rows["good.py"]["state"] == "verified"),
            ("只声明 uncovered ⇒ pending", rows["half.py"]["state"] == "pending"),
            ("声明了但实跑缺键 ⇒ declared-only", rows["liar.py"]["state"] == "declared-only"),
        ]
        for label, cond in checks:
            if cond:
                ok += 1
            else:
                fail.append(label)
    if fail:
        print(f"❌ check-judge-coverage 自检 {ok}/{ok + len(fail)} 例通过；失败：{'；'.join(fail)}")
        return 1
    print(f"✓ check-judge-coverage 自检 {ok} 例通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
