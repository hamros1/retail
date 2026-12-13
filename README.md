# Retail sandbox for 12.1.5.70961

**Enter World works on the installed 12.1.5.70961 client through Burralis 1.6.1.224.** Test, the level 1 human warrior, spawns in Northshire Valley on map 0. [In-world screenshot](bin/world-entry-70961.png) · [Filtered trace](bin/world-entry-70961.log) · [Character selection](bin/character-selection-70961.png).

This is a single-player world simulation. A blue campfire stands ahead and to the left of Test. The server tracks movement on foot and corrects out-of-bounds travel. MariaDB mode saves the last accepted ground position and facing. The in-memory fixture starts fresh each time. The camp has four friendly creatures. Rowan Ashford, the camp keeper, offers a short interaction. Five Briar Hollow Raiders guard the trail beyond camp. Defeating the raider awards XP and opens a chance to loot supplies. MariaDB saves level, XP, inventory, equipment and the potion cooldown between sessions. Quests are still unimplemented.

## Play with persistence

Run these commands from this workstation to resume the saved character.

```sh
cd /home/hampus/retail
tools/database.py start
RETAIL_BUILD_PROFILE="$HOME/.config/retail-sandbox/trinitycore-70961.json" tools/database.py run tools/probe.sh --burralis
```

The [database helper](tools/database.py) starts a separate MariaDB instance with networking disabled. It keeps the databases under `~/.local/share/retail-sandbox/mariadb`. The first run seeds Test and the camp. Running `start` again checks migrations and preserves existing rows. Use `tools/database.py stop` after closing the client to shut down this instance.

[Saved position](bin/persistence-saved-70961.png) · [After a full restart](bin/persistence-restored-70961.png) · [Database setup and tests](docs/DATABASE.md)

## Reproduce Enter World with a fresh in-memory character

```sh
cd /home/hampus/retail
RETAIL_BUILD_PROFILE="$HOME/.config/retail-sandbox/trinitycore-70961.json" tools/probe.sh --burralis
```

This opt-in profile contains public development material from the pinned TrinityCore revision. It is stored outside the project with owner-only permissions. Use it only for isolated tests. The launcher asks for its own agreements. The successful run declined both optional external connections. Let the harness enter its disposable credentials, then double-click **Sandbox**, select **Test** and click **Enter World**. The first run may show a movement keybinding prompt. Do not enter real account details. Close the window to end the session.

The headless client uses the sandbox's own build and signing material. It can complete the world handshake and read an encrypted roster with Test at level 1 or an empty account.

## Get gear and supplies

1. Approach **Rowan Ashford** near the blue campfire. Right-click him and choose **May I have some gear and supplies?** Keep four slots free for your first kit.
2. Open the backpack with **B**. Right-click the Worn Shortsword and Flimsy Chain Vest. Press **C** to check your gear, Strength and Armor. To unequip, click an equipped item and then an empty backpack slot.
3. Right-click a Minor Healing Potion while injured to recover up to 30 HP, even during combat. It has a five-minute cooldown. Tough Jerky heals up to 20 HP outside combat. Return to Rowan to replace used supplies.

| Equipped | Strength | Armor | Damage dealt per hit | Damage taken per hit |
| --- | ---: | ---: | ---: | ---: |
| Neither | 10 | 0 | 10 | 16 |
| Shortsword | 12 | 0 | 20 | 16 |
| Vest | 10 | 4 | 10 | 12 |
| Both | 12 | 4 | 20 | 12 |

These are sandbox values. The client uses its own tooltip data, so individual item tooltips may show different numbers. Gear changes require leaving combat. Only chest and main-hand equipment and these two consumables are supported.

