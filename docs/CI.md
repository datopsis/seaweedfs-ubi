# Continuous integration

CI runs deterministic repository validation and a native image matrix on AMD64
and ARM64. A green matrix demonstrates the listed tests on GitHub-hosted Ubuntu
runners for the reviewed development image. It is not release-image, RHEL,
OpenShift, multi-host, release-SBOM, or signing evidence. The native image gate
is scoped to these development images, not a release candidate.

The 4.53 inventories are historical. The current 4.59 upgrade and binary
measurements are recorded in [UPGRADE-4.59.md](UPGRADE-4.59.md). Each native job
runs the repository-aware paired vulnerability evaluator before runtime suites.
Only RPM fixes proven unavailable in the exact pinned native UBI repositories
are deferred; query/evidence failures and fixed non-RPM High/Critical findings
still block. A rejection fails the native matrix. No exception is introduced.

## Triggers and authority

`.github/workflows/ci.yml` runs for pull requests, pushes to `main`, a weekly
schedule, and manual dispatch. Its default token permission is read-only
repository content. Jobs have explicit timeouts, use immutable Action commit
SHAs, disable persisted checkout credentials, and cancel obsolete runs for the
same workflow and ref.

The stable `validation` and `native image` aggregate jobs each depend on every
job in their scope. Branch protection can require those two names without
depending on matrix job names that may change later. A failed or unavailable
architecture makes the `native image` aggregate fail; no architecture is
silently skipped.

An active ruleset on the default branch requires `validation`, `native image`,
`codeql`, and `dependency review` from the GitHub Actions app, with the pull
request branch up to date before merge. The existing pull-request and
history-protection ruleset remains in place. These required checks apply to
future merges; they cannot retroactively validate earlier commits or pull
requests.

## Current automated checks

The repository-validation job:

- installs pre-commit and its dependencies from the hash-locked requirements
  file using binary wheels only;
- runs every pre-commit check, including shellcheck, actionlint, Containerfile
  linting, private-key detection, and artifact-lock validation;
- runs deterministic Python unit tests, including negative backup-archive cases;
- checks the generated initial L1/L2/L3 requirement trace for structural errors,
  stale Python method and selected shell-suite markers, and committed-view
  drift; this does not close unlinked or manually assessed requirements or
  qualify a release;
- runs `tests/lock.sh`, which proves realistic inconsistent artifact locks are
  refused; and
- audits workflow security with zizmor.

The configuration-security job scans repository configuration with Trivy and
fails on High or Critical findings. It is deliberately separate from future
image vulnerability scanning: those results describe different subjects and
must remain independently reviewable.

## Native image matrix

The pinned Syft step retains SPDX inventories for the native UBI Minimal trust
source and UBI Micro runtime base alongside the final image SBOM in each
`development-image-<architecture>-spdx` artifact. It records each base's libgcc
version without changing the base contents. The selected base index and
architecture digests are documented in [the upgrade record](UPGRADE-4.59.md).

The native matrix uses `ubuntu-24.04` for AMD64 and `ubuntu-24.04-arm` for
ARM64. Each job checks `uname -m` before acquisition, and checks the assembled
image architecture before running it. The jobs do not install emulators.

Each native job also acquires the signed historical 4.46, 4.53, and 4.57 lock fixtures,
builds them with the current packaging, and exercises each cold upgrade and complete
backup rollback described in [the upgrade record](UPGRADE-4.59.md). This is a
one-host, LevelDB2 development test, not a rolling or multi-filer upgrade claim.

After all native suites pass, each job retains a machine-readable development
record for 14 days with its architecture, source commit, run ID and attempt,
local image ID, and completed suite names. A separate job downloads both
records and refuses missing, duplicate, stale, or cross-run architecture
evidence. The stable `native image` check requires this reconciliation as well
as both native jobs. The combined `development-native-evidence` artifact is
transport for a later standard assessment: it asserts no IMG criterion or
control, contains no published image digest, and is not release eligibility.

