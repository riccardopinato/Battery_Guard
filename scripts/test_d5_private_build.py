import os
from pathlib import Path
import tempfile
import unittest

from d5_private_build import private_out, verify_proof


class PrivateBuildPrecheck(unittest.TestCase):
    def setUp(self):
        self.commit = "a" * 40
        self.tree = "b" * 40
        self.proof = dict(schema="battery-guard-d5-provenance/v1",
                          repository="riccardopinato/Battery_Guard",
                          source_sha=self.commit, tree_sha=self.tree,
                          ci_run_id=5, reviews=[{"id": 6}])

    def test_exact_identity(self):
        verify_proof(self.proof, self.commit, self.tree)

    def test_drift_fails(self):
        for key, value in (("tree_sha", "c" * 40), ("source_sha", "d" * 40),
                           ("reviews", []), ("repository", "owner/fork"),
                           ("ci_run_id", True), ("schema", "unexpected")):
            with self.subTest(key=key), self.assertRaises(ValueError):
                verify_proof(dict(self.proof, **{key: value}), self.commit, self.tree)

    @unittest.skipUnless(os.name == "posix", "private custody requires POSIX mode")
    def test_private_mode_and_no_symlink(self):
        with tempfile.TemporaryDirectory() as root:
            out = Path(root) / "owner"
            out.mkdir(mode=0o700)
            self.assertEqual(private_out(out), out.resolve())
            link = Path(root) / "link"
            link.symlink_to(out)
            with self.assertRaises(ValueError):
                private_out(link)
            out.chmod(0o755)
            with self.assertRaises(ValueError):
                private_out(out)
