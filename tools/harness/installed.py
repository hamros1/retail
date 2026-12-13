"""Use the installed build's protobuf descriptors in memory for a local login test."""
import json
import mmap
import os
from pathlib import Path
import struct
import sys

from google.protobuf import descriptor_pb2, descriptor_pool, message_factory

from challenge import approve
from client import ADDRESS, Join, client_info, inflate
from wire import CLIENT, SERVER, receive

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from check_client import check_client

BASE = "bgs/low/pb/client/"
V2 = "api/client/v2/"
SERVICES = ("connection_service", V2 + "authentication_service",
            V2 + "authentication_listener", V2 + "account_service", V2 + "game_utilities_service")


def descriptor(data, name):
    """Read one length-delimited FileDescriptorProto sequence from this build."""
    encoded = name.encode("ascii")
    prefix = bytes([10, len(encoded)]) + encoded + b"\x12"
    start = data.find(prefix)
    if start < 0:
        raise ValueError(f"Missing RPC definition for {name}")
    end = start
    limit = min(len(data), start + 1024 * 1024)
    while end < limit and data[end]:
        # FileDescriptorProto uses strings, nested messages and dependency indexes.
        tag = data[end]
        if tag not in (10, 18, 26, 34, 42, 50, 58, 66, 74, 80, 88, 98):
            raise ValueError(f"Unexpected descriptor field in {name}")
        end += 1
        size = 0
        for shift in range(0, 32, 7):
            if end >= limit:
                raise ValueError(f"Truncated descriptor for {name}")
            byte = data[end]
            end += 1
            size |= (byte & 127) << shift
            if byte < 128:
                break
        else:
            raise ValueError(f"Invalid length in {name}")
        if tag & 7 == 2:
            end += size
    if end >= limit:
        raise ValueError(f"Unterminated descriptor for {name}")
    return descriptor_pb2.FileDescriptorProto.FromString(data[start:end])


def service_hash(name):
    value = 2166136261
    for byte in name.encode("ascii"):
        value = ((value ^ byte) * 16777619) & 0xFFFFFFFF
    return value


class Schema:
    def __init__(self, path):
        exe = check_client(path) / "_retail_" / "Wow.exe"
        self.pool = descriptor_pool.DescriptorPool()
        self.pool.AddSerializedFile(descriptor_pb2.DESCRIPTOR.serialized_pb)
        self.methods = {}
        loaded = {"google/protobuf/descriptor.proto"}

        def load(name):
            if name in loaded:
                return
            if not name.startswith(BASE) or len(loaded) >= 64:
                raise ValueError("Unexpected RPC dependency")
            loaded.add(name)
            item = descriptor(data, name)
            for dependency in item.dependency:
                load(dependency)
            self.pool.AddSerializedFile(item.SerializeToString())

        with exe.open("rb") as stream, mmap.mmap(stream.fileno(), 0, access=mmap.ACCESS_READ) as data:
            for marker in (CLIENT.rstrip(b"\n"), SERVER.rstrip(b"\n"), b"Command_RealmListTicketRequest_v1",
                           b"Command_RealmListRequest_v1", b"Command_RealmJoinRequest_v1"):
                if data.find(marker) < 0:
                    raise ValueError(f"Missing protocol marker {marker!r}")
            for service in SERVICES:
                name = BASE + service + ".proto"
                load(name)
                for desc in self.pool.FindFileByName(name).services_by_name.values():
                    ident = service_hash(self.options(desc, "Service").descriptor_name)
                    for method in desc.methods:
                        self.methods[method.name] = (ident, self.options(method, "Method").id, method)
        self.header = self.message(self.pool.FindMessageTypeByName("bgs.protocol.Header"))

    def message(self, desc):
        if hasattr(message_factory, "GetMessageClass"):
            return message_factory.GetMessageClass(desc)
        return message_factory.MessageFactory(self.pool).GetPrototype(desc)

    def options(self, desc, kind):
        cls = self.message(self.pool.FindMessageTypeByName("google.protobuf." + kind + "Options"))
        key = self.pool.FindExtensionByName("bgs.protocol." + kind.lower() + "_options")
        return cls.FromString(desc.GetOptions().SerializeToString()).Extensions[key]


def decode(cls, data):
    msg = cls.FromString(data)
    if not msg.IsInitialized():
        raise ValueError(f"Missing fields in {cls.DESCRIPTOR.full_name}")
    serialized = msg.SerializeToString()
    msg.DiscardUnknownFields()
    if msg.SerializeToString() != serialized:
        raise ValueError(f"Unrecognized fields in {cls.DESCRIPTOR.full_name}")
    return msg


