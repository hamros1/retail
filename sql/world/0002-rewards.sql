CREATE TABLE IF NOT EXISTS item_template (
    entry INT UNSIGNED PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    stack_limit INT UNSIGNED NOT NULL CHECK (stack_limit BETWEEN 1 AND 1000000),
    class_id INT NOT NULL, subclass_id INT NOT NULL,
    inventory_type INT NOT NULL, icon_id INT NOT NULL,
    build INT UNSIGNED NOT NULL
) ENGINE=InnoDB;

INSERT IGNORE INTO item_template VALUES
    (2589,'Linen Cloth',1000,7,5,0,132889,70961),
    (117,'Tough Jerky',20,0,5,0,133972,70961),
    (159,'Refreshing Spring Water',20,0,5,0,132794,70961);

CREATE TABLE IF NOT EXISTS creature_loot_template (
    entry INT UNSIGNED PRIMARY KEY,
    item_id INT UNSIGNED NOT NULL,
    quantity INT UNSIGNED NOT NULL CHECK (quantity BETWEEN 1 AND 10000),
    chance INT UNSIGNED NOT NULL CHECK (chance <= 100),
    kill_xp INT NOT NULL CHECK (kill_xp BETWEEN 0 AND 100000),
    FOREIGN KEY (entry) REFERENCES creature_template(entry),
    FOREIGN KEY (item_id) REFERENCES item_template(entry)
) ENGINE=InnoDB;
INSERT IGNORE INTO creature_loot_template VALUES (900005,2589,2,100,200);
