# Phase A: verified TLS qualification of SeaweedFS 4.57

Owner Phase A decision 3 (2026-11-12, reaffirmed 2026-11-16 and 2026-12-14):
a strict identity gap owned by upstream is an **exact-outcome canary plus
explicit residual risk**, rather than a failing requirement or a relaxed test.
#88 and #82 are merged; this PR includes main `756435a` through a merge commit.
Current native qualification is pending CI. No production/platform or overall
Phase A completion is claimed by this bounded fixture alone.

## Host verification and strict discovery canary

The fixture sets `grpc.verify_server_host=true`. Preflight rejects removal or
downgrade. Correct-CN/wrong-DNS-SAN server mutations must prevent real object
operations and produce an explicit native hostname-mismatch diagnostic. Fresh
role processes prevent cached sessions from masking mutations. Restoring valid
certificates must restore signed write, byte-exact read, delete, post-delete
404 and bucket deletion. Generic TLS errors, timeouts and acceptance cannot
satisfy the hostname assertion. These passing assertions are unchanged.

SeaweedFS 4.57 provides per-target selectors for filer, but S3 reuses one
`grpc.client` option for filer calls and master discovery; master also shares
one option across master/volume targets. The strict test fixture keeps its
filer-only S3 server allowlist. The discovery canary requires the exact native
`AuthenticateServer: untrusted server identity [master master]` diagnostic.
Missing/different errors or evidence of successful master lock-ring discovery
fail loudly. The matching result is recorded as `REJECTED-CANARY` with status
`CANARY`; it does not fail CI or claim per-target selection was repaired.

The owner accepts interim S3 outbound trust **{filer, master}** while upstream
lacks distinct target selectors. This is a documented deployment decision,
separate from the deliberately stricter fixture used to observe the gap:

| Policy | Meaning and evidence |
| --- | --- |
| Strict canary: `{filer}` | Actual test profile; exact master rejection is required. |
| Accepted interim: `{filer, master}` | Shared S3 outbound identity set, with host verification still required. Not a claim that upstream gained per-call target selection or that this stricter fixture qualifies the complete interim deployment. |

Residual risk: the shared option cannot express independent master/filer
identity sets at each call site. Hostname checks remain necessary and enabled;
operators must also constrain CA issuance, client admission and network reach.
The interim trust does not authorize wildcard identities, shared private keys,
disabled verification, or broader filer/volume API authorization. Future
upstream behavior changes must be reviewed when the exact canary changes.

## Bounded four-role profile

The harness generates a fresh CA and separate serverAuth/clientAuth leaves per
role. HTTPS and gRPC have independently mutable server files. Each container
receives only its own server/client keys and the public CA. CA keys, unrelated
roots and adversarial leaves remain outside the containers. No keys or raw
logs are uploaded. Sanitized reports and image inspections are retained in CI.

| Role | HTTPS | gRPC | Inbound gRPC client CNs, plus probe-client |
| --- | --- | --- | --- |
| master | 9333 | 19333 | master-client, volume-client, filer-client |
| volume | 8080 | 18080 | master-client, filer-client, s3-client |
| filer | 8888 | 18888 | filer-client, s3-client |
| S3 | 8333 | 18333 | filer-client |

The actual roles never share the probe identity. Filer has target-specific
master/volume/S3 server allowlists. Master uses `master,volume`; volume permits
master. The strict S3 fixture permits filer. No passing client-admission
negative is broadened or removed for the canary.

All roles enforce TLS 1.2–1.3, client certificates, trusted roots and role
identities. S3 requires HTTPS client certificates under the owner's
every-listener policy. The filer keeps `disable_tls_verify_client_cert=false`;
HTTPS clients keep verification enabled. A private filer-admin JWT accompanies
administrative S3 RPC probes so authorization errors cannot stand in for TLS
refusal. It travels via a private header file. Logs are checked for secret
exposure. OpenID/user authentication remains Phase B.

Containers retain UID 1000, read-only root, no capabilities, no-new-privileges,
own-key-only mounts and explicit writable data volumes. TCP inventories are
read from `/proc/net/tcp` and `/proc/net/tcp6`. Direct certificate and plaintext
assertions run identically on IPv4 and IPv6. Wrong SAN, root, expiry and role;
missing/untrusted client certificates; forbidden plaintext; extra listeners;
and unexpected application responses remain failures.

