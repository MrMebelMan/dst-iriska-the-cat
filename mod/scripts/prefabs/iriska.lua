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

local prefabs =
{
    "poop",
}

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

local function TryZoomies(inst)
    inst._zoomiestask = nil
    if TheWorld.state.isday then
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
    if TheWorld.state.isnight or inst.components.sleeper:IsAsleep() or inst.sg:HasStateTag("busy")
        or GetTime() - (inst._lastnap or -NAP_COOLDOWN) < NAP_COOLDOWN or math.random() > NAP_CHANCE then
        return
    end
    local leader = GetLeader(inst)
    if leader ~= nil and not (inst.components.follower:IsNearLeader(NAP_NEAR_LEADER) and LeaderIsIdle(leader) and IsLeaderSettled(inst)) then
        return
    end
    inst._lastnap = GetTime()
    inst._napuntil = GetTime() + GetRandomMinMax(NAP_MIN, NAP_MAX)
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

    inst:AddComponent("spawnfader")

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

    inst:SetBrain(brain)
    inst:SetStateGraph("SGiriska")

    inst:DoTaskInTime(0, RememberHome)
    inst:DoPeriodicTask(NAP_CHECK_PERIOD, TryNap, math.random() * NAP_CHECK_PERIOD)
    inst:DoPeriodicTask(SETTLE_CHECK_PERIOD, TrackLeaderSettled)
    inst:WatchWorldState("phase", OnPhase)
    inst:DoTaskInTime(0, function()
        if not TheWorld.state.isday then
            ScheduleZoomies(inst, ZOOMIES_DUSK_DELAY_MIN, ZOOMIES_DUSK_DELAY_MAX)
        end
    end)

    return inst
end

return Prefab("iriska", fn, assets, prefabs)
