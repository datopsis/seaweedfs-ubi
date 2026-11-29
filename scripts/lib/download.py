#!/usr/bin/env python3
"""Bounded network retries; OCI runtimes verify layer size and SHA-256 on pull."""

from __future__ import annotations

import email.message
import hashlib
import http.client
import json
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path


class DownloadError(Exception):
    pass


def retry(operation):
    """Three total attempts, with 1s/2s backoff, only for transient transport errors."""
    for attempt in range(3):
        try:
            return operation()
        except urllib.error.HTTPError as error:
            if error.code != 429 and not 500 <= error.code <= 599:
                raise
            if attempt == 2:
                raise
        except (urllib.error.URLError, ConnectionError, TimeoutError, http.client.IncompleteRead):
            if attempt == 2:
                raise
        time.sleep(2**attempt)
    raise AssertionError("unreachable")


def get_json(
    url: str, headers: dict[str, str]
) -> tuple[dict, email.message.Message]:
    def attempt():
        request = urllib.request.Request(url, headers=headers)  # noqa: S310
        with urllib.request.urlopen(request, timeout=60) as response:  # noqa: S310
            body = response.read()
            size = response.headers.get("Content-Length")
            if size is not None and len(body) != int(size):
                raise DownloadError("response size does not match Content-Length")
            digest = response.headers.get("Docker-Content-Digest")
            if digest and digest != "sha256:" + hashlib.sha256(body).hexdigest():
                raise DownloadError("registry response SHA-256 does not match its digest")
            return json.loads(body.decode("utf-8")), response.headers

    return retry(attempt)


def pull_image(runtime: str, reference: str) -> None:
    """Pull immutable OCI content, keeping the runtime's size/digest checks enabled.

    A failed pull cannot admit a binary. Callers must still verify the extracted
    binary's locked size/SHA-256 before admission. Integrity failures are terminal.
    """
    if not re.search(r"@sha256:[0-9a-f]{64}$", reference):
        raise DownloadError("image download requires a SHA-256 digest reference")

    argv = [runtime, "pull", "--quiet"]
    if Path(runtime).name == "podman":
        help_result = subprocess.run(
            [runtime, "pull", "--help"], capture_output=True, text=True, check=True
        )
        # Older Podman has no --retry option. Disable nested retries wherever
        # the runtime exposes it; the outer bound remains three pull calls.
        if "--retry " in help_result.stdout:
            argv.append("--retry=0")

    def attempt():
        result = subprocess.run(argv + [reference], capture_output=True, text=True, check=False)
        if result.returncode == 0:
            return
        detail = result.stderr.strip()
        codes = re.findall(r"(?:status(?: code)?|HTTP(?:/\d(?:\.\d)?)?)[\s:=]+([45]\d\d)\b", detail, re.I)
        terminal = any(400 <= int(code) < 500 and code != "429" for code in codes)
        integrity = re.search(r"digest mismatch|size mismatch|digest did not match|invalid checksum", detail, re.I)
        transient = any(code == "429" or int(code) >= 500 for code in codes) or re.search(
            r"connection (?:reset|refused|closed|aborted)|timed? out|timeout|temporary failure|unexpected EOF|TLS handshake timeout|no such host|network is unreachable",
            detail, re.I,
        )
        if transient and not terminal and not integrity:
            raise urllib.error.URLError(detail)
        raise DownloadError(detail or f"{runtime} pull failed: {result.returncode}")

    retry(attempt)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: download.py CONTAINER_RUNTIME IMAGE@sha256:DIGEST")
    try:
        pull_image(sys.argv[1], sys.argv[2])
    except (DownloadError, OSError, urllib.error.URLError) as error:
        sys.exit(f"REFUSED: {error}")
