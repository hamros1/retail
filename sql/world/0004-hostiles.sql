ALTER TABLE creature
    MODIFY COLUMN behavior ENUM('patrol','sentry','wander','stationary','hostile') NOT NULL,
    ADD COLUMN IF NOT EXISTS leash DOUBLE NOT NULL DEFAULT 13,
    ADD COLUMN IF NOT EXISTS respawn_seconds INT UNSIGNED NOT NULL DEFAULT 20;
UPDATE creature SET behavior='hostile', radius=8
    WHERE id=7 AND entry=900005 AND behavior='stationary';
INSERT IGNORE INTO creature (id,entry,map_id,x,y,z,facing,behavior,radius) VALUES
    (8,900005,0,-8939.95,-142.493,82.5,2.36,'hostile',8),
    (9,900005,0,-8939.95,-122.493,82.5,3.93,'hostile',8),
    (10,900005,0,-8929.95,-142.493,82.4,2.68,'hostile',8),
    (11,900005,0,-8929.95,-122.493,82.4,3.61,'hostile',8);
