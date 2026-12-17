--[[
  Makes the Stinkball, a separate item, while the game runs.

  The stink bomb is built on a hidden parent item, BPI_Grenade_Base_C, that the
  game never hands out. This gives that parent its own item data and recipe,
  copied from the stink bomb's and then changed. The stink bomb keeps its own.

  Without the mod, Stinkballs left in a save use the parent's original data,
  which is the stink bomb's.
]]
local Item = { ready = false, lastKind = nil, notes = {} }

local DIR    = "/Game/Items/RangedWeapons/Grenade/"
local BASE   = DIR .. "BPI_Grenade_Base.BPI_Grenade_Base_C"
local BASEDO = DIR .. "BPI_Grenade_Base.Default__BPI_Grenade_Base_C"
local BOMB   = DIR .. "StinkBomb/BPI_StinkBomb.BPI_StinkBomb_C"
local BOMBDO = DIR .. "StinkBomb/BPI_StinkBomb.Default__BPI_StinkBomb_C"
local DATA   = DIR .. "StinkBomb/DI_StinkBomb.DI_StinkBomb"
local RECIPE = DIR .. "StinkBomb/CR_StinkBomb.CR_StinkBomb"
local SHOT   = DIR .. "StinkBomb/BP_Projectile_StinkBomb.BP_Projectile_StinkBomb_C"

local RF_PUBLIC_STANDALONE = 0x3
local ROOT_SET = 0x40000000      -- keeps the garbage collector away

local Config, log, valid, try, address
function Item.init(config, l, v, t, a) Config, log, valid, try, address = config, l, v, t, a end

local said = {}
local function once(msg)         -- each problem is logged once, not every second
    if not said[msg] then said[msg] = true; log("[item] " .. msg) end
end

local function find(path)
    local o = try(function() return StaticFindObject(path) end)
    return valid(o) and o or nil
end

local nextLoad = {}              -- path -> os.time() before which not to try again
local function findOrLoad(path, asset)
    local o = find(path)
    if o then return o end
    if os.time() < (nextLoad[path] or 0) then return nil end
    nextLoad[path] = os.time() + 5
    pcall(function() LoadAsset(asset or path) end)
    return find(path)
end

local function system() return find("/Script/Engine.Default__KismetSystemLibrary") end

---------------------------------------------------------------------------
-- Copies of the data and the recipe
---------------------------------------------------------------------------

-- Copy of an asset, living next to the original so it has a stable path.
local function copyOf(original, name)
    local full = try(function() return original:GetFullName() end) or ""
    local package = full:match("^%S+%s+(.-)%.[^.]+$")
    local existing = package and find(package .. "." .. name)
    if existing then return existing, false end
    local ok, made = pcall(function()
        return StaticConstructObject(original:GetClass(), original:GetOuter(), FName(name),
            RF_PUBLIC_STANDALONE, ROOT_SET, false, false, original)
    end)
    if ok and valid(made) then return made, true end
    once("couldn't create " .. name .. ": " .. tostring(made))
    return nil
end

-- Points a recipe line at a class. The ways to pass the class are tried in
-- turn, and each is checked by reading the line back.
local function setItemClass(line, class, want)
    local lib = system()
    if not lib then return false end
    local function reads()
        local s = try(function() return lib:Conv_SoftClassReferenceToString(line.ItemClass):ToString() end)
        return type(s) == "string" and s:find(want, 1, true) ~= nil, s
    end
    local ways = {
        function() line.ItemClass = lib:Conv_ClassToSoftClassReference(class) end,
        function() line.ItemClass = lib:Conv_ObjectToSoftObjectReference(class) end,
        function() line.ItemClass = class end,
    }
    local last
    for i, way in ipairs(ways) do
        local ok, err = pcall(way)
        local good, text = reads()
        if good then return true end
        last = "way " .. i .. ": " .. (ok and ("reads back as " .. tostring(text)) or tostring(err))
        once("product " .. last)
    end
    return false
end

local function makeRecipe(class)
    local original = findOrLoad(RECIPE)
    if not original then once("waiting for the stink bomb's recipe") return nil, true end
    local recipe = copyOf(original, "CR_Stinkball")
    if not recipe then return nil end
    local set = false
    local ok, err = pcall(function()
        recipe.Products.Items:ForEach(function(_, e)
            local line = e:get()
            set = setItemClass(line, class, "BPI_Grenade_Base")
            line.Quantity = Config.StinkballsPerCraft
            return true
        end)
    end)
    if not ok then once("recipe product: " .. tostring(err)) end
    if not set then
        -- Still pointing at stink bombs, so offering it would be misleading.
        once("recipe could not be pointed at the Stinkball")
        return nil
    end
    return recipe
