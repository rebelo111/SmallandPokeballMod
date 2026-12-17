--[[
  SmallandStinkball v15  (UE4SS Lua mod for Smalland: Survive the Wilds)
  Throw a stink bomb at an animal for a chance to make it your companion.
  Settings are in config.lua.   Ctrl+Shift+P = status report in UE4SS.log

  How it works (names read from the FModel exports and the game exe):
    Hit     BP_Projectile_StinkBomb_C:HandleProjectileHit, the bomb's own
            collision event. Only the actor it collided with can be caught.
    Knockout  GE_CreatureTrapped, the game's own effect for trapped creatures.
    Chance  CharacterData.TamingTrapDifficulty and the animal's health.
    Tame    SetOwningPlayer, SetShouldFollowTamer(true), SetTamingPlayer: the
            calls the game itself makes. SetTamingPlayer also adds the animal to
            the player's companion list.
    Helper  Toads and birds don't use the AI that pets normally have, so
            untameable species get help to keep up and to leave you alone.
]]

local Config = require("config")
local Item = require("item")

local BOMB = "BP_Projectile_StinkBomb"
local HIT_FUNCTION = "/Game/Items/RangedWeapons/Grenade/StinkBomb/" ..
    BOMB .. "." .. BOMB .. "_C:HandleProjectileHit"
local KNOCKOUT = "/Game/Pawns/Common/Trapped/GE_CreatureTrapped.GE_CreatureTrapped"
local TICK_MS = 30

local function log(msg) print("[SmallandStinkball] " .. tostring(msg) .. "\n") end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function valid(o)
    local t = type(o)
    if t ~= "userdata" and t ~= "table" then return false end
    local ok, r = pcall(function() return o:IsValid() end)
    return ok and r == true
end

-- try(f) -> f()'s result, or nil if it raised an error
local function try(f)
    local ok, r = pcall(f)
    if ok then return r end
    return nil
end

local function address(o) return try(function() return o:GetAddress() end) end

Item.init(Config, log, valid, try, address)

local function same(a, b)
    local x = address(a)
    return x ~= nil and x == address(b)
end

-- "BlueprintGeneratedClass /Game/Pawns/Animals/Gecko/BP_Gecko.BP_Gecko_C"
local function classPath(o)
    return try(function() return o:GetClass():GetFullName() end) or ""
end

-- a class's template object, not something in the world
local function isTemplate(o)
    local n = try(function() return o:GetFullName() end)
    return not n or n:find("Default__", 1, true) ~= nil
end

local function hasAny(str, list)
    for _, p in ipairs(list or {}) do
        if str:find(p, 1, true) then return true end
    end
    return false
end

local function location(actor)
    return try(function()
        local l = actor:K2_GetActorLocation()
        return { X = l.X, Y = l.Y, Z = l.Z }
    end)
end

local function distance(a, b)
    local x, y, z = a.X - b.X, a.Y - b.Y, a.Z - b.Z
    return math.sqrt(x * x + y * y + z * z)
end

local function niceName(animal)
    local n = try(function() return animal:GetTypeName():ToString() end)
    if type(n) == "string" and n ~= "" then return n end
    return classPath(animal):match("BP_([%w_]-)_C$") or "animal"
end

---------------------------------------------------------------------------
-- State. Clock counts game-thread ticks, in seconds.
---------------------------------------------------------------------------

local Clock = 0
local NewBombs = {}    -- just created, not looked at yet
local Bombs = {}       -- address -> { actor, player, last, still }
local Ignored = {}     -- address -> Clock, normal stink bombs
local Handled = {}     -- address -> Clock when that bomb was resolved
local Catches = {}     -- catch attempts, animal knocked out
local Shields = {}     -- address -> { animal, original, untilT }
local Ended = {}       -- address -> true, for watched animals that left the world
local Watched = {}     -- address -> how many entries above use that animal
local Players = {}     -- address of player state -> player, for the companion helper
local Stats = { thrown = 0, hits = 0, noEvent = 0, caught = 0, escaped = 0 }
local HookedAddress = nil

