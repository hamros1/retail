/// Shared 70961 UPDATE_OBJECT envelope and a stationary local game object.
module retail.protocol.objects;

import retail.creatures : Campfire;
import retail.bytes : ByteWriter;
import retail.protocol.charscreen : Player;
import retail.protocol.fields.generator : PackedGuid, writeCreate;
import retail.protocol.fields.v70961 : ObjectData, GameObjectData;

ubyte[] singleBlock(const Player player, const(ubyte)[] block)
{
    import retail.protocol.limits : maxFrame;
    import std.exception : enforce;
    enforce(block.length + 11 + 4 <= maxFrame, "object update exceeds frame limit");
    ByteWriter update;
    update.put(cast(ushort)player.map);
    update.put(1u);
    update.put!ubyte(0x80); // no removals
    update.put(cast(uint)block.length);
    update.putBytes(block);
    return update.release();
}

void standingMovement(ref ByteWriter block, uint ticks, const float[4] position)
{
    import retail.protocol.movement : walkSpeed, runSpeed, backSpeed;
    block.put(0UL); // standing
    block.put(ticks);
    foreach (v; position) block.put(v);
    block.pad(16); // pitch, step height, removed forces, move index
    block.put(1.0f); // gravity
    block.pad(2); // no transport, fall, spline or movement extensions
    foreach (speed; [walkSpeed, runSpeed, backSpeed, 4.722222f, 2.5f, 7f, 4.5f, 3.141593f, 3.141593f])
        block.put(speed);
    block.put(0u); // no movement forces
    block.put(1.0f);
    block.pad(17 * 4 + 1); // flight parameters and no spline
}

ubyte[] valuesBlock(const Player player, PackedGuid guid, bool owner, const(ubyte)[] values)
{
    ByteWriter block;
    block.put!ubyte(0); // VALUES
    writeCreate(block, guid);
    block.put(cast(uint)(3 + values.length));
    block.putBytes([ubyte(owner), 0, 3]); // unchanged fragment IDs, present + dirty
    block.putBytes(values);
    return singleBlock(player, block.data);
}

PackedGuid fireGuid(const Player player, Campfire config = Campfire.init)
{
    return PackedGuid(2, (11UL << 58) | (ulong(player.realm) << 42) |
        (ulong(player.map) << 29) | (cast(ulong)config.entry << 6));
}

/// A fixed landmark on map 0. Its identity and placement never follow the mover.
ubyte[] createCampfire(const Player spawn, const float[4] position, bool stoked, Campfire config = Campfire.init)
{
    auto guid = fireGuid(spawn, config);
    ByteWriter block;
    block.put!ubyte(1); // existing world object
    writeCreate(block, guid);
    block.put!ubyte(8); // game object
    block.putBytes([ubyte(0x81), 0x0c, 0]); // position, stationary, rotation, game object
    block.put(0u); // no pauses
    // Measured at this point on map 0. The player starts above the ground.
    foreach (v; position) block.put(v);
    block.put(0UL); // identity local rotation
    block.pad(5); // no world effect, transport or path
    const sizePosition = block.length;
    block.put(0u);
    block.putBytes([ubyte(0), 3, 206, 255, 1]); // public CGObject + game object tag
    auto obj = ObjectData(config.entry, 0, stoked ? config.stoked : config.scale);
    GameObjectData fire;
    fire.displayID = config.display;
    fire.typeId = 8; // spell focus, decorative in this sandbox
    writeCreate(block, obj);
    writeCreate(block, fire);
    block.patch(sizePosition, cast(uint)(block.length - sizePosition - uint.sizeof));
    return singleBlock(spawn, block.data);
}

ubyte[] resizeCampfire(const Player player, bool stoked, Campfire config = Campfire.init)
{
    import retail.protocol.fields.delta : changedFields;
    struct PublicFields { ObjectData object; }
    PublicFields normal, bright;
    normal.object.scale = config.scale;
    bright.object.scale = config.stoked;
    const values = stoked ? changedFields(normal, bright) : changedFields(bright, normal);
    return valuesBlock(player, fireGuid(player, config), false, values);
}

/// An out-of-range object stays alive in the map.
ubyte[] outOfRange(const Player player, PackedGuid guid, bool destroyed = false)
{
    ByteWriter w;
    w.put(cast(ushort)player.map);
    w.put(0u); // no CREATE/VALUES blocks
    w.put!ubyte(0xc0);
    w.put!ushort(destroyed ? 1 : 0); // destroyed
    w.put(1u); // total removals
    writeCreate(w, guid);
    w.put(0u);
    return w.release();
}

unittest
{
    Player spawn;
    auto guid = fireGuid(spawn);
    assert(outOfRange(spawn, guid) ==
        x"0000 00000000 c0 0000 01000000 01a7028024ac042c 00000000");
    auto normal = createCampfire(spawn, [0f, 0f, 0f, 0f], false);
    auto stoked = createCampfire(spawn, [0f, 0f, 0f, 0f], true);
    assert(normal[0 .. 74] == stoked[0 .. 74]);
    assert(normal[74 .. 78] != stoked[74 .. 78]);
    assert(normal[78 .. $] == stoked[78 .. $]);
}
