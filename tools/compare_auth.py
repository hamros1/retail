"""Cross-check D world opcodes against two pinned WowPacketParser releases."""
import argparse
from pathlib import Path
import re
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parents[1]
REVISION = "15fa1e0df97af299774dc9e8b481a808b0c1f75a"
BASE = f"https://raw.githubusercontent.com/TrinityCore/WowPacketParser/{REVISION}/WowPacketParser/Enums/Version"
CACHE = ROOT / ".dub" / "opcodes" / REVISION
NAMES = {
    "authChallenge": "SMSG_AUTH_CHALLENGE",
    "authSession": "CMSG_AUTH_SESSION",
    "enterEncryptedMode": "SMSG_ENTER_ENCRYPTED_MODE",
    "encryptedAck": "CMSG_ENTER_ENCRYPTED_MODE_ACK",
    "authResponse": "SMSG_AUTH_RESPONSE",
    "timeZones": "SMSG_SET_TIME_ZONE_INFORMATION",
    "glueFeatures": "SMSG_FEATURE_SYSTEM_STATUS_GLUE_SCREEN",
    "cacheVersion": "SMSG_CACHE_VERSION",
    "availableHotfixes": "SMSG_AVAILABLE_HOTFIXES",
    "accountDataTimes": "SMSG_ACCOUNT_DATA_TIMES",
    "tutorialFlags": "SMSG_TUTORIAL_FLAGS",
    "enumCharacters": "CMSG_ENUM_CHARACTERS",
    "characterList": "SMSG_ENUM_CHARACTERS_RESULT",
    "playerLogin": "CMSG_PLAYER_LOGIN",
    "verifyWorld": "SMSG_LOGIN_VERIFY_WORLD",
    "syncRequest": "SMSG_TIME_SYNC_REQUEST",
    "syncResponse": "CMSG_TIME_SYNC_RESPONSE",
    "ping": "CMSG_PING",
    "pong": "SMSG_PONG",
    "logDisconnect": "CMSG_LOG_DISCONNECT",
    "productList": "CMSG_BATTLE_PAY_GET_PRODUCT_LIST",
    "purchaseList": "CMSG_BATTLE_PAY_GET_PURCHASE_LIST",
    "quickJoinAutoAccept": "CMSG_QUICK_JOIN_AUTO_ACCEPT_REQUESTS",
    "excludedChatSources": "CMSG_SET_EXCLUDED_CHAT_CENSOR_SOURCES",
    "catalogFetch": "CMSG_GET_LAST_CATALOG_FETCH",
    "purchaseUpdates": "CMSG_UPDATE_VAS_PURCHASE_STATES",
    "undeleteQuery": "CMSG_GET_UNDELETE_CHARACTER_COOLDOWN_STATUS",
    "undeleteStatus": "SMSG_UNDELETE_COOLDOWN_STATUS_RESPONSE",
    "contractQuery": "CMSG_SOCIAL_CONTRACT_REQUEST",
    "contractStatus": "SMSG_SOCIAL_CONTRACT_REQUEST_RESPONSE",
    "timeQuery": "CMSG_SERVER_TIME_OFFSET_REQUEST",
    "serverTime": "SMSG_SERVER_TIME_OFFSET",
    "dbQuery": "CMSG_DB_QUERY_BULK",
    "dbReply": "SMSG_DB_REPLY",
    "connectionStatus": "SMSG_BATTLE_NET_CONNECTION_STATUS",
    "realmRpc": "CMSG_BATTLENET_REQUEST",
    "realmRpcResponse": "SMSG_BATTLENET_RESPONSE",
    "fetchBleepProxies": "CMSG_FETCH_BLEEP_PROXIES",
    "accountCollection": "SMSG_ACCOUNT_ITEM_COLLECTION_DATA",
    "realmNameQuery": "CMSG_QUERY_REALM_NAME",
    "realmNameResult": "SMSG_REALM_QUERY_RESPONSE",
    "authContinued": "CMSG_AUTH_CONTINUED_SESSION",
    "connectTo": "SMSG_CONNECT_TO",
    "resumeComms": "SMSG_RESUME_COMMS",
    "loading": "CMSG_LOADING_SCREEN_NOTIFY",
    "clockSpeed": "SMSG_LOGIN_SET_TIME_SPEED",
    "worldInfo": "SMSG_WORLD_SERVER_INFO",
    "initStates": "SMSG_INIT_WORLD_STATES",
    "updateObject": "SMSG_UPDATE_OBJECT",
    "setMover": "SMSG_MOVE_SET_ACTIVE_MOVER",
    "activeMover": "CMSG_SET_ACTIVE_MOVER",
    "reorder": "CMSG_REORDER_CHARACTERS",
    "warbandGroups": "CMSG_SETUP_WARBAND_GROUPS",
    "engineSurvey": "CMSG_ENGINE_SURVEY",
    "tokenQuery": "CMSG_CAN_REDEEM_TOKEN_FOR_BALANCE",
    "initialSetup": "SMSG_INITIAL_SETUP",
    "bindPoint": "SMSG_BIND_POINT_UPDATE",
    "knownSpells": "SMSG_SEND_KNOWN_SPELLS",
    "unlearnSpells": "SMSG_SEND_UNLEARN_SPELLS",
    "setupCurrency": "SMSG_SETUP_CURRENCY",
    "requestPlayed": "CMSG_REQUEST_PLAYED_TIME",
    "playedTime": "SMSG_PLAYED_TIME",
    "moverReady": "CMSG_MOVE_INIT_ACTIVE_MOVER_COMPLETE",
    "queueEnd": "CMSG_QUEUED_MESSAGES_END",
    "worldFeatures": "SMSG_FEATURE_SYSTEM_STATUS",
    "talentData": "SMSG_UPDATE_TALENT_DATA",
    "guildChallenge": "CMSG_GUILD_CHALLENGE_UPDATE_REQUEST",
    "accountCharacters": "CMSG_GET_ACCOUNT_CHARACTER_LIST",
    "gameTimeLeft": "CMSG_GET_REMAINING_GAME_TIME",
    "recruitInfo": "CMSG_GET_RAF_ACCOUNT_INFO",
    "monsterMove": "SMSG_ON_MONSTER_MOVE",
    "moveForward": "CMSG_MOVE_START_FORWARD",
    "moveStop": "CMSG_MOVE_STOP",
    "moveHeartbeat": "CMSG_MOVE_HEARTBEAT",
    "moveLand": "CMSG_MOVE_FALL_LAND",
    "moveBackward": "CMSG_MOVE_START_BACKWARD",
    "strafeLeft": "CMSG_MOVE_START_STRAFE_LEFT",
    "strafeRight": "CMSG_MOVE_START_STRAFE_RIGHT",
    "strafeStop": "CMSG_MOVE_STOP_STRAFE",
    "moveJump": "CMSG_MOVE_JUMP",
    "turnLeft": "CMSG_MOVE_START_TURN_LEFT",
    "turnRight": "CMSG_MOVE_START_TURN_RIGHT",
    "turnStop": "CMSG_MOVE_STOP_TURN",
    "pitchUp": "CMSG_MOVE_START_PITCH_UP",
    "pitchDown": "CMSG_MOVE_START_PITCH_DOWN",
    "pitchStop": "CMSG_MOVE_STOP_PITCH",
    "moveRun": "CMSG_MOVE_SET_RUN_MODE",
    "moveWalk": "CMSG_MOVE_SET_WALK_MODE",
    "moveFacing": "CMSG_MOVE_SET_FACING",
    "movePitch": "CMSG_MOVE_SET_PITCH",
    "moveFallReset": "CMSG_MOVE_FALL_RESET",
    "facingHeartbeat": "CMSG_MOVE_SET_FACING_HEARTBEAT",
    "teleportAck": "CMSG_MOVE_TELEPORT_ACK",
    "moveTeleport": "SMSG_MOVE_TELEPORT",
    "queryCreature": "CMSG_QUERY_CREATURE",
    "creatureResponse": "SMSG_QUERY_CREATURE_RESPONSE",
    "setSelection": "CMSG_SET_SELECTION",
    "closeInteraction": "CMSG_CLOSE_INTERACTION",
    "talkToGossip": "CMSG_TALK_TO_GOSSIP",
    "gossipSelect": "CMSG_GOSSIP_SELECT_OPTION",
    "gossipMessage": "SMSG_GOSSIP_MESSAGE",
    "gossipComplete": "SMSG_GOSSIP_COMPLETE",
    "attackSwing": "CMSG_ATTACK_SWING",
    "cancelAttack": "CMSG_ATTACK_STOP",
    "attackStart": "SMSG_ATTACK_START",
    "attackStop": "SMSG_ATTACK_STOP",
    "attackerState": "SMSG_ATTACKER_STATE_UPDATE",
    "checkName": "CMSG_CHECK_CHARACTER_NAME_AVAILABILITY",
    "checkNameResult": "SMSG_CHECK_CHARACTER_NAME_AVAILABILITY_RESULT",
    "createCharacter": "CMSG_CREATE_CHARACTER",
    "createResult": "SMSG_CREATE_CHAR",
    "deleteCharacter": "CMSG_CHAR_DELETE",
    "deleteResult": "SMSG_DELETE_CHAR",
    "swapItem": "CMSG_SWAP_ITEM",
    "swapInvItem": "CMSG_SWAP_INV_ITEM",
    "lootUnit": "CMSG_LOOT_UNIT",
    "lootItem": "CMSG_LOOT_ITEM",
    "lootRelease": "CMSG_LOOT_RELEASE",
    "lootResponse": "SMSG_LOOT_RESPONSE",
    "lootRemoved": "SMSG_LOOT_REMOVED",
    "lootClosed": "SMSG_LOOT_RELEASE",
    "itemPushResult": "SMSG_ITEM_PUSH_RESULT",
    "logXpGain": "SMSG_LOG_XP_GAIN",
    "levelUpInfo": "SMSG_LEVEL_UP_INFO",
    "autoEquip": "CMSG_AUTO_EQUIP_ITEM",
    "autoEquipSlot": "CMSG_AUTO_EQUIP_ITEM_SLOT",
    "autoStoreBag": "CMSG_AUTO_STORE_BAG_ITEM",
    "useItem": "CMSG_USE_ITEM",
    "inventoryError": "SMSG_INVENTORY_CHANGE_FAILURE",
    "castFailed": "SMSG_CAST_FAILED",
    "spellPrepare": "SMSG_SPELL_PREPARE",
    "spellHistory": "SMSG_SEND_SPELL_HISTORY",
    "spellGo": "SMSG_SPELL_GO",
    "keepAlive": "CMSG_KEEP_ALIVE",
}