local function watch(a)
    if not Watched[a] then Ended[a] = nil end
    Watched[a] = (Watched[a] or 0) + 1
end

local function unwatch(a)
    local n = (Watched[a] or 1) - 1
    if n <= 0 then Watched[a], Ended[a] = nil, nil else Watched[a] = n end
end

-- still in the world and alive
local function alive(animal, a)
    if Ended[a] or not valid(animal) then return false end
    if try(function() return animal:IsActorBeingDestroyed() end) == true then return false end
    if try(function() return animal:IsDying() end) == true then return false end
    local hp = try(function() return animal:GetHealth() end)
    return not (type(hp) == "number" and hp <= 0)
end

---------------------------------------------------------------------------
-- Player
---------------------------------------------------------------------------

-- Who threw it -> { state = SLPlayerState, controller = PlayerController }
-- Looks at the instigator, then up the owner chain, and at the rider when the
-- thrower is sitting on a mount. Falls back to the local player.
local function throwerOf(bomb)
    local state
    local function look(o)
        if valid(state) or not valid(o) then return end
        state = try(function() return o.PlayerState end)
        if not valid(state) then
            state = try(function() return o.CurrentRider.PlayerState end)
        end
    end
    look(try(function() return bomb:GetInstigator() end))
    local o = bomb
    for _ = 1, 3 do
        o = try(function() return o:GetOwner() end)
        if not valid(o) then break end
        look(o)
    end
    if not valid(state) then
        state = try(function() return FindFirstOf("PlayerController").PlayerState end)
    end
    if not valid(state) then return nil end
    -- a player state is owned by its controller
    return { state = state, controller = try(function() return state:GetOwner() end) }
end

local function say(player, text)
    log(text)
    if not Config.ShowMessages then return end
    pcall(function()
        local comp = player.controller.NotificationComponent
        if valid(comp) then comp:Notify_GenericString(text) end
    end)
end

local function relationsOf(player)
    local c = try(function() return player.state.CreatureRelationsComponent end)
    if valid(c) then return c end
    return nil
end

