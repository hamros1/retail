"""SRP exchange with a disposable sandbox account."""
import unittest

from challenge import Form, prove
from client import AUTH, connect, field, fields, response, rpc
from local import sandbox


class LocalAccountTest(unittest.TestCase):
    def setUp(self):
        self.app = self.enterContext(sandbox())
        self.peer = self.enterContext(self.app.login())
        connect(self.peer)
        data = (field(1, 0x576F57) + field(2, "Wn64") + field(3, "enUS") +
                field(4, 70961) + field(10, field(3, "sandbox")))
        rpc(self.peer, AUTH, 1, 2, data)
        header, payload = response(self.peer)
        self.assertEqual(header[2], 4)
        self.form = Form(self.app, fields(payload)[3].decode())
        self.path, self.srp = self.form.path, self.form.srp

    def call(self, path, inputs=None, status=200):
        if status == 403:
            with self.assertRaises(PermissionError):
                self.form.call(path, inputs)
            return
        return self.form.call(path, inputs)

    def test_srp_login_and_replay(self):
        challenge = self.call(self.srp, {})
        self.assertEqual(challenge["version"], 2)
        self.assertEqual(challenge["iterations"], 15000)
        self.assertEqual(challenge["hash_function"], "SHA-256")
        inputs, expected = prove(challenge, self.app.passcode)
        result = self.call(self.path, inputs)
        self.assertEqual(int(result["server_evidence_M2"], 16), expected)
        self.assertEqual(result["authentication_state"], "DONE")
        self.call(self.path, inputs, 403)
        rpc(self.peer, AUTH, 2, 3, field(1, result["login_ticket"]))
        header, data = response(self.peer)
        self.assertEqual((header[2], fields(data)[1]), (1, 0))

    def test_cookie_and_identity_required(self):
        self.call(self.srp, {"account_name": "other@example.invalid"}, 403)
        self.form.cookie = "JSESSIONID=invalid"
        self.call(self.srp, {}, 403)

    def test_plaintext_login_not_supported(self):
        self.call(self.path, {"password": "unused"}, 403)

    def test_bad_password_and_invalid_public_value(self):
        params = self.call(self.srp, {})
        bad, _ = prove(params, "wrong-local-code")
        self.call(self.path, bad, 403)
        self.call(self.path)
        self.call(self.srp, {})
        self.call(self.path, {"public_A": "0", "client_evidence_M1": "0"}, 403)
