/// Map 0 placement index, adapted from dmangos WorldData, SpawnIndex and Spawner.
/// The database snapshot owns the definitions. Only nearby rows become entities.
module retail.world.core.spawner;

import retail.creatures : Spawn, Campfire;
import retail.world.core.grid : cellKey, cellKeyAt, cellCoordinate;
import retail.world.core.registry : Position;
import std.algorithm : sort;

enum activationRadius = 48f;
enum retirementRadius = 64f;

float separationSquared(const Position a, const Position b)
{
    return (a[0]-b[0])^^2 + (a[1]-b[1])^^2;
}

struct Candidates
{
    size_t[] creatures, objects;
}

final class SpawnIndex
{
    private Candidates[ulong] cells;
    private size_t[uint] byId;

    this(immutable(Spawn)[] creatures, immutable(Campfire)[] objects)
    {
        foreach (i, ref spawn; creatures)
        {
            cells.require(cellKeyAt(spawn.home[0],spawn.home[1])).creatures ~= i;
            byId[spawn.id] = i;
        }
        foreach (i, ref obj; objects)
            cells.require(cellKeyAt(obj.position[0],obj.position[1])).objects ~= i;
    }

    size_t creature(uint id) const { return byId.get(id, size_t.max); }

    Candidates nearby(const Position eye) const
    {
        Candidates result;
        foreach (x; cellCoordinate(eye[0]-activationRadius) .. cellCoordinate(eye[0]+activationRadius)+1)
            foreach (y; cellCoordinate(eye[1]-activationRadius) .. cellCoordinate(eye[1]+activationRadius)+1)
                if (auto cell = cellKey(x,y) in cells)
                {
                    result.creatures ~= cell.creatures;
                    result.objects ~= cell.objects;
                }
        // Keep SQL order even if the radius straddles a cell boundary.
        result.creatures.sort();
        result.objects.sort();
        return result;
    }
}
