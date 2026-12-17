-- vault_sticky.luau  (VISE Luau script, game build 1.0.2.1, single-player)
-- Blow a bank vault open with sticky bombs. At a locked vault door the game's own prompt
-- offers PLANT STICKY BOMB; two bombs on the door, set off with the normal detonate button,
-- unlock it and swing it open. Bombs planted by hand or thrown count the same.
--
-- Needs VISE's prompt_helpers library (scripts/lib) for the prompt. Every native call goes
-- through pcall, so a call that fails logs a line to vise.log and does nothing else.

local CFG = {
    blasts_needed = 2,        -- sticky bombs it takes: 2 together (set them apart), or one after the other
    blast_radius  = 5.0,      -- metres from the door centre that count as "on the door"
    search_radius = 25.0,     -- how far from the player to look for a vault door
    scan_ms       = 500,      -- how often to look for a door
    explosion_tag = -1,       -- -1 = any explosion counts; a number = only that explosion kind
    ratio_flag    = false,    -- 3rd argument of _SET_DOOR_OPEN_RATIO
    ratio_mode    = 7,        -- 4th argument (7 is what the engine's own callers pass)
    log_probe     = true,     -- write what was found to vise.log
}

-- 64-bit model hashes of the two vault doors (facts published by the OpenVault
-- project; no code of theirs is used here).
-- vise-validate: model-hash
local VAULT_MODELS = { "0x88F8E77793317CE0", "0xEE9320A659DC5F42" }

local NO_HANDLE = string.rep("\0", 16)
local NO_DOOR   = "0x0000000000000000"

local function say(msg) vise.log("[vault-sticky] " .. msg) end

local function call(name, sig, ...)
    local r = table.pack(pcall(vise.native.call, name, sig, ...))
    if not r[1] then
        say(name .. " failed: " .. tostring(r[2]))
        return nil
    end
    return table.unpack(r, 2, r.n)
end

-- The door record of an entity, or nil. _GET_DOOR_FROM_ENTITY faults on an entity that is
-- not a door, so ask _IS_PROP_A_DOOR first.
local function door_of(ent)
    if type(ent) ~= "string" or #ent ~= 16 or ent == NO_HANDLE then return nil end
    if call("OBJECT::_IS_PROP_A_DOOR", "h->b", ent) ~= true then return nil end
    return call("OBJECT::_GET_DOOR_FROM_ENTITY", "h->u64", ent)
end

-- What stands in front of the player: one ray from the chest along the way the
-- character faces. Call forms:
--   START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE(start, end, flags, ignore entity, options) -> ray
--   GET_SHAPE_TEST_RESULT(ray, *hit, *where, *normal, *entity, false) -> state
local RAY_REACH = 3.5
local function facing(me, px, py, pz)
    local h = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me)   -- radians
    if not h then return nil end
    local fx, fy = -math.sin(h), math.cos(h)
    for _, dz in ipairs({ 0.2, -0.4 }) do
        local ray = call("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
            px, py, pz + dz, px + fx * RAY_REACH, py + fy * RAY_REACH, pz + dz, 511, me, 7)
        if ray and ray ~= 0 then
            local hit, where, normal, ent = buffer.create(8), buffer.create(32), buffer.create(32), buffer.create(32)
            local state = call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->u32", ray, hit, where, normal, ent, false)
            if state and buffer.readi32(hit, 0) ~= 0 then
                local e = string.sub(buffer.tostring(ent), 1, 16)
                if e ~= NO_HANDLE then return e end
            end
        end
    end
    return nil
end

