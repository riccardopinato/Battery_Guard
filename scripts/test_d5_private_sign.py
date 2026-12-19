import argparse
import json
import subprocess
import sys
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from scripts import d5_private_sign as subject


class SignerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.out = self.root / "vault"
        self.out.mkdir(mode=0o700)
        self.key = self.root / "input.fixture"
        self.key.write_bytes(b"Unusable fixture, not a key")
        self.key.chmod(0o600)
        self.apk = self.root / "unsigned.apk"
        self.make_apk()
        self.proof = self.root / "proof.json"
        self.sha = "b" * 40
        self.write_proof()
        (self.root / "unused").touch()
        (self.root / "keytool").touch()
        self.build = self.root / "build.json"
        self.args = argparse.Namespace(
            apk=self.apk, apk_sha256=subject.hexdigest(self.apk), proof=self.proof,
            proof_sha256=subject.hexdigest(self.proof), source_sha=self.sha,
            version_code=4007, previous_code_floor=4006, keystore=self.key, key_alias="fixture",
            out=self.out, build_tools=self.root, readelf=self.root / "unused", reviewed=True,
            build_receipt=self.build, keytool=self.root / "keytool", variant=subject.FREE_VARIANT,
        )
        self.write_build()

    def write_build(self):
        self.build.write_text(json.dumps({
            "schema": subject.BUILD_SCHEMA, "repository": subject.REPO, "source_sha": self.sha,
            "tree_sha": "f" * 40, "source_proof_sha256": self.args.proof_sha256,
            "unsigned_sha256": self.args.apk_sha256, "unsigned_bytes": self.apk.stat().st_size,
            "version_code": self.args.version_code, "version_floor": 4006, "variant": self.args.variant,
        }))
        self.args.build_receipt_sha256 = subject.hexdigest(self.build)

    def make_apk(self, v1=False):
        with ZipFile(self.apk, "w") as archive:
            archive.writestr("lib/arm64-v8a/libexample.so", b"fixture not ELF")
            archive.writestr("AndroidManifest.xml", b"fixture not AXML")
            if v1:
                archive.writestr("META-INF/SIGNER.SF", b"fixture")

    def write_proof(self):
        self.proof.write_text(json.dumps({
            "schema": "battery-guard-d5-provenance/v1",
            "repository": subject.REPO, "repository_id": 1379672688,
            "source_sha": self.sha, "tree_sha": "f" * 40, "main_sha_at_check": "f" * 40,
            "ci_workflow_blob": "f" * 40, "pr": 25, "ci_run_id": 1, "ci_run_attempt": 1, "ci_job_id": 2,
            "reviews": [{"id": 3, "user": "fixture"} | {"submitted_at": "2026-01-01T00:00:00Z"}],
            "scope": "exact-head-source-review-and-debug-ci-only-not-build-or-signing-evidence",
        }))

    def fake_invoke(self, binary, args, staging, password_input=None):
        if binary.name == "aapt2":
            return f"package: name='{subject.PACKAGE}' versionCode='{self.args.version_code}'\nnative-code: 'arm64-v8a'\n"
        if binary.name == "zipalign":
            return ""
        if binary.name == "unused":
            return "Machine: AArch64\n LOAD 0x000 0x000 0x000 0x200 0x200 R E 0x4000\n"
        if binary.name == "keytool":
            self.assertEqual(password_input, "fixture\n")
            return "Entry type: PrivateKeyEntry\n    SHA256: " + subject.CERT + "\n"
        if args[0] == "sign":
            self.assertEqual(password_input, "fixture\nfixture\n")
            self.assertNotIn("fixture\nfixture", "".join(map(str, args)))
            Path(args[-2]).write_bytes(Path(args[-1]).read_bytes() + b"synthetic-result")
            return ""
        return "Verified using v2 scheme (APK Signature Scheme v2): true\nSigner #1 certificate SHA-256 digest: " + subject.CERT + "\n"

    def run_fake(self):
        # A ZIP may have trailing bytes in this mock solely to differentiate
        # its digest; no test creates, imports or executes a signing key.
        with patch.object(subject, "invoke", side_effect=self.fake_invoke), patch.object(subject, "read_passwords", return_value=("fixture", "fixture")):
            return subject.sign(self.args)

    def test_publishes_receipt_and_digest_once(self):
        result = self.run_fake()
        self.assertTrue(result.is_dir())
        self.assertTrue(result.is_symlink())
        apk = result / "Battery-Guard-INTERNAL-free-arm64.apk"
        receipt = json.loads((result / "RECEIPT.json").read_text())
        self.assertEqual(receipt["signed_sha256"], subject.hexdigest(apk))
        self.assertEqual(receipt["certificate_sha256"], subject.CERT)
        self.assertEqual(receipt["source_sha"], self.sha)
        self.assertEqual(receipt["in_place_update"], "NOT_VERIFIED")
        self.assertEqual(apk.stat().st_mode & 0o777, 0o600)
        self.assertEqual(result.stat().st_mode & 0o777, 0o700)
        self.assertEqual(list(self.out.glob(".d5-custody-*")), [result.resolve()])
        with self.assertRaisesRegex(subject.GateError, "already exists"):
            self.run_fake()

    def test_variant_custody_is_separate_and_receipt_bound(self):
        free = self.run_fake()
        self.args.variant = subject.PREMIUM_VARIANT
        self.write_build()
        with self.assertRaisesRegex(subject.GateError, "reservation ledger"):
            self.run_fake()
        self.args.version_code = 4008
        self.write_build()
        premium = self.run_fake()
        self.assertNotEqual(free, premium)
        receipt = json.loads((premium / "RECEIPT.json").read_text())
        self.assertEqual(receipt["variant"], "INTERNAL_PREMIUM_TEST_ARM64")
        self.assertTrue((premium / "Battery-Guard-INTERNAL-premium-test-arm64.apk").is_file())

    def test_wrong_signer_leaves_no_output(self):
        from unittest.mock import Mock
        fake = self.fake_invoke
        def wrong(binary, args, staging, password_input=None):
            value = fake(binary, args, staging, password_input)
            return value.replace(subject.CERT, "b" * 64) if binary.name == "apksigner" else value
        with patch.object(subject, "invoke", side_effect=wrong), patch.object(subject, "read_passwords", Mock(return_value=("fixture", "fixture"))):
            with self.assertRaisesRegex(subject.GateError, "INTERNAL signer"):
                subject.sign(self.args)
        self.assertEqual(sorted(x.name for x in self.out.iterdir()), [".d5-version-lock", ".d5-version-reservations"])
        self.assertTrue((self.out / ".d5-version-reservations/4007").is_file())
        with self.assertRaisesRegex(subject.GateError, "reservation ledger"):
            self.run_fake()

    def assert_rejects_before_key(self, expected):
        with patch.object(subject, "read_passwords") as ask:
            with self.assertRaisesRegex(subject.GateError, expected):
                subject.sign(self.args)
        ask.assert_not_called()
        self.assertEqual(list(self.out.iterdir()), [])

    def test_wrong_digest_precedes_key(self):
        self.args.apk_sha256 = "a" * 64
        self.assert_rejects_before_key("SHA-256 mismatch")

    def test_publicly_readable_out_rejected(self):
        self.out.chmod(0o755)
        self.assert_rejects_before_key("mode-0700")

    def test_mismatched_sha_in_proof(self):
        self.args.source_sha = "d" * 40
        self.assert_rejects_before_key("repository/source SHA mismatch")

    def test_proof_without_review(self):
        value = json.loads(self.proof.read_text())
        value["reviews"] = []
        self.proof.write_text(json.dumps(value))
        self.args.proof_sha256 = subject.hexdigest(self.proof)
        self.assert_rejects_before_key("verified review")

    def test_reviewed_floor_strictly_increasing(self):
        self.args.version_code = 4006
        self.assert_rejects_before_key("strictly above")

    def test_v1_signature_rejected(self):
        self.make_apk(v1=True)
        self.args.apk_sha256 = subject.hexdigest(self.apk)
        self.write_build()
        self.assert_rejects_before_key("v1 signature")

    def test_signing_block_rejected(self):
        data = self.apk.read_bytes()
        end = data.rfind(b"PK\x05\x06")
        old_offset = int.from_bytes(data[end+16:end+20], "little")
        new_offset = old_offset + 16
        end_record = data[end:end+16] + new_offset.to_bytes(4, "little") + data[end+20:]
        self.apk.write_bytes(data[:old_offset] + b"APK Sig Block 42" + data[old_offset:end] + end_record)
        self.args.apk_sha256 = subject.hexdigest(self.apk)
        self.write_build()
        self.assert_rejects_before_key("APK Signing Block")

    def test_elf_4k_rejected_before_key(self):
        original = self.fake_invoke
        def fake(binary, args, staging, password_input=None):
            return original(binary, args, staging, password_input).replace("0x4000", "0x1000")
        with patch.object(subject, "invoke", side_effect=fake):
            self.assert_rejects_before_key("16 KiB")

    def test_wrong_local_keystore_never_signs(self):
        fake = self.fake_invoke
        def wrong(binary, argv, staging, password_input=None):
            self.assertNotEqual(argv[0], "sign")
            value = fake(binary, argv, staging, password_input)
            return value.replace(subject.CERT, "b" * 64) if binary.name == "keytool" else value
        with patch.object(subject, "invoke", side_effect=wrong), patch.object(subject, "read_passwords", return_value=("fixture", "fixture")):
            with self.assertRaisesRegex(subject.GateError, "historical INTERNAL"):
                subject.sign(self.args)
        self.assertEqual(list(self.out.iterdir()), [])

    def test_build_receipt_forged_binding_blocked(self):
        value = json.loads(self.build.read_text())
        value["tree_sha"] = "e" * 40
        self.build.write_text(json.dumps(value))
        self.args.build_receipt_sha256 = subject.hexdigest(self.build)
        self.assert_rejects_before_key("build receipt does not bind")

    def test_ledger_above_stale_reviewed_floor(self):
        subject.reserve_version(self.out, 4100, 4006)
        with self.assertRaisesRegex(subject.GateError, "reservation ledger"):
            subject.reserve_version(self.out, 4099, 4006)
        subject.reserve_version(self.out, 4101, 4006)
        self.assertEqual(sorted(p.name for p in (self.out / ".d5-version-reservations").iterdir()), ["4100", "4101"])

    def test_manifest_apk_path_survives_private_tool_cwd(self):
        tool = self.root / "aapt2"
        tool.write_text(
            "#!/bin/sh\n"
            'test -f "$3" || exit 9\n'
            """printf '%s\\n' \"package: name='com.riccardopinato.batteryguard' versionCode='4007'\" """
            """\"native-code: 'arm64-v8a'\"\n"""
        )
        tool.chmod(0o700)
        import os
        relative = Path(os.path.relpath(self.apk))
        subject.require_manifest(tool, relative, 4007, self.out)

    def test_concurrent_processes_cannot_reserve_same_code(self):
        script = (
            "from pathlib import Path; import sys; "
            "from scripts import d5_private_sign as signer; "
            "signer.reserve_version(Path(sys.argv[1]), 4100, 4006)"
        )
        children = [
            subprocess.Popen([sys.executable, "-B", "-c", script, str(self.out)],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            for _ in range(2)
        ]
        for child in children:
            child.communicate(timeout=10)
        self.assertEqual(sorted(child.returncode for child in children), [0, 1])

    def test_ledger_corruption_fails_closed(self):
        subject.reserve_version(self.out, 4100, 4006)
        (self.out / ".d5-version-reservations/4100").write_bytes(b"partial")
        with self.assertRaisesRegex(subject.GateError, "invalid entry"):
            subject.reserve_version(self.out, 4101, 4006)

    def test_keystore_not_reused_as_copyable_input(self):
        self.args.apk = self.key
        self.assert_rejects_before_key("copyable input")


if __name__ == "__main__":
    unittest.main()