class Account:
    def __init__(self, schema, sock):
        self.schema = schema
        self.sock = sock
        self.serial = 0

    def read(self, descriptor):
        n, = struct.unpack(">H", receive(self.sock, 2))
        assert 0 < n <= 1024
        header = decode(self.schema.header, receive(self.sock, n))
        assert header.status == 0 and header.size <= 16384
        return header, decode(self.schema.message(descriptor), receive(self.sock, header.size))

    def call(self, name, **kwargs):
        ident, number, method = self.schema.methods[name]
        data = self.schema.message(method.input_type)(**kwargs).SerializeToString()
        self.serial += 1
        header = self.schema.header(service_id=0, service_hash=ident, method_id=number,
                                    token=self.serial, size=len(data)).SerializeToString()
        self.sock.sendall(struct.pack(">H", len(header)) + header + data)
        reply, payload = self.read(method.output_type)
        assert reply.service_id == 254 and reply.token == self.serial
        return payload

    def task(self, name, value="", **params):
        attrs = [dict(name="Command_" + name + "_v1", value=dict(string_value=value))]
        attrs.extend(dict(name=k, value=v) for k, v in params.items())
        response = self.call("ProcessTask", attribute=attrs)
        return {attr.name: attr.value.blob_value for attr in response.result}

    def discover(self, app):
        connection = self.call("Connect", use_bindless_rpc=True)
        assert connection.use_bindless_rpc and connection.ciid and connection.server_id.epoch
        self.call("Logon", title_id=0x576F57, platform="Wn64", locale="enUS", application_version=70961,
                  logon_options=dict(device_id="sandbox"))
        service, method, event = self.schema.methods["OnExternalChallenge"]
        header, challenge = self.read(event.input_type)
        assert (header.service_hash, header.method_id) == (service, method)
        assert challenge.payload_type == "web_auth_url"
        ticket = approve(app, challenge.payload.decode(), app.passcode)
        self.call("VerifyAuthToken", auth_token=ticket)
        service, method, event = self.schema.methods["OnLogonComplete"]
        header, complete = self.read(event.input_type)
        assert (header.service_hash, header.method_id) == (service, method)
        assert complete.error_code == 0 and len(complete.record.session_key) == 64
        game, = complete.record.game_account
        assert (game.id, game.title_id, game.region) == (1, 0x576F57, 1)
        account = self.call("GetAccountInfo").info
        assert account.account_id == 1 and account.home_region == 1
        assert not self.call("GetRestriction").restrictions
        info = self.call("GetGameAccountInfo", game_account=game).info
        assert info.name == "WoW1" and info.account_id == game.id
        assert not self.call("GetGameAccountRestriction", game_account=game).restrictions
        secret = os.urandom(32)
        info = client_info(secret)
        identity = {"gameAccountID": game.id, "gameAccountRegion": game.region}
        ticket = self.task("RealmListTicketRequest",
                           Param_Identity=dict(blob_value=b"JSONRealmListTicketIdentity:" + json.dumps(identity).encode()),
                           Param_ClientInfo=dict(blob_value=b"JSONRealmListTicketClientInformation:" + json.dumps(info).encode()))
        proxies = self.task("FetchBleepProxiesRequest", Param_RealmListTicket=dict(blob_value=ticket["Param_RealmListTicket"]))
        assert inflate(proxies["Param_BleepProxyList"], "JSONBleepProxyList") == {"proxies": []}
        regions = self.call("GetAllValuesForAttribute", attribute_key="Command_RealmListRequest_v1_test")
        region, = regions.attribute_value
        assert region.string_value == "1-1-0"
        realms = self.task("RealmListRequest", region.string_value,
                           Param_RealmListTicket=dict(blob_value=ticket["Param_RealmListTicket"]))
        entry, = inflate(realms["Param_RealmList"], "JSONRealmListUpdates")["updates"]
        counts, = inflate(realms["Param_CharacterCountList"], "JSONRealmCharacterCountList")["counts"]
        assert entry["update"]["name"] == "Sandbox" and entry["update"]["version"]["versionBuild"] == 70961
        assert counts["wowRealmAddress"] == entry["wowRealmAddress"] == ADDRESS
        joined = self.task("RealmJoinRequest", Param_RealmAddress=dict(uint_value=ADDRESS))
        return joined, Join(joined["Param_RealmJoinTicket"], secret + joined["Param_JoinSecret"], counts["count"])


def discover(app, schema):
    with app.login() as sock:
        joined, login = Account(schema, sock).discover(app)
        endpoints = inflate(joined["Param_ServerAddresses"], "JSONRealmListServerIPAddresses")
        assert endpoints["families"][0]["addresses"] == [{"ip": "127.0.0.1", "port": app.world_port}]
        return login
