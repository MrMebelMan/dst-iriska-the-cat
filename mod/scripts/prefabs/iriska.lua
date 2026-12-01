local brain = require("brains/iriskabrain")

local assets =
{
    Asset("ANIM", "anim/iriska_build.zip"),
    Asset("ANIM", "anim/iriska_basic.zip"),
    Asset("ANIM", "anim/iriska_emotes.zip"),
    Asset("ANIM", "anim/iriska_traits.zip"),
    Asset("ANIM", "anim/iriska_jump.zip"),
}

local WAKE_TO_FOLLOW_DISTANCE = 6
local SLEEP_NEAR_LEADER_DISTANCE = 5

local NAP_CHECK_PERIOD = 20
local NAP_CHANCE = 0.3
local NAP_COOLDOWN = 240
local NAP_MIN, NAP_MAX = 30, 90
local NAP_NEAR_LEADER = 5

-- she only sleeps once her leader has stayed within SETTLE_RADIUS for SETTLE_TIME (at base, not exploring)
local SETTLE_CHECK_PERIOD = 2
local SETTLE_RADIUS = 12
local SETTLE_TIME = 60

local POOP_CHANCE = 0.1
local POOP_DELAY_MIN, POOP_DELAY_MAX = 20, 60
local POOP_RETRY = 10

-- one zoomies run per evening (at a random moment after dusk starts), sometimes a second one at night
local ZOOMIES_DUSK_DELAY_MIN, ZOOMIES_DUSK_DELAY_MAX = 5, 60
local ZOOMIES_NIGHT_CHANCE = 0.35
local ZOOMIES_NIGHT_DELAY_MIN, ZOOMIES_NIGHT_DELAY_MAX = 5, 45
local ZOOMIES_RETRY = 3

-- begging: a player opens a fridge or cook pot near her
local BEG_RANGE = 15
local BEG_CHANCE = 0.25
local BEG_TIME = 9
local BEG_COOLDOWN = 240

-- rain: she wants shelter (a tree or anything tagged "shelter", as the game checks for players)
local SHELTER_RADIUS = 2
local SHELTER_MUST_TAGS = {"shelter"}
local SHELTER_CANT_TAGS = {"FX", "NOCLICK", "DECOR", "INLIMBO", "stump", "burnt"}
local RAIN_COMPLAIN_PERIOD = 20
local RAIN_COMPLAIN_CHANCE = 0.3
local RAIN_ZOOMIES_RETRY = 30

-- hot days: she naps in the shade, more often, and skips zoomies
local HOT_TEMP = 55
local HOT_NAP_CHANCE = 0.7
local HOT_NAP_COOLDOWN = 90

-- lightning: she bolts away from a strike, then hisses at it
local FRIGHT_RANGE = 20
local FRIGHT_RUN_DIST = 10
local FRIGHT_TIME = 2.5

-- eyes shine in the dark: drawn unlit plus bloom at night, except while she sleeps (eyelids closed)
local EYE_GLOW_PERIOD = 0.5
local SLEEPING_TAG = "iriska_sleeping"

local prefabs =
{
    "poop",
}

-- hunger makes her sluggish: activity is 1 above HUNGRY_PERISH_PERCENT and falls to ACTIVITY_MIN when starving
local ACTIVITY_MIN = 0.4
local ACTIVITY_PERIOD = 2
local MIN_SPEED_MULT = 0.5
local BEG_CHANCE_HUNGRY = 1
local BEG_COOLDOWN_HUNGRY = 60
local NAP_CHANCE_MAX = 0.9

local HUNGRY_PERISH_PERCENT = 0.5
local STARVING_PERISH_PERCENT = 0.2

local function GetLeader(inst)
    return inst.components.follower:GetLeader()
end

local function IsLeaderSleeping(inst)
    local leader = GetLeader(inst)
    return leader ~= nil and leader:HasTag("sleeping")
end

local function TrackLeaderSettled(inst)
    local leader = GetLeader(inst)
    if leader == nil then
        inst._settleleader = nil
        return
    end
    local pos = leader:GetPosition()
    if leader ~= inst._settleleader or distsq(pos, inst._settlepos) > SETTLE_RADIUS * SETTLE_RADIUS then
        inst._settleleader = leader
        inst._settlepos = pos
        inst._settletime = GetTime()
    end
end

local function IsLeaderSettled(inst)
    local leader = GetLeader(inst)
    return leader == nil
        or leader:HasTag("sleeping")
        or (leader == inst._settleleader and GetTime() - inst._settletime > SETTLE_TIME)
