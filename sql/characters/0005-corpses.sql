-- NULL coordinates on pre-existing rows fall back to the original spawn.
ALTER TABLE creature_respawn
    ADD COLUMN IF NOT EXISTS corpse_x DOUBLE NULL,
    ADD COLUMN IF NOT EXISTS corpse_y DOUBLE NULL,
    ADD COLUMN IF NOT EXISTS corpse_z DOUBLE NULL,
    ADD COLUMN IF NOT EXISTS corpse_facing DOUBLE NULL;
