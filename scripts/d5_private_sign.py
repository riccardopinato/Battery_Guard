#!/usr/bin/env python3
"""Offline INTERNAL signing in an already-approved, owner-only custody domain.

Run this trusted script (not the candidate's copy) with trusted SDK tools on an
offline POSIX host. Never build, checkout or load candidate code on that host.
The operator independently verifies all three SHA-256 inputs and the build receipt.
"""
import argparse
from datetime import datetime, timezone
import getpass
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import zipfile

try:
    import fcntl
except ImportError:  # Fail closed on hosts without POSIX locking.
    fcntl = None

REPO = "riccardopinato/Battery_Guard"
PACKAGE = "com.riccardopinato.batteryguard"
CERT = "cb6c7d05c3430f3431f3228248e214c64b0b50eae16d8cd10f635c32af3de291"
LIMIT = 2_100_000_000
HISTORICAL_FLOOR = 4006
BUILD_SCHEMA = "battery-guard-d5-unsigned-build/v1"
FREE_VARIANT = "INTERNAL_FREE_ARM64_UNSIGNED"
PREMIUM_VARIANT = "INTERNAL_PREMIUM_TEST_ARM64_UNSIGNED"
VARIANTS = {FREE_VARIANT: "free", PREMIUM_VARIANT: "premium-test"}
MAX_APK_BYTES = 512 * 1024 * 1024
MAX_NATIVE_BYTES = 512 * 1024 * 1024
ABI = "arm64-v8a"


class GateError(ValueError):
    """A rejected preflight or result; messages never contain secrets."""


def hexdigest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def exact_hex(value, size):
    if not isinstance(value, str) or re.fullmatch(r"[a-f0-9]{%s}" % size, value) is None:
        raise GateError("Digest or source SHA is not exact lowercase hex.")
    return value


def private_parent(path):
    if os.name != "posix" or not hasattr(os, "geteuid"):
        raise GateError("No verifiable POSIX custody; do not sign with this tool.")
    resolved = path.resolve(strict=True)
    metadata = resolved.stat()
    if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.geteuid() or stat.S_IMODE(metadata.st_mode) != 0o700:
        raise GateError("Output must be an existing mode-0700 directory owned by the operator.")
    for ancestor in resolved.parents:
        item = ancestor.stat()
        if item.st_uid not in (0, os.geteuid()) or (item.st_mode & 0o022 and not item.st_mode & stat.S_ISVTX):
            raise GateError("An output ancestor can be replaced by another user.")
    return resolved


def reserve_version(out, version, reviewed_floor):
    """Burn the code globally (all variants) in this sole designated custody root."""
    if fcntl is None or not hasattr(os, "O_NOFOLLOW") or not hasattr(os, "O_DIRECTORY"):
        raise GateError("No verifiable POSIX version reservation support.")
    flags = os.O_CLOEXEC | os.O_NOFOLLOW
    # Ensure the directory itself survives a crash before any reservation can
    # be consumed. A marker name is the claim; even an interrupted run burns it.
    ledger = out / ".d5-version-reservations"
    try:
        ledger.mkdir(mode=0o700)
    except FileExistsError:
        pass
    with os.fdopen(os.open(out / ".d5-version-lock", os.O_RDWR | os.O_CREAT | flags, 0o600), "rb+") as lock:
        info = os.fstat(lock.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o600 or info.st_nlink != 1:
            raise GateError("Version reservation lock has unexpected custody metadata.")
        fcntl.flock(lock.fileno(), fcntl.LOCK_EX)
        root_fd = os.open(out, os.O_RDONLY | os.O_DIRECTORY | flags)
        try:
            ledger_fd = os.open(ledger.name, os.O_RDONLY | os.O_DIRECTORY | flags, dir_fd=root_fd)
            try:
                info = os.fstat(ledger_fd)
                if info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o700:
                    raise GateError("Version reservation ledger has unexpected custody metadata.")
                floor = reviewed_floor
                for name in os.listdir(ledger_fd):
                    info = os.stat(name, dir_fd=ledger_fd, follow_symlinks=False)
                    if (not re.fullmatch(r"[1-9][0-9]{0,9}", name) or not stat.S_ISREG(info.st_mode)
                            or info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) != 0o600
                            or info.st_nlink != 1 or info.st_size):
                        raise GateError("Version reservation ledger contains an invalid entry.")
                    code = int(name)
                    if code > LIMIT:
                        raise GateError("Version reservation ledger contains an out-of-range code.")
                    floor = max(floor, code)
                if not HISTORICAL_FLOOR <= reviewed_floor < version <= LIMIT or version <= floor:
                    raise GateError("Requested versionCode is not strictly above the reservation ledger.")
                os.fsync(root_fd)
                marker = os.open(str(version), os.O_WRONLY | os.O_CREAT | os.O_EXCL | flags, 0o600, dir_fd=ledger_fd)
                try:
                    os.fsync(marker)
                    os.fsync(ledger_fd)
                finally:
                    os.close(marker)
            finally:
                os.close(ledger_fd)
        finally:
            os.close(root_fd)


