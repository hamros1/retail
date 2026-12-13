/// Dedicated loopback challenge listener for one disposable account.
module retail.auth.https;

import core.time : MonoTime, seconds;
import retail.auth.state : checkDirectory, material;
import retail.crypto.random : secureRandom;
import retail.crypto.realm : Key;
import retail.crypto.srp : Exchange, sandboxName;
import retail.net.socketio : deadlines, listenLocal;
import retail.net.tls : Context, Stream;
import std.ascii : isHexDigit;
import std.uni : toLower;
import std.conv : to;
import std.digest : toHexString;
import std.digest.hmac : hmac;
import std.digest.sha : SHA256;
import std.exception : enforce;
import std.format : format;
import std.json : parseJSON;
import std.socket : InternetAddress;
import std.stdio : writefln, stdout, stderr;
import std.string : indexOf, split, startsWith, endsWith, strip;

private struct Request
{
    string method, nonce, cookie, body;
    bool srp;

    void receive(ref Stream stream)
    {
        ubyte[8192] buf;
        size_t used;
        ptrdiff_t end = -1;
        while (end < 0)
        {
            enforce(used < buf.length);
            used += stream.readSome(buf[used .. $]);
            end = (cast(const(char)[])buf[0 .. used]).indexOf("\r\n\r\n");
        }
        enforce(end > 0);
        auto lines = (cast(const(char)[])buf[0 .. end]).idup.split("\r\n");
        enforce(lines.length > 0);
        auto line = lines[0].split(" ");
        enforce(line.length == 3 && (line[2] == "HTTP/1.1" || line[2] == "HTTP/1.0"));
        method = line[0];
        auto path = line[1];
        srp = path.endsWith("/srp/");
        if (srp) path = path[0 .. $-5];
        enforce(path.startsWith("/local/") && path.length == 39);
        nonce = path[7 .. $];
        foreach (char c; nonce) enforce(isHexDigit(c));
        string[string] headers;
        foreach (h; lines[1 .. $])
        {
            auto i = h.indexOf(':');
            enforce(i > 0);
            auto name = h[0 .. i].toLower;
            enforce(name !in headers && name != "transfer-encoding");
            headers[name] = h[i+1 .. $].strip;
        }
        enforce("authorization" !in headers);
        cookie = headers.get("cookie", "");
        auto size = headers.get("content-length", "0").to!uint;
        auto initial = buf[end + 4 .. used];
        enforce(size <= 8192 && initial.length <= size);
        body = (cast(const(char)[])(initial ~ stream.read(size - initial.length))).idup;
    }

    string[string] inputs()
    {
        auto form = parseJSON(body, 6);
        string[string] values;
        foreach (ref f; form["inputs"].array)
        {
            string key = f["input_id"].str;
            enforce(key !in values && key != "password");
            values[key] = f["value"].str;
        }
        enforce(values.get("account_name", "").toLower == sandboxName);
        return values;
    }
}

private struct Service
{
    Key token;
    ubyte[12] passcode;
    ushort port;
    bool trace;
    private Exchange exchange;
    private string pending, cookie;
    private MonoTime expiry;

    string handle(ref Request req, out string setCookie)
    {
        if (trace) stderr.writeln(req.srp ? "SRP endpoint" : "Login endpoint",
                                   req.method == "GET" ? " GET" : " POST");
        if (req.method == "GET")
        {
            enforce(!req.srp && req.body.length == 0);
            expiry = MonoTime.currTime + 30.seconds;
            pending = req.nonce;
            exchange = Exchange.init;
            cookie = "JSESSIONID=" ~ secureRandom!16.toHexString.idup;
            setCookie = cookie;
            return format(`{"type":"LOGIN_FORM","inputs":[` ~
                `{"input_id":"account_name","type":"text","label":"Sandbox","max_length":320},` ~
                `{"input_id":"password","type":"password","label":"Temporary code","max_length":128},` ~
                `{"input_id":"log_in_submit","type":"submit","label":"Local test"}],` ~
                `"srp_url":"https://realm.test:%s/local/%s/srp/"}`, port, pending);
        }
        enforce(req.method == "POST");
        enforce(req.nonce == pending && MonoTime.currTime < expiry);
        bool validCookie;
        foreach (value; req.cookie.split(";"))
            if (value.strip == cookie) validCookie = true;
        enforce(validCookie);
        auto input = req.inputs();
        if (req.srp) return exchange.begin(passcode);
        pending = null;
        string m2 = exchange.finish(input.get("public_A", ""), input.get("client_evidence_M1", ""));
        string ticket = hmac!SHA256(cast(const(ubyte)[])req.nonce, token[]).toHexString.idup;
        if (trace) stderr.writeln("Verified sandbox SRP proof");
        return format(`{"authentication_state":"DONE","login_ticket":"%s","server_evidence_M2":"%s"}`, ticket, m2);
    }
}

void serveHTTPS(string dir, bool trace)
{
    checkDirectory(dir);
    auto tls = Context(dir);
    auto listener = listenLocal(0);
    scope(exit) listener.close();
    Service svc;
    svc.trace = trace;
    svc.token = material!32(dir, "login.token");
    svc.passcode = material!12(dir, "sandbox.code");
    svc.port = (cast(InternetAddress)listener.localAddress).port;
    writefln("Local HTTPS service listening on %s", listener.localAddress);
    stdout.flush();
    while (true)
    {
        auto peer = listener.accept();
        scope(exit) peer.close();
        try
        {
            deadlines(peer);
            auto stream = Stream(tls, peer);
            string body, setCookie, status = "200 OK";
            try
            {
                Request req;
                req.receive(stream);
                body = svc.handle(req, setCookie);
            }
            catch (Exception)
            {
                if (trace) stderr.writeln("Rejected local challenge request");
                status = "403 Forbidden";
                body = "{}";
                setCookie = null;
            }
            string header = format("HTTP/1.1 %s\r\nContent-Type: application/json;charset=utf-8\r\n" ~
                "Connection: close\r\nCache-Control: no-store\r\nContent-Length: %s\r\n", status, body.length);
            if (setCookie.length) header ~= "Set-Cookie: " ~ setCookie ~ "; Path=/; Secure; HttpOnly\r\n";
            stream.send(cast(const(ubyte)[])(header ~ "\r\n" ~ body));
            stream.finish();
        }
        catch (Exception) { if (trace) stderr.writeln("HTTPS peer closed"); }
    }
}
