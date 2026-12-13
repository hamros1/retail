# Protocol coverage for 12.1.5.70961

The installed client and the independent Python client both authenticate with the local account service. With Burralis and the matching profile, the installed client reached character selection, displayed Test and sent an encrypted ping. The Python client also parses the roster and checks the contents. See [provenance](../PROVENANCE.md).

## Installed Windows client

The isolated tests used build 70961 with dw-proton, DXVK, a fresh prefix, a disposable account and loopback networking. The baseline used a random build key and signing identity. Burralis tests used temporary TrinityCore 70961 Win/x64/WoW profiles with generated or fixed development signers. Both direct launch and Burralis 1.6.1.224 reached Realm Selection.

| Stage | Observation |
| --- | --- |
| Account | TLS 1.2, Connect and Logon succeeded for 70961 Win/x64/WoW |
| HTTPS challenge | With an IP URL the client closed before the first HTTP request. With `realm.test` mapped to loopback both the form and SRP exchange succeeded |
| Realm list | Account queries, ticket and list succeeded. A green Sandbox row showed one character. A gold row showed a blank count for the empty account |
| Join | The game presented the issued ticket on the world socket. The client log lacked the structured join confirmation seen on 71423 |
| World with random key | The server validated the realm and ticket, rejected the session proof and sent a denial. The client returned to the login form. No signed encryption request was sent |
| Published build profile, original signature constant | The proof passed. With either a generated signer or the published emulator signer, WoW disconnected at the encryption request |
| Published build profile and signer, corrected constant | WoW acknowledged the encryption switch and sent an authenticated character enumeration request. The server sent the encrypted roster |

