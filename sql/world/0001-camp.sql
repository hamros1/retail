CREATE TABLE IF NOT EXISTS creature_template (
    entry INT UNSIGNED PRIMARY KEY,
    name VARCHAR(100) NOT NULL,
    title VARCHAR(100) NOT NULL,
    display_id INT NOT NULL,
    level INT NOT NULL CHECK (level BETWEEN 1 AND 90),
    health INT NOT NULL CHECK (health > 0),
    npc_flags INT UNSIGNED NOT NULL,
    faction INT NOT NULL
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS creature (
    id INT UNSIGNED PRIMARY KEY,
    entry INT UNSIGNED NOT NULL,
    map_id INT NOT NULL DEFAULT 0,
    x DOUBLE NOT NULL, y DOUBLE NOT NULL, z DOUBLE NOT NULL, facing DOUBLE NOT NULL,
    behavior ENUM('patrol','sentry','wander','stationary') NOT NULL,
    radius DOUBLE NOT NULL DEFAULT 0,
    FOREIGN KEY (entry) REFERENCES creature_template(entry)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS creature_movement (
    spawn_id INT UNSIGNED NOT NULL,
    point INT UNSIGNED NOT NULL,
    x DOUBLE NOT NULL, y DOUBLE NOT NULL, z DOUBLE NOT NULL,
    PRIMARY KEY(spawn_id,point),
    FOREIGN KEY (spawn_id) REFERENCES creature(id)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS gameobject_template (
    entry INT PRIMARY KEY, display_id INT NOT NULL, scale DOUBLE NOT NULL, stoked_scale DOUBLE NOT NULL
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS gameobject (
    id INT UNSIGNED PRIMARY KEY, entry INT NOT NULL, map_id INT NOT NULL,
    x DOUBLE NOT NULL, y DOUBLE NOT NULL, z DOUBLE NOT NULL, facing DOUBLE NOT NULL,
    FOREIGN KEY (entry) REFERENCES gameobject_template(entry)
) ENGINE=InnoDB;
CREATE TABLE IF NOT EXISTS gossip_menu (
    entry INT UNSIGNED PRIMARY KEY, stoke VARCHAR(200) NOT NULL,
    restore VARCHAR(200) NOT NULL, goodbye VARCHAR(200) NOT NULL,
    FOREIGN KEY (entry) REFERENCES creature_template(entry)
) ENGINE=InnoDB;
INSERT IGNORE INTO creature_template VALUES
    (900001,'Rowan Ashford','Camp Keeper',1985,5,100,1,35),
    (900002,'Valley Watch','Camp Guard',3167,8,160,0,35),
    (900003,'Ellis Reed','Trail Scout',1859,4,85,0,35),
    (900005,'Briar Hollow Raider','Outlaw',3258,1,40,0,14);
INSERT IGNORE INTO creature VALUES
    (3,900001,0,-8946.45,-134.093,82.49,2.71,'patrol',0),
    (4,900002,0,-8941.9,-127.8,82.5,3.67,'sentry',6),
    (5,900002,0,-8942,-138.1,82.6,2.53,'sentry',6),
    (6,900003,0,-8947,-125.6,82.7,4.3,'wander',1.8),
    (7,900005,0,-8935.95,-132.493,82.4,3.14159,'stationary',0);
INSERT IGNORE INTO creature_movement VALUES
    (3,1,-8947.25,-129.62,82.65),(3,2,-8948.70,-134.90,82.52);
INSERT IGNORE INTO gameobject_template VALUES (176274,396,1.83,2.85);
INSERT IGNORE INTO gameobject VALUES (2,176274,0,-8944.95,-130.493,82.546,0);
INSERT IGNORE INTO gossip_menu VALUES (900001,'Could you stoke the fire?','Let the fire die down.','Goodbye.');
