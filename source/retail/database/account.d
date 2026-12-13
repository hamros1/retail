/// The disposable local login proof maps to one durable sandbox identity.
module retail.database.account;

import retail.mysql;
import retail.clientversion : realmName, buildNumber;
import retail.crypto.srp : sandboxName;
import std.process : environment;
import std.file : readText;
import std.string : strip;
import std.exception : enforce;

struct Account
{
    uint id = 1, game = 1;
    string tag = "Sandbox#0001", gameName = "WoW1", realm = realmName;
    uint count = 1;
}

struct Settings
{
    private ConnectionInfo info;
    private string library;

    static Settings local()
    {
        Settings result;
        auto socket = environment.get("RETAIL_DB_SOCKET");
        if (!socket.length) return result;
        auto password = readText(environment["RETAIL_DB_PASSWORD_FILE"]).strip;
        enforce(password.length, "Empty retail database password");
        result.info = ConnectionInfo(null, 0, socket, "retail", password, "retail_auth");
        result.library = environment.get("RETAIL_DB_LIBRARY");
        return result;
    }

    MySqlConnection open() const
    {
        if (!info.socket.length) return null;
        return new MySqlConnection(info, library);
    }
}

Account readAccount(MySqlConnection db)
{
    if (!db) return Account.init;
    auto accounts = db.queryAs!(Account, "SELECT b.id,a.id,b.battletag,a.game_name,r.name,COALESCE(c.character_count,0) " ~
        "FROM battlenet_accounts b JOIN accounts a ON a.battlenet_id=b.id " ~
        "JOIN realmlist r ON r.id=1 LEFT JOIN realm_characters c ON c.account_id=a.id AND c.realm_id=r.id " ~
        "WHERE b.email=? AND r.build=? AND a.enabled AND b.enabled AND r.enabled")(sandboxName, buildNumber);
    enforce(accounts.length == 1, "Local identity unavailable, ambiguous or disabled");
    auto account = accounts[0];
    enforce(account.realm.length && account.realm.length < 256 && account.count <= 12, "Invalid local realm");
    return account;
}

void recordLogin(MySqlConnection db, Account account)
{
    if (!db) return;
    db.transactionOnce({
        auto rows = db.execute!("UPDATE battlenet_accounts SET last_login=UTC_TIMESTAMP(6), " ~
            "login_count=login_count+1 WHERE id=? AND enabled")(account.id);
        enforce(rows == 1, "Account disabled");
    });
}
