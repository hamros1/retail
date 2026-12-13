CREATE TABLE IF NOT EXISTS characters (
    guid BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    account_id INT UNSIGNED NOT NULL,
    realm_id SMALLINT UNSIGNED NOT NULL,
    name VARCHAR(12) CHARACTER SET ascii NOT NULL,
    sex TINYINT UNSIGNED NOT NULL DEFAULT 0 CHECK (sex <= 1),
    race TINYINT UNSIGNED NOT NULL DEFAULT 1,
    class_id TINYINT UNSIGNED NOT NULL DEFAULT 1,
    level TINYINT UNSIGNED NOT NULL DEFAULT 1 CHECK (level BETWEEN 1 AND 90),
    xp INT NOT NULL DEFAULT 0 CHECK (xp >= 0),
    health SMALLINT UNSIGNED NOT NULL DEFAULT 100 CHECK (health <= 100),
    map_id INT NOT NULL DEFAULT 0,
    x DOUBLE NOT NULL DEFAULT -8949.95,
    y DOUBLE NOT NULL DEFAULT -132.493,
    z DOUBLE NOT NULL DEFAULT 83.5312,
    facing DOUBLE NOT NULL DEFAULT 0,
    saved_at DATETIME(6) NULL,
    deleted_at DATETIME(6) NULL,
    active_name VARCHAR(12) CHARACTER SET ascii AS (IF(deleted_at IS NULL,name,NULL)) STORED,
    UNIQUE KEY realm_name (realm_id,active_name),
    KEY owner (account_id,realm_id,deleted_at),
    FOREIGN KEY (account_id) REFERENCES retail_auth.accounts(id),
    FOREIGN KEY (realm_id) REFERENCES retail_auth.realmlist(id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS character_customizations (
    guid BIGINT UNSIGNED NOT NULL,
    option_id INT UNSIGNED NOT NULL,
    choice_id INT UNSIGNED NOT NULL,
    PRIMARY KEY (guid,option_id),
    FOREIGN KEY (guid) REFERENCES characters(guid)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS creature_respawn (
    guid BIGINT UNSIGNED NOT NULL,
    spawn_id INT UNSIGNED NOT NULL,
    ready_at BIGINT NOT NULL,
    PRIMARY KEY (guid,spawn_id),
    FOREIGN KEY (guid) REFERENCES characters(guid)
) ENGINE=InnoDB;
INSERT IGNORE INTO characters(guid,account_id,realm_id,name) VALUES (1,1,1,'Test');
CREATE OR REPLACE VIEW retail_auth.realm_characters AS
    SELECT account_id,realm_id,COUNT(*) AS character_count FROM characters
    WHERE deleted_at IS NULL GROUP BY account_id,realm_id;