-- How many separate bombs went off around a place this frame: small test spheres on a
-- half-metre grid, hits closer than 0.9 m count as one bomb. (If the game answers for
-- the whole blast radius this reads 1, and two bombs then need two detonations.)
local function bombs_in_blast(cx, cy, cz)
    local hits = {}
    local first, last = (CFG.explosion_tag < 0 and 0 or CFG.explosion_tag), (CFG.explosion_tag < 0 and 67 or CFG.explosion_tag)
    local kind = nil
    for tag = first, last do
        if call("FIRE::IS_EXPLOSION_IN_SPHERE", "i32,v3,f32->b", tag, cx, cy, cz, CFG.blast_radius) == true then kind = tag break end
    end
    if not kind then return 1 end
    for ix = -4, 4 do for iy = -4, 4 do for iz = -1, 5 do
        local x, y, z = cx + ix * 0.5, cy + iy * 0.5, cz + iz * 0.5
        if call("FIRE::IS_EXPLOSION_IN_SPHERE", "i32,v3,f32->b", kind, x, y, z, 0.3) == true then
            hits[#hits + 1] = { x, y, z }
        end
    end end end
    local bombs = 0
    local used = {}
    for i, h in ipairs(hits) do
        if not used[i] then
            bombs += 1
            for j, o in ipairs(hits) do
                if (h[1] - o[1]) ^ 2 + (h[2] - o[2]) ^ 2 + (h[3] - o[3]) ^ 2 < 0.81 then used[j] = true end
            end
        end
    end
    say("blast kind " .. kind .. ": " .. #hits .. " grid hits, " .. bombs .. " bomb(s)")
    return math.max(1, bombs)
end

-- per door entity: { blasts = n, was_blast = bool, done = bool }
local doors = {}
local since_scan = 0
local now = 0
local found = {}   -- list of door entity handles near the player

local function scan(px, py, pz, me)
    found = {}
    -- the door the player is looking at
    local ahead = facing(me, px, py, pz)
    local ahead_model = ahead and call("ENTITY::GET_ENTITY_MODEL", "h->u64", ahead)
    local is_vault = false
    for _, m in ipairs(VAULT_MODELS) do
        if ahead_model and string.upper(ahead_model) == string.upper(m) then is_vault = true end
    end
    if ahead and is_vault then
        local id = door_of(ahead)
        if id and id ~= NO_DOOR then
            if not doors[ahead] then
                doors[ahead] = { blasts = 0, was_blast = false, done = false }
                say("door ahead noted, model " .. tostring(call("ENTITY::GET_ENTITY_MODEL", "h->u64", ahead)))
            end
            doors[ahead].seen_at = now
        end
    end
    -- doors looked at in the last two minutes stay armed
    for ent, st in pairs(doors) do
        if st.seen_at and now - st.seen_at < 120 then found[#found + 1] = ent end
    end
    for _, model in ipairs(VAULT_MODELS) do
        local ent = call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h",
            px, py, pz, CFG.search_radius, model, 0, true)
        if not ent or ent == NO_HANDLE then
            ent = call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h",
                px, py, pz, CFG.search_radius, model, 0, false)
        end
        if ent and ent ~= NO_HANDLE then
            found[#found + 1] = ent
            if not doors[ent] then
                doors[ent] = { blasts = 0, was_blast = false, done = false }
                if CFG.log_probe then say("vault door found, model " .. model) end
            end
        end
    end
end

local function open(ent)
    local door = door_of(ent)
    if not door or door == NO_DOOR then
        say("the door entity has no door record; nothing opened")
        return false
    end
    -- the unlock that works in the game (door flags 1,0,0 on both script layers)
    call("OBJECT::_REQUEST_SET_DOOR_FLAGS", "u64,b,i32,i32,i32->", door, false, 1, 0, 0)
    call("OBJECT::_REQUEST_SET_DOOR_FLAGS", "u64,b,i32,i32,i32->", door, true, 1, 0, 0)
    call("OBJECT::_SET_DOOR_OPEN_RATIO", "u64,f32,b,i32->", door, 1.0, CFG.ratio_flag, CFG.ratio_mode)
    if CFG.log_probe then
        local locked = call("OBJECT::_IS_LOCKED_DOOR", "u64->b", door)
        local ratio  = call("OBJECT::_GET_DOOR_OPEN_RATIO", "u64->f32", door)
        say("opened: locked=" .. tostring(locked) .. " ratio=" .. tostring(ratio))
    end
    return true
end

-- ---------------------------------------------------------------------------------------------
-- PLANT prompt.  Standing right at a locked vault door with sticky bombs, the game's
-- own interaction prompt offers PLANT STICKY BOMB.  A press makes the game do its own hand-plant:
-- the mod equips the sticky bomb, holds L2 and presses circle, the same buttons a player uses next
-- to a wall.  The first bomb goes on in the stance the player is in; when a bomb is already on the
-- door the mod changes stance first (stand <-> crouch), because the game will not plant twice in
-- one spot.  Nothing is counted from the prompt presses: every scan the mod looks at the real
-- bombs (planted or thrown) and counts those on or near the door, so a player who throws one,
-- walks off to fight and comes back, or plants one by hand, is counted the same.  The prompt goes
-- away once enough bombs are there.  They go off with the game's normal detonate button and the
-- part above opens the door.
-- Call forms are the ones the game's own scripts use (read from the decompiled scripts).
local PLANT = {
    enabled   = true,
    reach     = 3.0,      -- metres from the door's own point within which the door is "the one here"
    close     = 1.0,      -- metres from the door's face the prompt is offered (the game hand-plants only at a wall)
    equip_s   = 0.9,      -- from equipping the sticky bomb to holding L2
    stance_s  = 0.9,      -- time given to stand up / crouch down
    circle_at = 0.5,      -- circle is pressed this long into the L2 hold, and again every 0.6 s
    try_s     = 3.4,      -- one try: if no bomb left the hand by then, the stance is changed and it is tried once more
    hold_after_s = 1.3,   -- L2 stays held this long after the bomb leaves the hand, so the move is not cut short
}
local STICKY_WEAPON, STICKY_AMMO = 0x25EAE03C, 0xF84B15C2
local INPUT_AIM, INPUT_AIM_2 = 0xF84FA74F, 0x406ADFAE   -- L2 (aim and accurate aim)
local INPUT_PLANT = 0x0AE69619                          -- circle while L2 is held with a sticky bomb (learned in play)
local INPUT_DUCK = 0xDB096B85
local Prompt = nil
do
    local ok, mod = pcall(require, "prompt_helpers")
    if ok and type(mod) == "table" then Prompt = mod else say("prompt helper not loaded: " .. tostring(mod)) end
end
local plant = { ent = nil, id = nil, stage = "idle", t = 0, planted = 0, first = nil }
local plant_ammo, plant_near, plant_face, plant_on_door = nil, nil, nil, 0
local plant_spot, plant_pos = nil, nil   -- the point on the door's face ahead and which way the face looks; the player's place
local settle = nil                      -- a bomb just planted from the prompt, to be looked at once it has settled
local bombs = {}            -- every sticky bomb seen leaving the player's hand: handle -> true
local bomb_wait = 0         -- seconds left to look for a bomb that just left the hand
local plant_said = {}
local function plant_say(key, msg) if not plant_said[key] then plant_said[key] = true say(msg) end end
local function feed(control) call("PAD::SET_CONTROL_VALUE_NEXT_FRAME", "i32,u32,f32->b", 0, control, 1.0) end

local function plant_drop_prompt()
    if plant.id and Prompt then pcall(Prompt.remove, plant.id) end
    plant.id = nil
end

-- How far the door's face is in front of the player: a ray from the chest, first the way the
-- character faces and then straight at the door.  The game writes a position as three numbers;
-- which of two layouts it uses is settled by taking the one that lands within the ray's reach.
local function face_distance(me, door, px, py, pz)
    local dirs = {}
    local h = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me)
    if h then dirs[#dirs + 1] = { -math.sin(h), math.cos(h) } end
    local dx, dy = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", door, false)
    if dx then
        local l = math.sqrt((dx - px) ^ 2 + (dy - py) ^ 2)
        if l > 0.05 then dirs[#dirs + 1] = { (dx - px) / l, (dy - py) / l } end
    end
    local sz = pz + 0.25
    for _, d in ipairs(dirs) do
        local ray = call("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
            px, py, sz, px + d[1] * 4.0, py + d[2] * 4.0, sz, 511, me, 7)
        if ray and ray ~= 0 then
            local hit, where, normal, ent = buffer.create(8), buffer.create(32), buffer.create(32), buffer.create(32)
            local state = call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->u32", ray, hit, where, normal, ent, false)
            if state and buffer.readi32(hit, 0) ~= 0 and string.sub(buffer.tostring(ent), 1, 16) == door then
                for _, step in ipairs({ 4, 8 }) do
                    local x, y, z = buffer.readf32(where, 0), buffer.readf32(where, step), buffer.readf32(where, step * 2)
                    local dist = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
                    if dist == dist and dist <= 4.5 then
                        local nx, ny = buffer.readf32(normal, 0), buffer.readf32(normal, step)
                        local nl = math.sqrt(nx * nx + ny * ny)
                        if nl ~= nl or nl < 0.3 then nx, ny = -d[1], -d[2] else nx, ny = nx / nl, ny / nl end
                        if nx * d[1] + ny * d[2] > 0 then nx, ny = -nx, -ny end   -- the face looks back at the player
                        return dist, { x = x, y = y, z = z, nx = nx, ny = ny }
                    end
                end
            end
        end
    end
    return nil
end

-- The bomb that just left the hand: the game's own "sticky bomb near this character" lookup.
local function new_bomb(me)
    for _, r in ipairs({ 1.0, 1.6, 2.5, 6.0, 15.0 }) do
        local at, ent = buffer.create(32), buffer.create(32)
        local ok = call("MISC::GET_PROJECTILE_OF_PROJECTILE_TYPE_WITHIN_DISTANCE", "h,u32,f32,buf,buf,b,b->b",
            me, STICKY_WEAPON, r, at, ent, true, false)
        if ok == true then
            local e = string.sub(buffer.tostring(ent), 1, 16)
            if e ~= NO_HANDLE and not bombs[e] then return e end
        end
    end
    return nil
end

-- Standing or crouching.  The game's own "is crouching" check answers the same either way (seen
-- in play), so the head's height above the ground is used: the highest bone of the character is
-- found once, and under 1.10 m counts as crouching.
local head_bone = nil
local function head_height(me)
    local px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
    local up = call("ENTITY::GET_ENTITY_HEIGHT_ABOVE_GROUND", "h,b->f32", me, false)
    if not pz or type(up) ~= "number" then return nil end
    if not head_bone then
        local best, best_z = nil, -1e9
        for i = 0, 199 do
            local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, i)
            if not ok then break end
            if type(z) == "number" and z == z and math.abs(z - pz) < 1.5 and z > best_z then best, best_z = i, z end
        end
        head_bone = best
        say("plant: head bone " .. tostring(best))
        if not best then return nil end
    end
    local ok, x, y, z = pcall(vise.native.call, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, head_bone)
    if not ok or type(z) ~= "number" then return nil end
    return z - (pz - up)
end
local function ducking(me)
    local h = head_height(me)
    return h ~= nil and h < 1.10, h   -- measured in play: standing 1.30 m, crouching 0.90 m
end
local function stance_name(me)
    local d, h = ducking(me)
    return string.format("%s (head %.2f m up)", d and "crouching" or "standing", h or -1), d
end

-- every scan: which door is here, how close its face is, and how many real bombs are on or near it
local function plant_scan(me, px, py, pz)
    plant_near = nil
    local best = PLANT.reach
    for _, ent in ipairs(found) do
        local st = doors[ent]
        if st and not st.done then
            local dx, dy, dz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ent, false)
            if dx then
                local d = math.sqrt((dx - px) ^ 2 + (dy - py) ^ 2 + (dz - pz) ^ 2)
                if d < best then best, plant_near = d, ent end
            end
        end
    end
    plant_face, plant_spot = nil, nil
    if plant_near then plant_face, plant_spot = face_distance(me, plant_near, px, py, pz) end
    plant_pos = { px, py, pz }
    -- bombs that are gone (went off, picked up, cleaned away) are forgotten; the rest are counted
    -- for the door when they lie within the same distance a blast has to be in to count
    local on_door, total = 0, 0
    local dx, dy, dz = nil, nil, nil
    if plant_near then dx, dy, dz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", plant_near, false) end
    for b in pairs(bombs) do
        if call("ENTITY::DOES_ENTITY_EXIST", "h->b", b) ~= true then
            bombs[b] = nil
        else
            total += 1
            if dx then
                local bx, by, bz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", b, false)
                if bx and math.sqrt((bx - dx) ^ 2 + (by - dy) ^ 2 + (bz - dz) ^ 2) <= CFG.blast_radius then on_door += 1 end
            end
        end
    end
    -- away from every door there is nothing to count against; the last count is kept
    if plant_near then
        if on_door ~= plant_on_door then say("plant: sticky bombs on or near the door: " .. on_door .. " (" .. total .. " out in all)") end
        plant_on_door = on_door
    end
