# SeaweedFS 4.57 to 4.59 qualification

Owner scope, 2026-12-26: upgrade the official Path B binary without module
overrides, patches, exemptions, or changes to existing assertions. The
[4.59 release](https://github.com/seaweedfs/seaweedfs/releases/tag/4.59)
resolves to `60e76eee9075655a9020b59f1251431b2241f40a`.
This record concerns development images; it is not release approval.

## Prerequisite: shipped binary versions

The tagged `go.mod` declares Go 1.27.4 and x/net v0.65.0. The tarball
pipeline uses Go 1.27.4, but the admitted container pipeline uses
`docker/Dockerfile.go_build` with `golang:1.27-alpine`. Consequently neither
the module directive nor the tarball toolchain decides the Path B result.

Native GitHub Actions
[measurement run 51908047737](https://github.com/datopsis/seaweedfs-ubi/actions/runs/51908047737)
runs the unchanged `scripts/update-lock.py` independently on AMD64 and ARM64.
It verifies the index and both architecture-manifest Cosign signatures using
the exact release workflow identity and OIDC issuer, and cross-checks the
certificate repository/commit with the official tag API. It extracts only
`/usr/bin/weed` for admission and records `go version -m` on each native binary.

- Index: `sha256:8260decb7d67226b8faf90b17c95f8eee31a5ab1768a19e8eaa5de00d7583746`.
- AMD64 manifest: `sha256:52a87266e938f5ccf0e8004f9ab534fab527eb4af11119256717c78067ef79ae`.
- ARM64 manifest: `sha256:f19e5f66037825d0a72a0058c6dbfd9fe23c45ae852fd1688a45b7db910bbd13`.
- Both embedded toolchains: **go1.27.5**; both embedded x/net modules: **v0.65.0**.
- Certificate identity: `https://github.com/seaweedfs/seaweedfs/.github/workflows/container_release_unified.yml@refs/tags/4.59`.
- Issuer: `https://token.actions.githubusercontent.com`; Rekor log index: `4525832896`.

The exact upstream advisory thresholds are:

- CVE-2026-97044, [GO-2026-7051](https://vuln.go.dev/ID/GO-2026-7051.json):
  Go 1.26.12 / 1.27.5; x/net v0.64.0.
- CVE-2026-97048, [GO-2026-7037](https://vuln.go.dev/ID/GO-2026-7037.json):
  Go 1.26.12 / 1.27.5.
- CVE-2026-97049, [GO-2026-7039](https://vuln.go.dev/ID/GO-2026-7039.json):
  Go 1.26.12 / 1.27.5.
- CVE-2026-97050, [GO-2026-7038](https://vuln.go.dev/ID/GO-2026-7038.json):
  Go 1.27.5; the advisory does not mark Go 1.26 affected.
- CVE-2026-97053, [GO-2026-7049](https://vuln.go.dev/ID/GO-2026-7049.json):
  Go 1.26.12 / 1.27.5.

Both measured binaries meet every listed threshold. These are the fixed
versions themselves, not a requirement for a later patch. This prerequisite
does not replace the existing final-image vulnerability gates.

The earlier measurement
[run 51907649433](https://github.com/datopsis/seaweedfs-ubi/actions/runs/51907649433)
also verified and measured both binaries successfully, but failed to retain
artifacts because the upload action excluded the hidden evidence directory.
The measurement was repeated once with a visible evidence directory. No
security or runtime assertion was changed for that retention correction.

## Public 4.58 and 4.59 release-note review

Sources: [4.58 notes](https://github.com/seaweedfs/seaweedfs/releases/tag/4.58)
and [4.59 notes](https://github.com/seaweedfs/seaweedfs/releases/tag/4.59).
The following are public release-note changes relevant to security, STS/IAM,
S3 authentication, and gRPC; they are not claims of local qualification.

### 4.58

- S3 authentication verifies each signed-streaming chunk and the trailer
  signature ([#13671](https://github.com/seaweedfs/seaweedfs/pull/13671));
  configured S3 regions reject signatures scoped to a different region
  ([#13846](https://github.com/seaweedfs/seaweedfs/pull/13846)).
- Policy evaluation separates identity claims from request condition keys
  ([#13678](https://github.com/seaweedfs/seaweedfs/pull/13678)) and S3 Tables
  tag conditions ([#13674](https://github.com/seaweedfs/seaweedfs/pull/13674)).
- IAM adds GetAccessKeyLastUsed; PostgreSQL credential persistence includes
  service accounts (#13790, #13804). The STS key test helper clears cached
  filer connections (#13621); the notes identify no separate production STS
  behavior change under that entry.
- S3 catalog listeners inherit S3 TLS settings (#13652); block storage adds
  gRPC TLS to filer/master connections (#13798). HTTP/2 request idle timeout
  pauses until a response (#13766); EC unmount uses the topology's gRPC port
  (#13696). gRPC-cache cleanup entries include test-only changes.
- S3 listing marker/prefix lookups stay within their bucket (#13654); filer
  configuration read/parse errors refuse startup (#13799); write-once entries
  reject cp.from replacement (#13653). Volume record-size and replication
  string validation are tightened (#13800, #13750).
- The dependency list moves gRPC to v1.87.0-dev (#13570). Helm changes allow
  per-component opt-out of a release-pod ingress rule (#13650); this packaging
  does not adopt that chart. Upstream's mount entrypoint keeps root (#13855);
  this image keeps its own unchanged non-root entrypoint.

### 4.59

- IAM role-session policy must allow the assumed role, and STS actions match
  Resource ([#14004](https://github.com/seaweedfs/seaweedfs/pull/14004)).
- Self-service IAM actions require the user's own signing keys and honor
  explicit Deny ([#14003](https://github.com/seaweedfs/seaweedfs/pull/14003));
  source-policy rechecks retain the caller's permission boundary
  ([#13972](https://github.com/seaweedfs/seaweedfs/pull/13972)).
- S3 Tables honors caller/group IAM policies (#13953) and service-account
  action limits on catalog requests (#14069); these routes remain outside
  this image's qualified API boundary.
- SSE-KMS chunks are checked against the entry's key commitment (#14104);
  SSE-S3 multipart parts receive fresh IVs (#14098). GCP KMS decryption,
  local-key existence checking, and credential-load error propagation change
  (#14052, #14100, #14102). Shared SSE code moves to s3_sse (#14097).
- CORS preflights reject when no rule permits them and continue considering
  rules after method/header mismatches (#14105, #14103). aws-chunked mount
  bodies are refused (#13973); conditional deletes recheck If-Match (#14026).
- Master ping targets apply the whitelist (#14091); volume/filer pings match
  gRPC addresses (#14092). ReceiveFile refuses overwriting mounted volume
  files (#14059); volume RPC read ranges are validated (#14061). Canceled
  metadata-follow calls stop replaying persisted logs (#13945).
- x/net moves to v0.65.0 (#14035). Upstream adds a distinct FIPS image using
  validated modules (#14131); this image does not acquire that variant and
  makes no FIPS validation claim.

The 4.59 TLS source still selects `CertAndHostVerification` when global or
component `verify_server_host` is enabled. Runtime rejection behavior must
pass the existing strict TLS suite; source presence is not a test result.

## UBI RPM refresh

There is no RPM lock or package installation stage in this repository.
Following the existing procedure in [the prior evaluation](evals/2026-11-13-ubi-fix-availability.md),
the two `Containerfile` base index digests are refreshed from the official
Red Hat registry. Only registry metadata was read locally; index, architecture
manifest, and config SHA-256 values and descriptor sizes were verified.
Native image acquisition, assembly, SBOMs, scans, and RPM checks run in PR CI.

- UBI Minimal 9.9/1798010985 index:
  `sha256:66d1fdeeb28ccb47a769750494fddba2b23ddbca7dc3958f67ede3ff1d501b3d`.
  AMD64: `sha256:09568b994cc2a95c84ec65403f4456880b7d917b5c2f96d24648ab41bd445c3b`;
  ARM64: `sha256:137a7f88f0f9fbc3e4cf235182e9deda8360cb69ee5a586716a32e5e2cba464d`.
- UBI Micro 9.9/1797409667 index:
  `sha256:1e9b608b3cc00106edbb51b396c9cc4abd7f390b1bec3dbff769afd14ec12d03`.
  AMD64: `sha256:f9040e09c09956e5088ccecfd1fcffc0b10c30c87eef3c4e0e41bffb3c13c558`;
  ARM64: `sha256:6ef931ae4abc613b52eed73a31f678c1671ebc84cce892d81b9c04de4974d0ec`.

Metadata alone does not establish glibc/shadow-utils versions or CVE clearance.
Final native scanner inventories and the unchanged paired vulnerability gate
must establish the result on each architecture.

## Qualification and limits

At initial head `5d707bde79efabb9520c68d8895861ae12cecb28`, local deterministic
qualification stopped at **143/145** passing tests. The
same two affected test modules pass **21/21** tests on main
`5a6bb91a7f721d7225b1876b52a49ece163c5186` in an isolated worktree:

- `NativeEvidenceTests.test_recorded_suites_are_run_before_evidence_is_written`:
  the unchanged assertion expects two upgrade-suite invocations. Main has
  two; preserving them and adding the requested 4.57 baseline produces three,
  yielding `AssertionError: 3 != 2`.
- `ReleaseTagValidationTests.test_cli_emits_machine_readable_admission`:
  the unchanged test supplies a 4.57 release tag to the actual repository
  lock. Main admits it; the proposed 4.59 lock correctly returns exit 1:
  `REFUSED: tag SeaweedFS version '4.57' does not equal the artifact lock version '4.59'`.

These were repository-test coupling failures, not observed changes in upstream
runtime behavior. The coordinator approved only changing the successful CLI
case's supplied/expected tag from 4.57 to 4.59 and the expected upgrade count
from two to three (with its explanatory comment). Negative cases and all
security assertions remain unchanged. Final checks must pass on that revision.
Artifact-lock checks and all 14 fail-closed lock cases pass; workflow YAML,
LF checks, and the generated requirement trace pass. At that head, native CI subsequently passed on both architectures: paired
vulnerability admission, all runtime suites, STS 81/81, signature coverage
52/52, and each cold-upgrade/rollback path 7/7. The upgrade PR records final-head
results separately.

The upgrade PR records final native results; pending or failed checks do not
qualify this revision. Every existing gate remains blocking; apart from the
two approved fixture updates above, assertions are unchanged, including STS (81 assertions), signature coverage
(52 assertions), verify_server_host, mq.broker refusal, and TLS 1.3-only tests.
The historical 4.46 and 4.53 cold upgrades remain; a byte-for-byte copy of the
main-branch 4.57 lock adds a 4.57 to 4.59 cold-upgrade and backup rollback run
using the unchanged upgrade suite. A changed-behavior assertion failure stops
the upgrade for the coordinator; it does not authorize adapting the assertion.

The topology remains single-host separated roles, with suite-specific
standalone and replication fixtures. No architecture or deployment topology
changes. No multi-host, rolling upgrade, in-place downgrade, other filer
backend, release candidate, production credential vending, FIPS, or STIG
claim follows. Cosign identity verification is preserved; upstream
provenance/SBOM attestation predicates remain unverified. Release tarballs
still publish no signatures or secure checksum manifest and are not admitted.


## TLS baseline comparison

Main's latest CI [run 51906162874](https://github.com/datopsis/seaweedfs-ubi/actions/runs/51906162874)
at `5a6bb91a7f721d7225b1876b52a49ece163c5186` retains native AMD64 and ARM64 TLS
artifacts with `phase_a_complete=false`, 193 PASS rows and one CANARY each.
Main's unchanged profile permits TLS 1.2 through TLS 1.3. The initial PR run has
the same results. This is pre-existing, not a 4.59 regression, and is left
unchanged in this packaging upgrade. The coordinator places TLS 1.3 enforcement
at the integration layer; that layer is not qualified by this repository's CI.
