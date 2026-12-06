"""Filter first-party run metadata into a private, bounded project timeline."""
import json
import re
import sys

REPO = "Zeptoreal1/Android-Game-Ports"
BRANCH = "impostor-v4-menu-repair"
PATH = ".github/workflows/impostor-v4-menu-repair.yml"
CONCLUSIONS = {"success", "failure", "cancelled", "skipped", "neutral",
               "timed_out", "action_required", "startup_failure", "stale"}
ACTIVE = {"queued", "in_progress", "waiting", "pending", "requested"}

def collect(payload):
    rows = {}
    for run in payload.get("workflow_runs", []):
        if run.get("head_branch") != BRANCH or run.get("path") != PATH:
            continue
        if (run.get("head_repository") or {}).get("full_name") != REPO:
            continue
        number, sha = run.get("id"), run.get("head_sha")
        if type(number) is not int or number <= 0 or not isinstance(sha, str) or not re.fullmatch(r"[0-9a-f]{40}", sha):
            continue
        status = run.get("status")
        if status == "completed":
            conclusion = run.get("conclusion")
            if conclusion not in CONCLUSIONS:
                continue
            state = conclusion
        elif status in ACTIVE:
            state = status
        else:
            continue
        rows[number] = {"run_id": number, "head_sha": sha, "status": state,
                        "run_url": f"https://github.com/{REPO}/actions/runs/{number}"}
    return {"schema": 1, "repository": REPO, "branch": BRANCH,
            "runs": [rows[n] for n in sorted(rows, reverse=True)[:8]],
            "note": "Workflow status is not proof of gameplay."}

def self_test():
    base = {"head_branch": BRANCH, "path": PATH, "head_repository": {"full_name": REPO},
            "id": 10, "head_sha": "a" * 40, "status": "completed", "conclusion": "failure",
            "display_title": "UNTRUSTED TEXT", "log": "NOT FOR CHECKPOINT"}
    rows = [base, dict(base, id=11, head_branch="other"), dict(base, id="12"),
            dict(base, id=13, head_repository={"full_name": "other/repo"}),
            dict(base, id=14, status="queued"), dict(base, id=15, head_sha="bad")]
    out = collect({"workflow_runs": rows})
    assert [r["run_id"] for r in out["runs"]] == [14, 10]
    assert [r["status"] for r in out["runs"]] == ["queued", "failure"]
    assert "UNTRUSTED TEXT" not in json.dumps(out) and "NOT FOR CHECKPOINT" not in json.dumps(out)

if __name__ == "__main__":
    self_test()
    with open(sys.argv[1], encoding="utf-8") as source:
        print(json.dumps(collect(json.load(source)), indent=2))
