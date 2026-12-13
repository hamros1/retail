module retail.protocol.framing;

import std.bitmanip : nativeToLittleEndian;
import std.exception : enforce;
import std.socket : Socket;
import retail.bytes : ByteReader;
import retail.net.socketio : readExact, sendAll;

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
    private bool encrypted;

    /// Plaintext challenge and negotiation packets also advance the counters.
    void enable(const(ubyte)[32] sessionKey)
    {
        enforce(!encrypted, "channel already encrypted");
        key[] = sessionKey[];
        encrypted = true;
    }

    Message receive()
    {
        auto header = readExact(peer, 16);
        auto n = ByteReader(header).read!uint;
        enforce(n >= 4 && n <= maxFrame, "invalid packet length");
        auto data = readExact(peer, n);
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
