#!/usr/bin/env python3
"""分层判据 —— 依赖方向与类成员规模。

为什么要有它：
    这个仓的门禁一直只判「可机械判定的东西」（本地化键、路径归属、表格列数），
    判不了「这个方法属于哪一层」。于是结构从来没被约束，功能一路往 AppState 里堆。
    这道判据把分层落成 import 方向 + 类成员规模两条可判的事。

层的定义（依赖只许向下）：
    L4 App/Shell        App/**（除 Views 对驱动的禁令外不细分）
    L3 App/Views        界面
    L2 Services         Core 里的连接 / 存储 / 驱动
    L1 Domain           Core 里的纯逻辑
    L0 Platform         Platform/**
    CLI 与 Plugins 是并列的入口/插件面，只许依赖 L1/L2，不许依赖 L4 宿主。

判据（任一不满足即 exit 1）：
    R1 Core/** 不许 import SwiftUI / AppKit                        （领域层不碰 UI）
    R2 Platform/** 不许 import DoyahStudioApp / DoyahRetroUI       （平台层不依赖宿主）
    R3 CLI/** 不许 import DoyahStudioApp                           （命令行不依赖 App）
    R4 App/Views/** 与 Plugins/**/Views/** 不许 import 数据库驱动  （界面不碰驱动）
    R5 Plugins/**/Sources/** 不许 import DoyahStudioApp            （插件逻辑不依赖宿主）
    R6 单个类型的成员数（存储属性 + 方法）≤ max(300, 基线值)       （禁止再造上帝对象）
    R7 单文件对外暴露的类型数 ≤ max(2, 基线值)                     （禁止把无关类型堆进一个文件）

存量违规按基线白名单化：现在违反的只许减少，不许新增。用 --write-baseline --confirm 收窄。

用法：
    python3 Scripts/check-layer-deps.py              # 判红 / 判绿
    python3 Scripts/check-layer-deps.py --report     # 只列现状
    python3 Scripts/check-layer-deps.py --write-baseline --confirm
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / "Scripts" / "layer-deps-baseline.json"

LIMIT_MEMBERS = 300
LIMIT_TYPES_PER_FILE = 2

DRIVERS = ("PostgresNIO", "MySQLNIO", "CSQLite3", "NIOCore", "NIOPosix")
HOST_MODULES = ("DoyahStudioApp", "DoyahRetroUI")

IMPORT_RE = re.compile(r"^\s*(?:@testable\s+)?import\s+([A-Za-z_][\w.]*)", re.M)
TYPE_RE = re.compile(
    r"^(?:@\w+\s+)*(?:public |private |internal |fileprivate |final |indirect )*"
    r"(struct|class|enum|extension|protocol|actor)\s+([A-Za-z_][\w.]*)"
)
MEMBER_RE = re.compile(
    r"^    (?:@\w+\s+)*(?:public |private |internal |fileprivate |final |override |"
    r"static |class |nonisolated |lazy |weak |unowned |@\w+ )*"
    r"(?:var|let|func)\s+([A-Za-z_][\w]*)"
)


def swift_files(root: Path) -> list[str]:
    try:
        return subprocess.run(
            ["git", "-C", str(root), "ls-files", "*.swift"],
            capture_output=True, text=True, check=True,
        ).stdout.split()
    except subprocess.CalledProcessError:
        return [p.relative_to(root).as_posix() for p in root.rglob("*.swift")]


def rule_violations(rel: str, text: str) -> list[str]:
    """返回该文件违反的规则名（只判 import 方向那五条）。"""
    imports = set(IMPORT_RE.findall(text))
    bad = []
    if rel.startswith("Core/"):
        if imports & {"SwiftUI", "AppKit"}:
            bad.append("R1-Core 碰 UI：" + ",".join(sorted(imports & {"SwiftUI", "AppKit"})))
    if rel.startswith("Platform/"):
        if imports & set(HOST_MODULES):
            bad.append("R2-Platform 依赖宿主")
    if rel.startswith("CLI/"):
        if "DoyahStudioApp" in imports:
            bad.append("R3-CLI 依赖 App")
    if "/Views/" in rel or rel.startswith("App/Views/"):
        if imports & set(DRIVERS):
            bad.append("R4-视图碰驱动：" + ",".join(sorted(imports & set(DRIVERS))))
    if rel.startswith("Plugins/") and "/Sources/" in rel:
        if imports & set(HOST_MODULES):
            bad.append("R5-插件逻辑依赖宿主")
    return bad


def member_counts(rel: str, text: str) -> dict[str, int]:
    """按文件统计：每个类型的成员数（近似：顶层声明下的 4 空格成员）。"""
    out, current = {}, None
    for line in text.splitlines():
        m = TYPE_RE.match(line)
        if m:
            current = m.group(2)
            out.setdefault(current, 0)
            continue
        if current and MEMBER_RE.match(line):
            out[current] += 1
    return out


def scan(root: Path) -> dict:
    imports_bad, members, types_per_file = {}, {}, {}
    for rel in swift_files(root):
        if rel.startswith(("Tests/", "TestsUISnapshot/", "TestsPlatform/", "Vendor/")):
            continue
        try:
            text = (root / rel).read_text(errors="ignore")
        except OSError:
            continue
        for v in rule_violations(rel, text):
            imports_bad[f"{rel}::{v.split('：')[0].split(' ')[0]}"] = v
        for name, count in member_counts(rel, text).items():
            if count > 0:
                members[f"{rel}::{name}"] = count
        n = sum(
            1 for line in text.splitlines()
            if not line.startswith((" ", "\t")) and TYPE_RE.match(line)
        )
        types_per_file[rel] = n
    return {"imports": imports_bad, "members": members, "typesPerFile": types_per_file}


def load_baseline() -> dict:
    if BASELINE.exists():
        data = json.loads(BASELINE.read_text())
        return {k: data.get(k, {}) for k in ("imports", "members", "typesPerFile")}
    return {"imports": {}, "members": {}, "typesPerFile": {}}


def main(argv: list[str]) -> int:
    if "--write-baseline" in argv:
        if "--confirm" not in argv:
            print("拒绝：重写基线必须显式带 --confirm")
            return 2
        now = scan(ROOT)
        BASELINE.write_text(json.dumps(
            {k: dict(sorted(v.items())) for k, v in now.items()},
            ensure_ascii=False, indent=1, sort_keys=True,
        ) + "\n")
        print(f"基线已写入 {BASELINE.relative_to(ROOT)}："
              f"存量违规 {len(now['imports'])} 处 · 类型 {len(now['members'])} 个")
        return 0

    now, base = scan(ROOT), load_baseline()
    report_only = "--report" in argv
    bad: list[str] = []

    for key, why in now["imports"].items():
        if key not in base["imports"]:
            bad.append(f"[import] {why}  {key.split('::')[0]}")
    for key, value in now["members"].items():
        allowed = max(LIMIT_MEMBERS, base["members"].get(key, LIMIT_MEMBERS))
        if value > allowed:
            bad.append(f"[members] {value} 个成员 > 允许 {allowed}  {key}")
    for key, value in now["typesPerFile"].items():
        allowed = max(LIMIT_TYPES_PER_FILE, base["typesPerFile"].get(key, LIMIT_TYPES_PER_FILE))
        if value > allowed:
            bad.append(f"[types] {value} 个顶层类型 > 允许 {allowed}  {key}")

    print(f"扫描完成：import 违规存量 {len(now['imports'])} 处 · "
          f"类型 {len(now['members'])} 个 · 文件 {len(now['typesPerFile'])} 个")

    if report_only:
        print("\n-- 成员数最多的 8 个类型 --")
        for k, v in sorted(now["members"].items(), key=lambda kv: -kv[1])[:8]:
            print(f"  {v:5}  {k}")
        print("\n-- 顶层类型最多的 5 个文件 --")
        for k, v in sorted(now["typesPerFile"].items(), key=lambda kv: -kv[1])[:5]:
            print(f"  {v:5}  {k}")
        return 0

    if not bad:
        print("绿：没有新增跨层依赖，也没有类型超过成员上限或基线")
        return 0

    print(f"\n红：{len(bad)} 处")
    for line in bad[:40]:
        print("  " + line)
    if len(bad) > 40:
        print(f"  …另有 {len(bad) - 40} 处")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