def private_key(path):
    resolved = path.resolve(strict=True)
    metadata = resolved.stat()
    if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.geteuid() or stat.S_IMODE(metadata.st_mode) & 0o077:
        raise GateError("Existing keystore must be an owner-only regular file.")
    return resolved


def pinned_copy(path, target, digest, maximum):
    expected = exact_hex(digest, 64)
    with path.open("rb") as src:
        status = os.fstat(src.fileno())
        if not stat.S_ISREG(status.st_mode) or not 0 < status.st_size <= maximum:
            raise GateError("Input must be a nonempty regular file within the size limit.")
        with target.open("xb") as dst:
            remaining = maximum
            while chunk := src.read(min(remaining + 1, 1024 * 1024)):
                if len(chunk) > remaining:
                    raise GateError("Input grew beyond the size limit.")
                dst.write(chunk)
                remaining -= len(chunk)
    target.chmod(0o600)
    if hexdigest(target) != expected:
        raise GateError("Pinned input SHA-256 mismatch.")


def no_duplicates(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise GateError("Provenance JSON contains a duplicate field.")
        result[key] = value
    return result


def verify_provenance(path, requested_sha):
    proof = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=no_duplicates)
    if not isinstance(proof, dict) or proof.get("repository") != REPO or proof.get("source_sha") != requested_sha:
        raise GateError("Provenance repository/source SHA mismatch.")
    if (proof.get("schema") != "battery-guard-d5-provenance/v1"
            or proof.get("repository_id") != 1379672688
            or proof.get("scope") != "exact-head-source-review-and-debug-ci-only-not-build-or-signing-evidence"):
        raise GateError("Unexpected provenance schema, repository ID or scope.")
    for name in ("tree_sha", "main_sha_at_check", "ci_workflow_blob"):
        exact_hex(proof.get(name), 40)
    for name in ("pr", "ci_run_id", "ci_run_attempt", "ci_job_id"):
        if type(proof.get(name)) is not int or proof[name] <= 0:
            raise GateError("Provenance is missing a PR or CI identity.")
    reviews = proof.get("reviews")
    if not isinstance(reviews, list) or not reviews or any(
        not isinstance(row, dict) or type(row.get("id")) is not int or row["id"] <= 0 or not row.get("user") or not row.get("submitted_at")
        for row in reviews
    ):
        raise GateError("Provenance does not contain a verified review.")
    return proof


def verify_build_receipt(path, proof, unsigned, args):
    receipt = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=no_duplicates)
    expected = {
        "schema": BUILD_SCHEMA, "repository": REPO, "source_sha": proof["source_sha"],
        "tree_sha": proof["tree_sha"], "source_proof_sha256": args.proof_sha256,
        "unsigned_sha256": args.apk_sha256, "unsigned_bytes": unsigned.stat().st_size,
        "version_code": args.version_code, "variant": args.variant,
    }
    if not isinstance(receipt, dict) or any(type(receipt.get(k)) is not type(v) or receipt[k] != v for k, v in expected.items()):
        raise GateError("Independently reviewed build receipt does not bind this APK, source and variant.")
    floor = receipt.get("version_floor")
    if type(floor) is not int or not HISTORICAL_FLOOR <= floor <= args.previous_code_floor:
        raise GateError("Signing floor must cover the previously verified build floor.")


