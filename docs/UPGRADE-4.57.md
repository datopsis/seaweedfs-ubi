# SeaweedFS 4.53 to 4.57 qualification

## Selection and source review

Owner decision 2026-12-14: upgrade to 4.57 (security and dependency fixes).
This supersedes the earlier hold. The official
[4.57 release](https://github.com/seaweedfs/seaweedfs/releases/tag/4.57),
published 2026-12-07, resolves to
`7ccf7edddc94ae5a5a86ba8fa34acefbb8a706e1`.
No module override, binary patch, exemption, or human sign-off is introduced.

The 4.57 tagged source was read, and GitHub comparisons confirm each requested
merge commit is an ancestor of the release (zero commits behind):

| Change | Merge commit | Tagged-source confirmation |
| --- | --- | --- |
| [#12577](https://github.com/seaweedfs/seaweedfs/pull/12577), [#12868](https://github.com/seaweedfs/seaweedfs/pull/12868) | `6388dfca9`, `88aa5e9eb` | DeleteObjects body verification remains present in `weed/s3api/s3api_object_handlers_delete.go`, with checksum tests. |
| [#12662](https://github.com/seaweedfs/seaweedfs/pull/12662) | `504de9b56` | `LoadClientTLSForTarget` and per-target allowlist fallback remain in `weed/security/tls.go`. |
| [#12663](https://github.com/seaweedfs/seaweedfs/pull/12663) | `d80e905fc` | Global/component `verify_server_host` selects `CertAndHostVerification`; scaffold default remains false. |

Source links: [TLS](https://github.com/seaweedfs/seaweedfs/blob/4.57/weed/security/tls.go),
[configuration](https://github.com/seaweedfs/seaweedfs/blob/4.57/weed/command/scaffold/security.toml),
[go.mod](https://github.com/seaweedfs/seaweedfs/blob/4.57/go.mod).
The module file declares Go 1.27.4, `github.com/apache/thrift v0.25.0` and
`golang.org/x/net v0.62.0`. Shipped-binary build information must independently
confirm its toolchain and dependencies in final native CI.

Per-target API presence does not establish per-target coverage for every role.
The 4.57 scaffold explicitly scopes target selection to filer; other components
use one outbound allowlist. #81 must qualify the actual call sites and retain
any unmet strict target-identity requirement as a blocker. Host verification is
opt-in upstream; #81 will explicitly enable it and test rejection behavior.
This packaging upgrade does not qualify Phase A or Phase D.

## Digest-pinned UBI bases

On 2026-11-29, the `latest` metadata on `registry.access.redhat.com` resolved to
UBI 9.9 for both inputs. The new index digests are pinned in `Containerfile`;
builds still fetch by digest only. The registry response SHA-256, each selected
architecture-manifest SHA-256/size and config SHA-256/size were cross-checked.

| Input | Published version/release | Index digest |
| --- | --- | --- |
| ubi-minimal | 9.9/1795198179 | `sha256:08d4c70f1baf6537a0728656cf7942d561e74a35916509d205b6519861266352` |
| ubi-micro | 9.9/1794478307 | `sha256:dbd325b96bcd432dd42816d31412bdf1dc0fb973b79ed310344bc23c76c068db` |

| Input | Architecture | Manifest digest |
| --- | --- | --- |
| ubi-minimal | amd64 | `sha256:2cb89feabb136a960f3e6d34f4bbcdff72404f3a18f43f01920e4a26ef389f18` |
| ubi-minimal | arm64 | `sha256:2caabd01df9c31b37f61d19e515c9913d77f0a1ece3558d30fed8ed56490914a` |
| ubi-micro | amd64 | `sha256:6e5529ed4ca394a3cfbed2ea2cff0615b69b401a4e5d66d71364ec380634db10` |
| ubi-micro | arm64 | `sha256:4d31030f31dbe2c812eef22b8ac14c3ab1ff1bf43303e26e6d36b495aa2c4349` |

CI uses the existing digest-pinned pull helper, offline assembly, source/lock
provenance checks, and pinned Syft/Grype/Trivy tools. The existing SBOM step also
retains native SBOMs of both bases and prints their libgcc versions; the final
image SBOM records the effective runtime RPM set. The measured versions and
unchanged paired gate result are recorded in [PR #88](https://github.com/datopsis/seaweedfs-ubi/pull/88).

UBI verification here is registry TLS plus content-digest validation; the repo
has no separate UBI publisher-signature verifier. SeaweedFS Cosign verification
is unchanged. The SeaweedFS binary lock contains no UBI or RPM pins; its bytes
are unchanged by this base refresh. This repo lacks per-architecture RPM locks,
unlike the sibling images; adding them is deferred beyond this PR.

## Artifact identity and native acquisition

[Acquisition run 49296864571](https://github.com/datopsis/seaweedfs-ubi/actions/runs/49296864571)
ran the existing lock generator independently on native AMD64 and ARM64.
Both verified the index and both manifest Cosign signatures against the pinned
workflow identity/issuer, cross-checked the certificate SHA against the tag API,
and measured identical binary hashes, sizes and linkage. The reviewed lock
combines their native version strings; no emulation was used.

Both report `version 8000GB 4.57 7ccf7eddd linux <architecture>`.
The variant remains `large_disk`, `5BytesOffset`, 8000GB. Both binaries are
statically linked, without needed libraries or a glibc requirement.
See [artifact evidence](ARTIFACT-ACQUISITION.md#verified-evidence-for-the-current-lock).
Upstream provenance/SBOM attestation predicates remain unverified.

## Verification and limits

Final current-head native evidence and unchanged paired vulnerability evaluator
results will be recorded in [PR #88](https://github.com/datopsis/seaweedfs-ubi/pull/88).
The unchanged evaluator now executes in each native PR job, after the runtime
suites, so its decision is a CI result. #82 adds repository-aware RPM policy.
Pending results are not qualification. Required job names, scanner policy,
provenance checks and runtime restrictions are unchanged.

The native jobs retain all existing runtime suites, 4.46 → 4.57 and 4.53 → 4.57
cold upgrades, and rollback by restoring complete pre-upgrade backups under the
old binary. These are development images on GitHub-hosted Ubuntu runners,
separated roles on one host, LevelDB2 and replication `000` for upgrades.
They do not qualify in-place downgrade, rolling/multi-host migration, other
backends, release-candidate binding, production credential vending, platform
support, or FIPS/STIG status. Historical source/default reviews are not carried
forward as 4.57 evidence.

All builds, acquisition, unpacking, scans and runtime tests run only in the PR's
GitHub Actions. Local validation is limited to lint/unit/YAML/LF checks.
#82 follows this upgrade, then #81, each on top of 4.57. The coordinator reviews
and merges. No deployment topology or release publication is changed here.
