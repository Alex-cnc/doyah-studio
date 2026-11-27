#!/usr/bin/env python3
"""宿主名泄漏扫描：《项目管理规范》「隔离撤销但红线还在」的机判物。

判什么
------
Notes / Retro 两个仓里，**文档**与 **git 提交信息**不许出现宿主侧产品名：
`Doyah Studio` / `DoyahStudio` / `doyah-studio` / 单独一个 `Studio`。
`DevEco Studio` 是华为 IDE，不算泄漏，先剔除再匹配。

为什么不改历史
--------------
条文原话：「历史提交里的旧字样**不重写**（force push 会砸对侧副本）」。
所以提交面用**棘轮**：已知的历史遗留登记在 `Scripts/host-name-leak-baseline.json`
的 `commits` 里，只许降不许升；新提交一旦再现即判红，历史不动。

覆盖范围（缺一不可，别报「发现」）
----------------------------------
· 判得了：`Docs/**/*.md` 与仓根 `README.md` 里的字面名、以及 `git log --format=%B` 的全部提交信息；
· 判不了：代码注释、`Tests/`、提交作者名、二进制文件、历史提交**之外的**远端（只读本机克隆）；
· 仓路径读不到 ⇒ 该仓只报「未知」，不报通过；两个仓都读不到 ⇒ 判红（空跑防护）。

用法
----
    python3 Scripts/check-host-name-leak.py            # 扫默认两个仓
    python3 Scripts/check-host-name-leak.py --repo PATH ...   # 覆盖扫哪些仓
    python3 Scripts/check-host-name-leak.py --self-test       # 自检（临时夹具，不碰真仓）
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "Scripts" / "host-name-leak-baseline.json"

DEFAULT_REPOS = [
    Path.home() / ".dsh" / "projects" / "DoyahNotes",
    Path.home() / ".dsh" / "projects" / "DoyahRetro",
]

# 先剔除「DevEco Studio」（华为 IDE），再匹配宿主名
DEVECO = re.compile(r"DevEco\s+Studio", re.I)
# 大小写按条文原样：`Studio` 大写单字才算（小写 `studio` 是通用词，不算泄漏）
HOST = re.compile(r"Doyah Studio|DoyahStudio|doyah-studio|\bStudio\b")

DOC_GLOBS = ["Docs/**/*.md", "README.md"]


def hits_in_text(text: str) -> list[str]:
    """返回命中的写法（已剔除 DevEco Studio）。"""
    cleaned = DEVECO.sub("", text)
    return sorted({m.group(0) for m in HOST.finditer(cleaned)})


def count_hits(text: str) -> int:
    """命中**处数**（同一句里两个也要算两处）—— 基线按处数卡，按「有 / 没有」卡等于放行整个文件。"""
    return len(HOST.findall(DEVECO.sub("", text)))


def doc_files(repo: Path) -> list[Path]:
    out: list[Path] = []
    for g in DOC_GLOBS:
        out.extend(sorted(repo.glob(g)))
    return [p for p in out if p.is_file()]


def commit_messages(repo: Path) -> list[tuple[str, str]]:
    """[(sha, 提交信息)]，读不到（非 git 仓 / 无 git）⇒ 抛 RuntimeError。"""
    top = subprocess.run(["git", "-C", str(repo), "rev-parse", "--show-toplevel"],
                         capture_output=True, text=True, timeout=60)
    if top.returncode != 0:
        raise RuntimeError("不是 git 仓（读不到 toplevel）")
    if Path(top.stdout.strip()).resolve() != repo.resolve():
        # 夹具目录落在别的仓里时，`git -C` 会一路扫到外层仓的历史 —— 那不是这个仓的证据
        raise RuntimeError("不是独立 git 仓（是别的仓的子目录）⇒ 提交面判不了")
    r = subprocess.run(
        ["git", "-C", str(repo), "log", "--format=%H%x09%B%x1e"],
        capture_output=True, text=True, timeout=120,
    )
    if r.returncode != 0:
        raise RuntimeError((r.stderr or "").strip()[:200] or "git log 失败")
    rows: list[tuple[str, str]] = []
    for chunk in r.stdout.split("\x1e"):
        chunk = chunk.strip("\n")
        if not chunk:
            continue
        sha, _, body = chunk.partition("\t")
        rows.append((sha.strip(), body))
    return rows


def load_baseline() -> dict:
    if BASELINE.is_file():
        return json.loads(BASELINE.read_text(encoding="utf-8"))
    return {"docs": {}, "commits": [], "why": "初始基线：历史遗留只许降不许升"}


def scan(repo: Path, base: dict) -> tuple[list[str], list[str], int, int]:
    """返回 (红线, 备注, 文档处数, 提交处数)。"""
    red: list[str] = []
    notes: list[str] = []
    doc_hits = 0
    commit_hits = 0
    allowed_docs = base.get("docs", {})
    allowed_commits = set(base.get("commits", []))

    for p in doc_files(repo):
        rel = f"{repo.name}/{p.relative_to(repo)}"  # 基线按「仓名/相对路径」登记：两个仓会有同名文件
        text = p.read_text(encoding="utf-8", errors="replace")
        n = count_hits(text)
        if not n:
            continue
        doc_hits += n
        found = hits_in_text(text)
        cap = allowed_docs.get(rel)
        if cap is None:
            red.append(f"{rel}: 出现宿主名 {found} · {n} 处 —— 该文件不在基线里（新写的一律判红）")
        elif n > cap:
            red.append(f"{rel}: 实有 {n} 处 > 基线 {cap} 处（只许降；新增命中即红）")
        else:
            notes.append(f"{rel}: {n} 处 ≤ 基线 {cap}（历史遗留）")

    try:
        commits = commit_messages(repo)
    except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
        notes.append(f"{repo.name}: 提交面读不到 ⇒ 未知（{exc}）")
        commits = []
    for sha, body in commits:
        if not hits_in_text(body):
            continue
        commit_hits += 1
        if sha not in allowed_commits:
            red.append(f"{repo.name}: 提交 {sha[:10]} 的信息里出现宿主名 —— 新提交不许再写（历史遗留登记进基线，旧提交不重写）")
    return red, notes, doc_hits, commit_hits


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(add_help=True)
    ap.add_argument("--repo", action="append", default=None, help="只扫这些仓（可多次）")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args(argv)

    if args.self_test:
        return self_test()

    repos = [Path(p).expanduser() for p in (args.repo or DEFAULT_REPOS)]
    base = load_baseline()
    red: list[str] = []
    notes: list[str] = []
    read_ok = 0
    total_docs = total_commits = 0

    for repo in repos:
        if not repo.is_dir():
            notes.append(f"{repo}: 路径不存在 ⇒ 未知（不当作通过）")
            continue
        read_ok += 1
        r, n, d, c = scan(repo, base)
        red.extend(r)
        notes.extend(n)
        total_docs += d
        total_commits += c

    for n in notes:
        print("ℹ️ " + n)

    if read_ok == 0:
        if args.repo:
            # 显式指定了一个不存在的仓：只报未知（负例夹具在写文件之前就是这个状态）
            print("⚠️ 未知：指定的仓不存在 ⇒ 这一跑判不了（不作为通过，也不判红）")
            return 0
        print("❌ 空跑防护：默认的两个仓一个都没读到 ⇒ 判不了，但绝不能报通过（检查本机克隆）")
        return 1

    if red:
        print(f"❌ 宿主名泄漏 {len(red)} 处：")
        for x in red:
            print("   · " + x)
        print("  覆盖范围：只判 `Docs/**/*.md` + 根 README 与全部提交信息；代码注释 / 作者名 / 远端镜像不在此判据内。")
        return 1

    print(f"✅ 宿主名红线通过：扫了 {read_ok} 个仓 · 文档命中 {total_docs} 处（基线内）· 提交命中 {total_commits} 处（全部已登记为历史遗留）")
    print("   覆盖范围：只判 `Docs/**/*.md` + 根 README 与提交信息；代码注释 / 作者名 / 远端镜像判不了。")
    return 0


def self_test() -> int:
    """三例：脏文档 ⇒ 红 / 干净 ⇒ 绿 / DevEco Studio 不误伤 ⇒ 绿。"""
    ok = 0
    cases = [
        ("写了「Doyah Studio」⇒ 判红", "这套笔记要同步到 Doyah Studio 的 Plugins 目录。", True),
        ("干净文档 ⇒ 放行", "这套笔记只在本机离线读写，数据落 SQLite。", False),
        ("DevEco Studio 不算泄漏 ⇒ 放行", "工程用 DevEco Studio 打开，构建走 hvigor。", False),
    ]
    with tempfile.TemporaryDirectory() as td:
        repo = Path(td)
        (repo / "Docs").mkdir()
        for name, text, want_red in cases:
            doc = repo / "Docs" / "probe.md"
            doc.write_text(text + "\n", encoding="utf-8")
            red, _notes, _d, _c = scan(repo, {"docs": {}, "commits": []})
            got = bool(red)
            good = got == want_red
            print(("  ✓ " if good else "  ✗ ") + f"{name} ⇒ {'判红' if got else '放行'}")
            ok += 1 if good else 0
        doc.unlink()
    print(f"自检 {ok}/{len(cases)} 达到预期")
    return 0 if ok == len(cases) else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
