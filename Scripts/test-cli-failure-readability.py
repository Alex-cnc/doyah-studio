#!/usr/bin/env python3
"""负例：`Scripts/check-cli-failure-readability.py`（闭环第 15 项）**红得出来吗**。

**为什么单开一个脚本**：门禁绿着只能说明「现在没违规」，**不能**说明它看得见违规 ——
本工程已经栽过三次（L-04「失败只记进没人读的变量」、L-05「断言被删也照绿」、第 14 项
「删掉两处出口里的一处仍能顶数」），所以每条新门禁都配一组负例：**写坏 → 必须报红 → 点名哪一处**。

**做法**：不改真仓库的文件，而是把**必要的几个文件**拷进临时目录，在副本上写坏、
把门禁指过去（`--root`）。本轮这组负例要删调用、改兜底、写大处数，还要把**渠道字段的两半**
（队列 L-66 口径 ①）逐个写坏：显示点取回原串、JSON 里摘掉人话字段、两半被并回一份、
生产点不填人话，以及 **MCP 载荷的两半**（队列 L-66 ㈡）写坏：载荷对调两半、摘掉人话字段、
原串被人话顶替、三处失败少一处、`finish` 退回单串 —— 一旦中途失败，真仓库会被留在半坏状态；副本上折腾没有这个代价
（跑完断言真仓库一个字节没动）。

用法：`python3 Scripts/test-cli-failure-readability.py`
"""

import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GATE_NAME = "check-cli-failure-readability.py"
LEDGER_REL = "Scripts/cli-failure-readability.json"

FILES = [
    "Package.swift",
    "CLI/main.swift",
    "CLI/CLIFailureText.swift",
    "CLI/AgentStreamCommand.swift",
    "CLI/PluginCommands.swift",
    # 台账 `outputScan.files` 里登记了它（`CLI/AgentIMCommand.swift` 的失败路径走 `CLIFailureText`）
    # ⇒ 副本必须带上：少带一个，夹具就因「扫描目标不存在」判红，两条例（注释假输出 / 面内新增登记）
    # 会红在错误的原因上（2026-11-03 实测：`cli-failure-readability` 族 32/34）。
    "CLI/AgentIMCommand.swift",
    "App/Utilities/ErrorPresenter.swift",
    "App/AppState.swift",
    # 2026-12-14 跟版：查询族搬进 `DoyahQueryCore` —— 维护任务的失败提示行与「渠道字段两半」
    # 的生产点随族进了插件（`Plugins/Query/Sources/QueryFeature+Statements.swift`）⇒ 副本必须带上
    # 它，否则「生产点台账指向的文件不存在」会让好几例红在别的原因上。
    "Plugins/Query/Sources/QueryFeature+Statements.swift",
    "Core/ConnectionFailure.swift",
    "Core/MaintenancePlan.swift",
    "Core/MCPSession.swift",
    "Core/AICaptureUltra.swift",
    "Scripts/test-cli-failure-readability.sh",
    "Scripts/test-mcp.sh",
]

passed: list[str] = []
failed: list[str] = []


def record(ok: bool, label: str, detail: str = "") -> None:
    (passed if ok else failed).append(label)
    print(f"  {'✅' if ok else '❌'} {label}" + (f"  —— {detail}" if detail and not ok else ""))


def make_tree() -> Path:
    tree = Path(tempfile.mkdtemp(prefix="doyah-cli-readability-"))
    (tree / "Scripts").mkdir(parents=True, exist_ok=True)
    for rel in FILES:
        destination = tree / rel
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / rel, destination)
    shutil.copy2(ROOT / "Scripts" / GATE_NAME, tree / "Scripts" / GATE_NAME)
    shutil.copy2(ROOT / LEDGER_REL, tree / LEDGER_REL)
    return tree


def run_gate(tree: Path) -> tuple[int, str]:
    proc = subprocess.run(
        [sys.executable, str(tree / "Scripts" / GATE_NAME), "--root", str(tree), "--json"],
        capture_output=True, text=True,
    )
    try:
        data = json.loads(proc.stdout)
        return proc.returncode, "；".join(data.get("problems", []))
    except json.JSONDecodeError:
        return proc.returncode, proc.stdout + proc.stderr


