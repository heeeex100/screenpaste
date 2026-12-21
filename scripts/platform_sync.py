"""Report client changes for review. Only --fetch touches remote-tracking refs."""
import argparse
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
LEDGER = "docs/双端同步.md"
CLIENTS = {
    "Windows": ("src/", "tests/", "Capin.cmd", "Run.ps1", "Screenpaste.slnx"),
    "macOS": ("macos/Sources/", "macos/Tests/", "macos/Packaging/", "macos/Scripts/", "macos/Package.swift"),
}


def git(*args):
    return subprocess.check_output(["git", "-c", "core.quotePath=false", *args],
                                   cwd=ROOT, encoding="utf-8").strip()


def review(base, head):
    """Check the whole PR, allowing a separate handoff commit."""
    files = git("diff", "--name-only", "--no-renames", base, head).splitlines()
    touched = False
    for name, paths in CLIENTS.items():
        changed = [f for f in files if f.startswith(paths)]
        if changed:
            touched = True
            print(f"## {name} 变更")
            for path in changed:
                print(f"- `{path}`")
    if not touched:
        return 0
    added = git("diff", "--unified=0", base, head, "--", LEDGER)
    if not re.search(r"^\+\|[^\n]+\| *(已对齐|待同步|平台专属) *\|[^\n]+\|", added, re.M):
        print(f"请在 {LEDGER} 记录本次行为变化、另一端影响及验证结果。")
        return 1
    print(f"已更新 {LEDGER}，请复核另一端的实际行为。")
    return 0


def pending():
    ledger = (ROOT / LEDGER).read_text(encoding="utf-8")
    tips = ["HEAD"]
    if git("branch", "--remotes", "--list", "origin/main"):
        tips.append("origin/main")
    else:
        print("未找到 origin/main，仅检查本地历史。")
    # Only use commits available in this checkout. Squashed or shallow histories
    # must not silently report a clean comparison.
    markers = re.findall(r"^已核对提交 +`([0-9a-f]{7,40})`", ledger, re.M)
    if not markers or git("rev-parse", "--is-shallow-repository") == "true":
        raise ValueError("缺少核对记录或 Git 历史不完整，请取得完整历史后重试。")
    for marker in markers:
        git("rev-parse", "--verify", marker + "^{commit}")
    for name, paths in CLIENTS.items():
        print(f"## {name} 此前未核对的提交")
        changes = git("log", "--oneline", "--full-history", "--simplify-merges", *tips,
                      "--not", *markers, "--", *paths)
        print(changes or "无新增提交")
        uncommitted = git("status", "--short", "--", *paths)
        if uncommitted:
            print("本地未提交文件")
            print(uncommitted)
    print("## 已知待同步项")
    for row in ledger.splitlines():
        if "| 待同步 |" in row:
            print(row)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--fetch", action="store_true", help="先刷新 origin/main，不合并代码")
    mode.add_argument("--base", help="检查从指定提交到 HEAD 的双端记录")
    args = parser.parse_args()
    if args.base:
        return review(args.base, "HEAD")
    if args.fetch:
        git("fetch", "origin", "main:refs/remotes/origin/main")
    pending()
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (subprocess.CalledProcessError, ValueError) as error:
        print(f"无法完成双端检查，{error}", file=sys.stderr)
        sys.exit(2)
