-- vault_sticky.luau  (VISE Luau script, game build 1.0.2.1, single-player)
-- Blow a bank vault open. At a locked vault door the game's own prompt offers PLANT EXPLOSIVE:
-- one press walks the character in and she plants two shaped charges from a duffel bag (each
-- costs one sticky bomb). DETONATE CHARGES, or the normal detonate button, sets them off and the
-- door unlocks and swings open. Sticky bombs planted by hand or thrown still count the same.
--
-- Runs on VISE, and on ViceHook 0.31.0 or newer through its ViceLuau plugin (see VICEHOOK below).
-- On VISE it needs the prompt_helpers and game_ui libraries (scripts/lib); it always needs the vault_sticky folder
-- of sounds beside this file. Every native call goes
-- through pcall, so a call that fails logs a line to vise.log and does nothing else.

local CFG = {
    blasts_needed = 2,        -- sticky bombs it takes: 2 together (set them apart), or one after the other
    blast_radius  = 5.0,      -- metres from the door centre that count as "on the door"
    search_radius = 25.0,     -- how far from the player to look for a vault door
    scan_ms       = 500,      -- how often to look for a door when near one or active
    idle_scan_ms  = 2000,     -- how often to look for a door when idle and away from any vault
    explosion_tag = -1,       -- -1 = known blast kinds (BLAST_TAGS); a number = only that explosion kind
    ratio_flag    = false,    -- 3rd argument of _SET_DOOR_OPEN_RATIO
    ratio_mode    = 7,        -- 4th argument (7 is what the engine's own callers pass)
    log_probe     = true,     -- write what was found to vise.log
}

-- Explosion kinds seen in play ("blast kind" log: 1 = sticky bomb).
local BLAST_TAGS = { 1 }
local ACTIVE_BLAST_TAGS = if CFG.explosion_tag >= 0 then { CFG.explosion_tag } else BLAST_TAGS

-- 64-bit model hashes of the two vault doors (facts published by the OpenVault
-- project; no code of theirs is used here).
-- vise-validate: model-hash
local VAULT_MODELS = { "0x88F8E77793317CE0", "0xEE9320A659DC5F42" }

local NO_HANDLE = string.rep("\0", 16)
local NO_DOOR   = "0x0000000000000000"

local function say(msg) vise.log("[vault-sticky] " .. msg) end

-- ViceHook runs this same file. Three things differ there: it knows the calls below only by their
-- number, it has no VISE::_CREATE_OBJECT (the small Lua mod vault_breach_objects makes the bag and the
-- charges when asked), and the prompts are its own HUD prompts. On VISE nothing changes.
local VICEHOOK = false
do
    local ok, v = pcall(vise.version)
    VICEHOOK = ok and type(v) == "table" and string.find(tostring(v.engine), "ViceHook", 1, true) ~= nil
end
local ncall = vise.native.call
if VICEHOOK then
    local raw = vise.native.call
    local NUMBER = {
        ["ENTITY::_GET_ENTITY_ATTACHED_AT_SLOT"] = "0x198C46E39DEC3567",
        ["ENTITY::_GET_WORLD_ROTATION_OF_ENTITY_BONE"] = "0x8D09B8C0C54C5889",
        ["CAMERA::GET_GAMEPLAY_CAM_COORD"] = "0xF467A691A6ACDFDF",
        ["CAMERA::GET_GAMEPLAY_CAM_ROT"] = "0xA7D6A859FDAD2D4A",
        ["CAMERA::GET_GAMEPLAY_CAM_RELATIVE_HEADING"] = "0xFB7667553B540AC9",
        ["OBJECT::_GET_DOOR_FROM_ENTITY"] = "0x00D31BCE46639701",
        ["OBJECT::_GET_DOOR_OPEN_RATIO"] = "0x568293CB26F4DBBC",
        ["OBJECT::_IS_LOCKED_DOOR"] = "0x3ADEA79DDF95AD81",
        ["OBJECT::_IS_PROP_A_DOOR"] = "0xB462B7D1CCF5FD3E",
        ["OBJECT::_REQUEST_SET_DOOR_FLAGS"] = "0x395269F19E3F424E",
        ["OBJECT::_SET_DOOR_OPEN_RATIO"] = "0xD86113579EC79365",
    }
    ncall = function(name, sig, ...) return raw(NUMBER[name] or name, sig, ...) end
end

-- Stand-ins on ViceHook for the two VISE libraries.
local function vicehook_prompts()
    local P, all, last = {}, {}, 0
    local REACH = 2.2       -- metres: about where the game shows its own prompts
    local function hide(p)
        if p.id then pcall(vise.gameui.prompt_hide, p.id) end
        p.id, p.was = nil, false
    end
    local function add(p)
        last += 1
        all[last] = p
        return last
    end
    function P.at(x, y, z, text) return add({ x = x, y = y, z = z, text = text }) end
    function P.on(ent, text)
        if type(ent) ~= "string" or #ent ~= 16 or ent == NO_HANDLE then return nil, "not an entity handle" end
        return add({ ent = ent, text = text })
    end
    function P.exists(id) return all[id] ~= nil end
    function P.remove(id)
        if all[id] then hide(all[id]) all[id] = nil end
        return true
    end
    -- asked every tick: shows or hides the prompt by distance, and tells of each press once
    function P.pressed(id)
        local p = all[id]
        if not p then return false end
        local okm, me = pcall(ncall, "PLAYER::PLAYER_PED_ID", "->h")
        if not okm or not me or me == NO_HANDLE then hide(p) return false end
        local x, y, z = p.x, p.y, p.z
        if p.ent then
            local oke, there = pcall(ncall, "ENTITY::DOES_ENTITY_EXIST", "h->b", p.ent)
            if not oke or not there then hide(p) all[id] = nil return false end
            local okc
            okc, x, y, z = pcall(ncall, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", p.ent, false)
            if not okc then hide(p) return false end
        end
        local okp, mx, my, mz = pcall(ncall, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
        local near = okp and (mx - x) ^ 2 + (my - y) ^ 2 + (mz - z) ^ 2 <= REACH * REACH
        if not near then hide(p) return false end
        if not p.id then
            local ok, hud = pcall(vise.gameui.prompt, p.text)
            p.id = if ok and type(hud) == "number" then hud else nil
            p.was = true        -- a button already down when the prompt shows is not a press of it
            return false
        end
        -- "just pressed" is true for one frame only, and a script does not run in every frame: "is held" catches the rest
        local ok, just = pcall(vise.gameui.prompt_pressed, p.id)
        local okh, held = pcall(ncall, "0xFF799680DE19F1DC", "i32->b", p.id)
        local down = (ok and just == true) or (okh and held == true)
        local new = down and not p.was
        p.was = down
        return new
    end
    return P
end
local function vicehook_ui()
    return {
        notice = function(_, title, text, opts) return vise.gameui.notice("tip", title, text, nil, opts and opts.seconds or 5) end,
        update = function() end,
        hud = { clear = function(id) return vise.gameui.cancel(id) end },
    }
end

local function call(name, sig, ...)
    local r = table.pack(pcall(ncall, name, sig, ...))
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
local function bombs_in_blast(cx, cy, cz, kind)
    local hits = {}
    if not kind then
        for _, tag in ipairs(ACTIVE_BLAST_TAGS) do
            local ok, hit = pcall(ncall, "FIRE::IS_EXPLOSION_IN_SPHERE", "i32,v3,f32->b", tag, cx, cy, cz, CFG.blast_radius)
            if ok and hit == true then kind = tag break end
        end
    end
    if not kind then return 1 end
    for ix = -4, 4 do for iy = -4, 4 do for iz = -1, 5 do
        local x, y, z = cx + ix * 0.5, cy + iy * 0.5, cz + iz * 0.5
        local ok, hit = pcall(ncall, "FIRE::IS_EXPLOSION_IN_SPHERE", "i32,v3,f32->b", kind, x, y, z, 0.3)
        if ok and hit == true then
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
    local seen = {}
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
                say("door ahead noted, model " .. tostring(ahead_model))
            end
            doors[ahead].seen_at = now
        end
    end
    -- doors looked at in the last two minutes stay armed
    for ent, st in pairs(doors) do
        if st.seen_at and now - st.seen_at < 120 and not seen[ent] then
            seen[ent] = true
            found[#found + 1] = ent
        end
    end
    for _, model in ipairs(VAULT_MODELS) do
        local ent = call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h",
            px, py, pz, CFG.search_radius, model, 0, true)
        if not ent or ent == NO_HANDLE then
            ent = call("OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h",
                px, py, pz, CFG.search_radius, model, 0, false)
        end
        if ent and ent ~= NO_HANDLE then
            if not seen[ent] then
                seen[ent] = true
                found[#found + 1] = ent
            end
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
    -- told to any script that listens: a vault door was blown open
    pcall(function() vise.events.emit("vaultbreach.opened", { door = ent }) end)
    if CFG.log_probe then
        local locked = call("OBJECT::_IS_LOCKED_DOOR", "u64->b", door)
        local ratio  = call("OBJECT::_GET_DOOR_OPEN_RATIO", "u64->f32", door)
        say("opened: locked=" .. tostring(locked) .. " ratio=" .. tostring(ratio))
    end
    return true
end

-- ---------------------------------------------------------------------------------------------
-- PLANT prompt.  Standing right at a locked vault door with sticky bombs, the game's
-- own interaction prompt offers PLANT STICKY BOMB.  ONE press sets every bomb the door still needs
-- (v2, walk-in v3): the character walks to the standing place, then the first standing or crouching as the player is, then the other stance and the next one,
-- with nothing more to press.  Each plant is the game's own hand-plant:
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
    reach     = 5.5,      -- metres from the door's own point within which the door is "the one here"
    close     = 4.0,      -- metres from the door's face the prompt is offered (the character walks in from there)
    walk      = true,     -- v3: on a press the character first walks to the standing place and faces the door
    stand     = 0.35,     -- metres out from the door's face to stand (plants from 0.27 to 0.46 m all worked in play)
    walk_s    = 7.0,      -- the walk is given this long at most
    glory     = true,     -- v10: the cargo ship job's charge plant, with its charge and bag (see G_SPOTS)
    g_fwd     = 0.11,     -- metres the charge's middle is ahead of the middle of her two hands (v16: was 0.13)
    g_up      = 0.025,    -- metres the charge sits above the middle of her hands (v16: off the left hand's fingers)
    g_pin_fwd = 0.615,    -- metres: the pinned charge's middle ahead of her at the press
    g_pin_right = 0.0,    -- and to her right
    g_again   = 0.10,     -- v25: how far into the enter clip the reach for the next charge starts (0..1)
    g_show    = 0.20,     -- metres: the charge is seen once her left hand is this near it, coming out of the bag (v22)
    g_stand_pin = 0.73,   -- the same when the charge is pinned to her hand's prop bone (v17)
    g_stand   = 0.77,     -- metres out from the door's face to stand for it (her hands reach 0.64 m, the charge the rest)
    direct    = true,     -- v8: no aim stance at all.  The game's own plant clips are played on the character
                          -- and the bomb is put on the door as the hand reaches it.  If a clip set does not
                          -- load or a call fails, the button route below is used instead.
    hide_hud  = true,     -- v7: no HUD while the plant runs (the aim hints gave the button presses away)
    bend      = true,     -- v5: the next bomb of a press goes on LOW without a change of stance: the aim is
                          -- tipped down and the game's own plant bends the character to it.  The game keeps
                          -- its sticky-bomb plants by height (clip set gameplay@interaction_prop@inventory@
                          -- sticky_bomb@wall@front@stand@default: very_high, high, mid, low, ground).
    bend_rad  = 0.75,     -- how far the aim is tipped down, radians (0.40 put the bomb only 0.35 m lower: 1.38 -> 1.03 m)
    bend_s    = 1.2,      -- time given to tip it
    equip_s   = 0.9,      -- from equipping the sticky bomb to holding L2, at most (v4: sooner once it is in the hand)
    stance_s  = 0.55,     -- time given to stand up / crouch down before looking again
    circle_at = 0.25,     -- circle is pressed this long into the L2 hold, and again every 0.3 s
    circle_every = 0.3,
    try_s     = 3.4,      -- one try: if no bomb left the hand by then, the stance is changed and it is tried once more
    hold_after_s = 0.9,   -- L2 stays held this long after the bomb leaves the hand, so the move is not cut short
}
local STICKY_WEAPON, STICKY_AMMO = 0x25EAE03C, 0xF84B15C2
local INPUT_AIM, INPUT_AIM_2 = 0xF84FA74F, 0x406ADFAE   -- L2 (aim and accurate aim)
local INPUT_PLANT = 0x0AE69619                          -- circle while L2 is held with a sticky bomb (learned in play)
local INPUT_DUCK = 0xDB096B85
local INPUT_LOOK_UD = 0xD2047988                        -- the look stick, up and down (the name's hash, like the others)
local function cam_pitch()
    local ok, rx = pcall(ncall, "CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)   -- radians in this game
    if ok and type(rx) == "number" and rx == rx then return rx end
    return nil
end
-- v7: the game's HUD is off while the plant runs, so the aim hints (throw arc and the rest, bottom
-- right) do not show and it reads as one move.  The call is the game's own HUD switch, the one
-- VISE's photo mode example uses.  It is put back when the plant ends, and after 15 s whatever happens.
local hud_off_for = nil
local function hud(on)
    pcall(ncall, "0xE51744387071BD00", "b->", on)
    hud_off_for = if on then nil else 0
end
-- v8, the direct plant.  Names are hashed the way the game does (lower case, one-at-a-time).
local function jo(text)
    local h = 0
    for i = 1, #text do
        h = (h + string.byte(string.lower(text), i)) % 4294967296
        h = (h + bit32.lshift(h, 10)) % 4294967296
        h = bit32.bxor(h, bit32.rshift(h, 6))
    end
    h = (h + bit32.lshift(h, 3)) % 4294967296
    h = bit32.bxor(h, bit32.rshift(h, 11))
    return (h + bit32.lshift(h, 15)) % 4294967296
end
-- v9: two clip sets, tried in this order.
--  1. The bank job's own vault scene (story archive, scripted@story@ban_final@ig8_crack_vault, the
--     scene ..._plant_c4): the charge on the handle, then the one on the bottom hinge.  One clip a bomb.
--  2. The free-roam wall plant (enter + base clips), chest height and then low.
-- An entry a bomb: the clips, their lengths, when in the last one the hand is on the door ("at"),
-- and how high the bomb goes against the character's middle ("up").
local DSETS = {
    { name = "vault scene", set = jo("scripted@story@ban_final@ig8_crack_vault"), want = 0x1E1269C9, bombs = {
        { base = "c4_handle_if_last_lucia", bl = 1.90, at = 1.00, up = 0.10 },
        { base = "c4_bottom_hinge_if_last_lucia", bl = 3.03, at = 1.60, up = -0.55 },
    } },
    { name = "wall plant", set = jo("gameplay@interaction_prop@inventory@sticky_bomb@wall@front@stand@default"), want = 0x3A3F365D, bombs = {
        { enter = "fwd_mid_enter_sticky_bomb", base = "fwd_mid_base_sticky_bomb", el = 0.50, bl = 1.87, at = 0.30, up = 0.35 },
        { enter = "fwd_low_enter_lf", base = "fwd_low_base_lf", el = 0.57, bl = 1.80, at = 0.35, up = -0.30 },
    } },
}
local DSET_OK = DSETS[1].set == DSETS[1].want and DSETS[2].set == DSETS[2].want   -- the numbers the game's files give
local DSET = 0     -- the set in use
-- TASK::PLAY_ENTITY_SCRIPTED_ANIM(character, record): the 0x90-byte record VISE's own animation
-- code fills (clip set and clip at +0x08/+0x0C, phase, rate, weight, blends in seconds, length -1).
local function play_clip(me, clip)
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, DSET)
    buffer.writeu32(b, 0x0C, jo(clip))
    buffer.writef32(b, 0x10, 0.0)
    buffer.writef32(b, 0x14, 1.0)
    buffer.writef32(b, 0x18, 1.0)
    buffer.writef32(b, 0x20, 0.2)
    buffer.writef32(b, 0x24, 0.2)
    buffer.writei32(b, 0x28, -1)
    buffer.writef32(b, 0x50, -1.0)
    return pcall(ncall, "TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,buf->", me, b)
end
local function look(v) call("PAD::SET_CONTROL_VALUE_NEXT_FRAME", "i32,u32,f32->b", 0, INPUT_LOOK_UD, v) end
local Prompt = nil
do
    local ok, mod
    if VICEHOOK then ok, mod = true, vicehook_prompts() else ok, mod = pcall(require, "prompt_helpers") end
    if ok and type(mod) == "table" then Prompt = mod else say("prompt helper not loaded: " .. tostring(mod)) end
end
local plant = { ent = nil, id = nil, stage = "idle", t = 0, planted = 0, first = nil }
local plant_ammo, plant_ammo_logged, plant_near, plant_face, plant_on_door = nil, false, nil, nil, 0
local plant_spot, plant_pos = nil, nil   -- the point on the door's face ahead and which way the face looks; the player's place
local settle = nil                      -- a bomb just planted from the prompt, to be looked at once it has settled
local bombs = {}            -- every sticky bomb seen leaving the player's hand: handle -> true
local bomb_wait = 0         -- seconds left to look for a bomb that just left the hand
local plant_said = {}
local function plant_say(key, msg) if not plant_said[key] then plant_said[key] = true say(msg) end end
local function feed(control) call("PAD::SET_CONTROL_VALUE_NEXT_FRAME", "i32,u32,f32->b", 0, control, 1.0) end

-- The game's own walk-to (TASK_GO_STRAIGHT_TO_COORD).  In this game it takes the character and
-- then a ten-cell record by value, which VISE's own list writes as ten u64 slots.  The record, as
-- the story's scripts fill it: place (x, y | z), speed and time limit in ms, a zero and how near
-- is near enough, the heading to end on in radians, the rest zero.
local function f32bits(v)
    local b = buffer.create(4)
    buffer.writef32(b, 0, v)
    return buffer.readu32(b, 0)
end
local function cell(lo, hi) return string.format("0x%08X%08X", hi, lo) end
local function walk_to(me, x, y, z, heading, radius)
    return pcall(ncall, "TASK::TASK_GO_STRAIGHT_TO_COORD", "h,u64,u64,u64,u64,u64,u64,u64,u64,u64,u64->", me,
        cell(f32bits(x), f32bits(y)), cell(f32bits(z), 0),
        cell(f32bits(1.0), 7000), cell(0, f32bits(radius or 0.05)),
        cell(f32bits(heading), 0), 0, 0, 0, 0, 0)
end
local function turn_left(a, b) return math.abs((a - b + math.pi) % (2 * math.pi) - math.pi) end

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
            local ok, x, y, z = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, i)
            if not ok then break end
            if type(z) == "number" and z == z and math.abs(z - pz) < 1.5 and z > best_z then best, best_z = i, z end
        end
        head_bone = best
        say("plant: head bone " .. tostring(best))
        if not best then return nil end
    end
    local ok, x, y, z = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, head_bone)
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

-- v10, the charge plant.  The cargo ship job's own plant (the one with ALIGN and PLANT on screen:
-- clip set scripted@story@coa_ship@ig1_plant_bridge_explosive_rs2) is played on the character:
-- enter (the charge comes out of the bag), aim_NN_idle (held in both hands at the wall),
-- plant_NN_idle (pressed on), exit_NN.  NN is where on the wall: 04 is high, 06 is low.  The job's
-- own shaped charge (prop_am_cs_shapecharge_01a) is in her hands and stays on the door, and the
-- job's duffel bag (prop_am_con_bag_player_duffle_01a) is on her back the game's own way.  Each
-- charge costs one sticky bomb from the count carried.  The charges go off on the game's detonate
-- button, like sticky bombs, and count for the door like them.
local GSET = jo("scripted@story@coa_ship@ig1_plant_bridge_explosive_rs2")
local GSET_OK = GSET == 0x67B23D99
local G_SPOTS = { "01", "03" }      -- v19: the column straight ahead of her (high, low); was 04, 06
-- v18, measured in rehearsals with the charge pinned to PH_R_Hand: at the press each clip holds the
-- charge turned `skew` radians left of her facing, `fwd` m ahead and `right` m to her right
local G_PIN = {     -- from the nine-spot survey (check-v19-survey): where each clip holds the charge once pressed on
    ["01"] = { skew = 0.037, fwd = 0.593, right = -0.170, rel = 9, rel_t = 9 }, ["02"] = { skew = 0.075, fwd = 0.616, right = -0.177, rel = 9, rel_t = 9 },
    ["03"] = { skew = 0.099, fwd = 0.579, right = -0.202, rel = 9, rel_t = 9 },
    ["04"] = { skew = 0.358, fwd = 0.611, right = -0.140, rel = 9, rel_t = 9 }, ["06"] = { skew = 0.245, fwd = 0.605, right = -0.056, rel = 9, rel_t = 9 },
}
-- where she stands and faces so that this clip's charge ends square on the door at the spot
local function g_mark(sp, spot)
    local k = G_PIN[spot] or G_PIN["01"]
    local sq = math.atan2(sp.nx, -sp.ny)
    local h = sq - k.skew
    local f1, f2 = -math.sin(h), math.cos(h)
    return sp.x + sp.nx * 0.115 - f1 * k.fwd - f2 * k.right, sp.y + sp.ny * 0.115 - f2 * k.fwd + f1 * k.right, h, sq
