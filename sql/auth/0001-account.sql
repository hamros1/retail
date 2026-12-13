CREATE TABLE IF NOT EXISTS battlenet_accounts (
    id INT UNSIGNED PRIMARY KEY,
    email VARCHAR(254) NOT NULL UNIQUE,
    battletag VARCHAR(48) NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    login_count BIGINT UNSIGNED NOT NULL DEFAULT 0,
    last_login DATETIME(6) NULL
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS accounts (
    id INT UNSIGNED PRIMARY KEY,
    battlenet_id INT UNSIGNED NOT NULL,
    game_name VARCHAR(32) NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE,
    FOREIGN KEY (battlenet_id) REFERENCES battlenet_accounts(id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS realmlist (
    id SMALLINT UNSIGNED PRIMARY KEY,
    name VARCHAR(48) NOT NULL,
    build INT UNSIGNED NOT NULL,
    enabled BOOLEAN NOT NULL DEFAULT TRUE
) ENGINE=InnoDB;
INSERT IGNORE INTO battlenet_accounts(id,email,battletag) VALUES (1,'localtest@example.invalid','Sandbox#0001');
INSERT IGNORE INTO accounts(id,battlenet_id,game_name) VALUES (1,1,'WoW1');
INSERT IGNORE INTO realmlist(id,name,build) VALUES (1,'Sandbox',70961);
