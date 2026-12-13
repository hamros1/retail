-- Original map 0 trail. Reuse models, loot rules and fire visuals from the camp.
INSERT IGNORE INTO creature_template VALUES
    (900006,'Valley Pathfinder','Trail Scout',1859,4,85,0,35);
INSERT IGNORE INTO creature
    (id,entry,map_id,x,y,z,facing,behavior,radius,leash,respawn_seconds) VALUES
    (12,900002,0,-8976.45,-113.993,84.395,0.3,'sentry',6,13,20),
    (13,900006,0,-8968.45,-105.993,84.799,4.0,'wander',2,13,20),
    (14,900005,0,-9010.2,-80.243,86.778,5.4,'hostile',8,13,30),
    (15,900005,0,-9013.45,-60.993,87.398,5.4,'hostile',8,13,30),
    (16,900002,0,-9055.2,-35.243,88.536,2.4,'sentry',6,13,20),
    (17,900006,0,-9073.738,-13.586,89.608,5.5,'patrol',0,13,20),
    (18,900002,0,-9068.081,-7.929,88.761,5.5,'sentry',6,13,20),
    (19,900006,0,-9096.365,9.042,90.824,5.5,'wander',2,13,20),
    (20,900005,0,-9133.135,51.468,79.179,5.5,'hostile',8,13,45),
    (21,900005,0,-9139.499,67.732,77.093,5.5,'hostile',8,13,45);
INSERT IGNORE INTO creature_movement VALUES
    (17,1,-9079.395,-7.929,90.656),(17,2,-9086.466,-0.858,92.006);
INSERT IGNORE INTO gameobject VALUES
    (22,176274,0,-8998.95,-91.493,85.876,0),
    (23,176274,0,-9073.738,-2.272,89.601,0),
    (24,176274,0,-9140.206,52.882,78.082,0);
