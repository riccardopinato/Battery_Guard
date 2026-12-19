"""Build unsigned exact-source QA in a disposable key-free local workspace."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import tempfile

from d5_private_sign import GateError, unsigned_members
from version_code_policy import check_version_code, parse_code

REPOSITORY = "riccardopinato/Battery_Guard"
FLUTTER_VERSION = "3.47.5"
PUBLIC_FLOOR = 4006  # Highest verified public APK; other channels can raise it.


def sha256(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def verify_proof(proof, sha, tree):
    if (re.fullmatch(r"[a-f0-9]{40}", sha) is None
            or re.fullmatch(r"[a-f0-9]{40}", tree) is None
            or proof.get("schema") != "battery-guard-d5-provenance/v1"
            or proof.get("repository") != REPOSITORY
            or proof.get("source_sha") != sha
            or proof.get("tree_sha") != tree
            or not proof.get("reviews")
            or type(proof.get("ci_run_id")) is not int or proof["ci_run_id"] <= 0):
        raise ValueError("Trusted receipt does not match the clean exact checkout.")


def private_out(path):
    # Output goes into a separate private handoff; do not use a public worktree.
    if path.is_symlink() or not path.is_dir() or os.name != "posix":
        raise ValueError("Use an existing, nonsymlinked POSIX private output directory.")
    info = path.stat()
    if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o700:
        raise ValueError("Output directory must belong to this account and be mode 0700.")
    return path.resolve()


def build(args, build_home):
    out = private_out(args.out)
    repo = args.source.resolve()
    if repo == out or repo in out.parents:
        raise ValueError("Output must be outside the checked-out source.")
    if any((key.startswith("ANDROID_KEY") or key.startswith("GH_TOKEN")
            or key.startswith("GITHUB_TOKEN") or key.startswith("ORG_GRADLE_PROJECT_"))
           and value for key, value in os.environ.items()):
        raise ValueError("Use a separate key-free environment, without credentials or Gradle overrides.")
    if not args.flutter.is_absolute() or not os.access(args.flutter, os.X_OK):
        raise ValueError("Supply the absolute path to the trusted pinned Flutter executable.")
    env = {k: os.environ[k] for k in ("PATH", "JAVA_HOME", "ANDROID_HOME",
                                      "ANDROID_SDK_ROOT", "LANG", "LC_ALL") if k in os.environ}
    env.update(HOME=str(build_home), GRADLE_USER_HOME=str(build_home / "gradle"),
               PUB_CACHE=str(build_home / "pub"), CI="true", FLUTTER_SUPPRESS_ANALYTICS="true", GIT_CONFIG_GLOBAL="/dev/null",
               GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0", GIT_OPTIONAL_LOCKS="0")

    def git(*argv):
        return subprocess.check_output(["git", "-c", "core.hooksPath=/dev/null", "-C", str(repo), *argv],
                                       env=env, text=True).strip()

    if Path(git("rev-parse", "--show-toplevel")).resolve() != repo or git(
            "status", "--porcelain=v1", "--untracked-files=all", "--ignored"):
        raise ValueError("Use a fresh disposable checkout without generated files or local edits.")
    sha, tree = git("rev-parse", "HEAD"), git("rev-parse", "HEAD^{tree}")
    proof_bytes = args.proof.read_bytes()
    if hashlib.sha256(proof_bytes).hexdigest() != args.proof_sha256:
        raise ValueError("Proof digest differs from the independently verified main CI receipt.")
    proof = json.loads(proof_bytes)
    verify_proof(proof, sha, tree)
    source_match = re.search(r"^version:\s*[^+\s]+\+([1-9][0-9]*)\s*$",
                             (repo / "pubspec.yaml").read_text(), re.M)
    if not source_match or args.reviewed_history_floor < PUBLIC_FLOOR:
        raise ValueError("Missing source version or reviewed history below the measured public floor.")
    decision = check_version_code(args.version_code, source_code=int(source_match.group(1)),
                                  reviewed_history_floor=args.reviewed_history_floor,
                                  scope="internal", installed_code=args.installed_code)
    if args.installed_code is not None and not args.installed_internal_cert_confirmed:
        raise ValueError("In-place candidate requires independently verified installed INTERNAL identity.")
    if "batteryGuardD5Unsigned" not in (repo / "android/app/build.gradle.kts").read_text():
        raise ValueError("This exact commit predates the unsigned build contract; do not overlay files.")
    flutter = str(args.flutter)
    v = json.loads(subprocess.check_output([flutter, "--version", "--machine"], cwd=repo, env=env))
    if v.get("frameworkVersion") != FLUTTER_VERSION:
        raise ValueError("Pinned Flutter version mismatch.")

    def run(*argv, custom_env=None):
        subprocess.run([flutter, *argv], cwd=repo, env=custom_env or env, check=True)

    with tempfile.TemporaryDirectory(prefix="bg-d5-scaffold-") as raw:
        scaffold = Path(raw) / "scaffold"
        run("create", "--no-pub", "--platforms=android", "--org", "com.riccardopinato",
            "--project-name", "battery_guard", str(scaffold))
        for rel in ("android/gradlew", "android/gradlew.bat",
                    "android/gradle/wrapper/gradle-wrapper.jar",
                    "android/gradle/wrapper/gradle-wrapper.properties", ".metadata"):
            dst = repo / rel
            if not dst.exists():
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(scaffold / rel, dst)
    (repo / "android/gradlew").chmod(0o700)
    run("pub", "get", "--enforce-lockfile")
    build_env = dict(env, ORG_GRADLE_PROJECT_batteryGuardD5Unsigned="true")
    command = ["build", "apk", "--no-pub", "--release", "--target-platform", "android-arm64",
               f"--build-number={args.version_code}"]
    command.append("--dart-define=" + ("BATTERY_GUARD_ALLOW_LOCAL_PRO_TEST=true"
                                      if args.variant == "free" else "BATTERY_GUARD_FORCE_PRO_TEST=true"))
    run(*command, custom_env=build_env)
    if (git("rev-parse", "HEAD") != sha or git("rev-parse", "HEAD^{tree}") != tree
            or git("diff", "--name-only", "HEAD")):
        raise ValueError("Build modified the source checkout; refuse output.")
    apk = repo / "build/app/outputs/flutter-apk/app-release.apk"
    if not apk.is_file() or apk.is_symlink() or repo not in apk.resolve().parents:
        raise ValueError("Unsigned APK must be a regular file in the exact build workspace.")
    unsigned_members(apk)
    digest = sha256(apk)
    result = out / f"unsigned-internal-{args.variant}-{args.version_code}-{sha}"
    result.mkdir(mode=0o700)  # No overwrite; incomplete handoff has no receipt.
    with apk.open("rb") as src, (result / "unsigned.apk").open("xb") as dst:
        shutil.copyfileobj(src, dst)
    if sha256(result / "unsigned.apk") != digest:
        raise ValueError("Copied unsigned APK differs from built bytes.")
    with (result / "build-receipt.json").open("x") as f:
        json.dump({"schema": "battery-guard-d5-unsigned-build/v1",
                   "repository": REPOSITORY, "source_sha": sha, "tree_sha": tree,
                   "source_proof_sha256": args.proof_sha256, "unsigned_sha256": digest,
                   "unsigned_bytes": apk.stat().st_size, "flutter": FLUTTER_VERSION,
                   "flutter_framework_revision": v.get("frameworkRevision"),
                   "flutter_engine_revision": v.get("engineRevision"),
                   "pubspec_lock_sha256": sha256(repo / "pubspec.lock"),
                   "gradle_wrapper_sha256": sha256(repo / "android/gradle/wrapper/gradle-wrapper.properties"),
                   "variant": ("INTERNAL_FREE_ARM64_UNSIGNED" if args.variant == "free"
                               else "INTERNAL_PREMIUM_TEST_ARM64_UNSIGNED"),
                   "version_code": args.version_code,
                   "version_floor": decision.floor, "installed_code_checked": decision.installed_code_checked,
                   "scope": "unsigned-private-handoff-not-signature-or-update-proof"}, f,
                  indent=2, sort_keys=True)
        f.write("\n")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("source", "out", "proof", "flutter"):
        p.add_argument("--" + name, type=Path, required=True)
    p.add_argument("--proof-sha256", required=True)
    p.add_argument("--version-code", type=parse_code, required=True)
    p.add_argument("--reviewed-history-floor", type=parse_code, required=True)
    p.add_argument("--installed-code", type=parse_code)
    p.add_argument("--installed-internal-cert-confirmed", action="store_true")
    p.add_argument("--variant", choices=("free", "premium-test"), required=True)
    p.add_argument("--isolated-builder", action="store_true", required=True,
                   help="confirm a separate key-free OS account/workspace with no mounted keystore")
    try:
        args = p.parse_args()
        with tempfile.TemporaryDirectory(prefix="bg-d5-builder-home-") as home:
            build(args, Path(home))
    except (GateError, OSError, ValueError, subprocess.SubprocessError) as exc:
        p.exit(1, f"BLOCKED: {exc}\n")
