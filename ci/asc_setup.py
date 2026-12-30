#!/usr/bin/env python3
"""CI helper: make sure the app's bundle ID is registered with Apple, with
Sign in with Apple turned on, and print the Team ID.

  python3 ci/asc_setup.py <bundle_id> "<App Name>"

Env: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (App Store Connect API key .p8).
Prints the Team ID on stdout (everything else goes to stderr). Uses only the
standard library and the openssl CLI.
"""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

API = "https://api.appstoreconnect.apple.com"


def b64url(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw(sig: bytes, size: int = 32) -> bytes:
    i = 2 if sig[1] < 0x80 else 2 + (sig[1] & 0x7F)
    out = b""
    for _ in range(2):
        n = sig[i + 1]
        out += sig[i + 2 : i + 2 + n].lstrip(b"\x00").rjust(size, b"\x00")
        i += 2 + n
    return out


def token() -> str:
    now = int(time.time())
    header = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    payload = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    signing_input = f"{b64url(json.dumps(header).encode())}.{b64url(json.dumps(payload).encode())}"
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", os.environ["ASC_KEY_PATH"]],
                         input=signing_input.encode(), capture_output=True, check=True).stdout
    return f"{signing_input}.{b64url(der_to_raw(der))}"


def call(method, path, params=None, body=None):
    url = API + path + ("?" + urllib.parse.urlencode(params) if params else "")
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("Authorization", f"Bearer {token()}")
    if body:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        sys.exit(f"App Store Connect {method} {path}: HTTP {e.code} {e.read().decode(errors='replace')[:400]}")


def main():
    bundle_id, name = sys.argv[1], sys.argv[2]
    found = [x for x in call("GET", "/v1/bundleIds", {"filter[identifier]": bundle_id}).get("data", [])
             if x["attributes"]["identifier"] == bundle_id]
    if found:
        item = found[0]
        print(f"Bundle ID {bundle_id} already registered", file=sys.stderr)
    else:
        item = call("POST", "/v1/bundleIds", body={"data": {"type": "bundleIds", "attributes": {
            "identifier": bundle_id, "name": name, "platform": "IOS"}}})["data"]
        print(f"Registered bundle ID {bundle_id}", file=sys.stderr)
    apps = call("GET", "/v1/apps", {"filter[bundleId]": bundle_id}).get("data", [])
    if not apps:
        print(f"::warning::No App Store Connect app record for {bundle_id} yet; the upload will fail until it exists.",
              file=sys.stderr)
    enabled = {x["attributes"]["capabilityType"]
               for x in call("GET", f"/v1/bundleIds/{item['id']}/bundleIdCapabilities").get("data", [])}
    if "APPLE_ID_AUTH" not in enabled:
        call("POST", "/v1/bundleIdCapabilities", body={"data": {
            "type": "bundleIdCapabilities",
            "attributes": {"capabilityType": "APPLE_ID_AUTH", "settings": [
                {"key": "APPLE_ID_AUTH_APP_CONSENT", "options": [{"key": "PRIMARY_APP_CONSENT"}]}]},
            "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": item["id"]}}}}})
        print("Turned on Sign in with Apple", file=sys.stderr)
    print(item["attributes"]["seedId"])


if __name__ == "__main__":
    main()
