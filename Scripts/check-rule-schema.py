#!/usr/bin/env python3
"""条文写法判据 —— 规范条文必须带齐六字段（是什么 / 不是什么 / 判据 / 负例 / 读数口径 / 归属）。

依据：Scripts/rule-schema.json（机读权威）+ 《通用开发规范》§4 首段（人读说明）。

覆盖范围（不许含糊）：
- 只验「字段在场」与「判据标了【机判】/【人判】」，**不验内容对不对**。
- 只扫两本规范：《通用开发规范》《项目管理规范》。三书一单的判据行不归本脚本（它们由各书判据行 + 各自脚本管）。
- 条文不许缺字段（存量与新增同一标准：缺字段条数必须为 0，任何一条缺即判红）。

判红三情形：
1) 条文「缺字段条数」比基线多 ⇒ 红（新条文不许裸奔，旧条文不许倒退）
2) 「六字段齐全条数」比基线少 ⇒ 红（有人把完整条文改回散文）
3) 解析到的条文总数低于基线 ⇒ 红（空跑防护：解析器坏了，不是规范变好了）

负例（--self-test 内固化）：一条缺「负例」字段的条文必须判红。
"""
# shared-surface：2026-11-10 主人令 —— 两侧共用判据；新增「单向引用」判据（通用条文不得引用项目规范，只能反过来），带正反两例

from __future__ import annotations

import json
import re
import subprocess
import sys
import pathlib
from pathlib import Path

ROOT = pathlib.Path(__file__).resolve().parent.parent
DOCS = ROOT / "Docs"
SCHEMA = ROOT / "Scripts" / "rule-schema.json"
BASELINE = ROOT / "Scripts" / "rule-schema-baseline.json"

# 单向引用（2026-11-10 人类主人令）：**通用规范条文不许引用项目规范**，只能反过来
# （项目规范可以写「见《通用开发规范》§X」）。理由：通用规范要能整体搬到另一个项目，
# 里面一旦出现「见《项目管理规范》§5」这种指回，搬过去就是悬空引用。
GENERIC_BOOK = "通用开发规范.md"
# 反向引用（通用册 → 项目册）的**可枚举形态**：书名、简称、见/详见+项目册、落点编号、以及「本仓有/无…判据物」这类项目事实断言（2026-11-18 实测漏掉前两种，补上）
PROJECT_REF = re.compile(r"《项目管理规范》|项目管理规范\s*§\s*\d|见\s*项目册|详见\s*项目册|本仓\s*(?:有|无)[^。；]{0,12}判据|本仓\s*两条")

# 条文点名的脚本必须存在（2026-11-10）：条文里写 `Scripts/xxx.py` 是「判据在哪」的唯一线索，
# 脚本删了而条文没改 ⇒ 判据静默悬空，到有人真去跑才发现。这里把悬空引用当场判红。
SCRIPT_REF = re.compile(r"(?:\./)?Scripts/([A-Za-z0-9_.\-]+\.(?:py|sh))")
SCRIPT_GONE = ("已删", "已移除", "已退场", "归档到", "搬走")   # 明确写了「已经没了」的行不算悬空


def dangling_scripts(text: str, schema: dict) -> list[str]:
    """条文里点名但文件不存在的脚本（空列表 = 没有悬空引用）。"""
    names = set(schema["字段"].keys())
    missing = []
    for title, body in split_clauses(text, names):
        for line in body.split("\n"):
            if any(k in line for k in SCRIPT_GONE):
                continue
            for m in SCRIPT_REF.finditer(line):
                if not (ROOT / "Scripts" / m.group(1)).exists():
                    missing.append(f"{title}⇒Scripts/{m.group(1)}")
    return missing


SECTION_IDS: set[str] = set()


def section_exits() -> list[str]:
    """归约的机器半边：每个环节必须有「出口」—— 一句话说清「拿到什么算完」。

    没有出口的环节 = 无法判断做完没有 = 新人走到这里只能靠猜（这正是「归约三句」要堵的洞）。
    """
    p = ROOT / "Scripts" / "rule-sections.json"
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return ["rule-sections.json 读不出来 —— 环节定义无从校验"]
    out = []
    for e in data.get("环节", []):
        sid = e.get("id", "?")
        exit_text = (e.get("出口") or "").strip()
        if len(exit_text) < 6:
            out.append(f"环节 {sid}（{e.get('名称','?')}）没有「出口」—— 走到这一步怎么算做完没说")
    if not data.get("环节"):
        out.append("rule-sections.json 里一个环节都没有")
    return out


