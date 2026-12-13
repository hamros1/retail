/// Server-side TLS for local account RPC. The test client pins the generated certificate.
module retail.net.tls;

import std.exception : enforce;
import std.path : buildPath;
import std.socket : Socket;
import std.string : toStringz, fromStringz;

struct Context
{
    private void* ctx;
    @disable this(this);

    this(string dir)
    {
        ctx = SSL_CTX_new(TLS_server_method());
        enforce(ctx !is null, "TLS setup failed");
        scope(failure) { SSL_CTX_free(ctx); ctx = null; }
        enum setMinimumVersion = 123, tls12 = 0x303, pem = 1;
        enforce(SSL_CTX_ctrl(ctx, setMinimumVersion, tls12, null) == 1
            && SSL_CTX_use_certificate_file(ctx, buildPath(dir, "local.crt").toStringz, pem) == 1
            && SSL_CTX_use_PrivateKey_file(ctx, buildPath(dir, "local.key").toStringz, pem) == 1
            && SSL_CTX_check_private_key(ctx) == 1, "bad local TLS configuration");
    }

    ~this() { if (ctx !is null) SSL_CTX_free(ctx); }
}

struct Stream
{
    private void* ssl;
    @disable this(this);

    this(ref Context context, Socket peer)
    {
        ssl = SSL_new(context.ctx);
        enforce(ssl !is null, "TLS allocation failed");
        scope(failure) { SSL_free(ssl); ssl = null; }
        enforce(SSL_set_fd(ssl, peer.handle) == 1 && SSL_accept(ssl) == 1, "TLS handshake failed");
    }

    ~this() { if (ssl !is null) SSL_free(ssl); }

    size_t readSome(ubyte[] buffer)
    {
        int used = SSL_read(ssl, buffer.ptr, cast(int)buffer.length);
        enforce(used > 0, "TLS peer closed");
        return cast(size_t)used;
    }

    ubyte[] read(size_t n)
    {
        auto result = new ubyte[n];
        auto rest = result;
        while (rest.length)
        {
            rest = rest[readSome(rest) .. $];
        }
        return result;
    }

    void send(const(ubyte)[] data)
    {
        while (data.length)
        {
            int used = SSL_write(ssl, data.ptr, cast(int)data.length);
            enforce(used > 0, "TLS send failed");
            data = data[used .. $];
        }
    }

    string protocol() { return SSL_get_version(ssl).fromStringz.idup; }

    void finish() { SSL_shutdown(ssl); }
}

private extern(C)
{
    void* TLS_server_method();
    void* SSL_CTX_new(void*);
    void SSL_CTX_free(void*);
    long SSL_CTX_ctrl(void*, int, long, void*);
    int SSL_CTX_use_certificate_file(void*, const(char)*, int);
    int SSL_CTX_use_PrivateKey_file(void*, const(char)*, int);
    int SSL_CTX_check_private_key(void*);
    void* SSL_new(void*);
    void SSL_free(void*);
    int SSL_set_fd(void*, int);
    const(char)* SSL_get_version(void*);
    int SSL_accept(void*);
    int SSL_read(void*, void*, int);
    int SSL_write(void*, const(void)*, int);
    int SSL_shutdown(void*);
}
