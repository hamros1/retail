# MariaDB persistence for the retail sandbox

## Running locally

The [helper](../tools/database.py) uses a separate socket-only MariaDB instance. On this workstation it finds the MariaDB 10.11 binaries under `~/dmangos-server/mariadb/usr`. It also supports a system installation under `/usr`. Override the binary prefix with `RETAIL_MARIADB`. The client library is loaded dynamically. The regular D build and in-memory tests do not require MariaDB.

```sh
cd /home/hampus/retail
tools/database.py start
RETAIL_BUILD_PROFILE="$HOME/.config/retail-sandbox/trinitycore-70961.json" tools/database.py run tools/probe.sh --burralis
tools/database.py stop
```

The default data directory is `~/.local/share/retail-sandbox/mariadb`. To start a separate installation set `RETAIL_DATA` to a new private directory for all three commands. The helper manages its own data, server PID, logs and randomly generated credentials. Keep that directory private. The probe mounts the local socket, the limited service password file and the client library into its network namespace. The administrator configuration and database files stay outside the probe. Only use this with sandbox data.

The helper runs numbered SQL files in order on startup. It records each migration and its SHA-256 digest in the corresponding schema and fails if an applied migration has changed. Add a new file to make further changes. MariaDB DDL can commit independently of the version record. Back up the data before schema changes. The seed migrations tolerate reapplication after partial startup.

Inspect the saved rows while the database is running.

```sh
tools/database.py sql <<'SQL'
SELECT id, login_count, last_login FROM retail_auth.battlenet_accounts;
SELECT guid, name, map_id, x, y, z, facing, health, saved_at
FROM retail_characters.characters WHERE deleted_at IS NULL;
SELECT c.id, t.name, c.behavior FROM retail_world.creature c
JOIN retail_world.creature_template t USING (entry) ORDER BY c.id;
SQL
```

The SQL command uses the local database administrator. The servers run with a separate service user. The helper's `run` command supplies `RETAIL_DB_SOCKET`, `RETAIL_DB_PASSWORD_FILE` and, when available, `RETAIL_DB_LIBRARY`. Without database configuration the servers retain the original in-memory fixtures. If a configured database fails to open, startup fails.

## Data ownership

| Schema | Durable records | Use |
| --- | --- | --- |
| [retail_auth](../sql/auth/0001-account.sql) | Local Battle.net account, game account, realm, enabled status, last login and login count | The account service checks the local identity after proof verification. A view counts active characters. The private join handoff binds both account IDs to the session. |
| [retail_characters](../sql/characters/0001-characters.sql) | Character identity, appearance, level, XP, map, position, facing, HP, deletion time, backpack stacks, equipped gear, potion cooldown, pending drops and per-spawn respawn deadlines | Enumeration and selection enforce game account and realm ownership. Soft deletion removes the character from the roster and releases the name. |
| [retail_world](../sql/world/0001-camp.sql) | Templates, placements, patrol points, campfire appearance and location, keeper menu labels, item metadata, drop rules and XP | The world server loads a snapshot at startup. Restart it after editing content. |

The test harness still rotates the disposable login code, session tokens and temporary TLS materials. One local identity, one enabled game account and one realm are supported. Standard human warriors can use 2–12 ASCII letters for their name, with up to 12 active characters. The creation path stores appearance option and choice IDs. It does not validate those IDs against DB2. Custom character ordering, other race and class combinations, boosts, and seasonal characters are unsupported.

The [checkpoint writer](../source/retail/database/checkpoint.d) uses a dedicated connection on a worker thread. Every 500 ms it checks for changes in the last accepted grounded position, facing, map, gameplay health, level, XP, inventory, pending loot and per-spawn deadlines. A newer pending snapshot replaces an older one. The writer flushes on session exit. A hard kill or database failure may lose uncommitted changes. Movement corrections, midair positions and the field demo's synthetic health and XP are excluded. The worker saves the character, changed backpack and remaining corpse contents in one transaction.

The [corpse migration](../sql/characters/0005-corpses.sql) adds death coordinates and facing to each character and spawn pair. Existing rows without coordinates use the home position. A reconnect restores each unclaimed drop at its death location or keeps the spawn hidden for the final five seconds. The worker writes an immutable snapshot of changed respawn rows in the same transaction as the character and bag. A dead player revives on login. Patrol progress, active fights, selection, open menus and fire scale reset. Quest progress and persistent learned spells are future work.

## Items and rewards

The [initial items](../sql/world/0002-rewards.sql) and [equipment migration](../sql/world/0003-equipment.sql) seed six templates so the server and tests work without an installation. The optional [D importer](../tools/db2/catalog.d) refreshes the templates from the installed English Item, ItemSparse, ItemModifiedAppearance, ItemAppearance, ItemXItemEffect and ItemEffect tables. The importer requires DMD, zlib, libstdc++ and a static CascLib archive. Set `CASC_LIBRARY` if it is outside `~/retail-to-wrath/.deps/libcasc.a`. The client files stay outside the server.

