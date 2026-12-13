"""Integration across separate account and world processes."""
from dataclasses import replace
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import os
import socket
import ssl
import unittest

from cryptography.hazmat.primitives.asymmetric import ed25519

from challenge import approve
from client import (AUTH, UTIL, client_info, connect, discover, field, fields, logon, request,
                    response, rpc, select, task, verify_mode)
from local import load_build_profile, sandbox
from wire import pack, unpack


class RealmSessionTest(unittest.TestCase):
    def setUp(self):
        self.app = self.enterContext(sandbox())

    def rejected(self, join, result=0x8000012E, **kwargs):
        with self.app.world() as peer:
            request(peer, self.app, join, **kwargs)
            if result is not None:
                self.assertEqual(unpack(peer), (0x450001, result.to_bytes(4, "little") + b"\0"))
            self.assertEqual(peer.recv(1), b"")

    def test_authenticated_roster_and_reconnect(self):
        first = select(self.app)
        self.assertEqual(first.count, 1)
        self.rejected(first)
        self.assertNotEqual(first.ticket, select(self.app).ticket)

    def test_empty_roster(self):
        with sandbox(empty=True) as app:
            self.assertEqual(select(app).count, 0)

    def start_challenge(self, peer):
        connect(peer)
        msg = (field(1, 0x576F57) + field(2, "Wn64") + field(3, "enUS") +
               field(4, 70961) + field(10, field(3, "sandbox")))
        rpc(peer, AUTH, 1, 2, msg)
        header, payload = response(peer)
        self.assertEqual((header[11], header[2]), (0x9DA8116B, 4))
        self.assertEqual(fields(payload)[2], b"web_auth_url")
        return fields(payload)[3].decode()

    def test_new_login_and_session_bound_ticket(self):
        with self.app.login() as peer:
            url = self.start_challenge(peer)
            with self.assertRaises(PermissionError):
                approve(self.app, url, "wrong-local-code")
            ticket = approve(self.app, url, self.app.passcode)
            rpc(peer, AUTH, 2, 3, field(1, ticket))
            header, data = response(peer)
            self.assertEqual((header[11], header[2], fields(data)[1]), (0x9DA8116B, 1, 0))
        with self.app.login() as peer:
            self.assertNotEqual(url, self.start_challenge(peer))
            with self.assertRaises(PermissionError):
                rpc(peer, AUTH, 2, 3, field(1, ticket))

    def test_challenge_cannot_redirect_or_skip_verification(self):
        with self.app.login() as peer:
            url = self.start_challenge(peer)
            with self.assertRaises(ValueError):
                approve(self.app, url.replace("realm.test", "another.invalid"), self.app.passcode)
            with self.assertRaises(PermissionError):
                rpc(peer, UTIL, 2, 3, field(1, "Command_RealmListRequest_v1"))

    def test_reject_wrong_platform(self):
        with self.app.login() as peer:
            connect(peer)
            msg = (field(1, 0x576F57) + field(2, "Win") + field(4, 70961) +
                   field(10, field(1, self.app.token)))
            with self.assertRaises(PermissionError):
                rpc(peer, AUTH, 1, 2, msg)

    def test_tls12_and_tls13(self):
        for version in (ssl.TLSVersion.TLSv1_3, ssl.TLSVersion.TLSv1_2):
            self.app.tls.minimum_version = version
            self.app.tls.maximum_version = version
            with self.subTest(version=version):
                self.assertEqual(select(self.app).count, 1)

    def test_tls_rejects_another_sandbox_certificate(self):
        with sandbox() as other, socket.create_connection(("127.0.0.1", other.login_port), timeout=3) as raw:
            with self.assertRaises(ssl.SSLCertVerificationError):
                self.app.tls.wrap_socket(raw, server_hostname="127.0.0.1")

    def test_wrong_token_and_build(self):
        for token, build in ((os.urandom(32), 70961), (self.app.token, 71423)):
            with self.app.login() as peer:
                connect(peer)
                with self.assertRaises(PermissionError):
                    logon(peer, token, build)
                self.assertEqual(peer.recv(1), b"")

    def test_realm_discovery_requires_login(self):
        with self.app.login() as peer:
            connect(peer)
            with self.assertRaises(PermissionError):
                rpc(peer, UTIL, 2, 2, field(1, "Command_RealmListRequest_v1"))

    def test_account_scope(self):
        account = 0x22DC2464
        with self.app.login() as peer:
            connect(peer)
            with self.assertRaises(PermissionError):
                rpc(peer, account, 101, 2, b"")
        with self.app.login() as peer:
            connect(peer)
            logon(peer, self.app.token)
            info = fields(fields(rpc(peer, account, 101, 3, b""))[1])
            self.assertEqual((info[1], info[2], info[5]), (1, 1, b"Sandbox#0001"))
            self.assertEqual(rpc(peer, account, 104, 4, b""), b"")
            game = field(1, field(1, 1) + field(2, 0x576F57) + field(3, 1))
            self.assertEqual(fields(fields(rpc(peer, account, 201, 5, game))[1])[2], b"WoW1")
            self.assertEqual(rpc(peer, account, 203, 6, game), b"")
            with self.assertRaises(PermissionError):
                rpc(peer, account, 201, 7, field(1, field(1, 2)))

    def test_realm_picker_survives_repeated_refreshes(self):
        with self.app.login() as peer:
            connect(peer)
            logon(peer, self.app.token)
            info = b"JSONRealmListTicketClientInformation:" + json.dumps(client_info(os.urandom(32))).encode()
            ticket = task(peer, 3, "RealmListTicketRequest", Param_ClientInfo=info,
                          Param_Identity=b'JSONRealmListTicketIdentity:{"gameAccountID":1,"gameAccountRegion":1}')
            for serial in range(4, 174):
                reply = task(peer, serial, "RealmListRequest", "1-1-0", **ticket)
                self.assertIn("Param_RealmList", reply)
            join = task(peer, 174, "RealmJoinRequest", Param_RealmAddress=0x01010001)
            self.assertEqual(len(join["Param_RealmJoinTicket"]), 32)

    def test_join_requires_discovery(self):
        with self.app.login() as peer:
            connect(peer)
            logon(peer, self.app.token)
            with self.assertRaises(PermissionError):
                task(peer, 3, "RealmJoinRequest", Param_RealmAddress=0x01010001)

    def test_bad_client_info_or_list_ticket(self):
        identity = b'JSONRealmListTicketIdentity:{"gameAccountID":1,"gameAccountRegion":1}'

        def blob(secret, **changes):
            data = client_info(secret)
            data["info"].update(changes)
            return b"JSONRealmListTicketClientInformation:" + json.dumps(data).encode()

        valid = blob(bytes(32))
        for payload in (b"invalid", blob(b"x"), blob(bytes(32), clientArch=0x413634),
                        blob(bytes(32), platformType=0x4D6163), blob(bytes(32), type=0x576F5743), valid):
            with self.subTest(payload=payload), self.app.login() as peer:
                connect(peer)
                logon(peer, self.app.token)
                params = dict(Param_Identity=identity, Param_ClientInfo=payload)
                if payload == valid:
                    task(peer, 3, "RealmListTicketRequest", **params)
                    with self.assertRaises(PermissionError):
                        task(peer, 4, "RealmListRequest", "1-1-0", Param_RealmListTicket=os.urandom(32))
                else:
                    with self.assertRaises(PermissionError):
                        task(peer, 3, "RealmListTicketRequest", **params)
        self.assertEqual(select(self.app).count, 1)

    def test_wrong_realm_ticket_and_proof(self):
        join = discover(self.app)
        self.rejected(join, result=None, realm=2)
        self.rejected(replace(join, ticket=os.urandom(32)))
        self.rejected(join, result=3, bad_proof=True)
        with self.app.world() as peer:
            key = request(peer, self.app, join)
            verify_mode(peer, key, self.app.verify_key)

    def test_build_key_and_signing_identity_are_separate(self):
        with TemporaryDirectory() as directory:
            profile = Path(directory) / "build.json"
            key = os.urandom(16)
            profile.write_text(json.dumps(dict(version="12.1.5.70961", platform="Win",
                                               arch="x64", type="WoW", key=key.hex())))
            with sandbox(build_profile=profile) as app:
                self.assertEqual(app.build_key, key)
                join = discover(app)
                app.build_key = bytes([key[0] ^ 1]) + key[1:]
                with app.world() as peer:
                    request(peer, app, join)
                    self.assertEqual(unpack(peer), (0x450001, b"\x03" + bytes(4)))
                    self.assertEqual(peer.recv(1), b"")
                app.build_key = key
                with app.world() as peer:
                    packet_key = request(peer, app, join)
                    with self.assertRaisesRegex(ValueError, "signature"):
                        verify_mode(peer, packet_key, self.app.verify_key)
                self.assertEqual(select(app).count, 1)

    def test_new_ticket_supersedes_previous_join(self):
        first = discover(self.app)
        current = discover(self.app)
        self.rejected(first)
        with self.app.world() as peer:
            key = request(peer, self.app, current)
            verify_mode(peer, key, self.app.verify_key)

    def test_cannot_skip_ack_or_reuse_ticket(self):
        join = discover(self.app)
        with self.app.world() as peer:
            key = request(peer, self.app, join)
            verify_mode(peer, key, self.app.verify_key)
            peer.sendall(pack(0x430014, b""))
            self.assertEqual(peer.recv(1), b"")
        self.rejected(join)

    def test_disconnect_instead_of_encryption_ack(self):
        join = discover(self.app)
        with self.app.world() as peer:
            key = request(peer, self.app, join)
            verify_mode(peer, key, self.app.verify_key)
            # 70961 sent CMSG_LOG_DISCONNECT here. Use a synthetic reason.
            peer.sendall(pack(0x440007, bytes(4)))
            self.assertEqual(peer.recv(1), b"")
        self.rejected(join)
        self.assertEqual(select(self.app).count, 1)

    def test_encryption_required_after_ack(self):
        for mode in ("plaintext", "reset_counter"):
            join = discover(self.app)
            with self.app.world() as peer:
                key = request(peer, self.app, join)
                verify_mode(peer, key, self.app.verify_key)
                peer.sendall(pack(0x440005, b"") + pack(0x430014, b"", key if mode == "reset_counter" else None))
                # Initialization can already be in the socket buffer.
                for index in range(2, 10):
                    unpack(peer, key, index)
                self.assertEqual(peer.recv(1), b"")

    def test_signature_is_bound_to_session(self):
        join = discover(self.app)
        with self.app.world() as peer:
            request(peer, self.app, join)
            with self.assertRaisesRegex(ValueError, "signature"):
                verify_mode(peer, os.urandom(32), self.app.verify_key)