end

local function IsNapping(inst)
    return inst._napuntil ~= nil and GetTime() < inst._napuntil
end

local function ShouldWakeUp(inst)
    local leader = GetLeader(inst)
    if IsNapping(inst) and (leader == nil or inst.components.follower:IsNearLeader(WAKE_TO_FOLLOW_DISTANCE)) then
        return StandardWakeChecks(inst)
    end
    if leader == nil then
        return DefaultWakeTest(inst)
    end
    return (DefaultWakeTest(inst) and not IsLeaderSleeping(inst)) or not inst.components.follower:IsNearLeader(WAKE_TO_FOLLOW_DISTANCE)
end

local function ShouldSleep(inst)
    if inst._zooming then
        return false
    end
    local leader = GetLeader(inst)
    if IsNapping(inst) then
        return StandardSleepChecks(inst)
    end
    if leader == nil then
        return DefaultSleepTest(inst)
    end
    return (DefaultSleepTest(inst) or IsLeaderSleeping(inst))
        and IsLeaderSettled(inst)
        and inst.components.follower:IsNearLeader(SLEEP_NEAR_LEADER_DISTANCE)
end

local function Poop(inst)
    if inst.components.sleeper:IsAsleep() or inst.sg:HasStateTag("busy") then
        inst:DoTaskInTime(POOP_RETRY, Poop)
        return
    end
    local angle = (180 - inst.Transform:GetRotation()) * DEGREES
    local x, y, z = inst.Transform:GetWorldPosition()
    local poop = SpawnPrefab("poop")
    poop.Transform:SetPosition(x + 0.6 * math.cos(angle), 0, z + 0.6 * math.sin(angle))
    if poop.MakeIriskaSized ~= nil then
        poop:MakeIriskaSized()
    end
    inst.SoundEmitter:PlaySound("dontstarve/creatures/monkey/poopsplat")
end

-- never below ACTIVITY_MIN, so callers can divide by it
local function GetActivity(inst)
    local perishable = inst.components.perishable
    local p = perishable ~= nil and math.clamp(perishable:GetPercent() or 1, 0, 1) or 1
    if p >= HUNGRY_PERISH_PERCENT then
        return 1
    end
    return math.max(ACTIVITY_MIN, ACTIVITY_MIN + (1 - ACTIVITY_MIN) * p / HUNGRY_PERISH_PERCENT)
end

-- 0 when fed, 1 when starving
local function GetHungerLevel(inst)
    return (1 - GetActivity(inst)) / (1 - ACTIVITY_MIN)
end

local function UpdateActivity(inst)
    local speed = TUNING.CRITTER_WALK_SPEED * math.max(GetActivity(inst), MIN_SPEED_MULT)
    inst.components.locomotor.walkspeed = speed
    inst.components.embarker.embark_speed = speed
end

local function IsSheltered(inst)
    local x, y, z = inst.Transform:GetWorldPosition()
    return TheSim:CountEntities(x, y, z, SHELTER_RADIUS, SHELTER_MUST_TAGS, SHELTER_CANT_TAGS) > 0
end

local function IsWet(inst)
    return TheWorld.state.israining and not IsSheltered(inst)
end

local function IsHot()
    return TheWorld.state.isday and TheWorld.state.temperature >= HOT_TEMP
end

-- the brain looks for a tree to sit under when this is true
local function NeedsCover(inst)
    return (TheWorld.state.israining or IsHot()) and not IsSheltered(inst)
end

local function TryZoomies(inst)
    inst._zoomiestask = nil
    if TheWorld.state.isday then
        return
    end
    if TheWorld.state.israining or TheWorld.state.temperature >= HOT_TEMP then
        inst._zoomiestask = inst:DoTaskInTime(RAIN_ZOOMIES_RETRY, TryZoomies)
        return
    end
    local retry = inst:IsInLimbo() or inst:GetCurrentPlatform() ~= nil or inst.sg:HasStateTag("busy")
    if inst.components.sleeper:IsAsleep() then
        inst.components.sleeper:WakeUp()
        retry = true
    end
    if retry then
        inst._zoomiestask = inst:DoTaskInTime(ZOOMIES_RETRY, TryZoomies)
        return
    end
    -- a hungry cat has no energy to spare
    if math.random() > GetActivity(inst) then
        return
    end
    inst.sg:GoToState("zoomies")
end

