-- Keep the same instance and owner as an item moves in either direction.
ALTER TABLE item_instance MODIFY COLUMN slot TINYINT UNSIGNED NOT NULL
    CHECK (slot IN (4,15) OR slot BETWEEN 35 AND 50);