`scripts/lib/tls_profile.py` is a host-side preflight for this exact recipe,
not an image entrypoint guard. It rejects malformed/mismatched material,
missing SANs, expired/wrong-role leaves, foreign keys, symlinks, policy changes,
extra/duplicate flags and environment overrides. The image defaults are not
changed by this PR.

## ARM64 HTTP 500 diagnosis and readiness

In [run 49304355262](https://github.com/datopsis/seaweedfs-ubi/actions/runs/49304355262)
on head `debd1133497fccabe9b3019fdf452c400dde0f38`, ARM64 logged:

- 14:17:32: volume server `volume:8080` registered with master.
- 14:17:47: collection `tls-28` growth created volume 190 but only one of seven
  requested volumes; placement reported zero remaining node candidates.
- 14:17:53: volume 190 was deleted; `tls-29` created/registered volume 191, again
  only one of seven, immediately followed by `No writable volumes` and HTTP 500.

This is not evidence that the volume server had never registered. The original fixture
had ten volume slots. Its expected-failure object path could create a bucket
and allocate collection volumes, then raise before bucket deletion. Those
synthetic collections survived the negative, reducing capacity for later
positive controls. The fix tracks buckets after successful creation and cleans
up expected-failure buckets **after restoring valid TLS**. Cleanup failures
remain fatal; the failed object write is never retried as a success.

Before each positive roundtrip, the harness now polls explicit conditions:
master `/dir/status` must identify `volume:8080` with at least seven free volume
slots (the upstream new-collection growth batch), and volume `/readyz` must
return HTTP 200. This is a bounded readiness/capacity wait, not a blind sleep
or write retry. A deadline still fails with retained topology evidence.
The signed write/read/delete assertions then run once and remain mandatory.
Native wrong-SAN negatives bypass this positive readiness guard so a readiness
error cannot satisfy certificate rejection; their exact hostname diagnostic
is still required. CI records readiness observations and the final native
results to confirm the diagnosis under both architectures.

## Evidence boundary

Historical 4.53 runs 43367583286/43369046646 recorded 158 PASS and four BLOCKER
observations per architecture; they do not qualify 4.57. The first 4.57 run
49300073189 established all three native hostname rejections/restored controls
on AMD64. Run 49304355262 repeated those three on AMD64 and volume/filer on
ARM64; ARM64 failed the object control before reaching master. Both jobs
completed cleanup. The revised head needs fresh CI evidence.

This remains a one-host four-role development fixture, not rolling/multi-host,
rotation/revocation or external-platform qualification. Native S3 callback
identity mutations and the full native per-edge wrong-root/expiry/role-swap
matrix are not yet qualified. Real TLS AssumeRole belongs to held #80.
Required S3 client certificates are not uniformly exposed by external clients.
TLS does not add S3 user/tenant authorization to filer/volume APIs; private
network isolation remains mandatory. See [SECURITY.md](../SECURITY.md#phase-a-grpc-identity-qualification).

## Follow-up capacity evidence

[Run 49310439614](https://github.com/datopsis/seaweedfs-ubi/actions/runs/49310439614)
at head `bc73836cbcbdd4e025543d5b62063d3a25ab2004` passed ARM64 TLS:
193 PASS observations and one exact CANARY, including all three native hostname
rejections and restored controls; cleanup completed. Ordinary native jobs,
scanner gates and reconciliation passed on both architectures.

AMD64 correctly failed the explicit readiness guard before native hostname
mutations. Its retained master topology was `Max=10`, `Free=2`, `Volumes=8`,
with registered `volume:8080`. Seven writable volumes belonged to the unnamed
internal collection (143–149), and one to `_meta` (141). These were not the
synthetic failed-control buckets. They remained after the bounded readiness
wait. Thus bucket leakage was an additional fixture defect, not the complete
capacity diagnosis; this was real fixture slot exhaustion, not a delayed
volume registration or a condition fixed by waiting longer.

The fixture budget is now a bounded **32 volume slots**: room for two internal
seven-volume growth batches, one seven-volume test collection, and headroom.
The >=7-free-slot readiness requirement, cleanup checks, write-once controls,
listener/role allowlists, hostname verification, negative assertions and canary
are unchanged. This adjusts test capacity, not a runtime image policy or a
storage-exhaustion assertion; the separate exhaustion suite is unchanged.
Fresh CI must qualify both architectures at the revised head.
