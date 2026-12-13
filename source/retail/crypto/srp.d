/// SRP v2 for the one temporary sandbox identity. Only public values cross HTTPS.
module retail.crypto.srp;

import retail.crypto.random : secureRandom;
import retail.crypto.realm : Key, equalBytes;
import std.ascii : isHexDigit;
import std.digest : toHexString;
import std.digest.sha : sha256Of;
import std.exception : enforce;
import std.format : format;
import std.string : toStringz;
import std.uni : toUpper;

enum sandboxName = "localtest@example.invalid";
private enum identity = "LOCALTEST@EXAMPLE.INVALID";
static assert(identity == sandboxName.toUpper);
private enum iterations = 15000;
private enum width = 256;

// RFC 5054, Appendix A, 2048-bit group. The generator is 2.
private enum prime =
    "AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050" ~
    "A37329CBB4A099ED8193E0757767A13DD52312AB4B03310DCD7F48A9DA04FD5" ~
    "0E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B" ~
    "855F97993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E446B14773" ~
    "BCA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F8774" ~
    "8544523B524B0D57D5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE" ~
    "6AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB" ~
    "694B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73";
static assert(prime.length == 2 * width);

private extern(C)
{
    struct BN;
    struct Ctx;
    Ctx* BN_CTX_new();
    void BN_CTX_free(Ctx*);
    void BN_CTX_start(Ctx*);
    void BN_CTX_end(Ctx*);
    BN* BN_CTX_get(Ctx*);
    BN* BN_bin2bn(const(ubyte)*, int, BN*);
    int BN_hex2bn(BN**, const(char)*);
    int BN_num_bits(const(BN)*);
    int BN_bn2binpad(const(BN)*, ubyte*, int);
    int BN_cmp(const(BN)*, const(BN)*);
    int BN_mod_exp_mont_consttime(BN*, const(BN)*, const(BN)*, const(BN)*, Ctx*, void*);
    int BN_mod_mul(BN*, const(BN)*, const(BN)*, const(BN)*, Ctx*);
    int BN_mod_add(BN*, const(BN)*, const(BN)*, const(BN)*, Ctx*);
    int BN_sub(BN*, const(BN)*, const(BN)*);
    int BN_sub_word(BN*, ulong);
    void* EVP_sha512();
    int PKCS5_PBKDF2_HMAC(const(char)*, int, const(ubyte)*, int, int, void*, int, ubyte*);
}

private BN* integer(Ctx* ctx)
{
    auto n = BN_CTX_get(ctx);
    enforce(n !is null, "SRP allocation");
    return n;
}

private BN* integer(Ctx* ctx, scope const(ubyte)[] data)
{
    auto n = integer(ctx);
    enforce(BN_bin2bn(data.ptr, cast(int)data.length, n) !is null, "SRP integer");
    return n;
}

private BN* hex(Ctx* ctx, string data, size_t limit = width)
{
    enforce(data.length && data.length <= limit * 2, "SRP size");
    foreach (char c; data) enforce(isHexDigit(c), "SRP encoding");
    auto n = integer(ctx);
    enforce(BN_hex2bn(&n, data.toStringz) == data.length, "SRP hex");
    return n;
}

private ubyte[] padded(BN* n, int size = width)
{
    auto buf = new ubyte[size];
    enforce(BN_bn2binpad(n, buf.ptr, size) == size, "SRP padding");
    return buf;
}

private void check(int result) { enforce(result == 1, "SRP operation"); }

private void power(Ctx* ctx, BN* result, BN* base, BN* exponent, BN* modulus)
{
    check(BN_mod_exp_mont_consttime(result, base, exponent, modulus, ctx, null));
}

// Proof hashes use minimal signed big-endian integers. The scrambling
// parameter and multiplier instead use unsigned integers padded to 256 bytes.
private Key evidence(BN* a, BN* b, BN* c)
{
    ubyte[] bytes;
    foreach (n; [a, b, c]) bytes ~= padded(n, BN_num_bits(n) / 8 + 1);
    return sha256Of(bytes);
}

