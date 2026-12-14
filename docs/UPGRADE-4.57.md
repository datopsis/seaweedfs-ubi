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

On 2026-12-14, the `latest` metadata on `registry.access.redhat.com` resolved to
UBI 9.9 for both inputs. The new index digests are pinned in `Containerfile`;
builds still fetch by digest only. The registry response SHA-256, each selected
architecture-manifest SHA-256/size and config SHA-256/size were cross-checked.

| Input | Published version/release | Index digest |
| --- | --- | --- |
| ubi-minimal | 9.9/1796881798 | `sha256:969c614c9128a36df6652a1b2a4e8cd20f3bb8ee0e95b4a2942389d374e82d74` |
| ubi-micro | 9.9/1796881716 | `sha256:9a20f9b755ac6d976f5259bc482b244d61afc340fd3b435f4465d5b4c7ba6d50` |

| Input | Architecture | Manifest digest |
| --- | --- | --- |
| ubi-minimal | amd64 | `sha256:24c239d562d1fc8de88eb32f294bf59a8155de37a5e554102b1f65d429bfdc0a` |
| ubi-minimal | arm64 | `sha256:466db1f27264a9062fdb5cf81ec2fbc1d6f2ecf43f2ed49a766164ec9035530d` |
| ubi-micro | amd64 | `sha256:e5cdecd39026e037429dcea296bce24ae71bb2ab4e6737d711fa67cb7b891dcc` |
| ubi-micro | arm64 | `sha256:32de7f664ca70e9d7899ac4e63f39e71ba915c2ecc4f4c426a80a8739d47b120` |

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
The unchanged evaluator now executes in each native PR job, before the runtime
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

## First 4.57 CI findings

[Run 49297844245](https://github.com/datopsis/seaweedfs-ubi/actions/runs/49297844245)
at head `e5d5af0baf8128cbd54ff3bf67fc0540940a4bff` measured **go1.27.4**,
**thrift v0.25.0** and **x/net v0.62.0** in both admitted binaries.
Acquisition, assembly, filesystem, provenance, SBOM and scanner inventories
passed on both architectures. Both standalone suites failed on the additional
MQ broker listener at 17777 (38 passed, 1 failed); later runtime suites and the
paired evaluator were skipped. The packaging now disables `mq.broker` and
refuses attempts to re-enable it; the exact listener assertion is retained.

Each complete Grype report has 43 records (3 High, 17 Medium, 15 Low, 8 Unknown)
and Trivy has 44 (3 High, 17 Medium, 15 Low, 9 Unknown). Both report
CVE-2026-136270 on glibc, glibc-common and glibc-minimal-langpack. Grype additionally
reports CVE-2026-84243 on those three packages at related-advisory High severity.
All six Grype and three Trivy fixed High records identify glibc
`2.34-290.el9_9.2` as the fix. No Go-module blockers appear in these reports.
The paired evaluator is moved before runtime qualification so later failures
cannot hide its decision. No finding is exempted.

To remediate those findings, both UBI inputs are refreshed to the published
2026-12-14 registry indexes above. Only index/manifest/config metadata was read
locally, with response digests and config sizes verified. Actual native RPM
versions and scanner clearance must be measured by the next PR CI run.