def source(table, fetch):
    path = CACHE / table / "Opcodes.cs"
    if fetch:
        url = f"{BASE}/{table + '/' if table else ''}Opcodes.cs"
        with urlopen(url, timeout=15) as stream:
            data = stream.read()
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    if not path.is_file():
        raise ValueError("Missing pinned opcode sources. Run with --fetch once.")
    return path.read_text(encoding="utf-8-sig")


def table_for(mapping, build):
    # Consecutive case labels share the next return in the version switch.
    tag = "V" + build.replace(".", "_")
    match = re.search(r"case ClientVersionBuild\." + re.escape(tag)
                      + r":\s*(?:case ClientVersionBuild\.V[\d_]+:\s*)*"
                        r"return ClientVersionBuild\.(V[\d_]+);", mapping)
    if not match:
        raise ValueError(f"No explicit opcode mapping for {build}")
    return match[1]


def opcodes(text):
    return {name: int(code, 16) for name, code in
            re.findall(r"Opcode\.([CS]MSG_\w+),\s*(0x[0-9A-Fa-f]+)", text)}


def compare(fetch):
    source_dir = ROOT / "source/retail"
    version = (source_dir / "clientversion.d").read_text()
    target = re.search(r'enum build = "([0-9.]+)"', version)[1]
    mapping = source("", fetch)
    tables = []
    for build in ("12.1.7.71423", target):
        table = table_for(mapping, build)
        print(f"{build} uses {table}")
        tables.append(opcodes(source(table, fetch)))
    reference, selected = tables
    local = (source_dir / "world/session/opcodes.d").read_text()
    actual = {name: int(code, 16) for name, code in
              re.findall(r"(\w+)\s*=\s*(0x[0-9A-Fa-f]+)", local)}
    if NAMES.keys() != actual.keys():
        raise ValueError(f"Unmatched D declarations: {sorted(NAMES.keys() ^ actual.keys())}")
    print(f"{'Message':42} {'71423':>8} {'Target':>8} {'D':>8}")
    failures = []
    for name, wire in NAMES.items():
        print(f"{wire:42} {reference[wire]:#08x} {selected[wire]:#08x} {actual[name]:#08x}")
        if actual[name] != selected[wire]:
            failures.append(wire)
    if failures:
        raise ValueError(f"Incorrect target opcodes: {', '.join(failures)}")
    print(f"All {len(actual)} opcode values match the target table. Payloads and proofs are separate checks.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="download public reference tables into .dub")
    args = parser.parse_args()
    try:
        compare(args.fetch)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"{error}\n")
