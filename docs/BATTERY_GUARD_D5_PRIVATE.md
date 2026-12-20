# Battery Guard D5: source-to-private-signing boundary (candidate)

Status: integration proposal, not a signing authorization or a D5 PASS. This
path uses the existing Battery Guard CI for reviewed source metadata and an
already-authorized owner-only local signer for keys and bytes. Neither a GitHub
artifact from the public repo, a called workflow stored elsewhere, nor an
approval environment on a public run is private APK custody.

## Admission

1. Merge only the infrastructure change after its independent review,
   repo-protection verification and approval. Do not merge the product PR to
   make a signer work. The old #25 head intentionally cannot build unsigned:
   refresh the product branch with the reviewed infrastructure separately,
   then verify the new exact head and CI. The candidate must contain the
   build contract and use the exact trusted main CI workflow definition.
2. Protect main: PRs, qualifying independent review, stale approval dismissal,
   unresolved review conversations closed, successful `build-android` with
   GitHub Actions as source, no force push/deletion or direct bypass. Do not
   require the optional deploy job. Repo Admin must verify actual settings.
   Bootstrap in order: enable the normal non-author review requirement on
   main before merging the infrastructure. After CODEOWNERS lands, also
   enable and verify **Require review from Code Owners** before any D5
   preflight. There is no D5 candidate merge in this bootstrap.
   On this personal repository a non-author maintainer/admin cannot be
   assumed. To enable a trusted write collaborator, use a separate policy PR
   authored by that collaborator, with the verified stable numeric GitHub
   user ID added to `.github/d5-trusted-reviewers.json`. The repository owner,
   not the policy PR author, must personally review that change; all normal
   approvals/checks and the Code Owners requirement still apply. The verifier
   reads the allowlist only from its trusted protected-main checkout. Empty
   authorizes no write collaborators, malformed policy blocks, and GitHub
   Actions variables and dispatch inputs grant no authority. A designated
   collaborator must still hold the real current write role and approve the
   exact candidate; read/triage/revoked access and self-review do not qualify.
   Revoke trust through the same protected policy or revoke repository access.
3. On trusted protected main dispatch existing Battery Guard CI with
   `d5_preflight=true`, `d5_pr=<number>`, `d5_candidate_sha=<full SHA>`,
   `deploy_web=false`. This job checks same-repo source, exact qualifying
   non-author review, latest canonical CI and checkout, then emits only
   `d5-source-proof.json`. Check the run URL, head, and digest via GitHub
   independently and revalidate them immediately before signing. Source
   proof is not an APK, attestation of private custody, or signing warrant.
4. Sign only if the historical INTERNAL key already resides with the verified
   private signer. Do not export, move, duplicate or replace it. A public repo's
   old repository secret is not proof of safe custody. The new CI does not
   consume it, but a repository secret still has the repository's existing
   authority; timeboxed source review/protection do not retroactively revoke it.
   Do not sign if the only available route would require restoring public
   signing or transferring that key. No CI or release dispatch with real
   credentials as part of this proposal.

## Numeric identity, custody and signing

- Maintain one reviewed allocation log for all distributed variants. Record
  previously issued codes, including actual APK manifest code per ABI and
  Play Console maximum if a Play publication is eventually in scope. Reserve
  each candidate code once on the verified maximum. The signer enforces a
  durable locked reservation in one persistent private custody root before signing.
  Every new Free or Premium variant from this root requires its own higher code;
  a failure after reservation burns the number. Preserve the ledger, do not
  use a second root, and maintain the cross-channel distribution history. Historic public lower bound is 4006, not +27 or 2006:
  v0.5.0 universal/ARMv7/ARM64/x86_64 are 6/1006/2006/4006. Do not assume
  4007 is unallocated in unobserved tracks. A missing prior ledger or installed
  identity blocks an in-place claim. A release Name does not determine the code.
- Build with Flutter 3.47.5 in a disposable, key-free VM or under a distinct OS
  security principal from the signer. Do not mount the owner's home, signing
  volume, shell credentials or Gradle/Flutter credential caches. Stripping
  environment variables alone does not isolate a shared operating-system user. Check source receipt SHA,
  commit/tree, checked-in lockfile, independently allocated code and variant.
  Use `scripts/d5_private_build.py --help` from the reviewed infrastructure
  checkout, supplying fresh exact source, Flutter, validated proof and digest,
  reviewed floor, private output, and selected Free/Premium test variant.
  No `--split-per-abi`: target ARM64 only, verify actual manifest code.
  This script emits unsigned APK and digest-pinned build receipt locally.
- Transfer APK and receipts only through previously approved direct private
  custody. Qualify allowed and unauthorized access with harmless dummy
  bytes before using a new delivery channel. A local owner-only directory
  is not a private download link; a separate verified handoff is needed.
  One compatible delivery pattern is an existing personal My Drive folder
  restricted to the verified owner (not a shared drive, domain or anyone-link).
  Verify effective permissions on both folder and file, byte-for-byte authenticated
  download and denial in a signed-out session with a disposable ZIP fixture.
  This tests delivery, not signer isolation or an authenticated third party.
  Recheck permission metadata before and after each real transfer, confirm the
  downloaded signed SHA and only send the ordinary restricted URL to the owner.
  Never upload signing material, share bearer download URLs or put private links
  and account identifiers in GitHub or public build logs.
  Keep builder and signer environments separate. Never run Flutter or
  candidate scripts with signing material mounted. Do not turn GitHub Actions
  in this public repo into a file-transfer bridge.
- On a separate POSIX owner-only jump point, use the trusted infrastructure
  copy of `scripts/d5_private_sign.py --help`, not a script from the candidate
  checkout. Independently validate the source and build receipts and all
  expected digests. The tool consumes only frozen unsigned bytes and invokes
  Android tools. The pre-existing keystore remains in its approved location;
  prompt for secrets locally. The receipt is about the final bytes, not a
  usage authorization. No network upload, if the signer is missing do not
  improvise a replacement identity.
- Require the package `com.riccardopinato.batteryguard`, manifest code and
  ABI, historical INTERNAL certificate and exact artifact SHA/byte count.
  Verify 16 KiB ZIP alignment and native ELF load segments on the final APK.
  Run separately on a 16 KiB kernel to qualify runtime; run physical D5 on
  Redmi and Samsung. On any failure stop, preserve installed data, do not
  uninstall or force downgrade. The public historic signer, INTERNAL, debug,
  Play upload key and Play App Signing key are distinct until proven otherwise.

No change to the production release workflow, commercial gates, package,
secrets, historical release assets, Play setup, or #25 in this proposal.
This two-stage contract may be reviewed by App Factory later as a reuse
candidate. Do not copy it with Battery Guard identities or promote Golden.