struct Exchange
{
    private ubyte[width] verifier, publicB;
    private Key secret;
    private bool ready;

    string begin(const ref ubyte[12] passcode)
    {
        auto ctx = BN_CTX_new();
        enforce(ctx !is null);
        BN_CTX_start(ctx);
        scope(exit) { BN_CTX_end(ctx); BN_CTX_free(ctx); }
        auto n = hex(ctx, prime);
        auto g = hex(ctx, "02");
        auto k = integer(ctx, sha256Of(padded(n) ~ padded(g))[]);
        auto user = sha256Of(identity).toHexString;
        auto salt = secureRandom!32;
        char[89] credentials; // 64 hex digits, colon, 24 random hex digits
        scope(exit) credentials[] = 0;
        credentials[0 .. 64] = user[];
        credentials[64] = ':';
        credentials[65 .. $] = passcode.toHexString[];
        ubyte[64] derived;
        scope(exit) derived[] = 0;
        check(PKCS5_PBKDF2_HMAC(credentials.ptr, credentials.length, salt.ptr, salt.length,
                               iterations, EVP_sha512(), derived.length, derived.ptr));
        auto x = integer(ctx, derived[]);
        if (derived[0] & 128)
        {
            // Interpret the PBKDF output as a signed 512-bit exponent mod (N-1).
            ubyte[65] two512;
            two512[0] = 1;
            auto shift = integer(ctx, two512[]);
            check(BN_sub(shift, n, shift));
            check(BN_sub_word(shift, 1));
            check(BN_mod_add(x, x, shift, n, ctx));
        }
        secret = secureRandom!32;
        auto b = integer(ctx, secret[]);
        auto v = integer(ctx);
        auto gb = integer(ctx);
        auto result = integer(ctx);
        power(ctx, v, g, x, n);
        power(ctx, gb, g, b, n);
        check(BN_mod_mul(result, k, v, n, ctx));
        check(BN_mod_add(result, result, gb, n, ctx));
        verifier[] = padded(v);
        publicB[] = padded(result);
        ready = true;
        return format(`{"version":2,"iterations":%s,"modulus":"%s","generator":"02","hash_function":"SHA-256",` ~
                      `"username":"%s","salt":"%s","public_B":"%s"}`,
                      iterations, prime, user[], salt.toHexString[], publicB.toHexString[]);
    }

    string finish(string publicA, string clientProof)
    {
        enforce(ready, "no pending SRP exchange");
        ready = false;
        scope(exit) { secret[] = 0; verifier[] = 0; }
        auto ctx = BN_CTX_new();
        enforce(ctx !is null);
        BN_CTX_start(ctx);
        scope(exit) { BN_CTX_end(ctx); BN_CTX_free(ctx); }
        auto n = hex(ctx, prime);
        auto a = hex(ctx, publicA);
        enforce(BN_num_bits(a) > 0 && BN_cmp(a, n) < 0, "invalid SRP public value");
        auto proof = hex(ctx, clientProof, 32);
        auto b = integer(ctx, secret[]);
        auto server = integer(ctx, publicB[]);
        auto v = integer(ctx, verifier[]);
        auto u = integer(ctx, sha256Of(padded(a) ~ publicB[])[]);
        enforce(BN_num_bits(u) > 0, "invalid SRP scramble");
        auto base = integer(ctx);
        auto sharedKey = integer(ctx);
        power(ctx, base, v, u, n);
        check(BN_mod_mul(base, a, base, n, ctx));
        power(ctx, sharedKey, base, b, n);
        enforce(equalBytes(evidence(a, server, sharedKey)[], padded(proof, 32)), "invalid SRP proof");
        return evidence(a, proof, sharedKey).toHexString.idup;
    }
}