class BuildProfileTest(unittest.TestCase):
    def test_fixed_world_signer_across_restarts(self):
        signer = ed25519.Ed25519PrivateKey.generate()
        profile_data = dict(version="12.1.5.70961", platform="Win", arch="x64", type="WoW",
                            key=os.urandom(16).hex(), signing_seed=signer.private_bytes_raw().hex())
        with TemporaryDirectory() as directory:
            profile = Path(directory) / "build.json"
            profile.write_text(json.dumps(profile_data))
            for empty in (True, False):
                with sandbox(build_profile=profile, empty=empty) as app:
                    self.assertEqual(app.verify_key, signer.public_key().public_bytes_raw())
                    self.assertEqual(select(app).count, 0 if empty else 1)
            del profile_data["signing_seed"]
            profile.write_text(json.dumps(profile_data))
            self.assertIsNone(load_build_profile(profile)[1])

    def test_reject_invalid_profile(self):
        record = dict(version="12.1.5.70961", platform="Win", arch="x64", type="WoW", key="ab" * 16)
        with TemporaryDirectory() as directory:
            profile = Path(directory) / "build.json"
            for changes in (dict(version="12.1.7.71423"), dict(arch="A64"), dict(type="WoWC"),
                            dict(platform="Mac"), dict(key="zz" * 16), dict(key="00"), dict(key=None),
                            dict(signing_seed=None), dict(signing_seed="00" * 16),
                            dict(signing_seed="zz" * 32), dict(signing_seed=1)):
                profile.write_text(json.dumps(record | changes))
                with self.subTest(changes=changes), self.assertRaises(ValueError):
                    load_build_profile(profile)
            for raw in (b"[]", b"{", b"x" * 1025):
                profile.write_bytes(raw)
                with self.assertRaises(ValueError):
                    load_build_profile(profile)