local function ScheduleZoomies(inst, delaymin, delaymax)
    if inst._zoomiestask == nil then
        inst._zoomiestask = inst:DoTaskInTime(GetRandomMinMax(delaymin, delaymax), TryZoomies)
    end
end

local function OnPhase(inst, phase)
    if phase == "dusk" then
        ScheduleZoomies(inst, ZOOMIES_DUSK_DELAY_MIN, ZOOMIES_DUSK_DELAY_MAX)
    elseif phase == "night" and math.random() < ZOOMIES_NIGHT_CHANCE then
        ScheduleZoomies(inst, ZOOMIES_NIGHT_DELAY_MIN, ZOOMIES_NIGHT_DELAY_MAX)
    end
end

local function oneat(inst, food, feeder)
    local perish = inst.components.perishable:GetPercent()
    local is_wellfed = inst.components.crittertraits:IsDominantTrait("wellfed")
    if perish <= STARVING_PERISH_PERCENT then
        inst.components.perishable.perishtime = math.max(inst.components.perishable.perishtime - TUNING.CRITTER_HUNGERTIME_DELTA, is_wellfed and TUNING.CRITTER_DOMINANTTRAIT_HUNGERTIME_MIN or TUNING.CRITTER_HUNGERTIME_MIN)
    elseif perish <= HUNGRY_PERISH_PERCENT then
        inst.components.perishable.perishtime = math.min(inst.components.perishable.perishtime + TUNING.CRITTER_HUNGERTIME_DELTA, is_wellfed and TUNING.CRITTER_DOMINANTTRAIT_HUNGERTIME_MAX or TUNING.CRITTER_HUNGERTIME_MAX)
    elseif is_wellfed and inst.components.perishable.perishtime < TUNING.CRITTER_DOMINANTTRAIT_HUNGERTIME_MIN then
        inst.components.perishable.perishtime = TUNING.CRITTER_DOMINANTTRAIT_HUNGERTIME_MIN
    end

    inst.components.perishable:SetPercent(1)
    inst.components.perishable:StartPerishing()

    -- whoever fed her last is the one she follows
    if feeder ~= nil and feeder:IsValid() and feeder:HasTag("player") then
        inst.components.follower:SetLeader(feeder)
    end
    -- eat state ends in the cute emote, which meows
    inst.sg.mem.queuethankyou = true

    if math.random() < POOP_CHANCE then
        inst:DoTaskInTime(GetRandomMinMax(POOP_DELAY_MIN, POOP_DELAY_MAX), Poop)
    end
end

local function GetPeepChance(inst)
    local hunger_percent = inst.components.perishable:GetPercent()
    if hunger_percent <= 0 then
        return 0.8
    elseif hunger_percent < STARVING_PERISH_PERCENT then
        return (0.2 - hunger_percent) * 2
    elseif hunger_percent < HUNGRY_PERISH_PERCENT then
        return 0.025
    end
    return 0
end

local function IsAffectionate(inst)
    return inst.components.perishable == nil or inst.components.perishable:GetPercent() > STARVING_PERISH_PERCENT
end

local function IsHungry(inst)
    return inst.components.perishable ~= nil and inst.components.perishable:GetPercent() <= HUNGRY_PERISH_PERCENT
end

local function IsPlayful(inst)
    return IsAffectionate(inst)
end

local function IsSuperCute(inst)
    return true
end

local function LeaderIsIdle(leader)
    return leader.components.locomotor == nil or not leader.components.locomotor:WantsToMoveForward()
end

-- daytime nap when nobody needs her: no leader, or a settled leader standing next to her
local function TryNap(inst)
    local hot = IsHot()
    local cooldown = hot and HOT_NAP_COOLDOWN or NAP_COOLDOWN
    if TheWorld.state.isnight or inst.components.sleeper:IsAsleep() or inst.sg:HasStateTag("busy")
        or GetTime() - (inst._lastnap or -cooldown) < cooldown or math.random() > math.min((hot and HOT_NAP_CHANCE or NAP_CHANCE) / GetActivity(inst), NAP_CHANCE_MAX) then
        return
    end
    local leader = GetLeader(inst)
    if IsWet(inst) or (hot and not IsSheltered(inst)) then
        return
    end
    if leader ~= nil and not (inst.components.follower:IsNearLeader(NAP_NEAR_LEADER) and LeaderIsIdle(leader) and IsLeaderSettled(inst)) then
        return
    end
    inst._lastnap = GetTime()
    inst._napuntil = GetTime() + GetRandomMinMax(NAP_MIN, NAP_MAX)
end