def edit(tree: Path, rel: str, transform) -> None:
    path = tree / rel
    path.write_text(transform(path.read_text(encoding="utf-8")), encoding="utf-8")


def ledger_of(tree: Path) -> dict:
    return json.loads((tree / LEDGER_REL).read_text(encoding="utf-8"))


def write_ledger(tree: Path, data: dict) -> None:
    (tree / LEDGER_REL).write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")


def expect(label: str, mutate, needle: str) -> None:
    """拷一棵新树 → 写坏 → 门禁必须报红且点名 needle。"""
    tree = make_tree()
    try:
        mutate(tree)
        code, problems = run_gate(tree)
        if code == 0:
            record(False, label, "门禁没报红（写坏了它还是绿的）")
        elif needle not in problems:
            record(False, label, f"报红了但没提到「{needle}」：{problems[:220]}")
        else:
            record(True, label)
    finally:
        shutil.rmtree(tree, ignore_errors=True)



def expect_green(label: str, mutate) -> None:
    """拷一棵新树 → 只做「本来就不该报红」的改动 → 门禁必须**仍是绿的**（对手臂）。

    为什么要有对手臂：注释 / 字符串里的记号被判成代码时，**一句说明注释就能把绿变红** ——
    这类假阳只有「改动不该报红」的断言抓得住（样本 67 的 ㈠）。
    """
    tree = make_tree()
    try:
        mutate(tree)
        code, problems = run_gate(tree)
        if code == 0:
            record(True, label)
        else:
            record(False, label, "门禁报红了（这条改动不该报红）：" + problems[:220])
    finally:
        shutil.rmtree(tree, ignore_errors=True)