Before correcting the signature constant, the server logged the unexpected reply’s opcode and length. WoW sent `CMSG_LOG_DISCONNECT` (0x440007, four-byte body) where the server expected `CMSG_ENTER_ENCRYPTED_MODE_ACK` (0x440005, empty body). See the [70961 opcode table](https://github.com/TrinityCore/WowPacketParser/blob/15fa1e0df97af299774dc9e8b481a808b0c1f75a/WowPacketParser/Enums/Version/V12_1_5_70340/Opcodes.cs). The D server and headless verifier had shared the same transcription error. Seven bytes of the encryption confirmation constant differed from the reference. The corrected calculation has an independent synthetic test vector. The temporary test copies are discarded. The opt-in workstation profile is documented in the [README](../README.md).

The probe checks the window and server events independently. The realm count comes from the account service. Reading the encrypted character list requires a separate world session. The probe does not retain login input or client logs.

## Character selection on 70961

The [installed-client screenshot](../bin/character-selection-70961.png) shows Test, level 1 Warrior, Elwynn Forest. The [filtered trace](../bin/handshake-70961.log) records the verified proof, signed request, acknowledgment, roster requests, realm lookup and ping. The headless client checks the packet layout and field values.

In an earlier run the game stayed on “Retrieving character list” despite receiving roster replies. Following the [TrinityCore enumeration handler](https://github.com/TrinityCore/TrinityCore/blob/c4192c00729bfb1edf9d68dcb88e0a33b4c53e33/src/server/game/Handlers/CharacterHandler.cpp), the server now sends the empty [warband scene collection](https://github.com/TrinityCore/TrinityCore/blob/c4192c00729bfb1edf9d68dcb88e0a33b4c53e33/src/server/game/Entities/Player/CollectionMgr.cpp) after each normal roster. It answers the subsequent realm name lookup and allows 90 seconds of idle time after authentication. Store and proxy services are disabled. The sandbox returns a local unsupported-method error for world RPC requests and unavailable records for bounded DB2 batches.

| Packet | Local test layout |
| --- | --- |
| Feature status | 99 bytes with the kiosk and competitive flags, the kiosk duration and a one-byte hidden alert. The character limit starts at offset 22 and maximum expansion at 42 |
| Empty roster | 30 bytes with ten flags aligned to two bytes and seven zero counters |
| One character | 646 bytes including the human warrior unlock record, omitting super district and surname. Six name-length bits precede first-login, realm-info and offline flags |

## Local account and test clients

The cached-token demo and the first-login flow share the authenticated account and realm state machine. For a first login, the account service sends a fresh challenge URL. A second instance of `bnetserver` runs the D HTTPS handler. It issues a short-lived session cookie, serves the SRP parameters and checks the proof for a randomly generated code and the single sandbox identity. It rejects plaintext password submissions. The resulting ticket is bound to the nonce on the original TLS connection. No real account or launcher token is needed.

The optional `--client` demo loads the build's protobuf definitions and service options into a private descriptor pool. It serializes requests by field name, derives the service and method identifiers, rejects unknown response fields and checks the server's SRP proof. It uses the same account methods as the game.

## Local session

1. The supervisor creates an owner-only run directory with a fresh TLS key and certificate, login token, build key and Ed25519 signing pair. A profile can supply the build key and optionally the world signing seed. All three listeners bind to 127.0.0.1 and handle one peer at a time.
2. The account server accepts TLS 1.2 and 1.3. Logon checks the title, Wn64 platform and build. A cached token must match the generated local credential. The first-login path requires a successful VerifyAuthToken before the account service becomes available.
3. GameUtilities returns subregion 1-1-0. The realm-list ticket request carries the account identity, build, platform, architecture, product type and a 32-byte client secret. Discovery accepts the observed Win/x64/WoW variant only. Discovery state belongs to this TLS session. If the client echoes the list ticket, it must match. The compressed realm list and character count describe Sandbox, address 0x01010001.
4. On join, the account server registers the account ID, game account ID and client and server secrets with the world server through a private Unix socket. The client receives the loopback endpoint, server secret and an opaque 32-byte join ticket. The world server keeps one pending ticket in memory. A new join replaces it, and it expires after 30 seconds.
5. The world socket exchanges V2 greetings and a fresh challenge. The world server validates the realm, join ticket and challenge proof, then consumes the ticket. The client checks the Ed25519ctx signature on the encryption request with the local public key and sends an empty acknowledgment. Both directions start AES-256-GCM at sequence 2 with 12-byte tags. The first two plaintext frames in each direction already advanced the counters.
6. The server sends authentication success, UTC time zones, feature flags, cache version, hotfix availability, account data timestamps, tutorial flags and account connection status. The fixture returns an empty roster or Test at level 1. In [MariaDB mode](DATABASE.md), the server enumerates the active roster for the authenticated game account. The client checks the roster against the count from discovery.

The tests cover expiration, replay, supersession, malformed input, wrong credentials and build, incorrect proofs, skipping the acknowledgment, tampering and resetting packet counters. They also verify a fresh login after disconnect. Session continuation remains untested.

## World login comparison between 70961 and 71423

Run `python3 tools/compare_auth.py --fetch` to download three public WowPacketParser files at the pinned revision into `.dub`. Subsequent runs can omit `--fetch`. The check resolves the [build mapping](https://github.com/TrinityCore/WowPacketParser/blob/15fa1e0df97af299774dc9e8b481a808b0c1f75a/WowPacketParser/Enums/Version/Opcodes.cs) and compares all 103 D constants to their named messages. It does not read client data or authentication material.

| Message | 12.1.5.70961 | 12.1.7.71423 | Evidence in this sandbox |
| --- | --- | --- | --- |
| SMSG_AUTH_CHALLENGE | 0x4C0000 | 0x4E0000 | WoW answered the 65-byte challenge |
| CMSG_AUTH_SESSION | 0x440001 | 0x460001 | WoW sent a 113-byte body with the sandbox ticket |
| SMSG_ENTER_ENCRYPTED_MODE | 0x4C0004 | 0x4E0004 | Sent to WoW with the TrinityCore profile |
| CMSG_ENTER_ENCRYPTED_MODE_ACK | 0x440005 | 0x460005 | WoW acknowledged the signed request on 70961 |
| SMSG_AUTH_RESPONSE | 0x450001 | 0x470001 | Denial on an invalid proof, success followed by encrypted enumeration |

The [parser module mapping](https://github.com/TrinityCore/WowPacketParser/blob/15fa1e0df97af299774dc9e8b481a808b0c1f75a/WowPacketParser/Misc/ClientVersion.cs) groups both builds under 12.0.0. The [shared challenge and session readers](https://github.com/TrinityCore/WowPacketParser/blob/15fa1e0df97af299774dc9e8b481a808b0c1f75a/WowPacketParserModule.V11_0_0_55666/Parsers/AuthenticationHandler.cs) describe the same layout for both. The client body has an 81-byte prefix followed by a variable ticket. The 32-byte ticket length is a sandbox choice. Body sizes exclude the opcode and frame header.

The [12.x success reader](https://github.com/TrinityCore/WowPacketParser/blob/15fa1e0df97af299774dc9e8b481a808b0c1f75a/WowPacketParserModule.V12_0_0_65390/Parsers/AuthenticationHandler.cs) calls the [template reader](https://github.com/TrinityCore/WowPacketParser/blob/15fa1e0df97af299774dc9e8b481a808b0c1f75a/WowPacketParserModule.V8_0_1_27101/Parsers/AuthenticationHandler.cs), which adds a 32-bit Purpose field after each template ID in 12.1.7. The sandbox sends no templates. This change occurs after the encryption acknowledgment.

The [70961 update](https://github.com/TrinityCore/TrinityCore/commit/c4192c00729bfb1edf9d68dcb88e0a33b4c53e33) changed two SQL files. The [build authentication table](https://trinitycore.info/database/master/auth/build_auth_key) selects a 16-byte value by build, platform, architecture and type. Packet readers describe field sizes and ordering. They cannot establish that the internal proof computation stayed the same or supply that value. Server signing is an independent step.

## World authentication tests

The server sends a five-byte SMSG_AUTH_RESPONSE before closing a rejected world session. A well-formed request with an invalid ticket gets ERROR_WOW_SERVICES_INVALID_JOIN_TICKET (0x8000012E). A valid ticket with the wrong proof gets ERROR_DENIED (3). Neither response includes success or queue fields. Malformed frames still disconnect immediately. The headless tests verify both error packets. The installed client returned to the login form. Its log did not confirm whether it decoded the denial.

The game reported platformType 5728622 (Win), clientArch 7878196 (x64) and type 5730135 (WoW). The D server checked the realm and ticket and reached the proof comparison. No signature was sent. The trace records milestones and authenticated opcodes without logging keys, challenges, tickets or proof bytes.

| Controlled test | Result |
| --- | --- |
| Fixed synthetic transcript with OpenSSL reference values | D verified the 24-byte proof and derived the expected packet key |
| Same transcript with one bit changed in the build key | Proof rejected |
| Same transcript with the two challenges reversed | Proof rejected |
| Headless connection using a different build key | Disconnected before signing |
| Matching build key and an unrelated sandbox verification key | Client rejected the server signature |
| Matching build key and signer | Encrypted enumeration, roster, ping and disconnect succeeded |

The temporary profile supplied the build value to the D server. Proof verification and signature acceptance are separate checks. Only the combined profile with the corrected confirmation constant has been verified through encrypted enumeration on 70961.

## Separate test paths

- Without a private run directory, the world server has no ticket issuer. It can exchange greetings and issue a challenge, but cannot authenticate a session.
- The separately compiled fixture takes a 32-byte test key on stdin and starts encrypted framing at sequence zero. It verifies a synthetic player GUID, returns a fixed map and position, exchanges a clock sample and handles pings. It combines messages that use separate connections in the installed client. This path does not demonstrate world entry.

## Enter World on 70961

The installed Windows client reached [Northshire Valley](../bin/world-entry-70961.png) through Burralis in two fresh, isolated sessions. The [filtered trace](../bin/world-entry-70961.log) shows the server-side checkpoints. The temporary client log also reported map load completion and loading screen dismissal. An earlier experimental player layout caused a client crash. The verified layout includes the party-visible quest log and the two-byte name header.

1. Enumerate Test with the initial warrior specialization and the human warrior unlock. Accept the loading notification before player login. Require a matching GUID and populated account.
2. Keep the realm connection alive. Issue one loopback instance endpoint and close its listener after one accept. Verify the route and session proof against a new challenge. Restart packet counters for the new socket and require its signed encryption exchange.
3. Resume the instance, verify map 0, send character account times and features over the realm socket, then send the clock, bind point, talents, the Attack spell and an empty currency list, world settings, active mover, owned item creates, self update, initial world states, campfire and nine creatures at the original spawn.
4. The owner also sees their own party fields even when solo. The generated player layout includes 175 empty quest records, empty collections and a nine-bit name header.
5. The client acknowledged the clock, identified Test as its active mover, finished movement initialization and hid the loading screen. The first run also produced forward, heartbeat and stop packets during a short walk.

Run `tools/harness/check.sh` for the independent two-socket tests. They cover invalid routes and proofs, empty or wrong characters, packet order, self update layout and pings on both channels. The interactive test additionally checks rendering.

## World loop and visibility

Once both connections are authenticated, the [instance loop](../source/retail/world/session/instance.d) polls the two sockets until the next 50 ms deadline. [Each channel](../source/retail/protocol/framing.d) buffers incomplete headers and payloads independently, authenticates complete frames and queues up to 256 KiB for non-blocking writes. The loop handles at most one frame per ready channel per iteration. A 90-second input timeout is separate from the tick deadline.

The [scene](../source/retail/world/core/scene.d) advances in fixed steps, with a maximum catch-up of five steps per iteration. Patrols begin after the map 0 loading screen is hidden. The [registry](../source/retail/world/core/registry.d) maps packed GUIDs to generation-checked references. The player, campfire and creatures occupy grid cells. Cell membership follows accepted movement. A view checks nearby cells and applies 3D distance limits of 24 yards for entry and 28 for exit.

Visibility changes enqueue CREATE or out-of-range events. Removing a target from the view clears it on the player first. The original campfire retains its state. Nearby creatures continue moving out of sight until retirement. Re-entry during a walk sends the current position and the remaining segment. The simulation belongs to the session and ends at disconnect.

Rowan walks three straight segments at approximately 2.5 yards per second. Each visible leg uses one SMSG_ON_MONSTER_MOVE. Opening the menu during a leg sends a stop at the current interpolated position. Closing the menu gives a one-second pause before the unfinished leg resumes. Interaction distance follows the keeper's current position.

The [integration test](../tools/harness/test_instance.py) leaves an encrypted request partially transmitted through the first patrol deadline and checks the start, stop and resumed spline. Unit tests cover slot reuse, cell boundaries, visibility transitions, mid-leg re-entry and bounded socket queues. In the Burralis test the keeper stopped at (-8946.602, -133.247), resumed there after the menu closed, left view with the stoked fire and returned at a different waypoint. The fire retained its enlarged scale.

### Population streaming

The [spawn index](../source/retail/world/core/spawner.d) groups the immutable map 0 definitions by home cell and maps creature IDs to source rows. It is built once per server. The scene scans intersecting cells at login, after two yards of horizontal movement, and when terrain changes. It activates homes within 48 horizontal yards. The 24/28-yard visibility thresholds still control client creates and removals. A spawn must have a valid floor and clear standing space when terrain is enabled. Missing tiles defer activation, including when a stationary observer is waiting for a background load.

Once per second the scene retires campfires beyond 64 yards and creatures whose current position and home are both beyond 64 yards. Visible, targeted and engaged creatures remain active. Retiring a creature removes its registry handle and AI. Returning patrols start at home. The scene keeps unexpired deaths separately, including corpse positions, pending drops and the original deadline. Checkpoints merge those records with active deaths in spawn ID order. A returning player sees a corpse until the final five seconds, then no unit until the deadline. Elapsed deadlines restore the live creature at home. These records belong to the selected character.

The [population run](../bin/population-70961.log) crossed (32,48), (32,49) and (31,49). Spawn 20 awarded 200 XP and two Linen Cloth. It retired at its death position and reactivated with the same deadline, then reappeared at (-9133.135, 51.468). Set `RETAIL_TRACE=1` to see activation, retirement, active counts, spawn IDs and deadlines.

## Terrain queries

The [tile loader](../source/retail/world/core/tile.d) looks up each map 0 tile in the installed 70961 WDT (FileDataID 775971). Its MAID table has 64 rows of 64 records, each 32 bytes. The first two IDs select the root and object ADTs. The camp is at column 32, row 48 (778027 and 778028). Each tile covers 1600/3 yards. Increasing X decreases the row and increasing Y decreases the column. A shared edge belongs to the tile with the greater index.

The [map streamer](../source/retail/world/core/stream.d) keeps the original camp tile (32,48) resident. It loads the saved character tile before validating the login position. During play it uses the accepted position to select the closest available neighbor within 80 yards, including diagonal neighbors. Distance is the larger of the X and Y gaps to the tile bounds. One worker reads CASC and builds the geometry and mesh. The world thread joins a finished worker, installs the completed tile, and removes unpinned tiles farther than 128 yards away along either axis. Failed builds are logged and skipped for the rest of the server run. Movement and sight checks reject crossings into unavailable tiles. Set `RETAIL_TRACE=1` to see prefetch, readiness, observer changes and eviction.

For each tile the loader validates the coordinates and size of each MCNK chunk, decodes high or low resolution hole masks and adds each MCVT delta to the chunk's base height. The [terrain query](../source/retail/world/core/terrain.d) interpolates the four triangles around each cell center. Missing terrain or a hole has no walkable floor.

MDDF placements provide translation, rotation and scale for the M2 collision triangles. For each segment, the server first checks the bounds of each placed model. A continuous separating-axis test then sweeps a box 0.36 yards wide from ankle clearance (0.42) to head height (1.78) against candidate triangles. Sight uses a point at 1.1 yards above the feet. This also gates proximity aggro, melee, looting and keeper interactions.

Grounded reports must be within 0.35 yards of the floor. The accepted Z comes from the terrain or a building floor. The server samples at intervals of at most 0.25 yards per horizontal axis and limits uphill and downhill grade to 1.25 with a small rounding allowance. Airborne movement uses the line between reports with 0.18 yards of ground tolerance. Landing must agree with the floor before it can become a checkpoint. These are sandbox tolerances. The model approximates jump arcs. A transition onto or off a building surface allows steps of up to 0.45 yards.

The MODF placements on the camp tile reference seven world models. The loader reads the first GFID group set, skips unreachable groups and antiportals, and takes collision faces from MOPY, MOVI and MOVT. Eight-yard bins narrow each ray and sweep to local triangles. Floor selection takes the highest upward-facing, walkable surface at or above the terrain and at most half a yard above the reference height. This handles the abbey's elevated floor and stairs. The [installed-data test](../tools/harness/terrain_check.d) places the player at (-8905, -161) and checks the hall floor at 81.939 against the terrain at 80.358. The [live test](../bin/abbey-70961.log) ended in the main hall, with the ground checkpoint at 81.939.

### Creature navigation

The [D adapter](../source/retail/world/core/navigation.d) builds a Recast mesh for each tile from terrain triangles, M2 obstacles and WMO groups. Border chunks from neighboring terrain, including the corners, pad the raster so Recast can preserve walkable connections at shared edges. A shared Detour mesh indexes each tile at (63 − column, 63 − row). Adding and removing tiles updates those connections. Holes contribute no terrain faces. Each query first tries a straight walk. When blocked, Detour supplies corners, and the server projects them onto the local floor. It rejects partial or truncated paths, unsafe segments, invalid endpoint connections and hostile routes beyond the home leash. A visible creature sends a new movement spline at each turn. The server maintains a bounded return trail for interrupted chases where a fresh route home is unavailable.

The installed-data test checks both directions across a row and a column boundary. It follows a creature from (-9056.666, -169) to (-9076.666, -169) around an obstacle, removes the southern tile, verifies loss of the route, and checks that loading the tile restores connectivity. It also checks login on the southern tile. The [live crossing](../bin/streaming-70961.log) uses the clear path at Y = -191, where Test and the pursuing raider cross X = -9066.667. In the [live patrol](../bin/stream-patrol-70961.log), Rowan walked the blocked route at Y = -169 in both directions. Each crossing took three legs (3.35, 0.80 and 4.10 seconds outbound) with turns near (-9064.801, -167.200) and (-9066.667, -167.203).

A raider needs sight to acquire a player or deal melee damage. An engaged raider can continue pursuit after losing sight. In the [navigation test](../bin/navigation-70961.log), spawn 7 started at (-8957.25, -115) with Test at (-8957.25, -121). Test stepped left past the end of the fence, then moved back behind it. The raider followed around the post near (-8959.73, -119.2) and returned around the same post after combat.

The [Burralis walk](../bin/terrain-70961.log) covered 37 movement reports with no corrections. For the [fence test](../bin/terrain-combat-70961.log), Test started at (-8957.25, -121) and spawn 7 at (-8957.25, -117). The server rejected the first melee request. Once Test moved past the fence end, the raider pursued and the fight awarded 200 XP.

## Movement and world objects

The [movement reader](../source/retail/protocol/movement.d) verifies the player GUID, finite coordinates, supported on-foot extensions and exact packet length. The instance accepts starts, stops, strafing, turning, mode changes, heartbeats, jumps and landings. Malformed or unsupported movement payloads close the session. Client ticks order reports across 32-bit wraparound.

The [server tracker](../source/retail/world/session/movement.d) owns the accepted position and facing. It checks the reported displacement against elapsed monotonic server time and the previous movement state. Forward running and strafing allow 7 yards per second, backward running 4.5 and walking 2.5. Credit covers up to two seconds between reports. A rolling 1.5-yard tolerance absorbs timing jitter. Stopping in the air preserves takeoff speed until landing. Vertical travel uses a slope and fall allowance and a 2.2-yard rise limit while airborne.

A stale report leaves the position alone. An excessive displacement sends a same-map correction to the last accepted ground position. The server ignores further movement until a matching correction acknowledgment arrives. The [two-socket tests](../tools/harness/test_instance.py) verify the correction ID, coordinates, ignored reports and rejection of an old acknowledgment. With the optional terrain build, a blocked move or a bad landing uses this same correction path.

[createCampfire](../source/retail/protocol/objects.d) sends a separate 178-byte UPDATE_OBJECT body after world initialization. Its game object GUID, stationary position and public game object fields are independent of Test. The position on map 0 is (-8944.95, -130.493, 82.546). The Z value came from standing at the landmark on the installed client.

In the 70961 Burralis regression run, Test ran past the blue campfire, backed up, strafed, turned, walked and jumped twice. The server accepted all 33 movement reports without issuing a correction, including both midair key releases. The opt-in demo still produced exactly two field updates.

## Creature templates and behavior

The [catalog](../source/retail/creatures.d) separates client query data keyed by entry from individual spawns. The GUID includes the realm and entry in the high word and the spawn ID in the low word. Both guards use the same name, stats and appearance. Selection, visibility and movement use full GUIDs.

| Entry | Spawn ID | Name | Behavior |
| --- | --- | --- | --- |
| 900001 | 3 | Rowan Ashford | Patrol with a dialogue pause |
| 900002 | 4, 5, 12, 16, 18 | Valley Watch | Step toward a visitor, then return to the post |
| 900003 | 6 | Ellis Reed | Wander within 1.8 yards of home |
| 900005 | 7–11, 14, 15, 20, 21 | Briar Hollow Raider | Independent pursuit and melee, faction 14 |
| 900006 | 13, 17, 19 | Valley Pathfinder | Patrol at post 17, wander at the other two |

Each [brain](../source/retail/world/core/brain.d) runs on the same 20 Hz clock and owns its movement timer and destination. The sentries measure distance from their respective posts. Between two and six yards they take a single approach toward the player's accepted position, leaving about two yards of space. After the visitor moves eight yards away the sentry walks home. The scout waits seven seconds, then chooses destinations around home with a generator seeded by spawn ID and pauses for two to four seconds between walks. Movement follows straight segments. The terrain build projects each tick and both spline endpoints onto the local floor. The lightweight fixture uses authored heights.

The earlier four-creature Burralis 70961 test selected both guards independently, triggered both approaches and returns, and selected Ellis. Ellis started two walks while Rowan's menu was open. Backing away cleared a guard target and hid all five objects. Re-entry sent a 900 ms partial leg for Rowan and retained the enlarged fire.

## Melee combat

Attack (6603) takes a packed victim GUID. The [scene](../source/retail/world/core/scene.d) checks the map is loaded, the player is alive and the target is a visible, living hostile outside its return phase. Switching targets cancels the previous attack and preserves the player's single 40-tick swing timer. A distant target can be selected before entering melee range.

Each [hostile actor](../source/retail/world/core/combat.d) has an independent threat list, swing clock, health, movement destination, drop and respawn deadline. Only the local player generates threat in this private scene. Initial proximity gives one point, damage adds its actual amount and a higher score takes priority. Combat stays active until the last opponent leaves or dies.

| Phase | Behavior |
| --- | --- |
| Idle | Detect the player at the spawn's configured radius, adjusted by one yard per level difference with a five-yard minimum and a cap inside the leash. |
| Pursuit | Approach at 4.5 yards per second. Replan at most four times a second and aim to stop three yards away. |
| Melee | Attacks use accepted 3D positions and a five-yard reach. Each raider has 40 HP and deals 16 damage before armor. An unarmed player deals 10. |
| Evade | Leaving the visibility set, player death or exceeding the home leash clears threat. The raider heals and returns at seven yards per second. |
| Corpse | Award XP and roll loot once at the lethal hit. Keep the corpse at its death location for 15 seconds by default. |
| Hidden | Remove the creature for the last five seconds of its timer. Restore it at its original spawn. |

The player regenerates 10 HP per second after four seconds out of combat and revives in place five seconds after death. A respawning enemy waits until the player leaves its detection radius or explicitly starts another attack. The [packet writer](../source/retail/protocol/combat.d) sends individual start, stop, damage and vital updates. Pursuit and return use the same spline packets as friendly patrols. With terrain enabled, a failed route ends the chase.

The [Burralis trace](../bin/hostiles-70961.log) records the central raider chasing Test and evading, two simultaneous attackers, automatic player revival and one kill for each of the five spawn IDs. Spawns 7 and 9 each yielded two Linen Cloth. Spawn 9 continued attacking after spawn 7 died. The [database test](../tools/harness/database_check.py) restores two corpses, checks their positions and rejects requests for a previous loot window.

## Loot and XP

The [reward logic](../source/retail/rewards.d) rolls once at the transition from positive enemy health to zero. The server sends XP gain and, on promotion, level-up messages alongside changed active player and unit fields. The sandbox starts at 400 XP for level 2 and adds 100 to the cost for each subsequent level. Excess XP carries forward until level 90. Level increases give no additional stats, spells or talents yet.

The [item and loot messages](../source/retail/protocol/rewards.d) expose one normal item on a lootable corpse. Opening and collecting both require the correct visible corpse within five yards of a living player. The server issues a new loot GUID for each opening and accepts only slot zero from that window. Closing, walking away, expiry or a successful claim invalidates the GUID. A full backpack leaves the drop on the corpse.

The backpack uses absolute slots 35–50. The server fills existing stacks first and stages all new stacks before accepting the transfer. Each new item gets an owner-only CREATE before the player references its GUID. Stack counts and slot moves use VALUES updates. Manual stack splitting, extra bags, vendors and currency drops remain outside the test.

## Equipment and consumables

Rowan's third interaction refills a [kit](../source/retail/rewards.d) with two pieces of gear, two potions and two portions of jerky. Changes use the same item CREATE, VALUES and receipt messages as corpse loot. The server validates both ends of a swap. It supports auto-equip by backpack position, equip by item GUID, backpack auto-store and explicit swaps. Equipment changes are blocked in combat.

The player projection sends owner inventory GUIDs and public appearance records for slots 4 and 15. Each changed visual item has an 11-bit nested mask and two appearance flags. Character selection uses the base display ID. The player model uses the modified appearance ID. The server recomputes bonuses from the equipped items on each change and on login. A hit deals 10 plus bonus Strength and item damage. Armor reduces incoming damage one point per point, down to a minimum of one.

[Item use](../source/retail/protocol/gear.d) supports simple self-use casts. The server checks slot, item GUID, spell, target, combat state, health, cooldown and recent cast IDs. It sends a spell preparation and completion for successful uses. The last use removes the inventory reference and destroys the stack. Jerky is an instant out-of-combat heal with a one-second delay between uses. The potion cooldown lasts five minutes and returns in spell history on login. Other spells, water and equipment slots are unsupported.

In the [Burralis test](../bin/gear-70961.log), the raider dealt 12 per swing and took two hits of 20. A potion raised health from 64 to 94. Two servings of jerky raised it from 46 to 86. The [restored character](../bin/gear-restored-70961.png) retained both equipped items, Strength 12, Armor 4 and the remaining potion cooldown.

## Camp keeper and interaction

[Rowan Ashford](../source/retail/protocol/keeper.d) uses a local creature entry (900001), an independent map-0 creature GUID and a 759-byte CREATE body. The public unit writer skips fields marked `@RestrictedUnitField` in the same schema used for the active player. An instance creature query supplies Rowan's name, title and appearance. Unknown entries receive a negative response.

[Instance state](../source/retail/world/session/instance.d) tracks the target in the player's unit fields and sends a sparse VALUES update for target changes. It accepts Test, any visible creature or an empty selection. Only Rowan has the gossip flag and a valid menu. A menu request uses the NPC GUID directly. The server checks the three-dimensional distance from the last accepted player position at both open and selection. Leaving the five-yard radius or closing the interaction invalidates the menu. Each opening gets a new ID and a choice consumes that ID.

The first choice changes the existing campfire's scale between 1.83 and 2.85 using a public ObjectData VALUES block. Goodbye leaves it unchanged. The [two-socket tests](../tools/harness/test_instance.py) check the GUIDs, query results, target changes, scale bytes, stale selections, replay, explicit close and distance checks. In the 70961 Burralis run the client showed Rowan's name and portrait, both menu labels and both fire sizes. The client also displayed its own distance warning before sending an out-of-range request.

## Generated create fields

[writeCreate](../source/retail/protocol/fields/generator.d) specializes a D writer for each record, using declaration order and ignoring compiler alignment. The [build schema](../source/retail/protocol/fields/v70961.d) describes the owner and party view of a single active player. [initialFields](../source/retail/protocol/self.d) supplies the test character's values. Change defaults there and change serialization order in the schema. The build number is checked at compile time.

The [layout inspector](../tools/update_fields.d) reports actual serialized lengths for this character. Offsets start after the six visibility and fragment bytes. Other names and nonempty GUIDs can move later fields.

| Record | Start | Bytes |
| --- | ---: | ---: |
| ObjectData | 0 | 12 |
| UnitData | 12 | 879 |
| PlayerData | 891 | 13,400 |
| ActivePlayerData | 14,291 | 5,616 |

- Mark nested structs with `@WireRecord`. Use fixed arrays of records for interleaved fields. Initialize floats explicitly to avoid D's default NaN.
- Scalars use little-endian order. Packed GUIDs have a two-byte presence mask. Each `Bits` group is MSB-first and ends at a byte boundary. `SizedName` counts UTF-8 bytes and includes the absent flags before alignment.
- `EmptyList`, `ZeroBits` and `EmptyCString24` represent absent data only. Use `Collection!T` for supported dynamic lists. Supported views are the active player, public unit and stationary game object.

The previous writer reserved four excess bytes for the empty outfit name. The player name and outfit name now have independent lengths. Compared with the old packet at fixed movement time, the only differences were the two updated length prefixes and removal of four zero bytes. The values section is now 19,913 bytes including the fragment header. The complete update body is 20,111 bytes for Test.

The [Burralis run](../bin/generated-fields-70961.log) recorded this size, both encryption acknowledgments, map 0 loading completion, walking, stopping and pings on both sockets. The [screenshot](../bin/generated-fields-70961.png) shows Northshire Valley. The independent Python harness checks the entire values section by SHA-256 as well as key fields. D tests vary the name, quest entry and packed GUID to verify that subsequent fields shift correctly.

## Incremental updates and dynamic collections

The [70961 schema](../source/retail/protocol/fields/v70961.d) declares 27 typed collections across UnitData, PlayerData and ActivePlayerData. Each `Collection!T.replace` copies up to 4,096 entries into an immutable snapshot. During CREATE the declaration emits a 32-bit count. The record's `CollectionData` marker emits the corresponding elements in declaration order. The entire packet must fit the 64 KiB frame limit including its opcode.

For VALUES, [changedFields](../source/retail/protocol/fields/delta.d) compares the new snapshot with the last one sent. Each `@Projection` supplies a group ID and mask width. Each `@Change` supplies a parent bit and a field bit or first array bit. The writer emits only dirty groups and their changed values. For collections it writes the new length, one change bit per remaining entry and only the changed elements. A zero length clears the list. Fixed arrays with interleaved columns are emitted in row order.

[FieldSession](../source/retail/world/session/instance.d) advances the baseline after a successful send. Identical snapshots produce no packet. Unsupported edits such as player names and nested quest log changes raise an error. Complex lists marked `EmptyList` must stay empty.

The [opt-in demo](../README.md#try-incremental-updates) sent a 20,127-byte CREATE with one title word and two completed daily quest IDs. The first 76-byte VALUES appended one title word, reduced the quest list to one ID and changed health and XP. The second 63-byte VALUES restored both stats and cleared both lists. A third walk produced no update. Sizes exclude the opcode and frame header.

The [two-socket test](../tools/harness/test_instance.py) checks the initial counts and payloads, both complete VALUES bodies and the subsequent ping. The [Burralis trace](../bin/fields-demo-70961.log) records the same sequence. The UI showed [both titles and XP](../bin/fields-titles-70961.png) followed by [empty titles and zero XP](../bin/fields-cleared-70961.png). The daily quest IDs were checked on the wire only.

## What remains

The scene supports one active character. The database seeds ten friendly creatures, nine hostile raiders and four campfires. The in-memory fixture contains the original nine creatures and one fire. In-world traffic for unimplemented services is discarded after frame authentication. Only the terrain build provides pathfinding. Only the keeper menu changes the fire. The in-memory fixture starts fresh at each login. MariaDB mode restores the selected character at the saved ground position.