end
local G_SLOT = jo("human_duffle_back")
local G_HAND = 126          -- the bone of the hand that holds the charge's grip (measured in play)
local G_CHARGE, G_BAG = "prop_am_cs_shapecharge_01a", "prop_am_con_bag_player_duffle_01a"
local G_CARRIER = "prop_am_cs_detonator_01a"   -- never seen: it only carries the detonate prompt (see g_carry)
local INPUT_DETONATE = 0x73846677
local UNARMED = 0x5595784F
local SLOW_K = 0.07         -- rehearsal: the time scale of the slow look
local SLOWLOOK = false
local REH_AHEAD = 2.6      -- rehearsal: how far ahead the pretend door is
local REH_GUN = 0x362C337E -- rehearsal: this is put in her hand first (what she held in play), nil = nothing
local REH_SKEW = nil       -- rehearsal: the pretend door is turned this far (radians), nil = straight ahead
local REH_CROUCH = false   -- rehearsal: start from a crouch
local REH_DEEP = nil       -- rehearsal: the pretend door is this much nearer at the low charge (metres), nil = flat
local REH_CAM = nil        -- rehearsal: the camera is turned this far round her (radians), nil = left alone
local INPUT_LOOK_LR = jo("INPUT_LOOK_LR")
local SURVEY = false
local SURVEY_SPOTS = { "01", "02", "03", "04", "05", "06", "07", "08", "09" }
local REHEARSE = false     -- check runs only: plays the whole plant by itself against a pretend door
local G = { want = {}, charges = {}, planted = {}, bag = nil, bag_on = false, bag_idle = 0, det_was = false, mute = 0 }

-- While she walks in and plants, the player's own buttons are held off (move, jump, aim, attack,
-- melee, sprint, get in, cover, the wheel, the phone), so a stray press cannot stop the clip.
local G_BLOCK = { 0x4D8FB4C1, 0xFDA83190, 0x7065027D, 0xB4E465B4, 0x8FD015D8, 0xD27782E3, 0xD9D0E1C0, 0xF84FA74F, 0x07CE1E61,
    0xB2F377E8, 0x215BD5F2, 0x2277FAE9, 0xADEAF48C, 0xB5EEEFB7, 0x8FFC75D6, 0xCEFD9220, 0xAC4BD4F1, 0x4CF871D0,
    jo("INPUT_COVER"), jo("INPUT_RELOAD"), jo("INPUT_DIVE"), jo("INPUT_SHOVE") }
local function g_block(duck_too)
    for _, c in ipairs(G_BLOCK) do pcall(ncall, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, c, true) end
    if duck_too then pcall(ncall, "PAD::DISABLE_CONTROL_ACTION", "i32,u32,b->", 0, INPUT_DUCK, true) end
