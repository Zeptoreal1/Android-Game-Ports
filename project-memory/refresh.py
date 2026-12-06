"""Filter first-party run metadata into a private, bounded project timeline."""
import json
import re
import sys
import subprocess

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

JOB_NAMES = {"build": "build", "startup (story)": "story", "startup (freeplay)": "freeplay"}
STEP_NAMES = {
    "Build original V4 assets and source for Android ARM64": "compile_android",
    "Save signed candidate for private testing only": "save_signed_candidate",
    "Get the exact signed candidate": "fetch_candidate",
    "Inspect original asset paths inside the signed APK": "inspect_package",
    "Install, dismiss the original warning and enter the main menu": "run_android_smoke_test",
    "Save real emulator screenshots and logs": "save_emulator_evidence",
}
ARTIFACT_NAMES = {
    "impostor-v4-clean-arm64-candidate": "signed_apk_zip",
    "impostor-v4-clean-build-evidence": "compiler_evidence",
    "impostor-v4-menu-repair-story": "story_evidence",
    "impostor-v4-menu-repair-freeplay": "freeplay_evidence",
}

def good_id(value):
    return type(value) is int and value > 0

def state(item):
    raw = item.get("status")
    if not isinstance(raw, str):
        return "unknown"
    if raw in ACTIVE:
        return raw
    end = item.get("conclusion")
    return end if raw == "completed" and isinstance(end, str) and end in CONCLUSIONS else "unknown"

def evidence(run, jobs, artifacts):
    chosen = {}
    for job in jobs.get("jobs", []):
        key = JOB_NAMES.get(job.get("name"))
        jid = job.get("id")
        if key is None or not good_id(jid) or job.get("head_sha") != run["head_sha"]:
            continue
        if key in chosen and chosen[key]["job_id"] >= jid:
            continue
        steps = {}
        for step in job.get("steps", []):
            k = STEP_NAMES.get(step.get("name"))
            if k:
                steps[k] = state(step)
        chosen[key] = {"job_id": jid, "status": state(job),
                       "job_url": f"https://github.com/{REPO}/actions/runs/{run['run_id']}/job/{jid}",
                       "checks": steps}
    outputs = {}
    for item in artifacts.get("artifacts", []):
        key = ARTIFACT_NAMES.get(item.get("name"))
        aid = item.get("id")
        size = item.get("size_in_bytes")
        if key is None or not good_id(aid) or item.get("expired") is not False or not good_id(size):
            continue
        if key not in outputs or outputs[key]["artifact_id"] < aid:
            outputs[key] = {"artifact_id": aid, "bytes": size}
    return {"jobs": chosen, "artifacts": outputs}

def gh(path):
    value = subprocess.run(["gh", "api", path], capture_output=True, check=True, timeout=20, text=True)
    return json.loads(value.stdout)

def enrich(timeline):
    for run in timeline["runs"]:
        root = f"repos/{REPO}/actions/runs/{run['run_id']}"
        run.update(evidence(run, gh(root + "/jobs?per_page=30"), gh(root + "/artifacts?per_page=30")))
    timeline["schema"] = 2
    return timeline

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
    sample = out["runs"][1]
    job = {"name":"startup (story)", "id":21, "head_sha": sample["head_sha"], "status":"completed",
           "conclusion":"failure", "steps":[{"name":"secret body","status":"completed","conclusion":"success"},
           {"name":"Save real emulator screenshots and logs","status":"completed","conclusion":"success"}]}
    e = evidence(sample, {"jobs":[job,dict(job,id=22,head_sha="0"*40)]},
                 {"artifacts":[{"id":91,"name":"impostor-v4-menu-repair-story","expired":False,"size_in_bytes":45},
                               {"id":92,"name":"other","expired":False,"size_in_bytes":45}]})
    assert e["jobs"]["story"]["job_id"] == 21 and e["jobs"]["story"]["status"] == "failure"
    assert e["jobs"]["story"]["checks"] == {"save_emulator_evidence":"success"}
    assert e["artifacts"] == {"story_evidence":{"artifact_id":91,"bytes":45}}

if __name__ == "__main__":
    self_test()
    with open(sys.argv[1], encoding="utf-8") as source:
        timeline = collect(json.load(source))
    if "--with-actions" in sys.argv[2:]:
        timeline = enrich(timeline)
    print(json.dumps(timeline, indent=2))
