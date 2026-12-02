#!/usr/bin/env python3
"""动作路由：一份最小清单，定义有限个动作，每个动作对应「必读什么 + 必跑什么」。

主人 2026-11-05 的口径：
  「应该有总入口，总入口维护最小清单，清单里定义几个有限动作：无论 Agent 做什么操作都会触发，
   然后找到对应的操作，去读取该操作对应的规则。」

它解决的问题：规则散在规范、书内 §7、技能里，靠会话记忆守不住（今天连续踩了三次）。
做法：把「动作 → 规则 + 判据」做成一张可执行的表，谁都能查、钩子也能跑。

## 三层触发（诚实边界）

1. **可执行入口（本文件）**：`--list` 看清单；`--for <动作>` 查该动作要读什么、要跑什么；
   `--changed` 按本次改动推断动作；`--check` 直接跑对应判据。
2. **硬钩子（不依赖记忆）**：`.git/hooks/pre-commit` 在提交时自动跑 `--changed --check --fast`，
   改了文档就跑文档门禁，改了判据就跑判据自检，动了版本号就跑步进规则。
3. **不可捕获的部分**：只读浏览、思考、查资料这些动作 **没有钩子可挂**，只能靠调用方（Agent）
   在开工时主动跑 `--for`。所以「无论做什么都触发」在仓内只能做到「一切**写操作**都触发」。

用法：
  python3 Scripts/action-router.py --list
  python3 Scripts/action-router.py --for 改平台详设
  python3 Scripts/action-router.py --changed            # 看本次改动命中哪些动作
  python3 Scripts/action-router.py --changed --check     # 真跑（--fast 只跑轻判据）
  python3 Scripts/action-router.py --self-test
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PY = sys.executable or "python3"

# ── 最小清单：动作是有限闭集，新增动作必须同时给出判据（否则等于没规则）──
# 口径（2026-11-05 主人纠）：三书一单 = 需求规格 + 概要设计 + 详细设计（平台多本）+ 任务清单（2026-11-09 能力规划书并入需求规格书），
# 平台详设是「四书」里的详细设计，**不是另一个动作**；版本步进也是改文档的副产品，不单列。
ACTIONS: dict[str, dict] = {
    "改文档": {
        "read": [
            "AGENTS.md 开头四条红线（括号里是条号）",
            "Docs/通用开发规范.md 第2条（规则分两册）· 第14条（文档改动必过门禁）· 第九章附则（版本与生效）",
            "Docs/通用开发规范.md 第25条「端详设从本族基准派生，不各写一本」（动平台详设时）",
        ],
        "checks": [
            ("check-doc-versions.py", []),
            ("check-doc-tables.py", []),
            ("check-doc-numbers.py", []),
            ("check-doc-invariants.py", []),
            ("check-rule-schema.py", []),
            ("check-doc-layout.py", []),
            ("check-plan-coverage.py", []),
            ("check-agents-index.py", []),
            ("check-platform-derivation.py", ["--changed"]),
            ("gen-req-index.py", ["--check"]),
        ],
    },
    "改判据脚本": {
        "read": ["Docs/通用开发规范.md 第7、8、9条（覆盖范围 / 必红负例 / 独立验收层）"],
        "checks": [("check-doc-numbers.py", [])],
    },
    "改代码": {
        "read": [
            "AGENTS.md 开头四条红线（括号里是条号）",
            "新增菜单项时必须同批登记 Core/MenuLocalization.swift 的 menuKeys，并跑全量 swift test（禁只跑 --filter）",
        ],
        "checks": [("__swift_test__", [])],
    },
    "改前端": {
        "read": ["Platform/windows/App/src 的测试约定（视图要带 mount 用例）"],
        "checks": [("__npm_test__", [])],
    },
    "动凭据或用户数据": {
        "read": ["AGENTS.md 第47条（公开仓不留凭据 / 内网地址 / 个人内容）"],
        "checks": [("check-no-user-data.py", [])],
    },
    "推送": {
        "read": ["AGENTS.md 开头四条红线 · 第63条（说完成必须附命令输出）"],
        "checks": [("__verify_all__", [])],
    },
}

HEAVY = {"__swift_test__", "__npm_test__", "__verify_all__"}

# ── 动作 → 条文检索（2026-12-02）────────────────────────────────────────────
# 问题：85 条不能整册塞给 Agent；它真正需要的是「这一刻该加载哪几条」。
# 做法：条文已挂「归属环节」（rule-sections.json 的 27 个 ID），把动作映射到环节，
#       再叠加少量「全局」条（按标题匹配，标题不漂）。检索键全部来自规范自身，
#       不另维护一套分类 —— 两套分类一定会漂，漂了就是第二套规矩。
RULE_BOOK_EXPECT = {"Docs/通用开发规范.md": 85, "Docs/项目管理规范.md": 40}
SECTIONS_FILE = "Scripts/rule-sections.json"

STAGES_BY_ACTION: dict[str, list[str]] = {
    "改文档": ["A1", "A2", "A3", "A4", "E1", "F4"],
    "改判据脚本": ["C1", "C3"],
    "改代码": ["B1", "B2", "B6", "C1", "C4"],
    "改前端": ["B1", "B6", "C1", "C2", "F4"],
    "动凭据或用户数据": ["B4", "C5", "F1"],
    "推送": ["B2", "C3", "E2"],
}

# 路径 → 环节收窄：改需求书和改一单，该加载的不是同一批条文。
# 命中多条取并集；一条都不命中 ⇒ 退回动作级环节（宁多勿漏）。
STAGES_BY_PATH: list[tuple[str, list[str]]] = [
    (r"Docs/.*需求规格.*\.md$", ["A1", "A2"]),
    (r"Docs/.*概要设计.*\.md$", ["A2", "B6"]),
    (r"Docs/.*详细设计.*\.md$", ["A2", "B6"]),
    (r"Docs/.*任务清单.*\.md$", ["A3", "C3"]),
    (r"^(AGENTS\.md|Docs/.*规范.*\.md)$", ["A1", "A2"]),
    (r"^Scripts/.*\.(py|sh)$", ["C1", "C3"]),
    (r"^Tests/.*\.swift$", ["C1"]),
    (r"^App/.*\.swift$", ["B1", "C2"]),
    (r"^Core/.*Agent[^/]*\.swift$", ["B1", "B4", "B6", "F1"]),
    (r"^App/Resources/|\.secrets|credentials", ["B4", "C5"]),
]

# 全局条（归属环节=全局）里，哪些动作必须额外加载 —— 按标题片段匹配
GLOBAL_BY_ACTION: dict[str, list[str]] = {
    "改文档": ["本规范的效力与范围", "版本与生效"],
    "改判据脚本": ["判据必须声明覆盖范围", "必须判红", "独立验收层"],
    "改代码": ["不擅自改外部状态"],
    "改前端": ["不弹窗要授权"],
    "动凭据或用户数据": ["不弹窗要授权", "不擅自改外部状态"],
    "推送": ["报数报「还剩多少」", "版本与生效"],
}


def load_sections() -> dict[str, dict]:
    """环节 ID → {阶段, 名称, 出口}；读不到就返回空（检索降级为只按动作给索引）。"""
    p = ROOT / SECTIONS_FILE
    if not p.exists():
        return {}
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
    except Exception:
        return {}
    return {s["id"]: s for s in data.get("环节", []) if s.get("id")}


def load_rule_index() -> list[dict]:
    """解析两册条文 → [{book, no, title, stage, checks}]。条数对不上由 self_test 判红。"""
    import re as _re
    out: list[dict] = []
    for book in RULE_BOOK_EXPECT:
        p = ROOT / book
        if not p.exists():
            continue
        text = p.read_text(encoding="utf-8")
        blocks = _re.split(r"(?m)^第([一二三四五六七八九十百零〇0-9]+)条【([^】]+)】", text)
        for i in range(1, len(blocks), 3):
            no, title, body = blocks[i], blocks[i + 1], blocks[i + 2]
            m = _re.search(r"（八）\*\*归属环节\*\*：\s*([A-Z][0-9]|全局)", body)
            cmds = sorted(set(_re.findall(r"(check-[a-z0-9-]+\.py)", body)))
            out.append({"book": book, "no": no, "title": title,
                        "stage": m.group(1) if m else "", "checks": cmds})
    return out


def ack_file(session: str) -> Path:
    return ROOT / ".build" / "rule-load" / f"{session}.json"


def do_ack(session: str, paths: list[str]) -> Path:
    """记一条「已加载过这些条文」的留痕（工具层钩子在写文件前调 --gate，写完调 --ack）。"""
    from datetime import datetime
    stages = stages_for_paths(paths) or []
    data = {"session": session, "at": datetime.now().isoformat(timespec="seconds"),
            "paths": paths, "stages": stages}
    p = ack_file(session)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    return p


def gate_missing(session: str, paths: list[str]) -> list[str]:
    """本次路径涉及的环节，有多少没在留痕里；空 = 放行。"""
    need = set(stages_for_paths(paths) or [])
    p = ack_file(session)
    if not p.exists():
        return sorted(need) if need else []
    try:
        have = set(json.loads(p.read_text(encoding="utf-8")).get("stages", []))
    except Exception:
        return sorted(need) if need else []
    return sorted(need - have)


def render_gate(session: str, paths: list[str]) -> list[str]:
    """钩子用：把「动手前该读的那几条」直接当成错误内容返回，模型读了才会继续。"""
    acts = actions_for(paths)
    narrow = stages_for_paths(paths)
    out = [f"❌ 动手前没加载规范条文（会话 {session}；目标 {len(paths)} 个路径）",
           "   先读下面这些，读完跑一次 `--ack` 留痕，再动手："]
    for act in acts:
        sub = [p for p in paths if act in actions_for([p])]
        out += render_rules(act, brief=False, stages=stages_for_paths(sub) or narrow)
    return out


def stages_for_paths(paths: list[str]) -> list[str] | None:
    """改动路径 → 收窄后的环节（并集）；没有一条规则命中 ⇒ None（调用方退回动作级）。"""
    hit: list[str] = []
    for p in paths:
        for pat, stages in STAGES_BY_PATH:
            if re.search(pat, p):
                for s in stages:
                    if s not in hit:
                        hit.append(s)
    return hit or None


def rules_for_action(action: str, index: list[dict] | None = None,
                     stages: list[str] | None = None) -> list[dict]:
    """动作 → 该加载的条文；给了 stages 就按它收窄（路径级检索比动作级更准）。"""
    index = index if index is not None else load_rule_index()
    want = set(stages if stages is not None else STAGES_BY_ACTION.get(action, []))
    hints = GLOBAL_BY_ACTION.get(action, [])
    hits: list[dict] = []
    seen: set[str] = set()
    for r in index:
        key = f"{r['book']}#{r['no']}"
        if r["stage"] in want:
            if key not in seen:
                seen.add(key)
                hits.append(r)
        elif r["stage"] == "全局" and any(h in r["title"] for h in hints):
            if key not in seen:
                seen.add(key)
                hits.append(r)
    return hits


def render_rules(action: str, brief: bool = False,
                 stages: list[str] | None = None) -> list[str]:
    """渲染成可直接读的清单：按阶段分组，条号 + 标题 + 判据命令。"""
    sections = load_sections()
    hits = rules_for_action(action, stages=stages)
    stages_used = stages if stages is not None else STAGES_BY_ACTION.get(action, [])
    if not hits:
        return [f"  ⚠️ 本条动作没有检索到任何条文（环节 {stages_used or '未定义'}）—— 检索表坏了，先修 action-router"]
    by_stage: dict[str, list[dict]] = {}
    for r in hits:
        phase = sections.get(r["stage"], {}).get("阶段", "全局" if r["stage"] == "全局" else "未标注")
        by_stage.setdefault(phase, []).append(r)
    lines = [f"\n  ── 这次该加载的条文（{len(hits)} 条；环节 {'/'.join(stages_used or []) or '无'}）──"]
    book_tag = {"Docs/通用开发规范.md": "通用", "Docs/项目管理规范.md": "项目"}
    for phase in ["全局", "规划", "实现", "验证", "交付", "协作", "运行", "未标注"]:
        rows = by_stage.get(phase)
        if not rows:
            continue
        lines.append(f"  【{phase}】")
        for r in rows:
            st = r["stage"]
            name = sections.get(st, {}).get("名称", "")
            tag = book_tag.get(r["book"], "?")
            head = f"    〔{tag}〕第{r['no']}条【{r['title']}】"
            if not brief:
                tail = f" — 环节 {st}{('·' + name) if name else ''}"
                if r["checks"]:
                    tail += f" · 判据：{'、'.join(r['checks'])}"
                head += tail
            lines.append(head)
    if not brief:
        lines.append("  （加载后逐条对照本次改动；判不了/做不到的写进提交信息，别沉默）")
    return lines


# ── 改动路径 → 动作（判据：一条改动可命中多个动作，宁多勿漏）──
ROUTES: list[tuple[str, str]] = [
    (r"^Docs/.*\.md$", "改文档"),
    (r"^AGENTS\.md$|^Docs/通用开发规范\.md$|^Docs/项目管理规范\.md$", "改文档"),
    # 2026-11-16：待拍板队列（Q 号表）迁到过程件，它仍属「改文档」——否则改 Q 行不触发文档判据，
    # 实测后果：`文档改动必过门禁` 的负例从「红」退化成「绿」（失灵）。
    (r"^\.agent/pending-agenda\.md$", "改文档"),
    (r"^Scripts/.*\.(py|sh)$|^Scripts/hooks/", "改判据脚本"),
    (r"\.swift$", "改代码"),
    (r"^Platform/windows/App/src/.*\.(vue|ts)$", "改前端"),
    (r"^App/Resources/|\.secrets|credentials", "动凭据或用户数据"),
]


def _unquote(path: str) -> str:
    """把 git 的 quoted path（"Docs/\344\272\247..."）解回 UTF-8。"""
    if not (path.startswith('"') and path.endswith('"')):
        return path
    body = path[1:-1].encode("latin-1", "backslashreplace").decode("unicode_escape")
    return body.encode("latin-1", "ignore").decode("utf-8", "ignore") or path


def actions_for(paths: list[str]) -> list[str]:
    """改动文件 → 命中动作（保序去重）。"""
    import re
    paths = [_unquote(p) for p in paths]
    hit: list[str] = []
    for p in paths:
        for pat, act in ROUTES:
            if re.search(pat, p) and act not in hit:
                hit.append(act)
    # 文档改动天然包含「改版本号」的嫌疑：交给 check-doc-versions 自己判（它只在真跳段时红）
    return hit


def parse_porcelain(raw: str) -> list[str]:
    """`git status --porcelain -z` 的输出 → 路径列表（暂存 + 未暂存 + 未跟踪，改名取新名）。

    为什么不用 `git diff --cached`：2026-11-10 实测的洞 —— 只要暂存区**有任何**改动，
    原实现就再也不看工作区，于是「暂存两个脚本 + 未暂存整本文档」这种最常见的混合改动
    只推断出「改判据脚本」，文档那 10 条必跑判据一条都没跑（注入重复 Q37 仍 rc=0）。
    """
    parts = [x for x in raw.split("\0") if x]
    out: list[str] = []
    skip_next = False
    for part in parts:
        if skip_next:                      # 改名条目：下一段是旧路径，丢掉
            skip_next = False
            continue
        if len(part) < 4:
            continue
        status, path = part[:2], part[3:]
        out.append(_unquote(path))
        if status[0] in ("R", "C") or status[1] in ("R", "C"):
            skip_next = True
    return out


def changed_paths(base: str | None) -> list[str]:
    """本次改动涉及的全部路径：暂存 ∪ 未暂存 ∪ 未跟踪（`base` 给了就只算与该提交的差）。

    `-c core.quotepath=false` 与 `-z`：中文文件名否则会被转义成 `"Docs/Doyah\\344..."`，
    路由正则全部落空 —— 本仓绝大多数文档都是中文名，这个坑会让总入口对它们完全不触发。
    """
    common = ["git", "-c", "core.quotepath=false"]
    if base:
        out = subprocess.run(common + ["diff", "--name-only", base], cwd=ROOT, capture_output=True, text=True)
        tracked = [_unquote(l) for l in out.stdout.splitlines() if l.strip()]
        u = subprocess.run(common + ["ls-files", "--others", "--exclude-standard", "-z"],
                           cwd=ROOT, capture_output=True, text=True)
        untracked = [_unquote(x) for x in u.stdout.split("\0") if x]
        return list(dict.fromkeys(tracked + untracked))
    out = subprocess.run(common + ["status", "--porcelain", "-z", "--untracked-files=all"],
                         cwd=ROOT, capture_output=True, text=True)
    return list(dict.fromkeys(parse_porcelain(out.stdout)))


def run_check(script: str, extra: list[str], fast: bool) -> tuple[bool, str]:
    if script in HEAVY:
        if fast:
            return True, f"⏭️  {script}（重判据，提交钩子不跑；推送前手动跑）"
        cmd = {"__swift_test__": ["swift", "test"],
               "__npm_test__": ["npm", "--prefix", "Platform/windows/App", "test"],
               "__verify_all__": ["bash", "Scripts/verify-all.sh"]}[script]
        out = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
        return out.returncode == 0, f"{'✅' if out.returncode == 0 else '❌'} {' '.join(cmd)}"
    cmd = [PY, f"Scripts/{script}", *extra]
    out = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True)
    ok = out.returncode == 0
    tail = (out.stdout or out.stderr).strip().splitlines()
    detail = tail[-1][:110] if tail else ""
    return ok, f"{'✅' if ok else '❌'} {script} {' '.join(extra)} {detail}".strip()


RULE_BOOKS = ("Docs/通用开发规范.md", "Docs/项目管理规范.md")
TRACE_RE = re.compile(r"第\s*[一二三四五六七八九十百零〇0-9]+\s*条\s*[：:]\s*(新增|修改|废止)")
NOCHANGE_RE = re.compile(r"条文无改动")
REPLACE_RE = re.compile(r"被第\s*[一二三四五六七八九十百零〇0-9]+\s*条\s*替代")


def rule_change_trace(paths: list[str], message: str) -> list[str]:
    """规范留痕（通用册第 6 条 · 判据的机判那一半）。

    改了规范就必须在提交信息里写「第N条：新增 / 修改 / 废止 + 理由」；
    写「废止」还必须有「被第N条替代」。只改错字、改表格、只动版本行时，写「条文无改动」即可。
    为什么必须机判：这是唯一能机判「谁改了什么」的地方 —— 人判要读完 diff，等于没有。
    """
    if not any(b in p for p in paths for b in RULE_BOOKS):
        return []
    if NOCHANGE_RE.search(message):
        return []
    hits = [m.group(1) for m in TRACE_RE.finditer(message)]
    out: list[str] = []
    if not hits:
        out.append("改了规范，但提交信息里没有「第N条：新增 / 修改 / 废止 + 理由」"
                   "（只改错字或表格时写「条文无改动」）—— 第 6 条要求留痕")
    if "废止" in hits and not REPLACE_RE.search(message):
        out.append("提交信息写了「废止」，但没写「被第N条替代」—— 废止必须指向替代条")
    return out


def self_test() -> int:
    cases = [
        (["Docs/Doyah产品详细设计说明书-Linux.md"], ["改文档"]),
        (["Docs/Doyah产品需求规格说明书.md"], ["改文档"]),
        (["AGENTS.md"], ["改文档"]),
        (["Scripts/check-doc-versions.py"], ["改判据脚本"]),
        (["App/DoyahStudioCommands.swift"], ["改代码"]),
        (["Platform/windows/App/src/views/DatabaseView.vue"], ["改前端"]),
        (["Platform/linux/README.md"], []),
        (['"Docs/Doyah\\344\\272\\247\\345\\223\\201\\350\\257\\246\\346\\230\\216.md"'], ["改文档"]),
    ]
    bad = 0
    for paths, expect in cases:
        got = actions_for(paths)
        ok = got == expect
        print(("  ✓ " if ok else "  ✗ ") + f"{paths[0]} → {got or '（无动作）'}（应 {expect or '（无动作）'}）")
        bad += 0 if ok else 1
    # 本次修的洞：只改暂存区时不能丢工作区改动。用固定串验解析（不依赖真仓库状态）
    probe = ("M  Scripts/check-doc-versions.py\0"
             " M Docs/通用开发规范.md\0"
             "R  Scripts/doc_index.py\0Scripts/archive/doc_index.py\0"
             "?? Docs/new-note.md\0")
    parsed = parse_porcelain(probe)
    expect_paths = ["Scripts/check-doc-versions.py", "Docs/通用开发规范.md",
                    "Scripts/doc_index.py", "Docs/new-note.md"]
    ok = parsed == expect_paths
    print(("  ✓ " if ok else "  ✗ ") + f"porcelain 解析（暂存+未暂存+改名+未跟踪）→ {parsed}")
    bad += 0 if ok else 1
    mixed = actions_for(["Scripts/check-doc-versions.py", "Docs/通用开发规范.md"])
    ok = sorted(mixed) == sorted(["改文档", "改判据脚本"])   # 顺序随 ROUTES，判定只看集合
    print(("  ✓ " if ok else "  ✗ ") + f"脚本+文档混合改动 → {mixed}（应两个动作都命中）")
    bad += 0 if ok else 1
    # ── 条文检索（2026-12-02）：覆盖范围 = 解析完整性 + 映射合法性；判不了条文内容对错 ──
    index = load_rule_index()
    for book, expect in RULE_BOOK_EXPECT.items():
        got = sum(1 for r in index if r["book"] == book)
        ok = got == expect
        print(("  ✓ " if ok else "  ✗ ") + f"条文解析 {book.rsplit('/', 1)[-1]} → {got} 条（应 {expect}）")
        bad += 0 if ok else 1
    orphan = [f"第{r['no']}条" for r in index if not r["stage"]]
    print(("  ✓ " if not orphan else "  ✗ ") + f"每条都解析得出环节（解析不出：{orphan[:3] or '无'}）")
    bad += 0 if not orphan else 1
    sections = load_sections()
    unknown = sorted({s for v in STAGES_BY_ACTION.values() for s in v} - set(sections))
    print(("  ✓ " if not unknown else "  ✗ ") + f"动作映射的环节都在 rule-sections.json 里（未知：{unknown or '无'}）")
    bad += 0 if not unknown else 1
    for name in ACTIONS:
        n = len(rules_for_action(name, index))
        ok = n >= 3
        print(("  ✓ " if ok else "  ✗ ") + f"检索：{name} → {n} 条（应 ≥3）")
        bad += 0 if ok else 1
    # 负例①：环节表清空 ⇒ 该动作必须一条都检索不到（否则说明是「碰巧命中」而不是按环节命中）
    saved = STAGES_BY_ACTION.get("改代码")
    STAGES_BY_ACTION["改代码"] = []
    neg1 = [r for r in rules_for_action("改代码", index) if r["stage"] != "全局"]
    STAGES_BY_ACTION["改代码"] = saved or []
    ok = not neg1
    print(("  ✓ " if ok else "  ✗ ") + f"负例：清空环节映射 ⇒ 环节命中 {len(neg1)} 条（应 0；全局条不受环节影响）")
    bad += 0 if ok else 1
    # 负例②：全局提示写成不存在的标题 ⇒ 不得凭空捞到全局条
    saved_g = GLOBAL_BY_ACTION.get("改代码")
    GLOBAL_BY_ACTION["改代码"] = ["这条标题根本不存在"]
    neg2 = [r for r in rules_for_action("改代码", index) if r["stage"] == "全局"]
    GLOBAL_BY_ACTION["改代码"] = saved_g or []
    ok = not neg2
    print(("  ✓ " if ok else "  ✗ ") + f"负例：全局提示失效 ⇒ 全局条 {len(neg2)} 条（应 0）")
    bad += 0 if ok else 1
    # 路径收窄：改一单 ≠ 改需求书，两边命中集合必须不同，且都不能是超集（说明没收到）
    n_task = stages_for_paths(["Docs/Doyah产品开发计划任务清单-macOS.md"])
    n_req = stages_for_paths(["Docs/Doyah产品需求规格说明书.md"])
    ok = bool(n_task and n_req and "C3" in n_task and "A1" in n_req and "C3" not in n_req)
    print(("  ✓ " if ok else "  ✗ ") + f"路径收窄：一单→{n_task} / 需求书→{n_req}（应各自只含本类环节）")
    bad += 0 if ok else 1
    # 负例：无关路径不得收窄（必须回落动作级，否则会把该读的条文收没了）
    ok = stages_for_paths(["Platform/linux/README.md"]) is None
    print(("  ✓ " if ok else "  ✗ ") + "负例：无关路径 ⇒ 不收窄（回落动作级）")
    bad += 0 if ok else 1
    # 工具层门：没留痕必须判红，留痕后放行（这条就是「钩子逼它先读」的判据）
    tmp_sess = "__selftest__"
    probe_paths = ["Core/AgentLoop.swift"]
    f_ack = ack_file(tmp_sess)
    if f_ack.exists():
        f_ack.unlink()
    miss0 = gate_missing(tmp_sess, probe_paths)
    do_ack(tmp_sess, probe_paths)
    miss1 = gate_missing(tmp_sess, probe_paths)
    ack_file(tmp_sess).unlink(missing_ok=True)
    ok = bool(miss0) and not miss1
    print(("  ✓ " if ok else "  ✗ ") + f"门禁：未留痕判红（缺 {miss0}）→ 留痕后放行（缺 {miss1}）")
    bad += 0 if ok else 1
    checks_added = 2 + 1 + 1 + len(ACTIONS) + 2 + 2 + 1
    # 负例：清单里的动作都必须有判据，否则「有规则无判据」
    empty = [n for n, a in ACTIONS.items() if not a["checks"]]
    print(("  ✓ " if not empty else "  ✗ ") + f"每个动作都有判据（空判据动作：{empty or '无'}）")
    bad += 0 if not empty else 1
    # 留痕判据（通用册第 6 条）：改规范必须写「第N条：新增/修改/废止 + 理由」
    trace_cases = [
        ("改规范但没写留痕", ["Docs/通用开发规范.md"], "顺手改了措辞", 1),
        ("写了「第6条：修改」", ["Docs/通用开发规范.md"], "第6条：修改 —— 权限矩阵补 Agent 只许提案", 0),
        ("写「废止」不给替代条", ["Docs/通用开发规范.md"], "第30条：废止 —— 与第18条重复", 1),
        ("废止并给替代条", ["Docs/通用开发规范.md"], "第30条：废止 —— 被第18条替代", 0),
        ("只改错字（条文无改动）", ["Docs/通用开发规范.md"], "错字修正（条文无改动）", 0),
        ("没动规范", ["Core/AgentLoop.swift"], "随便改代码", 0),
    ]
    for name, paths, msg, want in trace_cases:
        got = len(rule_change_trace(paths, msg))
        ok = got == want
        print(("  ✓ " if ok else "  ✗ ") + f"留痕：{name} ⇒ {got} 处（应 {want}）")
        bad += 0 if ok else 1
    total = len(cases) + 3 + checks_added + len(trace_cases)
    print(f"自检{'通过' if not bad else '失败'}（{total-bad}/{total}）")
    return 0 if not bad else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--list", action="store_true", help="打印最小清单")
    ap.add_argument("--for", dest="action", help="查某个动作要读什么、要跑什么")
    ap.add_argument("--changed", action="store_true", help="按本次改动推断命中动作")
    ap.add_argument("--check", action="store_true", help="跑对应判据")
    ap.add_argument("--fast", action="store_true", help="只跑轻判据（提交钩子用）")
    ap.add_argument("--brief", action="store_true", help="条文清单只给条号+标题（省上下文）")
    ap.add_argument("--base", help="与某个基线比较（默认暂存区，其次工作区）")
    ap.add_argument("--trace-check", metavar="MSG_FILE",
                    help="commit-msg 钩子用：按待提交信息判「改规范有没有留痕」")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--path", action="append", default=[],
                    help="目标路径（可多次）；工具层钩子在写文件前用它算该加载的条文")
    ap.add_argument("--ack", metavar="SESSION", help="留痕：记下本次会话已加载过这些条文")
    ap.add_argument("--gate", metavar="SESSION",
                    help="工具层钩子用：没留痕就返回该读的条文并判红（rc=1），留过才放行")
    args = ap.parse_args()

    if args.ack or args.gate:
        if not args.path:
            print("--ack / --gate 需要至少一个 --path")
            return 2
        session = args.ack or args.gate
        if args.ack:
            p = do_ack(args.ack, args.path)
            print(f"✓ 已留痕：{p.relative_to(ROOT)}（环节 {'/'.join(stages_for_paths(args.path) or []) or '—'}）")
            return 0
        missing = gate_missing(args.gate, args.path)
        if not missing:
            print(f"✓ 已加载过本次涉及的条文（会话 {session}）")
            return 0
        for line in render_gate(session, args.path):
            print(line)
        print(f"\n   缺环节：{'/'.join(missing)} ⇒ 未加载不许动手")
        return 1

    if args.self_test:
        return self_test()

    if args.trace_check:
        msg = Path(args.trace_check).read_text(encoding="utf-8", errors="replace")
        # core.quotepath=false：中文路径默认会被转义成 \351\200\232…，那样就认不出「改了规范」⇒ 假绿
        staged = subprocess.run(["git", "-c", "core.quotepath=false", "diff", "--cached", "--name-only"],
                                capture_output=True, text=True).stdout.split()
        bad_trace = rule_change_trace(staged, msg)
        for b in bad_trace:
            print(f"❌ 留痕：{b}")
        if bad_trace:
            return 1
        if any(b in s for s in staged for b in RULE_BOOKS):
            print("✓ 留痕：本次提交的规范改动有「第N条：新增/修改/废止 + 理由」")
        else:
            print("· 留痕：本次提交没动规范，免判")
        return 0

    if args.list or not (args.action or args.changed):
        print("动作清单（有限闭集；新增动作必须同时给判据）\n")
        index = load_rule_index()
        for name, spec in ACTIONS.items():
            heavy = "（重判据）" if any(s in HEAVY for s, _ in spec["checks"]) else ""
            n = len(rules_for_action(name, index))
            print(f"· {name}{heavy} —— 该加载 {n} 条条文")
            for r in spec["read"]:
                print(f"    必读：{r}")
            for s, extra in spec["checks"]:
                print(f"    必跑：{s} {' '.join(extra)}".rstrip())
        return 0

    if args.action:
        spec = ACTIONS.get(args.action)
        if not spec:
            print(f"未知动作：{args.action}（可用：{'、'.join(ACTIONS)}）")
            return 2
        print(f"动作：{args.action}")
        for r in spec["read"]:
            print(f"  必读：{r}")
        for s, extra in spec["checks"]:
            print(f"  必跑：{s} {' '.join(extra)}".rstrip())
        for line in render_rules(args.action, brief=args.brief):
            print(line)
        return 0

    paths = changed_paths(args.base)
    # 留痕不在这里判：pre-commit 阶段 git 还没写 COMMIT_EDITMSG（那里放的是上一条提交信息，读了会假绿）。
    # 留痕由 commit-msg 钩子传文件路径进来，走 --trace-check。
    trace_bad: list[str] = []
    acts = actions_for(paths)
    print(f"本次改动 {len(paths)} 个文件 ⇒ 命中动作：{'、'.join(acts) if acts else '（无需动作）'}")
    if trace_bad:
        for b in trace_bad:
            print(f"  ❌ 留痕：{b}")
        if args.check:
            return 1
    if not args.check:
        for act in acts:
            narrow = stages_for_paths([p for p in paths if act in actions_for([p])])
            if narrow:
                print(f"\n[{act}] 按路径收窄：{'/'.join(narrow)}")
            for line in render_rules(act, brief=args.brief, stages=narrow):
                print(line)
        return 0
    if len(acts) > 1:
        print(f"（改动同时落在 {len(acts)} 个动作上 ⇒ 每个动作的必跑判据**都要**跑；"
              f"同一脚本只跑一次）")
    failed = 0
    seen: set[tuple[str, tuple[str, ...]]] = set()
    for act in acts:
        narrow = stages_for_paths([p for p in paths if act in actions_for([p])])
        print(f"\n[{act}]" + (f" 按路径收窄：{'/'.join(narrow)}" if narrow else ""))
        for line in render_rules(act, brief=True, stages=narrow):
            print(line)
        for s, extra in ACTIONS[act]["checks"]:
            key = (s, tuple(extra))
            if key in seen:
                print(f"  ⏭️  {s}（本批已跑过，不重复）")
                continue
            seen.add(key)
            ok, msg = run_check(s, extra, args.fast)
            print("  " + msg)
            if not ok:
                failed += 1
    if failed:
        print(f"\n❌ {failed} 条判据未通过 —— 先修，别提交")
        return 1
    print("\n✅ 动作对应的判据全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