For each architecture, CI validates the reviewed lock, verifies the signed
upstream image index and architecture manifest, extracts the binary by digest,
and runs negative admission and assembly tests. The assembly tests verify that
a missing or altered bundle, changed lock, or unavailable pinned base prevents
a build invocation. A runtime shim also checks the `--pull=never` and
`--network=none` command arguments; it does not substitute for the real build.
CI pulls digest-pinned UBI bases in a separate networked step, then invokes
`scripts/build-image.sh`, which re-verifies the bundle, forbids pulling, and
disables Podman's build network. The development image is not published by
these jobs.

Immediately after the native build, CI exports that architecture's complete
filesystem and checks for package-manager executables, DNF/YUM configuration,
RPM signing keys, setuid/setgid files, and undeclared world-writable paths.
The scanner reads tar headers without extracting files; a malformed or empty
export fails. This is development image-content evidence for IMG-06 and IMG-09,
not release-candidate evidence or proof for the other architecture.

Before assembly, each native job also re-verifies its locked `weed` binary and
runs `govulncheck` v1.8.0 in symbol-level binary mode using a pinned Go 1.27.1
toolchain. It retains the raw streaming JSON under
`development-binary-<architecture>-govulncheck` for 14 days. The report
records the scanner version and Go vulnerability database timestamp. Its
validator checks the scan mode and module inventory, but does not turn known
findings into a pass or fail: the planned fixed High/Critical image gate is
separate. Binary-mode results cannot establish supported-role call paths or
replace the image-level Grype and Trivy inventories. The [Go triage record](GO-VULNERABILITY-TRIAGE.md)
records the first pinned run and its newly surfaced module-level findings.

Every native job then runs the restricted-runtime smoke, separated-role cluster,
authenticated S3 and multipart, SigV4 signature coverage, adversarial STS
credential vending, S3 TLS, inter-component security, observability,
state-survival, one-host replication, bounded resource-exhaustion, and cold
backup/restore suites. These retain their individual scope limits: the
one-host replication test is not multi-node durability evidence, and a bounded
`tmpfs` is not a physical-disk failure test.

After assembly, each native job saves its development image as a local OCI
archive and scans that archive with pinned Syft. It validates the SPDX 2.3
document for a SeaweedFS Go module and Go dependency inventory, then retains
the per-architecture SPDX JSON as a CI artifact for 14 days. The OCI archive
itself is temporary and is not published. These are image-inventory artifacts
for the tested development builds; they are not vulnerability scan results,
release-image SBOMs, provenance, or signatures.

