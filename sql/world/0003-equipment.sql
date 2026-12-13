ALTER TABLE item_template
    ADD COLUMN IF NOT EXISTS appearance_id INT UNSIGNED NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS display_id INT UNSIGNED NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS sheathe TINYINT UNSIGNED NOT NULL DEFAULT 0,
    ADD COLUMN IF NOT EXISTS use_spell INT UNSIGNED NOT NULL DEFAULT 0;
INSERT IGNORE INTO item_template
    (entry,name,stack_limit,class_id,subclass_id,inventory_type,icon_id,build,appearance_id,display_id,sheathe,use_spell)
VALUES
    (25,'Worn Shortsword',1,2,7,21,135274,70961,15,1542,3,0),
    (2656,'Flimsy Chain Vest',1,4,3,5,132624,70961,915,977,0,0),
    (118,'Minor Healing Potion',200,0,1,0,134829,70961,0,0,0,439);
UPDATE item_template SET use_spell=433 WHERE entry=117 AND use_spell=0;
UPDATE item_template SET use_spell=1291950 WHERE entry=159 AND use_spell=0;

-- Sandbox tuning is independent of the client metadata refresh.
CREATE TABLE IF NOT EXISTS keeper_supply (
    entry INT UNSIGNED PRIMARY KEY,
    quantity INT UNSIGNED NOT NULL CHECK (quantity BETWEEN 1 AND 200),
    strength INT NOT NULL DEFAULT 0 CHECK (strength BETWEEN 0 AND 100),
    damage INT NOT NULL DEFAULT 0 CHECK (damage BETWEEN 0 AND 100),
    armor INT NOT NULL DEFAULT 0 CHECK (armor BETWEEN 0 AND 100),
    healing INT NOT NULL DEFAULT 0 CHECK (healing BETWEEN 0 AND 100),
    FOREIGN KEY (entry) REFERENCES item_template(entry)
) ENGINE=InnoDB;
INSERT IGNORE INTO keeper_supply(entry,quantity,strength,damage,armor,healing) VALUES
    (25,1,2,8,0,0), (2656,1,0,0,4,0), (118,2,0,0,0,30), (117,2,0,0,0,20);
