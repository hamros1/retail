/// Map-local identities, spatial bins and one observer's visibility set.
module retail.world.core.registry;

import retail.creatures : CreatureTemplate, Campfire;
import retail.store : Store, Ref, SlotBits;
import retail.world.core.grid : cellKey, cellKeyAt, cellCoordinate;
import retail.protocol.fields.generator : PackedGuid;
import std.exception : enforce;

alias Position = float[4]; // x, y, z, facing
enum Kind { player, campfire, creature }

struct Entity
{
    PackedGuid guid;
    Kind kind;
    Position position;
    immutable(CreatureTemplate)* creature;
    bool hidden;
    immutable(Campfire)* object;
}

alias Handle = Ref!Entity;

float distanceSquared(const Position a, const Position b)
{
    float result = 0;
    foreach (i; 0 .. 3) result += (a[i] - b[i]) ^^ 2;
    return result;
}

final class Registry
{
    private Store!Entity slots;
    private Handle[PackedGuid] index;
    private SlotBits[ulong] cells;

    private void insertCell(uint slot, ulong key)
    {
        if (key !in cells) cells[key] = SlotBits.init;
        cells[key].add(slot);
    }

    private void leaveCell(uint slot, ulong key)
    {
        cells[key].remove(slot);
        if (!cells[key].length) cells.remove(key);
    }

    Handle add(Entity value)
    {
        enforce(value.guid != PackedGuid.init && value.guid !in index, "invalid or duplicate GUID");
        auto h = slots.add(value);
        index[value.guid] = h;
        insertCell(h.slot, cellKeyAt(value.position[0], value.position[1]));
        return h;
    }

    Handle find(PackedGuid guid) const { return index.get(guid, Handle.init); }

    Entity get(Handle h) const
    {
        auto item = slots[h];
        enforce(item !is null, "stale entity");
        return *item;
    }

    void move(Handle h, Position pos)
    {
        auto item = slots[h];
        enforce(item !is null, "stale mover");
        const old = cellKeyAt(item.position[0], item.position[1]);
        const key = cellKeyAt(pos[0], pos[1]);
        if (old != key)
        {
            leaveCell(h.slot, old);
            insertCell(h.slot, key);
        }
        item.position = pos;
    }

    void setHidden(Handle h, bool hidden)
    {
        auto item = slots[h];
        enforce(item !is null, "stale entity");
        item.hidden = hidden;
    }

    void remove(Handle h)
    {
        auto item = slots[h];
        if (!item) return;
        leaveCell(h.slot, cellKeyAt(item.position[0], item.position[1]));
        index.remove(item.guid);
        slots.remove(h);
    }

    /// Gather candidates in the cells intersecting the observer's view.
    void nearby(const Position pos, float radius, ref SlotBits result) const
    {
        result.clear();
        foreach (x; cellCoordinate(pos[0] - radius) .. cellCoordinate(pos[0] + radius) + 1)
            foreach (y; cellCoordinate(pos[1] - radius) .. cellCoordinate(pos[1] + radius) + 1)
                if (auto cell = cellKey(x, y) in cells)
                    foreach (slot; *cell) result.add(slot);
    }
}

struct View
{
    // Keep a small margin between appearing and disappearing at the edge.
    enum enter = 24f, leave = 28f;
    private SlotBits candidates;
    private Handle[PackedGuid] known;

    bool sees(PackedGuid guid) const { return (guid in known) !is null; }

    void refresh(Registry registry, Handle observer,
        scope void delegate(PackedGuid) hide, scope void delegate(Entity) show)
    {
        const eye = registry.get(observer).position;
        registry.nearby(eye, leave, candidates);
        PackedGuid[] departed;
        foreach (guid, h; known)
        {
            auto item = registry.slots[h];
            if (!item || item.hidden || !candidates[h.slot] || distanceSquared(eye, item.position) > leave * leave)
                departed ~= guid;
        }
        foreach (guid; departed)
        {
            known.remove(guid);
            hide(guid);
        }
        // Slot order makes the initial stream deterministic across cells.
        foreach (slot; candidates)
        {
            if (slot == observer.slot) continue;
            const item = registry.slots.at(slot);
            if (item.hidden || sees(item.guid) || distanceSquared(eye, item.position) > enter * enter) continue;
            known[item.guid] = registry.slots.refOf(slot);
            show(item);
        }
    }
}

unittest
{
    import std.exception : assertThrown;
    auto registry = new Registry;
    auto observer = registry.add(Entity(PackedGuid(1), Kind.player, [-1f, 0f, 0f, 0f]));
    auto npc = registry.add(Entity(PackedGuid(2), Kind.creature, [23f, 0f, 0f, 0f]));
    assertThrown!Exception(registry.add(registry.get(npc)));
    View view;
    uint shown, hidden;
    void refresh()
    {
        view.refresh(registry, observer, (guid) { hidden++; }, (item) { shown++; });
    }
    refresh();
    registry.move(npc, [27f, 0f, 0f, 0f]);
    refresh();
    assert(shown == 1 && hidden == 0);
    registry.move(npc, [28f, 0f, 0f, 0f]);
    refresh();
    registry.move(npc, [26f, 0f, 0f, 0f]);
    refresh();
    assert(hidden == 1 && shown == 1);
    registry.move(npc, [-1f, 0f, 0f, 0f]);
    refresh();
    registry.remove(npc);
    auto other = registry.add(Entity(PackedGuid(3), Kind.campfire, [-1f, 0f, 0f, 0f]));
    assert(other.slot == npc.slot && other != npc);
    assertThrown!Exception(registry.get(npc));
    refresh();
    assert(shown == 3 && hidden == 2 && !view.sees(PackedGuid(2)));
}
