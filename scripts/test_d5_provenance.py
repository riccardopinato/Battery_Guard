"""Offline GitHub fixture tests. No network, GitHub writes, or key material."""
import copy
import importlib.util
import pathlib
import unittest

SPEC = importlib.util.spec_from_file_location(
    "d5_provenance", pathlib.Path(__file__).resolve().parents[1] / "scripts/d5_provenance.py"
)
D = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(D)
CANDIDATE, MAIN, TREE, BLOB = "a" * 40, "b" * 40, "c" * 40, "d" * 40


class Fixture:
    def __init__(self):
        repo = {"id": D.REPO_ID, "full_name": D.REPO}
        head = {"sha": CANDIDATE, "repo": repo}
        base = {"ref": "main", "repo": repo}
        self.pr = {"id": 82, "number": 25, "state": "open", "merged": False,
                   "draft": True, "head": head, "base": base,
                   "user": {"id": 21, "login": "author"}}
        self.reviews = [
            {"id": 65, "state": "APPROVED", "commit_id": CANDIDATE,
             "submitted_at": "2026-01-02T00:00:00Z",
             "author_association": "COLLABORATOR",
             "user": {"id": 22, "login": "reviewer"}}
        ]
        self.permission = {"user": {"id": 22}, "permission": "write", "role_name": "maintain"}
        self.runs = [{"id": 81, "head_sha": CANDIDATE, "path": D.WORKFLOW_FILE,
                      "name": D.RUN_NAME, "event": "pull_request",
                      "status": "completed", "conclusion": "success", "run_attempt": 2,
                      "workflow_id": D.WORKFLOW_ID, "head_repository": repo,
                      "repository": repo, "pull_requests": [copy.deepcopy(self.pr)]}]
        self.jobs = [{"id": 90, "name": "build-android", "head_sha": CANDIDATE,
                      "run_id": 81, "run_attempt": 2, "status": "completed",
                      "conclusion": "success", "steps": [
                          {"name": name, "status": "completed", "conclusion": "success"}
                          for name in ("Checkout", "Assert exact source checkout", "Analyze",
                                       "Test", "Android unit tests", "Compile ARM64 debug on PR")]}]
        self.blob = BLOB
        self.fresh_head = CANDIDATE
        self.reads = 0

    def json(self, suffix, **params):
        if suffix == "/pulls/25":
            self.reads += 1
            resp = copy.deepcopy(self.pr)
            if self.reads > 1:
                resp["head"]["sha"] = self.fresh_head
            return resp
        if suffix == "/branches/main":
            return {"commit": {"sha": MAIN}}
        if suffix == f"/git/commits/{CANDIDATE}":
            return {"sha": CANDIDATE, "tree": {"sha": TREE}}
        if suffix == f"/contents/{D.WORKFLOW_FILE}":
            return {"sha": self.blob if params["ref"] == CANDIDATE else BLOB, "type": "file"}
        if suffix == "/collaborators/reviewer/permission":
            return self.permission
        raise AssertionError((suffix, params))

    def pages(self, suffix, key=None, **params):
        if suffix == "/pulls/25/reviews":
            return iter(self.reviews)
        if suffix == f"/actions/workflows/{D.WORKFLOW_ID}/runs":
            assert key == "workflow_runs" and params == {"head_sha": CANDIDATE, "event": "pull_request"}
            return iter(self.runs)
        if suffix in ("/actions/runs/81/attempts/2/jobs", "/actions/runs/82/attempts/2/jobs"):
            assert key == "jobs"
            return iter(self.jobs)
        raise AssertionError((suffix, params))


