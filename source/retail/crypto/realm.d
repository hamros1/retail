/// World session proof and key schedule. All account and signing material is local.
module retail.crypto.realm;

import std.digest.sha : sha512Of, SHA512;
import std.digest.hmac : hmac;
import std.exception : enforce;

alias Key = ubyte[32];
alias Secrets = ubyte[64];
alias SessionKey = ubyte[40];

struct WorldKeys
{
    SessionKey session;
    Key packet;
}

private immutable ubyte[32] continuedLabel = x"565c619c483a521f615d0549b29a39bf4b97b01bf96cded6801dab2602a99b9d";

private immutable ubyte[32] proofLabel = x"de3a2a8e6b895266889d7e7a771d5d1f4ed90c239bcd0edcd2e8043a6864c7b0";
private immutable ubyte[32] sessionLabel = x"e81e8b5927621eaa861518eac0bf668c6dbf8393bcaa80525b1edc23a012b750";
private immutable ubyte[32] packetLabel = x"71c9ed5aa70e4dff4c36a65a3e468a4a5da148c830474adef60d6cbe6fe45573";
/// EnableEncryptionSeed in the 70961 TrinityCore reference. See PROVENANCE.md.
private immutable ubyte[32] signatureLabel = x"66be2979eff2d5b56153f65f45ae81cb32ec94ec75b35f446a63436717204434";
private immutable ubyte[16] signatureContext = x"a71fb69bc97cdd96e9bbb821398d5ad4";

bool equalBytes(scope const(ubyte)[] a, scope const(ubyte)[] b)
{
    return a.length == b.length && CRYPTO_memcmp(a.ptr, b.ptr, a.length) == 0;
}

final class InvalidSessionProof : Exception
{
    this() { super("invalid session proof"); }
}

WorldKeys verifyProof(scope const(ubyte)[] proof, const ref Secrets secrets,
                const ref ubyte[16] localBuildKey, scope const(ubyte)[] client, scope const(ubyte)[] server)
{
    auto check = sha512Of(secrets[] ~ localBuildKey[]);
    auto expected = hmac!SHA512(client ~ server ~ proofLabel[], check[]);
    if (!equalBytes(proof, expected[0 .. 24])) throw new InvalidSessionProof();

    auto secretHash = sha512Of(secrets[]);
    auto seed = hmac!SHA512(server ~ client ~ sessionLabel[], secretHash[]);
    auto left = sha512Of(seed[0 .. 32]);
    auto right = sha512Of(seed[32 .. 64]);
    ubyte[64] zeros;
    auto first = sha512Of(left[] ~ zeros[] ~ right[]);
    SessionKey session = first[0 .. 40];
    return WorldKeys(session, derivePacketKey(session, client, server));
}

Key verifyContinuation(const ref SessionKey session, ulong route, scope const(ubyte)[] proof,
                       scope const(ubyte)[] client, scope const(ubyte)[] server)
{
    import std.bitmanip : nativeToLittleEndian;
    auto expected = hmac!SHA512(nativeToLittleEndian(route)[] ~ client ~ server ~ continuedLabel[], session[]);
    if (!equalBytes(proof, expected[0 .. 24])) throw new InvalidSessionProof();
    return derivePacketKey(session, client, server);
}

private Key derivePacketKey(const ref SessionKey session, scope const(ubyte)[] client, scope const(ubyte)[] server)
{
    auto packetKey = hmac!SHA512(client ~ server ~ packetLabel[], session[]);
    return packetKey[0 .. 32];
}