end

---------------------------------------------------------------------------
-- Pictures: PNG files next to this mod, loaded as textures
---------------------------------------------------------------------------

local here = (debug.getinfo(1, "S").source or ""):gsub("^@", ""):match("^(.*)[/\\]Scripts[/\\]")
local function fileHere(name)
    for _, p in ipairs({ here and (here .. "\\" .. name) or false,
                         "ue4ss\\Mods\\SmallandStinkball\\" .. name,
                         "Mods\\SmallandStinkball\\" .. name }) do
        local f = p and io.open(p, "rb")
        if f then f:close() return p end
    end
end

-- A texture nothing refers to gets garbage collected, so each one is held by a
-- permanent sprite component that is never shown.
local failed = {}
local function picture(file, context)
    if failed[file] then return nil end
    local name = "StinkballKeeper_" .. file:gsub("%W", "_")
    local home = find(DATA) and find(DATA):GetOuter()        -- the stink bomb data's package
    local keeper = find(DATA:match("^(.*)%.") .. "." .. name)
    local texture = keeper and try(function() return keeper.Sprite end)
    if valid(texture) then return texture end
    local ok, result = pcall(function()
        local sprite = assert(find("/Script/Engine.BillboardComponent"), "no sprite class")
        assert(valid(home), "no package")
        keeper = keeper or StaticConstructObject(sprite, home, FName(name), RF_PUBLIC_STANDALONE, ROOT_SET)
        assert(valid(keeper), "no keeper")
        local path = assert(fileHere(file), "file missing")
        local t = find("/Script/Engine.Default__KismetRenderingLibrary"):ImportFileAsTexture2D(context, path)
        assert(valid(t), "not created from " .. path)
        keeper.Sprite = t
        return t
    end)
    if ok then once(file .. " loaded") return result end
    failed[file] = true
    once(file .. ": " .. tostring(result))
end

local function applyIcon(data)
    if not Config.CustomIcon or Item.iconSet or Item.iconFailed then return end
    local world = try(function() return FindFirstOf("PlayerController") end)
    if not valid(world) then return end
    local icon = picture("icon.png", world)
    local ok, err = pcall(function()
        if not valid(icon) then error("no texture") end
        data.InventoryIcon = system():Conv_ObjectToSoftObjectReference(icon)
    end)
    if ok then
        once("icon assigned: " .. tostring(try(function()
            return system():Conv_SoftObjectReferenceToString(data.InventoryIcon):ToString()
        end)))
    end
    Item.iconSet, Item.iconFailed = ok, not ok
    if not ok then once("icon: " .. tostring(err) .. " (using the stink bomb's)") end
end

---------------------------------------------------------------------------
-- The ball: the engine's sphere with ball.png wrapped around it
---------------------------------------------------------------------------

local SPHERE = "/Engine/EngineMeshes/Sphere.Sphere"
local PAINT  = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque_OneSided.Widget3DPassThrough_Opaque_OneSided"
local PAINT2 = "/Engine/EngineMaterials/Widget3DPassThrough_Opaque.Widget3DPassThrough_Opaque"

-- Radius seen from above. Height is left out: the bottle's neck adds to it, and
-- the ball should match the bottle's round body.
local function meshSize(mesh)
    local e = mesh.ExtendedBounds.BoxExtent
    return (e.X + e.Y) / 2
end

