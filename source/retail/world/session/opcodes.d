module retail.world.session.opcodes;

// Retail build 70961. See PROVENANCE.md for the source table.
enum authChallenge = 0x4C0000, authSession = 0x440001;
enum enumCharacters = 0x430014, characterList = 0x450018,
             playerLogin = 0x430016, verifyWorld = 0x45002F,
             ping = 0x440006, pong = 0x4C0009,
             syncRequest = 0x5E0000, syncResponse = 0x41005C,
             logDisconnect = 0x440007;

enum enterEncryptedMode = 0x4C0004, encryptedAck = 0x440005, authResponse = 0x450001,
     keepAlive = 0x4300AB, timeZones = 0x450123, glueFeatures = 0x450064,
     cacheVersion = 0x49000E, availableHotfixes = 0x490001,
     accountDataTimes = 0x4501B5, tutorialFlags = 0x450268;

enum productList = 0x4300E9, purchaseList = 0x4300EA;
enum quickJoinAutoAccept = 0x430132, excludedChatSources = 0x430133;
enum catalogFetch = 0x2A0036;
enum purchaseUpdates = 0x430123;
enum undeleteQuery = 0x43010F;
enum undeleteStatus = 0x450276;
enum contractQuery = 0x430176;
enum contractStatus = 0x450325;
enum timeQuery = 0x4300CA;
enum serverTime = 0x4501BF;
enum dbQuery = 0x430010;
enum dbReply = 0x490000;
enum connectionStatus = 0x4502B1;
enum realmRpc = 0x430124, realmRpcResponse = 0x4502AF;
enum fetchBleepProxies = 0x4301A1;
enum accountCollection = 0x450360;
enum realmNameQuery = 0x4300B5, realmNameResult = 0x490005;
enum authContinued = 0x440003;
enum connectTo = 0x4C0008;
enum resumeComms = 0x4C0006;
enum loading = 0x430024;
enum clockSpeed = 0x4501B8;
enum worldInfo = 0x450046;
enum initStates = 0x4501F0;
enum updateObject = 0x5C0000;
enum setMover = 0x5E0003;
enum activeMover = 0x41005B;
enum reorder = 0x430015;
enum warbandGroups = 0x43018F;
enum engineSurvey = 0x430113;
enum tokenQuery = 0x430134;
enum initialSetup = 0x450014;
enum bindPoint = 0x450011;
enum knownSpells = 0x670019;
enum unlearnSpells = 0x67001C;
enum setupCurrency = 0x450007;
enum requestPlayed = 0x3D014D;
enum playedTime = 0x450180;
enum moverReady = 0x410064;
enum queueEnd = 0x44000A;
enum worldFeatures = 0x450063;
enum talentData = 0x45007A;
enum guildChallenge = 0x2E0017;
enum accountCharacters = 0x4300E4;
enum gameTimeLeft = 0x43011B;
enum recruitInfo = 0x430150;
enum moveForward = 0x410000;
enum moveStop = 0x410002;
enum moveHeartbeat = 0x41002E;
enum moveLand = 0x410017;
enum moveBackward = 0x410001;
enum strafeLeft = 0x410003;
enum strafeRight = 0x410004;
enum strafeStop = 0x410005;
enum moveJump = 0x410006;
enum turnLeft = 0x410008;
enum turnRight = 0x410009;
enum turnStop = 0x41000A;
enum pitchUp = 0x41000B;
enum pitchDown = 0x41000C;
enum pitchStop = 0x41000D;
enum moveRun = 0x41000E;
enum moveWalk = 0x41000F;
enum moveFacing = 0x410027;
enum movePitch = 0x410028;
enum moveFallReset = 0x410037;
enum facingHeartbeat = 0x41007F;
enum teleportAck = 0x410016;
enum moveTeleport = 0x5E0034;
enum queryCreature = 0x3D0142;
enum creatureResponse = 0x490006;
enum setSelection = 0x3E00CA;
enum talkToGossip = 0x3E0027;
enum gossipSelect = 0x3E0029;
enum gossipMessage = 0x650018;
enum gossipComplete = 0x650017;
enum closeInteraction = 0x3E0028;
enum monsterMove = 0x5E0002;
enum attackSwing = 0x3D011D;
enum cancelAttack = 0x3D011E;
enum attackStart = 0x4B0017;
enum attackStop = 0x4B0018;
enum attackerState = 0x4B002C;
enum checkName = 0x430071;
enum checkNameResult = 0x45001B;
enum createCharacter = 0x430070;
enum createResult = 0x4501AB;
enum deleteCharacter = 0x4300CB;
enum deleteResult = 0x4501AC;

enum swapItem = 0x400006;
enum swapInvItem = 0x400007;
enum lootUnit = 0x3D00CB;
enum lootItem = 0x3D00CD;
enum lootRelease = 0x3D00D1;
enum lootResponse = 0x4500BE;
enum lootRemoved = 0x4500BF;
enum lootClosed = 0x4500C4;
enum itemPushResult = 0x4500CC;
enum logXpGain = 0x45018F;
enum levelUpInfo = 0x450193;

enum autoEquip = 0x400004;
enum autoEquipSlot = 0x400009;
enum autoStoreBag = 0x400005;
enum useItem = 0x3D0170;
enum inventoryError = 0x680005;
enum castFailed = 0x67004A;
enum spellPrepare = 0x67002B;
enum spellHistory = 0x67001A;
enum spellGo = 0x67002C;
