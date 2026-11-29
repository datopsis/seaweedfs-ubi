"""Mocked transport checks: bounded retries, HTTP policy and integrity refusal."""

import email.message
import hashlib
import io
from pathlib import Path
import subprocess
import sys
import unittest
import urllib.error
from unittest.mock import MagicMock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts" / "lib"))
import download


class DownloadTests(unittest.TestCase):
    def test_transient_errors_have_three_attempts_and_backoff(self):
        for error in (ConnectionError(), TimeoutError(), urllib.error.URLError("reset")):
            with self.subTest(error=error), patch("download.time.sleep") as sleep:
                operation = MagicMock(side_effect=[error, error, "ok"])
                self.assertEqual(download.retry(operation), "ok")
                self.assertEqual(operation.call_count, 3)
                self.assertEqual([call.args[0] for call in sleep.call_args_list], [1, 2])

    def test_http_policy(self):
        for code in (400, 401, 403, 404, 408, 429, 500, 502, 503, 599):
            with self.subTest(code=code), patch("download.time.sleep"):
                error = urllib.error.HTTPError("https://example.test", code, "error", {}, io.BytesIO())
                operation = MagicMock(side_effect=error)
                with self.assertRaises(urllib.error.HTTPError):
                    download.retry(operation)
                self.assertEqual(operation.call_count, 3 if code == 429 or code >= 500 else 1)

    def response(self, body=b'{}', size=None, digest=None):
        response = MagicMock()
        response.read.return_value = body
        response.headers = email.message.Message()
        response.headers["Content-Length"] = str(len(body) if size is None else size)
        response.headers["Docker-Content-Digest"] = digest or "sha256:" + hashlib.sha256(body).hexdigest()
        response.__enter__.return_value = response
        return response

    def test_json_recovery_checks_successful_response_integrity(self):
        with patch("download.urllib.request.urlopen", side_effect=[TimeoutError(), self.response()]) as network, patch("download.time.sleep"):
            self.assertEqual(download.get_json("https://example.test", {})[0], {})
            self.assertEqual(network.call_count, 2)

    def test_integrity_is_checked_after_transport_recovery(self):
        for response in (self.response(size=7), self.response(digest="sha256:" + "0" * 64)):
            with patch("download.urllib.request.urlopen", side_effect=[TimeoutError(), response]) as network, patch("download.time.sleep"):
                with self.assertRaises(download.DownloadError):
                    download.get_json("https://example.test", {})
                self.assertEqual(network.call_count, 2)

    def test_bad_size_or_digest_fails_without_retry(self):
        for response in (self.response(size=7), self.response(digest="sha256:" + "0" * 64)):
            with patch("download.urllib.request.urlopen", return_value=response) as network:
                with self.assertRaises(download.DownloadError):
                    download.get_json("https://example.test", {})
                self.assertEqual(network.call_count, 1)

    def test_container_pull_retry_policy_and_digest_binding(self):
        reference = "example.test/image@sha256:" + "a" * 64
        for detail, attempts in (("HTTP 429", 3), ("status code: 503", 3), ("connection reset", 3), ("i/o timeout", 3), ("status code: 404", 1), ("HTTP 403 timeout", 1), ("digest mismatch", 1), ("size mismatch", 1), ("unknown error", 1)):
            with self.subTest(detail=detail), patch("download.subprocess.run", side_effect=[subprocess.CompletedProcess([], 0, "--retry uint", "")] + [subprocess.CompletedProcess([], 1, "", detail)] * attempts) as network, patch("download.time.sleep"):
                with self.assertRaises((download.DownloadError, urllib.error.URLError)):
                    download.pull_image("podman", reference)
                self.assertEqual(network.call_count, attempts + 1)
                self.assertEqual(network.call_args.args[0], ["podman", "pull", "--quiet", "--retry=0", reference])

    def test_older_podman_without_retry_option(self):
        reference = "example.test/image@sha256:" + "a" * 64
        with patch("download.subprocess.run", side_effect=[
            subprocess.CompletedProcess([], 0, "--quiet", ""),
            subprocess.CompletedProcess([], 1, "", "HTTP 503"),
            subprocess.CompletedProcess([], 0, "", ""),
        ]) as network, patch("download.time.sleep") as sleep:
            download.pull_image("podman", reference)
            self.assertEqual(network.call_count, 3)  # One local help call, two pulls.
            self.assertEqual(network.call_args.args[0], ["podman", "pull", "--quiet", reference])
            sleep.assert_called_once_with(1)

    def test_mutable_reference_never_reaches_network(self):
        with patch("download.subprocess.run") as network:
            with self.assertRaises(download.DownloadError):
                download.pull_image("podman", "example.test/image:latest")
            network.assert_not_called()

    def test_successful_pull_returns_without_backoff(self):
        with patch("download.subprocess.run", return_value=subprocess.CompletedProcess([], 0, "", "")) as network, patch("download.time.sleep") as sleep:
            download.pull_image("docker", "example.test/image@sha256:" + "b" * 64)
            self.assertEqual(network.call_count, 1)
            sleep.assert_not_called()


if __name__ == "__main__":
    unittest.main()
