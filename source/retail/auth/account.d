/// Account service v2 for the one authenticated sandbox identity.
module retail.auth.account;

import retail.auth.protobuf : Fields, Proto;
import retail.clientversion : titleId;
import std.exception : enforce;

enum accountService = 0x22DC2464u;

Proto accountResponse(uint method, Fields request)
{
    Proto response, info;
    if (method == 201 || method == 203)
    {
        auto game = Fields(request.bytes(1));
        auto title = game.number(2, false);
        auto region = game.number(3, false);
        enforce(game.number(1) == 1 && (!title || title == titleId) && (!region || region == 1),
                "unknown game account");
    }
    switch (method)
    {
        case 101: // GetAccountInfo
            info.number(1, 1);
            info.number(2, 1);
            info.text(5, "Sandbox#0001");
            info.number(14, 7); // hidden from friend finder
            response.bytes(1, info.data);
            break;
        case 201: // GetGameAccountInfo
            info.number(1, 1);
            info.text(2, "WoW1");
            response.bytes(1, info.data);
            break;
        case 104: // GetRestriction
        case 203: // GetGameAccountRestriction
            break;
        default: throw new Exception("unsupported account request");
    }
    return response;
}
