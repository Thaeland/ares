"""Report how far our Hermes pin and fork are behind NousResearch/hermes-agent.

Does not merge, rebase, or assign Copilot. Exit 0 when both are caught up, 2 when
upstream has commits we do not, 1 on a bad response.
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

UPSTREAM = "NousResearch/hermes-agent"
FORK = "rusty4444/hermes-agent"
LOCK = Path("android/local-runtime/runtime-artifacts.lock.json")


def summarize(pin: str, pin_compare: dict, fork_sha: str, fork_compare: dict) -> dict:
    pin_behind = int(pin_compare["ahead_by"])
    fork_behind = int(fork_compare["ahead_by"])
    fork_unique = int(fork_compare["behind_by"])
    return {
        "upstream": UPSTREAM,
        "fork": FORK,
        "mobile_pin": pin,
        "mobile_pin_behind": pin_behind,
        "fork_main": fork_sha,
        "fork_main_behind": fork_behind,
        "fork_commits_not_upstream": fork_unique,
        "behind": pin_behind > 0 or fork_behind > 0,
    }


def _gh_json(args: list[str]) -> dict:
    result = subprocess.run(
        ["gh", "api", *args],
        check=True,
        capture_output=True,
        text=True,
    )
    payload = json.loads(result.stdout)
    if not isinstance(payload, dict):
        raise SystemExit("gh api did not return an object")
    return payload


def live_report(root: Path) -> dict:
    lock = json.loads((root / LOCK).read_text())
    pin = lock["hermes_fork"]["upstream_base_commit"]
    pin_compare = _gh_json(
        [f"repos/{UPSTREAM}/compare/{pin}...main", "--jq", "{ahead_by:.ahead_by,behind_by:.behind_by}"]
    )
    fork_commit = _gh_json([f"repos/{FORK}/commits/main", "--jq", "{sha:.sha}"])
    fork_sha = fork_commit["sha"]
    fork_compare = _gh_json(
        [
            f"repos/{UPSTREAM}/compare/{fork_sha}...main",
            "--jq",
            "{ahead_by:.ahead_by,behind_by:.behind_by}",
        ]
    )
    return summarize(pin, pin_compare, fork_sha, fork_compare)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path("."))
    args = parser.parse_args()
    report = live_report(args.root)
    json.dump(report, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 2 if report["behind"] else 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except subprocess.CalledProcessError as exc:
        sys.stderr.write((exc.stderr or "gh api failed")[-500:])
        raise SystemExit(1)