local function companionCount(player)
    local c = relationsOf(player)
    return c and try(function() return #c.TamedCreatures end) or 0
end

-- nil if there's room, otherwise the message to show
local function noRoom(player, animal)
    if companionCount(player) >= Config.MaxCompanions then
        return "Your party is full (" .. Config.MaxCompanions .. " companions)"
    end
    local c = Config.RespectPartyPoints and relationsOf(player)
    if c and try(function() return c:CanFitCharacterInParty(animal) end) == false then
        return "Not enough party points for " .. niceName(animal)
    end
    return nil
end

---------------------------------------------------------------------------
-- Animals
---------------------------------------------------------------------------

local function isTamed(animal)
    if valid(try(function() return animal.TamingPlayer end)) then return true end
    if valid(try(function() return animal.CurrentRider end)) then return true end
    if try(function() return animal.bHasOwningStable end) == true then return true end
    return try(function() return animal:IsTamed() end) == true
end

-- Only animals (SLAnimalCharacter) have the follow switch. People are
-- ruled out by folder, in case any are built on the same class.
local function isAnimal(actor)
    if not valid(actor) then return false end
    if hasAny(classPath(actor), { "/Humanoids/", "/NPCs/" }) then return false end
    return type(try(function() return actor.bShouldFollowTamer end)) == "boolean"
       and valid(try(function() return actor.CharacterData end))
end

local function isBoss(animal) return hasAny(classPath(animal), Config.BossNames) end

local function isTameableSpecies(animal)
    return try(function() return animal.CharacterData.bIsTameable end) == true
end

local function canBeCaught(animal)
    if hasAny(classPath(animal), Config.NeverCatch) then return false end
    if isBoss(animal) then return Config.CatchBosses end
    return Config.CatchUntameable or isTameableSpecies(animal)
end

local function catchChance(animal)
    if Config.AlwaysCatch then return 1.0 end
    local diff = try(function() return animal.CharacterData.TamingTrapDifficulty end)
    -- -1 means the game never set one (bosses, toads, birds...): treat as hardest
    if type(diff) ~= "number" or diff < 0 then diff = Config.HardDifficulty end
    local t = (diff - Config.EasyDifficulty) / (Config.HardDifficulty - Config.EasyDifficulty)
    t = math.max(0, math.min(1, t))
    local chance = Config.EasyChance + (Config.HardChance - Config.EasyChance) * t

    local hp = try(function() return animal:GetHealth() end)
    local max = try(function() return animal:GetMaxHealth() end)
    if type(hp) == "number" and type(max) == "number" and max > 0 then
        chance = chance + Config.LowHealthBonus * (1 - math.max(0, math.min(1, hp / max)))
    end
    if isBoss(animal) then chance = chance * Config.BossScale
    elseif not isTameableSpecies(animal) then chance = chance * Config.UntameableScale end
    return math.max(Config.MinChance, math.min(Config.MaxChance, chance))
end

---------------------------------------------------------------------------
-- Gas shield: holds the animal's DamageTakenMultiplier at 0, then puts the
-- original value back.
---------------------------------------------------------------------------

local function shield(animal, seconds)
    local a = address(animal)
    if not a or seconds <= 0 then return end
    local s = Shields[a]
    if not s then
        local original = try(function() return animal.AttributeSet.DamageTakenMultiplier.CurrentValue end)
        if type(original) ~= "number" then return end
        s = { animal = animal, original = original, untilT = 0 }
        Shields[a] = s
        watch(a)
        pcall(function() animal.AttributeSet.DamageTakenMultiplier.CurrentValue = 0.0 end)
    end
    s.untilT = math.max(s.untilT, Clock + seconds)
end

local function calm(animal)
    pcall(function()
        local ai = animal.Controller
        if valid(ai) then ai:ResetAttackersListAndSenses() end
    end)
end

local function dropShield(a)
    local s = Shields[a]
    if not s then return end
    Shields[a] = nil
    if not Ended[a] and valid(s.animal) then
        pcall(function() s.animal.AttributeSet.DamageTakenMultiplier.CurrentValue = s.original end)
        if isTamed(s.animal) then calm(s.animal) end   -- it may have been angered by the gas
    end
    unwatch(a)
end

-- Animals around the thrower when the bomb appears: address -> animal
local function animalsNear(point)
    local near = {}
    if not Config.BlastProtection or not point then return near end
    for _, animal in ipairs(try(function() return FindAllOf("SLAnimalCharacter") end) or {}) do
        local l = valid(animal) and not isTemplate(animal) and location(animal)
        if l and distance(l, point) < 6000 then
            local a = address(animal)
            near[a] = animal
            watch(a)
        end
    end
    return near
end

-- Shields each of them while the bomb is close, so the blast can't hurt it.
local function protectFromBlast(bomb, point)
    for a, animal in pairs(bomb.near) do
        if not Ended[a] and valid(animal) then
            local l = location(animal)
            if l and distance(l, point) < 1200 then shield(animal, 0.3) end
        end
    end
end

---------------------------------------------------------------------------
-- Catching
---------------------------------------------------------------------------

-- The effect's class, loading it if no trap has brought it in yet.
local function knockoutEffect()
    local c = try(function() return StaticFindObject(KNOCKOUT .. "_C") end)
    if not valid(c) then
        pcall(function() LoadAsset(KNOCKOUT) end)
        c = try(function() return StaticFindObject(KNOCKOUT .. "_C") end)
    end
    return valid(c) and c or nil
end

-- Only counts and removes effects the animal put on itself, which is how this
-- mod applies it, so a real taming trap's effect is left alone.
local function isKnockedOut(animal)
    return (try(function()
        local asc = animal.AbilitySystemComponent
        return asc:GetGameplayEffectCount(knockoutEffect(), asc, false)
    end) or 0) > 0
end

local function knockOut(animal)
    local effect = knockoutEffect()
    if not effect then log("Knockout effect not found, catching without it") return end
    local ok, err = pcall(function()
        -- an empty context makes the game fill in the animal itself
        animal.AbilitySystemComponent:BP_ApplyGameplayEffectToSelf(effect, 1.0, {})
    end)
    if not ok then log("Knockout failed: " .. tostring(err))
    elseif not isKnockedOut(animal) then log("The game refused to knock out " .. niceName(animal)) end
end

local function wakeUp(animal, a)
    if Ended[a] or not valid(animal) or not isKnockedOut(animal) then return end
    local ok, err = pcall(function()
        local asc = animal.AbilitySystemComponent
        asc:RemoveActiveGameplayEffectBySourceEffect(knockoutEffect(), asc, -1)
    end)
    if not ok or isKnockedOut(animal) then
        log("Couldn't wake " .. niceName(animal) .. ": " .. tostring(err))
    end
    if isTamed(animal) then calm(animal) end
end

local function tame(animal, player)
    pcall(function() animal:SetOwningPlayer(player.state) end)
    pcall(function() animal:SetShouldFollowTamer(true) end)
    local ok, err = pcall(function() animal:SetTamingPlayer(player.state) end)
    if not ok then log("SetTamingPlayer failed: " .. tostring(err)) end
    calm(animal)
    return same(try(function() return animal.TamingPlayer end), player.state)
end

local function startCatch(animal, player)
    local a = address(animal)
    local name = niceName(animal)
    if not alive(animal, a) then
        say(player, name .. " didn't survive the blast")
        return
    end
    if isTamed(animal) then say(player, name .. " is already tamed") return end
    if not canBeCaught(animal) then say(player, name .. " can't be caught") return end
    for _, c in ipairs(Catches) do
        if c.address == a then return end      -- already knocked out by another bomb
    end
    if try(function() return animal:HasAuthority() end) == false then
        log("Only the host can catch animals")
        return
    end
    local full = noRoom(player, animal)
    if full then say(player, full) return end

    local chance = catchChance(animal)
    log(("Hit %s: %.0f%% chance"):format(name, chance * 100))
    watch(a)
    shield(animal, Config.KnockoutSeconds + 0.1)
    knockOut(animal)
    Catches[#Catches + 1] = { animal = animal, address = a, player = player,
                              name = name, chance = chance, due = Clock + Config.KnockoutSeconds }
end

local function finishCatch(c)
    if not valid(c.player.state) then return end
    if not alive(c.animal, c.address) then
        say(c.player, c.name .. " is gone")
        return
    end
    if isTamed(c.animal) then return end
    local full = noRoom(c.player, c.animal)
    if full then
        say(c.player, full)
    elseif math.random() >= c.chance then
        Stats.escaped = Stats.escaped + 1
        say(c.player, c.name .. " broke free!")
    elseif tame(c.animal, c.player) then
        Stats.caught = Stats.caught + 1
        Players[address(c.player.state)] = c.player
        shield(c.animal, Config.ShieldSeconds)
        say(c.player, "Gotcha! " .. c.name .. " is now your companion")
    else
        say(c.player, c.name .. " couldn't be tamed (see UE4SS.log)")
        log("The game did not accept the tame for " .. classPath(c.animal))
    end
end

---------------------------------------------------------------------------
-- Bombs
---------------------------------------------------------------------------

local function forgetBomb(a)
    local b = Bombs[a]
    Bombs[a] = nil
    for n in pairs(b and b.near or {}) do unwatch(n) end
end

-- Called by the bomb's own collision event. other = the actor it collided with.
local function bombHit(a, other, player)
    if Ignored[a] then return end          -- a normal stink bomb
    if Handled[a] then return end          -- only a bomb's first collision counts
    Handled[a] = Clock
    forgetBomb(a)
    Stats.hits = Stats.hits + 1
    if not isAnimal(other) then
        log("Missed: the bomb hit " .. (classPath(other):match("([%w_]+)$") or "the world"))
    elseif not player then
        log("Couldn't tell who threw the bomb")
    else
        startCatch(other, player)
    end
end

-- The blueprint only loads once a bomb is around, and can be reloaded with a
-- new world, so this runs every second and for each bomb, and re-hooks when the
-- function changed.
local function ensureHook()
    local f = try(function() return StaticFindObject(HIT_FUNCTION) end)
    local fa = valid(f) and address(f) or nil
    if not fa or fa == HookedAddress then return end
    local ok, err = pcall(function()
        RegisterHook(HIT_FUNCTION, function(self, _, other)
            local okRun, errRun = pcall(function()
                local bomb = self:get()
                local a = address(bomb)
                if not a then return end
                local b = Bombs[a]
                -- hit before the first tick saw it: go by the last thing thrown
                if not b and not Handled[a] and not Ignored[a] and Item.ready
                   and (Item.held or Item.lastKind) ~= "stinkball" then return end
                bombHit(a, try(function() return other:get() end),
                        b and b.player or throwerOf(bomb))
            end)
            if not okRun then log("hit error: " .. tostring(errRun)) end
        end)
    end)
    if ok then
        HookedAddress = fa
        log("Hooked the stink bomb's hit event")
    else
        HookedAddress = fa      -- it would fail the same way every time
        log("Couldn't hook the hit event, so nothing can be caught: " .. tostring(err))
    end
end

local function addNewBombs()
    if #NewBombs == 0 then return end
    local list = NewBombs
    NewBombs = {}
    for _, new in ipairs(list) do
        local obj = new.obj
        -- Once the Stinkball exists, stink bombs go back to being plain weapons.
        if valid(obj) and classPath(obj):find(BOMB, 1, true) and not isTemplate(obj) then
            local a = address(obj)
            local handledAt = Handled[a]
            -- handled a moment ago = the hook beat us to this very bomb
            if a and not (handledAt and Clock - handledAt < 0.2) then
                Handled[a] = nil
                Stats.thrown = Stats.thrown + 1
                ensureHook()
                local catches = not Item.ready or Item.thrownKind(new.kind) == "stinkball"
                if not catches then Ignored[a] = Clock else
                Ignored[a] = nil
                if Item.ready then Item.dressProjectile(obj) end
                local at = location(obj)
                Bombs[a] = { actor = obj, player = throwerOf(obj), last = at, still = 0,
                             near = animalsNear(at) }
                watch(a)
                end
            end
        end
    end
end

-- Follows bombs in flight for the blast protection. One that stops or disappears
-- without a collision event is dropped, never turned into a catch.
local function noEvent(a)
    forgetBomb(a)
    Stats.noEvent = Stats.noEvent + 1
    log("A bomb stopped or disappeared without reporting a collision")
end

local BombWatch = {}       -- address -> true while the EndPlay hook should note it
local function trackBombs()
    for a, b in pairs(Bombs) do
        BombWatch[a] = true
        if Ended[a] or not valid(b.actor) then
            noEvent(a)
        else
            if not b.player then b.player = throwerOf(b.actor) end
            local l = location(b.actor)
            if l then protectFromBlast(b, l) end
            if l and b.last then
                if distance(l, b.last) < 0.5 then
                    b.still = b.still + 1
                else
                    b.still, b.moved = 0, true
                end
                b.last = l
                if b.moved and b.still >= 3 then noEvent(a) end
            else
                b.last = l or b.last
            end
        end
    end
    for a in pairs(BombWatch) do
        if not Bombs[a] then BombWatch[a] = nil; unwatch(a) end
    end
    for a, t in pairs(Handled) do
        if Clock - t > 30 then Handled[a] = nil end
    end
end

pcall(function()
    NotifyOnNewObject("/Script/SMALLAND.SLProjectile", function(obj)
        -- looked at on the next tick, but the kind is only right at this moment
        NewBombs[#NewBombs + 1] = { obj = obj, kind = Item.lastKind }
    end)
end)

RegisterEndPlayPostHook(function(ctx)
    if next(Watched) == nil then return end
    local actor = try(function() return ctx:get() end) or ctx
    local a = address(actor)
    if a and Watched[a] then Ended[a] = true end
end)

---------------------------------------------------------------------------
-- Companion helper (once a second)
---------------------------------------------------------------------------

local Progress = {}        -- address of companion -> { d, stuck }
local MOVE_WALKING = 1

local function bringToPlayer(animal, pawn, at)
    local size = try(function() return animal.CapsuleComponent:GetScaledCapsuleRadius() end) or 100
    local half = try(function() return animal.CapsuleComponent:GetScaledCapsuleHalfHeight() end) or 100
    local yaw = try(function() return pawn:K2_GetActorRotation().Yaw end) or 0
    for _, turn in ipairs({ 180, 135, 225, 90, 270 }) do      -- behind first, then the sides
        local rad = math.rad(yaw + turn)
        local reach = size + 250
        local spot = { X = at.X + math.cos(rad) * reach, Y = at.Y + math.sin(rad) * reach, Z = at.Z + half }
        if try(function()
            return animal:K2_TeleportTo(spot, { Pitch = 0.0, Yaw = yaw, Roll = 0.0 })
        end) == true then return true end
    end
    return false
end

local function helpCompanion(animal, player, pawn, at)
    local a = address(animal)
    if not a or isTameableSpecies(animal) then return end      -- the game handles these
    if not alive(animal, a) then Progress[a] = nil return end
    if valid(try(function() return animal.CurrentRider end)) then return end

    -- Toads and the Ancient Frog swallow creatures that touch this sphere,
    -- which would include your other companions.
    if hasAny(classPath(animal), { "Toad", "Frog" }) then
        pcall(function() animal.Sphere:SetGenerateOverlapEvents(false) end)
    end

    local target = try(function() return animal.AttackTarget end)
    if same(target, pawn) then
        calm(animal)
        pcall(function() animal.Controller:ResetBehaviorTree() end)
        target = nil
    end

    if not Config.HelpFollow or animal.bShouldFollowTamer ~= true then Progress[a] = nil return end
    local l = location(animal)
    if not l then return end
    local d = distance(l, at)
    local p = Progress[a] or { d = d, stuck = 0 }
    Progress[a] = p
    if d < Config.FollowDistance then p.stuck = 0
    elseif valid(target) and d < Config.TeleportDistance then p.stuck = 0     -- busy fighting
    elseif d > p.d - 100 then p.stuck = p.stuck + 1
    else p.stuck = math.max(0, p.stuck - 1) end
    p.d = d

    if p.stuck >= 8 or (d > Config.TeleportDistance and p.stuck >= 2) then
        local walking = try(function() return pawn.CharacterMovement.MovementMode end) == MOVE_WALKING
        if walking and bringToPlayer(animal, pawn, at) then
            p.stuck = 0
            log("Brought " .. niceName(animal) .. " back to you")
        end
    elseif p.stuck >= 3 then
        pcall(function()
            StaticFindObject("/Script/AIModule.Default__AIBlueprintHelperLibrary")
                :SimpleMoveToActor(animal.Controller, pawn)
        end)
    end
end

local function helpCompanions()
    local pc = try(function() return FindFirstOf("PlayerController") end)
    local state = valid(pc) and try(function() return pc.PlayerState end) or nil
    if valid(state) then Players[address(state)] = { state = state, controller = pc } end
    for key, player in pairs(Players) do
        local pawn = valid(player.state) and try(function() return player.state:GetOwner().Pawn end) or nil
        if not valid(player.state) then
            Players[key] = nil
        elseif valid(pawn) then
            local at = location(pawn)
            local list = {}
            pcall(function()
                player.state.CreatureRelationsComponent.TamedCreatures:ForEach(function(_, e)
                    list[#list + 1] = e:get()
                end)
            end)
            for _, animal in ipairs(list) do
                if at and valid(animal) and try(function() return animal:HasAuthority() end) ~= false then
                    helpCompanion(animal, player, pawn, at)
                end
            end
        end
    end
end

---------------------------------------------------------------------------
-- Tick, keys
---------------------------------------------------------------------------

local lastTickError
local lastItemError
local nextHelp = 0
local function tick()
    Clock = Clock + TICK_MS / 1000
    if Clock >= nextHelp then
        nextHelp = Clock + 1
        ensureHook()
        local okItem, errItem = pcall(function()
            Item.update()
            local pc = try(function() return FindFirstOf("PlayerController") end)
            Item.watchHand(pc)
            Item.autoGive(pc, function(text) say({ controller = pc }, text) end)
        end)
        if not okItem and errItem ~= lastItemError then
            lastItemError = errItem
            log("[item] " .. tostring(errItem))
        end
        helpCompanions()
    end
    for _, new in ipairs(NewBombs) do       -- anything else thrown, for the log
        local path = classPath(new.obj)
        if path ~= "" and not path:find(BOMB, 1, true) and not isTemplate(new.obj) then
            log("Other projectile: " .. (path:match("[^.]+$") or path))
        end
    end
    addNewBombs()
    Item.dressItems()
    Item.runLater()
    if next(Bombs) or next(BombWatch) or next(Handled) then trackBombs() end
    for i = #Catches, 1, -1 do
        local c = Catches[i]
        if Clock >= c.due then
            table.remove(Catches, i)
            local ok, err = pcall(finishCatch, c)
            wakeUp(c.animal, c.address)      -- caught or not, it never stays out
            unwatch(c.address)
            if not ok then log("catch error: " .. tostring(err)) end
        end
    end
    for a, s in pairs(Shields) do
        if Ended[a] or Clock >= s.untilT then dropShield(a) end
    end
end

LoopInGameThreadWithDelay(TICK_MS, function()
    local ok, err = pcall(tick)
    if not ok and tostring(err) ~= lastTickError then
        lastTickError = tostring(err)
        log("tick error: " .. lastTickError)
    end
    return false
end)

RegisterKeyBind(Key.P, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
    ExecuteInGameThread(function()
        local pc = try(function() return FindFirstOf("PlayerController") end)
        local state = valid(pc) and try(function() return pc.PlayerState end) or nil
        log("---- status ----")
        log(("Bombs seen: %d, collisions: %d, ended without one: %d, caught: %d, broke free: %d"):format(
            Stats.thrown, Stats.hits, Stats.noEvent, Stats.caught, Stats.escaped))
        log(("Stinkball item: %s, recipe: %s, icon: %s"):format(Item.ready and "ready" or "NOT ready (" .. tostring(Item.why) .. ")",
            Item.craftable and "listed" or "NOT listed", Item.iconFailed and "NOT loaded" or "ok"))
        if Item.ballFailed then log("Ball model: NOT working, using the bottle") end
        if valid(state) then
            local player = { state = state, controller = pc }
            log(("Companions: %d/%d, companion list found: %s"):format(
                companionCount(player), Config.MaxCompanions, relationsOf(player) and "yes" or "NO"))
            say(player, "Stinkball is running")
        else
            log("No player yet: load into a world first")
        end
    end)
end)

if Config.GiveKey then
    RegisterKeyBind(Key.O, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
        ExecuteInGameThread(function()
            local pc = try(function() return FindFirstOf("PlayerController") end)
            if not valid(pc) then return end
            local got, why = Item.give(pc, Config.AutoGiveAmount)
            say({ controller = pc }, got > 0 and ("+%d %ss"):format(got, Config.ItemName)
                or "Couldn't give " .. Config.ItemName .. "s: " .. tostring(why))
        end)
    end)
end

RegisterKeyBind(Key.I, { ModifierKey.CONTROL, ModifierKey.SHIFT }, function()
    ExecuteInGameThread(function()
        local pc = try(function() return FindFirstOf("PlayerController") end)
        if not valid(pc) then return end
        local ok, good, why = pcall(Item.hold, pc)
        if not ok then log("[hold] " .. tostring(good)); good, why = false, "an error, see the log" end
        say({ controller = pc }, good and "Holding a " .. Config.ItemName
            or "Couldn't hold a " .. Config.ItemName .. ": " .. tostring(why))
    end)
end)

math.randomseed(os.time())
log("Loaded v15. Throw Stinkballs at animals to catch them. Ctrl+Shift+P = status.")
