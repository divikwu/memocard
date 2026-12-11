import unittest
from apple_ci_evidence import evidence


class AppleEvidenceTest(unittest.TestCase):
    def setUp(self):
        self.repo = "owner/repo"
        self.pr = {"number": 9, "base": {"ref": "main", "repo": {"full_name": self.repo}},
                   "head": {"sha": "head", "repo": {"full_name": self.repo}},
                   "merged_at": "today", "merge_commit_sha": "merge"}
        self.run = {"id": 81, "head_repository": {"full_name": self.repo}, "head_sha": "head"}
        self.step = {"name": "Verified PR 9 tree base head", "conclusion": "success"}
        self.jobs = [{"name": "release", "conclusion": "success", "steps": [self.step]},
                     {"name": "native-surfaces", "conclusion": "success"},
                     {"name": "build-service", "conclusion": "skipped"}]

    def lookup(self, tree="tree", parents=None):
        responses = {"commits/merge/pulls": [self.pr],
                     "actions/workflows/verify.yml/runs?event=pull_request&head_sha=head&status=success&per_page=10": {"workflow_runs": [self.run]},
                     "actions/runs/81/jobs?per_page=100": {"jobs": self.jobs}}
        return evidence(self.repo, "base", "merge", parents if parents is not None else ["base"], tree, responses.__getitem__)

    def test_exact_verified_tree_and_job(self):
        self.assertEqual(self.lookup(), {"native-surfaces": 81})
        self.assertEqual(self.lookup("different"), {})
        self.assertEqual(self.lookup(parents=["another-base"]), {})
        self.step["name"] = "Verified PR 9 tree previous-base head"
        self.assertEqual(self.lookup(), {})

    def test_requires_merged_pr_from_this_repository(self):
        self.pr["merge_commit_sha"] = "unrelated"
        self.assertEqual(self.lookup(), {})
        self.pr["merge_commit_sha"] = "merge"
        self.pr["head"]["repo"]["full_name"] = "fork/repo"
        self.assertEqual(self.lookup(), {})

    def test_requires_successful_gate_and_marker(self):
        self.jobs[0]["conclusion"] = "cancelled"
        self.assertEqual(self.lookup(), {})
        self.jobs[0]["conclusion"] = "success"
        self.step["conclusion"] = "skipped"
        self.assertEqual(self.lookup(), {})