def unsigned_members(path):
    # The APK Signing Block sits immediately before the ZIP Central Directory.
    # Require the conventional single-disk ZIP layout to avoid ambiguous offsets.
    with path.open("rb") as stream:
        stream.seek(0, os.SEEK_END)
        size = stream.tell()
        stream.seek(max(0, size - 65557))
        tail = stream.read()
        end = tail.rfind(b"PK\x05\x06")
        if end < 0 or len(tail) - end < 22:
            raise GateError("APK ZIP end record is missing.")
        (_magic, disk, disk_cd, n_local, n_total, cd_size, cd_offset, comment_len) = struct.unpack_from("<4s4H2LH", tail, end)
        absolute_end = size - len(tail) + end
        if disk or disk_cd or n_local != n_total or not 0 < n_total < 65535 or cd_offset + cd_size != absolute_end or end + 22 + comment_len != len(tail):
            raise GateError("Ambiguous, multi-disk or unsupported APK ZIP layout.")
        if cd_offset >= 16:
            stream.seek(cd_offset - 16)
            if stream.read(16) == b"APK Sig Block 42":
                raise GateError("Input APK already has an APK Signing Block.")
    with zipfile.ZipFile(path) as archive:
        members = archive.infolist()
        names = {member.filename for member in members}
        if len(members) != n_total or len(names) != n_total:
            raise GateError("APK ZIP has duplicate paths or a mismatched central directory.")
        if any(re.fullmatch(r"META-INF/(?:[^/]+\.(?:SF|RSA|DSA|EC)|SIG-[^/]+)", name, re.I) for name in names):
            raise GateError("Input APK already contains v1 signature entries.")


def tools_environment(staging):
    # No inherited shell/JVM/SDK overrides, network credentials or tokens.
    return {"PATH": "/usr/bin:/bin", "LANG": "C", "LC_ALL": "C",
            "HOME": str(staging), "TMPDIR": str(staging)}


def invoke(binary, args, staging, password_input=None):
    if not binary.is_absolute() or not binary.is_file() or not os.access(binary, os.X_OK):
        raise GateError("A trusted tool executable is missing.")
    options = {"input": password_input} if password_input is not None else {"stdin": subprocess.DEVNULL}
    result = subprocess.run([str(binary), *map(str, args)], cwd=staging, env=tools_environment(staging),
                            text=True, capture_output=True, timeout=180, **options)
    if result.returncode:
        # apksigner output from sign is intentionally not logged.
        raise GateError(f"Trusted tool failed: {binary.name}.")
    return result.stdout


def require_manifest(aapt2, apk, version, staging):
    output = invoke(aapt2, ("dump", "badging", apk.resolve(strict=True)), staging)
    pkg = re.findall(r"^package: name='([^']+)' versionCode='([0-9]+)'", output, re.M)
    codes = re.findall(r"^native-code:\s*(.*)$", output, re.M)
    # aapt2 API levels may label the line native-code or include further ABIs.
    if pkg != [(PACKAGE, str(version))] or len(codes) != 1 or re.findall(r"'([^']+)'", codes[0]) != [ABI]:
        raise GateError("APK package, versionCode or single ARM64 ABI mismatch.")


def require_native(readelf, apk, staging):
    abi_pattern = re.compile(r"lib/arm64-v8a/[^/]+\.so")
    count = 0
    total = 0
    with zipfile.ZipFile(apk) as archive:
        native = [m for m in archive.infolist() if m.filename.startswith("lib/") and m.filename.endswith(".so")]
        if not native or any(not abi_pattern.fullmatch(m.filename) for m in native):
            raise GateError("Unexpected or missing ARM64 native libraries.")
        for member in native:
            total += member.file_size
            if not member.file_size or total > MAX_NATIVE_BYTES:
                raise GateError("Native libraries are empty or exceed size limit.")
            with tempfile.NamedTemporaryFile(dir=staging) as item:
                with archive.open(member) as source:
                    shutil.copyfileobj(source, item, 1024 * 1024)
                item.flush()
                if item.tell() != member.file_size:
                    raise GateError("Native library size mismatch.")
                output = invoke(readelf, ("-h", "-lW", item.name), staging)
            if re.search(r"^\s*Machine:\s*AArch64\s*$", output, re.M) is None:
                raise GateError("Native library is not AArch64.")
            loads = [line.split() for line in output.splitlines() if line.strip().startswith("LOAD ")]
            if not loads:
                raise GateError("Native library has no verifiable ELF LOAD segment.")
            for load in loads:
                try:
                    offset, address, alignment = int(load[1], 16), int(load[2], 16), int(load[-1], 16)
                except (ValueError, IndexError):
                    raise GateError("Native library LOAD segment is malformed.") from None
                if alignment < 16384 or alignment & (alignment - 1) or (offset - address) % 16384:
                    raise GateError("Native library LOAD segment is not compatible with 16 KiB.")
            count += 1
    return count


