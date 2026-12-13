module retail.protocol.framing;

import std.bitmanip : nativeToLittleEndian;
import std.exception : enforce;
import std.socket : Socket, wouldHaveBlocked;
import retail.bytes : ByteReader;
import retail.net.socketio : readExact, sendAll, interrupted;

enum serverHello = "WORLD OF WARCRAFT CONNECTION - SERVER TO CLIENT - V2\n";
enum clientHello = "WORLD OF WARCRAFT CONNECTION - CLIENT TO SERVER - V2\n";
public import retail.protocol.limits : maxFrame;

struct Message
{
    uint opcode;
    ubyte[] body;
}

struct Channel
{
    Socket peer;
    private ulong received, sent;
    private ubyte[32] key;
    private bool encrypted, polling;
    private ubyte[16] prefix;
    private ubyte[] payload, output;
    private size_t filled, written;
    private enum queueLimit = 4 * maxFrame;

    /// After login both sockets share the simulation loop. Keep partial
    /// frames private to their own channel and bound unsent data.
    void startPolling()
    {
        peer.blocking = false;
        polling = true;
    }

    bool wantsWrite() const { return output.length != written; }

    void flush()
    {
        if (!wantsWrite) return;
        auto n = peer.send(output[written .. $]);
        if (n < 0 && (interrupted() || wouldHaveBlocked())) return;
        enforce(n > 0, "world send failed");
        written += n;
        if (written == output.length)
        {
            written = 0;
            output.length = 0;
            output.assumeSafeAppend();
        }
    }

    private bool fill(ubyte[] dest)
    {
        auto n = peer.receive(dest[filled .. $]);
        if (n < 0 && (interrupted() || wouldHaveBlocked())) return false;
        enforce(n > 0, "world peer closed");
        filled += n;
        if (filled < dest.length) return false;
        filled = 0;
        return true;
    }

    /// Consume at most one frame per readiness notification to keep both
    /// channels and the world clock making progress under continuous input.
    bool pollMessage(out Message msg)
    {
        assert(polling);
        if (!payload.length)
        {
            if (!fill(prefix[])) return false;
            payload = new ubyte[frameSize(prefix[])];
        }
        if (!fill(payload)) return false;
        msg = decode(prefix[], payload);
        payload = null;
        return true;
    }

    /// Plaintext challenge and negotiation packets also advance the counters.
    void enable(const(ubyte)[32] sessionKey)
    {
        enforce(!encrypted, "channel already encrypted");
        key[] = sessionKey[];
        encrypted = true;
    }

    Message receive()
    {
        assert(!polling);
        auto header = readExact(peer, 16);
        return decode(header, readExact(peer, frameSize(header)));
    }

    private static uint frameSize(const(ubyte)[] header)
    {
        auto n = ByteReader(header).read!uint;
        enforce(n >= 4 && n <= maxFrame, "invalid packet length");
        return n;
    }

    private Message decode(ubyte[] header, ubyte[] data)
    {
        if (encrypted)
            crypt(false, data, header[4 .. 16], received, "CLNT");
        else
            enforce(header[4 .. 16] == (ubyte[12]).init[], "unexpected tag before encryption");
        ++received;
        return Message(ByteReader(data).read!uint, data[4 .. $]);
    }

    void send(uint opcode, const(ubyte)[] body)
    {
        enforce(body.length <= maxFrame - 4, "packet too large");
        auto data = nativeToLittleEndian(opcode)[] ~ body;
        ubyte[16] header;
        header[0 .. 4] = nativeToLittleEndian(cast(uint)data.length)[];
        if (encrypted)
            crypt(true, data, header[4 .. 16], sent, "SRVR");
        ++sent;
        if (polling)
        {
            enforce(output.length - written + header.length + data.length <= queueLimit,
                "slow world reader");
            if (written)
            {
                import core.stdc.string : memmove;
                memmove(output.ptr, output.ptr + written, output.length - written);
                output.length -= written;
                output.assumeSafeAppend();
                written = 0;
            }
            output ~= header[];
            output ~= data;
            return;
        }
        sendAll(peer, header[]);
        sendAll(peer, data);
    }

    private void crypt(bool encode, ubyte[] data, ubyte[] tag, ulong counter, string direction)
    {
        enforce(counter != ulong.max, "sequence exhausted");
        ubyte[12] nonce;
        nonce[0 .. 8] = nativeToLittleEndian(counter)[];
        nonce[8 .. 12] = cast(const(ubyte)[])direction;
        auto ctx = EVP_CIPHER_CTX_new();
        enforce(ctx !is null, "no cipher context");
        scope(exit) EVP_CIPHER_CTX_free(ctx);
        enforce(EVP_CipherInit_ex(ctx, EVP_aes_256_gcm(), null, key.ptr, nonce.ptr, encode) == 1,
                "AES-GCM init failed");
        int written;
        enforce(EVP_CipherUpdate(ctx, data.ptr, &written, data.ptr, cast(int)data.length) == 1
                && written == data.length, "AES-GCM update failed");
        if (!encode)
            enforce(EVP_CIPHER_CTX_ctrl(ctx, setTag, 12, tag.ptr) == 1, "tag setup failed");
        ubyte[16] tail;
        enforce(EVP_CipherFinal_ex(ctx, tail.ptr, &written) == 1 && written == 0,
                "packet authentication failed");
        if (encode)
            enforce(EVP_CIPHER_CTX_ctrl(ctx, getTag, 12, tag.ptr) == 1, "tag generation failed");
    }
}

// OpenSSL EVP. The packet tag is 96 bits, shorter than EVP's default.
private enum getTag = 0x10, setTag = 0x11;
private extern(C)
{
    void* EVP_CIPHER_CTX_new();
    void EVP_CIPHER_CTX_free(void*);
    const(void)* EVP_aes_256_gcm();
    int EVP_CipherInit_ex(void*, const(void)*, void*, const(ubyte)*, const(ubyte)*, int);
    int EVP_CIPHER_CTX_ctrl(void*, int, int, void*);
    int EVP_CipherUpdate(void*, ubyte*, int*, const(ubyte)*, int);
    int EVP_CipherFinal_ex(void*, ubyte*, int*);
}

unittest
{
    import std.exception : assertThrown;
    import std.socket : socketPair;
    auto pair = socketPair();
    scope(exit) foreach (socket; pair) socket.close();
    Channel channel;
    channel.peer = pair[0];
    channel.startPolling();
    Message msg;
    assert(!channel.pollMessage(msg));
    ubyte[20] packet;
    packet[0] = 4;
    packet[16] = 1;
    foreach (i; 0 .. packet.length)
    {
        sendAll(pair[1], packet[i .. i + 1]);
        assert(channel.pollMessage(msg) == (i == packet.length - 1));
    }
    assert(msg.opcode == 1 && msg.body.length == 0);
    channel.send(1, null);
    assert(channel.wantsWrite);
    channel.flush();
    assert(!channel.wantsWrite && readExact(pair[1], packet.length) == packet[]);
    auto large = new ubyte[maxFrame - 4];
    foreach (i; 0 .. 3) channel.send(1, large);
    assertThrown!Exception(channel.send(1, large));
}
