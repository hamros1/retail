module retail.net.socketio;

import std.exception : enforce;
import std.socket : Socket;

bool interrupted()
{
    version (Posix)
    {
        import core.stdc.errno : errno, EINTR;
        return errno == EINTR;
    }
    else return false;
}

ubyte[] readExact(Socket peer, size_t count)
{
    auto bytes = new ubyte[count];
    auto pending = bytes;
    while (pending.length)
    {
        auto n = peer.receive(pending);
        if (n < 0 && interrupted()) continue;
        enforce(n > 0, "peer closed or timed out");
        pending = pending[n .. $];
    }
    return bytes;
}

void sendAll(Socket peer, const(ubyte)[] bytes)
{
    while (bytes.length)
    {
        auto n = peer.send(bytes);
        if (n < 0 && interrupted()) continue;
        enforce(n > 0, "send failed");
        bytes = bytes[n .. $];
    }
}

void deadlines(Socket peer)
{
    import core.time : seconds;
    import std.socket : SocketOptionLevel, SocketOption;
    peer.setOption(SocketOptionLevel.SOCKET, SocketOption.RCVTIMEO, 8.seconds);
    peer.setOption(SocketOptionLevel.SOCKET, SocketOption.SNDTIMEO, 8.seconds);
}

Socket listenLocal(ushort port)
{
    import std.socket : TcpSocket, AddressFamily, InternetAddress, SocketOptionLevel, SocketOption;
    auto listener = new TcpSocket(AddressFamily.INET);
    listener.setOption(SocketOptionLevel.SOCKET, SocketOption.REUSEADDR, 1);
    listener.bind(new InternetAddress("127.0.0.1", port));
    listener.listen(4);
    return listener;
}