def require_cert(apksigner, apk, staging):
    result = invoke(apksigner, ("verify", "--verbose", "--print-certs", apk), staging)
    digests = re.findall(r"^Signer #[0-9]+ certificate SHA-256 digest:\s*([0-9a-fA-F]{64})\s*$", result, re.M)
    if [digest.lower() for digest in digests] != [CERT] or "Verified using v2 scheme (APK Signature Scheme v2): true" not in result:
        raise GateError("Signed APK is not a single historically recognized INTERNAL signer with v2 verification.")


def require_keystore_cert(keytool, keystore, alias, staging, store_password):
    result = invoke(keytool, ("-list", "-v", "-keystore", keystore, "-alias", alias),
                    staging, password_input=store_password + "\n")
    digests = re.findall(r"^\s*SHA256:\s*([0-9a-fA-F:]+)\s*$", result, re.M)
    if "Entry type: PrivateKeyEntry" not in result or not digests or digests[0].replace(":", "").lower() != CERT:
        raise GateError("Keystore alias is not the historical INTERNAL private-key entry.")


def read_passwords():
    if not sys.stdin.isatty() or not sys.stderr.isatty():
        raise GateError("Signing requires an interactive local terminal.")
    store = getpass.getpass("Existing keystore password: ")
    key = getpass.getpass("Existing key password (empty to reuse keystore password): ") or store
    if not store or any(c in value for value in (store, key) for c in "\r\n\x00"):
        raise GateError("Password input is empty or invalid.")
    return store, key