end

local function plant_tick(dt, me)
    if not PLANT.enabled or not Prompt then return end
    plant.t += dt

    -- Every bomb that leaves the hand is noted, however it left (prompt, hand-plant, throw).
    local ammo = call("WEAPON::GET_PED_AMMO_BY_TYPE", "h,u32->i32", me, STICKY_AMMO)
    if type(ammo) == "number" then
        if plant_ammo == nil then say("plant: sticky bombs carried = " .. ammo) end
        if plant_ammo and ammo < plant_ammo then
            bomb_wait = 2.0
            plant.left_hand = true
        end
        plant_ammo = ammo
    end
    if bomb_wait > 0 then
        bomb_wait -= dt
        local b = new_bomb(me)
        if b then
            bombs[b] = true
            bomb_wait = 0
            if (plant.stage == "fire" or plant.stage == "after" or plant.stage == "stance" or plant.stage == "stance2") and plant.spot then
                settle = { bomb = b, wait = 1.2, spot = plant.spot, door = plant.ent, from = plant.from, heading = plant.heading }
            end
            say("plant: a sticky bomb left the hand and is being followed")
        elseif bomb_wait <= 0 then
            say("plant: a sticky bomb left the hand but was not found to follow")
        end
    end

    -- A bomb planted from the prompt, once it has settled: where it ended up against the door's face.
    -- One that went in behind the face (the game sometimes plants through this door) is brought
    -- back out onto the face, a move of a few centimetres.  Everything is logged per plant, as the
    -- record of which standing places work.
    if settle then
        settle.wait -= dt
        if settle.wait <= 0 then
            local sp, b = settle.spot, settle.bomb
            local bx, by, bz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", b, false)
            if bx then
                local out = (bx - sp.x) * sp.nx + (by - sp.y) * sp.ny          -- + in front of the face, - behind it
                local side = -(bx - sp.x) * sp.ny + (by - sp.y) * sp.nx
                local lx, ly, lz = call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", settle.door, bx, by, bz)
                local fx, fy, fz = nil, nil, nil
                if settle.from then fx, fy, fz = call("ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", settle.door, settle.from[1], settle.from[2], settle.from[3]) end
                say(string.format("plant: settled %.2f m %s the face, %.2f m to the side, %.2f m up; on the door at %.2f %.2f %.2f; player stood at %.2f %.2f %.2f facing %.2f",
                    math.abs(out), out >= 0 and "in front of" or "BEHIND", side, bz - sp.z, lx or 0, ly or 0, lz or 0, fx or 0, fy or 0, fz or 0, settle.heading or 0))
                -- the door's face exactly where the bomb is: a ray from a metre out, straight in at the bomb
                local ray = call("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
                    bx + sp.nx * 1.0, by + sp.ny * 1.0, bz, bx - sp.nx * 0.05, by - sp.ny * 0.05, bz, 511, me, 7)
                if ray and ray ~= 0 then
                    local hit, where, normal, ent = buffer.create(8), buffer.create(32), buffer.create(32), buffer.create(32)
                    local state = call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->u32", ray, hit, where, normal, ent, false)
                    if state and buffer.readi32(hit, 0) ~= 0 and string.sub(buffer.tostring(ent), 1, 16) == settle.door then
                        for _, step in ipairs({ 4, 8 }) do
                            local hx, hy = buffer.readf32(where, 0), buffer.readf32(where, step)
                            local depth = (hx - bx) * sp.nx + (hy - by) * sp.ny     -- how far the face is in front of the bomb
                            if depth == depth and depth > -0.1 and depth < 1.05 then
                                say(string.format("plant: the door's face is %.2f m in front of the bomb", depth))
                                if depth > 0.05 then
                                    call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", b, hx + sp.nx * 0.02, hy + sp.ny * 0.02, bz, false, false, false, -1.0)
                                    local cx, cy = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", b, false)
                                    say(string.format("plant: the bomb was inside the door; brought out onto the face (it moved %.2f m)",
                                        cx and math.sqrt((cx - bx) ^ 2 + (cy - by) ^ 2) or -1))
                                end
                                break
                            end
                        end
                    end
                end
            end
            settle = nil
        end
    end

    if plant.stage == "idle" then
        if plant.ent ~= plant_near then          -- another door, or walked away
            plant_drop_prompt()
            plant.ent = plant_near
        end
        local want = plant_near and plant_face and plant_face <= PLANT.close
            and (plant_ammo or 0) >= 1 and plant_on_door < CFG.blasts_needed
        if want and not plant.id then
            local id, why = Prompt.on(plant_near, "PLANT STICKY BOMB")
            plant.id = id
            if id then say("plant: prompt shown" .. (why and (", " .. why) or ""))
            else plant_say("noprompt", "plant: no prompt: " .. tostring(why)) end
        elseif not want and plant.id then
            plant_drop_prompt()
        elseif plant.id and not Prompt.exists(plant.id) then
            plant.id = nil                       -- the game dropped it; it is made again next tick
        end
        if plant.id and Prompt.pressed(plant.id) then
            plant_drop_prompt()
            plant.left_hand = false
            plant.tries, plant.presses, plant.next, plant.press_left = 0, 0, nil, 0
            local name, crouched = stance_name(me)
            plant.orig = crouched
            plant.spot, plant.from = plant_spot, plant_pos
            plant.heading = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me)
            -- The first bomb goes on in the stance the player is in.  With a bomb already on the door
            -- the other stance is used (standing <-> crouching): the look of a second charge set low
            -- or high, and the game will not plant twice in one spot.
            if plant_on_door >= 1 then
                local last = plant.last_stance
                if last == nil then last = crouched end
                plant.want = not last
            else
                plant.want = crouched
            end
            -- what was in the hand, to put back after the last bomb
            local wb = buffer.create(16)
            local got = call("WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,i32,b->b", me, wb, 0, false)
            local held = buffer.readu32(wb, 0)
            if held ~= 0 and held ~= STICKY_WEAPON then plant.held = held end
            plant.last_of_all = plant_on_door + 1 >= CFG.blasts_needed
            call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, STICKY_WEAPON, true, 0, false, false, 4)
            plant.stage, plant.t = "equip", 0
            say(string.format("plant: pressed %.2f m from the door's face, %d carried, %d on the door, %s, will plant %s; in hand 0x%08X (read %s)",
                plant_face or -1, plant_ammo or -1, plant_on_door, name, plant.want and "crouching" or "standing", held, tostring(got)))
        end
    elseif plant.stage == "equip" then
        if plant.t >= PLANT.equip_s then plant.stage, plant.t = "stance", 0 end
    elseif plant.stage == "stance" then
        -- Get into the stance wanted: look, press the crouch button if it is the other one, give it
        -- time, look again; up to three presses.
        if plant.t >= (plant.next or 0) then
            local name, crouched = stance_name(me)
            if crouched == plant.want then
                say("plant: stance ready: " .. name)
                plant.next = nil
                plant.stage, plant.t = "fire", 0
            elseif plant.presses >= 3 then
                say("plant: the crouch button did not change the stance in three presses: " .. name)
                plant.next = nil
                plant.stage, plant.t = "fire", 0
            else
                plant.presses += 1
                plant.press_left = 5
                plant.next = plant.t + PLANT.stance_s
                say("plant: stance is " .. name .. "; pressing crouch (" .. plant.presses .. ")")
            end
        end
        if (plant.press_left or 0) > 0 then
            plant.press_left -= 1
            feed(INPUT_DUCK)
        end
    elseif plant.stage == "fire" then
        feed(INPUT_AIM)
        feed(INPUT_AIM_2)
        local cyc = (plant.t - PLANT.circle_at) % 0.6
        if plant.t >= PLANT.circle_at and cyc < 0.10 then feed(INPUT_PLANT) end
        if plant.left_hand then
            local name, crouched = stance_name(me)
            plant.last_stance = crouched
            say(string.format("plant: bomb planted after %.1f s, %s", plant.t, name))
            plant.stage, plant.t = "after", 0
        elseif plant.t >= PLANT.try_s then
            plant.tries += 1
            if plant.tries < 2 then
                say("plant: the game did not plant here (" .. stance_name(me) .. "); trying the other stance")
                plant.want = not plant.want
                plant.presses = 0
                plant.stage, plant.t = "stance", 0
            else
                say("plant: no bomb left the hand in two tries; step to a clear part of the door")
                plant.stage, plant.t = "restore", 0
            end
        end
    elseif plant.stage == "after" then
        feed(INPUT_AIM)
        feed(INPUT_AIM_2)
        if plant.t >= PLANT.hold_after_s then plant.stage, plant.t = "restore", 0 end
    elseif plant.stage == "restore" then
        -- After the last bomb the sticky bombs leave the hand and what was held before comes back.
        if not plant.swap_done and plant.left_hand and plant.last_of_all and plant.held then
            plant.swap_done = true
            call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, plant.held, true, 0, false, false, 4)
            say(string.format("plant: last bomb; back in hand 0x%08X", plant.held))
            plant.held = nil
        end
        -- and back to the stance the player was in when the prompt was pressed
        if plant.t >= 0.5 and not plant.back_done then
            plant.back_done = true
            local name, crouched = stance_name(me)
            if crouched ~= plant.orig then
                plant.press_left = 5
                say("plant: stance is " .. name .. "; pressing crouch to put it back")
            end
        end
        if (plant.press_left or 0) > 0 then
            plant.press_left -= 1
            feed(INPUT_DUCK)
        end
        if plant.t >= 1.3 then
            plant.back_done, plant.swap_done = nil, nil
            plant.stage, plant.t = "idle", 0
        end
    end