def main() -> int:
    before = {rel: hashlib.sha256((ROOT / rel).read_bytes()).hexdigest() for rel in FILES}
    print("== 0) 前提：真仓库上这条门禁现在是绿的（负例才有意义）")
    proc = subprocess.run([sys.executable, str(ROOT / "Scripts" / GATE_NAME), "--json"],
                          capture_output=True, text=True)
    if proc.returncode != 0:
        record(False, "真仓库上应该是绿的", proc.stdout[:200] + proc.stderr[:200])
        return 1
    record(True, "真仓库上应该是绿的（负例才有意义）")

    print("\n== A) 新增一处裸的英文失败输出（有人照着老写法加了一条 catch）")

    def add_bare_site(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "    static func main() async {",
            "    static func main() async {\n"
            "        do { try JSONSerialization.jsonObject(with: Data()) }\n"
            "        catch { print(\"新功能失败：\\(error.localizedDescription)\") }\n",
            1))

    expect("裸英文失败输出 → 报红并点名行号与标签", add_bare_site, "裸的英文失败输出")

    print("\n== B) 老写法回来了：把某一处改回直接打原始串")

    def revert_one(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            'print("列出表失败：\\(CLIFailureText.oneLine(error))")',
            'print("列出表失败：\\(error.localizedDescription)")', 1))

    expect("改回直接打原始串 → 报红并点名「列出表失败」", revert_one, "列出表失败")

    print("\n== C) 只留一个不接线的入口（helper 在、调用全删）")

    def unwire(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace("CLIFailureText.oneLine(error)", "error.localizedDescription"))

    expect("入口没人用 → 报红（反向棘轮）", unwire, "只剩")

    print("\n== D) 口径被改：入口里不再走中性归因那一档")

    def drop_neutral(tree: Path) -> None:
        edit(tree, "CLI/CLIFailureText.swift", lambda text: text.replace(
            "ConnectionFailure.describeNonConnection(error)", "nil", 1))

    expect("中性归因那一档被删 → 报红", drop_neutral, "describeNonConnection")

    print("\n== E) 口径被改：认不出时套一句「连接失败」（R-051 的老毛病）")

    def claim_connection(tree: Path) -> None:
        edit(tree, "CLI/CLIFailureText.swift", lambda text: text.replace(
            "        // 认不出：**原样**返回，不猜测、不套方向结论（口径第 3 条）。\n        return raw",
            "        return \"连接数据库失败：\" + raw", 1))

    expect("认不出却给方向结论 → 报红", claim_connection, "return raw")

    print("\n== F) 原始串的另一半被删：调试转储没了")

    def drop_dump(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace("print(String(reflecting: error))", ""))

    expect("调试转储被删 → 报红", drop_dump, "调试转储")

    print("\n== G) 台账撒谎：入口处数写大")

    def inflate(tree: Path) -> None:
        data = ledger_of(tree)
        data["entryPoint"]["minCallSites"] = 999
        write_ledger(tree, data)

    expect("处数写大 → 报红", inflate, "台账要求至少")

    print("\n== H) 台账陈了：例外条目指向已经不存在的东西")

    def stale_exemption(tree: Path) -> None:
        data = ledger_of(tree)
        data["exemptions"][0]["anchor"] = "print(\"早就没有这行了\\(error.localizedDescription)\")"
        write_ledger(tree, data)

    expect("陈旧例外条目 → 报红", stale_exemption, "陈旧条目要删")

    print("\n== I) 渠道字段的处数对不上（代码变了，台账没跟）")

    def drift_plumbing(tree: Path) -> None:
        data = ledger_of(tree)
        for item in data["plumbing"]:
            if item["anchor"] == "raw: error.localizedDescription,":
                item["count"] = 7
                break
        write_ledger(tree, data)

    expect("渠道字段处数对不上 → 报红", drift_plumbing, "处数对不上")

    print("\n== J) 证据断言被删（脚本还在、判据没了）")

    def drop_assertion(tree: Path) -> None:
        edit(tree, "Scripts/test-cli-failure-readability.sh", lambda text: text.replace(
            "服务端把这次查询取消了", "（断言被删）"))

    expect("证据脚本缺关键断言 → 报红", drop_assertion, "断言不在位")

    print("\n== L) 服务端原话那一档被摘（链里少了 describeServerSide —— 查询类错误又只剩英文串）")

    def drop_server_side(tree: Path) -> None:
        edit(tree, "CLI/CLIFailureText.swift", lambda text: text.replace(
            "\n            ?? ConnectionFailure.describeServerSide(error)", "", 1))

    expect("链里少了服务端原话那一档 → 报红", drop_server_side, "describeServerSide")

    print("\n== M) 顺序写反：服务端原话排到「认不出就原样」之后（这一档永远走不到）")

    def server_side_after_fallback(tree: Path) -> None:
        def move(text: str) -> str:
            call = "            ?? ConnectionFailure.describeServerSide(error)\n"
            assert call in text, "夹具锚点没找到 —— 链的写法变了，先更新这条负例"
            # 摘出来、挪到「认不出就原样」**之后**（顺序反了这一档永远走不到）
            return text.replace(call, "", 1).replace(
                "        return raw",
                "        return raw\n" + call.rstrip("\n"), 1)

        edit(tree, "CLI/CLIFailureText.swift", move)

    expect("服务端原话排在兜底之后 → 报红", server_side_after_fallback, "顺序反了")

    print("\n== N) 能力被削：那一档不再读服务端消息（serverInfo）")

    def drop_server_info(tree: Path) -> None:
        edit(tree, "Core/ConnectionFailure.swift", lambda text: text.replace(
            "message: psql.serverInfo?[.message],", "message: nil,", 1))

    expect("不读 serverInfo 的 message → 报红", drop_server_info, "serverInfo?[.message]")

    print("\n== O) 界面侧没接：ErrorPresenter 少了这一档（英文译文只被中文语境引用）")

    def drop_presenter(tree: Path) -> None:
        edit(tree, "App/Utilities/ErrorPresenter.swift", lambda text: text.replace(
            "ConnectionFailure.describeServerSide(error, language: LocalizationManager.shared.effectiveLanguage)",
            "nil", 1))

    expect("界面侧没接这一档 → 报红", drop_presenter, "ErrorPresenter")

    print("\n== P) 主路里又抄一份可读化链（加一档要回来改多处）")

    def copy_chain_back(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "            print(CLIFailureText.block(error))",
            "            if let neutral = ConnectionFailure.describeNonConnection(error) { print(neutral.fullText) }\n"
            "            else { print(CLIFailureText.block(error)) }", 1))

    expect("主路又抄一份链 → 报红", copy_chain_back, "又抄了一份")

    print("\n== Q) 渠道字段两半（队列 L-66）：命令行显示点又取回原串那一半")

    def display_raw_again(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            'case .failed(let note): state = "失败（\\(note.readable)）"',
            'case .failed(let note): state = "失败（\\(note.raw)）"', 1))

    expect("CLI 显示点取原串 → 报红", display_raw_again, "原串那一半")

    print("\n== R) 同题：界面失败提示行又取回原串那一半（界面这条路最容易被漏掉）")

    def app_display_raw(tree: Path) -> None:
        edit(tree, "Plugins/Query/Sources/QueryFeature+Statements.swift", lambda text: text.replace(
            "maintenanceMessage = L(.maintenanceFailedOne, task.id, failure.readable)",
            "maintenanceMessage = L(.maintenanceFailedOne, task.id, failure.raw)", 1))

    expect("界面显示点取原串 → 报红", app_display_raw, "原串那一半")

    print("\n== S) 同题：机器载荷里的人话字段被摘掉（口径 ① 只落了一半）")

    def drop_human_field(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            '+ "\\"failureReasonHuman\\":\\(jsonQuoted(note.readable))"', '+ ""', 1))

    expect("JSON 少人话字段 → 报红", drop_human_field, "机器载荷字段")

    print("\n== T) 同题：两半被并回一份（失败态不再带两半）")

    def merge_halves(tree: Path) -> None:
        edit(tree, "Core/MaintenancePlan.swift", lambda text: text.replace(
            "public let readable: String", "public let human: String", 1))

    expect("两半被并回一份 → 报红", merge_halves, "readable")

    print("\n== U) 同题：生产点不再填人话（人话那一半没人算出来）")

    def producer_without_human(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "readable: CLIFailureText.oneLine(error)", "readable: error.localizedDescription", 1))

    expect("生产点不填人话 → 报红", producer_without_human, "生产点")

    print("\n== V) MCP 载荷两半（队列 L-66 ㈡）：载荷里 `text` 被换成人话（两半对调）")

    def swap_payload_halves(tree: Path) -> None:
        edit(tree, "Core/MCPSession.swift", lambda text: text.replace(
            '"text": .string(raw),', '"text": .string(human),', 1))

    expect("MCP 载荷对调两半 → 报红", swap_payload_halves, "原串被换成了人话")

    print("\n== W) 同题：载荷里的人话字段被摘掉（口径 ① 只落了一半）")

    def drop_payload_human(tree: Path) -> None:
        edit(tree, "Core/MCPSession.swift", lambda text: text.replace(
            '                    "textHuman": .string(human),\n', "", 1))

    expect("MCP 载荷少人话字段 → 报红", drop_payload_human, "人话那一半必须真的出现在机器载荷里")

    print("\n== X) 同题：生产点的原串那一半被人话顶替（机器载荷会跟着变中文）")

    def producer_raw_becomes_human(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "        let raw = error.localizedDescription", "        let raw = CLIFailureText.oneLine(error)", 1))

    expect("MCP 生产点原串被顶替 → 报红", producer_raw_becomes_human, "原串那一半")

    print("\n== Y) 同题：三处失败少一处（某一处改回单串）")

    def one_site_back_to_single(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "                return mcpFailure(error)\n",
            "                return .single(error.localizedDescription, isError: true)\n", 1))

    expect("MCP 失败生产点少一处 → 报红", one_site_back_to_single, "失败生产点实际")

    print("\n== Z) 同题：载荷形状退回一个串（`finish` 又只收 `text`）")

    def finish_back_to_single_string(tree: Path) -> None:
        edit(tree, "Core/MCPSession.swift", lambda text: text.replace(
            "finish(_ invocation: Invocation, result: MCPToolResult)",
            "finish(_ invocation: Invocation, text result: String)", 1))

    expect("MCP 载荷形状退回单串 → 报红", finish_back_to_single_string, "MCPToolResult")

    print("\n== AA) 注释不是代码：注释里那一串不算「打给用户看的失败输出」（对手臂：必须**仍绿**）")

    def commented_fake_site(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "    static func main() async {",
            "    static func main() async {\n"
            "        // print(\"新功能失败：\\(error.localizedDescription)\")\n",
            1))

    expect_green("注释里的假输出 → 仍绿（注释不是代码）", commented_fake_site)

    print("\n== AB) 同一形状写成真代码（对手臂的对手臂：这条必须报红）")

    def real_fake_site(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "    static func main() async {",
            "    static func main() async {\n"
            "        print(\"新功能失败：\\(error.localizedDescription)\")\n",
            1))

    expect("同一串写成真代码 → 报红并点名行号与标签", real_fake_site, "裸的英文失败输出")

    print("\n== AC) 行尾注释冒充入口（老写法：真裸英文输出 + 行尾注释里写着该走入口）")

    def trailing_comment_as_entry(tree: Path) -> None:
        edit(tree, "CLI/main.swift", lambda text: text.replace(
            "    static func main() async {",
            "    static func main() async {\n"
            "        print(\"新功能失败：\\(error.localizedDescription)\")  // 应改 CLIFailureText.oneLine(error)\n",
            1))

    expect("真裸英文 + 行尾注释提入口 → 报红（注释不算调用点）", trailing_comment_as_entry, "裸的英文失败输出")

    print("\n== AD) 注释充数：删掉 13 处真调用、补 13 行注释（老写法把注释也算进棘轮）")

    def comments_as_calls(tree: Path) -> None:
        def mutate(text: str) -> str:
            text = text.replace("CLIFailureText.oneLine(error)", "\"失败\"", 13)
            return text.replace(
                "    static func main() async {",
                "    static func main() async {\n"
                + "".join("        // CLIFailureText.oneLine(error)\n" for _ in range(13)),
                1)
        edit(tree, "CLI/main.swift", mutate)

    expect("注释里的入口记号 → 不算调用点（棘轮报红）", comments_as_calls, "入口只剩")

    print("\n== AE) 面：面内新增一份源码，台账没跟（面从 `Package.swift` 的 target 目录现读）")

    def unregistered_face_file(tree: Path) -> None:
        (tree / "CLI" / "Extra67.swift").write_text("import Foundation\n\n// 面内新增的一份源码（台账未登记）\n", encoding="utf-8")

    expect("面内新增文件未登记 → 报红并点名文件", unregistered_face_file, "Extra67.swift")

    print("\n== AF) 对手臂：同一份新文件登记进台账（面一致 ⇒ 绿）")

    def registered_face_file(tree: Path) -> None:
        (tree / "CLI" / "Extra67.swift").write_text("import Foundation\n\n// 面内新增的一份源码（已登记）\n", encoding="utf-8")
        data = ledger_of(tree)
        data["outputScan"]["files"].append("CLI/Extra67.swift")
        write_ledger(tree, data)

    expect_green("面内新增文件登记进台账 → 仍绿", registered_face_file)

    print("\n== AG) 台账登记了面外的东西（登记错了或者目标换了）")

    def ledger_outside_face(tree: Path) -> None:
        data = ledger_of(tree)
        data["outputScan"]["files"].append("CLI/Nowhere.swift")
        write_ledger(tree, data)

    expect("台账登记面外文件 → 报红", ledger_outside_face, "面外")

    print("\n== K) 真仓库一个字节没动（负例都在副本上做）")
    changed = [rel for rel, digest in before.items() if hashlib.sha256((ROOT / rel).read_bytes()).hexdigest() != digest]
    record(not changed, "负例没有把真仓库写坏（副本上折腾）", "被改： " + "、".join(changed))

    print()
    print(f"通过 {len(passed)} 项，失败 {len(failed)} 项")
    if failed:
        for label in failed:
            print(f"  ❌ {label}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
