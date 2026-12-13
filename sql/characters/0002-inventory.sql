CREATE TABLE IF NOT EXISTS item_instance (
    instance_id BIGINT UNSIGNED PRIMARY KEY,
    owner_guid BIGINT UNSIGNED NOT NULL,
    slot TINYINT UNSIGNED NOT NULL CHECK (slot BETWEEN 35 AND 50),
    entry INT UNSIGNED NOT NULL,
    stack_count INT UNSIGNED NOT NULL CHECK (stack_count > 0),
    UNIQUE KEY backpack (owner_guid,slot),
    FOREIGN KEY (owner_guid) REFERENCES characters(guid)
) ENGINE=InnoDB;
ALTER TABLE creature_respawn
    ADD COLUMN IF NOT EXISTS loot_entry INT UNSIGNED NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS loot_count INT UNSIGNED NOT NULL DEFAULT 0;
