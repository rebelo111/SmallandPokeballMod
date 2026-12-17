-- SmallandStinkball settings. Restart the game after changing anything here.
-- Chances go from 0.0 (never) to 1.0 (always).
return {
    -- ---- the Stinkball item ----
    SeparateItem = true,       -- false = stink bombs catch animals, as before
    ItemName = "Stinkball",
    ItemDescription = "A stink bomb with a gentler brew. Knocks an animal out and may win it over. Weakened animals are easier to catch.",
    StinkballsPerCraft = 10,   -- costs the same as a batch of stink bombs
    CustomIcon = true,         -- icon.png
    BallModel = true,          -- a red and white ball instead of the bottle (ball.png)
    BallSize = 1.0,            -- 1.0 = same size as the stink bomb's round body
    BallUpsideDown = false,    -- set to true if red ends up on top
    AutoGive = true,           -- puts Stinkballs in your inventory whenever you have none
    AutoGiveAmount = 50,
    GiveKey = true,            -- Ctrl+Shift+O gives you another batch

    -- ---- catch chance ----
    -- Every species has a taming difficulty in the game's files
    -- (ladybug 3, gecko 8, mantis 16, stink bug 24). Species without one,
    -- like bosses, count as the hardest.
    EasyChance      = 0.60,   -- chance for the easiest animals, at full health
    HardChance      = 0.20,   -- chance for the hardest animals, at full health
    EasyDifficulty  = 3,
    HardDifficulty  = 24,

    LowHealthBonus  = 0.35,   -- added as health drops (all of it at nearly 0 health)
    UntameableScale = 0.75,   -- multiplier for species the game doesn't let you tame
    BossScale       = 0.50,   -- multiplier for bosses

    MinChance       = 0.03,
    MaxChance       = 0.95,
    AlwaysCatch     = false,  -- true = every throw works (good for a first test)

    -- ---- what can be caught ----
    CatchUntameable = true,   -- species the game normally doesn't let you tame
    CatchBosses     = true,
    -- Matched against the animal's class path.
    BossNames  = {
        "SpiderBoss",              -- Spooky Spider and Wyrd-crazed Whip Spider
        "SpiderMom",               -- Spider Matriarch
        "SpiderAlbino",            -- Giant Albino Spider
        "KingStagBeetle",
        "RhinoBeetle",
        "BlackHornet",
        "WaspQueen",
        "MantisElite",             -- Red Mantis
        "FrogAncient",
        "BP_RufousBelliedTit_C",   -- the adult, not the chick
        "BP_Hawk",                 -- Goshawk
    },
    -- Animals whose class path contains one of these are never caught.
    -- Empty = everything can be caught. To protect quest companions, use:
    --   { "ForgottenCompanion", "Roadsman_Companion", "_Comp_" }
    NeverCatch = {},

    -- ---- companion limit ----
    MaxCompanions      = 4,      -- the game's own limit; going higher is untested
    RespectPartyPoints = false,  -- true = also obey the game's party points

    -- ---- feel ----
    KnockoutSeconds = 5,    -- how long the animal is out cold before the result
    ShieldSeconds = 4,      -- a caught animal takes no damage from the gas for this long
    BlastProtection = true, -- animals near a flying stink bomb take no damage, so
                            -- small ones survive (false = the bomb hurts again)
    ShowMessages  = true,   -- on-screen messages (they always go to UE4SS.log too)

    -- ---- companion helper ----
    -- Only for species the game doesn't normally let you tame. It steps in when
    -- one that should be following you gets left behind.
    HelpFollow       = true,
    FollowDistance   = 1500,  -- further than this and not catching up = needs help
    TeleportDistance = 6000,  -- further than this = brought straight to you
}
