#!/usr/bin/env python3
"""Fail-closed, read-only review and exact-head CI gate. No signing or build."""
import argparse
import datetime as dt
import json
import os
from pathlib import Path
import re
import stat
import sys
import urllib.error
import urllib.parse
import urllib.request

REPO = "riccardopinato/Battery_Guard"
REPO_ID = 1379672688
WORKFLOW_ID = 363358230
WORKFLOW_FILE = ".github/workflows/build-apk.yml"
RUN_NAME = "Battery Guard CI"
SHA = re.compile(r"[0-9a-f]{40}\Z")
LOGIN = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9-]{0,38}\Z")
MAX_USER_ID = 2**63 - 1
MAX_TRUSTED_REVIEWERS = 32
POLICY_PATH = Path(__file__).resolve().parents[1] / ".github" / "d5-trusted-reviewers.json"
POLICY_SCHEMA = "battery-guard-d5-reviewers/v1"


class Rejected(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise Rejected(reason)


def oid(value):
    return isinstance(value, str) and SHA.fullmatch(value) is not None


def same_repo(value):
    return (isinstance(value, dict) and value.get("id") == REPO_ID
            and value.get("full_name") == REPO)


def positive_int(value):
    return type(value) is int and value > 0


def policy_object(items):
    result = {}
    for key, value in items:
        require(key not in result, "duplicate key in protected-main reviewer policy")
        result[key] = value
    return result


def trusted_write_reviewers(path):
    """Read only the policy beside the trusted checkout; no runtime override."""
    require(path.parent.is_dir() and not path.parent.is_symlink(),
            "invalid protected-main reviewer policy directory")
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as handle:
        require(stat.S_ISREG(os.fstat(handle.fileno()).st_mode),
                "protected-main reviewer policy must be a regular file")
        raw = handle.read(1025)
    require(0 < len(raw) <= 1024, "invalid protected-main reviewer policy size")
    policy = json.loads(raw.decode("utf-8"), object_pairs_hook=policy_object)
    require(type(policy) is dict and set(policy) == {"schema", "write_reviewer_ids"}
            and policy["schema"] == POLICY_SCHEMA, "invalid protected-main reviewer policy schema")
    ids = policy["write_reviewer_ids"]
    require(type(ids) is list and len(ids) <= MAX_TRUSTED_REVIEWERS
            and all(positive_int(uid) and uid <= MAX_USER_ID for uid in ids)
            and len(set(ids)) == len(ids), "invalid protected-main reviewer IDs")
    return frozenset(ids)


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class GitHub:
    def __init__(self, token):
        require(bool(token), "missing read-only GitHub token")
        self.token = token
        self.opener = urllib.request.build_opener(NoRedirect)

    def json(self, suffix, **params):
        require(suffix.startswith("/") and not suffix.startswith("//"),
                "invalid GitHub API suffix")
        url = f"https://api.github.com/repos/{REPO}{suffix}"
        if params:
            url += "?" + urllib.parse.urlencode(params)
        req = urllib.request.Request(url, headers={
            "Accept": "application/vnd.github+json",
            "Authorization": "Bearer " + self.token,
            "X-GitHub-Api-Version": "2022-11-28",
        })
        try:
            with self.opener.open(req, timeout=20) as response:
                raw = response.read(8 * 1024 * 1024 + 1)
            require(len(raw) <= 8 * 1024 * 1024, "oversized GitHub API response")
            return json.loads(raw)
        except urllib.error.HTTPError as error:
            raise Rejected(f"GitHub API denied or unavailable (HTTP {error.code})") from None
        except (OSError, ValueError):
            raise Rejected("GitHub API unavailable or invalid response") from None

    def pages(self, suffix, key=None, **params):
        # Complete list or fail closed; an unseen review must never become approval.
        for page in range(1, 11):
            body = self.json(suffix, **params, page=page, per_page=100)
            if key is not None:
                body = body[key]
            require(isinstance(body, list), "invalid GitHub list")
            yield from body
            if len(body) < 100:
                return
        raise Rejected("GitHub list exceeds allowed verification window")


def evaluate(api, candidate, pr_number, designated_ids=frozenset()):
    require(oid(candidate) and positive_int(pr_number), "invalid exact candidate SHA or PR")
    pr_path = f"/pulls/{pr_number}"
    pr = api.json(pr_path)
    require(pr.get("number") == pr_number and positive_int(pr.get("id"))
            and pr.get("state") == "open" and pr.get("merged") is False,
            "PR is not the expected open, unmerged pull request")
    require(same_repo(pr["base"].get("repo")) and same_repo(pr["head"].get("repo"))
            and pr["base"].get("ref") == "main" and pr["head"].get("sha") == candidate,
            "PR must use exact same-repository head and canonical main base")
    main = api.json("/branches/main")["commit"]["sha"]
    require(oid(main), "canonical main SHA unavailable")
    commit = api.json(f"/git/commits/{candidate}")
    tree = commit["tree"]["sha"]
    require(commit.get("sha") == candidate and oid(tree), "exact candidate tree unavailable")

    workflow_path = f"/contents/{WORKFLOW_FILE}"
    base_workflow = api.json(workflow_path, ref=main)
    candidate_workflow = api.json(workflow_path, ref=candidate)
    base_blob = base_workflow.get("sha")
    blob = candidate_workflow.get("sha")
    require(oid(base_blob) and oid(blob) and blob == base_blob
            and candidate_workflow.get("type") == "file"
            and base_workflow.get("type") == "file",
            "candidate must keep the canonical CI workflow unchanged")

    reviews = list(api.pages(pr_path + "/reviews"))
    latest = {}
    author_id = pr["user"]["id"]
    require(positive_int(author_id), "PR author identity unavailable")
    for review in reviews:
        user = review.get("user") or {}
        uid, login = user.get("id"), user.get("login")
        state = review.get("state")
        if state not in {"APPROVED", "CHANGES_REQUESTED", "DISMISSED"}:
            continue
        require(positive_int(uid) and isinstance(login, str) and LOGIN.fullmatch(login)
                and positive_int(review.get("id")) and isinstance(review.get("submitted_at"), str),
                "review identity or date unavailable")
        key = (review["submitted_at"], review["id"])
        if uid not in latest or key > latest[uid][0]:
            latest[uid] = (key, review)
    approvals = []
    for uid, (_, review) in latest.items():
        state = review["state"]
        if state == "CHANGES_REQUESTED":
            if uid != author_id and review.get("author_association") in {
                    "OWNER", "MEMBER", "COLLABORATOR"}:
                raise Rejected("an unresolved changes-requested review blocks the candidate")
        if uid == author_id or state != "APPROVED" or review.get("commit_id") != candidate:
            continue
        if review.get("author_association") not in {"OWNER", "MEMBER", "COLLABORATOR"}:
            continue
        login = review["user"]["login"]
        permission = api.json(f"/collaborators/{login}/permission")
        elevated = (permission.get("permission") in {"admin", "maintain"}
                    or permission.get("role_name") in {"admin", "maintain"})
        designated_write = (uid in designated_ids
                            and review.get("author_association") == "COLLABORATOR"
                            and review["user"].get("type") == "User"
                            and permission.get("permission") == "write"
                            and permission.get("role_name") == "write"
                            and permission.get("user", {}).get("type") == "User")
        if elevated or designated_write:
            permission_id = permission.get("user", {}).get("id")
            require(positive_int(permission_id) and permission_id == uid,
                    "real reviewer permission identity mismatch")
            approvals.append((review, "maintain-or-admin" if elevated else "designated-write"))
    require(approvals, "no independent qualified approval on the exact candidate")

    events = [run for run in api.pages(f"/actions/workflows/{WORKFLOW_ID}/runs",
                                      "workflow_runs", head_sha=candidate, event="pull_request")
              if run.get("head_sha") == candidate and run.get("event") == "pull_request"
              and run.get("workflow_id") == WORKFLOW_ID
              and run.get("path") == WORKFLOW_FILE and run.get("name") == RUN_NAME
              and same_repo(run.get("head_repository")) and same_repo(run.get("repository"))
              and any(
                  link.get("number") == pr_number and link.get("id") == pr["id"]
                  and link.get("head", {}).get("sha") == candidate
                  and link.get("head", {}).get("repo", {}).get("id") == REPO_ID
                  and link.get("base", {}).get("ref") == "main"
                  and link.get("base", {}).get("repo", {}).get("id") == REPO_ID
                  for link in run.get("pull_requests", []))]
    require(events and all(positive_int(x.get("id")) for x in events),
            "no canonical exact-head CI run linked to this PR")
    run = max(events, key=lambda x: x["id"])
    attempt = run.get("run_attempt")
    require(positive_int(attempt) and run.get("status") == "completed"
            and run.get("conclusion") == "success", "latest exact-head run did not succeed")
    jobs = list(api.pages(f"/actions/runs/{run['id']}/attempts/{attempt}/jobs", "jobs"))
    android = [job for job in jobs if job.get("name") == "build-android"]
    require(len(android) == 1, "canonical Android job missing or ambiguous")
    job = android[0]
    require(positive_int(job.get("id")) and job.get("run_id") == run["id"]
            and job.get("run_attempt") == attempt and job.get("head_sha") == candidate
            and job.get("status") == "completed"
            and job.get("conclusion") == "success", "Android job did not succeed")
    for step in ("Checkout", "Assert exact source checkout", "Analyze", "Test",
                 "Android unit tests", "Compile ARM64 debug on PR"):
        values = [x for x in job.get("steps", []) if x.get("name") == step]
        require(len(values) == 1 and values[0].get("status") == "completed"
                and values[0].get("conclusion") == "success", "required exact-head CI step missing")

    # Detect a ref/PR change during API traversal; revalidate before a real signing handoff.
    fresh = api.json(pr_path)
    require(fresh.get("id") == pr["id"] and fresh.get("state") == "open"
            and fresh.get("merged") is False and fresh["head"].get("sha") == candidate
            and api.json("/branches/main")["commit"]["sha"] == main,
            "main or candidate changed during verification")
    return {
        "schema": "battery-guard-d5-provenance/v1",
        "repository": REPO, "repository_id": REPO_ID, "source_sha": candidate,
        "tree_sha": tree, "pr": pr_number, "main_sha_at_check": main,
        "ci_workflow_blob": blob, "ci_run_id": run["id"], "ci_run_attempt": attempt,
        "ci_job_id": job["id"],
        "reviews": [{"id": x["id"], "user": x["user"]["login"], "user_id": x["user"]["id"],
                     "qualification": qualification, "submitted_at": x["submitted_at"]}
                    for x, qualification in sorted(approvals, key=lambda pair: pair[0]["id"])],
        "checked_at_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "scope": "exact-head-source-review-and-debug-ci-only-not-build-or-signing-evidence",
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--pr", required=True, type=int)
    parser.add_argument("--repository", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        require(args.repository == REPO and oid(args.candidate) and positive_int(args.pr),
                "canonical repository, full lowercase SHA and positive PR number required")
        # d5-preflight runs exclusively in the pinned protected-main checkout.
        # Never checkout the candidate or use a dispatch/variable reviewer list.
        designated_ids = trusted_write_reviewers(POLICY_PATH)
        result = evaluate(GitHub(os.environ.get("GH_TOKEN")), args.candidate, args.pr,
                          designated_ids)
        with os.fdopen(os.open(args.output, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600),
                       "w", encoding="utf-8") as handle:
            json.dump(result, handle, sort_keys=True, indent=2)
            handle.write("\n")
    except Rejected as error:
        print(f"D5 provenance blocked: {error}", file=sys.stderr)
        return 2
    except (OSError, KeyError, TypeError, ValueError, AttributeError):
        print("D5 provenance blocked: missing/invalid evidence or output unavailable",
              file=sys.stderr)
        return 2
    print("D5 SOURCE PROVENANCE VERIFIED (not signing authority or D5 pass)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
