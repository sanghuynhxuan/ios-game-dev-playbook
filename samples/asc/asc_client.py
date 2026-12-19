#!/usr/bin/env python3
"""Minimal App Store Connect API client: mint a JWT and call endpoints. No third-party packages
(uses the openssl CLI for ES256). Credentials come from environment variables, never from files
in the repo:
  ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH (the .p8 you download from ASC > Users and Access > Keys)

  python3 asc_client.py --selftest            # builds and inspects a token with a throwaway key
  python3 asc_client.py GET /v1/apps          # real call
  python3 asc_client.py GET "/v1/apps/<id>/appStoreVersions?filter[platform]=IOS"
"""
import base64, json, os, subprocess, sys, time, urllib.request

b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b"=").decode()

def der_to_raw(der):
    """openssl gives a DER ECDSA signature; JWT ES256 wants raw r||s (32 bytes each)."""
    assert der[0] == 0x30; i = 2 + (der[1] - 0x80 if der[1] & 0x80 else 0)
    def read(i):
        assert der[i] == 0x02; n = der[i + 1]; v = der[i + 2:i + 2 + n]
        return v[-32:].rjust(32, b"\0"), i + 2 + n
    r, i = read(i); s, _ = read(i); return r + s

def make_token(key_id, issuer, key_path, ttl=900):
    head = b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    now = int(time.time())
    body = b64(json.dumps({"iss": issuer, "iat": now, "exp": now + ttl, "aud": "appstoreconnect-v1"}).encode())
    sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=f"{head}.{body}".encode(),
                         capture_output=True, check=True).stdout
    return f"{head}.{body}.{b64(der_to_raw(sig))}"

def call(method, path, token, payload=None):
    req = urllib.request.Request("https://api.appstoreconnect.apple.com" + path, method=method,
        data=json.dumps(payload).encode() if payload else None,
        headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req) as r: return json.load(r)

if __name__ == "__main__":
    if "--selftest" in sys.argv:
        import tempfile, pathlib
        k = pathlib.Path(tempfile.mkdtemp()) / "k.pem"
        subprocess.run(["openssl", "ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", str(k)], check=True, capture_output=True)
        t = make_token("TESTKEYID", "00000000-0000-0000-0000-000000000000", str(k)); h, b, s = t.split(".")
        assert len(base64.urlsafe_b64decode(s + "==")) == 64, "ES256 signature must be 64 bytes"
        print("token parts OK, header:", base64.urlsafe_b64decode(h + "==").decode()); sys.exit(0)
    tok = make_token(os.environ["ASC_KEY_ID"], os.environ["ASC_ISSUER_ID"], os.environ["ASC_KEY_PATH"])
    print(json.dumps(call(sys.argv[1], sys.argv[2], tok), indent=2)[:6000])