local function OnLightning(inst, pos)
    if pos == nil or inst:IsInLimbo() or inst:GetDistanceSqToPoint(pos:Get()) > FRIGHT_RANGE * FRIGHT_RANGE then
        return
    end
    local x, y, z = inst.Transform:GetWorldPosition()
    local dx, dz = x - pos.x, z - pos.z
    local len = math.sqrt(dx * dx + dz * dz)
    if len < 0.1 then
        local a = math.random() * 2 * PI
        dx, dz, len = math.cos(a), math.sin(a), 1
    end
    inst._frightpos = Vector3(x + dx / len * FRIGHT_RUN_DIST, 0, z + dz / len * FRIGHT_RUN_DIST)
    inst._frightuntil = GetTime() + FRIGHT_TIME
    if inst.components.sleeper:IsAsleep() then
        inst.components.sleeper:WakeUp()
    end
    inst:DoTaskInTime(FRIGHT_TIME + 0.1, function()
        if not inst.components.sleeper:IsAsleep() and not inst.sg:HasStateTag("busy") then
            inst:ForceFacePoint(pos:Get())
            inst.sg:GoToState("hiss")
        end
    end)
end

local function RainComplain(inst)
    if IsWet(inst) and math.random() < RAIN_COMPLAIN_CHANCE
        and not inst.components.sleeper:IsAsleep() and not inst.sg:HasStateTag("busy") then
        inst.sg:GoToState("hungry")
    end
end

local function OnOpenContainer(inst, player, data)
    local container = data ~= nil and data.container or nil
    if container == nil or not (container:HasTag("fridge") or container:HasTag("stewer"))
        or not inst:IsNear(player, BEG_RANGE) or GetTime() < (inst._nextbegtime or 0)
        or math.random() > BEG_CHANCE + (BEG_CHANCE_HUNGRY - BEG_CHANCE) * GetHungerLevel(inst) then
        return
    end
    inst._nextbegtime = GetTime() + BEG_COOLDOWN + (BEG_COOLDOWN_HUNGRY - BEG_COOLDOWN) * GetHungerLevel(inst)
    inst._begtarget = player
    inst._beguntil = GetTime() + BEG_TIME
    if inst.components.sleeper:IsAsleep() then
        inst.components.sleeper:WakeUp()
    end
end

local function WatchPlayer(inst, player)
    inst:ListenForEvent("opencontainer", function(player, data) OnOpenContainer(inst, player, data) end, player)
end

local function UpdateEyeGlow(inst)
    local glow = TheWorld.state.isnight and not inst:HasTag(SLEEPING_TAG)
    if glow == inst._eyeglow then
        return
    end
    inst._eyeglow = glow
    inst.AnimState:SetSymbolLightOverride("eye", glow and 1 or 0)
    if glow then
        inst.AnimState:SetSymbolBloom("eye")
    else
        inst.AnimState:ClearSymbolBloom("eye")
    end
end

-- inspect line picked from DESCRIBE.IRISKA[status] (GENERIC when nil), see modmain.lua
local function GetStatus(inst)
    local perish = inst.components.perishable ~= nil and inst.components.perishable:GetPercent() or 1
    return (inst._zooming and "ZOOMIES")
        or (inst.components.sleeper:IsAsleep() and "SLEEPING")
        or (inst._begtarget ~= nil and GetTime() < (inst._beguntil or 0) and "BEGGING")
        or (IsWet(inst) and "WET")
        or (IsHot() and "HOT")
        or (perish < STARVING_PERISH_PERCENT and "STARVING")
        or (perish < HUNGRY_PERISH_PERCENT and "HUNGRY")
        or nil
end

local function RememberHome(inst)
    if inst.components.knownlocations:GetLocation("home") == nil then
        inst.components.knownlocations:RememberLocation("home", inst:GetPosition())
    end
end