-- Turns one model component from a bottle into the ball. If anything is
-- missing it stays a bottle.
local function toBall(part, context, upright)
    if not valid(part) or Item.ballFailed then return end
    local sphere = findOrLoad(SPHERE)
    local paint = findOrLoad(PAINT) or findOrLoad(PAINT2)
    local wrap = picture("ball.png", context)
    if not (sphere and paint and wrap) then       -- no ball will ever work
        Item.ballFailed = true
        once("ball model: missing" .. (sphere and "" or " sphere") .. (paint and "" or " material")
            .. (wrap and "" or " picture"))
        return
    end
    local ok, err = pcall(function()
        local bottle = part.StaticMesh
        if address(bottle) == address(sphere) then return end
        local size = part.RelativeScale3D.X
        if valid(bottle) then size = size * meshSize(bottle) / meshSize(sphere)
        else size = 0.05 end
        size = size * Config.BallSize
        part:SetStaticMesh(sphere)
        part:SetRelativeScale3D({ X = size, Y = size, Z = size })
        local m = part:CreateDynamicMaterialInstance(0, paint, FName("None"))
        assert(valid(m), "material not created")
        m:SetTextureParameterValue(FName("SlateUI"), wrap)
        once(("ball model in place, scale %.3f"):format(size))
    end)
    if not ok then       -- just this one, e.g. an item being merged into a stack
        once("one ball couldn't be painted: " .. tostring(err))
        return
    end
    pcall(function()
        if upright then part:SetAbsolute(false, true, false) end
        part:K2_SetRelativeRotation({ Pitch = Config.BallUpsideDown and 180.0 or 0.0, Yaw = 0.0, Roll = 0.0 },
            false, {}, true)
    end)
end

function Item.dressProjectile(projectile)
    if not Config.BallModel then return end
    toBall(try(function() return projectile.StaticMesh end), projectile, true)
end