def load_section_ids() -> set[str]:
    """从 Scripts/rule-sections.json 取合法环节 ID（含 `全局`）；文件缺失则返回空集 ⇒ 本校验跳过。"""
    p = ROOT / "Scripts" / "rule-sections.json"
    try:
        data = json.loads(p.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return set()
    return {e["id"] for e in data.get("环节", [])} | {"全局"}


def load_enforce() -> bool:
    """rule-sections.json 的 `enforce`：false=宽容期（缺字段不红），true=收紧（每条必须挂环节）。"""
    try:
        return bool(json.loads((ROOT / "Scripts" / "rule-sections.json").read_text(encoding="utf-8")).get("enforce"))
    except (OSError, ValueError):
        return False


def bad_sections(text: str, schema: dict) -> list[str]:
    """环节归属校验：取值必须合法；`enforce=true` 时每条都**必须**有归属环节。"""
    if not SECTION_IDS:
        return []
    names = set(schema["字段"].keys())
    strict = load_enforce()
    out = []
    for title, body in split_clauses(text, names):
        hits = [l for l in body.split("\n") if "**归属环节**" in l]
        if not hits:
            if strict:
                out.append(f"{title}⇒收紧期缺「归属环节」")
            continue
        value = hits[0].split("：", 1)[1].strip().strip("`").split()[0] if "：" in hits[0] else ""
        if value not in SECTION_IDS:
            out.append(f"{title}⇒归属环节「{value}」不在环节表里")
    return out


def load_book_structure() -> dict:
    """`rule-sections.json` 的 `章` 块：非环节章白名单 + 禁词 + 错位上限。缺则返回空字典 ⇒ 本节校验跳过。"""
    try:
        return json.loads((ROOT / "Scripts" / "rule-sections.json").read_text(encoding="utf-8")).get("章", {})
    except (OSError, ValueError):
        return {}


ENVS: dict[str, tuple[str, str]] = {}  # main() 里填；导入时也填一次，好让 --self-test 直接可用


def _load_envs() -> dict[str, tuple[str, str]]:
    path = ROOT / "Scripts" / "rule-sections.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    return {e["id"]: (e["阶段"], e["名称"]) for e in data["环节"]}


try:  # --self-test 走的是这条：不跑 main，也得有环节表
    ENVS = _load_envs()
except Exception:  # 环节表缺失时让 main 报错，别在导入期炸
    ENVS = {}


def _chapter_envs(title: str) -> set[str]:
    """章标题点名的环节集合。认三种写法：`B1` / `B1–B6` / 光秃秃一个组字母（`C、D、F` = 整组）。"""
    out: set[str] = set()
    for m in re.finditer(r"([A-F])\s*(\d)?\s*(?:[–\-~]\s*[A-F]?\s*(\d))?", title):
        letter, lo, hi = m.group(1), m.group(2), m.group(3)
        if lo and hi:
            out |= {f"{letter}{i}" for i in range(int(lo), int(hi) + 1)}
        elif lo:
            out.add(f"{letter}{lo}")
        else:
            out |= {i for i in SECTION_IDS if i.startswith(letter)}
    return out


def book_structure(text: str) -> list[str]:
    """**本书的章 = 开发阶段**（重构后的结构）：判三件，另记一个必须为 0 的读数。

    ① 每个 `## ` 章必须在 `章表` 里 —— 不在 ⇒ 红（不许随手新开一章）；
    ② 章名里出现禁词（补记/杂项/临时/其它/其他）⇒ 红；
    ③ 条文「归属环节」的所属阶段必须等于所在章的阶段（总纲 / Agent 权利义务 / 附则 三章要求「全局」），
       不等即记一条「错位」，上限 0 —— 重建后这个读数必须一直是 0。
    章表是唯一结构源，写 `Scripts/rule-sections.json` 的 `章` 块。
    """
    cfg = load_book_structure()
    if not cfg or not SECTION_IDS:
        return []
    table = cfg.get("章表") or {}
    banned = cfg.get("禁词", [])
    ceiling = int(cfg.get("错位上限", 0))
    phase_of = {sid: sec for sid, (sec, _name) in ENVS.items()}
    out: list[str] = []
    seen: set[str] = set()
    chapter = ""
    misplaced: list[str] = []
    for line in text.split("\n"):
        m = re.match(r"^## (.+)$", line)
        if m:
            chapter = m.group(1).strip()
            seen.add(chapter)
            if chapter not in table:
                out.append(f"章「{chapter}」不在章表里 —— 本书只有九章（章 = 开发阶段）；"
                           f"新开章必须先在 rule-sections.json 的章表登记，否则等于随手加章节")
            for word in banned:
                if word in chapter:
                    out.append(f"章「{chapter}」带禁用名「{word}」—— 章的命名是「阶段」，不是「补记」")
            continue
        em = re.match(r"^(?:（[一二三四五六七八九十]+）|- )\*\*归属环节\*\*[：:]\s*(\S+)", line.strip())
        if not em or not chapter:
            continue
        env = em.group(1)
        want = table.get(chapter)
        if want is None:
            continue
        if want in ("全局", "叙述"):
            if env != "全局":
                misplaced.append(f"章「{chapter}」是元规则章，条文却挂归属环节 {env}（应写「全局」）")
            continue
        if env == "全局":
            misplaced.append(f"章「{chapter}」是阶段章（{want}），条文却写「全局」—— 阶段条文必须挂具体环节")
            continue
        got = phase_of.get(env)
        if got is None:
            misplaced.append(f"条文归属环节「{env}」不在环节表里（章「{chapter}」）")
        elif got != want:
            misplaced.append(f"章「{chapter}」（{want}）里躺着挂 {env}（{got}）的条文")
    # 「章表登记了但正文没有」只在样本像一本真书时才判（自检用的是单章片段）
    for gone in (sorted(set(table) - seen) if len(seen) >= 5 else []):
        out.append(f"章表里登记了「{gone}」但正文没有这一章 —— 章表与正文必须同源")
    if misplaced:
        out.append(f"[错位] {len(misplaced)} 条：" + "；".join(misplaced[:6]))
        if len(misplaced) > ceiling:
            out.append(f"条文错位 {len(misplaced)} 条 > 上限 {ceiling} 条 —— 条文必须落进自己阶段的章")
    return out


# ── 「为什么」的写法（2026-11-25 主人令：黑名单换白名单形态 + 可核锚点）──────────────
# 由头只认四种形态；任何别的写法（「无事故由头」「常识而已」「众所周知」…）一律计欠账。
# 不枚举黑话：新说法长出来，它自然不匹配，不用每次加词。
WHY_FORMS: dict[str, re.Pattern[str]] = {
    # A 事故 / 变更点：「出处：2026-11-10 8409437a」或「2026-11-10 `8409437a`」—— 日期必须等于那条提交的日期
    "A": re.compile(r"^(?:出处[：:]\s*)?`?(?P<d>\d{4}-\d{2}-\d{2})`?\s+`?(?P<sha>[0-9a-f]{7,40})`?"),
    # B 人类主人原话：「人类主人 2026-11-25 原话 / 回忆 / 口述 / 说明：「…」」—— 必须有日期 + 引号里至少 8 字
    "B": re.compile(r"^(?:出处[：:]\s*)?人类主人[^「]{0,16}?(?P<d>\d{4}-\d{2}-\d{2})[^「]{0,24}?「(?P<q>[^」]{8,})」"),
    # C 常识项：「…由人类主人 2026-11-25 拍板为常识项（原话「…」）… 按《留条资格》的『有机判 / 真拦过事』一档成立」
    "C": re.compile(r"^(?:出处[：:].*?)?人类主人\s*(?P<d>\d{4}-\d{2}-\d{2})\s*拍板为常识项.*?「(?P<q>[^」]{4,})」.*?(有机判|真拦过事)"),
}
REPO_ROOT = Path(__file__).resolve().parent.parent
_SHA_CACHE: dict[str, str | None] = {}


def _git_commit_date(sha: str) -> str | None:
    """形态 A 的锚点：提交号必须真在本仓 git 里，并回它的提交日期（YYYY-MM-DD）。"""
    if sha in _SHA_CACHE:
        return _SHA_CACHE[sha]
    try:
        ok = subprocess.run(["git", "-C", str(REPO_ROOT), "cat-file", "-e", f"{sha}^{{commit}}"],
                            capture_output=True, text=True, timeout=10)
        if ok.returncode != 0:
            _SHA_CACHE[sha] = None
            return None
        out = subprocess.run(["git", "-C", str(REPO_ROOT), "log", "-1", "--format=%ad", "--date=short", sha],
                             capture_output=True, text=True, timeout=10)
        _SHA_CACHE[sha] = out.stdout.strip() or None
    except Exception:
        _SHA_CACHE[sha] = None
    return _SHA_CACHE[sha]


def why_form(val: str) -> tuple[str | None, str]:
    """由头落在哪种形态上；不落在任何一种 ⇒ (None, 原因)。"""
    for name, rx in WHY_FORMS.items():
        m = rx.search(val)
        if not m:
            continue
        if name == "A":
            real = _git_commit_date(m.group("sha"))
            if real is None:
                return None, "形态 A 的提交号在本仓 git 里不存在（编的号不算出处）"
            if real != m.group("d"):
                return None, f"形态 A 的日期与那条提交的日期不一致（提交是 {real}）"
        return name, ""
    if val.startswith("出处未记"):
        return None, "出处未记 —— 诚实标记，但按本条仍计欠账"
    return None, "不像四种允许形态（A 事故/变更点 · B 人类主人原话 · C 常识项 · D 出处未记）中的任何一种"


def _blank_why(body: str) -> bool:
    """「为什么」写了没有：字段不存在、内容过短、或**不落在允许的四种形态上** ⇒ 都算欠账。

    为什么从黑名单改成白名单形态（2026-11-25 主人令）：原实现只拦「出处未记」，
    把「出处：无事故由头」改一个字就绕过 —— 黑名单永远追得上新说法吗？追不上。
    现在只认形态，且形态必须带**可核锚点**（提交号真存在、日期与提交日期一致、
    引号原话有长度、常识项必须点明靠哪一档成立）——「编出处」比「不写出处」更难。
    """
    m = re.search(r"\*\*为什么\*\*[：:](.+)", body)
    if not m:
        return True
    val = m.group(1).strip()
    if len(val) < 8:
        return True
    name, _ = why_form(val)
    return name is None


def _blank_cap(body: str) -> bool:
    """「能力前提」同上：占位符不算答。"""
    m = re.search(r"\*\*能力前提\*\*[：:](.+)", body)
    if not m:
        return True
    val = m.group(1).strip()
    return len(val) < 6 or val.startswith("出处未记")


def clause_genre(text: str, schema: dict, book: str) -> tuple[list[str], list[str]]:
    """**条文体裁（七问）**：每条必须回答 `Why / What / How / Capability / Who / When`。

    六字段只管「是什么 + 怎么判」；缺的两问是：
    - **为什么**（Why）：这条是从哪件事上长出来的、不写会出什么事。没有它，条文就是无来由的检查项。
    - **能力前提**（Capability）：要什么工具 / 权限 / 环境，才守得住、才判得了。没有它，条文在拿不到那个能力的场合就是一句空话。

    判定用**计数棘轮**（存量欠账见 `rule-schema.json` 的 `体裁.棘轮`）：缺这两问的条文条数只许降。
    这样新条文缺字段会立刻让计数上升 ⇒ 判红；补一条老条文，基线跟着降一条。
    """
    genre = schema.get("体裁", {})
    ratchet = genre.get("棘轮", {})
    if not ratchet:
        return [], []
    names = set(schema["字段"].keys()) | {"为什么", "能力前提"}
    per_book = ratchet.get(book, {})
    why_floor = int(per_book.get("为什么基线", 0))
    cap_floor = int(per_book.get("能力前提基线", 0))
    total = missing_why = missing_cap = 0
    for _title, body in split_clauses(text, names, require_judge=False):
        if is_retired(body):
            continue
        total += 1
        if _blank_why(body):
            missing_why += 1
        if _blank_cap(body):
            missing_cap += 1
    out: list[str] = []
    if missing_why > why_floor:
        out.append(f"缺「为什么」的条文 {missing_why} 条 > 基线 {why_floor} 条 —— 新条文必须写清"
                   f"「这条是从哪件事上长出来的、不写会怎样」")
    if missing_cap > cap_floor:
        out.append(f"缺「能力前提」的条文 {missing_cap} 条 > 基线 {cap_floor} 条 —— 不写要什么工具/权限/环境，"
                   f"条文在拿不到那能力的场合就是空话")
    notes = [f"[欠账] 七问欠账：缺「为什么」{missing_why}/{total} 条、缺「能力前提」{missing_cap}/{total} 条（只许降）"]
    return out, notes


BARE_HINT = ("出处未记", "常识性要求", "常识要求", "常识而已")


def bare_clause(text: str, schema: dict, book: str) -> tuple[list[str], list[str]]:
    """**留条资格（第七条《留条资格：有由头 / 有机判 / 真拦过事》）**：一条规矩至少满足其一 —— 有真实由头 / 有机判 / 真拦过事。

    三无条（【人判】 + 由头写「出处未记 / 常识性」 + 没有「拦过事」标记）是册子变臃肿的来源：
    既不拦事、又判不了、还说不出它是从哪件事长出来的。用计数棘轮收（只许降）。
    """
    genre = schema.get("体裁", {})
    per_book = genre.get("棘轮", {}).get(book, {})
    if "留条资格基线" not in per_book:
        return [], []
    floor = int(per_book["留条资格基线"])
    bare: list[str] = []
    total = 0
    for title, body in split_clauses(text, set(schema["字段"].keys()) | {"为什么", "能力前提"}, require_judge=False):
        if is_retired(body):
            continue
        total += 1
        j = re.search(r"(?:（[一二三四五六七八九十]+）|-)\s*\*\*判据\*\*[：:]\s*(.+)", body)
        if j and "【机判】" in j.group(1):
            continue
        w = re.search(r"(?:（[一二三四五六七八九十]+）|-)\s*\*\*为什么\*\*[：:]\s*(.+)", body)
        wtxt = w.group(1) if w else ""
        has_origin = bool(wtxt.strip()) and not any(h in wtxt for h in BARE_HINT)
        if has_origin or "拦过事" in body:
            continue
        bare.append(title)
    out = []
    if len(bare) > floor:
        out.append(f"三无条（人判 + 无真由头 + 没拦过事）{len(bare)} 条 > 基线 {floor} 条 ⇒ "
                   f"新加的条至少要有一条：真实由头 / 机判 / 拦过事（第七条《留条资格：有由头 / 有机判 / 真拦过事》）；现行三无条："
                   + "、".join(bare[:6]) + ("…" if len(bare) > 6 else ""))
    notes = [f"[留条资格] 三无条 {len(bare)}/{total} 条（基线 {floor}，只许降）"]
    return out, notes


PREAMBLE_HEAD = re.compile(r"^##\s*序言\s*$", re.M)
# 序言里出现这些词，说明它开始写规矩了 —— 规矩只许写进「条」，序言只许叙述
PREAMBLE_SPEECH = re.compile(r"必须|不得|不许|禁止|判据|【机判】|【人判】|归属环节|第\s*[一二三四五六七八九十百零〇0-9]+\s*条")


def preamble_form(text: str, require: bool = True) -> tuple[list[str], list[str]]:
    """序言是叙述层：无条号、无判据、无负例 —— 但它也不许藏规矩。

    判据只查一件：序言正文里有没有规范语句（必须/不得/判据/第N条…）。
    有 ⇒ 红，理由是「规矩只许写进条里」—— 今天 §4.2 就是以 `**规矩**：` 躺在散文里、
    判据整整一年看不见它，这条判据就是防它复发。
    返回 (违规, 读数)。
    """
    m = PREAMBLE_HEAD.search(text)
    if not m:
        return [], (["[待建] 序言未建立：重建后启用本判（今天起它只是缺件读数，不判红）"] if require else [])
    rest = text[m.end():]
    nxt = re.search(r"^##\s", rest, re.M)
    body = rest[: nxt.start()] if nxt else rest
    hits = []
    for i, line in enumerate(body.split("\n"), 1):
        s = line.strip()
        if not s:
            continue
        for mm in PREAMBLE_SPEECH.finditer(s):
            hits.append(f"序言第 {i} 行出现规范语句「{mm.group(0)}」⇒ 规矩只许写进「条」，序言只许叙述：{s[:40]}")
            break
    return hits, []


def coverage_gap(text: str, schema: dict) -> list[str]:
    """写了【判据】却没声明「覆盖范围」的条文标题（铁律 13 的落地判据）。

    棘轮：数量记 `rule-schema-baseline.json` 的「覆盖范围缺」，**只许降不许升**。
    判不了：覆盖范围写得对不对（那是人判），只判「有没有写」。
    """
    fields = set(schema["字段"]) | {"覆盖范围"}
    gap, cur = [], None
    for ln in text.split("\n"):
        m = CLAUSE_RE.match(ln)
        # 「曾经的错指向」是挂在条文里的**注解**（踩坑记录），不是条文本身：它夹在六字段中间，
        # 会被当成一个块。按前缀排除，避免把注解算成「缺覆盖范围的条文」。
        if m and m.group("title") not in fields and not m.group("title").startswith("曾经的"):
            cur = {"title": m.group("title"), "has_cov": False, "fields": 0}
            gap.append(cur)
            continue
        if cur is not None:
            if "覆盖范围" in ln:
                cur["has_cov"] = True
            if re.match(r"^- \*\*(判据|负例|读数口径|不是什么|归属|归属环节|是什么)\*\*", ln):
                cur["fields"] += 1
    # 只算真条文：块内至少两个六字段才算。文档里的加粗注解（「曾经的错指向」）与流程步骤项不是条文
    return [b["title"] for b in gap if b["fields"] >= 2 and not b["has_cov"]]


def index_drift(text: str, schema: dict) -> list[str]:
    """§1.6 反向索引（环节 → 条文）与条文实际归属对账。

    索引表是手写的 ⇒ 加了条文忘改索引时，索引会静静落后。判「每行列出的条数 = 实际挂该环节的条数」，
    不判标题文字（表里是缩写，逐字比会误报）。
    """
    from collections import Counter
    fields = set(schema["字段"]) | {"覆盖范围"}
    actual: Counter = Counter()
    cur_is_clause = False
    for ln in text.split("\n"):
        m = CLAUSE_RE.match(ln)
        if m and m.group("title") not in fields:
            cur_is_clause = True
            continue
        m2 = re.match(r"^- \*\*归属环节\*\*：(.*)$", ln)
        if m2 and cur_is_clause:
            for sec in re.findall(r"([A-F][1-9]|全局)", m2.group(1)):
                actual[sec] += 1
    m_sec = re.search(r"^## \d+\.\d+ 环节索引", text, re.M)
    start = m_sec.start() if m_sec else -1
    end = text.find("\n## ", start + 5) if start >= 0 else -1
    section = text[start:end if end > 0 else len(text)]
    listed: Counter = Counter()
    for row in re.findall(r"^\|\s*`([A-F][1-9]|全局)`\s*\|([^|]*)\|([^|]*)\|\s*$", section, re.M):
        listed[row[0]] = len([x for x in row[2].split("·") if x.strip()])
    out = []
    for sec in sorted(set(listed) | set(actual)):
        if listed.get(sec, 0) != actual.get(sec, 0):
            out.append(f"§1.6 索引「{sec}」列了 {listed.get(sec, 0)} 条，条文实际挂 {actual.get(sec, 0)} 条（加了条文要同批改索引）")
    return out


# 通用册纯净度（2026-11-18 人类主人：「如果规范里出现了 xcode / swift 之类的，就有问题了，
# 这是苹果生态的 iOS 或 macOS 等特定项目里才会出现的」）。
# 通用册只写「对所有项目成立的规则」：具体脚本路径、具体命令、平台与生态专有名一律不许出现，
# **也不许留指回项目的指针**（2026-11-18 方向反转：此前用 `〈落点 #NN〉` 指到项目册表，等于通用册依赖项目册编号）。
# 现在的方向只有一个：项目册的落点表逐行写「这条判据落在我仓哪儿」，通用册一个字都不指向它。
PURITY_RE = re.compile(
    r"(?:Scripts|Tests|platform|Plugins)/"                 # 具体路径
    r"|(?:^|[^A-Za-z])(?:python3|bash|swift|xcrun|xcodebuild)(?![A-Za-z])"  # 具体工具链
    r"|codesign|spctl|xcodegen|swiftc|XCTest|SwiftUI|AppKit|Cocoa|Foundation\.framework"
    r"|project\.yml|Package\.swift|Podfile|Info\.plist"
    r"|macOS|iOS|iPadOS|watchOS|tvOS|Linux|Windows|Android|HarmonyOS|Ubuntu|Debian"
    r"|SQLite|Gatekeeper|notariz|staple"
    r"|\.(?:py|sh|swift|yml|xcodeproj)\b"
    r"|AGENTS\.md|AGENT-SPEC|Docs/"                        # 本仓文件名与文档目录
    r"|(?:^|[^A-Za-z])(?:Studio|Notes|Retro)(?![A-Za-z])"   # 本仓仓名
    r"|`(?:check|gen|verify|test|action)-[a-z0-9-]+`"      # 本仓判据脚本名（不带扩展也算）
    r"|\.build/(?:derived/)?|URLSession|\.alert|confirmationDialog"  # 构建产物目录 / 平台 UI 专有名
    r"|\.agent/|Docs 根|\d+\s*份白名单"                    # 本仓隐藏目录 / 旧术语残留
    r"|公证|keychain|Keychain|App Store|TestFlight"          # 中文写的平台生态专有名（英文正则漏掉的）
    r"|本件"                                                # 指自己只许用「本册」（2026-11-18 统一）
    r"|(?:概设|需求书|详设|一单|项目册|项目规范)\s*§"        # 跨册节号引用（通用册不许指别册的节）
    r"|一单|FR-[A-Z]"                                    # 项目侧的进度载体名与需求条目号（2026-11-18）
)
# 节号引用：指向本册不存在的小节也算写错（别册的节号在这里抓不到，靠上面那条前缀规则）
SECTION_RE = re.compile(r"§\s?(\d+(?:\.\d+)*)")
LANDING_REF = re.compile(r"〈落点 #(\d+)〉")
LANDING_ROW = re.compile(r"^\| #(\d+) \|", re.M)
HISTORY_LINE = re.compile(r"^> \*\*版本\*\*")   # 版本历史行记的是过去发生过的事实，不判


def section_refs(text: str) -> list[str]:
    """本册内 `§N.M` 引用必须指到真实存在的小节（写错的节号 = 读者找不到规矩）。"""
    have = {m.group(1) for m in re.finditer(r"^#{2,3}\s+(\d+(?:\.\d+)*)", text, re.M)}
    bad = []
    for idx, line in enumerate(text.split("\n"), 1):
        if HISTORY_LINE.match(line):
            continue
        for m in SECTION_RE.finditer(line):
            if m.group(1) not in have:
                bad.append(f"第 {idx} 行引用 §{m.group(1)}，本册没有这一节：{line.strip()[:60]}")
    return bad


def term_closure(generic: str, project: str) -> list[str]:
    """术语闭环（两半，都是机判得住的）：

    两个词源分开数（2026-11-27 交叉核对查出的错位：过去只抓章首那个 `**术语（` 举例块）：

    ① **本仓落点名块**（章首「术语（本册的固定含义…）」那 9 个）—— 词是「换项目就变」的落点名，
       所以该块**必须**被项目册「术语对应」段全部覆盖（闭环对象是项目册）。
    ② **本册内部词表**（末尾【术语】那条的 `- 词：解释` 列表）—— 词是本册自己的行话，
       项目册**不该**给它们配对应；这一块只判「正文真用到」，零使用即红（不是词典）。
       第三半（正文自造词有没有定义）仍是人判：自造词不可枚举。

    判不了的第三半（正文里自造的词有没有定义）**不在本函数里**，它是人判：
    自造词不可枚举，机器认不出「哪个词是自造词」。
    """
    lines = generic.split("\n")
    start = next((i for i, l in enumerate(lines) if "**术语（" in l), None)
    if start is None:
        return ["通用册没有术语表 —— 术语无从闭环"]
    end = next((i for i in range(start + 1, len(lines)) if "这些名字" in lines[i]), len(lines))
    block = "\n".join(lines[start:end])
    body = "\n".join(lines[:start] + lines[end:])
    terms = [t.strip() for t in re.findall(r"\*\*([^*\n]+)\*\*\s*=", block)]
    if not terms:
        return ["术语表里一个 `**词** = 解释` 都没有"]
    issues: list[str] = []
    for term in terms:
        key = term.split(" #")[0].strip()
        if key not in body:
            issues.append(f"术语表里的「{key}」正文一次都没用到（空词）")
    # ② 本册内部词表：零使用即红（只判「用没用」，不要求项目册给对应）
    inner_start = next((i for i, l in enumerate(lines) if re.match(r"^第[一二三四五六七八九十百零]+条【术语】", l)), None)
    if inner_start is not None:
        inner_lines = lines[inner_start:]
        inner_stop = next((i for i, l in enumerate(inner_lines[1:], 1) if l.startswith("## ")), len(inner_lines))
        inner_block = "\n".join(inner_lines[:inner_stop])
        inner_terms = [t.strip() for t in re.findall(r"^- ([^：\n]{2,12})：", inner_block, re.M)]
        inner_body = "\n".join(lines[:inner_start + inner_stop] and (lines[:inner_start] + lines[inner_start + inner_stop:]))
        for term in inner_terms:
            if inner_body.count(term) == 0:
                issues.append(f"内部词表里的「{term}」正文一次都没用到（术语条不是词典：收词得有正文在用）")

    proj_start = project.find("**术语对应**")
    proj_sec = project[proj_start:] if proj_start >= 0 else ""
    if not proj_sec:
        issues.append("项目册没有「术语对应」段 —— 术语只在本册转，不知道在本仓叫什么")
    else:
        proj_sec = proj_sec.split("\n| #")[0]
        for term in terms:
            key = term.split(" #")[0].strip()
            if key not in proj_sec:
                issues.append(f"项目册「术语对应」缺「{key}」—— 本仓这个术语指什么没说")
    return issues


def judge_refs(generic: str) -> list[str]:
    """判据物必须写在条文里（2026-11-25 人类主人令：映射只在通用册条目里指定，文件统一在 `Scripts/`）。

    ① 【机判】条必须出现「判据物：」——不写就不知道哪个文件判它，等于「见空判据」；
    ② 写的 `Scripts/<文件名>` 必须真实存在；`swift test` 须点名单测文件；
    ③ 【人判】条不许写判据物（写了就是拿别的脚本冒充）；
    ④ 「判据物：未钉」条数只许降（基线在 `rule-schema.json` 的 `判据物未钉基线`）；
    ⑤ 【机判】条不许用〈判据物〉占位符（《术语》：每条自己写实名，写占位即计欠账）。
    """
    issues: list[str] = []
    blocks = re.split(r"\n(?=[第][一二三四五六七八九十百]+条【)", generic)
    unpinned = 0
    for b in blocks:
        m = re.match(r"([第][一二三四五六七八九十百]+条)【([^】]+)】", b)
        if not m:
            continue
        num, title = m.group(1), m.group(2)
        has_line = "判据物：" in b
        is_machine = "【机判】" in b
        if is_machine and not has_line:
            issues.append(f"{num}「{title}」标【机判】却没写「判据物：」—— 不知道哪个文件判它")
        if not is_machine and has_line:
            issues.append(f"{num}「{title}」标【人判】却写了「判据物：」—— 不许拿别的脚本冒充")
        if "判据物：未钉" in b:
            unpinned += 1
        # ⑤ 机判条不许用占位符 —— 《术语》2026-11-25 起：每条自己写实名，写占位即计欠账。
        if is_machine and "〈判据物〉" in b:
            issues.append(f"{num}「{title}」标【机判】却用〈判据物〉占位符 —— 每条自己写实名 `Scripts/<文件名>`")
        for f in re.findall(r"`Scripts/([A-Za-z0-9._\-]+\.(?:py|sh))`", b):
            if not (ROOT / "Scripts" / f).exists():
                issues.append(f"{num}「{title}」的判据物 `Scripts/{f}` 不存在 —— 指向了不存在的文件")
    cap = schema_cap("判据物未钉基线")
    if cap is not None and unpinned > cap:
        issues.append(f"判据物未钉 {unpinned} 条 > 基线 {cap} —— 只许降（补真判据物，或把条文改成【人判】）")
    return issues


def cross_book_dup(generic: str, project: str) -> list[str]:
    """两册不许有同名条文（《项目管理规范》「本册的效力与范围」那条的机判半边）。

    项目册只写事实，通用册写形态；同标题出现在两册 = 同一件规矩有了两个家，改了必然只改一处。
    **只判同名**：同义不同名（「状态只在验证之后改」vs「验证之后才改状态」）机器判不了，
    留着当【人判】—— 判据的覆盖范围要写清楚，不许假装判得了。
    """
    def titles(t: str) -> list[str]:
        return [m.group(2) for m in re.finditer(r"(?m)^([第][一二三四五六七八九十百]+条)【([^】]+)】", t)]
    dup = set(titles(generic)) & set(titles(project))
    return [f"两册同名条文「{x}」—— 规矩只能住一册，项目册只写事实" for x in sorted(dup)]


def schema_cap(key: str) -> int | None:
    try:
        d = json.loads((ROOT / "Scripts" / "rule-schema.json").read_text(encoding="utf-8"))
        return int(d.get(key)) if d.get(key) is not None else None
    except Exception:
        return None


def landing_purity(text: str) -> list[str]:
    """通用册里出现的落点/平台专有名（空列表 = 干净）。"""
    bad = []
    for idx, line in enumerate(text.split("\n"), 1):
        if idx == 1 or HISTORY_LINE.match(line):
            continue
        masked = re.sub(r"`?(?:Scripts|Tests)/(?:[A-Za-z0-9._/\-]+)?`?|`?swift test`?", "〈判据物〉", line)
        m = PURITY_RE.search(masked)
        if m:
            bad.append(f"第 {idx} 行出现「{m.group(0).strip()}」—— 通用册只写形态，具体工具/平台/项目名写进项目册："
                       f"{line.strip()[:70]}")
    return bad


_LANDING_ROW_RE = re.compile(r"^\| #(?P<id>\d+) \| (?P<what>[^|]+)\| (?P<env>[^|]+)\| (?P<use>[^|]+)\|", re.M)


def _landing_covered(generic: str, project: str) -> tuple[list[dict], set[int]]:
    """(通用册条文, 被落点表「用在」点到的条文下标集合)。认法与 landing_drift ② 逐字同源。"""
    clauses = _generic_clause_refs(generic)
    covered: set[int] = set()
    for mt in _LANDING_ROW_RE.finditer(project):
        use = mt.group("use").strip()
        cand = [use.strip().strip("…").strip()] + [s.strip().strip("…").strip() for s in re.split(r"[、，]", use)]
        cand = [c for c in cand if len(c) >= 3]
        for i, c in enumerate(clauses):
            if any(c["title"].startswith(cd) for cd in cand):
                covered.add(i)
    return clauses, covered


def landing_coverage(generic: str, project: str, exempt: dict | None) -> list[str]:
    """条文 → 落点（**第二方向**，2026-11-22 补）。

    `landing_drift` 只判「落点表的每一行 → 通用册条文」（项目→通用）。反方向没人判：
    **通用册哪一条没有落点**。2026-11-22 按规范重跑实测：122 条里 45 条没有被任何落点行点到，
    其中包括第四十八条《状态只在验证之后改》「缺判据即判红」自己 —— 静默缺口，第八十一条《语言清单只有已登记的那几门，菜单层也要判》的棘轮也不数它。

    三样照判：
      ① 每条条文必须被至少一个落点行点到；没有就必须登记在 `Scripts/rule-landing-exempt.json`
        （免落点台账：判据形态是【人判】、本仓确实没有脚本的那一族）；
      ② 台账条目必须带 reason（逐字抄该条「判据」字段），空理由判红 —— **登记 ≠ 通过**；
      ③ 台账条目数只许降（`maxEntries`）；已被落点覆盖却还挂在台账里的 = 死条目，判红（该销账）。
    """
    issues: list[str] = []
    return []  # 2026-11-25 废止：条文→落点表的第二方向改由 judge_refs() 承担
    clauses, covered = _landing_covered(generic, project)
    _rt = retired_titles(generic)
    _keep = [i for i, c in enumerate(clauses) if c["title"] not in _rt]
    clauses = [clauses[i] for i in _keep]
    covered = {n for n, i in enumerate(_keep) if i in covered}   # 下标必须跟着重排，否则「死条目」误报
    entries = (exempt or {}).get("entries") or []
    by_title = {str(e.get("article", "")).strip(): e for e in entries}

    for i, c in enumerate(clauses):
        if i in covered:
            continue
        if c["title"] in retired_titles(generic):
            continue      # 废止存根不约束任何动作，也不该被追着补落点（第 121 条 2026-11-23 修订）
        e = by_title.get(c["title"])
        if e is None:
            issues.append(f"通用册条文「{c['title']}」既没有落点行，也不在免落点台账 ⇒ "
                          f"双向判据判红（补一行落点，或登记理由：Scripts/rule-landing-exempt.json）")
            continue
        if not str(e.get("reason", "")).strip():
            issues.append(f"免落点台账条目「{c['title']}」没有 reason ⇒ 登记 ≠ 通过，必须写清为什么本仓没有脚本")

    titles = {c["title"] for i, c in enumerate(clauses) if i in covered}
    for title in by_title:
        if title in titles:
            issues.append(f"免落点台账条目「{title}」已被落点表覆盖 ⇒ 死条目，该销账（台账只许变小）")

    cap = (exempt or {}).get("maxEntries")
    if isinstance(cap, int) and len(entries) > cap:
        issues.append(f"免落点台账 {len(entries)} 条 > maxEntries {cap} ⇒ 只许降，不许把新条文塞进免落点")
    return issues


def _generic_clause_refs(text: str) -> list[dict]:
    """通用册条文 → 标题 / 归属环节 / 引用的落点号（含标题行上的引用）。"""
    clause_re = re.compile(r"^(?:\d+\.|-)\s+\*\*(?P<t>[^*]{2,120}?)\*\*")
    statute_re = re.compile(r"^第\s*[一二三四五六七八九十百千零〇0-9]+\s*条\s*[【\[]\s*(?P<t>[^】\]]{2,120}?)\s*[】\]]")
    env_re = re.compile(r"^(?:（[一二三四五六七八九十]+）|- )\*\*归属环节\*\*[：:](.+)$")
    field = {"判据", "负例", "覆盖范围", "不是什么", "归属环节", "处理方式", "为什么", "读数口径", "归属", "落点"}
    out: list[dict] = []
    cur = None
    for line in text.split("\n"):
        em = env_re.match(line)
        if em:
            if cur is not None and not cur["env"]:
                cur["env"] = em.group(1).strip()
            continue
        cm = statute_re.match(line) or clause_re.match(line)
        if cm and cm.group("t").strip() not in field:
            cur = {"title": cm.group("t").strip(), "env": "", "refs": [int(x) for x in LANDING_REF.findall(line)]}
            out.append(cur)
            continue
        if cur is not None:
            for r in LANDING_REF.findall(line):
                if int(r) not in cur["refs"]:
                    cur["refs"].append(int(r))
    return out


def landing_drift(generic: str, project: str) -> list[str]:
    """单向：通用册不许指回项目册编号；项目册**不许再登记落点表**（2026-11-25 人类主人令）。

    旧版（2026-11-18 `fc93e9c2`）把「通用条文 → 本仓判据物」的映射搬进项目册靠一张 124 行手写表
    对账，实测 91 个引用名里 31 个对不上现行条文 —— 派生数据住进规矩正文必漂。人类主人定：映射
    只在通用册的具体条目里指定（（四）判据里的「判据物：`Scripts/<文件名>`」），文件统一放 `Scripts/`。
    故只判两件：① 通用册不许出现指回项目册的落点编号；② 项目册不许再出现落点表行（`| #01 | …|`）。
    """
    drift: list[str] = []
    for idx, line in enumerate(generic.split("\n"), 1):
        if HISTORY_LINE.match(line) or line.lstrip().startswith("- **负例**"):
            continue
        for mm in LANDING_REF.finditer(line):
            drift.append(f"通用册第 {idx} 行指回了项目册编号「{mm.group(0)}」—— 只许项目册指过来，不许本册指回去")
    for idx, line in enumerate(project.split("\n"), 1):
        if _LANDING_ROW_RE.match(line):
            drift.append(f"项目册第 {idx} 行还在登记落点表（`{line[:26]}…`）—— 映射只写在通用册条文里，本表已废止")
    return drift


def project_refs(text: str, schema: dict) -> list[str]:
    """通用规范里引用了项目规范的条文标题（空列表 = 单向干净）。"""
    names = set(schema["字段"].keys())
    return [title for title, body in split_clauses(text, names) if PROJECT_REF.search(body)]
BOOKS = ["Doyah产品需求规格说明书_不做.md"]  # 占位，实际用下面 NORMS
PROJECT_BOOK = "项目管理规范.md"
NORMS = [GENERIC_BOOK, PROJECT_BOOK]

# 条文起行：`- **标题**：` / `1. **标题**：` / `- **标题**（2016-09-29 定）。`
# 口径：**带「判据」声明的条目**才算条文（没声明判据的是叙述，不是条文）。
RETIRED_MARK = "（已废止"


def retired_titles(text: str) -> set[str]:
    """废止存根的条文标题集合（标题行上带「（已废止…」）。"""
    out: set[str] = set()
    for line in text.split("\n"):
        if RETIRED_MARK not in line:
            continue
        m = re.match(r"^第\s*[一二三四五六七八九十百千零〇0-9]+\s*条\s*[【\[]\s*([^】\]]+?)\s*[】\]]", line)
        if m:
            out.add(m.group(1).strip())
    return out


def is_retired(body: str) -> bool:
    """废止存根条（`第N条【…】（已废止，并入第M条）`）不参与体裁判据与落点判据。

    依据第 121 条（2026-11-23 修订）：合并式废止只留标题 + 一行废止声明，
    原文以 git 历史为准 —— 存根没有七问字段是**设计**，不是欠账；
    存根也没有落点（它已经不约束任何动作），不该被双向判据追着补落点。
    """
    head = body.split("\n", 1)[0]
    return RETIRED_MARK in head


CLAUSE_RE = re.compile(r"^(?:-|\d+\.) \*\*(?P<title>[^*]{2,120}?)\*\*(?:（[^）]{0,120}）)?[：:。]?")
# 法条形态：`第N条【标题】`（重建后唯一形态；旧 `- **标题**：` 在迁移期内继续认）
STATUTE_RE = re.compile(r"^第\s*[一二三四五六七八九十百千零〇0-9]+\s*条\s*[【\[]\s*(?P<title>[^】\]]{2,120}?)\s*[】\]]")


def load_schema() -> dict:
    return json.loads(SCHEMA.read_text(encoding="utf-8"))


def fields_of(schema: dict) -> list[str]:
    return list(schema["字段"].keys())


def split_clauses(text: str, field_names: set[str], require_judge: bool = True) -> list[tuple[str, str]]:
    """切条文：返回 [(title, body)]。body = 该条起到下一个条文/标题为止。

    字段行（如 `- **判据**：…`）是条文的组成部分，不是新条文 —— 必须排除，
    否则六字段齐全的条文会被切成 7 条（自检「六字段齐全」曾因此误判红）。
    """
    lines = text.split("\n")
    # 法条形态优先：**只要出现过 `第N条【】`，这份文档就以条号为唯一条文边界**，
    # `- **粗体**：…` 一律只是条目（项目册第四章表格说明曾被读成 6 条幽灵条文）。
    # 纯旧形态文档（迁移前 / 自检夹具）里没有 `第N条`，才继续认粗体条目。
    has_statute = any(STATUTE_RE.match(ln) for ln in lines)
    allow_bullets = not has_statute
    out: list[tuple[str, str]] = []
    cur_title: str | None = None
    cur: list[str] = []
    for line in lines:
        if line.startswith("#"):
            if cur_title is not None:
                out.append((cur_title, "\n".join(cur)))
                cur_title, cur = None, []
            continue
        sm = STATUTE_RE.match(line)
        if sm:
            if cur_title is not None:
                out.append((cur_title, "\n".join(cur)))
            cur_title, cur = sm.group("title"), [line]
            continue
        m = CLAUSE_RE.match(line)
        if m and m.group("title") in field_names:
            if cur_title is not None:
                cur.append(line)
            continue
        if m:
            # 迁移期已过：两本规范里 `- **粗体**：…` 只是条目，**不是条文**。
            # 条文 = `第N条【标题】`（八款骨架）。把它当条文会造出「幽灵条文」：
            # 项目册第四章的表格说明条目曾被读成 6 条，条数从 40 虚成 46。
            # 自检夹具仍用旧形态 ⇒ 夹具侧保留 allow_bullets=True。
            if allow_bullets:
                if cur_title is not None:
                    out.append((cur_title, "\n".join(cur)))
                cur_title, cur = m.group("title"), [line]
                continue
            if cur_title is not None:
                cur.append(line)
            continue
        if cur_title is not None:
            cur.append(line)
    if cur_title is not None:
        out.append((cur_title, "\n".join(cur)))
    if require_judge:
        out = [(t, b) for (t, b) in out if "**判据**" in b or "判据：" in b]
    return out


CN_DIGITS = "零一二三四五六七八九"


def num_to_cn(n: int) -> str:
    """1 → 一，10 → 十，16 → 十六，116 → 一百一十六（法条口径）。"""
    if n <= 0:
        return "零"
    if n < 10:
        return CN_DIGITS[n]
    if n < 20:
        return "十" + (CN_DIGITS[n % 10] if n % 10 else "")
    out, zero = "", False
    for unit_val, unit in ((1000, "千"), (100, "百"), (10, "十"), (1, "")):
        d = n // unit_val % 10
        if d:
            if zero and out:
                out += "零"
            out += CN_DIGITS[d] + unit
            zero = False
        elif out:
            zero = True
    return out


def cn_to_num(s: str) -> int:
    s = s.strip()
    if s.isdigit():
        return int(s)
    unit = {"千": 1000, "百": 100, "十": 10}
    total, section, last = 0, 0, 0
    for ch in s:
        if ch in CN_DIGITS:
            last = CN_DIGITS.index(ch)
            section = last
        elif ch in unit:
            section = (last or 1) * unit[ch]
            total += section
            last = 0
    return total + last


CLAUSE_NUM_RE = re.compile(r"^第\s*([一二三四五六七八九十百千零〇0-9]+)\s*条")


def numbering(text: str) -> list[str]:
    """条号连续性：从第一条《本规范的效力与范围》起，逐条 +1，不许跳号 / 重号 / 复用。

    只认行首 `第N条` 的条文标题行。没有条号的旧形态（`- **标题**`）不算 —— 重建期间
    它报 [待建] 读数，不判红。
    """
    nums = [cn_to_num(m.group(1)) for m in (CLAUSE_NUM_RE.match(l) for l in text.split("\n")) if m]
    if not nums:
        return ["[待建] 尚未使用条号（第一条《本规范的效力与范围》…）：重建后启用条号连续性判据"]
    bad = []
    for i, n in enumerate(nums, 1):
        if n != i:
            bad.append(f"第 {i} 条位置写的是第 {n} 条（{num_to_cn(i)} ⇒ {num_to_cn(n)}）—— 条号必须从 1 连续、不跳号不重号")
            if len(bad) >= 5:
                bad.append("（其余同类问题略）")
                break
    return bad


def duplicate_fields(text: str) -> list[str]:
    """一条条文里同一个款出现两次 ⇒ 判红（正文被重复粘贴）。

    2026-11-23 全册重排时把每条正文粘贴了两遍，门禁**没拦**：`split_clauses` 只取首条，
    重复的尾段被静默吞掉 —— 84 条变成 168 段「（一）是什么」而判据照绿。
    这条判据盯的就是「一个款标签在一条正文里只许出现一次」。
    """
    bad = []
    for title, body in split_clauses(text, set(), require_judge=False):
        labels = re.findall(r"（[一二三四五六七八九十]+）\*\*([^*]+)\*\*", body)
        dup = {x for x in labels if labels.count(x) > 1}
        if dup:
            bad.append(f"「{title[:20]}」正文重复：{'、'.join(sorted(dup))} 各出现多次 ⇒ 一条里每个款只许一次")
        # 同句重复（2026-11-25 补）：一条里同一句话（>25 字）出现两遍 ⇒ 读数会被灌水。
        # 现场：项目册「归口改判必须落判据例外台账」的（七）整句贴了两遍，旧判据只看款标签，照绿。
        flat = body.replace("\n", "")
        sents = [x for x in re.split(r"(?<=。)", flat) if len(x) > 25]
        # 用子串计数而不是集合计数：同一句前面可能挂着「（七）读数口径：」这类前缀，
        # 按整句比对会漏（项目册那条「归口改判」就是这么漏过去的）。
        for x in sorted({y for y in sents if flat.count(y) > 1}):
            bad.append(f"「{title[:20]}」同句出现两次：{x[:40]}… ⇒ 删掉一遍")
    return bad


def audit(text: str, schema: dict) -> tuple[int, int, list[str]]:
    """返回 (总数, 完整数, 问题列表)。问题列表只列「缺了必填字段」的条文。"""
    required = [f for f, spec in schema["字段"].items() if spec.get("必填")]  # 「是什么」由首行承载，不在此列
    names = set(schema["字段"].keys())
    total = complete = 0
    problems: list[str] = []
    for title, body in split_clauses(text, names):
        total += 1
        missing = [f for f in required if f"**{f}**" not in body]
        head = body.split("\n")[0]
        head_text = head.split("：", 1)[1].strip() if "：" in head else ""
        # 「是什么」两种合法承载：单列 `- **是什么**：` 一行，或直接写在条文首行标题之后
        if "**是什么**" not in body and len(head_text) < 8:
            missing.insert(0, "是什么（既无独立字段，首行正文也不足 8 字）")
        has_judge = "**判据**" in body
        if has_judge and ("【机判】" not in body and "【人判】" not in body):
            problems.append(f"「{title}」判据没标【机判】还是【人判】")
        if not missing:
            complete += 1
        else:
            problems.append(f"「{title}」缺：{' / '.join(missing)}")
    return total, complete, problems


def main(argv: list[str]) -> int:
    schema = load_schema()
    if "--self-test" in argv:
        return self_test(schema)

    global SECTION_IDS, ENVS
    SECTION_IDS = load_section_ids()
    ENVS = _load_envs()
    base = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else {}
    bad: list[str] = []
    rows: list[str] = []
    new_base: dict[str, dict] = {}
    for hit in section_exits():
        bad.append(f"环节定义: {hit}")
    for name in NORMS:
        path = DOCS / name
        text = path.read_text(encoding="utf-8")
        total, complete, problems = audit(text, schema)
        if name == GENERIC_BOOK:
            for title in project_refs(text, schema):
                bad.append(f"{name}: 条文「{title}」引用了项目规范 —— 只许项目规范引用本册（单向）")
            for hit in landing_purity(text):
                bad.append(f"{name}: {hit}")
            for hit in section_refs(text):
                bad.append(f"{name}: {hit}")
            proj_path = DOCS / PROJECT_BOOK
            for hit in term_closure(text, proj_path.read_text(encoding="utf-8") if proj_path.exists() else ""):
                bad.append(f"{name}: {hit}")
        for hit in judge_refs(text):
            bad.append(f"判据物（{name}）: {hit}")
        for drift in index_drift(text, schema):
            bad.append(f"{name}: {drift}")
        for bad_sec in bad_sections(text, schema):
            bad.append(f"{name}: {bad_sec}")
        if name == GENERIC_BOOK:
            for hit in book_structure(text):
                if hit.startswith("[债务]"):
                    rows.append(f"{name}: {hit}")          # 债务读数：报出来但不判红
                else:
                    bad.append(f"{name}: {hit}")
        for hit in numbering(text):
            (rows if hit.startswith("[待建]") else bad).append(f"{name}: {hit}")
        for hit in duplicate_fields(text):
            bad.append(f"{name}: [重复款] {hit}")
        pre_bad, pre_notes = preamble_form(text, require=(name == GENERIC_BOOK))
        rows.extend(f"{name}: {n}" for n in pre_notes)
        bad.extend(f"{name}: {hit}" for hit in pre_bad)
        genre_bad, genre_notes = clause_genre(text, schema, name)
        bare_bad, bare_notes = bare_clause(text, schema, name)
        genre_bad = list(genre_bad) + list(bare_bad)
        genre_notes = list(genre_notes) + list(bare_notes)
        rows.extend(f"{name}: {n}" for n in genre_notes)
        bad.extend(f"{name}: {hit}" for hit in genre_bad)
        for miss in dangling_scripts(text, schema):
            bad.append(f"{name}: 条文点名的脚本不存在 —— 「{miss}」（判据悬空，删脚本必须同批改条文）")
        incomplete = total - complete
        prev = base.get(name, {})
        first_baseline = "--write-baseline" in argv and name not in base
        floor_total = prev.get("总数", 0)
        prev_incomplete = prev.get("缺字段", 0)
        if total < floor_total:
            bad.append(f"{name}: 只解析到 {total} 条条文 < 基线 {floor_total}（空跑防护：解析器坏了或被删条文）")
        if incomplete > prev_incomplete and not first_baseline:
            bad.append(f"{name}: 缺字段条文 {incomplete} 条 > 基线 {prev_incomplete} 条（新条文不许裸奔）")
        if complete < prev.get("完整", 0) and not first_baseline:
            bad.append(f"{name}: 六字段完整 {complete} 条 < 基线 {prev.get('完整', 0)} 条（不许把完整条文改回散文）")
        gap = coverage_gap(text, schema)
        prev_gap = prev.get("覆盖范围缺", 0)
        if len(gap) > prev_gap and not first_baseline:
            bad.append(f"{name}: {len(gap)} 条条文写了判据却没声明覆盖范围（> 基线 {prev_gap}）—— 铁律 13：覆盖不全只许报「未知」，不许报「发现」")
        rows.append(f"  {name}: 条文 {total} 条 · 完整 {complete} · 缺字段 {incomplete} · 缺覆盖范围 {len(gap)}")
        new_base[name] = {"总数": max(total, floor_total), "完整": max(complete, prev.get("完整", 0)),
                          "缺字段": min(incomplete, prev_incomplete) if prev else incomplete,
                          "覆盖范围缺": min(len(gap), prev_gap) if prev else len(gap)}
        for p in problems[:40]:
            rows.append(f"    · {p}")

    # 落点校验（2026-11-25 起：通用册不许指回项目；项目册不许再登记落点表）
    generic_text = (DOCS / GENERIC_BOOK).read_text(encoding="utf-8")
    project_text = (DOCS / PROJECT_BOOK).read_text(encoding="utf-8") if (DOCS / PROJECT_BOOK).exists() else ""
    for hit in cross_book_dup(generic_text, project_text):
        bad.append(hit)
    project_text = (DOCS / "项目管理规范.md").read_text(encoding="utf-8")
    for drift in landing_drift(generic_text, project_text):
        bad.append(f"落点表: {drift}")
    def _stats(t: str) -> tuple[int, int, int, int]:
        _blocks = [x for x in re.split(r"\n(?=[第][一二三四五六七八九十百]+条【)", t)
                   if re.match(r"[第][一二三四五六七八九十百]+条【", x)]
        _machine = [x for x in _blocks if "【机判】" in x]
        _with = [x for x in _machine if "判据物：" in x]
        _unp = [x for x in _machine if "判据物：未钉" in x]
        return len(_blocks), len(_machine), len(_with), len(_unp)
    _g = _stats(generic_text)
    _p = _stats(project_text)
    rows.append(f"  判据物（通用册）: 条文 {_g[0]} · 【机判】{_g[1]} · 写了判据物 {_g[2]} · 未钉 {_g[3]}")
    rows.append(f"  判据物（项目册）: 条文 {_p[0]} · 【机判】{_p[1]} · 写了判据物 {_p[2]} · 未钉 {_p[3]}")
    rows.append(f"  未钉合计 {_g[3] + _p[3]} 条（基线 {schema_cap('判据物未钉基线')}，只许降）· 落点表已废止 · 跨册同名 {len(cross_book_dup(generic_text, project_text))} 条")

    print("条文写法判据（六字段）")
    print("\n".join(rows))
    if bad:
        print("❌ 条文写法未通过：")
        for b in bad:
            print("  ·", b)
        return 1
    if "--write-baseline" in argv:
        BASELINE.write_text(json.dumps(new_base, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"基线已写：{BASELINE.name}")
    print("✅ 条文写法通过（缺字段只许降不许升）")
    print("   覆盖范围：只判条文里**明文写的** `Scripts/<文件名>` 是否存在 —— "
          "`import 模块名`（不带 .py）、跨仓引用、cron / launchd 调用判不了，"
          "那三类靠「挪而不删 + 全量门禁跑一遍」兜（见 Scripts/archive/README.md）")
    return 0


def self_test(schema: dict) -> int:
    global SECTION_IDS
    SECTION_IDS = load_section_ids()
    good = """- **样例条文**：这条条文的首行正文承载「是什么」，长度必须够八个字
- **是什么**：一句话。
- **不是什么**：边界。
- **判据**：【机判】`true`。
- **负例**：改坏必红。
- **读数口径**：无。
- **归属环节**：B1
- **归属**：本条文自身。
"""
    miss_negative = good.replace("- **负例**：改坏必红。\n", "")
    no_judge_kind = good.replace("【机判】", "")
    ghost_script = good.replace("- **判据**：【机判】`true`。", "- **判据**：【机判】`Scripts/no-such-gate.py`。")
    cites_project = good.replace("- **读数口径**：无。", "- **读数口径**：见《项目管理规范》§5。")
    generic_ok = good  # 同一条文放进「通用」这一侧，只要不引用项目规范就该绿
    bad_section = good.replace("**归属环节**：B1", "**归属环节**：ZZ9")
    good_section = good
    no_section = good.replace("- **归属环节**：B1\n", "")
    cases = [
        ("六字段齐全", good, True),
        ("归属环节写错 ⇒ 判红", bad_section, False),
        ("归属环节合法 ⇒ 绿", good_section, True),
        ("收紧期缺归属环节 ⇒ 判红", no_section, False),
        ("缺负例字段", miss_negative, False),
        ("判据没标机判/人判", no_judge_kind, False),
        ("通用条文引用项目规范 ⇒ 判红", cites_project, False),
        ("通用条文不引用项目规范 ⇒ 绿", generic_ok, True),
        ("条文点名不存在的脚本 ⇒ 判红", ghost_script, False),
        ("通用条文写判据物（单测收尾行）⇒ 绿（2026-11-25 人类主人令：判据物写在条文里）",
         good.replace("- **判据**：【机判】`true`。", "- **判据**：【机判】判据物：`swift test` 的收尾行。"), True),
        ("通用条文写平台专有名 ⇒ 判红",
         good.replace("- **读数口径**：无。", "- **读数口径**：在 macOS 上跑。"), False),
        ("通用条文写本仓文件名 ⇒ 判红", "- **样例条文**：入口页 `AGENTS.md` 必须与规范同号。\n- **判据**：【人判】核条数。\n- **覆盖范围**：只核条数。\n- **归属环节**：E3\n", False),
        ("通用条文用「本件」指自己 ⇒ 判红", "- **样例条文**：本件不引用项目规范。\n- **判据**：【人判】核。\n- **覆盖范围**：只核。\n- **归属环节**：D1\n", False),
        ("通用条文写中文平台词「公证」⇒ 判红", "- **样例条文**：分发前必须公证，否则别人的机器不让跑。\n- **判据**：【人判】核。\n- **覆盖范围**：只核。\n- **归属环节**：D3\n", False),
        ("通用条文写本仓脚本名 ⇒ 判红", "> **版本** v1.0.0（2026-01-01）\n- **样例条文**：这条判据由 `check-doc-numbers` 把关，够八个字。\n- **判据**：【人判】核。\n- **覆盖范围**：只核。\n- **归属环节**：C3\n", False),
        ("【机判】条不写判据物 ⇒ 判红", "> **版本** v1.0.0（2026-01-01）\n- **样例条文**：这条条文的首行正文承载「是什么」，长度必须够八个字\n- **判据**：【机判】有脚本在跑。\n- **覆盖范围**：只核。\n- **归属环节**：C3\n", False),
        ("【人判】条却写了判据物 ⇒ 判红", "> **版本** v1.0.0（2026-01-01）\n- **样例条文**：这条条文的首行正文承载「是什么」，长度必须够八个字\n- **判据**：【人判】核。判据物：`Scripts/check-rule-schema.py`\n- **覆盖范围**：只核。\n- **归属环节**：C3\n", False),
        ("【机判】条用〈判据物〉占位符 ⇒ 判红",
         "> **版本** v1.0.0（2026-01-01）\n- **样例条文**：这条条文的首行正文承载「是什么」，长度必须够八个字\n- **判据**：【机判】判据物：`Scripts/check-rule-schema.py`；〈判据物〉两判。\n- **覆盖范围**：只核。\n- **归属环节**：C3\n", False),
        ("通用条文用落点编号 ⇒ 绿",
         good.replace("- **判据**：【机判】`true`。", "- **判据**：【机判】〈落点 #01〉 的收尾行。"), True),
    ]
    ok = 0
    for name, text, want_pass in cases:
        total, complete, problems = audit(text, schema)
        passed = (total == 1 and not problems and not project_refs(text, schema)
                  and not dangling_scripts(text, schema) and not bad_sections(text, schema)
                  and not landing_purity(text) and not judge_refs(text))
        mark = "✓" if passed == want_pass else "✗"
        if passed == want_pass:
            ok += 1
        print(f"  {mark} {name} ⇒ {'绿' if passed else '红'}，应为{'绿' if want_pass else '红'}")
    # 落点**单向**校验（2026-11-18 方向反转）：通用册指回项目 ⇒ 判红；项目册「用在」点不到条文 ⇒ 判红
    clause_clean = ("- **样例条文**：这条条文的首行正文承载「是什么」，长度必须够八个字\n"
                    "- **判据**：【机判】〈判据物〉。\n"
                    "- **归属环节**：B1\n")
    clause_with_ref = ("- **样例条文**：这条条文的首行正文承载「是什么」，长度必须够八个字\n"
                       "- **判据**：【机判】〈落点 #01〉。\n"
                       "- **归属环节**：B1\n")
    drift_cases = [
        ("通用册指回项目编号 ⇒ 判红", clause_with_ref, "| #01 | `x` | B1 | 样例条文 |", False),
        ("通用册零指针 + 项目册不登记落点表 ⇒ 绿", clause_clean, "> **术语对应**：入口页 = `AGENTS.md`。", True),
        ("项目册「用在」是占位 ⇒ 判红", clause_clean, "| #01 | `x` | B1 | 见条文引用处 |", False),
        ("项目册「用在」点到不存在的条文 ⇒ 判红", clause_clean, "| #01 | `x` | B1 | 另一条不相干的条文 |", False),
        ("项目册「环节」漏了条文所在环节 ⇒ 判红", clause_clean, "| #01 | `x` | C9 | 样例条文 |", False),
    ]
    for name, generic, project, want_pass in drift_cases:
        passed = not landing_drift(generic, project)
        mark = "✓" if passed == want_pass else "✗"
        if passed == want_pass:
            ok += 1
        print(f"  {mark} {name} ⇒ {'绿' if passed else '红'}，应为{'绿' if want_pass else '红'}")
    # 术语闭环：空词必须判红、项目册缺词必须判红、两边都闭环才绿
    g_term = ("> **术语（固定含义）**：\n> **入口页** = 仓根那份索引；\n"
              "> 这些名字每个项目各自不同。\n\n正文里要用到入口页这个词。\n")
    p_term_ok = "> **术语对应**：入口页 = 本仓根目录那份索引。\n\n| # | 判据物 |\n|---|---|\n"
    g_inner = ("## 一\n\n正文用到 入口页 这个词。\n\n## 九 附则\n\n"
               "第八十四条【术语】\n\n- 入口页：仓根索引。\n- 鬼词：只在词表里，正文从不使用。\n")
    term_cases = [
        ("内部词表里的词零使用 ⇒ 判红（术语条不是词典）", g_inner, p_term_ok, False),
        ("术语表里的词正文一次没用 ⇒ 判红",
         g_term.replace("正文里要用到入口页这个词。", "正文。"), p_term_ok, False),
        ("项目册「术语对应」缺词 ⇒ 判红",
         g_term, "> **术语对应**：文档根 = 文档目录。\n\n| # | 判据物 |\n|---|---|\n", False),
        ("术语两边闭环 ⇒ 绿", g_term, p_term_ok, True),
    ]
    for name, gt, pt, want_clean in term_cases:
        clean = not term_closure(gt, pt)
        mark = "✓" if clean == want_clean else "✗"
        if clean == want_clean:
            ok += 1
        print(f"  {mark} {name} ⇒ {'绿' if clean else '红'}，应为{'绿' if want_clean else '红'}")
    # 章结构（本书的章 = 环节）：新章必须是环节章；「补记」类章不许新开；条文不许躺错章
    cfg = load_book_structure()
    whitelist_heads = "".join(f"## {c}\n\n" for c in cfg.get("非环节章白名单", []))
    def _book(chapter: str, env: str = "B1", repeat: int = 1) -> str:
        body = "".join(f"- **样例条文**：{i} 号条文的首行正文要够八个字\n- **判据**：【机判】`true`。\n"
                       f"- **归属环节**：{env}\n\n" for i in range(repeat))
        return whitelist_heads + f"## {chapter}\n\n" + body
    structure_cases = [
        ("新开「其他补记」章 ⇒ 判红", _book("10 其他补记"), False),
        ("章不在章表里 ⇒ 判红", _book("第十三章 收尾"), False),
        ("阶段章里躺对环节的条文 ⇒ 绿", _book("第三章 规划", env="A1"), True),
        ("阶段章里躺着别的阶段的条文 ⇒ 判红", _book("第三章 规划", env="F1", repeat=3), False),
        ("元规则章里条文挂业务环节 ⇒ 判红", _book("第一章 总纲", env="A1"), False),
    ]
    for name, text, want_clean in structure_cases:
        hits = [h for h in book_structure(text) if not h.startswith("[债务]")]
        clean = not hits
        mark = "✓" if clean == want_clean else "✗"
        if clean == want_clean:
            ok += 1
        print(f"  {mark} {name} ⇒ {'绿' if clean else '红'}，应为{'绿' if want_clean else '红'}")
    # 条文体裁（七问）：新条文缺「为什么 / 能力前提」⇒ 计数超基线 ⇒ 红
    def _genre_clause(i: int, with_why: bool = False, with_cap: bool = True) -> str:
        """样例条文。**两问分开造**（2026-11-23）：基线从 114 降到 0 之后，
        「缺能力前提」再也不是「缺为什么」的附带现象 —— 仍把两问绑在一起造，
        绿例里那一堆占位条文会同时缺能力前提 ⇒ 越过 0 基线被判红（自检自己红给自己看）。"""
        body = (f"- **样例条文{i}**：这条条文的首行正文要够八个字\n"
                f"- **判据**：【机判】`true`。\n- **归属环节**：B1\n")
        if with_why:
            body += "- **为什么**：人类主人 2026-11-25 原话：「样例条文用来说明这一问到底要写多长」。\n"
        if with_cap:
            body += "- **能力前提**：要一个能跑门禁的终端。\n"
        return body
    _why_floor = int(schema.get("体裁", {}).get("棘轮", {}).get("通用开发规范.md", {}).get("为什么基线", 0))
    _cap_floor = int(schema.get("体裁", {}).get("棘轮", {}).get("通用开发规范.md", {}).get("能力前提基线", 0))
    genre_cases = [
        ("新条文不写为什么 ⇒ 超基线判红", "".join(_genre_clause(i) for i in range(_why_floor + 1)), False),
        ("新条文不写能力前提 ⇒ 超基线判红",
         "".join(_genre_clause(i, True, False) for i in range(_cap_floor + 1)), False),
        ("新条文写满 Why / What / How ⇒ 绿", "".join(_genre_clause(i) for i in range(_why_floor)) + _genre_clause(999, True), True),
    ]
    genre_cases.append(
        ("废止存根缺七问 ⇒ 绿（第121条：合并式废止只留标题 + 一行废止声明）",
         "".join(_genre_clause(i, True) for i in range(_why_floor))
         + "第999条【样例废止条】（已废止，并入第三条；2026-11-23 合并，原文见 git 历史）\n", True))
    _bare_floor = int(schema.get("体裁", {}).get("棘轮", {}).get("通用开发规范.md", {}).get("留条资格基线", 0))

    def _bare_clause(i: int) -> str:
        """三无条：人判 + 由头写「出处未记」 + 没拦过事（第七条的打击对象）。"""
        return (f"- **样例三无条{i}**：这条条文的首行正文要够八个字\n"
                f"- **为什么**：出处未记（git 里只有批量整理，不是本条由头）。\n"
                f"- **判据**：【人判】评审人看。\n- **归属环节**：B1\n")

    bare_cases = [
        ("三无条 == 基线 ⇒ 绿", "".join(_bare_clause(i) for i in range(_bare_floor)), True),
        ("三无条 = 基线+1 ⇒ 红（第123条：新加的条至少要有由头/机判/拦过事）",
         "".join(_bare_clause(i) for i in range(_bare_floor + 1)), False),
    ]
    for name, text, want_clean in bare_cases:
        hits, _ = bare_clause(text, schema, "通用开发规范.md")
        clean = not hits
        mark = "✓" if clean == want_clean else "✗"
        if clean == want_clean:
            ok += 1
        print(f"  {mark} {name} ⇒ {'绿' if clean else '红'}，应为{'绿' if want_clean else '红'}")
    # 「为什么」的写法（2026-11-25 主人令）：白名单形态 + 可核锚点，黑名单不再扩充
    why_cases = [
        ("由头落在形态 A（真提交号 + 对的日期）⇒ 不算欠账",
         "**为什么**：出处：2026-11-19 b1656859「归约：压在有限的格子里」——后果写在这。", True),
        ("形态 A 的提交号在本仓不存在 ⇒ 欠账",
         "**为什么**：出处：2026-11-19 deadbeef「归约：压在有限的格子里」——后果写在这。", False),
        ("形态 A 的日期与那条提交日期不一致 ⇒ 欠账",
         "**为什么**：出处：2026-12-01 b1656859「归约：压在有限的格子里」——后果写在这。", False),
        ("形态 B（人类主人 + 日期 + 引号原话）⇒ 不算欠账",
         "**为什么**：人类主人 2026-11-25 原话：「这条我要的就是这个意思，别再问」。", True),
        ("改写一个词想绕过（无事故由头）⇒ 欠账",
         "**为什么**：出处：无事故由头，惯例如此，不值得写。", False),
        ("再发明一种说法（众所周知）⇒ 欠账",
         "**为什么**：出处：众所周知，历来如此，大家都懂。", False),
    ]
    for name, body, want_ok in why_cases:
        got_ok = not _blank_why(body)
        mark = "✓" if got_ok == want_ok else "✗"
        if got_ok == want_ok:
            ok += 1
        print(f"  {mark} {name} ⇒ {'不算欠账' if got_ok else '欠账'}，应为{'不算欠账' if want_ok else '欠账'}")
    for name, text, want_clean in genre_cases:
        hits, _ = clause_genre(text, schema, "通用开发规范.md")
        clean = not hits
        mark = "✓" if clean == want_clean else "✗"
        if clean == want_clean:
            ok += 1
        print(f"  {mark} {name} ⇒ {'绿' if clean else '红'}，应为{'绿' if want_clean else '红'}")
    # 序言是叙述层：写「为什么」绿；写规矩或引用条号红；没有序言只出待建读数
    pre_cases = [
        ("序言只讲为什么 ⇒ 绿", "## 序言\n\n这本规范是从三次返工里长出来的。它替接手的人省掉重复踩坑。\n\n## 1 总纲\n", 0, False),
        ("序言里写「必须」⇒ 红", "## 序言\n\n改完文档必须以 exit 0 收尾。\n\n## 1 总纲\n", 1, False),
        ("序言里引用条号 ⇒ 红", "## 序言\n\n详见第 42 条。\n\n## 1 总纲\n", 1, False),
        ("没有序言 ⇒ 不算违规，只记待建", "## 1 总纲\n", 0, True),
    ]
    for name, text, want_red, want_note in pre_cases:
        hits, notes = preamble_form(text)
        clean = (len(hits) == want_red) and (bool(notes) == want_note)
        mark = "✓" if clean else "✗"
        if clean:
            ok += 1
        print(f"  {mark} {name} ⇒ 违规 {len(hits)} 条 / 读数 {len(notes)} 条")
    # 条号连续性：连续绿 / 跳号红 / 重号红 / 还未用条号只记待建
    num_cases = [
        ("条号连续 ⇒ 绿", "第一条【甲】\n（一）**是什么**：够八个字的正文。\n第二条【乙】\n（一）**是什么**：够八个字的正文。\n", False, False),
        ("条号跳号 ⇒ 红", "第一条【甲】\n第二条【乙】\n第三条【丙】…\n第五条【丁】\n", True, False),
        ("条号重号 ⇒ 红", "第一条【甲】\n第三条【乙】\n第三条【丙】\n", True, False),
        ("还没用条号 ⇒ 只记待建", "- **甲**：够八个字的正文。\n- **判据**：【机判】`true`\n", False, True),
    ]
    for name, text, want_red, want_note in num_cases:
        hits = numbering(text)
        real = [h for h in hits if not h.startswith("[待建]")]
        note = len(real) != len(hits)
        clean = (bool(real) == want_red) and (note == want_note)
        mark = "✓" if clean else "✗"
        if clean:
            ok += 1
        print(f"  {mark} {name} ⇒ 违规 {len(hits) if not note else 0} 条 / 待建 {int(note)}")
    # 反向引用（通用册 → 项目册）：可枚举形态都要认出来（2026-11-18 实测漏过「见项目册」与「本仓两条命令」）
    ref_cases = [
        ("写成「见项目册」⇒ 算反向引用", "- **甲甲**：这条正文够八个字。\n- **判据**：【机判】`true`。\n  口径见项目册。\n", True),
        ("写成书名《项目管理规范》⇒ 算反向引用", "- **乙乙**：这条正文够八个字。\n- **判据**：【机判】`true`。\n  详见《项目管理规范》。\n", True),
        ("写「本仓无运行期判据物」⇒ 算项目事实断言", "- **丙丙**：这条正文够八个字。\n- **判据**：【机判】`true`。\n  覆盖范围：本仓无运行期判据物。\n", True),
        ("只写形态「本仓若没有 ⇒ 报未知」⇒ 不算", "- **丁丁**：这条正文够八个字。\n- **判据**：【机判】`true`。\n  覆盖范围：本仓若没有该判据物，只许报未知。\n", False),
    ]
    for name, body, want in ref_cases:
        hits = project_refs("## 一\n" + body, schema)
        ok_case = bool(hits) == want
        print(("  ✓ " if ok_case else "  ✗ ") + f"{name} ⇒ {'判红' if hits else '放行'}")
        if ok_case:
            ok += 1
    # 判据物写在条文里（2026-11-25 人类主人令）+ 项目册不许再有落点表。四例 = 两正两负。
    _gen_ok = ("第一条【甲乙丙丁】\n（四）**判据**：【机判】判据物：`Scripts/check-rule-schema.py`\n")
    coverage_cases = [
        ("项目册还留着落点表行 ⇒ 判红（映射只写在通用册条文里）", _gen_ok,
         "| #01 | `Scripts/check-rule-schema.py` | C3 | 甲乙丙丁 |", True),
        ("项目册没有落点表、条文的判据物对得上 ⇒ 放行", _gen_ok,
         "> **术语对应**：入口页 = `AGENTS.md`。", False),
        ("判据物指向不存在的文件 ⇒ 判红", "第一条【甲乙丙丁】\n（四）**判据**：【机判】判据物：`Scripts/no-such-gate.py`\n",
         "", True),
        ("【机判】条写了「判据物：未钉」⇒ 判红（基线已是 0：未钉不许存在）",
         "第一条【甲乙丙丁】\n（四）**判据**：【机判】判据物：未钉（造不出负例）\n", "", True),
    ]
    for name, g, pr, want_red in coverage_cases:
        got = landing_drift(g, pr) or judge_refs(g)
        ok_case = bool(got) == want_red
        print(("  ✓ " if ok_case else "  ✗ ") + f"{name} ⇒ {'判红' if got else '放行'}")
        if ok_case:
            ok += 1

    # 跨册同名（2026-11-25 新增，配套项目册第一条）
    _c = "第一条【甲乙丙丁】\n（四）**判据**：【人判】看人。\n"
    cross_cases = [
        ("两册同名条文 ⇒ 判红（规矩只能住一册）", _c, _c, True),
        ("两册不同名 ⇒ 放行", _c, "第二条【戊己庚辛】\n（四）**判据**：【人判】看人。\n", False),
    ]
    for name, g, pr, want_red in cross_cases:
        got = cross_book_dup(g, pr)
        ok_case = bool(got) == want_red
        print(("  ✓ " if ok_case else "  ✗ ") + f"{name} ⇒ {'判红' if got else '放行'}")
        if ok_case:
            ok += 1

    # 一条正文里同一个款出现两次（2026-11-23 重排把正文贴了两遍，旧判据没拦）
    dup_cases = [
        ("款各出现一次 ⇒ 绿",
         "第一条【甲乙】\n（一）**是什么**：够八个字的正文。\n（四）**判据**：【机判】`true`\n", False),  # rule-refs:fixture
        ("（一）是什么 出现两次 ⇒ 红",
         "第一条【甲乙】\n（一）**是什么**：够八个字的正文。\n（四）**判据**：【机判】`true`\n"
         "（一）**是什么**：够八个字的正文。\n（四）**判据**：【机判】`true`\n", True),  # rule-refs:fixture
        ("同一句贴两遍 ⇒ 红",  # rule-refs:fixture
         "第一条【甲乙】\n（一）**是什么**：这句话够长到会被判重因为它的字数超过二十五字以上了。"
         "这句话够长到会被判重因为它的字数超过二十五字以上了。\n（四）**判据**：【机判】`true`\n", True),
    ]
    for name, text, want_red in dup_cases:
        got = duplicate_fields(text)
        ok_case = bool(got) == want_red
        print(("  ✓ " if ok_case else "  ✗ ") + f"{name} ⇒ {'判红' if got else '放行'}")
        if ok_case:
            ok += 1

    total_cases = len(cases) + len(drift_cases) + len(term_cases) + len(structure_cases) + len(genre_cases) + len(bare_cases) + len(why_cases) + len(dup_cases) + len(pre_cases) + len(num_cases) + len(ref_cases) + len(coverage_cases) + len(cross_cases)
    print(f"自检 {ok}/{total_cases} 达到预期")
    return 0 if ok == total_cases else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