```sh
tools/database.py start
tools/db2/build.sh --test
tools/database.py import-items "$HOME/Games/WoW-12.1.5.70961"
tools/database.py sql <<'SQL'
SELECT l.entry, i.name, i.stack_limit, l.quantity, l.chance, l.kill_xp
FROM retail_world.creature_loot_template l
JOIN retail_world.item_template i ON i.entry=l.item_id;
SELECT i.name,k.quantity,k.strength,k.damage,k.armor,k.healing,i.use_spell
FROM retail_world.keeper_supply k JOIN retail_world.item_template i USING(entry);
SELECT c.name, c.level, c.xp, c.potion_ready_at, s.slot, s.instance_id, s.entry, s.stack_count
FROM retail_characters.characters c
LEFT JOIN retail_characters.item_instance s ON c.guid=s.owner_guid
WHERE c.deleted_at IS NULL;
SQL
```

The importer checks the active build, all six WDC5 layouts and every requested ID before updating any rows. It supports direct readable ItemSparse records. There is no runtime CASC dependency. The world server loads one reward rule per hostile template at startup. The default rule gives 200 XP and two Linen Cloth every kill. For example, to try a 50% chance of one Tough Jerky, run this once and restart the world server.

```sql
UPDATE retail_world.creature_loot_template
SET item_id=117, quantity=1, chance=50 WHERE entry=900005;
```

The [inventory schema](../sql/characters/0002-inventory.sql) makes each backpack position unique per owner. The low byte of each instance ID identifies a stack independently of its slot. A pending roll stays attached to the corresponding character and spawn row until claimed or expired. Changes to the rule apply to later kills.

## Trail population

[Migration 0005](../sql/world/0005-trail.sql) adds map 0 placements 12–21 and fires 22–24. The server indexes the placement snapshot by cell at startup and creates [nearby entities](PROTOCOL.md#population-streaming) as the player travels. Changing the database requires a world server restart. Map 0 game objects currently use the decorative campfire format. Keep ID 2 for Rowan’s fire. Each additional fire uses its own spawn ID, template, position and scale. The observer’s character owns both active and distant respawn records.

## Hostile spawns

The [hostile migration](../sql/world/0004-hostiles.sql) converts the original stationary raider and adds four more. Edit the placement rows to tune their behavior and restart the world server. Spawns 7–11 share template 900005 and its reward rule. An additional hostile template needs faction 14 and its own row in `creature_loot_template`.

```sql
SELECT id,entry,x,y,z,radius,leash,respawn_seconds
FROM retail_world.creature WHERE behavior='hostile' ORDER BY id;
SELECT guid,spawn_id,ready_at,corpse_x,corpse_y,corpse_z,loot_entry,loot_count
FROM retail_characters.creature_respawn ORDER BY guid,spawn_id;
```

Radius defaults to eight yards for these spawns. The leash is measured from home to the player and defaults to 13 yards. The default 20-second respawn includes the five-second hidden phase.

## Equipment and supplies

The [equipment migration](../sql/characters/0003-equipment.sql) extends the allowed slots to chest (4) and main hand (15). A move retains the same item instance ID, even with a full backpack. The [consumable migration](../sql/characters/0004-consumables.sql) stores the potion deadline as Unix seconds. Using a potion saves health, stack count and that deadline in the same character checkpoint.

Edit `retail_world.keeper_supply` to tune Rowan's stock and bonuses, then restart the world server. Quantity is the desired total per character including equipped items. A refill checks space for the whole grant before changing any stack. Repeated visits cannot accumulate duplicate starter gear. Importing DB2 metadata preserves the tuning.

## Verification

Run the standard build and tests first. The second command creates a fresh temporary database, exercises both servers, restarts MariaDB, checks the data and shuts down its test instance.

```sh
tools/harness/check.sh
python3 tools/harness/database_check.py
```

On client 12.1.5.70961 through Burralis 1.6.1.224, the final accepted movement in the [first session](../bin/persistence-first-70961.log) and the first movement of the [second session](../bin/persistence-second-70961.log) agreed after restarting MariaDB, both D services and the client. A [third session](../bin/persistence-final-70961.log) confirmed the same result with the account IDs on the private handoff.

| Session | X | Y | Z | Facing (radians) |
| --- | ---: | ---: | ---: | ---: |
| [Saved](../bin/persistence-saved-70961.png) | -8956.988 | -135.765 | 82.611 | 0.248 |
| [Restored](../bin/persistence-restored-70961.png) | -8956.988 | -135.765 | 82.611 | 0.248 |

Character creation and deletion were tested with the encrypted headless client. The live client test used the seeded Test warrior.


The [rewards check](../tools/harness/database_check.py) changes the kill reward, reconnects before collecting the item, rejects invalid requests, submits a duplicate claim and restores a moved stack. In the [live test](../bin/rewards-70961.log) with a separate database, Test looted two drops and moved the first stack to slot 37. After restarting MariaDB, both servers and Burralis, the [roster](../bin/rewards-roster-70961.png) showed level 2 and the [backpack](../bin/rewards-relogin-70961.png) held four Linen Cloth in slot 37.
