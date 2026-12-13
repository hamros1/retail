# Retail sandbox for 12.1.5.70961

**Enter World works on the installed 12.1.5.70961 client through Burralis 1.6.1.224.** Test, the level 1 human warrior, spawns in Northshire Valley on map 0. [In-world screenshot](bin/world-entry-70961.png) · [Filtered trace](bin/world-entry-70961.log) · [Character selection](bin/character-selection-70961.png).

This is a single-player login experiment. The client can walk around. The server observes basic movement headers and always starts Test at the same position. There are no NPCs, quests, combat or saved changes.

## Reproduce Enter World on this workstation

```sh
cd /home/hampus/retail
RETAIL_BUILD_PROFILE="$HOME/.config/retail-sandbox/trinitycore-70961.json" tools/probe.sh --burralis
```

This opt-in profile contains public development material from the pinned TrinityCore revision. It is stored outside the project with owner-only permissions. Use it only for isolated tests. The launcher asks for its own agreements. The successful run declined both optional external connections. Let the harness enter its disposable credentials, then double-click **Sandbox**, select **Test** and click **Enter World**. The first run may show a movement keybinding prompt. Do not enter real account details. Close the window to end the session.

The headless client uses the sandbox's own build and signing material. It can complete the world handshake and read an encrypted roster with Test at level 1 or an empty account.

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
