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
4. On join, the account server registers the client and server secrets with the world server through a private Unix socket. The client receives the loopback endpoint, server secret and an opaque 32-byte join ticket. The world server keeps one pending ticket in memory. A new join replaces it, and it expires after 30 seconds.
5. The world socket exchanges V2 greetings and a fresh challenge. The world server validates the realm, join ticket and challenge proof, then consumes the ticket. The client checks the Ed25519ctx signature on the encryption request with the local public key and sends an empty acknowledgment. Both directions start AES-256-GCM at sequence 2 with 12-byte tags. The first two plaintext frames in each direction already advanced the counters.
6. The server sends authentication success, UTC time zones, feature flags, cache version, hotfix availability, account data timestamps, tutorial flags and account connection status. Character enumeration returns either an empty roster or Test at level 1. The client checks the roster against the count from discovery.

The tests cover expiration, replay, supersession, malformed input, wrong credentials and build, incorrect proofs, skipping the acknowledgment, tampering and resetting packet counters. They also verify a fresh login after disconnect. Session continuation remains untested.

## World login comparison between 70961 and 71423

Run `python3 tools/compare_auth.py --fetch` to download three public WowPacketParser files at the pinned revision into `.dub`. Subsequent runs can omit `--fetch`. The check resolves the [build mapping](https://github.com/TrinityCore/WowPacketParser/blob/15fa1e0df97af299774dc9e8b481a808b0c1f75a/WowPacketParser/Enums/Version/Opcodes.cs) and compares the 42 D constants to their named messages. It does not read client data or authentication material.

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
3. Resume the instance, verify map 0, send character account times and features over the realm socket, then send the clock, bind point, talents, empty spell and currency lists, world settings, active mover, self update and initial world states on the instance.
4. The owner also sees their own party fields even when solo. The generated player layout includes 175 empty quest records, empty collections and a nine-bit name header.
5. The client acknowledged the clock, identified Test as its active mover, finished movement initialization and hid the loading screen. The first run also produced forward, heartbeat and stop packets during a short walk.

Run `tools/harness/check.sh` for the independent two-socket tests. They cover invalid routes and proofs, empty or wrong characters, packet order, self update layout and pings on both channels. The interactive test additionally checks rendering.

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
- `EmptyList`, `ZeroBits` and `EmptyCString24` represent absent data only. Use `Collection!T` for supported dynamic lists. Other visibility combinations are outside this schema.

The previous writer reserved four excess bytes for the empty outfit name. The player name and outfit name now have independent lengths. Compared with the old packet at fixed movement time, the only differences were the two updated length prefixes and removal of four zero bytes. The values section is now 19,913 bytes including the fragment header. The complete update body is 20,111 bytes for Test.

The [Burralis run](../bin/generated-fields-70961.log) recorded this size, both encryption acknowledgments, map 0 loading completion, walking, stopping and pings on both sockets. The [screenshot](../bin/generated-fields-70961.png) shows Northshire Valley. The independent Python harness checks the entire values section by SHA-256 as well as key fields. D tests vary the name, quest entry and packed GUID to verify that subsequent fields shift correctly.

## Incremental updates and dynamic collections

The [70961 schema](../source/retail/protocol/fields/v70961.d) declares 27 typed collections across UnitData, PlayerData and ActivePlayerData. Each `Collection!T.replace` copies up to 4,096 entries into an immutable snapshot. During CREATE the declaration emits a 32-bit count. The record's `CollectionData` marker emits the corresponding elements in declaration order. The entire packet must fit the 64 KiB frame limit including its opcode.

For VALUES, [changedFields](../source/retail/protocol/fields/delta.d) compares the new snapshot with the last one sent. Each `@Projection` supplies a group ID and mask width. Each `@Change` supplies a parent bit and a field bit or first array bit. The writer emits only dirty groups and their changed values. For collections it writes the new length, one change bit per remaining entry and only the changed elements. A zero length clears the list. Fixed arrays with interleaved columns are emitted in row order.

[FieldSession](../source/retail/world/session/instance.d) advances the baseline after a successful send. Identical snapshots produce no packet. Unsupported edits such as player names and nested quest log changes raise an error. Complex lists marked `EmptyList` must stay empty.

The [opt-in demo](../README.md#try-incremental-updates) sent a 20,127-byte CREATE with one title word and two completed daily quest IDs. The first 76-byte VALUES appended one title word, reduced the quest list to one ID and changed health and XP. The second 63-byte VALUES restored both stats and cleared both lists. A third walk produced no update. Sizes exclude the opcode and frame header.

The [two-socket test](../tools/harness/test_instance.py) checks the initial counts and payloads, both complete VALUES bodies and the subsequent ping. The [Burralis trace](../bin/fields-demo-70961.log) records the same sequence. The UI showed [both titles and XP](../bin/fields-titles-70961.png) followed by [empty titles and zero XP](../bin/fields-cleared-70961.png). The daily quest IDs were checked on the wire only.

## What remains

Only the local test character exists. In-world traffic for unimplemented services is discarded after frame authentication. Movement is not simulated or persisted. Re-entering starts a fresh session at the spawn position. Empty accounts remain a headless roster test.
