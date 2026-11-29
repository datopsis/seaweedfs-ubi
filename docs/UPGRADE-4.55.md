# SeaweedFS 4.53 to 4.55 qualification

## Selection and public release notes

Owner decision, 2026-11-29: select the official
[4.55 release](https://github.com/seaweedfs/seaweedfs/releases/tag/4.55),
published 2026-11-23, commit
`a98c9e27185cf1003eca095761a39973c60734db`. It is the current release,
updates `golang.org/x/net` to v0.62.0 for the module finding blocking 4.53,
and includes the STS/IAM policy evaluation changes Phase D depends on.
Phase D catalog credential vending will be qualified on 4.55.

Public release-note reasons for this selection:

| Release | Upstream change | Public description |
| --- | --- | --- |
| [4.54](https://github.com/seaweedfs/seaweedfs/releases/tag/4.54) | [#12665](https://github.com/seaweedfs/seaweedfs/pull/12665) | Evaluate each policy condition against its own values. |
| [4.55](https://github.com/seaweedfs/seaweedfs/releases/tag/4.55) | [#12762](https://github.com/seaweedfs/seaweedfs/pull/12762) | Evaluate request condition keys for STS sessions. |
| 4.55 | [#12895](https://github.com/seaweedfs/seaweedfs/pull/12895) | Evaluate credential trust policies with the policy engine. |
| 4.55 | [#12699](https://github.com/seaweedfs/seaweedfs/pull/12699) | Complete bucket-listing IAM condition handling. |

This review is limited to the public release notes and the owner's selection
reasons. It makes no new source-level compatibility or storage-format claim.
Consumer-visible STS/IAM evaluation changes above require Phase D qualification.
The Phase A work remains in #81, after #82 and this upgrade merge under
coordinator review. This PR does not qualify either phase.

## Coordinator hold and refreshed UBI bases

Coordinator decision, 2026-11-29: keep PR #88 draft until the first official
SeaweedFS release containing `github.com/apache/thrift >= v0.25.0`, then retarget
the upgrade to that release. The signed 4.55 binary contains v0.24.0. No module
bump, binary patch or exemption is permitted (owner rule 2026-11-13).
#82 and #81 remain deferred until the upgrade can merge.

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

The lock retains `large_disk`, `5BytesOffset`, the 8000GB marker, signed
container acquisition, and separate AMD64/ARM64 manifests and binary digests.
In [acquisition run 46301269994](https://github.com/datopsis/seaweedfs-ubi/actions/runs/46301269994),
each native runner independently ran the existing lock generator, verified the
index and both manifests against the pinned Cosign identity/issuer, checked the
certificate SHA against the tag API, and measured identical per-architecture
bytes. The committed lock combines the two native version measurements.

Both report `version 8000GB 4.55 a98c9e271 linux <architecture>` without
emulation. Both are statically linked with no ELF interpreter/dynamic segment
and no glibc requirement. See [acquisition evidence](ARTIFACT-ACQUISITION.md#verified-evidence-for-the-current-lock)
and the [lock](../artifacts/seaweedfs.lock.json).

Image SBOMs from that run identify **go1.26.11** and
**golang.org/x/net v0.62.0** on both architectures. The CI Go analyzer toolchain
is separate from the toolchain embedded in the shipped upstream binary.
The current lock was not built with go1.26.6. This build-version observation is
not a vulnerability-gate disposition.

Upstream container signature and certificate verification use the existing
policy. Upstream provenance/SBOM attestation predicates remain unverified.
Built-image provenance checks still bind the exact source revision and lock
SHA-256, including alternate upgrade-baseline locks.

## Verification and limits

Native CI and paired vulnerability evaluator results are recorded in
[PR #88](https://github.com/datopsis/seaweedfs-ubi/pull/88). No exemption, human sign-off, or release approval is recorded.

The existing native AMD64/ARM64 jobs exercise restricted runtime, authenticated
S3, TLS, inter-component configuration, observability, state survival,
replication, bounded storage exhaustion, and cold backup/restore. The existing
4.46 cold-upgrade coverage is retained; the same harness additionally tests
4.53 → 4.55 with a frozen copy of the previous lock. Rollback restores the
complete pre-upgrade backup into fresh storage under the old binary and
abandons post-backup writes.

These are development images on GitHub-hosted Ubuntu runners, separated roles
on one host, LevelDB2, replication `000` for upgrade/rollback, and static
identities. They do not qualify in-place downgrade, rolling or multi-host
migration, other metadata backends, custom fsync rules, release-candidate
binding, platform support, FIPS/STIG status, or production credential vending.
Historical 4.53 source/default reviews are not carried forward as 4.55 evidence.

All image builds, binary acquisition, image unpacking, scanners, runtime tests,
and architecture validation run in GitHub Actions. Local work is limited to
lint, mocked/unit checks, YAML parsing and LF validation.

No deployment topology is changed. No lakehouse-integration diagram change is
needed for this packaging upgrade. Phase A's TLS profile/PKI and remaining
trust diagrams must be reviewed with #81, including diagram follow-ups in
`lakehouse-integration/docs/diagrams/`.
