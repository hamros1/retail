module retail.world.session.fixture;

version (Fixture):

import std.bitmanip : nativeToLittleEndian;
import std.exception : enforce;
import std.socket : Socket;
import std.stdio : writeln;
import retail.bytes : ByteReader;
import retail.protocol.charscreen;
import retail.protocol.framing : Channel;
import retail.world.session.opcodes;
import retail.world.session.selection : selectionRequest;

void runFixture(Socket peer, const(ubyte)[32] key)
{
    Channel channel;
    channel.peer = peer;
    channel.enable(key);
    Player player;
    enum Phase { selection, syncing, active }
    Phase phase;
    enum sequence = 1u;
    while (true)
    {
        auto msg = channel.receive();
        auto r = ByteReader(msg.body);
        switch (msg.opcode)
        {
            case playerLogin:
                enforce(phase == Phase.selection, "duplicate login");
                readLogin(r, player);
                channel.send(verifyWorld, spawn(player));
                channel.send(syncRequest, nativeToLittleEndian(sequence)[]);
                phase = Phase.syncing;
                break;
            case syncResponse:
                enforce(phase == Phase.syncing && r.read!uint == sequence, "unexpected clock response");
                r.skip(4); // client tick
                enforce(r.empty, "trailing bytes");
                phase = Phase.active;
                writeln("Fixture player selected and clock acknowledged");
                break;
            default:
                enforce(msg.opcode != enumCharacters || phase == Phase.selection, "unexpected roster request");
                if (!selectionRequest(channel, msg.opcode, r, player, false))
                    return;
                break;
        }
    }
}