local function fn()
    local inst = CreateEntity()

    inst.entity:AddTransform()
    inst.entity:AddAnimState()
    inst.entity:AddSoundEmitter()
    inst.entity:AddDynamicShadow()
    inst.entity:AddNetwork()

    inst.DynamicShadow:SetSize(1, .33)
    inst.Transform:SetSixFaced()

    inst.AnimState:SetBank("iriska")
    inst.AnimState:SetBuild("iriska_build")
    inst.AnimState:PlayAnimation("idle_loop")

    MakeCharacterPhysics(inst, 1, .5)
    inst.Physics:SetDontRemoveOnSleep(true)

    inst:AddTag("critter")
    inst:AddTag("companion")
    inst:AddTag("notraptrigger")
    inst:AddTag("noauradamage")
    inst:AddTag("small_livestock")
    inst:AddTag("NOBLOCK")
    inst:AddTag("iriska")
    -- any player may feed her, not only her leader
    inst:AddTag("fedbyall")
    inst:AddTag("scarytoprey") -- rabbits, birds and butterflies run from her, as from players

    inst:AddComponent("spawnfader")

    inst:DoPeriodicTask(EYE_GLOW_PERIOD, UpdateEyeGlow, 0)

    inst.entity:SetPristine()

    if not TheWorld.ismastersim then
        return inst
    end

    inst.favoritefood = "fishsticks"

    inst.GetPeepChance = GetPeepChance
    inst.IsAffectionate = IsAffectionate
    inst.IsSuperCute = IsSuperCute
    inst.IsPlayful = IsPlayful
    inst.IsHungry = IsHungry

    inst.playmatetags = {"critter", "kitcoon"}

    inst:AddComponent("inspectable")
    inst.components.inspectable.getstatus = GetStatus

    inst:AddComponent("follower")
    inst.components.follower:KeepLeaderOnAttacked()
    inst.components.follower.keepdeadleader = true
    inst.components.follower.keepleaderduringminigame = true

    inst:AddComponent("knownlocations")

    inst:AddComponent("sleeper")
    inst.components.sleeper:SetResistance(3)
    inst.components.sleeper.testperiod = GetRandomWithVariance(6, 2)
    inst.components.sleeper:SetSleepTest(ShouldSleep)
    inst.components.sleeper:SetWakeTest(ShouldWakeUp)
    inst:ListenForEvent("gotosleep", function(inst) inst:AddTag(SLEEPING_TAG) end)
    inst:ListenForEvent("onwakeup", function(inst) inst:RemoveTag(SLEEPING_TAG) end)

    inst:AddComponent("eater")
    inst.components.eater:SetDiet({ FOODGROUP.OMNI }, { FOODGROUP.OMNI })
    inst.components.eater:SetOnEatFn(oneat)

    inst:AddComponent("perishable")
    inst.components.perishable:SetPerishTime(TUNING.CRITTER_HUNGERTIME)
    inst.components.perishable:StartPerishing()

    inst:AddComponent("locomotor")
    inst.components.locomotor:EnableGroundSpeedMultiplier(true)
    inst.components.locomotor:SetTriggersCreep(false)
    inst.components.locomotor.softstop = true
    inst.components.locomotor.walkspeed = TUNING.CRITTER_WALK_SPEED
    inst.components.locomotor:SetAllowPlatformHopping(true)

    inst:AddComponent("embarker")
    inst.components.embarker.embark_speed = inst.components.locomotor.walkspeed
    inst:AddComponent("drownable")

    inst:AddComponent("crittertraits")
    inst:AddComponent("timer")

    inst:AddComponent("sanityaura")
    inst.components.sanityaura.aura = TUNING.SANITYAURA_SMALL_TINY

    inst:SetBrain(brain)
    inst:SetStateGraph("SGiriska")

    inst:DoTaskInTime(0, RememberHome)
    inst:DoPeriodicTask(NAP_CHECK_PERIOD, TryNap, math.random() * NAP_CHECK_PERIOD)
    inst:DoPeriodicTask(SETTLE_CHECK_PERIOD, TrackLeaderSettled)
    inst:WatchWorldState("phase", OnPhase)
    inst:DoPeriodicTask(RAIN_COMPLAIN_PERIOD, RainComplain, math.random() * RAIN_COMPLAIN_PERIOD)
    for _, player in ipairs(AllPlayers) do
        WatchPlayer(inst, player)
    end
    inst:ListenForEvent("ms_playerjoined", function(world, player) WatchPlayer(inst, player) end, TheWorld)
    inst.IsSheltered = IsSheltered
    inst.NeedsCover = NeedsCover
    inst.GetActivity = GetActivity
    inst:DoPeriodicTask(ACTIVITY_PERIOD, UpdateActivity)
    inst:ListenForEvent("ms_sendlightningstrike", function(world, pos) OnLightning(inst, pos) end, TheWorld)
    inst:DoTaskInTime(0, function()
        if not TheWorld.state.isday then
            ScheduleZoomies(inst, ZOOMIES_DUSK_DELAY_MIN, ZOOMIES_DUSK_DELAY_MAX)
        end
    end)

    return inst
end

return Prefab("iriska", fn, assets, prefabs)