Each native job also scans that same local OCI archive with pinned Grype and
retains the complete JSON vulnerability inventory for 14 days. This first
inventory run does not suppress unfixed findings or fail on vulnerable packages;
its purpose is to expose and triage the actual image findings before enforcing
the planned fixed High/Critical gate. A green CI result therefore means the
scan ran and produced a parseable report, not that the image is vulnerability
free. The reports describe development images only, not release candidates.
The [first inventory run](https://github.com/datopsis/seaweedfs-ubi/actions/runs/35179973550)
with Grype 0.118.0 reported 35 active matches on each architecture, including
three fixed High findings in the prebuilt SeaweedFS binary's Go dependencies:
`GHSA-2v4p-qf9q-27wj` in `google.golang.org/grpc` and `GO-2026-6354` and
`GO-2026-6355` in `golang.org/x/crypto`. Four other High matches had no fix
reported. These are scanner findings, not an exploitability determination or a
waiver. The fixed findings require upstream-version triage before a gate can
pass; the JSON artifacts retain package versions, fix data, and other findings.

Each native job also retains Grype SARIF for 14 days. On `main` only, after both
native jobs pass, a separate job downloads each SARIF and uploads it under a
distinct scanner and architecture category to GitHub's Security → Code
scanning alerts.
This publication job alone has `security-events: write`; pull-request jobs have
read-only credentials and do not publish alerts. The dashboard is for triage,
not a vulnerability gate or proof of release-image security. JSON remains the
more complete scanner inventory, including findings that a SARIF viewer may
not display in the same detail. Alert dismissal requires a documented triage
reason and is not a substitute for remediating a fixed finding.

Trivy separately scans a Docker-format export of the same local development
image, because its tar-file input does not use the OCI archive consumed by
Syft and Grype. The action and scanner version are pinned; only vulnerability
scanning is enabled, with all severities and unfixed findings retained in
per-architecture JSON artifacts for 14 days. CI validates that the report
identifies a container image and includes both OS and language-package scan
targets. A successful Trivy inventory does not mean zero findings, satisfy
the fixed High/Critical gate, or qualify a release image. The Docker-format
archive is temporary and is not published. The native job also converts the
validated Trivy JSON inventory to SARIF without scanning the image a second
time and retains that SARIF for 14 days. After both native jobs pass on `main`,
the same narrowly permissioned publication job uploads Trivy SARIF under
separate per-architecture categories. These alerts are additional triage
views, not a vulnerability gate; compare scanner aliases and severity before
treating Grype and Trivy alerts as independent findings.

The [first Trivy inventory run](https://github.com/datopsis/seaweedfs-ubi/actions/runs/35209080479)
reported 11 findings per architecture: seven OS-package and four Go-binary
findings. Its fixed High `CVE-2026-84445` is the same gRPC advisory Grype calls
`GHSA-2v4p-qf9q-27wj` ([Go vulnerability record](https://pkg.go.dev/vuln/GO-2026-6443)).
Trivy rates `CVE-2026-78662` and `CVE-2026-56855` Medium, while Grype rates
their aliases `GO-2026-6354` and `GO-2026-6355` High
([records](https://pkg.go.dev/vuln/GO-2026-6354),
[records](https://pkg.go.dev/vuln/GO-2026-6355)). Both scanners report those
`x/crypto` issues as fixed upstream. The severity disagreement and alias mapping
need explicit triage; neither scanner's lower rating is a waiver of the other.

### Trivy code-scanning identity review

On 2026-09-18, the repository's code-scanning API showed five successive pairs
of Trivy analyses on `main`, from commits `c59b4bba`, `cd3365a8`, `e4518ac9`,
`7f42176a`, and `e8786871`. Every AMD64 and ARM64 analysis reported the same 11
results and nine rules. The original 18 Trivy alert numbers, 79 through 96,
were created by the first pair and their most recent instances advanced through
the fifth pair; later analyses did not create duplicates for the unchanged
finding set.

The count is 18 rather than 22 because GitHub currently coalesces the four Go
findings, whose rule IDs and image-internal `usr/local/bin/weed` location match
across architectures. The seven OS-package results remain distinct for each
architecture. This is dashboard presentation behavior, not evidence that one
architecture was unscanned or that the shared finding exists in only one
binary. The per-architecture JSON and SARIF artifacts remain authoritative for
what each native job observed.

Trivy's generated SARIF does not currently supply `partialFingerprints`, but
GitHub's fallback identity was stable across these five unchanged analysis
pairs. Adding repository-generated fingerprints now would change established
alert identities without correcting an observed defect, so the workflow stays
unchanged. Reopen this decision if unchanged findings begin receiving new alert
numbers, if a Trivy conversion update changes locations or rule IDs, or if the
architecture categories stop preserving the expected per-architecture view.
Never dismiss duplicate alerts merely to repair presentation; retain the raw
inventories and correct the identity generation first.

The review used the read-only `code-scanning/analyses` and
`code-scanning/alerts` API endpoints. It did not update, dismiss, or resolve an
alert. The live [code-scanning dashboard](https://github.com/datopsis/seaweedfs-ubi/security/code-scanning)
is a triage view and will naturally change as advisories and images change.

The [Go vulnerability triage record](GO-VULNERABILITY-TRIAGE.md) groups aliases,
records the 4.53 findings and the historical 4.46 comparison,
and defines how the future gate must treat severity disagreements. It does not
approve an exception or qualify a new image.

The native jobs now run `tests/lib/vulnerability_gate.py` against both complete
inventories, with `--arch`, `--repo-dir` extracted from the pinned UBI Micro base,
and `--output` for the admission JSON. Fixable High/Critical findings block in
either scanner, preserving Grype's highest related severity. Only RPM fixes
proven unavailable from that architecture's enabled UBI repositories defer;
query errors and non-RPM fixes block. See [the policy](../SECURITY.md#installable-fix-vulnerability-gate).
The gate runs after runtime qualification and evidence collection, so a known
binary vulnerability cannot silently remove runtime coverage. Its failure fails
the existing `native image` aggregate. Release publication remains disabled.
Historical inventory-only observations above describe earlier CI runs, not the
current admission policy. The scheduled tracking job is skipped on PRs and
comments only when the complete deferred set changes.

The common listener parser is Python-based so results do not depend on the
runner's default `awk` implementing GNU-only `strtonum`.

## Code scanning

`.github/workflows/codeql.yml` analyzes GitHub Actions workflows and the
repository's Python tooling in separate jobs using the `security-extended`
query suite. It runs for pull requests, pushes to `main`, weekly schedules,
and manual dispatch. Checkout does not persist credentials; the CodeQL jobs
have read-only repository and Actions access, with `security-events: write`
as their sole write permission for code-scanning publication. A stable
`codeql` aggregate fails if either language analysis fails or is skipped.

Results are published to GitHub code scanning, not committed to the repository.
A successful workflow means both analyses ran and uploaded; it does not mean
the code has no findings, and it is not an image vulnerability scan.

## Repository security posture

`.github/workflows/dependency-review.yml` runs only for pull requests with a
read-only token. It compares dependencies recognized by GitHub's dependency
graph between the base and proposed revisions, and fails on newly introduced
High or Critical advisories in runtime, development, or unknown scopes. It
does not waive lower-severity findings, establish a license policy, inspect
the prebuilt `weed` binary's Go dependency inventory, or scan the assembled
image. GitHub's dependency graph was enabled after the first PR attempt
reported it unavailable; the [rerun](https://github.com/datopsis/seaweedfs-ubi/actions/runs/35176565149)
passed. The stable `dependency review` job is now required by the default-branch
ruleset. An empty or incomplete graph is not evidence that the image has no
vulnerable components; SBOM and image scanners remain separate work.

`.github/workflows/scorecard.yml` runs OpenSSF Scorecard on pushes to `main`,
weekly schedules, branch-protection-rule changes, and manual dispatch. It uses
read-only workflow defaults and narrows the analysis job to repository read,
OIDC publication, and code-scanning upload permissions. It publishes its
results to the OpenSSF service and uploads SARIF to GitHub code scanning. The
SARIF is also retained as a workflow artifact for five days. Scorecard does not
run on pull requests because published Scorecard results have stricter workflow
requirements; the normal CI and CodeQL workflows still validate the PR.

Scorecard evaluates repository practices, not the built image. Its code-scanning
category remains distinct from CodeQL and future image vulnerability results.
The default GitHub token may not expose every classic branch-protection setting
to Scorecard, so a partial branch-protection result must not be treated as proof
that no protection exists.
The first published Scorecard run and its findings are tracked in
[`SCORECARD.md`](SCORECARD.md); score changes are assessed from later runs,
not inferred from a ruleset edit.

## Local equivalent

```console
python -m pip install --require-hashes --only-binary=:all: \
  --requirement .github/requirements/pre-commit.txt
pre-commit run --all-files --show-diff-on-failure
python -m unittest discover --start-directory tests --pattern 'test_*.py' --verbose
bash tests/lock.sh
```

After acquiring an admitted binary with `scripts/fetch-artifacts.sh`, run
`bash tests/assembly.sh` to exercise the offline assembly refusals. This test
uses a runtime shim and does not build an image; the native CI jobs also run
the real Podman assembly.

After building this image and a verified local `lakekeeper-ubi` development
image, `bash tests/iceberg.sh` exercises a development-only standalone Iceberg
round trip. It is not yet a CI job or release-candidate evidence. See
[`docs/ICEBERG.md`](ICEBERG.md) for the exact scope and remaining pins.

Trivy and zizmor are pinned CI Actions in this increment; local invocations are
not documented as equivalent until their installation and version pins have a
repository-owned command.

## Work still required

The tag-triggered `release.yml` currently performs strict ref admission and
then fails intentionally. It has no publication or OIDC permission. The
digest-only signing primitive and remaining candidate, gate, and promotion
requirements are described in [`RELEASE.md`](RELEASE.md); no release evidence
location or retention period exists yet.

CI still needs release-image SBOM generation, Trivy and Grype image gates,
release evidence retention,
provenance, signing, and release automation. The lock's publisher-signature
negative cases remain a separate networked suite; acquisition itself verifies
the index and architecture manifest positively in each native job. A skipped or
unimplemented job is never evidence for that scope.
