"""Local challenge client for the D HTTPS service."""
import hashlib
import os
from http.client import HTTPSConnection
import json
import re

PATH = re.compile(r"/local/([0-9A-F]{32})")


def pad(n):
    return n.to_bytes(256, "big")


def scrambling(left, right):
    return int.from_bytes(hashlib.sha256(pad(left) + pad(right)).digest(), "big")


def evidence(*numbers):
    raw = b"".join(n.to_bytes(n.bit_length() // 8 + 1, "big") for n in numbers)
    return int.from_bytes(hashlib.sha256(raw).digest(), "big")


def prove(params, code):
    n = int(params["modulus"], 16)
    g = int(params["generator"], 16)
    server = int(params["public_B"], 16)
    assert n.bit_length() == 2048 and g == 2 and 0 < server < n
    derived = hashlib.pbkdf2_hmac("sha512", (params["username"] + ":" + code).encode(),
                                  bytes.fromhex(params["salt"]), params["iterations"])
    x = int.from_bytes(derived, "big", signed=True) % (n - 1)
    private = int.from_bytes(os.urandom(32), "big")
    a = pow(g, private, n)
    base = server - scrambling(n, g) * pow(g, x, n)
    shared = pow(base, private + scrambling(a, server) * x, n)
    proof = evidence(a, server, shared)
    return {"public_A": f"{a:X}", "client_evidence_M1": f"{proof:X}"}, evidence(a, proof, shared)


class Form:
    """The endpoint is fixed to the test process and pinned by the harness."""
    def __init__(self, app, url):
        self.app = app
        prefix = f"https://realm.test:{app.challenge_port}"
        self.path = url.removeprefix(prefix)
        if not url.startswith(prefix) or not PATH.fullmatch(self.path):
            raise ValueError("Unexpected sandbox challenge URL")
        self.srp = self.path + "/srp/"
        self.cookie = ""
        form = self.call(self.path)
        if form["type"] != "LOGIN_FORM" or form["srp_url"] != prefix + self.srp:
            raise ValueError("Unexpected local form")

    def call(self, path, inputs=None):
        # Resolve the validated sandbox name directly to its pinned loopback endpoint.
        c = HTTPSConnection("127.0.0.1", self.app.challenge_port, context=self.app.tls, timeout=3)
        try:
            if inputs is None:
                c.request("GET", path)
            else:
                values = {"account_name": "localtest@example.invalid", **inputs}
                body = {"inputs": [{"input_id": k, "value": v} for k, v in values.items()]}
                c.request("POST", path, json.dumps(body), {"Cookie": self.cookie, "Content-Type": "application/json"})
            result = c.getresponse()
            if result.status == 403:
                raise PermissionError("Test authentication denied")
            if result.status != 200:
                raise ValueError("Unexpected form status")
            if inputs is None:
                self.cookie = result.getheader("Set-Cookie").split(";")[0]
            return json.load(result)
        finally:
            c.close()


def approve(app, url, code):
    form = Form(app, url)
    challenge = form.call(form.srp, {})
    if (challenge["version"], challenge["iterations"], challenge["hash_function"]) != (2, 15000, "SHA-256"):
        raise ValueError("Unexpected test SRP parameters")
    inputs, expected = prove(challenge, code)
    result = form.call(form.path, inputs)
    if result["authentication_state"] != "DONE" or int(result["server_evidence_M2"], 16) != expected:
        raise PermissionError("Server proof did not match")
    return result["login_ticket"].encode()
