# Remote signing with this image

> [!CAUTION]
> **Use SeaweedFS 4.55 or later.** SeaweedFS 4.53 did not verify the
> `DeleteObjects` request body against the signature; this is fixed in
> SeaweedFS 4.55. Upgrade any deployment that uses remote signing.
>
> Even on a fixed release, remote signing is **not** this project's
> table-isolation control: every remote-signed request runs with the signing
> identity's authority. Where table isolation matters, see
> [what to use instead](#what-to-use-when-table-isolation-matters).

Remote signing is a **supported feature with documented limits** in this
project (owner decision, 2026-11-11; see [SUPPORT.md](SUPPORT.md)). It is **not
a table-isolation control on SeaweedFS**. This document explains how to use it,
which parts of a signed request SeaweedFS checks, its limits, and the evidence
behind each statement.

## Contents

- [What remote signing is](#what-remote-signing-is)
- [How to use it with this image](#how-to-use-it-with-this-image)
- [Limits and risks](#limits-and-risks)
- [What SeaweedFS's signature check covers](#what-seaweedfss-signature-check-covers)
- [Diagrams](#diagrams)
- [Comparison with Lakekeeper's statement](#comparison-with-lakekeepers-statement)
- [Evidence and what it does not prove](#evidence-and-what-it-does-not-prove)

## What remote signing is

An Iceberg REST catalog can authorize data access in one of two ways. With
**credential vending**, the catalog gives the engine temporary storage keys
scoped to the table. With **remote signing**, the engine gets no storage keys
at all. Before every S3 request, the engine sends the request's method, URI,
headers, and (for `DeleteObjects`) body to the catalog's sign endpoint. The
catalog checks that the user may access the table and that the request stays
inside the table's location, signs it with the warehouse's own S3 credential
(AWS Signature Version 4, "SigV4"), and returns the signature. The engine then
sends the signed request to S3 itself, so data never passes through the catalog.

The security of that design rests on one assumption: **the object store checks
every part of the request the catalog approved.** The catalog approves a
request; the store sees only a signature. If the store leaves any part of the
request outside its signature check, the engine can change that part after the
catalog approved it, and the store will still accept it with the warehouse's
full authority.

## How to use it with this image

This how-to uses Lakekeeper as the catalog and the separated-role production
profile. Every key below is a placeholder; generate your own and never commit
them.

### 1. Give the signer its own S3 identity

The signer identity is the authority every remote-signed request carries, so
**its scope bounds what any remote-signed request can do.** Scope it to the
warehouse bucket only, and give each trust domain its own bucket and its own
signer identity. Do not reuse an administrator identity.

Generate a key pair:

```console
python3 -c 'import secrets; print("lakekeeper" + secrets.token_hex(8)); print(secrets.token_urlsafe(32))'
```

Add an identity to the `s3.json` you supply to the S3 role with `-config`
(see [configuration](CONFIGURATION.md)):

```json
{
  "identities": [
    {
      "name": "lakekeeper-warehouse",
      "credentials": [
        {"accessKey": "<generated access key>", "secretKey": "<generated secret key>"}
      ],
      "actions": ["Read:warehouse", "Write:warehouse", "List:warehouse", "Tagging:warehouse"]
    }
  ]
}
```

Mount the file read-only, as `tests/s3.sh` does. Serve the S3 listener over TLS
with a certificate and key and **without** `-port.https`, as described in
[TLS](TLS.md#client-facing-tls-on-the-s3-listener). A signature captured in
transit can be replayed for up to 15 minutes (see
[limits](#limits-and-risks)), so plaintext S3 is not acceptable for remote
signing.

### 2. Configure the Lakekeeper storage profile

Create the warehouse with remote signing enabled, vended credentials disabled,
and path-style addressing (this image's S3 listener does not configure
virtual-host bucket domains):

```json
{
  "warehouse-name": "lakehouse",
  "storage-profile": {
    "type": "s3",
    "bucket": "warehouse",
    "key-prefix": "lakehouse",
    "region": "local",
    "endpoint": "https://seaweedfs-s3.example.internal:8333",
    "flavor": "s3-compat",
    "path-style-access": true,
    "sts-enabled": false,
    "remote-signing-enabled": true,
    "remote-signing-url-style": "path"
  },
  "storage-credential": {
    "type": "s3",
    "credential-type": "access-key",
    "aws-access-key-id": "<lakekeeper-warehouse access key>",
    "aws-secret-access-key": "<lakekeeper-warehouse secret key>"
  }
}
```

The field names are those of Lakekeeper's
[S3 storage profile](https://github.com/lakekeeper/lakekeeper/blob/main/docs/docs/storage-s3.md).
Lakekeeper must trust the CA that issued the S3 listener's certificate.

### 3. Configure the engine

**PyIceberg.** PyIceberg implements remote signing only in its fsspec file IO
(`S3V4RestSigner` in `pyiceberg/io/fsspec.py`), so select that IO and ask the
catalog for remote signing. The engine holds no S3 keys:

```python
from pyiceberg.catalog.rest import RestCatalog

catalog = RestCatalog(
    "lakehouse",
    **{
        "uri": "https://lakekeeper.example.internal/catalog",
        "warehouse": "lakehouse",
        "header.X-Iceberg-Access-Delegation": "remote-signing",
        "py-io-impl": "pyiceberg.io.fsspec.FsspecFileIO",
        # Authentication to Lakekeeper itself, for example OAuth2:
        "credential": "<client id>:<client secret>",
    },
)
```

Lakekeeper returns the S3 endpoint, region, path-style setting, and the
`s3.signer` settings in each table's configuration. PyIceberg's default
delegation header is `vended-credentials`, which is why it is set explicitly
here. The engine must also trust the S3 listener's CA.

**Trino 484 does not support remote signing.** Its Iceberg REST connector can
use vended credentials or its own static S3 keys. Static keys give the engine
the warehouse's authority directly and bypass the catalog's table permissions
entirely.

**Sail 0.7.3** was not assessed for remote signing.

### 4. Check the deployment

- The signer identity is scoped to the warehouse bucket and to nothing else.
- Only clients that are trusted with **every table in that bucket** can obtain
  signatures (see [limits](#limits-and-risks)).
- The S3 listener presents TLS and refuses plaintext; `tests/s3-tls.sh` shows
  how to check both.
- The master, volume, and filer listeners are not reachable from the client
  network (see [TLS](TLS.md)); otherwise no S3-level control matters.

## Limits and risks

### Version requirement

SeaweedFS 4.53 did not verify the `DeleteObjects` request body against the
signature; this is fixed in SeaweedFS 4.55. Remote signing must not be used
with SeaweedFS 4.53 or earlier. This image locks a fixed release, and
`tests/signature-coverage.sh` asserts on every CI run that a changed
`DeleteObjects` body is rejected, so the fix cannot silently regress.

### Why remote signing is still not a table-isolation control

Every remote-signed request carries the signer identity's authority, not the
client's. The catalog's per-table decision is enforced only to the extent that
the gateway verifies every part of the request the catalog approved. This
repository measures the components listed [below](#what-seaweedfss-signature-check-covers)
on the locked release; it does not prove that no other request shape escapes
the check. Credential vending does not depend on that property, so it is the
isolation control. Keep the signer identity scoped to one bucket and one trust
domain.

### Other properties to know

- **Replay.** SeaweedFS accepts a request whose `x-amz-date` is within 15 minutes
  of its clock and keeps no record of used signatures. AWS S3 behaves the same
  way; TLS is what stops a third party from capturing a signature.
- **`UNSIGNED-PAYLOAD`.** When the signer signs `UNSIGNED-PAYLOAD`, SigV4 leaves
  the body out by design, on every S3 implementation. The suite records that the
  body of such a `PutObject` is not covered; the request stays on the key the
  catalog approved.
- **`CompleteMultipartUpload`.** Its body has not been measured. Its upload ID
  and key are in the signed query and path.
- **Unsigned ordinary headers.** Headers outside `SignedHeaders` that do not
  start with `x-amz-` (for example `Content-Type`, `Range`, `If-Match`) are not
  covered, as SigV4 allows. They cannot change the bucket, key, or operation.
- **Tags.** A client that may write a table can set tags on its files, so do not
  base access or lifecycle rules on object tags (Lakekeeper gives the same
  advice).

### What to use when table isolation matters

Credential vending issues the client its own short-lived credentials, restricted
by a session policy to the table's location. The store then evaluates every
request against the **client's** policy rather than the warehouse's. SeaweedFS
implements STS `AssumeRole` with session policies. In this repository, IAM/STS
credential vending is **unsupported** until its own adversarial qualification
passes; see [SUPPORT.md](SUPPORT.md).

Until then, if table isolation matters, use a separate bucket and a separate
signer identity per trust domain, so the signer's authority is no wider than
what each client may do.

## What SeaweedFS's signature check covers

Measured on the locked release by `tests/signature-coverage.sh`. The canonical
request SeaweedFS rebuilds and HMACs is
`method \n path \n query \n canonical headers \n signed header names \n
payload hash` (`getCanonicalRequest`, built by `verifyV4Signature` in
`weed/s3api/auth_signature_v4.go`).

| Component | What SeaweedFS signs or checks | Changed after signing (asserted) |
| --- | --- | --- |
| Method | `r.Method` | rejected, `403 SignatureDoesNotMatch` |
| Path | the escaped request path, and its once-decoded form | rejected, `403 SignatureDoesNotMatch` |
| Query: value changed, parameter added, parameter removed | every query parameter, sorted (`getCanonicalQueryString`) | rejected, `403 SignatureDoesNotMatch` |
| Signed header: value changed (`x-amz-copy-source`), removed (`Range`), `Host`, `x-amz-date` | the headers named in `SignedHeaders` (`extractSignedHeaders`) | rejected, `403 SignatureDoesNotMatch` |
| Unsigned `x-amz-*` header added (`x-amz-copy-source`) | refused by `verifySignedHeadersCoverage` | rejected, `403 SignatureDoesNotMatch` |
| Declared payload hash (`x-amz-content-sha256`) | the header value, as the last canonical line | rejected, `403 SignatureDoesNotMatch` |
| Body of `PutObject` and `UploadPart` | hashed and compared with the declared value | rejected, `400 XAmzContentSHA256Mismatch`; nothing stored |
| Body of `DeleteObjects` (declared SHA-256 alone, with `Content-MD5`, with `x-amz-checksum-crc32`) | hashed and compared with the declared value (SeaweedFS 4.55 and later; 4.53 did not) | rejected, `400 XAmzContentSHA256Mismatch`; nothing deleted |
| Body under `UNSIGNED-PAYLOAD` | not covered, by SigV4 design | recorded as accepted; stays on the signed key |

## Diagrams

### Intended flow

```mermaid
sequenceDiagram
    autonumber
    participant E as Engine, PyIceberg
    participant L as Lakekeeper
    participant S as SeaweedFS S3 gateway
    E->>L: LoadTable, X-Iceberg-Access-Delegation remote-signing
    L-->>E: table metadata and signer settings, no storage keys
    E->>L: sign: method, URI, headers, and the DeleteObjects body
    L->>L: user may write the table, every key is inside its location
    L-->>E: SigV4 Authorization made with the warehouse identity
    E->>S: the signed request
    S->>S: rebuild canonical request and compare HMAC
    S->>S: compare the body with the signed payload hash
    S->>S: authorize as the warehouse identity
    S-->>E: response
```

### Verification boundary

What the gateway must check before it executes a remote-signed request. Every
check must pass; the request then runs with the signer's authority, not the
client's.

```mermaid
flowchart LR
    request["Signed request<br/>as received"] --> sig{"Method, path, query,<br/>signed headers,<br/>declared payload hash<br/>match the signature?"}
    sig -- no --> r1["403 SignatureDoesNotMatch"]
    sig -- yes --> unsigned{"Any x-amz-* header<br/>outside SignedHeaders?"}
    unsigned -- yes --> r1
    unsigned -- no --> body{"Body matches the<br/>declared payload hash?<br/>PutObject, UploadPart,<br/>DeleteObjects on 4.55+"}
    body -- no --> r2["400 XAmzContentSHA256Mismatch"]
    body -- yes --> exec["Execute with the<br/>signer identity's authority"]
```

### Trust boundaries

```mermaid
flowchart LR
    subgraph client["Client zone: trusted for its own tables only"]
        engine["Engine<br/>holds no S3 keys"]
    end
    subgraph catalog["Catalog zone"]
        lakekeeper["Lakekeeper<br/>decides table access<br/>holds the warehouse S3 secret"]
    end
    subgraph storage["Storage zone"]
        gateway["SeaweedFS S3 gateway, 4.55 or later<br/>verifies SigV4 and body hash<br/>authorizes as the warehouse identity"]
        internal["filer, master, volume<br/>never client reachable"]
    end
    engine -- "1. sign request, HTTPS" --> lakekeeper
    lakekeeper -- "2. signature" --> engine
    engine -- "3. signed S3 request, HTTPS" --> gateway
    lakekeeper -- "own metadata reads and writes" --> gateway
    gateway --> internal
```

The catalog is the only component that knows table boundaries, and the gateway
is the only component that executes requests. Remote signing is safe only if
the gateway executes exactly what the catalog approved.

## Comparison with Lakekeeper's statement

Lakekeeper's [storage documentation](https://github.com/lakekeeper/lakekeeper/blob/main/docs/docs/storage.md)
lists SeaweedFS among stores that do not check every part of a signed request
and recommends vended credentials for them. For SeaweedFS 4.53 that matched the
`DeleteObjects` body, which is fixed in 4.55. Lakekeeper's other example,
copying from another table, was not reproduced through the signature: changing
a signed copy source, or adding an unsigned one, is rejected. This repository
claims only the cases it measures. Vended credentials remain the recommended
isolation control.

## Evidence and what it does not prove

`tests/signature-coverage.sh` runs in native CI on AMD64 and ARM64 against the
separated-role production topology (master, volume, filer, and S3 in separate
restricted containers). It creates its own bucket and two identities per run:
`setup` for ground truth and `signer`, a stand-in for the warehouse identity
with read, write, list, and tagging on that bucket. Each case sends a request
signed by `signer` unchanged, then the same signature with exactly one component
changed, and checks the outcome and the stored objects.

- Each verified component is a regression assertion of the secure outcome with
  its exact status and error code; any other outcome fails the suite.
- The `UNSIGNED-PAYLOAD` case, which SigV4 does not cover by design, is an
  exact-outcome record: it fails on any other outcome, so a behavior change is
  noticed.
- The suite prints a per-component summary table in the CI log.

It does **not** run Lakekeeper or PyIceberg; it plays the signer itself with the
same SigV4 algorithm (checked against AWS's published SigV4 example). It does
not establish behavior of any other SeaweedFS version, of presigned URLs, of
virtual-host addressing, or of a deployment behind a proxy that sets
`X-Forwarded-*` headers. The PyIceberg configuration above follows PyIceberg's
source and is not exercised in CI.

## Related documents

- [Security policy](../SECURITY.md) — deployment-critical behavior.
- [Threat model](THREAT-MODEL.md), entry TM-16.
- [Support contract](SUPPORT.md) — classification of remote signing and STS.
- [TLS](TLS.md) — the S3 listener and the component boundary.
- [Iceberg fixture](ICEBERG.md) — the development round trip with static keys.