end
-- The game shows a prompt only within about 2 m of the thing it hangs on.  This gives the point
-- of the line from the camera to a target that is nearest the player (never more than 1.8 m
-- from her): a hidden object put there carries the prompt, and on the screen it is on the target.
local function g_line_point(px, py, pz, tx, ty, tz)
    local far = math.sqrt((tx - px) ^ 2 + (ty - py) ^ 2 + (tz - pz) ^ 2)
    if far <= 1.6 then return tx, ty, tz end
    local okc, kx, ky, kz = pcall(ncall, "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    if not okc or type(kx) ~= "number" then kx, ky, kz = px, py, pz + 0.6 end
    local dx, dy, dz = tx - kx, ty - ky, tz - kz
    local l2 = dx * dx + dy * dy + dz * dz
    local t = if l2 > 0.01 then ((px - kx) * dx + (py - ky) * dy + (pz - kz) * dz) / l2 else 1
    t = math.clamp(t, 0.1, 1)
    local x, y, z = kx + dx * t, ky + dy * t, kz + dz * t
    local ox, oy, oz = x - px, y - py, z - pz
    local ol = math.sqrt(ox * ox + oy * oy + oz * oz)
    if ol > 1.8 then x, y, z = px + ox / ol * 1.8, py + oy / ol * 1.8, pz + oz / ol * 1.8 end
    return x, y, z
end
local function g_exists(h) return h ~= nil and call("ENTITY::DOES_ENTITY_EXIST", "h->b", h) == true end
local function g_delete(h)
    if g_exists(h) then pcall(ncall, "OBJECT::DELETE_OBJECT", "buf->", buffer.fromstring(h)) end
end
-- VISE's own "make an object" gives no handle: the object is asked for at a spot (under the floor,
-- out of sight) and looked for there until the game has made it.
local function g_ask(kind, x, y, z)
    local m = vise.mm3_64(if kind == "bag" then G_BAG elseif kind == "carrier" or kind == "pcar" then G_CARRIER else G_CHARGE)
    local ok, q
    if VICEHOOK then ok, q = pcall(vise.events.emit, "vaultbreach.make", { model = m, x = x, y = y, z = z }) q = 1
    else ok, q = pcall(ncall, "VISE::_CREATE_OBJECT", "u64,v3,b->i32", m, x, y, z, false) end
    if ok and q ~= 0 then G.want[#G.want + 1] = { kind = kind, m = m, x = x, y = y, z = z, t = 0 } end
    return ok and q ~= 0
end
local function g_poll(dt)
    for i = #G.want, 1, -1 do
        local w = G.want[i]
        w.t += dt
        local got = nil
        for _, mission in { true, false } do
            local ok, h = pcall(ncall, "OBJECT::GET_CLOSEST_OBJECT_OF_TYPE", "v3,f32,u64,u64,b->h", w.x, w.y, w.z, 0.2, w.m, 0, mission)
            if not got and ok and type(h) == "string" and h ~= NO_HANDLE and g_exists(h) then got = h end
        end
        if got then
            call("ENTITY::SET_ENTITY_COLLISION", "h,b,b,b->", got, false, false, false)
            if w.kind == "bag" then
                G.bag = got
                pcall(ncall, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", got, 0, false)   -- (v22) comes in softly once on her back
            elseif w.kind == "carrier" or w.kind == "pcar" then
                if w.kind == "pcar" then G.pcar = got else G.carrier = got end
                local okv, errv = pcall(ncall, "ENTITY::SET_ENTITY_VISIBLE", "h,b->", got, false)
                say("plant: prompt carrier hidden: " .. tostring(okv or errv))
            else
                G.charges[#G.charges + 1] = got
                pcall(ncall, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", got, 0, false)   -- (v22) not seen until her hand is on it
            end
            say(string.format("plant: the %s is made (%.1f s after asking)", w.kind, w.t))
            table.remove(G.want, i)
        elseif w.t > 8 then
            say("plant: no " .. w.kind .. " came in 8 s")
            table.remove(G.want, i)
        end
    end
end
-- one clip of the set on the character, placed at "origin" (where she stands and the way she faces)
local function g_play(who, clip, origin, flags, blend_in, blend_out, phase)
    local b = buffer.create(0x90)
    buffer.writeu32(b, 0x08, GSET)
    buffer.writeu32(b, 0x0C, jo(clip))
    if phase then buffer.writef32(b, 0x10, phase) end      -- v25: where in the clip it starts (0..1)
    buffer.writef32(b, 0x14, G.rate or 1.0)
    buffer.writef32(b, 0x18, 1.0)
    buffer.writef32(b, 0x20, blend_in or 0.15)
    buffer.writef32(b, 0x24, blend_out or 0.15)
    buffer.writei32(b, 0x28, -1)
    buffer.writeu32(b, 0x38, flags)
    buffer.writef32(b, 0x50, -1.0)
    if origin then
        buffer.writef32(b, 0x58, origin[1])
        buffer.writef32(b, 0x5C, origin[2])
        buffer.writef32(b, 0x60, origin[3])
        buffer.writef32(b, 0x70, origin[4])
    end
    local ok, err = pcall(ncall, "TASK::PLAY_ENTITY_SCRIPTED_ANIM", "h,buf->", who, b)
    return ok or err
end
-- the charge goes where the hand is, every frame, its flat side to the wall
local g_gap   -- (defined further down) how far a point is out from the door's real surface
local G_HANDS = { 117, 126, 342, 350 }   -- wrist and fingers of the left hand, then of the right (measured in play)
local function g_follow(me, charge, heading, dry)
    local fx, fy = -math.sin(heading), math.cos(heading)
    -- the middle of the two hands: the right hand holds it above the left, so the charge's middle is
    -- between them and 0.13 m ahead (its back end is then just in front of the palms)
    local n, mx, my, mz = 0, 0, 0, 0
    for _, b in ipairs(G_HANDS) do
        local ok, x, y, z = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, b)
        if ok and type(x) == "number" then n, mx, my, mz = n + 1, mx + x, my + y, mz + z end
    end
    local x, y, z
    if n == #G_HANDS then
        x, y, z = mx / n + fx * PLANT.g_fwd, my / n + fy * PLANT.g_fwd, mz / n + PLANT.g_up
    else
        local ok, bx, by, bz = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, G_HAND)
        if not ok or type(bx) ~= "number" then return end
        x, y, z = bx + fx * 0.08, by + fy * 0.08, bz - 0.02
    end
    -- never into the door: while it is held and pressed on, its flat side (0.115 m ahead of its
    -- middle) stops at the door's real surface, the same rule as for a charge left on the door
    local sp = plant.spot
    if sp then
        local gap = g_gap(me, x, y, z, sp.nx, sp.ny) or ((x - sp.x) * sp.nx + (y - sp.y) * sp.ny)
        if gap < 0.115 and gap > -0.6 then
            x, y = x + sp.nx * (0.115 - gap), y + sp.ny * (0.115 - gap)
            G.held_back = math.max(G.held_back or 0, 0.115 - gap)
        end
    end
    G.last = { x, y, z }
    if dry then return x, y, z end
    call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", charge, x, y, z, false, false, false)
    call("ENTITY::SET_ENTITY_HEADING", "h,f32->", charge, heading)
end
-- v17: the mission's own way. The clips move a prop-holder bone of her right hand (PH_R_Hand):
-- the charge pinned to it with no offset comes out of the bag in her right hand, is gripped where
-- the clip's fingers close, and sits under the buttons she presses at the end. Without that bone
-- (or if the pin does not hold) the charge follows her hands as before.
local function g_ph(me)
    if G.ph == nil then
        G.ph = false
        local ok, ix = pcall(ncall, "ENTITY::GET_ENTITY_BONE_INDEX_BY_NAME", "h,u32->i32", me, jo("PH_R_Hand"))
        if ok and type(ix) == "number" and ix >= 0 then G.ph = ix end
        say("plant: her right hand's prop bone: " .. tostring(G.ph))
    end
    return G.ph
end
local function g_stand_m(me) return if g_ph(me) then PLANT.g_stand_pin else PLANT.g_stand end
local function g_hold(me, charge, heading)
    local ph = g_ph(me)
    if not ph then return g_follow(me, charge, heading) end
    local pin = G.pin
    if not pin or pin.h ~= charge then
        local ok = pcall(ncall, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", charge, me, ph, 0, 0, 0, 0, 0, 0, false, false, false, false, 2)
        pin = { h = charge, n = 0 }
        G.pin = pin
        if not ok then G.ph = false say("plant: the pin call failed; the charge follows her hands") return g_follow(me, charge, heading) end
    end
    pin.n += 1
    if pin.n == 3 then
        local oka, att = pcall(ncall, "ENTITY::IS_ENTITY_ATTACHED_TO_ENTITY", "h,h->b", charge, me)
        say("plant: charge pinned to her right hand: " .. tostring(oka and att))
        if not (oka and att) then G.ph = false G.pin = nil return g_follow(me, charge, heading) end
    end
    local x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", charge, false)
    if type(x) == "number" then
        G.last = { x, y, z }
        local sp = plant.spot
        if sp and (plant.stage == "g_aim" or plant.stage == "g_plant") then
            -- v36: never into the door while pinned either. Where the door's surface at the charge
            -- lies nearer than the clip presses to (a raised part: the low charge went 4.4 cm in and
            -- was pushed back out as she let go), the charge stops at the surface in her hand: it
            -- is pinned that much further out along the door's normal, her hand presses on.
            local plane = (x - sp.x) * sp.nx + (y - sp.y) * sp.ny
            local gap = nil
            if plane < 0.30 and plane > -0.3 then
                gap = g_gap(me, x, y, z, sp.nx, sp.ny)
                if REHEARSE and REH_DEEP and plant.g_low then gap = plane - REH_DEEP end
            end
            if gap and gap > -0.2 and gap < 0.5 then
                local out = pin.out or 0
                local need = math.clamp(out + (0.115 - gap) * 0.8, 0, 0.12)
                if need < 0.0008 then need = 0 end
                if math.abs(need - out) > 0.0005 then
                    local okl, lx, ly, lz = pcall(ncall, "ENTITY::GET_OFFSET_FROM_ENTITY_GIVEN_WORLD_COORDS", "h,v3->v3", charge, x + sp.nx, y + sp.ny, z)
                    if okl and type(lx) == "number" and type(lz) == "number" and math.abs(lx * lx + ly * ly + lz * lz - 1) < 0.05 then
                        local oka = pcall(ncall, "ENTITY::ATTACH_ENTITY_TO_ENTITY", "h,h,i32,v3,v3,b,b,b,b,i32->", charge, me, ph, lx * need, ly * need, lz * need, 0, 0, 0, false, false, false, false, 2)
                        if oka then pin.out = need end
                    elseif not pin.said then
                        pin.said = true
                        say("plant: the door's way in the hand's own measure was not read (" .. tostring(okl) .. " " .. tostring(lx) .. "); the charge is seated as she lets go")
                    end
                end
                G.held_back = math.max(G.held_back or 0, pin.out or 0)
            end
        end
    end
end
-- v11: sounds (the mod's own short WAV files, played at the charge through VISE's audio)
local g_snd_said = false
local function g_snd(name, x, y, z)
    local a = vise.audio
    local ok, id = false, nil
    if type(a) == "table" and type(a.play_at) == "function" then
        ok, id = pcall(a.play_at, "vault_sticky/" .. name .. ".wav", x, y, z, { volume = 1.6, near = 4, far = 45 })
    end
    if not g_snd_said then
        g_snd_said = true
        say("sound: first one (" .. name .. ") played: " .. tostring(ok and id ~= nil))
    end
end
-- the game's own grey help box (top left, gone by itself after a few seconds), through VISE's
-- GameUI "tip"; on a build without that bridge nothing is shown
local GameUI = nil
do
    local ok, mod
    if VICEHOOK then ok, mod = true, vicehook_ui() else ok, mod = pcall(require, "game_ui") end
    if ok and type(mod) == "table" then GameUI = mod end
end
local function g_tip(text, seconds)
    if not GameUI then return end
    local ok, id, why = pcall(GameUI.notice, "tip", "", text, { seconds = seconds })
    plant_say("tip", "help box shown: " .. tostring(ok and id) .. " " .. tostring(why or ""))
    G.tip_id = if ok and type(id) == "number" then id else nil
end
-- the help box goes away the moment the charges are set off
local function g_tip_clear()
    local id = G.tip_id
    G.tip_id = nil
    if not id or not GameUI or type(GameUI.hud) ~= "table" or type(GameUI.hud.clear) ~= "function" then return end
    local ok, done, why = pcall(GameUI.hud.clear, id)
    say("help box cleared: " .. tostring(ok and done) .. " " .. tostring(why or (not ok and done) or ""))
end
-- the bag: brought up behind her back and put on the game's own way; called every tick from the
-- press on until it is on
local function g_bag_step(me, px, py, pz, fx, fy)
    if not G.bag or G.bag_on then return end
    if not G.bag_t then
        G.bag_t = now
        call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", G.bag, px - fx * 0.35, py - fy * 0.35, pz + 0.25, false, false, false)
    elseif not G.bag_asked and now >= G.bag_t + 0.1 then
        G.bag_asked = now
        local ok, err = pcall(ncall, "TASK::TASK_CARRIABLE", "h,u32,h,u32,i32->", G.bag, 0xF381087C, me, G_SLOT, 0)
        say("plant: bag put-on asked (" .. tostring(ok or err) .. ")")
    elseif G.bag_asked then
        local on = call("ENTITY::_GET_ENTITY_ATTACHED_AT_SLOT", "h,u32->h", me, G_SLOT)
        if on and on ~= NO_HANDLE then
            G.bag_on = true
            G.bag_fade = now
            say(string.format("plant: bag on her back %.2f s after it was brought up", now - G.bag_t))
        elseif now >= G.bag_asked + 1.5 then
            G.bag_t, G.bag_asked = nil, nil     -- once more
        end
    end
end
-- a bag of the game's own already on her back (not ours): then ours is not made, and hers is never touched
local function g_has_bag(me)
    local on = call("ENTITY::_GET_ENTITY_ATTACHED_AT_SLOT", "h,u32->h", me, G_SLOT)
    return on ~= nil and on ~= NO_HANDLE and on ~= 0 and on ~= G.bag
end
-- where the door's surface really is at a charge's spot: a ray straight in along the way the face
-- looks, at the charge's own height.  Gives how far out from the surface the point is.
function g_gap(me, x, y, z, nx, ny)
    local ray = call("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
        x + nx * 0.6, y + ny * 0.6, z, x - nx * 0.7, y - ny * 0.7, z, 511, me, 7)
    if not ray or ray == 0 then return nil end
    local hit, where, normal, ent = buffer.create(8), buffer.create(32), buffer.create(32), buffer.create(32)
    local state = call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->u32", ray, hit, where, normal, ent, false)
    if not state or buffer.readi32(hit, 0) == 0 then return nil end
    for _, step in ipairs({ 4, 8 }) do
        local hx, hy = buffer.readf32(where, 0), buffer.readf32(where, step)
        local gap = (x - hx) * nx + (y - hy) * ny
        if gap == gap and math.abs(gap) <= 0.75 and math.abs((x - hx) * ny - (y - hy) * nx) < 0.05 then return gap end
    end
    return nil
end
local function g_drop_bag()
    g_delete(G.bag)
    G.bag, G.bag_on, G.bag_idle, G.bag_t, G.bag_asked = nil, false, 0, nil, nil
end
-- The charges go off: three quick beeps from the detonator, then an explosion at each charge
-- (the kind a sticky bomb makes, so it sounds and looks like one), a moment apart, and the door
-- is told how many went off on it.
-- The detonate prompt, seen next to the charges from any distance.  The game only shows a prompt
-- within about 2 m of the thing it hangs on, so it hangs on a hidden object that is kept on the
-- line from the camera to the charges, at the point of that line nearest the player: on the screen
-- that is exactly where the charges are.
local function g_carry(me)
    if not g_exists(G.carrier) then return false end
    local n, cx, cy, cz = 0, 0, 0, 0
    for _, c in ipairs(G.planted) do
        local x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", c.h, false)
        if x then n, cx, cy, cz = n + 1, cx + x, cy + y, cz + z end
    end
    local px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
    local okc, kx, ky, kz = pcall(ncall, "CAMERA::GET_GAMEPLAY_CAM_COORD", "->v3")
    if n == 0 or not px then return false end
    cx, cy, cz = cx / n, cy / n, cz / n
    local far = math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2 + (cz - pz) ^ 2)
    G.det_far = far
    -- only while she can see the charges with nothing in the way (looked at four times a second):
    -- a ray from her to a point just in front of them
    if now >= (G.los_t or 0) then
        G.los_t = now + 0.25
        local c1 = G.planted[1]
        local ax, ay = cx + (c1.nx or 0) * 0.35, cy + (c1.ny or 0) * 0.35
        -- clear when nothing is between the charges and her, or between them and the camera; and
        -- only called blocked after three looks in a row say so (people walk through)
        local function blocked(sx, sy, sz)
            local ray = call("SHAPETEST::START_EXPENSIVE_SYNCHRONOUS_SHAPE_TEST_LOS_PROBE", "v3,v3,i32,h,i32->i32",
                sx, sy, sz, ax, ay, cz, 511, me, 7)
            if not ray or ray == 0 then return false end
            local hit, where, normal, ent = buffer.create(8), buffer.create(32), buffer.create(32), buffer.create(32)
            local state = call("SHAPETEST::GET_SHAPE_TEST_RESULT", "i32,buf,buf,buf,buf,b->u32", ray, hit, where, normal, ent, false)
            return state ~= nil and buffer.readi32(hit, 0) ~= 0
        end
        local clear = true
        if far > 2.5 then
            clear = not blocked(px, py, pz + 0.5)
            if not clear and okc and type(kx) == "number" then clear = not blocked(kx, ky, kz) end
        end
        if clear then G.los_no = 0 else
            G.los_no = (G.los_no or 0) + 1
            if G.los_no < 3 and G.los ~= false then clear = true end
        end
        if clear ~= G.los then say(string.format("charge: charges in plain sight: %s (%.1f m off)", tostring(clear), far)) end
        G.los = clear
    end
    local x, y, z = cx, cy, cz
    if not G.los then
        z = cz - 30                     -- out of sight: no prompt
    elseif far > 1.6 and far <= 80 and okc and type(kx) == "number" then
        local dx, dy, dz = cx - kx, cy - ky, cz - kz
        local l2 = dx * dx + dy * dy + dz * dz
        local t = if l2 > 0.01 then ((px - kx) * dx + (py - ky) * dy + (pz - kz) * dz) / l2 else 1
        t = math.clamp(t, 0.1, 1)
        x, y, z = kx + dx * t, ky + dy * t, kz + dz * t
        local ox, oy, oz = x - px, y - py, z - pz
        local ol = math.sqrt(ox * ox + oy * oy + oz * oz)
        if ol > 1.8 then x, y, z = px + ox / ol * 1.8, py + oy / ol * 1.8, pz + oz / ol * 1.8 end
    elseif far > 80 then
        z = cz - 30
    end
    call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", G.carrier, x, y, z, false, false, false)
    return true
end
local function g_det_start(how, fuse)
    if G.det or #G.planted == 0 then return end
    say("charge: detonate (" .. how .. ")")
    g_tip_clear()
    G.det = { t = 0, i = 0, credit = {}, fuse = fuse or 0.40, beep = 0.5 }
    if G.det_prompt and Prompt then pcall(Prompt.remove, G.det_prompt) end
    G.det_prompt = nil
    local c = G.planted[1]
    local x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", c.h, false)
    if x then
        g_snd("trigger", x, y, z)
        G.vault = { x = x + (c.nx or 0) * 0.35, y = y + (c.ny or 0) * 0.35, z = z }
        G.keep_t, G.keep_seen = nil, nil
    end
end
local function g_det_step(dt)
    local d = G.det
    d.t += dt
    if d.t < d.fuse and d.t >= d.beep and #G.planted > 0 then      -- a long fuse beeps every half second
        d.beep += 0.5
        local x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", G.planted[1].h, false)
        if x then g_snd("trigger", x, y, z) end
    end
    if d.t < d.fuse + d.i * 0.14 then return end
    local c = table.remove(G.planted, 1)
    if c then
        d.i += 1
        local x, y, z = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", c.h, false)
        if x then
            local ok, err = pcall(ncall, "FIRE::ADD_EXPLOSION", "v3,i32,f32,b,b,f32->", x, y, z, 1, 1.0, true, false, 1.0)
            say(string.format("charge: set off at %.2f %.2f %.2f (%s)", x, y, z, tostring(ok or err)))
        end
        g_delete(c.h)
        if c.door then d.credit[c.door] = (d.credit[c.door] or 0) + 1 end
        G.mute = now + 3
        return
    end
    for ent, n in pairs(d.credit) do
        local st = doors[ent]
        if st and not st.done then
            st.blasts += n
            say("bombs so far " .. st.blasts .. " of " .. CFG.blasts_needed .. " (charges)")
            if st.blasts >= CFG.blasts_needed then
                st.done = open(ent)
                if st.done and plant.ent == ent then plant_drop_prompt() plant.planted, plant.first = 0, nil end
            end
        end
    end
    G.det = nil
    g_delete(G.carrier)
    G.carrier = nil
    -- (v22) the bag is hers to keep: it holds the money, and the game treats it as her stash bag
    if G.bag_on then say("bag: kept on after the blast") else g_drop_bag() end
end
local function g_unload()
    if G.pin and g_exists(G.pin.h) then
        pcall(ncall, "ENTITY::DETACH_ENTITY", "h,b,b->", G.pin.h, false, false)
    end
    G.pin = nil
    for _, h in ipairs(G.charges) do g_delete(h) end
    for _, c in ipairs(G.planted) do g_delete(c.h) end
    if not G.bag_on then g_delete(G.bag) end
    g_delete(G.carrier)
    g_delete(G.pcar)
    if G.det_prompt and Prompt then pcall(Prompt.remove, G.det_prompt) end
    pcall(g_tip_clear)
    -- stop any looping aim/plant idle clip, hold-last-frame enter clip, or walk task if unloaded mid-plant
    if plant.stage ~= "idle" then
        local me = plant.me
        if not me or me == NO_HANDLE then
            local okm, ped = pcall(ncall, "PLAYER::PLAYER_PED_ID", "->h")
            if okm and type(ped) == "string" and ped ~= NO_HANDLE then me = ped end
        end
        if me and me ~= NO_HANDLE then
            if plant.g_playing and plant.g_clip then
                pcall(ncall, "TASK::STOP_ANIM_TASK", "h,u32,u32,f32->", me, GSET, jo(plant.g_clip), 4.0)
            end
            pcall(ncall, "TASK::CLEAR_PED_TASKS", "h,b->", me, false)
            if plant.held then
                pcall(ncall, "WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, plant.held, true, 0, false, false, 4)
            end
        end
    end
    if G.slowlook and G.slowlook.on then
        pcall(ncall, "MISC::SET_TIME_SCALE", "f32->", 1.0)
    end
    -- nothing ticks after this: the HUD's fifteen-second safety would never run
    if hud_off_for then pcall(hud, true) end
    pcall(plant_drop_prompt)
end

local function is_active()
    return #found > 0 or #G.planted > 0 or plant.stage ~= "idle" or G.det ~= nil or REHEARSE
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
    for _, c in ipairs(G.planted) do
        total += 1
        if plant_near and c.door == plant_near then on_door += 1 end
    end
    -- away from every door there is nothing to count against; the last count is kept
    if plant_near then
        if on_door ~= plant_on_door then say("plant: sticky bombs on or near the door: " .. on_door .. " (" .. total .. " out in all)") end
        plant_on_door = on_door
    end
end

local function plant_tick(dt, me)
    if not PLANT.enabled or not Prompt then return end
    local active = is_active()
    -- v34: the stage clock runs on the game's own time. Under about 30 frames a second the game
    -- slows down instead of taking bigger steps, so the clips fell behind a real-time clock and a
    -- charge was let go before the press had come to rest (7 degrees and 5 cm off).
    local pdt = dt
    if active then
        local okg, gt = pcall(ncall, "MISC::GET_GAME_TIMER", "->i32")
        if okg and type(gt) == "number" then
            local last = G.gt_last
            G.gt_last = gt
            if last then
                local g = (gt - last) / 1000
                if g > dt * 0.02 and g <= dt * 1.1 then pdt = g end
            end
        end
        if plant.stage ~= "idle" then
            G.clk_real, G.clk_game = (G.clk_real or 0) + dt, (G.clk_game or 0) + pdt
        elseif G.clk_real then
            if G.clk_real > 1 then say(string.format("clock: the plant took %.1f s of the game's time in %.1f s of real time", G.clk_game, G.clk_real)) end
            G.clk_real, G.clk_game = nil, nil
        end
    else
        G.gt_last = nil
        if G.clk_real then
            if G.clk_real > 1 then say(string.format("clock: the plant took %.1f s of the game's time in %.1f s of real time", G.clk_game, G.clk_real)) end
            G.clk_real, G.clk_game = nil, nil
        end
    end
    if REHEARSE and SLOWLOOK then      -- SLOW LOOK (rehearsal): the plant clips at a fifth of the speed, the stage clock with them
        local st = plant.stage
        local slow = st == "walk" or st == "g_prep" or st == "g_enter" or st == "g_aim" or st == "g_plant" or st == "g_exit"
        local S = G.slowlook or { on = false, ref = pdt, n = 0, sum = 0, k = 1 }
        G.slowlook = S
        if slow ~= S.on then
            S.on, S.n, S.sum, S.k = slow, 0, 0, 1
            pcall(ncall, "MISC::SET_TIME_SCALE", "f32->", if slow then SLOW_K else 1.0)
            say("SLOW LOOK: time scale " .. (if slow then tostring(SLOW_K) else "1.0"))
        end
        if slow then
            S.n += 1
            S.sum += pdt
            if S.n == 6 then
                S.k = if S.sum / 6 < S.ref * 0.5 then 1 else SLOW_K       -- is dt already the slowed time?
                say(string.format("SLOW LOOK: tick %.3f s now, %.3f s before; stage clock factor %.1f", S.sum / 6, S.ref, S.k))
            end
            plant.t += pdt * S.k
        else
            S.ref = S.ref * 0.9 + pdt * 0.1
            plant.t += pdt
        end
    else
        plant.t += pdt
    end

    -- v10 upkeep: objects asked for, the detonate button, old charges, the bag
    if #G.want > 0 then g_poll(dt) end
    if GameUI then pcall(GameUI.update) end
    -- a charge costs one sticky bomb: the count carried is set one lower, the ways the game's own
    -- scripts write it tried in turn until the count is seen to drop
    if G.take then
        local k = G.take
        k.t += dt
        if type(plant_ammo) == "number" and plant_ammo <= k.want then
            say(string.format("plant: one sticky bomb taken from the count carried (now %d, way %d)", plant_ammo, k.i))
            G.take = nil
        elseif k.t >= k.i * 0.3 then
            k.i += 1
            local ways = { { "h,u32,i32,u32->", "used" }, { "h,u32,i32,u32->", "set_amount" }, { "h,u32,i32,u32->", "dropped" } }   -- "used" is the one that worked in play
            local w = ways[k.i]
            if not w then
                say("plant: the count carried would not go down (still " .. tostring(plant_ammo) .. ")")
                G.take = nil
            else
                pcall(ncall, "WEAPON::SET_PED_AMMO_BY_TYPE", w[1], me, STICKY_AMMO, k.want, jo(w[2]))
            end
        end
    end
    for i = #G.planted, 1, -1 do
        local c = G.planted[i]
        c.t += dt
        if not g_exists(c.h) then table.remove(G.planted, i)
        elseif c.t > 900 then g_delete(c.h) table.remove(G.planted, i) end
    end
    if G.det then
        g_det_step(dt)
    elseif #G.planted > 0 then
        local okd, down = pcall(ncall, "PAD::IS_CONTROL_PRESSED", "i32,u32->b", 0, INPUT_DETONATE)
        down = okd and down == true
        if down and not G.det_was and plant.stage == "idle" then g_det_start("the detonate button") end
        G.det_was = down
        -- on screen: the game's own prompt, DETONATE CHARGES, hung 3 m out from the charges (the game
        -- shows it within about 2 m of that point, so from 1 to 5 m off the door); pressed there, the
        -- charges go off after a 2 s fuse.  The detonate button sets them off from anywhere.
        if plant.stage == "idle" and not G.det then
            local carried = g_carry(me)
            if not G.det_prompt then
                local c = G.planted[1]
                local cx, cy, cz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", c.h, false)
                if cx then
                    local id, why
                    if carried then id, why = Prompt.on(G.carrier, "DETONATE CHARGES")
                    elseif c.nx then id, why = Prompt.at(cx + c.nx * 3.0, cy + c.ny * 3.0, cz - 0.2, "DETONATE CHARGES")
                    else id, why = Prompt.on(c.h, "DETONATE CHARGES") end
                    G.det_prompt = id
                    plant_say("detprompt", "charge: detonate prompt made: " .. tostring(id ~= nil) .. " " .. tostring(why or "") .. (if carried then " (carried next to the charges)" else " (fixed place)"))
                end
            elseif not Prompt.exists(G.det_prompt) then
                G.det_prompt = nil
            elseif Prompt.pressed(G.det_prompt) then
                -- pressed close by, a 2 s fuse to get back; from a distance, at once
                local fuse = if (G.det_far or 0) < 7 then 2.0 else nil
                say(string.format("charge: prompt pressed %.1f m from the charges", G.det_far or -1))
                g_det_start("the on-screen prompt", fuse)
            end
        end
    elseif G.pcar and not plant_near and not plant.id and plant.stage == "idle" and #G.want == 0 then
        g_delete(G.pcar)                -- no vault door near any more
        G.pcar, G.pcar_t = nil, nil
    elseif G.carrier and plant.stage == "idle" and #G.want == 0 then
        g_delete(G.carrier)             -- no charges out any more
        G.carrier = nil
    elseif G.bag_on and plant.stage == "idle" and now >= (G.slot_t or 0) then
        -- (v22) never taken away again.  If it is no longer on her back (she put it down, or the
        -- game gave her another), it is left where it is and forgotten.
        G.slot_t = now + 1.0
        local on = call("ENTITY::_GET_ENTITY_ATTACHED_AT_SLOT", "h,u32->h", me, G_SLOT)
        if on ~= G.bag then
            say("bag: no longer the one on her back; left alone")
            G.bag, G.bag_on, G.bag_idle, G.bag_t, G.bag_asked = nil, false, 0, nil, nil
        end
    elseif G.bag and not G.bag_on and plant.stage == "idle" and not plant.id and #G.want == 0 then
        G.bag_idle += dt
        if G.bag_idle > 30 then g_drop_bag() end     -- made for a prompt that was never pressed
    end
    if #G.charges > 0 and plant.stage == "idle" and not plant.id and #G.want == 0 then    -- made for a prompt that was never pressed
        G.spare_t = (G.spare_t or 0) + dt
        if G.spare_t > 30 then
            for _, h in ipairs(G.charges) do g_delete(h) end
            G.charges, G.spare_t = {}, nil
        end
    else G.spare_t = nil end
    if G.bag_fade then
        local k = (now - G.bag_fade) / 0.4
        if k >= 1 or not g_exists(G.bag) then
            if g_exists(G.bag) then pcall(ncall, "ENTITY::RESET_ENTITY_ALPHA", "h->", G.bag) end
            G.bag_fade = nil
        else
            pcall(ncall, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", G.bag, math.floor(255 * k), false)
        end
    end
    if now >= (G.slotlog_t or 0) then       -- what is on her back, said when it changes (to learn the game's own bags)
        G.slotlog_t = now + 2.0
        local on = call("ENTITY::_GET_ENTITY_ATTACHED_AT_SLOT", "h,u32->h", me, G_SLOT)
        local key = if type(on) == "string" and on ~= NO_HANDLE then on else "none"
        if key ~= (G.slot_was or "none") then
            G.slot_was = key
            local model = if key ~= "none" then call("ENTITY::GET_ENTITY_MODEL", "h->u64", on) else nil
            say("bag: on her back now: " .. (if key == "none" then "nothing" else "model " .. tostring(model) .. (if on == G.bag then " (the mod's bag)" else " (not the mod's)")))
        end
    end
    if REHEARSE then
        G.rt = (G.rt or 0) + dt
        -- starts from a crouch: the start-up script's jump taps are held off first, or she is up again
        if G.rt > 20 and not G.r1 then g_block(false) end
        if REH_CAM and G.rt > 14 and not G.r_done then      -- the camera brought round to her side, and kept there
            local okc, rel = pcall(ncall, "CAMERA::GET_GAMEPLAY_CAM_RELATIVE_HEADING", "->f32")
            if okc and type(rel) == "number" then
                local C = G.cam or { dir = 1, n = 0, said = 0 }
                G.cam = C
                local err = ((REH_CAM - rel + math.pi) % (2 * math.pi)) - math.pi
                if math.abs(err) > 0.04 then
                    if C.last and math.abs(err) > C.last + 0.001 then
                        C.n += 1
                        if C.n > 10 and not C.locked then C.dir, C.n = -C.dir, 0 end
                    else C.n = 0 end
                    call("PAD::SET_CONTROL_VALUE_NEXT_FRAME", "i32,u32,f32->b", 0, INPUT_LOOK_LR, C.dir * math.clamp(err * 1.5, -1, 1))
                else        -- a touch of the stick all the time, or the game's idle camera takes over
                    call("PAD::SET_CONTROL_VALUE_NEXT_FRAME", "i32,u32,f32->b", 0, INPUT_LOOK_LR, 0.15 * math.sin(G.rt * 4))
                end
                C.last = math.abs(err)
                if math.abs(err) < 0.08 then C.locked = true end
                if G.rt >= C.said then
                    C.said = G.rt + 3
                    say(string.format("REHEARSAL: camera %.2f round her (wanted %.2f, stick way %d)", rel, REH_CAM, C.dir))
                end
            end
        end
        if REH_CROUCH and G.rt > 23 and G.rt < 23.2 then feed(INPUT_DUCK) end
        if REH_GUN and G.rt > 21 and not G.r_gun then      -- the gun she holds in play is in her hand first
            G.r_gun = true
            call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, REH_GUN, true, 0, false, false, 4)
        end
        if G.rt > 25.5 and not G.r_crouch then
            G.r_crouch = true
            say("REHEARSAL: before the plant she is " .. stance_name(me))
        end
        if not G.r1 and G.rt > 26 and plant.stage == "idle" then
            G.r1 = true
            local px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
            local h = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me) or 0
            local fx, fy = -math.sin(h), math.cos(h)
            plant.ent = nil
            plant.spot = { x = px + fx * REH_AHEAD, y = py + fy * REH_AHEAD, z = pz, nx = -fx, ny = -fy }
            if REH_SKEW then      -- the pretend door stands turned, so she has a turn to make
                local hs = h + REH_SKEW
                local sx, sy = -math.sin(hs), math.cos(hs)
                plant.spot = { x = px + sx * REH_AHEAD, y = py + sy * REH_AHEAD, z = pz, nx = -sx, ny = -sy }
            end
            plant.heading, plant.from = h, { px, py, pz }
            plant.held, plant.orig, plant.want = nil, false, false
            if REH_GUN then
                local wb = buffer.create(16)
                call("WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,i32,b->b", me, wb, 0, false)
                local held = buffer.readu32(wb, 0)
                say(string.format("REHEARSAL: in her hand 0x%08X (asked for 0x%08X)", held, REH_GUN))
                if held ~= 0 and held ~= STICKY_WEAPON and held ~= UNARMED then plant.held = held end
            end
            plant.start_on, plant.made, plant.todo = 0, 0, 2
            plant.g = true
            pcall(ncall, "STREAMING::REQUEST_ANIM_DICT", "u32->", GSET)
            g_ask("charge", px, py, pz - 1.6)
            g_ask("charge", px + 0.5, py, pz - 1.6)
            g_ask("bag", px - 0.5, py, pz - 1.6)
            g_ask("carrier", px, py + 0.5, pz - 1.6)
            plant.walking = nil
            plant.stage, plant.t = "walk", 0
            say(string.format("REHEARSAL: pretend door %.2f m ahead, two charges; sticky bombs carried %s", REH_AHEAD, tostring(plant_ammo)))
        elseif G.r1 and not G.r_done and plant.stage == "idle" then
            G.r_done = G.rt
            local bx, by, bz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
            local bh = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me) or 0
            if bx then walk_to(me, bx + math.sin(bh) * 6, by - math.cos(bh) * 6, bz, bh) end
            say(string.format("REHEARSAL: plant over, %d charge(s) out, sticky bombs carried %s", #G.planted, tostring(plant_ammo)))
        elseif G.r_done and not G.r2 and G.rt > G.r_done + 10 then
            G.r2 = true
            say("REHEARSAL: the prompt's 2 s fuse, started by hand; prompt made: " .. tostring(G.det_prompt ~= nil))
            g_det_start("the on-screen prompt, rehearsed", 2.0)
        end
    end

    -- Every bomb that leaves the hand is noted, however it left (prompt, hand-plant, throw).
    if active or G.take ~= nil or bomb_wait > 0 then
        local ammo = call("WEAPON::GET_PED_AMMO_BY_TYPE", "h,u32->i32", me, STICKY_AMMO)
        if type(ammo) == "number" then
            if not plant_ammo_logged then
                plant_ammo_logged = true
                say("plant: sticky bombs carried = " .. ammo)
            end
            if plant_ammo and ammo < plant_ammo and not G.take then   -- (a charge's cost is not a bomb leaving the hand)
                bomb_wait = 2.0
                plant.left_hand = true
            end
            plant_ammo = ammo
        end
    else
        plant_ammo = nil
    end
    if bomb_wait > 0 then
        bomb_wait -= dt
        local b = new_bomb(me)
        if b then
            bombs[b] = true
            bomb_wait = 0
            if (plant.stage == "fire" or plant.stage == "after" or plant.stage == "stance" or plant.stage == "d_base" or plant.stage == "d_enter" or plant.stage == "restore") and plant.spot then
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
            -- The prompt is on the door, where the first charge goes.  The game shows a prompt only
            -- within about 2 m of what it hangs on, so it hangs on a hidden object kept on the line of
            -- sight to that spot (see g_line_point); until that object is made (about a second) there
            -- is no prompt, and without it the prompt hangs 1 m out from the door as before.
            local id, why
            local waiting = false
            if PLANT.glory and GSET_OK and not g_exists(G.pcar) then
                local gx, gy, gz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
                if gx and (not G.pcar_t or now - G.pcar_t > 9) then
                    G.pcar, G.pcar_t = nil, now
                    g_ask("pcar", gx + 0.5, gy + 0.5, gz - 1.6)
                end
                waiting = G.pcar_t ~= nil and now - G.pcar_t < 2.5
            end
            plant.id_car = false
            if plant_spot and plant_pos and g_exists(G.pcar) then
                local x, y, z = g_line_point(plant_pos[1], plant_pos[2], plant_pos[3], plant_spot.x, plant_spot.y, plant_spot.z)
                call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", G.pcar, x, y, z, false, false, false)
                id, why = Prompt.on(G.pcar, "PLANT EXPLOSIVE")
                plant.id_car = id ~= nil
            elseif not waiting then
                if plant_spot then
                    id, why = Prompt.at(plant_spot.x + plant_spot.nx * 1.0, plant_spot.y + plant_spot.ny * 1.0, plant_spot.z, "PLANT EXPLOSIVE")
                end
                if not id then id, why = Prompt.on(plant_near, "PLANT EXPLOSIVE") end
            end
            plant.id = id
            if id and PLANT.glory and GSET_OK and not g_exists(G.bag) and #G.want == 0 and not g_has_bag(me) then
                G.bag, G.bag_on, G.bag_t, G.bag_asked, G.bag_idle = nil, false, nil, nil, 0
                local gx, gy, gz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
                if gx then
                    g_ask("bag", gx - 0.5, gy, gz - 1.6)
                    pcall(ncall, "STREAMING::REQUEST_ANIM_DICT", "u32->", GSET)
                end
            end
            local coming = 0
            for _, w in ipairs(G.want) do if w.kind == "charge" then coming += 1 end end
            if id and PLANT.glory and GSET_OK and #G.charges + coming == 0 then      -- (v22) and the charges, kept out of sight
                local gx, gy, gz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
                if gx then
                    for i = 1, 2 do g_ask("charge", gx + (i - 1) * 0.5, gy + 0.5, gz - 1.6) end
                    pcall(ncall, "STREAMING::REQUEST_ANIM_DICT", "u32->", GSET)
                end
            end
            if id then say("plant: prompt shown" .. (if plant.id_car then " on the door" else "") .. (why and (", " .. why) or ""))
            elseif not waiting then plant_say("noprompt", "plant: no prompt: " .. tostring(why)) end
        elseif not want and plant.id then
            plant_drop_prompt()
        elseif plant.id and not Prompt.exists(plant.id) then
            plant.id = nil                       -- the game dropped it; it is made again next tick
        end
        if plant.id and plant.id_car and plant_spot and g_exists(G.pcar) then      -- kept on the line of sight, every tick
            local gx, gy, gz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
            if gx then
                local x, y, z = g_line_point(gx, gy, gz, plant_spot.x, plant_spot.y, plant_spot.z)
                call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", G.pcar, x, y, z, false, false, false)
            end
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
            plant.start_on, plant.made = plant_on_door, 0
            plant.todo = math.max(1, math.min(CFG.blasts_needed - plant_on_door, plant_ammo or 1))
            plant.last_of_all = false
            plant.walking = nil
            plant.pitch0, plant.bent, plant.look_dir = nil, false, 1.0
            plant.stage, plant.t = "walk", 0
            plant.g, plant.g_playing = false, false
            if PLANT.glory and GSET_OK then
                local gx, gy, gz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
                if gx then
                    plant.g = true
                    plant.g_again, plant.g_up, plant.g_up_next = 0, 0, 0
                    if crouched then plant.press_left, plant.g_up, plant.g_up_next = 5, 1, 0.7 end   -- up on her feet first
                    pcall(ncall, "STREAMING::REQUEST_ANIM_DICT", "u32->", GSET)
                    local coming = 0
                    for _, w in ipairs(G.want) do if w.kind == "charge" then coming += 1 end end
                    for i = #G.charges + coming + 1, plant.todo do g_ask("charge", gx + (i - 1) * 0.5, gy, gz - 1.6) end
                    if not g_exists(G.carrier) then G.carrier = nil g_ask("carrier", gx, gy + 0.5, gz - 1.6) end
                    local bag_coming = false
                    for _, w in ipairs(G.want) do if w.kind == "bag" then bag_coming = true end end
                    if not g_exists(G.bag) and not bag_coming and not g_has_bag(me) then
                        G.bag, G.bag_on, G.bag_t, G.bag_asked = nil, false, nil, nil
                        g_ask("bag", gx - 0.5, gy, gz - 1.6)
                    end
                    G.bag_idle = 0
                end
            end
            say(string.format("plant: pressed %.2f m from the door's face, %d carried, %d on the door, %s, will plant %s; in hand 0x%08X (read %s)",
                plant_face or -1, plant_ammo or -1, plant_on_door, name, plant.want and "crouching" or "standing", held, tostring(got)))
        end
    elseif plant.stage == "walk" then
        -- To the standing place first: straight in or out along the way the door's face looks, to
        -- PLANT.stand metres from it, ending turned to the door.  Then the sticky bomb is taken out.
        local px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
        local h = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me)
        local sp = plant.spot
        local w = plant.walking
        if plant.g then
            local feeding = (plant.press_left or 0) > 0
            if feeding then plant.press_left -= 1 feed(INPUT_DUCK) end
            g_block(not feeding)
        end
        if not w then
            w = { done = true }
            if plant.g and PLANT.walk and sp and px and h and g_ph(me) then
                -- v22: straight to the place the first clip is played from, so that nothing has to
                -- be put right when it starts.  Her mark lies a hand's width to one side of the
                -- point she faces; the point is moved along the door instead (the charges go on
                -- where she stands), as long as the door is still there.
                local s1 = G_SPOTS[1]
                local mx, my, mh = g_mark(sp, s1)
                local tx, ty = -sp.ny, sp.nx
                local side = (px - mx) * tx + (py - my) * ty
                if math.abs(side) < 0.6 then
                    local sx, sy = sp.x + tx * side, sp.y + ty * side
                    local fits = REHEARSE
                    local deep = 0
                    if not fits then
                        local g1 = g_gap(me, sx, sy, pz + 0.56, sp.nx, sp.ny)
                        local g2 = g_gap(me, sx, sy, pz + 0.10, sp.nx, sp.ny)
                        if g1 and g2 then deep = (g1 + g2) / 2 end
                        fits = g1 ~= nil and g2 ~= nil and math.abs(g1) < 0.07 and math.abs(g2) < 0.07
                        say(string.format("plant: the spot moved %.2f m along the door to where she stands: door there %s (%s, %s)", side, tostring(fits),
                            if g1 then string.format("%.3f", g1) else "none", if g2 then string.format("%.3f", g2) else "none"))
                    end
                    if fits then
                        -- v35: where the door's surface there lies behind (or before) the face that was read,
                        -- the spot goes with it: she stands that much nearer, and the charges meet the door
                        -- in her hands (one run: 6.5 cm short, both pushed forward onto it as she let go)
                        if math.abs(deep) > 0.004 then
                            sx, sy = sx - sp.nx * deep, sy - sp.ny * deep
                            say(string.format("plant: the door's surface there is %.3f m %s the face read: the spot goes with it", math.abs(deep), if deep > 0 then "behind" else "before"))
                        end
                        sp = { x = sx, y = sy, z = sp.z, nx = sp.nx, ny = sp.ny }
                        plant.spot = sp
                        mx, my, mh = g_mark(sp, s1)
                    end
                end
                -- v29: what she holds is put away now, during the walk (it was put away as the walk ended,
                -- on top of the reach for the bag: a hitch before the first charge)
                if plant.g then call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, UNARMED, true, 0, false, false, 4) end
                local far = math.sqrt((px - mx) ^ 2 + (py - my) ^ 2)
                -- v33: nearer than 7 cm she is not walked or slid (pressed right at the door she was slid 5 cm
                -- and turned 22 degrees by hand): the first clip starts there and she is turned during it
                if far > 0.07 or turn_left(mh, h) > 0.9 then
                    w = { x = mx, y = my, h = mh, done = false }
                    local ok, err = walk_to(me, mx, my, pz, mh, 0.02)
                    w.fine = true
                    say(string.format("plant: walking to her mark: %.2f m, turning %.2f (asked: %s)", far, turn_left(mh, h), tostring(ok or err)))
                    if not ok then w.done = true end
                else
                    say(string.format("plant: %.2f m from her mark, %.2f off its way: no walk, the first clip starts here", far, turn_left(mh, h)))
                end
            elseif PLANT.walk and sp and px and h then
                local out = (px - sp.x) * sp.nx + (py - sp.y) * sp.ny
                local step = (if plant.g then g_stand_m(me) else PLANT.stand) - out
                local want_h = math.atan2(sp.nx, -sp.ny)
                if plant.g and math.abs(step) <= 0.30 and turn_left(want_h, h) < 0.6 then
                    say(string.format("plant: %.2f m from her mark, %.2f off the door's way: no walk, she is set on it", math.abs(step), turn_left(want_h, h)))
                elseif math.abs(step) > 0.08 or turn_left(want_h, h) > 0.35 then
                    w = { x = px + sp.nx * step, y = py + sp.ny * step, h = want_h, done = false }
                    local ok, err = walk_to(me, w.x, w.y, pz, want_h)
                    say(string.format("plant: walking to the standing place: %.2f m %s, turning %.2f (asked: %s)",
                        math.abs(step), step < 0 and "in" or "back", turn_left(want_h, h), tostring(ok or err)))
                    if not ok then w.done = true end
                else
                    say(string.format("plant: already at the standing place (%.2f m out, %.2f off the door's way)", out, turn_left(want_h, h)))
                end
            end
            plant.walking = w
        end
        -- the bag goes on while she walks; putting it on can stop the walk, so a walk that has
        -- stopped short is asked for again (up to four times)
        if plant.g and px and h then g_bag_step(me, px, py, pz, -math.sin(h), math.cos(h)) end
        if not w.done and px and h then
            local left = math.sqrt((px - w.x) ^ 2 + (py - w.y) ^ 2)
            if plant.t >= (w.check or 1.5) then
                if w.left and left > 0.12 and w.left - left < 0.05 and (w.again or 0) < 3 then
                    w.again = (w.again or 0) + 1
                    local ok = walk_to(me, w.x, w.y, pz, w.h)
                    say(string.format("plant: the walk had stopped %.2f m short; asked again (%s)", left, tostring(ok)))
                end
                w.left, w.check = left, plant.t + 1.2
            end
            -- v30: on the way to her mark she is left to finish the walk and come to rest by herself
            -- (she was taken over 6 cm out and slid onto it: a hitch before the first charge)
            local arrived = left < (if plant.g then 0.06 else 0.12) and turn_left(w.h, h) < 0.25
            if w.fine then
                if not w.sx or math.sqrt((px - w.sx) ^ 2 + (py - w.sy) ^ 2) > 0.004 or turn_left(h, w.sh) > 0.008 then
                    w.sx, w.sy, w.sh, w.st = px, py, h, plant.t
                end
                local still = plant.t >= 0.8 and plant.t - w.st >= 0.25
                arrived = (left < 0.025 and turn_left(w.h, h) < 0.04) or (still and left < 0.12 and turn_left(w.h, h) < 0.3)
            end
            if arrived or plant.t >= PLANT.walk_s then
                w.done = true
                say(string.format("plant: at the standing place after %.1f s: %.2f m off it, %.2f off the door's way", plant.t, left, turn_left(w.h, h)))
            end
        end
        if w.done then
            if px then plant.from = { px, py, pz } end
            if h then plant.heading = h end
            if plant.g then
                call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, UNARMED, true, 0, false, false, 4)
                plant.stage, plant.t = "g_prep", 0
            else
                call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, STICKY_WEAPON, true, 0, false, false, 4)
                plant.stage, plant.t = "equip", 0
            end
        end
    elseif plant.stage == "equip" then
        -- v4: on as soon as the sticky bomb is seen in the hand, not after a fixed wait
        local in_hand = false
        if plant.t >= 0.3 then
            local wb = buffer.create(16)
            call("WEAPON::GET_CURRENT_PED_WEAPON", "h,buf,i32,b->b", me, wb, 0, false)
            in_hand = buffer.readu32(wb, 0) == STICKY_WEAPON
        end
        if in_hand or plant.t >= PLANT.equip_s then
            say(string.format("plant: sticky bomb in hand after %.1f s (seen %s)", plant.t, tostring(in_hand)))
            local _, crouched_now = stance_name(me)
            if PLANT.direct and DSET_OK and plant.spot and not crouched_now then
                plant.d_set = 1
                DSET = DSETS[1].set
                pcall(ncall, "STREAMING::REQUEST_ANIM_DICT", "u32->", DSET)
                plant.stage, plant.t = "d_load", 0
            else
                if PLANT.direct then say("plant: direct plant not used here (set number ok: " .. tostring(DSET_OK) .. ", crouching: " .. tostring(crouched_now) .. ")") end
                if PLANT.hide_hud then hud(false) say("plant: HUD off for the plant") end
                plant.stage, plant.t = "stance", 0
            end
        end
    elseif plant.stage == "d_load" or plant.stage == "d_enter" or plant.stage == "d_base" then
        -- The direct plant.  Any call that fails, or a clip set that will not load, hands over to
        -- the button route ("stance") for whatever is still to plant.
        local function give_up(why)
            say("plant: direct plant stopped (" .. why .. "); using the buttons instead")
            if PLANT.hide_hud then hud(false) end
            plant.left_hand = false
            plant.tries, plant.presses, plant.next, plant.press_left = 0, 0, nil, 0
            plant.want = false
            plant.stage, plant.t = "stance", 0
        end
        local ds = DSETS[plant.d_set]
        local d = ds.bombs[math.min(plant.made + 1, #ds.bombs)]
        if plant.stage == "d_load" then
            local ok, loaded = pcall(ncall, "STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", DSET)
            if ok and loaded == true then
                say(string.format("plant: clip set '%s' loaded after %.1f s", ds.name, plant.t))
                plant.d_started = false
                plant.stage, plant.t = "d_enter", 0
            elseif ok and plant.t >= 2.5 and plant.d_set < #DSETS then
                say("plant: clip set '" .. ds.name .. "' did not load in 2.5 s; trying the next")
                plant.d_set += 1
                DSET = DSETS[plant.d_set].set
                pcall(ncall, "STREAMING::REQUEST_ANIM_DICT", "u32->", DSET)
                plant.t = 0
            elseif not ok or plant.t >= 2.5 then
                give_up(if ok then "no clip set loaded" else "load check failed: " .. tostring(loaded))
            end
        elseif plant.stage == "d_enter" then
            if not plant.d_started and d.enter then
                plant.d_started = true
                local ok, err = play_clip(me, d.enter)
                say("plant: playing " .. d.enter .. " (" .. tostring(ok or err) .. ")")
                if not ok then give_up("the clip call failed") return end
            end
            if not d.enter or plant.t >= d.el - 0.05 then
                local ok, err = play_clip(me, d.base)
                say("plant: playing " .. d.base .. " (" .. tostring(ok or err) .. ")")
                if not ok then give_up("the clip call failed") return end
                plant.d_shot = false
                plant.stage, plant.t = "d_base", 0
            end
        else
            if not plant.d_shot and plant.t >= d.at then
                -- the hand is on the door: the bomb goes on it, a short hop straight in along the way the
                -- door's face looks, from the character (the game's own "one shot between two points" call
                -- with the sticky bomb as what is shot), and one bomb leaves the count carried
                plant.d_shot = true
                local sp = plant.spot
                local px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
                if not px then give_up("the character's place was not read") return end
                local z = pz + d.up
                -- the point of the door's face straight in front of where the character is NOW (a clip may
                -- have walked them along the door)
                local out = (px - sp.x) * sp.nx + (py - sp.y) * sp.ny
                local tx, ty = px - sp.nx * out, py - sp.ny * out
                local ok, err = pcall(ncall, "MISC::SHOOT_SINGLE_BULLET_BETWEEN_COORDS", "v3,v3,i32,b,u32,h,b,f32,b->",
                    tx + sp.nx * 0.30, ty + sp.ny * 0.30, z, tx - sp.nx * 0.10, ty - sp.ny * 0.10, z,
                    0, true, STICKY_WEAPON, me, true, -1.0, false)
                say(string.format("plant: the character is %.2f m out from the face", out))
                say(string.format("plant: bomb put on the door %.2f m %s the character's middle (%s)", math.abs(d.up), d.up >= 0 and "above" or "below", tostring(ok or err)))
                if not ok then give_up("the bomb call failed") return end
                if type(plant_ammo) == "number" and plant_ammo >= 1 then
                    local oka, erra = pcall(ncall, "WEAPON::SET_PED_AMMO_BY_TYPE", "h,u32,i32,u32->", me, STICKY_AMMO, plant_ammo - 1, jo("set_amount"))
                    if not oka then say("plant: the count carried was not lowered: " .. tostring(erra)) bomb_wait = 2.0 plant.left_hand = true end
                end
            end
            if plant.t >= d.bl - 0.15 then
                plant.made += 1
                plant.last_stance = false
                plant.last_of_all = plant.start_on + plant.made >= CFG.blasts_needed
                say(string.format("plant: bomb %d of %d planted by clip", plant.made, plant.todo))
                if plant.made < plant.todo and (plant_ammo or 0) >= 1 then
                    plant.d_started = false
                    plant.stage, plant.t = "d_enter", 0
                else
                    plant.left_hand = true
                    plant.stage, plant.t = "restore", 0
                end
            end
        end
    elseif plant.stage == "g_prep" or plant.stage == "g_enter" or plant.stage == "g_aim" or plant.stage == "g_plant" or plant.stage == "g_exit" then
        -- v10: the charge plant (see the notes at G_SPOTS)
        local px, py, pz = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", me, false)
        local hd = plant.heading or 0
        local fx, fy = -math.sin(hd), math.cos(hd)
        local spot = G_SPOTS[math.min(plant.made + 1, #G_SPOTS)]
        local charge = G.charges[1]
        if REHEARSE and G.ph and px and plant.stage ~= "g_prep" then     -- TRACE (rehearsal): the prop bone's path through the clips
            local okb, bx, by, bz = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, G.ph)
            if okb and type(bx) == "number" then
                local okq, ph = pcall(ncall, "ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", me, GSET, jo(plant.g_clip or "enter_lucia"))
                local okh, hx, hy, hz = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, 342)
                say(string.format("TRACE %s %s t %.2f clip %s phase %s: prop %.3f ahead %.3f right %.3f up; hand %.3f ahead %.3f right %.3f up", spot, plant.stage, plant.t, tostring(plant.g_clip), if okq and type(ph) == "number" then string.format("%.3f", ph) else "?",
                    (bx - px) * fx + (by - py) * fy, (bx - px) * fy - (by - py) * fx, bz - pz,
                    if okh and type(hx) == "number" then (hx - px) * fx + (hy - py) * fy else -9, if okh and type(hx) == "number" then (hx - px) * fy - (hy - py) * fx else -9, if okh and type(hz) == "number" then hz - pz else -9))
            end
        end
        local function g_do(clip, flags, blend_in, blend_out, phase)
            plant.g_clip, plant.g_flags, plant.g_clip_t = clip, flags, now
            plant.g_bin, plant.g_bout = blend_in, blend_out
            return g_play(me, clip, plant.g_origin, flags, blend_in, blend_out, phase)
        end
        -- stopping: no older way of planting any more; everything made for it is taken away again
        -- and the prompt comes back to be pressed again
        local function g_back(why)
            say("plant: charge plant stopped (" .. why .. "); nothing planted this time, the prompt can be pressed again")
            if plant.g_playing then g_do("exit_" .. spot .. "_lucia", 0) end
            for _, h in ipairs(G.charges) do g_delete(h) end
            G.charges = {}
            for i = #G.want, 1, -1 do if G.want[i].kind == "charge" then table.remove(G.want, i) end end
            if G.bag and not G.bag_on then g_drop_bag() end
            if plant.held then
                call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, plant.held, true, 0, false, false, 4)
                plant.held = nil
            end
            plant.g, plant.g_playing = false, false
            plant.sl, plant.g_pinned, plant.g_shown, plant.g_vis = nil, nil, nil, nil
            plant.back_done = true
            plant.stage, plant.t = "restore", 0
        end
        -- v19: pressed on and let go. With the charge pinned to her hand this is in the EXIT clip: the
        -- clip seats the charge (the top one 11 cm to the right and 5 cm deeper) before her hand leaves it
        local function g_fix()
            -- pressed on: the charge is left flat on the door's face and counts from now
            plant.g_fixed = true
            if G.pin then
                -- v18: let go where the clip holds it. Its own place and turn are kept (no
                -- snap to her heading, no one-tick-old place); only the depth is set below.
                local h0 = call("ENTITY::GET_ENTITY_HEADING", "h->f32", charge)
                -- v19: the angle the hand holds it at (the game stands a let-go object upright)
                local br = table.pack(pcall(ncall, "ENTITY::_GET_WORLD_ROTATION_OF_ENTITY_BONE", "h,i32->v3", me, G.ph))
                local fw = table.pack(pcall(ncall, "ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", charge))
                say(string.format("plant: let go: hand's prop bone turn %s %s %s (read %s); charge forward while held %s %s %s",
                    tostring(br[2]), tostring(br[3]), tostring(br[4]), tostring(br[1]), tostring(fw[2]), tostring(fw[3]), tostring(fw[4])))
                call("ENTITY::DETACH_ENTITY", "h,b,b->", charge, false, false)
                local x1, y1, z1 = call("ENTITY::GET_ENTITY_COORDS", "h,b->v3", charge, false)
                local h1 = call("ENTITY::GET_ENTITY_HEADING", "h->f32", charge)
                local l = G.last
                if type(x1) == "number" then
                    say(string.format("plant: let go: turn held %s, after %s, her heading %.3f; place %.3f m from the last one read",
                        tostring(h0), tostring(h1), hd, if l then math.sqrt((x1 - l[1]) ^ 2 + (y1 - l[2]) ^ 2 + (z1 - l[3]) ^ 2) else -1))
                    G.last = { x1, y1, z1 }
                    local f1, f2 = -math.sin(hd), math.cos(hd)
                    local dx, dy = x1 - px, y1 - py
                    say(string.format("plant: let go: charge %.3f m ahead, %.3f m right of her; turn off the door's square %s",
                        dx * f1 + dy * f2, dx * f2 - dy * f1, if plant.sq and type(h1) == "number" then string.format("%.3f", ((h1 - plant.sq + math.pi) % (2 * math.pi)) - math.pi) else "?"))
                    local ra = table.pack(pcall(ncall, "ENTITY::GET_ENTITY_ROTATION", "h,i32->v3", charge, 2))
                    if plant.sq and type(h1) == "number" then
                        G.settle = { h = charge, h0 = h1, h1 = plant.sq, t0 = now }
                    elseif plant.sq then
                        call("ENTITY::SET_ENTITY_HEADING", "h,f32->", charge, plant.sq)
                    end
                    local rb = table.pack(pcall(ncall, "ENTITY::GET_ENTITY_ROTATION", "h,i32->v3", charge, 2))
                    say(string.format("plant: let go: tilt held %s %s %s, after squaring %s %s %s", tostring(ra[2]), tostring(ra[3]), tostring(ra[4]), tostring(rb[2]), tostring(rb[3]), tostring(rb[4])))
                end
                G.pin = nil
            end
            local c, sp = G.last, plant.spot
            if c and sp then
                -- the charge is 0.115 m from its middle to its flat side: its middle goes that far
                -- out from the door's real surface at this spot (a ray), or from the face's plane
                local flat = 0.115
                local out = (c[1] - sp.x) * sp.nx + (c[2] - sp.y) * sp.ny
                local gap = g_gap(me, c[1], c[2], c[3], sp.nx, sp.ny)
                local move = (gap or out) - flat
                if math.abs(move) < 0.6 then
                    local c0 = c
                    c = { c[1] - sp.nx * move, c[2] - sp.ny * move, c[3] }
                    if G.settle and G.settle.h == charge then
                        G.settle.c0, G.settle.c1 = c0, c      -- v24: seated over a moment, under her pressing hand
                    else
                        call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", charge, c[1], c[2], c[3], false, false, false)
                    end
                end
                local after = if G.settle then nil else g_gap(me, c[1], c[2], c[3], sp.nx, sp.ny)
                say(string.format("plant: charge %d on the door at spot %s, %.2f m above her middle; surface by ray %s, moved %.3f m; flat side now %s from the surface",
                    plant.made + 1, spot, c[3] - pz, if gap then string.format("%.3f m away", gap) else "not read (plane used)", move,
                    if after then string.format("%.3f m", after - flat) else "not read"))
                say(string.format("plant: while held, the charge was kept out of the door by up to %.3f m", G.held_back or 0))
                G.held_back = nil
                g_snd("place", c[1], c[2], c[3])
                plant.g_arm = { c[1], c[2], c[3] }
            end
            table.remove(G.charges, 1)
            G.planted[#G.planted + 1] = { h = charge, door = plant.ent, t = 0, nx = plant.spot and plant.spot.nx, ny = plant.spot and plant.spot.ny }
            if type(plant_ammo) == "number" and plant_ammo >= 1 and not REHEARSE then
                G.take = { want = plant_ammo - 1, i = 0, t = 0 }
            end
            plant.g_arm_at = plant.t + 0.35
            plant.g_fix_t = plant.t
        end
        if G.settle then      -- v24: the let-go charge is turned square and seated over 0.15 s, not in one frame
            local st = G.settle
            local k = math.clamp((now - st.t0) / 0.15, 0, 1)
            local e = k * k * (3 - 2 * k)
            local dh = ((st.h1 - st.h0 + math.pi) % (2 * math.pi)) - math.pi
            if st.c0 then
                call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", st.h, st.c0[1] + (st.c1[1] - st.c0[1]) * e, st.c0[2] + (st.c1[2] - st.c0[2]) * e, st.c1[3], false, false, false)
            end
            call("ENTITY::SET_ENTITY_HEADING", "h,f32->", st.h, st.h0 + dh * e)
            if k >= 1 then
                say(string.format("plant: charge settled: turned %.3f, moved %.3f m", dh, if st.c0 then math.sqrt((st.c1[1] - st.c0[1]) ^ 2 + (st.c1[2] - st.c0[2]) ^ 2) else 0))
                G.settle = nil
            end
        end
        if not px then g_back("the character's place was not read") return end
        if plant.g_turn then
            local tn = plant.g_turn
            if plant.stage ~= "g_enter" then
                plant.g_turn = nil
            else
                local k = math.clamp((now - tn.t0) / (tn.dur or 0.5), 0, 1)
                local e = k * k * (3 - 2 * k)
                local dh = ((tn.h1 - tn.h0 + math.pi) % (2 * math.pi)) - math.pi
                local hn = tn.h0 + dh * e
                call("ENTITY::SET_ENTITY_HEADING", "h,f32->", me, hn)
                plant.heading = hn
                if k >= 1 then
                    plant.heading = tn.h1
                    plant.g_origin = { tn.x, tn.y, plant.g_origin[3], math.deg(tn.h1) }
                    local okq, ph = pcall(ncall, "ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", me, GSET, jo("enter_lucia"))
                    say(string.format("plant: turned %.3f to " .. (if tn.first then "the first" else "the low") .. " charge's facing during the reach; she is %.3f m from its mark; enter clip progress now %s", dh,
                        math.sqrt((px - tn.x) ^ 2 + (py - tn.y) ^ 2), if okq and type(ph) == "number" then string.format("%.3f", ph) else "not read"))
                    plant.g_turn = nil
                end
            end
        end
        do      -- v25: any jump of hers from one frame to the next is logged
            local lp = plant.lp
            if lp and plant.stage ~= "g_prep" then
                local d = math.sqrt((px - lp[1]) ^ 2 + (py - lp[2]) ^ 2)
                local tr = turn_left(hd, lp[3])
                if d > 0.03 or tr > 0.02 then
                    say(string.format("plant: JUMP %.3f m (%.3f ahead, %.3f right), turned %.3f in one frame: %s t %.2f clip %s", d,
                        (px - lp[1]) * fx + (py - lp[2]) * fy, (px - lp[1]) * fy - (py - lp[2]) * fx, tr, plant.stage, plant.t, tostring(plant.g_clip)))
                end
            end
            plant.lp = { px, py, hd }
            if REHEARSE and plant.g_origin and plant.stage ~= "g_prep" then
                say(string.format("ROOT %s %d t %.2f: %.3f ahead %.3f right of the mark", plant.stage, plant.made + 1, plant.t,
                    (px - plant.g_origin[1]) * fx + (py - plant.g_origin[2]) * fy, (px - plant.g_origin[1]) * fy - (py - plant.g_origin[2]) * fx))
            end
        end
        -- her own buttons stay off, and the clip is watched: stopped all the same, or she is off her
        -- place, it is started again where she stood
        local feeding = (plant.press_left or 0) > 0
        if feeding then plant.press_left -= 1 feed(INPUT_DUCK) end
        g_block(not feeding)
        if plant.g_playing and plant.g_clip and plant.stage ~= "g_exit" and now - (plant.g_clip_t or now) > 0.4 then
            local okp, playing = pcall(ncall, "ENTITY::IS_ENTITY_PLAYING_ANIM", "h,u32,u32,i32->b", me, GSET, jo(plant.g_clip), 1)
            local o = plant.g_origin
            local off = math.sqrt((px - o[1]) ^ 2 + (py - o[2]) ^ 2)
            if G.wd_ok == nil then
                G.wd_ok = okp and playing == true
                say("plant: clip watch: the game says the clip is playing: " .. tostring(okp and playing) .. " (watch by clip " .. (if G.wd_ok then "on" else "off, by place only") .. ")")
            end
            if ((G.wd_ok and okp and playing ~= true) or off > 0.45) and (plant.g_again or 0) < 5 then
                plant.g_again = (plant.g_again or 0) + 1
                say(string.format("plant: the clip had stopped (playing %s, %.2f m off her place); started again (%d)", tostring(okp and playing), off, plant.g_again))
                g_do(plant.g_clip, plant.g_flags, plant.g_bin, plant.g_bout)
                if plant.stage == "g_enter" then plant.t = 0 end
            end
        end
        if plant.stage == "g_prep" then
            g_bag_step(me, px, py, pz, fx, fy)
            -- on her feet first: the crouch button is pressed (twice at most) and she is given time
            local _, down = stance_name(me)
            if down and (plant.g_up or 0) < 2 and plant.t >= (plant.g_up_next or 0) then
                plant.g_up = (plant.g_up or 0) + 1
                plant.g_up_next = plant.t + 0.7
                plant.press_left = 5
                say("plant: crouching; crouch pressed to stand up (" .. plant.g_up .. ")")
            end
            local up = not down or plant.t >= 1.6
            local okl, loaded = pcall(ncall, "STREAMING::HAS_ANIM_DICT_LOADED", "u32->b", GSET)
            local bag_done = G.bag_on or g_has_bag(me) or plant.t >= 2.6
            if okl and loaded == true and charge and bag_done and up then
                -- Where she plants from is set exactly, not left to where the walk happened to end
                -- (it ends up to 0.12 m short, which left her hands that far behind the charge):
                -- PLANT.g_stand out from the door's face at the spot, turned square to the door.
                -- Measured in play: in the press the charge's flat side is 0.795 m ahead of her.
                local sl = plant.sl
                if not sl then
                    sl = { dur = 0, t0 = plant.t }
                    plant.sl = sl
                    plant.g_origin = { px, py, pz, math.deg(hd) }
                    local sp = plant.spot
                    if sp then
                        local stand_m = g_stand_m(me)
                        local ox, oy = sp.x + sp.nx * stand_m, sp.y + sp.ny * stand_m
                        local h2 = math.atan2(sp.nx, -sp.ny)
                        plant.sq = nil
                        if g_ph(me) then
                            -- v18: she stands turned by the clips' own skew, placed so that the charge in her
                            -- hand ends square on the door at the spot
                            ox, oy, h2, plant.sq = g_mark(sp, spot)
                        end
                        local slip = math.sqrt((ox - px) ^ 2 + (oy - py) ^ 2)
                        local h_now = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me) or hd
                        local turn = turn_left(h2, h_now)
                        if slip <= 0.45 then
                            -- v22: eased onto it over a moment (it was set at once: a jump of up to 0.2 m)
                            -- v30: no slide (setting her place frame after frame broke up her standing still);
                            -- the first clip starts from the mark, and she has come to rest next to it
                            sl.x0, sl.y0, sl.h0, sl.x1, sl.y1, sl.h1 = px, py, h_now, ox, oy, h2
                            if slip > 0.07 then sl.dur = math.clamp(0.10 + slip / 0.5 + turn / 2.5, 0.12, 0.7) end
                            plant.heading = h2
                            plant.g_origin = { ox, oy, pz, math.deg(h2) }
                            if sl.dur == 0 and turn > 0.02 then
                                -- v33: the way she faces is kept for the start of the clip and brought round during it
                                plant.heading = h_now
                                plant.g_origin = { ox, oy, pz, math.deg(h_now) }
                                sl.turn = { h0 = h_now, h1 = h2, x = ox, y = oy, dur = math.clamp(0.25 + turn * 1.2, 0.3, 0.8), first = true }
                            end
                            say(string.format("plant: onto her mark, %.2f m and %.2f round from where the walk ended, over %.2f s; %.2f m from the door", slip, turn, sl.dur, stand_m))
                        else
                            say(string.format("plant: her mark is %.2f m away; planting from where she stands", slip))
                        end
                    end
                end
                if sl.dur > 0 and sl.x1 then
                    local k = math.clamp((plant.t - sl.t0) / sl.dur, 0, 1)
                    local e = k * k * (3 - 2 * k)
                    local dh = ((sl.h1 - sl.h0 + math.pi) % (2 * math.pi)) - math.pi
                    call("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b->", me, sl.x0 + (sl.x1 - sl.x0) * e, sl.y0 + (sl.y1 - sl.y0) * e, pz, false, false, false)
                    call("ENTITY::SET_ENTITY_HEADING", "h,f32->", me, sl.h0 + dh * e)
                    if k < 1 then return end
                end
                if sl.turn then
                    sl.turn.t0 = now
                    plant.g_turn = sl.turn
                end
                plant.sl = nil
                if G.bag and not G.bag_on then pcall(ncall, "ENTITY::RESET_ENTITY_ALPHA", "h->", G.bag) end
                local r = g_do("enter_lucia", 2, 0.25)
                say(string.format("plant: charge plant starts %.1f s after the walk (bag on: %s): enter (%s)", plant.t, tostring(G.bag_on), tostring(r)))
                if r ~= true then g_back("the clip call failed") return end
                plant.g_playing = true
                plant.stage, plant.t = "g_enter", 0
            elseif plant.t >= 4.5 then
                g_back(string.format("not ready in 4.5 s: clips loaded %s, charge %s", tostring(okl and loaded), tostring(charge ~= nil)))
            end
        elseif not charge and (plant.stage == "g_enter" or plant.stage == "g_aim" or (plant.stage == "g_plant" and not plant.g_fixed)) then
            g_back("the charge is gone")
        elseif plant.stage == "g_enter" then
            -- v22: the clip keeps the charge's place (the right hand's prop bone) inside the bag from
            -- about a tenth of the way in, then brings it out: it is pinned from there, not at 0.8 s
            -- (when it came into being beside her hip)
            if g_ph(me) then
                if not plant.g_pinned then
                    local okq, ph = pcall(ncall, "ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", me, GSET, jo("enter_lucia"))
                    if (plant.t >= 0.14 and okq and type(ph) == "number" and ph >= 0.095 and ph < 0.6) or plant.t >= 0.32 then
                        plant.g_pinned = true
                        say(string.format("plant: charge pinned %.2f s into the enter clip (clip progress %s)", plant.t, if okq and type(ph) == "number" then string.format("%.3f", ph) else "not read"))
                    end
                end
                if plant.g_pinned then
                    g_hold(me, charge, hd)
                    -- it sits where the mission's bag would hide it, which is the end of this bag: it is
                    -- only seen from the moment her left hand takes hold of it
                    if not plant.g_shown then
                        local okl, lx, ly, lz = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, 117)
                        local c = G.last
                        local near = if okl and type(lx) == "number" and c then math.sqrt((lx - c[1]) ^ 2 + (ly - c[2]) ^ 2 + (lz - c[3]) ^ 2) else 9
                        local okq, ph = pcall(ncall, "ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", me, GSET, jo("enter_lucia"))
                        if (plant.t >= (plant.g_show_from or 0) and (near < PLANT.g_show or (okq and type(ph) == "number" and ph >= 0.33 and ph < 0.9))) or plant.t >= 0.8 then
                            plant.g_shown = plant.t
                            say(string.format("plant: charge shown %.2f s into the enter clip (clip progress %s), her left hand %.2f m from it", plant.t,
                                if okq and type(ph) == "number" then string.format("%.3f", ph) else "not read", near))
                        elseif REHEARSE then
                            say(string.format("TRACE hand-to-charge %.3f m at t %.2f", near, plant.t))
                        end
                    end
                    if plant.g_shown and not plant.g_vis then
                        local k = (plant.t - plant.g_shown) / 0.08
                        if k >= 1 then
                            pcall(ncall, "ENTITY::RESET_ENTITY_ALPHA", "h->", charge)
                            plant.g_vis = true
                        else
                            pcall(ncall, "ENTITY::SET_ENTITY_ALPHA", "h,i32,b->", charge, math.floor(255 * k), false)
                        end
                    end
                end
            elseif plant.t >= 1.0 then
                if not plant.g_vis then
                    pcall(ncall, "ENTITY::RESET_ENTITY_ALPHA", "h->", charge)
                    plant.g_vis = true
                end
                g_hold(me, charge, hd)
            end
            if plant.t >= 1.95 then
                if not plant.g_vis then pcall(ncall, "ENTITY::RESET_ENTITY_ALPHA", "h->", charge) end
                plant.g_shown, plant.g_vis = nil, nil
                plant.g_show_from = nil
                plant.g_pinned = nil
                -- v26: the enter clip ends with the charge held high; down to the low spot it is brought
                -- over 0.75 s (it was 0.2 s: straight down, stiff)
                plant.g_low = spot ~= G_SPOTS[1]
                g_do("aim_" .. spot .. "_idle_lucia", 3, if plant.g_low then 0.55 else 0.32)     -- v31: top one brought to the door less abruptly
                plant.stage, plant.t = "g_aim", 0
            end
        elseif plant.stage == "g_aim" then
            if REHEARSE and SURVEY then     -- SURVEY (rehearsal): every spot's clips with the charge kept in her hand
                local S = G.sv or { i = 1, st = "new", t0 = plant.t }
                G.sv = S
                local n = SURVEY_SPOTS[S.i]
                if not n then g_back("survey done") return end
                g_hold(me, charge, hd)
                local el = plant.t - S.t0
                if S.st == "new" then g_do("aim_" .. n .. "_idle_lucia", 3) S.st, S.t0 = "aim", plant.t
                elseif S.st == "aim" and el >= 0.7 then g_do("plant_" .. n .. "_idle_lucia", 3) S.st, S.t0 = "plant", plant.t
                elseif S.st == "plant" and el >= 0.6 then g_do("exit_" .. n .. "_lucia", 0) S.st, S.t0 = "exit", plant.t
                elseif S.st == "exit" and el >= 0.95 then S.i += 1 S.st = "new" end
                local okb, bx, by, bz = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, G.ph or 0)
                local okh, hx, hy, hz = pcall(ncall, "ENTITY::GET_WORLD_POSITION_OF_ENTITY_BONE", "h,i32->v3", me, 342)
                local ch = call("ENTITY::GET_ENTITY_HEADING", "h->f32", charge)
                if okb and okh and type(bx) == "number" and type(hx) == "number" and type(ch) == "number" then
                    say(string.format("SV %s %s %.2f | %.3f %.3f %.3f | %.3f %.3f %.3f | %.3f", n, S.st, el,
                        (bx - px) * fx + (by - py) * fy, (bx - px) * fy - (by - py) * fx, bz - pz,
                        (hx - px) * fx + (hy - py) * fy, (hx - px) * fy - (hy - py) * fx, hz - pz,
                        ((ch - hd + math.pi) % (2 * math.pi)) - math.pi))
                end
                return
            end
            g_hold(me, charge, hd)
            if plant.t >= (if plant.g_low then 0.9 else 0.8) then
                g_do("plant_" .. spot .. "_idle_lucia", 3, if plant.g_low then 0.45 else 0.3)     -- v27: top a little slower; low one arrives quickly (aim) and slows into the press
                plant.g_fixed = false
                plant.stage, plant.t = "g_plant", 0
            end
        elseif plant.stage == "g_plant" then
            local pinned = false     -- v19: let go once pressed on (in clip 01 the charge then stays put while her hand goes to its buttons)
            if not plant.g_fixed then
                g_hold(me, charge, hd)
                -- v33: let go once the clip really holds it square on the door (the blend into the press
                -- can still be on its way at 0.55 s: one run let go 7 degrees and 6 cm early), 0.95 s at the latest
                if not pinned and plant.t >= 0.55 then
                    local hc = call("ENTITY::GET_ENTITY_HEADING", "h->f32", charge)
                    local off = if plant.sq and type(hc) == "number" then math.abs(((hc - plant.sq + math.pi) % (2 * math.pi)) - math.pi) else 0
                    local lo = plant.g_off
                    plant.g_off = off
                    if (off < 0.012 and (not lo or math.abs(off - lo) < 0.003)) or plant.t >= 0.95 then
                        if plant.t > 0.6 then say(string.format("plant: let go at %.2f s (square within %.3f)", plant.t, off)) end
                        plant.g_off = nil
                        g_fix()
                    end
                end
            end
            if plant.g_arm and plant.t >= (plant.g_arm_at or 0.9) then
                g_snd("arm", plant.g_arm[1], plant.g_arm[2], plant.g_arm[3])
                plant.g_arm = nil
            end
            local hold = if plant.made + 1 < plant.todo and G.charges[1] ~= nil then 0.95 else 0.8     -- v25: unhurried before the next charge
            if plant.t >= hold and plant.g_fixed and plant.t >= (plant.g_fix_t or 0) + 0.25 then
                g_do("exit_" .. spot .. "_lucia", 0, 0.2, 0.35)
                plant.stage, plant.t = "g_exit", 0
                if plant.g_arm_at then plant.g_arm_at -= plant.t end
                plant.g_fix_t = nil
            end
        else
            if not plant.g_fixed and charge then      -- still in her hand: the exit clip seats it, then it is let go
                g_hold(me, charge, hd)
                local k = G_PIN[spot] or G_PIN["04"]
                local okq, ph = pcall(ncall, "ENTITY::GET_ENTITY_ANIM_CURRENT_TIME", "h,u32,u32->f32", me, GSET, jo("exit_" .. spot .. "_lucia"))
                if (okq and type(ph) == "number" and ph >= k.rel) or plant.t >= k.rel_t then
                    say(string.format("plant: let go %.2f s into the exit clip (clip progress %s)", plant.t, if okq and type(ph) == "number" then string.format("%.3f", ph) else "not read"))
                    g_fix()
                end
            end
            if plant.g_arm and plant.t >= (plant.g_arm_at or 0) then
                g_snd("arm", plant.g_arm[1], plant.g_arm[2], plant.g_arm[3])
                plant.g_arm = nil
            end
            -- v24: with another charge to come she does not stand and wait the exit clip out, and she
            -- is not moved (moving her stops the clip; v22 set her 6 cm over when the next clip began):
            -- the reach for the bag is blended in over 0.4 s just before the exit clip would fade to
            -- standing, from the same place. The low charge is squared on the door as she presses it.
            local more = plant.made + 1 < plant.todo and G.charges[1] ~= nil
            -- (v25) at 0.8 s, before the exit clip starts carrying her backwards (13 cm by 1.05 s,
            -- which the next clip then took back in one frame)
            -- and early enough (0.45 s) that the blend is over by then: while it fades out the exit clip
            -- still carries her (6 cm when it was begun at 0.8 s)
            if plant.t >= (if more then 0.33 else 1.8) then
                plant.made += 1
                plant.g_playing = false
                say(string.format("plant: charge %d of %d planted", plant.made, plant.todo))
                if plant.made < plant.todo and G.charges[1] then
                    -- v25: the exit clip steps her back to standing and the enter clip steps her into
                    -- the stance again (it looked like being set back). So as her hands leave the charge
                    -- the reach for the bag is blended in from a little way into the enter clip, where
                    -- she is already in the stance: her feet stay where they are
                    local rp = g_do("enter_lucia", 2, 0.52, nil, PLANT.g_again)
                    say(string.format("plant: next charge: reach for the bag blended in from %.2f of the enter clip (%s); she is %.3f m from her mark", PLANT.g_again, tostring(rp),
                        if plant.g_origin then math.sqrt((px - plant.g_origin[1]) ^ 2 + (py - plant.g_origin[2]) ^ 2) else -1))
                    plant.g_playing = true
                    plant.stage, plant.t = "g_enter", PLANT.g_again * 2.0
                    -- v28: the low charge's clip holds it turned 3.5 degrees more than the top one's, so she
                    -- faces that much the other way for it (at the real door it otherwise went 5 cm into a
                    -- raised part and was pushed back out). She is turned to it over the blend, not at once.
                    if plant.sq and plant.spot and plant.g_origin then
                        local ox, oy, h2 = g_mark(plant.spot, G_SPOTS[math.min(plant.made + 1, #G_SPOTS)])
                        local h_now = call("ENTITY::GET_ENTITY_HEADING", "h->f32", me) or hd
                        plant.g_turn = { h0 = h_now, h1 = h2, t0 = now, x = ox, y = oy }
                    end
                    plant.g_show_from = PLANT.g_again * 2.0 + 0.47      -- not while her arm is still swinging back to the bag
                else
                    for _, h in ipairs(G.charges) do g_delete(h) end
                    G.charges = {}
                    if G.bag and not G.bag_on then g_drop_bag() end
                    if plant.held then
                        call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, plant.held, true, 0, false, false, 4)
                        plant.held = nil
                    end
                    if #G.planted > 0 then g_tip("Press ~INPUT_DETONATE~ to detonate the charges, or " .. (if VICEHOOK then "use the prompt at the charges." else "step back and press ~INPUT_CONTEXT_Y~ at the prompt."), 7.2) end
                    plant.back_done = true    -- the stance was never changed on this route
                    plant.stage, plant.t = "restore", 0
                end
            end
        end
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
    elseif plant.stage == "lower" then
        -- the aim stays up and is tipped down until the camera has turned PLANT.bend_rad; which way the
        -- stick turns it is found by looking: if the camera went up, the other way is fed
        feed(INPUT_AIM)
        feed(INPUT_AIM_2)
        local now_p = cam_pitch()
        if now_p and plant.t > 0.2 and plant.look_dir > 0 and now_p > plant.pitch0 + 0.03 then
            plant.look_dir = -1.0
            say("plant: the look stick turns the other way; fed the other way")
        end
        look(plant.look_dir)
        if not now_p or now_p <= plant.pitch0 - PLANT.bend_rad or plant.t >= PLANT.bend_s then
            say(string.format("plant: aim tipped to %.2f after %.1f s", now_p or 0, plant.t))
            plant.stage, plant.t = "fire", 0
        end
    elseif plant.stage == "fire" then
        feed(INPUT_AIM)
        feed(INPUT_AIM_2)
        local cyc = (plant.t - PLANT.circle_at) % PLANT.circle_every
        if plant.t >= PLANT.circle_at and cyc < 0.10 then feed(INPUT_PLANT) end
        if plant.left_hand then
            local name, crouched = stance_name(me)
            plant.last_stance = crouched
            plant.made += 1
            plant.last_of_all = plant.start_on + plant.made >= CFG.blasts_needed
            say(string.format("plant: bomb %d of %d planted after %.1f s, %s", plant.made, plant.todo, plant.t, name))
            plant.stage, plant.t = "after", 0
        elseif plant.t >= PLANT.try_s then
            plant.tries += 1
            if plant.tries < 2 then
                say("plant: the game did not plant here (" .. stance_name(me) .. "); trying the other stance")
                plant.left_hand = false
                plant.want = not plant.want
                plant.presses = 0
                plant.stage, plant.t = "stance", 0
            else
                say("plant: no bomb left the hand in two tries; step to a clear part of the door")
                plant.left_hand = plant.made > 0   -- with one already set, the hand and stance are still put back
                plant.stage, plant.t = "restore", 0
            end
        end
    elseif plant.stage == "after" then
        feed(INPUT_AIM)
        feed(INPUT_AIM_2)
        if plant.t >= PLANT.hold_after_s then
            if plant.made < plant.todo and (plant_ammo or 0) >= 1 then
                -- the next bomb of the same press: the other stance, then the same plant again
                plant.left_hand = false
                plant.tries, plant.presses, plant.next, plant.press_left = 0, 0, nil, 0
                plant.pitch0 = plant.pitch0 or cam_pitch()
                if PLANT.bend and plant.pitch0 and not plant.last_stance and not plant.bent then
                    plant.bent = true
                    plant.want = plant.last_stance
                    plant.stage, plant.t = "lower", 0
                    say(string.format("plant: next bomb of this press, low: tipping the aim down from %.2f", plant.pitch0))
                else
                    plant.want = not plant.last_stance
                    plant.stage, plant.t = "stance", 0
                    say("plant: next bomb of this press, " .. (plant.want and "crouching" or "standing"))
                end
            else
                plant.stage, plant.t = "restore", 0
            end
        end
    elseif plant.stage == "restore" then
        -- v5: an aim that was tipped down is brought back up
        if plant.bent and plant.pitch0 then
            local now_p = cam_pitch()
            if now_p and now_p < plant.pitch0 - 0.04 then look(-plant.look_dir) else plant.bent = false end
        end
        -- After the last bomb the sticky bombs leave the hand and what was held before comes back.
        if not plant.swap_done and plant.left_hand and plant.last_of_all and plant.held then
            plant.swap_done = true
            call("WEAPON::SET_CURRENT_PED_WEAPON", "h,u32,b,i32,b,b,i32->", me, plant.held, true, 0, false, false, 4)
            say(string.format("plant: last bomb; back in hand 0x%08X", plant.held))
            plant.held = nil
        end
        -- and back to the stance the player was in when the prompt was pressed
        if plant.t >= 0.25 and not plant.back_done then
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
        if plant.t >= 1.0 then
            plant.back_done, plant.swap_done = nil, nil
            plant.stage, plant.t = "idle", 0
            if hud_off_for then hud(true) say("plant: HUD back on") end
        end
    end
end

vise.on_tick(function(dt)
    if not vise.native.available() then return end

    since_scan += dt * 1000
    now += dt
    local scan_every = if is_active() then CFG.scan_ms else CFG.idle_scan_ms
    if since_scan >= scan_every then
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
    if hud_off_for then
        hud_off_for += dt
        if hud_off_for > 15 then hud(true) say("plant: HUD back on (time limit)") end
    end
    if plant.me then
        local okt, errt = pcall(plant_tick, dt, plant.me)
        if not okt then plant_say("tickerr", "plant: failed: " .. tostring(errt)) end
    end

    -- Explosions last only a few ticks, so this part runs every tick.
    for _, ent in ipairs(found) do
        local st = doors[ent]
        if st and not st.done then
            local okc, dx, dy, dz = pcall(ncall, "ENTITY::GET_ENTITY_COORDS", "h,b->v3", ent, false)
            if okc and type(dx) == "number" then
                local hit_tag = nil
                for _, tag in ipairs(ACTIVE_BLAST_TAGS) do
                    local oke, hit = pcall(ncall, "FIRE::IS_EXPLOSION_IN_SPHERE", "i32,v3,f32->b", tag, dx, dy, dz, CFG.blast_radius)
                    if oke and hit == true then
                        hit_tag = tag
                        break
                    end
                end
                local blast = hit_tag ~= nil
                if blast and not st.was_blast and now >= G.mute then   -- count each blast once (not the charges': they told the door themselves)
                    st.blasts += bombs_in_blast(dx, dy, dz, hit_tag)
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

if type(vise.on_unload) == "function" then vise.on_unload(function() g_unload() end) end
say("ready (v37" .. (if REHEARSE then ", REHEARSAL ON" else "") .. "): one press walks in and plants the charges the cargo ship job's way (clip set number ok: " .. tostring(GSET_OK) .. "); " .. CFG.blasts_needed .. " blast(s) open a vault door")