/// RFC 8032 Ed25519ctx using libsodium's constant-time scalar and point operations.
/// OpenSSL 3.0's plain Ed25519 API does not include the context variant.
private ubyte[64] signContext(const ref Key seed, scope const(ubyte)[] context, scope const(ubyte)[] message)
{
    enforce(sodium_init() >= 0 && context.length <= 255, "signer initialization failed");
    auto domain = cast(const(ubyte)[]) "SigEd25519 no Ed25519 collisions" ~
                  [ubyte(0), cast(ubyte)context.length] ~ context;
    auto expanded = sha512Of(seed[]);
    expanded[0] &= 248;
    expanded[31] = (expanded[31] & 63) | 64;
    Key pub, nonce, challenge, product;
    enforce(crypto_scalarmult_ed25519_base_noclamp(pub.ptr, expanded.ptr) == 0, "invalid signer");
    auto hash = sha512Of(domain ~ expanded[32 .. 64] ~ message);
    crypto_core_ed25519_scalar_reduce(nonce.ptr, hash.ptr);
    ubyte[64] sig;
    enforce(crypto_scalarmult_ed25519_base_noclamp(sig.ptr, nonce.ptr) == 0, "invalid nonce");
    hash = sha512Of(domain ~ sig[0 .. 32] ~ pub[] ~ message);
    crypto_core_ed25519_scalar_reduce(challenge.ptr, hash.ptr);
    crypto_core_ed25519_scalar_mul(product.ptr, challenge.ptr, expanded.ptr);
    crypto_core_ed25519_scalar_add(sig.ptr + 32, nonce.ptr, product.ptr);
    return sig;
}

ubyte[64] confirmation(const ref Key key, const ref Key signingSeed)
{
    auto digest = hmac!SHA512([ubyte(1)] ~ signatureLabel[], key[]);
    return signContext(signingSeed, signatureContext[], digest[]);
}

private extern(C)
{
    int CRYPTO_memcmp(const(void)*, const(void)*, size_t);
    int sodium_init();
    int crypto_scalarmult_ed25519_base_noclamp(ubyte*, const(ubyte)*);
    void crypto_core_ed25519_scalar_reduce(ubyte*, const(ubyte)*);
    void crypto_core_ed25519_scalar_mul(ubyte*, const(ubyte)*, const(ubyte)*);
    void crypto_core_ed25519_scalar_add(ubyte*, const(ubyte)*, const(ubyte)*);
}

unittest
{
    // RFC 8032 section 7.2, "foo".
    Key seed = x"0305334e381af78f141cb666f6199f57bc3495335a256a95bd2a55bf546663f6";
    ubyte[16] msg = x"f726936d19c800494e3fdaff20b276a8";
    ubyte[64] expected = x"55a4cc2f70a54e04288c5f4cd1e45a7bb520b36292911876cada7323198dd87a
                            8b36950b95130022907a7fb7c4e9b2d5f6cca685a587b4b21f4b888e4e7edb0d";
    assert(signContext(seed, cast(const(ubyte)[])"foo", msg[]) == expected);
}

unittest
{
    import std.exception : assertThrown;
    // Synthetic transcript, with expected proof and packet key computed by OpenSSL.
    ubyte[144] transcript;
    foreach (i, ref value; transcript) value = cast(ubyte)i;
    Secrets secrets = transcript[0 .. 64];
    ubyte[16] buildKey = transcript[64 .. 80];
    auto client = transcript[80 .. 112];
    auto server = transcript[112 .. 144];
    ubyte[24] proof = x"3778e8129e22cc8e700139071e75ab34d32cac8142c2a132";
    Key expected = x"b381c731f5139eb0ca4ba5e4adc4f68b1baab5d17a3324502c7d708a19dde247";
    assert(verifyProof(proof[], secrets, buildKey, client, server).packet == expected);
    assertThrown(verifyProof(proof[], secrets, buildKey, server, client));
    buildKey[0] ^= 1;
    assertThrown(verifyProof(proof[], secrets, buildKey, client, server));
}

unittest
{
    // Independent PyCryptodome Ed25519ctx vector, using the reference
    // constants and synthetic keys. Covers the digest as well as signing.
    Key signer, packet;
    foreach (i; 0 .. 32)
    {
        signer[i] = cast(ubyte)i;
        packet[i] = cast(ubyte)(32 + i);
    }
    ubyte[64] expected = x"ad053b0b17772a225cb564dfca473e6772948fc7c0741fc99e052691e06280bd
                            10ee2c4cbab81f816e43a2204e9eab1f9dceb3805726a39b682d954768424b0b";
    assert(confirmation(packet, signer) == expected);
}