class ProvenanceTests(unittest.TestCase):
    def setUp(self):
        self.fixture = Fixture()

    def evaluate(self):
        return D.evaluate(self.fixture, CANDIDATE, 25)

    def test_exact_draft_non_author_review_and_ci(self):
        receipt = self.evaluate()
        self.assertEqual((CANDIDATE, TREE, 81, 2, 90), (
            receipt["source_sha"], receipt["tree_sha"], receipt["ci_run_id"],
            receipt["ci_run_attempt"], receipt["ci_job_id"]))
        self.assertEqual(receipt["reviews"][0]["id"], 65)

    def test_modified_candidate_ci_rejected(self):
        self.fixture.blob = "e" * 40
        with self.assertRaisesRegex(D.Rejected, "workflow unchanged"):
            self.evaluate()

    def test_fork_pr_rejected(self):
        self.fixture.pr["head"]["repo"] = {"id": 83, "full_name": "other/repo"}
        with self.assertRaisesRegex(D.Rejected, "same-repository"):
            self.evaluate()

    def test_moved_pr_detected(self):
        self.fixture.fresh_head = "e" * 40
        with self.assertRaisesRegex(D.Rejected, "changed"):
            self.evaluate()

    def test_stale_review_rejected(self):
        self.fixture.reviews[0]["commit_id"] = "e" * 40
        with self.assertRaisesRegex(D.Rejected, "independent"):
            self.evaluate()

    def test_author_cannot_approve(self):
        self.fixture.reviews[0]["user"]["id"] = 21
        with self.assertRaisesRegex(D.Rejected, "independent"):
            self.evaluate()

    def test_triage_author_association_not_enough(self):
        self.fixture.permission["permission"] = self.fixture.permission["role_name"] = "triage"
        with self.assertRaisesRegex(D.Rejected, "independent"):
            self.evaluate()

    def test_reviewer_id_mismatch_rejected(self):
        self.fixture.permission["user"]["id"] = 43
        with self.assertRaisesRegex(D.Rejected, "reviewer permission identity"):
            self.evaluate()

    def test_changes_requested_blocks_even_at_old_commit(self):
        later = copy.deepcopy(self.fixture.reviews[0])
        later.update(state="CHANGES_REQUESTED", id=66, submitted_at="2026-02-01T00:00:00Z",
                     commit_id="e" * 40)
        self.fixture.reviews.append(later)
        with self.assertRaisesRegex(D.Rejected, "changes-requested"):
            self.evaluate()

    def test_later_dismissed_review_does_not_count(self):
        later = copy.deepcopy(self.fixture.reviews[0])
        later.update(state="DISMISSED", id=66, submitted_at="2026-02-01T00:00:00Z")
        self.fixture.reviews.append(later)
        with self.assertRaisesRegex(D.Rejected, "independent"):
            self.evaluate()

    def test_latest_red_not_masked_by_old_green(self):
        red = copy.deepcopy(self.fixture.runs[0])
        red.update(id=82, conclusion="failure")
        self.fixture.runs.append(red)
        with self.assertRaisesRegex(D.Rejected, "latest exact-head run"):
            self.evaluate()

    def test_run_not_linked_to_pr_rejected(self):
        self.fixture.runs[0]["pull_requests"][0]["id"] = 34
        with self.assertRaisesRegex(D.Rejected, "linked to this PR"):
            self.evaluate()

    def test_job_wrong_head_rejected(self):
        self.fixture.jobs[0]["head_sha"] = "e" * 40
        with self.assertRaisesRegex(D.Rejected, "Android job"):
            self.evaluate()

    def test_checkout_assertion_not_skippable(self):
        self.fixture.jobs[0]["steps"][1]["conclusion"] = "skipped"
        with self.assertRaisesRegex(D.Rejected, "CI step"):
            self.evaluate()

    def test_invalid_manual_input_is_not_interpolated(self):
        with self.assertRaisesRegex(D.Rejected, "invalid"):
            D.evaluate(self.fixture, "main\n--arg", 25)

    def test_missing_git_token_blocked(self):
        with self.assertRaisesRegex(D.Rejected, "missing read-only"):
            D.GitHub("")


if __name__ == "__main__":
    unittest.main()