-- Stinkballs in a hand or on the ground, noticed as the game creates them.
local NewItems, WatchedClass = {}, nil
local function watchItems(class)
    local a = address(class)
    if not Config.BallModel or WatchedClass == a then return end
    WatchedClass = a
    local ok, err = pcall(function()
        NotifyOnNewObject(BASE, function(o) NewItems[#NewItems + 1] = { o = o, tries = 0 } end)
    end)
    if not ok then once("can't watch for new Stinkballs: " .. tostring(err)) end
end

function Item.dressItems()                -- every tick, usually with nothing to do
    if #NewItems == 0 then return end
    local list = NewItems
    NewItems = {}
    for _, n in ipairs(list) do
        local o = n.o
        local name = valid(o) and try(function() return o:GetFullName() end) or ""
        if try(function() return o:IsActorBeingDestroyed() end) == true then name = "" end
        -- stink bombs are built on the same item: only exact Stinkballs count
        if name:find("^BPI_Grenade_Base_C ") and not name:find("Default__", 1, true) then
            local held = try(function() return o.StaticMesh end)
            if valid(held) then
                toBall(held, o, false)
                toBall(try(function() return o.WorldMeshComponent end), o, false)
            elseif n.tries < 10 then
                n.tries = n.tries + 1
                NewItems[#NewItems + 1] = n
            end
        end
    end
end

---------------------------------------------------------------------------
-- The item itself
---------------------------------------------------------------------------

-- The hidden parent is marked abstract, "only a template", and the game won't put
-- an abstract item in an inventory or load one from a save. The mark is the
-- lowest bit of UClass::ClassFlags, at 0xCC in this game (read from its own check
-- in the inventory's AddQuantityOfItems). Scripts can't normally reach it, so it's
-- registered as a custom property, and only written if the values around it make
-- sense for three classes we know.
local CLASS_ABSTRACT, CLASS_NATIVE, CLASS_BLUEPRINT = 0x1, 0x80, 0x40000
local FLAG_NAMES = { StinkballFlagsA = "/Script/CoreUObject.Class", StinkballFlagsB = "/Script/CoreUObject.Object" }
local flagName
local function readFlags(class, name)
    local v = class and try(function() return class[name] end)
    return math.type(v) == "integer" and v or nil
end

local function findFlags(class)
    if flagName ~= nil then return flagName end
    flagName = false
    for name, owner in pairs(FLAG_NAMES) do
        local ok, err = pcall(RegisterCustomProperty, { Name = name, Type = PropertyTypes.IntProperty,
            BelongsToClass = owner, OffsetInternal = 0xCC })
        local base, bomb = readFlags(class, name), readFlags(find(BOMB), name)
        local native = readFlags(find("/Script/Engine.Actor"), name)
        local function is(v, yes, no) return v and v & yes == yes and v & no == 0 end
        if is(base, CLASS_BLUEPRINT, CLASS_NATIVE) and is(native, CLASS_NATIVE, CLASS_BLUEPRINT)
           and is(bomb, CLASS_BLUEPRINT, CLASS_NATIVE | CLASS_ABSTRACT) then
            flagName = name
            break
        end
        once(("class flags via %s don't add up: base %s, stink bomb %s, actor %s%s"):format(name,
            tostring(base), tostring(bomb), tostring(native), ok and "" or ", " .. tostring(err)))
    end
    return flagName
end

local function makeSpawnable(class)
    local name = findFlags(class)
    if not name then return false end
    local flags = readFlags(class, name)
    if not flags then return false end
    if flags & CLASS_ABSTRACT == 0 then return true end
    local ok, err = pcall(function() class[name] = flags & ~CLASS_ABSTRACT end)
    local after = readFlags(class, name)
    if after == flags & ~CLASS_ABSTRACT then
        once(("item unlocked (flags %#x -> %#x)"):format(flags, after))
        return true
    end
    once("couldn't unlock the item: " .. (ok and "flags stayed " .. tostring(after) or tostring(err)))
    return false
end

-- The hidden parent has no model of its own: borrow the stink bomb's.
local function copyModels()
    for _, part in ipairs({ { BASE .. ":StaticMesh_GEN_VARIABLE", BOMB .. ":StaticMesh_GEN_VARIABLE" },
                            { BASEDO .. ":WorldMeshComp", BOMBDO .. ":WorldMeshComp" } }) do
        local to, from = find(part[1]), find(part[2])
        if to and from then
            local ok, err = pcall(function()
                to.StaticMesh = from.StaticMesh
                for _, p in ipairs({ "RelativeLocation", "RelativeScale3D" }) do
                    to[p].X, to[p].Y, to[p].Z = from[p].X, from[p].Y, from[p].Z
                end
                for _, a in ipairs({ "Pitch", "Yaw", "Roll" }) do
                    to.RelativeRotation[a] = from.RelativeRotation[a]
                end
            end)
            if not ok then once("model: " .. tostring(err)) end
        else once("model part not found: " .. part[to and 2 or 1]) end
    end
end

-- Whoever keeps the game's list of every recipe, once it has been filled in.
local function recipeBook()
    for _, kind in ipairs({ "SLAssetManager", "SLSingleton", "SLGameInstance", "AssetManager" }) do
        local o = try(function() return FindFirstOf(kind) end)
        local n = valid(o) and try(function() return #o.AllCraftingRecipes end)
        if type(n) == "number" and n > 0 then
            once("recipe list found in " .. kind .. " (" .. n .. ")")
            return o, n
        end
    end
end

local function listRecipe(recipe)
    local game, n = recipeBook()
    if not game then once("recipe list not found yet") return false end
    local list = game.AllCraftingRecipes
    local has, all = false, {}
    pcall(function()
        list:ForEach(function(_, e)
            local r = e:get()
            all[#all + 1] = r
            if address(r) == address(recipe) then has = true end
        end)
    end)
    if has then return true end
    if Item.listFailed then return false end
    local ok, err = pcall(function() list[n + 1] = recipe end)
    if ok and (try(function() return #game.AllCraftingRecipes end) or 0) > n then
        once("recipe added (" .. n .. " -> " .. (n + 1) .. " recipes)")
        return true
    end
    all[#all + 1] = recipe
    local ok2, err2 = pcall(function() game.AllCraftingRecipes = all end)
    if ok2 and (try(function() return #game.AllCraftingRecipes end) or 0) > n then
        once("recipe added by replacing the list")
        return true
    end
    Item.listFailed = true
    once("couldn't add the recipe: " .. tostring(err) .. " / " .. tostring(err2))
    return false
end

-- "stinkball", "stink bomb" or nil, from an item's exact class
local function kindOf(item)
    local class = valid(item) and try(function() return item:GetClass():GetFullName() end) or ""
    if class:sub(-#BASE) == BASE then return "stinkball" end
    if class:sub(-#BOMB) == BOMB then return "stink bomb" end
end

-- The game asks an item which projectile to throw just before throwing it. That
-- tells us whether the next one is a Stinkball or a stink bomb.
local Hooked = {}
local function hookThrow(path, kind)
    local f = find(path)
    local a = f and address(f)
    if not a or Hooked[path] == a then return end
    Hooked[path] = a
    local ok, err = pcall(function()
        RegisterHook(path, function(self, out)
            -- go by the item asking, not by which function it used
            Item.lastKind = kindOf(try(function() return self:get() end)) or kind
            if Item.lastKind ~= "stinkball" then return end
            pcall(function()
                if valid(out:get()) then return end        -- it already has one
                local shot = find(SHOT)
                if shot then out:set(shot) end
            end)
        end)
    end)
    once((ok and "hooked " or "couldn't hook ") .. kind .. " throws" .. (ok and "" or ": " .. tostring(err)))
end

-- Called once a second. Cheap once everything is in place. The game can unload
-- and reload the parent item, which would reset it, so it keeps checking.
function Item.update()
    if not Config.SeparateItem then Item.why = "it's turned off in config.lua" return end
    Item.why = "the game is still starting"
    if not valid(try(function() return FindFirstOf("GameInstance") end)) then return end

    local class = find(BASE)
    if not class or not find(BOMB) then
        findOrLoad(BOMB, DIR .. "StinkBomb/BPI_StinkBomb.BPI_StinkBomb")
        class = find(BASE)
    end
    local object, original = find(BASEDO), findOrLoad(DATA)
    if not (class and object and original) then
        Item.ready = false
        Item.why = "waiting for:" .. (class and "" or " base item") .. (object and "" or " base defaults")
            .. (original and "" or " stink bomb data")
        once(Item.why)
        return
    end

    local data, isNew = copyOf(original, "DI_Stinkball")
    if not data then Item.ready = false; Item.why = "its data couldn't be created" return end
    once("item data created")
    -- Two items stack when one's class is built on the other's and their quality
    -- and tier match. The stink bomb is built on this item, so with equal tiers an
    -- equipped Stinkball just joins the stink bombs in the hand. A different tier
    -- keeps them apart.
    local tier = try(function() return original.StartingTier end) or 6
    Item.bombTier = tier
    if try(function() return data.StartingTier end) ~= tier - 1 then
        local ok, err = pcall(function() data.StartingTier = tier - 1 end)
        once(("tier %s, stink bomb's is %s%s"):format(tostring(try(function() return data.StartingTier end)),
            tostring(tier), ok and "" or " (" .. tostring(err) .. ")"))
    end
    if isNew or not Item.named then
        local ok, err = pcall(function()
            data.DisplayName = FText(Config.ItemName)
            data.Description = FText(Config.ItemDescription)
        end)
        if not ok then once("name: " .. tostring(err)) end
        Item.named = true
    end
    if not Item.recipe or not valid(Item.recipe) then
        Item.recipe = nil
        if not Item.recipeFailed then
            local made, later = makeRecipe(class)
            Item.recipe, Item.recipeFailed = made, not made and not later
        end
        if Item.recipe then pcall(function() data.CraftingRecipe = Item.recipe end) end
    end

    if address(try(function() return object.ItemData end)) ~= address(data) then
        local ok, err = pcall(function() object.ItemData = data end)
        if not ok then once("item data not accepted: " .. tostring(err)) end
        copyModels()
        -- what the item would throw by itself, for the log
        local own = try(function()
            local t = {}
            object:GetProjectileClass(t)
            return (t.OutProjectileClass or t[1]):GetFullName()
        end)
        once("item data in place. Its own projectile: " .. tostring(own))
    end
    -- If the game reloads the stink bomb while its parent is changed, it would
    -- inherit the Stinkball's data. Put its own back.
    local bomb = find(BOMBDO)
    if bomb and address(try(function() return bomb.ItemData end)) == address(data) then
        pcall(function() bomb.ItemData = original end)
        once("gave the stink bomb its own data back")
    end
    local was = Item.ready
    Item.ready = address(try(function() return object.ItemData end)) == address(data)
    Item.why = Item.ready and "ready" or "the item didn't keep its new data"
    if Item.ready and not makeSpawnable(class) then
        Item.ready, Item.why = false, "the game's lock on the item couldn't be removed"
    end

    hookThrow(BASE .. ":GetProjectileClass", "stinkball")
    hookThrow(BOMB .. ":GetProjectileClass", "stink bomb")
    applyIcon(data)
    watchItems(class)
    Item.craftable = Item.recipe ~= nil and listRecipe(Item.recipe)
    if Item.ready and not was then log("[item] the Stinkball exists") end
end

---------------------------------------------------------------------------
-- Giving Stinkballs
---------------------------------------------------------------------------

-- Does this inventory or equipment belong to the local player?
local function isMine(o, pc)
    local pawn, state = try(function() return pc.Pawn end), try(function() return pc.PlayerState end)
    for _ = 1, 4 do
        if not valid(o) then return false end
        local a = address(o)
        if a == address(pc) or (valid(pawn) and a == address(pawn))
           or (valid(state) and a == address(state)) then return true end
        o = try(function() return o:GetOwner() end)
    end
    return false
end

local function mine(kind, pc)
    for _, o in ipairs(try(function() return FindAllOf(kind) end) or {}) do
        if valid(o) and isMine(o, pc) then return o end
    end
end

-- Stinkballs in a list of items, or nil if the list can't be read. Stink bombs
-- are built on the same item, so the class has to match exactly.
local function countIn(list)
    if list == nil then return nil end
    local n, seen, bombs = 0, nil, 0
    local function add(e)
        local item = try(function() return e:get() end) or e
        local kind = kindOf(item)
        if kind then seen = { kind = kind, item = item } end
        if kind == "stink bomb" then bombs = bombs + 1 end
        if kind == "stinkball" and Item.bombTier
           and try(function() return item.TierOverride end) == Item.bombTier then
            pcall(function() item.TierOverride = -1 end)      -- saved with the old tier
        end
        if kind == "stinkball" then n = n + (try(function() return item.Quantity end) or 1) end
    end
    if try(function() list:ForEach(function(_, e) add(e) end) return true end) then return n, seen, bombs end
    if type(list) ~= "table" then return nil end
    for _, e in pairs(list) do add(e) end
    return n, seen, bombs
end

-- What the player has equipped: { kind, item }, or nil if neither
local function equipped(pc)
    for _, kind in ipairs({ "SLPlayerCharacterEquipment", "SLCharacterEquipment" }) do
        local worn = mine(kind, pc)
        if worn then
            local n, seen = countIn(try(function() return worn:GetEquippedItems() end))
            return seen, n or 0
        end
    end
    return nil, 0
end

local function stock(pc)
    local bag = mine("SLPlayerCharacterInventory", pc)
    if not bag or try(function() return bag.bIsLoading end) == true then return nil end
    local carried, _, bombs = countIn(try(function() return bag:GetInventoryItems() end))
    if not carried then return nil end
    local held, n = equipped(pc)
    if held and held.kind == "stink bomb" then bombs = bombs + 1 end
    return carried + n, bag, bombs
end

---------------------------------------------------------------------------
-- Getting a Stinkball into the hand
---------------------------------------------------------------------------

local function findInBag(pc, kind)
    local bag = mine("SLPlayerCharacterInventory", pc)
    local found
    pcall(function()
        local list = bag:GetInventoryItems()
        local function look(e)
            local item = try(function() return e:get() end) or e
            if not found and kindOf(item) == kind then found = item end
        end
        if not try(function() list:ForEach(function(_, e) look(e) end) return true end) then
            for _, e in pairs(list) do look(e) end
        end
    end)
    return found
end

local function equipment(pc)
    return mine("SLPlayerCharacterEquipment", pc) or mine("SLCharacterEquipment", pc)
end

-- Every answer the game gives about an item, on one line
local function describe(pc, item)
    local out = {}
    local function say(name, f)
        local ok, v = pcall(f)
        if not ok then v = "error" end
        if type(v) == "userdata" then
            v = try(function() return v:ToString() end) or try(function() return v:GetFullName():match("[^/]*$") end) or "?"
        end
        out[#out + 1] = name .. "=" .. tostring(v)
    end
    local data = try(function() return item.ItemData end)
    say("data", function() return data end)
    for _, p in ipairs({ "Quantity", "Durability", "ItemState" }) do say(p, function() return item[p] end) end
    for _, p in ipairs({ "QuantityLimit", "StartingTier", "MaxDurability" }) do say(p, function() return data[p] end) end
    for _, p in ipairs({ "EquipLocations", "EquipPerks" }) do say("#" .. p, function() return #data[p] end) end
    say("slot", function() return data.EquipLocations[1].SlotName end)
    say("pose", function() return data.Pose.TagName end)
    say("perk1", function() return data.EquipPerks[1] end)
    say("perk1 ability", function() return data.EquipPerks[1].GrantedAbility.Ability end)
    say("hotbar ability", function() return data.AbilityInActionbar.Ability end)
    for _, f in ipairs({ "IsEquipment", "CanBePlacedInActionbar", "IsEquipped", "HasRemainingDurability",
                         "GetMaxDurability", "GetTier", "GetQuantityLimit" }) do say(f, function() return item[f](item) end) end
    say("stacks with held", function() return equipped(pc).item:CanLegallyStackWithItem(item) end)
    say("slot ok", function() return item:IsEquipmentSlotValidForItem(FName("MainHand")) end)
    local eq = equipment(pc)
    say("can equip", function() return eq:CanEquipItem(item, FName("MainHand"), false).TagName end)
    say("in hotbar rules", function()
        return mine("SLHotbar", pc):CanAssignItemToHotbar(item)
    end)
    return table.concat(out, ", ")
end

-- Asks the game to equip one, the way its inventory screen does.
function Item.hold(pc)
    local item = findInBag(pc, "stinkball")
    if not item then return false, "none in your inventory" end
    local eq = equipment(pc)
    if not eq then return false, "can't find your equipment" end
    log("[hold] Stinkball: " .. describe(pc, item))
    local bomb = findInBag(pc, "stink bomb")
    if bomb then log("[hold] stink bomb, to compare: " .. describe(pc, bomb)) end
    local function holding()
        local held = equipped(pc)
        return held ~= nil and held.kind == "stinkball"
    end
    if holding() then return true end

    local stash
    for _, o in ipairs(try(function() return FindAllOf("SLStashInteractComp") end) or {}) do
        if isMine(o, pc) then stash = o end
    end
    if stash then
        local ok, v = pcall(function()
            return stash:TryEquipItemFromInventory(item, eq, FName("MainHand"), true)
        end)
        log("[hold] equip from inventory: " .. tostring(v) .. (ok and "" or " (error)"))
        if holding() then return true end
    else log("[hold] no inventory handler found") end
    return false, "the game refused to equip it"
end

-- Using an item from the hotbar runs this ability. If it was a Stinkball and
-- nothing changed in the hand shortly after, equip it directly.
local Later = {}                -- { at = os.clock(), run = function }
local EQUIP = "/Game/AbilitySystem/Abilities/Misc/GA_EquipUnequipItem.GA_EquipUnequipItem_C"
local hotbarHook
local function hookHotbar()
    local f = find(EQUIP .. ":K2_ActivateAbility")
    local a = f and address(f)
    if not a or a == hotbarHook then return end
    hotbarHook = a
    local ok, err = pcall(function()
        RegisterHook(EQUIP .. ":K2_ActivateAbility", function(self)
            local source = try(function() return self:get():GetCurrentSourceObject() end)
            local kind = kindOf(source)
            log("[hold] hotbar used: " .. (kind or try(function() return source:GetClass():GetFullName():match("[^.]*$") end) or "?"))
            if kind ~= "stinkball" or Item.held == "stinkball" then return end
            Later[#Later + 1] = { at = os.clock() + 1.5, run = function()
                local pc = try(function() return FindFirstOf("PlayerController") end)
                local held = valid(pc) and equipped(pc)
                if held and held.kind == "stinkball" then return end
                local good, why = Item.hold(pc)
                log("[hold] after the hotbar did nothing: " .. (good and "equipped" or tostring(why)))
            end }
        end)
    end)
    once((ok and "watching the hotbar" or "can't watch the hotbar: " .. tostring(err)))
end

function Item.runLater()
    for i = #Later, 1, -1 do
        if os.clock() >= Later[i].at then
            local job = table.remove(Later, i)
            local ok, err = pcall(job.run)
            if not ok then log("[hold] " .. tostring(err)) end
        end
    end
end

---------------------------------------------------------------------------
-- What's in the player's hand
---------------------------------------------------------------------------

local BOTTLE = DIR .. "StinkBomb/SM_Stink_Grenade.SM_Stink_Grenade"
local heldAddress, looks = nil, 0

-- Lists, for the log, every bottle or ball model near the player, and turns the
-- player's own bottles into balls.
local function inspectHand(pc, held)
    local pawn = try(function() return pc.Pawn end)
    local at = try(function() return pawn:K2_GetActorLocation() end)
    local bottle, sphere = find(BOTTLE), find(SPHERE)
    if not at then return end
    for _, part in ipairs(try(function() return FindAllOf("StaticMeshComponent") end) or {}) do
        local mesh = valid(part) and try(function() return part.StaticMesh end)
        local m = mesh and address(mesh)
        if m and ((bottle and m == address(bottle)) or (sphere and m == address(sphere))) then
            local p = try(function() return part:K2_GetComponentLocation() end)
            local owner = try(function() return part:GetOwner() end)
            local far = p and math.sqrt((p.X - at.X) ^ 2 + (p.Y - at.Y) ^ 2 + (p.Z - at.Z) ^ 2) or -1
            if p and far < 400 then
                log(("[look] %s on %s, %.0f away, visible %s, hidden owner %s, size %.3f, paint %s"):format(
                    m == address(bottle) and "bottle" or "ball",
                    (try(function() return part:GetFullName() end) or "?"):match("[^.]*%.[^.]*$") or "?", far,
                    tostring(try(function() return part:IsVisible() end)),
                    tostring(try(function() return owner.bHidden end)),
                    try(function() return part.RelativeScale3D.X end) or 0,
                    (try(function() return part:GetMaterial(0):GetFullName() end) or "?"):match("[^/]*$")))
                if bottle and m == address(bottle) and kindOf(owner) ~= "stink bomb" and isMine(owner, pc) then
                    toBall(part, owner, false)
                end
            end
        end
    end
    if held then
        log("[look] holding " .. (try(function() return held:GetFullName() end) or "?"):match("^%S+"))
    end
end

-- Once a second: remembers what's held, and checks its model after a change.
function Item.watchHand(pc)
    if not Item.ready or not valid(pc) then return end
    hookHotbar()
    local held = equipped(pc)
    Item.held = held and held.kind or nil
    local before = Item.count
    Item.count = stock(pc)
    if before and Item.count and before ~= Item.count then
        log(("[hold] Stinkballs %d -> %d, holding %s"):format(before, Item.count, tostring(Item.held)))
    end
    local a = held and address(held.item)
    if a ~= heldAddress then heldAddress, looks = a, 0 end
    if not held or held.kind ~= "stinkball" or not Config.BallModel then return end
    toBall(try(function() return held.item.StaticMesh end), held.item, false)   -- does nothing if it's a ball
    looks = looks + 1
    if looks == 2 then inspectHand(pc, held.item) end
end

-- The kind of a bomb that was just thrown. The equipped item decides; if that
-- was the last one, what was held a moment ago; then what the game asked for.
function Item.thrownKind(asked)
    local pc = try(function() return FindFirstOf("PlayerController") end)
    local held = valid(pc) and equipped(pc) or nil
    local kind = (held and held.kind) or Item.held
    local n, _, bombs = nil, nil, nil
    if valid(pc) then n, _, bombs = stock(pc) end
    if not kind then
        -- The hand can't be read: did the Stinkballs go down, or is there
        -- nothing else it could have been?
        if n and ((Item.count and n < Item.count) or (n > 0 and bombs == 0)) then kind = "stinkball"
        else kind = asked end
    end
    log(("Thrown: %s (equipped %s, a moment ago %s, game asked %s, Stinkballs %s -> %s, stink bombs %s)"):format(
        tostring(kind), held and held.kind or "nothing", tostring(Item.held), tostring(asked),
        tostring(Item.count), tostring(n), tostring(bombs)))
    return kind
end

-- Returns how many arrived, and why not if none did.
function Item.give(pc, amount)
    if not Item.ready then return 0, Item.why or "the item isn't ready" end
    local before, bag = stock(pc)
    if not before then return 0, "can't read your inventory" end
    if try(function() return bag:HasAuthority() end) == false then return 0, "only the host can do this" end
    local ok, err = pcall(function() bag:AddQuantityOfItems(find(BASE), amount, -1, -1) end)
    local got = (stock(pc) or before) - before
    if got > 0 then return got end
    if try(function() return bag:GetFreeInventorySlotCount() end) == 0 then return 0, "full" end
    return 0, ok and "the game didn't add any" or tostring(err)
end

-- Once a second. Having none has to hold for a few seconds first, so a save
-- that is still loading isn't mistaken for an empty bag.
local none, failures, wait, toldFull = 0, 0, 0, false
function Item.autoGive(pc, say)
    if not Config.AutoGive or not Item.ready or failures >= 3 then return end
    if wait > 0 then wait = wait - 1 return end
    if not valid(pc) or not valid(try(function() return pc.Pawn end)) then none = 0 return end
    local n = stock(pc)
    if n == nil then none = 0 once("waiting to read your inventory") return end
    if n > 0 then none, toldFull = 0, false return end
    none = none + 1
    if none < 5 then return end
    none = 0
    local got, why = Item.give(pc, Config.AutoGiveAmount)
    if got > 0 then
        failures = 0
        say(("+%d %ss"):format(got, Config.ItemName))
    elseif why == "full" then
        wait = 10
        if not toldFull then say("No room for " .. Config.ItemName .. "s") end
        toldFull = true
    else
        failures, wait = failures + 1, 10
        log("[item] couldn't give Stinkballs: " .. tostring(why) .. (failures >= 3 and " (giving up)" or ""))
    end
end

return Item