end

vise.on_tick(function(dt)
    if not vise.native.available() then return end

    since_scan += dt * 1000
    now += dt
    if since_scan >= CFG.scan_ms then
        since_scan = 0
        local me = call("PLAYER::PLAYER_PED_ID", "->h")
        if not me or me == NO_HANDLE then return end
        local px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
        if not px then return end
        scan(px, py, pz, me)
        local okp, errp = pcall(plant_scan, me, px, py, pz)
        if not okp then plant_say("scanerr", "plant: scan failed: " .. tostring(errp)) end
        plant.me = me
    end
    if plant.me then
        local okt, errt = pcall(plant_tick, dt, plant.me)
        if not okt then plant_say("tickerr", "plant: failed: " .. tostring(errt)) end
    end

    -- Explosions last only a few ticks, so this part runs every tick.
    for _, ent in ipairs(found) do
        local st = doors[ent]
        if st and not st.done then
            local dx, dy, dz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", ent, false)
            if dx then
                local blast = false
                for tag = (CFG.explosion_tag < 0 and 0 or CFG.explosion_tag), (CFG.explosion_tag < 0 and 67 or CFG.explosion_tag) do
                    if call("FIRE::IS_EXPLOSION_IN_SPHERE", "i32,v3,f32->b", tag, dx, dy, dz, CFG.blast_radius) == true then
                        blast = true
                        break
                    end
                end
                if blast and not st.was_blast then   -- count each blast once
                    st.blasts += bombs_in_blast(dx, dy, dz)
                    say("bombs so far " .. st.blasts .. " of " .. CFG.blasts_needed)
                    if st.blasts >= CFG.blasts_needed then
                        st.done = open(ent)
                        if st.done and plant.ent == ent then plant_drop_prompt() plant.planted, plant.first = 0, nil end
                    end
                end
                st.was_blast = blast
            end
        end
    end
end)

say("ready: " .. CFG.blasts_needed .. " blast(s) open a vault door")