def sign(args):
    if not args.reviewed:
        raise GateError("Independently verify the provenance and unsigned APK hash first.")
    sha = exact_hex(args.source_sha, 40)
    if not HISTORICAL_FLOOR <= args.previous_code_floor < args.version_code <= LIMIT:
        raise GateError("Requested versionCode is not strictly above the reviewed floor.")
    out = private_parent(args.out)
    keystore = private_key(args.keystore)
    if any(path.samefile(keystore) for path in (args.apk, args.proof, args.build_receipt)):
        raise GateError("The keystore cannot be used as a copyable input.")
    sdk = args.build_tools.resolve(strict=True)
    readelf = args.readelf.resolve(strict=True)
    keytool = args.keytool.resolve(strict=True)
    if not args.key_alias or any(c in args.key_alias for c in "\r\n\x00"):
        raise GateError("Invalid keystore alias.")
    apksigner, aapt2, zipalign = (sdk / name for name in ("apksigner", "aapt2", "zipalign"))
    if args.variant not in VARIANTS:
        raise GateError("APK variant is not an allowed non-commercial INTERNAL build.")
    tag = VARIANTS[args.variant]
    final = out / f"battery-guard-internal-{tag}-{args.version_code}-{sha}"
    if os.path.lexists(final):
        raise GateError("An output with this identity already exists.")
    previous_umask = os.umask(0o077)
    staging = None
    published = False
    try:
        staging = Path(tempfile.mkdtemp(prefix=".d5-custody-", dir=out))
        unsigned, proof_path = staging / "unsigned.apk", staging / "trigger-proof.json"
        build_path = staging / "reviewed-build.json"
        signed, receipt = staging / f"Battery-Guard-INTERNAL-{tag}-arm64.apk", staging / "RECEIPT.json"
        pinned_copy(args.apk, unsigned, args.apk_sha256, MAX_APK_BYTES)
        pinned_copy(args.proof, proof_path, args.proof_sha256, 1024 * 1024)
        pinned_copy(args.build_receipt, build_path, args.build_receipt_sha256, 1024 * 1024)
        proof = verify_provenance(proof_path, sha)
        verify_build_receipt(build_path, proof, unsigned, args)
        unsigned_members(unsigned)
        require_manifest(aapt2, unsigned, args.version_code, staging)
        invoke(zipalign, ("-c", "-P", 16, 4, unsigned), staging)
        count = require_native(readelf, unsigned, staging)
        store_password, key_password = read_passwords()
        require_keystore_cert(keytool, keystore, args.key_alias, staging, store_password)
        reserve_version(out, args.version_code, args.previous_code_floor)
        invoke(apksigner, ("sign", "--ks", keystore, "--ks-key-alias", args.key_alias,
                           "--ks-pass", "stdin", "--key-pass", "stdin", "--v4-signing-enabled", "false",
                           "--out", signed, unsigned), staging, password_input=store_password + "\n" + key_password + "\n")
        del store_password, key_password
        signed.chmod(0o600)
        require_cert(apksigner, signed, staging)
        require_manifest(aapt2, signed, args.version_code, staging)
        invoke(zipalign, ("-c", "-P", 16, 4, signed), staging)
        if require_native(readelf, signed, staging) != count:
            raise GateError("Native library count changed during signing.")
        receipt.write_text(json.dumps({
            "schema": "battery-guard-d5-private-sign-v1",
            "created_at_utc": datetime.now(timezone.utc).isoformat(),
            "repository": REPO, "source_sha": sha, "package": PACKAGE,
            "version_code": args.version_code, "reviewed_previous_code_floor": args.previous_code_floor,
            "unsigned_sha256": args.apk_sha256, "signed_sha256": hexdigest(signed),
            "signed_bytes": signed.stat().st_size,
            "reviewed_provenance_sha256": args.proof_sha256,
            "reviewed_build_receipt_sha256": args.build_receipt_sha256,
            "tree_sha": proof["tree_sha"], "unsigned_variant": args.variant, "variant": args.variant.removesuffix("_UNSIGNED"),
            "certificate_sha256": CERT, "abi": ABI,
            "static_zip_16k": True, "static_elf_16k": True, "native_objects": count,
            "physical_16k": "NOT_VERIFIED", "in_place_update": "NOT_VERIFIED"
        }, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        unsigned.unlink()
        proof_path.unlink()
        build_path.unlink()
        remaining = {p.name for p in staging.iterdir()}
        if remaining != {signed.name, receipt.name}:
            raise GateError("Unexpected signing side output; no package published.")
        # One atomic, no-overwrite publication point for the private directory pair.
        os.symlink(staging.name, final, target_is_directory=True)
        published = True
        return final
    finally:
        if staging is not None and not published:
            shutil.rmtree(staging)
        os.umask(previous_umask)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("apk", "proof", "build-receipt", "build-tools", "readelf", "keystore", "out"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--keytool", type=Path, default=Path("/usr/bin/keytool"))
    for name in ("apk-sha256", "proof-sha256", "build-receipt-sha256", "source-sha", "key-alias"):
        parser.add_argument("--" + name, required=True)
    for name in ("version-code", "previous-code-floor"):
        parser.add_argument("--" + name, type=int, required=True)
    parser.add_argument("--variant", choices=tuple(VARIANTS), default=FREE_VARIANT)
    parser.add_argument("--reviewed", action="store_true", help="Assert independently verified provenance and build digest.")
    try:
        out = sign(parser.parse_args())
    except GateError as err:
        print(f"BLOCKED: {err}", file=sys.stderr)
        return 2
    except (OSError, ValueError, UnicodeError, EOFError, subprocess.SubprocessError, zipfile.BadZipFile):
        print("BLOCKED: private input, output or tool execution failed.", file=sys.stderr)
        return 2
    print(f"Verified INTERNAL APK and receipt available in private custody: {out.name}")
    print("INTERNAL QA only. Do not publish, distribute or install before separate gate checks.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