[Rowan's menu](bin/supplies-70961.png) · [Character selection](bin/gear-roster-70961.png) · [Equipped after restart](bin/gear-restored-70961.png) · [Combat and healing trace](bin/gear-70961.log)

## Fight the Briar Hollow Raiders

1. From the original spawn position, face the trail between the two guards. Right-click the central **Briar Hollow Raider**. Tab can select a different enemy farther away.
2. Hold **W** for about one second and stop. At level 1, the raider notices you at eight yards and closes the distance. Within five yards, each side swings every two seconds. The raider takes four hits to defeat unarmed or two with the shortsword.
3. Right-click the corpse within 15 seconds and click **Linen Cloth**. Press **B** to open the backpack. Move the stack to another slot by clicking the item and then the destination.
4. The raider returns five seconds after the corpse disappears. Start another attack. With the default rewards, the second kill gets a fresh Test to level 2. Loot again to increase the same stack to four. Back away before quitting if you want to avoid combat on login.

[Open loot window](bin/loot-70961.png) · [Level 2 and stacked cloth](bin/rewards-70961.png) · [Backpack after restart](bin/rewards-relogin-70961.png) · [Import items and tune rewards](docs/DATABASE.md#items-and-rewards)

To pull two enemies at once, equip Rowan's supplies and walk between the central raider and a flanking raider. Right-click one, then the other after the first falls. Each corpse has its own loot window and timer. Defeating all five with the default rewards takes a new character to level 3 with 100 XP.

[Two simultaneous attackers](bin/double-pull-70961.png) · [One raider still fighting](bin/solo-left-70961.png) · [Two lootable corpses](bin/two-corpses-70961.png) · [Fifth kill](bin/five-kills-70961.png) · [Filtered trace](bin/hostiles-70961.log)

To disengage, retreat more than 13 yards from each attacker's starting position. The raiders return home and recover full HP. With terrain enabled, engaged raiders can follow you around a corner. They evade when no safe route is available. To test player death, stay in range and type `/stopattack`. The raider continues attacking. Leave the death prompt alone and Test will revive in place after five seconds. After either respawn, attack again or leave the detection radius and return to restart combat.

[Live melee](bin/combat-melee-70961.png) · [Player defeat](bin/combat-defeat-70961.png) · [Automatic revival](bin/combat-revive-70961.png) · [Filtered trace](bin/combat-70961.log) · [Combat rules](docs/PROTOCOL.md#melee-combat)

## Talk to Rowan Ashford

Enter World and look for **Rowan Ashford** patrolling near the blue campfire. Right-click Rowan during a walk. Rowan stops while the menu is open and resumes the same leg one second after it closes. Choose **Could you stoke the fire?** to enlarge the fire. Speak to Rowan again and choose **Let the fire die down.** to restore its original size. **Goodbye** closes the menu without changing the fire.

Press **Escape** to clear the target. Step back several yards and try again. Rowan can still be targeted from a distance, but the server requires Test to be within five yards to use the menu. The fire resets on the next login. No demo flag is required.

## Meet the guards and scout

The two **Valley Watch** guards share a creature template. Click each one to switch targets. Starting at the login position, hold **W** for about 0.9 seconds, then stop. Each guard steps toward you when you come within six yards of their post. Hold **S** for about 1.4 seconds to back away. The guards return when you are eight yards from their respective posts.

**Ellis Reed** wanders to the left of the campfire, even when Rowan is talking. Zoom out a couple of steps to keep Ellis in view. If the names are hidden, type `/console UnitNameNPC 1` in the test client.

## Check patrols and visibility

Stand still for about 15 seconds to see Rowan complete a three-waypoint circuit. Stoke the fire, face the original direction and hold **S** for about 6.5 seconds. The target clears and all nine creatures and the fire disappear. Hold **W** for about four seconds to return. The fire should still be enlarged and Rowan should have kept patrolling.

The [world loop](docs/PROTOCOL.md#world-loop-and-visibility) runs at 20 Hz. The visibility distances are intentionally short for this local test. Objects appear within 24 yards and disappear beyond 28 yards.

## Explore the trail

The [MariaDB trail migration](sql/world/0005-trail.sql) adds ten creatures and three campfires to the original camp. It applies the next time the managed database starts. The in-memory fixture keeps the original nine creatures and one fire.

Follow the trail southwest from the camp at (-8950, -132) toward (-9010, -80). You’ll pass a guarded post and two raiders. Continue toward (-9074, -10) to find a patrolling Valley Pathfinder and the next blue fire. The outlaws near (-9133, 51) respawn after 45 seconds. Each fire has its own identity. Rowan controls only the original fire.

In the [Burralis population test](bin/population-70961.log) the character started near the second post at (-9062.425, -19.243) facing 2.356 radians. The walk covered three tiles with 94 accepted movement reports and no corrections. After looting the first outlaw, Test backed away over 64 yards and returned. The server restored the same deadline and spawned one live raider at home. A [fresh client session](bin/population-relogin-70961.log) restored the saved location, two Linen Cloth and the live raider.

[Trail patrol](bin/population-path-70961.png) · [Outlaw encounter](bin/population-combat-70961.png) · [Loot](bin/population-loot-70961.png) · [Backpack and raider after reconnect](bin/population-relogin-70961.png)

## Terrain, building collision and navigation

The terrain build needs Make, a C++ compiler and the same static CascLib archive as the DB2 tool. It builds the included Recast and Detour sources on first use. The Burralis probe enables the terrain build automatically when it finds `libcasc.a` at `$HOME/retail-to-wrath/.deps/libcasc.a` or at `CASC_LIBRARY`. Use `RETAIL_TERRAIN=1` to require it or `RETAIL_TERRAIN=0` for the lightweight fixture. The terrain build reads the installed 70961 client through the probe's private archive view. The server keeps the terrain and static collision data in memory.

```sh
tools/harness/terrain_check.sh
RETAIL_TERRAIN=1 RETAIL_BUILD_PROFILE="$HOME/.config/retail-sandbox/trinitycore-70961.json" tools/database.py run tools/probe.sh --burralis
```

Look for `Terrain map=0 tile=32,48 chunks=256 solids=564 groups=39 navmesh=ready` in the probe log. To use the server outside the probe, run `tools/build-terrain.sh` and set `RETAIL_TERRAIN_ROOT` to the directory containing the client's `.build.info` when starting the server. An ordinary `dub build -c worldserver` keeps the original dependency-free movement fixture.

In the fresh camp, face the wooden fence to the left of the starting position. Run toward it and jump on the way. The ground rises from about 82.63 to 83.16 yards. The [installed-data check](tools/harness/terrain_check.d) tries a direct crossing and verifies that the server keeps the last safe position. In a separate disposable database test, a raider four yards away could not engage across the fence. Walking around the end allowed combat.

[At the fence](bin/terrain-fence-70961.png) · [Blocked attack](bin/terrain-blocked-70961.png) · [Clear approach](bin/terrain-clear-70961.png) · [Combat log](bin/terrain-combat-70961.log)

In the live [navigation test](bin/navigation-70961.log), Test stepped past the fence end to draw a raider, then moved back behind the fence. The raider [rounded the end](bin/nav-after-70961.png), [reached Test](bin/nav-around-70961.png) and followed five legs back home after Test died. A second [Burralis run](bin/abbey-70961.log) crossed the [Northshire Abbey doorway](bin/abbey-corridor-70961.png) from the main hall to the road and back, with 39 accepted movement reports and no corrections.

The server streams map 0 from the local installation. It loads the original camp tile at startup and prepares the saved position at login. When the character gets within 80 yards of another tile, a background worker builds its terrain, collision and navigation data. Once the character is more than 128 yards away, the server can unload that tile. Only the original camp tile stays loaded permanently. Spawn definitions and waypoints no longer keep distant terrain resident. Walking into a missing or unfinished tile sends the player back to the last safe position.

In the [Burralis crossing test](bin/streaming-70961.log), Test [started on (32,48)](bin/stream-before-70961.png), [ran onto (32,49)](bin/stream-cross-70961.png) and returned. The [raider followed](bin/stream-chase-70961.png) and reached melee range. The server accepted 19 movement reports without correction. In a [second run](bin/stream-patrol-70961.log), Test logged in on (32,49) and watched Rowan [round an obstacle](bin/stream-turn-70961.png), [cross the boundary](bin/stream-rowan-70961.png) and walk back. Both tests used temporary positions in a disposable database.

The collision model includes static M2 obstacles and WMO building groups. Water, dynamic game objects, top surfaces of M2 props and embedded WMO decorations are outside this model. Floor selection uses the current height as a reference and can miss underground areas and complex overlapping floors. See [terrain queries](docs/PROTOCOL.md#terrain-queries) for details.

## Check movement and the campfire

Walk past the stationary campfire, turn around and return. For the jumping regression check, hold **W**, press **Space**, then release **W** before landing. Test should keep moving through the jump without snapping back. The fire has no collision or damage effects.

The probe prints the accepted coordinates and facing in the server log on exit. See [movement and world objects](docs/PROTOCOL.md#movement-and-world-objects) for the limits of the on-foot model.

## Try incremental updates

Run the isolated demo and enter the world as Test using the steps above.

```sh
cd /home/hampus/retail
RETAIL_FIELD_DEMO=1 RETAIL_BUILD_PROFILE="$HOME/.config/retail-sandbox/trinitycore-70961.json" tools/probe.sh --burralis
```

Open the character panel (**C**) and choose **Titles**. Start walking forward twice, releasing **W** between walks. The probe checks for both updates when you close the game.

| When | Health | XP | Titles |
| --- | --- | --- | --- |
| [Spawn](bin/fields-baseline-70961.png) | 100/100 | 0/400 | Private |
| [First walk](bin/fields-titles-70961.png) | 60/100 | 100/400 | Private and Grand Master Alchemist |
| [Second walk](bin/fields-cleared-70961.png) | 100/100 | 0/400 | None |

Further walks have no effect. The [trace](bin/fields-demo-70961.log) also shows the completed daily quest list shrinking and clearing. All changes are local to the session. Omit `RETAIL_FIELD_DEMO` for normal movement and an empty starting title list.

## Inspect the generated update fields

D generates the self-create and incremental writers at compile time from the [70961 schema](source/retail/protocol/fields/v70961.d). Normal builds include it automatically. Run either command from the project root to inspect the default spawn.

```sh
rdmd -Isource tools/update_fields.d
rdmd -Isource tools/update_fields.d --fields
```

The [layout notes](docs/PROTOCOL.md#generated-create-fields) explain the supported field types and limits. [Burralis screenshot](bin/generated-fields-70961.png) · [Generated packet trace](bin/generated-fields-70961.log)

## Test realm selection with a generated identity

```sh
cd /home/hampus/retail
tools/probe.sh --interactive
```

This opens the installed build in a separate Xephyr window and signs in to the local D account server. Let the test fill the form. **Do not enter your Battle.net credentials.** Once Realm Selection appears, the window stays open for up to ten minutes. Close the window to end the session. The terminal prints the world authentication stages if you select Sandbox. With the default random build key the proof fails. Closing after an unsuccessful join exits nonzero.

Interactive mode needs X11, Xephyr, xauth and mcookie in addition to the probe dependencies. It exposes only the nested display to the test environment. The temporary Wine prefix, test identity and network are private to the run. To use a compatible local build profile, set `RETAIL_BUILD_PROFILE` as described below.

## Burralis launcher test

Run `tools/probe.sh --burralis` from the project directory. This selects the interactive display and uses Wine's Windows 10 profile inside the disposable prefix. The launcher asks for its own agreements and optional network preferences. Only loopback is available. The launcher and game files in the installed prefix are left alone.

The launcher must be installed locally as `.dub/burralis/Burralis Game Launcher.exe`. The probe verifies the [publisher's SHA-256 for version 1.6.1.224](https://burralis.io/downloads/) on the temporary copy before starting it. The launcher is supplied separately and [uses an existing game installation](https://burralis.io/usage/).

**Observed on 12.1.5.70961** — Burralis detected the build and launched WoW. Both optional external connections were declined. The launcher can return zero before the game reaches login, so the probe monitors the private Wine session and verifies the realm window and server events. [Realm Selection through Burralis](bin/realm-selection-70961.png)

The previous 12.1.7.71423 source, tools and documentation were saved locally under `.dub/71423/probe/`. That snapshot uses the original installation and shares the cached dependencies. Its launcher did not reach login through Burralis.

## Reproduce the realm screen

```sh
cd /home/hampus/retail
tools/probe.sh
```

The check uses an isolated Wine prefix and virtual display. It signs in once with a fresh local code, verifies the server's authentication and realm-list events, and checks for the realm dialog and first row on screen. On success it saves [the realm selection screenshot](bin/realm-selection-70961.png) and closes the temporary environment.

Use `tools/probe.sh --empty` to advertise zero characters. The probe checks the gold realm name and blank character count and saves a [separate screenshot](bin/realm-selection-70961-empty.png). The default account advertises one character.

Run `RETAIL_TRY_JOIN=1 tools/probe.sh` to also select Sandbox. The diagnostic checks the issued ticket, world handshake and proof rejection in sequence, and verifies that the game returns to the login form. The 70961 client log did not contain the structured join result seen on 71423. With a generated build key the expected rejection counts as a successful diagnostic. It does not indicate a successful world login.

The installed client identifies itself as **12.1.5.70961 Win/x64/WoW**. The server checks all four fields. The [TrinityCore 70961 update](https://github.com/TrinityCore/TrinityCore/commit/c4192c00729bfb1edf9d68dcb88e0a33b4c53e33) supplied the matching entry for the test. The local profile is not bundled. To test a local profile, use `RETAIL_TRY_JOIN=1 RETAIL_BUILD_PROFILE=/path/to/build.json tools/probe.sh`. The file must contain one JSON object with `version` set to `"12.1.5.70961"`, `platform` to `"Win"`, `arch` to `"x64"`, `type` to `"WoW"` and `key` to the 32 hexadecimal digits of the build authentication key. The CASC metadata identifies content and should not be used for this field.

With a supplied profile, rejection exits nonzero. The interactive probe reports login progress through dismissal of the loading screen. A sent roster still needs visual confirmation. The optional `signing_seed` field holds a 32-byte development seed as 64 hex digits. Omitting it generates a fresh Ed25519 signer, which was useful for the negative test. Use only disposable test material for the local sandbox. A published emulator signer cannot establish a private server identity. See [world authentication tests](docs/PROTOCOL.md#world-authentication-tests).

## Run the demo

On Linux, use DMD, DUB, OpenSSL 3 development files, `libsodium.so.23`, and Python 3.11+ with `cryptography` 40+ and `PyNaCl`. The harness starts the D world, account and HTTPS services in a private temporary directory under `/dev/shm`. This demo needs no database, game data or dmangos service.

```sh
cd /home/hampus/retail
tools/demo.sh
tools/demo.sh --empty
```

Each command builds both servers, generates fresh credentials, starts them on ephemeral loopback ports and runs one session. On success the last line shows `Sandbox · 12.1.5.70961 · Test, level 1` or `Sandbox · 12.1.5.70961 · empty character list`. The harness stops the servers and removes temporary files on exit.

## Check against the installed client

These two checks serve different purposes.

```sh
game="$HOME/Games/WoW-12.1.5.70961"
tools/demo.sh --client "$game"
tools/probe.sh "$game"
```

- `demo.sh --client` loads the executable's protobuf descriptors into memory using Python protobuf (tested with 4.21). The Python client performs SRP login, checks the account service responses, joins the realm and reads the encrypted roster. Add `--empty` to test an empty account.
- `probe.sh` launches a temporary copy of Wow.exe with a fresh local identity. Its network has only loopback. The optional argument is the game root. The default matches the path above.

The probe uses the Lutris dw-proton runner and its bundled DXVK. Set `RETAIL_WINE_ROOT` to the runner's `files` directory if needed. Linux dependencies include Bubblewrap, unprivileged user namespaces, FUSE, python3-fusepy, Pillow with XCB, Xvfb, xdotool, OpenSSL and a working Vulkan driver. On this workstation the optional Xvfb, xdotool, libxdo3 and fusepy files are unpacked under `.dub/probe-deps`. A fresh checkout needs those dependencies. Allow about 2 GB of temporary space. The probe checks for the English login screen on a 1280×720 virtual display before typing. It reads English log messages for this build.

The test maps `realm.test` to loopback and trusts a new CA only inside its temporary environment. It shares the large CASC archives with read-only backing files and discards writes in memory. It does not modify the installation, existing Wine prefix, host name resolution or host trust store. The test shuts down Wine and removes the temporary directory on exit. The standard probe retains the realm screenshot. The character and world screenshots and filtered traces were saved separately during verification.

## Compare patch versions

Run `python3 tools/compare_auth.py --fetch` once for the pinned public opcode tables. Run `python3 tools/compare_auth.py` offline to repeat the comparison against the D constants. See the [login comparison](docs/PROTOCOL.md#world-login-comparison-between-70961-and-71423) for evidence from the game and remaining uncertainties.

## Check the project and installation

```sh
tools/harness/check.sh
python3 tools/check_client.py "/path/to/World of Warcraft"
```

The test suite runs D unit tests and Python integration tests. Rejection messages during negative tests are expected. The separate read-only installation check compares the executable version with the selected Retail build and looks for a CASC archive. It can pass while the game is still downloading.

Running `bin/worldserver 18085` alone starts a challenge-only listener until Ctrl+C. Use the demo for a full local login.

## Project layout

- `source/retail/auth` contains the account server, HTTPS form and challenge service, RPC messages, realm discovery and ticket handling.
- `source/retail/world` contains the realm listener, session handlers and opcode constants.
- `source/retail/protocol` contains the world handshake, framing, initialization and character packets.
- `source/retail/bytes.d`, `crypto` and `net` provide byte streams, cryptography and socket I/O.
- `tools/harness` contains local provisioning, the independent test client and tests.
- `tools/probe` contains the isolated Windows client test.

See [protocol coverage](docs/PROTOCOL.md) for the next interoperability checks and [provenance](PROVENANCE.md) for reused dmangos code and build-specific references.
