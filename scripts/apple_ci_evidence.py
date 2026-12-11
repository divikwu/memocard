"""Find successful Apple jobs for the exact squash-merged PR tree."""
import json
import os
from pathlib import Path
import subprocess

APPLE = ("native-surfaces", "release-native", "build-service")


def evidence(repo, base, merged, parents, tree, api):
    if parents != [base]:
        return {}
    for pr in api(f"commits/{merged}/pulls"):
        if not (pr["merged_at"] and pr["merge_commit_sha"] == merged
                and pr["base"]["ref"] == "main" and pr["base"]["repo"]["full_name"] == repo
                and pr["head"]["repo"]["full_name"] == repo):
            continue
        head = pr["head"]["sha"]
        marker = f"Verified PR {pr['number']} {tree} {base} {head}"
        runs = api(f"actions/workflows/verify.yml/runs?event=pull_request&head_sha={head}&status=success&per_page=10")
        for run in runs["workflow_runs"]:
            if run["head_repository"]["full_name"] != repo or run["head_sha"] != head:
                continue
            jobs = api(f"actions/runs/{run['id']}/jobs?per_page=100")["jobs"]
            passed = {job["name"]: job for job in jobs if job["conclusion"] == "success"}
            if any(step["name"] == marker and step["conclusion"] == "success"
                   for step in passed.get("release", {}).get("steps", [])):
                return {job: run["id"] for job in APPLE if job in passed}
    return {}


if __name__ == "__main__":
    reused = {}
    try:
        env = os.environ
        event = json.loads(Path(env["GITHUB_EVENT_PATH"]).read_text())
        sha, tree, *parents = subprocess.check_output(["git", "log", "-1", "--format=%H %T %P"], text=True).split()
        if (env["GITHUB_EVENT_NAME"] == "push" and event["ref"] == "refs/heads/main"
                and event["before"] == env["VERIFIED_MAIN"] and sha == event["after"]):
            repo = env["GITHUB_REPOSITORY"]

            def api(endpoint):
                return json.loads(subprocess.check_output(["gh", "api", f"repos/{repo}/{endpoint}"], timeout=15))

            reused = evidence(repo, event["before"], sha, parents, tree, api)
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        print(f"PR evidence unavailable ({type(error).__name__}). Running Apple checks.")
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("jobs=" + json.dumps(reused), file=output)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        for job, run in reused.items():
            print(f"- {job} verified in [PR run {run}](https://github.com/{repo}/actions/runs/{run}).", file=summary)
