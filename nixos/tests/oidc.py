# Pocket ID's part of a login, for the NAS's VM test (nas.nix): an OpenID provider that signs in whoever asks, with the groups
# in the query parameter `groups` of the authorization request. Usage: oidc.py <port>
import base64
import hashlib
import json
import sys
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import padding, rsa

ISSUER = "https://auth.greyrock.io"
# The client as nas.py stores it in OpenBao, with the callback that home-ops registers in Pocket ID.
CLIENT = ("rustfs", "s")
CALLBACK = "https://rustfs.greyrock.io/rustfs/admin/v3/oidc/callback/default"
KEY = rsa.generate_private_key(public_exponent=65537, key_size=2048)
CODES = {}


def b64(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def number(n):
    return b64(n.to_bytes((n.bit_length() + 7) // 8, "big"))


def token(claims):
    signed = ".".join(b64(json.dumps(p).encode()) for p in ({"alg": "RS256", "kid": "1", "typ": "JWT"}, claims))
    return signed + "." + b64(KEY.sign(signed.encode(), padding.PKCS1v15(), hashes.SHA256()))


class Handler(BaseHTTPRequestHandler):
    def answer(self, body, status=200, headers=()):
        data = json.dumps(body).encode()
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        if url.path == "/.well-known/openid-configuration":
            self.answer(
                {
                    "issuer": ISSUER,
                    "authorization_endpoint": f"{ISSUER}/authorize",
                    "token_endpoint": f"{ISSUER}/api/oidc/token",
                    "jwks_uri": f"{ISSUER}/.well-known/jwks.json",
                    "userinfo_endpoint": f"{ISSUER}/api/oidc/userinfo",
                    "response_types_supported": ["code"],
                    "subject_types_supported": ["public"],
                    "id_token_signing_alg_values_supported": ["RS256"],
                    "code_challenge_methods_supported": ["S256"],
                    "token_endpoint_auth_methods_supported": ["client_secret_post", "client_secret_basic"],
                    "scopes_supported": ["openid", "profile", "email", "groups"],
                }
            )
        elif url.path == "/.well-known/jwks.json":
            public = KEY.public_key().public_numbers()
            self.answer({"keys": [{"kty": "RSA", "use": "sig", "alg": "RS256", "kid": "1", "n": number(public.n), "e": number(public.e)}]})
        elif url.path == "/authorize":
            query = dict(urllib.parse.parse_qsl(url.query))
            if query.get("client_id") != CLIENT[0] or query.get("redirect_uri") != CALLBACK:
                self.answer({"error": "invalid_request"}, 400)
                return
            code = str(len(CODES))
            CODES[code] = query
            back = urllib.parse.urlencode({"code": code, "state": query["state"]})
            self.answer({}, 302, [("Location", f"{query['redirect_uri']}?{back}")])
        else:
            self.answer({}, 404)

    def do_POST(self):
        form = dict(urllib.parse.parse_qsl(self.rfile.read(int(self.headers["Content-Length"])).decode()))
        client = (form.get("client_id"), form.get("client_secret"))
        scheme, _, basic = self.headers.get("Authorization", "").partition(" ")
        if scheme.lower() == "basic":
            client = tuple(urllib.parse.unquote_plus(v) for v in base64.b64decode(basic).decode().split(":", 1))
        if client != CLIENT:
            self.answer({"error": "invalid_client"}, 401)
            return
        query = CODES.pop(form.get("code", ""), None)
        if query is None:
            self.answer({"error": "invalid_grant"}, 400)
            return
        verifier = b64(hashlib.sha256(form.get("code_verifier", "").encode()).digest())
        if verifier != query.get("code_challenge"):
            self.answer({"error": "invalid_grant", "error_description": "PKCE"}, 400)
            return
        now = int(time.time())
        claims = {
            "iss": ISSUER,
            "aud": query["client_id"],
            "sub": "todd",
            "iat": now,
            "exp": now + 3600,
            "nonce": query.get("nonce"),
            "preferred_username": "todd",
            "email": "todd@example.com",
            "groups": [g for g in query.get("groups", "").split(",") if g],
        }
        self.answer({"access_token": "x", "token_type": "Bearer", "expires_in": 3600, "id_token": token(claims)})


HTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
