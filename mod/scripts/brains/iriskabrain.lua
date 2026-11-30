require "behaviours/follow"
require "behaviours/wander"
require "behaviours/faceentity"
require "behaviours/panic"
require "behaviours/leash"

local WANDER_HOME_DIST = 8

local OWNER_IDLE_GRACE = 5         -- seconds the leader must stand still before she roams
local ROAM_TARGET_DIST = 4
local ROAM_WANDER_DIST = 7         -- also the roam follow distance: Wander walks straight onto the owner when further
local AFFECTION_CHECK_PERIOD = 4

local POUNCE_FIND_DIST = 8
local POUNCE_REACH = 2.5
local POUNCE_COOLDOWN = 45
local POUNCE_RETRY = 5
local POUNCE_OWNER_DIST = 10
local PREY_ONEOF_TAGS = {"butterfly", "bird", "rabbit"}
local POUNCE_CHASE_TIME = 6  -- rabbits run from her (she is scarytoprey); give up after this
local PREY_CANT_TAGS = {"INLIMBO"}

local ITEM_FIND_DIST = 6
local ITEM_REACH = 1.5
local ITEM_PLAY_COOLDOWN_MIN, ITEM_PLAY_COOLDOWN_MAX = 40, 120
local ITEM_MUST_TAGS = {"_inventoryitem"}
local ITEM_CANT_TAGS = {"INLIMBO", "NOCLICK", "FX", "fire", "smolder", "heavy", "trap"}

local BEG_REACH = 2.5
local BEG_PERIOD = 3
local BEG_HOP_CHANCE = 0.35

local SHELTER_FIND_DIST = 10
local SHELTER_REACH = 1.2
local SHELTER_MUST_TAGS = {"shelter"}
local SHELTER_CANT_TAGS = {"FX", "NOCLICK", "DECOR", "INLIMBO", "stump", "burnt", "fire"}

local THREAT_DIST = 6
local THREAT_COOLDOWN = 15
local THREAT_ONEOF_TAGS = {"hound", "spider", "catcoon"}
local THREAT_CANT_TAGS = {"INLIMBO", "playerghost", "sleeping"}

local TARGET_FOLLOW_DIST = 4
local MAX_FOLLOW_DIST = 4.5

local COMBAT_TOO_CLOSE_DIST = 5                 -- distance for find enitities check
local COMBAT_TOO_CLOSE_DIST_SQ = COMBAT_TOO_CLOSE_DIST * COMBAT_TOO_CLOSE_DIST
local COMBAT_SAFE_TO_WATCH_FROM_DIST = 8        -- will run to this distance and watch if was too close
local COMBAT_SAFE_TO_WATCH_FROM_MAX_DIST = 12   -- combat is quite far away now, better catch up
local COMBAT_SAFE_TO_WATCH_FROM_MAX_DIST_SQ = COMBAT_SAFE_TO_WATCH_FROM_MAX_DIST * COMBAT_SAFE_TO_WATCH_FROM_MAX_DIST
local COMBAT_TIMEOUT = 6

local MAX_PLAYFUL_FIND_DIST = 4
local MAX_PLAYFUL_KEEP_DIST_FROM_OWNER = 6
local MAX_DOMINANTTRAIT_PLAYFUL_FIND_DIST = 6
local MAX_DOMINANTTRAIT_PLAYFUL_KEEP_DIST_FROM_OWNER = 9
local PLAYFUL_OFFSET = 2

local function GetOwner(inst)
    return inst.components.follower and inst.components.follower:GetLeader()
end

local function KeepFaceTargetFn(inst, target)
    return GetOwner(inst) == target
end

local function OwnerIsIdle(self)
    local owner = GetOwner(self.inst)
    if owner == nil then
        return true
    end
    if owner.components.locomotor ~= nil and owner.components.locomotor:WantsToMoveForward() then
        self.ownermovetime = GetTime()
    end
    return GetTime() - (self.ownermovetime or 0) > OWNER_IDLE_GRACE
end

local function GetOwnerPos(inst)
    local owner = GetOwner(inst)
    return owner ~= nil and owner:GetPosition() or nil
end

local function FindPrey(self)
    if self.inst.sg:HasStateTag("busy") or GetTime() < (self.nextpouncetime or 0) or self.inst:NeedsCover()
        or TheWorld.state.israining then
        return false
    end
    if self.prey ~= nil and GetTime() - (self.preystarttime or 0) > POUNCE_CHASE_TIME then
        self.prey = nil
        self.nextpouncetime = GetTime() + POUNCE_RETRY
        return false
    end
    local owner = GetOwner(self.inst)
    local function nearowner(prey)
        return owner == nil or prey:IsNear(owner, POUNCE_OWNER_DIST)
    end
    if self.prey == nil or not self.prey:IsValid() or self.prey:IsInLimbo() or not nearowner(self.prey) then
        self.prey = FindEntity(self.inst, POUNCE_FIND_DIST, nearowner, nil, PREY_CANT_TAGS, PREY_ONEOF_TAGS)
        self.preystarttime = GetTime()
    end
    return self.prey ~= nil
end

local function GetPreyPos(self)
    return self.prey ~= nil and self.prey:IsValid() and self.prey:GetPosition() or nil
end

local function Pounce(self)
    local prey = self.prey
    self.prey = nil
    if prey ~= nil and prey:IsValid() and not prey:IsInLimbo() and not self.inst.sg:HasStateTag("busy") then
        self.nextpouncetime = GetTime() + POUNCE_COOLDOWN / self.inst:GetActivity()
        self.inst.sg:GoToState("playful", prey)
    else
        self.nextpouncetime = GetTime() + POUNCE_RETRY
    end
end

local function FindItem(self)
    if self.inst.sg:HasStateTag("busy") then
        return false
    end
    if self.nextitemplaytime == nil then
        self.nextitemplaytime = GetTime() + GetRandomMinMax(ITEM_PLAY_COOLDOWN_MIN, ITEM_PLAY_COOLDOWN_MAX) / self.inst:GetActivity()
    end
    if GetTime() < self.nextitemplaytime then
        return false
    end
    if self.item == nil or not self.item:IsValid() or self.item:IsInLimbo() then
        local owner = GetOwner(self.inst)
        self.item = FindEntity(self.inst, ITEM_FIND_DIST, function(item)
            return owner == nil or item:IsNear(owner, ROAM_WANDER_DIST)
        end, ITEM_MUST_TAGS, ITEM_CANT_TAGS)
        if self.item == nil then
            self.nextitemplaytime = GetTime() + ITEM_PLAY_COOLDOWN_MIN / 4
            return false
        end
    end
    return true
end

local function GetItemPos(self)
    return self.item ~= nil and self.item:IsValid() and not self.item:IsInLimbo() and self.item:GetPosition() or nil
end

local function PlayWithItem(self)
    local item = self.item
    self.item = nil
    self.nextitemplaytime = GetTime() + GetRandomMinMax(ITEM_PLAY_COOLDOWN_MIN, ITEM_PLAY_COOLDOWN_MAX) / self.inst:GetActivity()
    if item ~= nil and item:IsValid() and not item:IsInLimbo() and not self.inst.sg:HasStateTag("busy") then
        self.inst.sg:GoToState("playwithitem", item)
    end
end

local function GetBegTarget(inst)
    local target = inst._begtarget
    if target ~= nil and target:IsValid() and not target:HasTag("playerghost") and GetTime() < (inst._beguntil or 0) then
        return target
    end
    inst._begtarget = nil
    return nil
end

-- Leash leaves the locomotor heading for the player's exact spot, so stop her here
local function Beg(self)
    local target = GetBegTarget(self.inst)
    if target == nil or self.inst.sg:HasStateTag("busy") then
        return
    end
    self.inst.components.locomotor:Stop()
    self.inst:ForceFacePoint(target:GetPosition())
    if GetTime() >= (self.nextbegtime or 0) then
        self.nextbegtime = GetTime() + BEG_PERIOD
        self.inst.sg:GoToState(math.random() < BEG_HOP_CHANCE and "emote_cute" or "hungry")
    end
end

local function FindShelter(self)
    if not self.inst:NeedsCover() then
        self.shelter = nil
        return false
    end
    if self.shelter == nil or not self.shelter:IsValid() or self.shelter:HasTag("burnt") then
        local owner = GetOwner(self.inst)
        self.shelter = FindEntity(self.inst, SHELTER_FIND_DIST, function(v)
            return owner == nil or v:IsNear(owner, ROAM_WANDER_DIST)
        end, SHELTER_MUST_TAGS, SHELTER_CANT_TAGS)
    end
    return self.shelter ~= nil
end

local function GetShelterPos(self)
    return self.shelter ~= nil and self.shelter:IsValid() and self.shelter:GetPosition() or nil
end

local function FindThreat(self)
    if self.inst.sg:HasStateTag("busy") or GetTime() < (self.nextthreattime or 0) then
        return false
    end
    -- only creatures in a fight: Webber's spiders, neutral spiders and calm catcoons have no combat target
    self.threat = FindEntity(self.inst, THREAT_DIST, function(v)
        local leader = v.components.follower ~= nil and v.components.follower:GetLeader() or nil
        return v.components.combat ~= nil and v.components.combat.target ~= nil
            and (leader == nil or not leader:HasTag("player"))
            and (v.components.health == nil or not v.components.health:IsDead())
    end, nil, THREAT_CANT_TAGS, THREAT_ONEOF_TAGS)
    return self.threat ~= nil
end

local function Hiss(self)
    self.nextthreattime = GetTime() + THREAT_COOLDOWN
    local threat = self.threat
    self.threat = nil
    if threat ~= nil and threat:IsValid() and not self.inst.sg:HasStateTag("busy") then
        self.inst:ForceFacePoint(threat:GetPosition())
        self.inst.sg:GoToState("hiss")
    end
end

local function OwnerIsClose(inst)
    local owner = GetOwner(inst)
    return owner ~= nil and owner:IsNear(inst, MAX_FOLLOW_DIST)
end

-- non-blocking affection check, so she can roam while near her leader
local function WantsAffection(self)
    if GetTime() < (self.nextaffectiontime or 0) then
        return false
    end
    self.nextaffectiontime = GetTime() + AFFECTION_CHECK_PERIOD
    return OwnerIsClose(self.inst) and self.inst:IsAffectionate()
end

local function LoveOwner(inst)
    if inst.sg:HasStateTag("busy") then
        return nil
    end

    local owner = GetOwner(inst)
    return owner ~= nil
        and not owner:HasTag("playerghost")
        and (GetTime() - (inst.sg.mem.prevnuzzletime or 0) > TUNING.CRITTER_NUZZLE_DELAY)
        and TryLuckRoll(owner, TUNING.CRITTER_NUZZLE_CHANCE, LuckFormulas.CritterNuzzle)
        and BufferedAction(inst, owner, ACTIONS.NUZZLE)
        or nil
end

-------------------------------------------------------------------------------
--  Play With Other Critters
local PLAYMATE_NO_TAGS = {"busy"}
local function PlayWithPlaymate(self)
    self.inst:PushEvent("start_playwithplaymate", {target=self.playfultarget})
end

local function TargetCanPlay(self, target, owner, max_dist_from_owner, is_flier)
	return (target.IsPlayful == nil or target:IsPlayful()) 
			and target:IsNear(owner, max_dist_from_owner) 
			and (is_flier or target:IsOnPassablePoint())
			and (target.components.sleeper == nil or not target.components.sleeper:IsAsleep())
end

local function FindPlaymate(self)
    local owner = GetOwner(self.inst)

    local is_playful = self.inst.components.crittertraits:IsDominantTrait("playful")
    local max_dist_from_owner = is_playful and MAX_DOMINANTTRAIT_PLAYFUL_KEEP_DIST_FROM_OWNER or MAX_PLAYFUL_KEEP_DIST_FROM_OWNER
    local is_flier = self.inst:HasTag("flying")

    local can_play = self.inst:IsPlayful() and self.inst:IsNear(owner, max_dist_from_owner)

    -- Try to keep the current playmate
    if self.playfultarget ~= nil and self.playfultarget:IsValid() and can_play and TargetCanPlay(self, self.playfultarget, owner, max_dist_from_owner, is_flier) then
        return true
    end

    local find_dist = is_playful and MAX_DOMINANTTRAIT_PLAYFUL_FIND_DIST or MAX_PLAYFUL_FIND_DIST

    -- Find a new playmate
    self.playfultarget = can_play and
        not owner.components.locomotor:WantsToMoveForward() and
        FindEntity(self.inst, find_dist,
            function(v)
                return TargetCanPlay(self, v, owner, max_dist_from_owner, is_flier)
            end, nil, PLAYMATE_NO_TAGS, self.inst.playmatetags)
        or nil

    return self.playfultarget ~= nil
end

-------------------------------------------------------------------------------
--  Combat Avoidance

local function _avoidtargetfn(self, target)
    if target == nil or not target:IsValid() then
        return false
    end

    local owner = GetOwner(self.inst)
    local owner_combat = owner ~= nil and owner.components.combat or nil
    local target_combat = target.components.combat
    if owner_combat == nil or target_combat == nil then
        return false
    elseif target_combat:TargetIs(owner)
        or (target.components.grouptargeter ~= nil and target.components.grouptargeter:IsTargeting(owner)) then
        return true
    end

    local distsq = owner:GetDistanceSqToInst(target)
    if distsq >= COMBAT_SAFE_TO_WATCH_FROM_MAX_DIST_SQ then
        -- Too far
        return false
    elseif distsq < COMBAT_TOO_CLOSE_DIST_SQ and target_combat:HasTarget() then
        -- Too close to any combat
        return true
    end

    -- Is owner in combat with target?
    -- Are owner and target both in any combat?
    local t = GetTime()
    return  (   (owner_combat:IsRecentTarget(target) or target_combat:HasTarget()) and
                math.max(owner_combat.laststartattacktime or 0, owner_combat.lastdoattacktime or 0) + COMBAT_TIMEOUT > t
            ) or
            (   owner_combat.lastattacker == target and
                owner_combat:GetLastAttackedTime() + COMBAT_TIMEOUT > t
            )
end

local function CombatAvoidanceFindEntityCheck(self)
    return function(ent)
            if _avoidtargetfn(self, ent) then
                self.inst:PushEvent("critter_avoidcombat", {avoid=true})
                self.runawayfrom = ent
                return true
            end
            return false
        end
end

local function ValidateCombatAvoidance(self)
    if self.runawayfrom == nil then
        return false
    end

    if not self.runawayfrom:IsValid() then
        self.inst:PushEvent("critter_avoidcombat", {avoid=false})
        self.runawayfrom = nil
        return false
    end

    if not self.inst:IsNear(self.runawayfrom, COMBAT_SAFE_TO_WATCH_FROM_MAX_DIST) then
        return false
    end

    if not _avoidtargetfn(self, self.runawayfrom) then
        self.inst:PushEvent("critter_avoidcombat", {avoid=false})
        self.runawayfrom = nil
        return false
    end

    return true
end

--- Minigames
local function WatchingMinigame(inst)
    local owner = GetOwner(inst)
	return (owner ~= nil and owner.components.minigame_participator ~= nil) and owner.components.minigame_participator:GetMinigame() or nil
end
local function WatchingMinigame_MinDist(inst)
	local minigame = WatchingMinigame(inst)
	return minigame ~= nil and minigame.components.minigame.watchdist_min or 0
end
local function WatchingMinigame_TargetDist(inst)
	local minigame = WatchingMinigame(inst)
	return minigame ~= nil and minigame.components.minigame.watchdist_target or 0
end
local function WatchingMinigame_MaxDist(inst)
	local minigame = WatchingMinigame(inst)
	return minigame ~= nil and minigame.components.minigame.watchdist_max or 0
end

-------------------------------------------------------------------------------
--  Brain

local IriskaBrain = Class(Brain, function(self, inst)
    Brain._ctor(self, inst)
end)

function IriskaBrain:OnStart()
	local watch_game = WhileNode( function() return WatchingMinigame(self.inst) end, "Watching Game",
        PriorityNode{
				Follow(self.inst, WatchingMinigame, WatchingMinigame_MinDist, WatchingMinigame_TargetDist, WatchingMinigame_MaxDist),
				RunAway(self.inst, "minigame_participator", 5, 7),
				FaceEntity(self.inst, WatchingMinigame, WatchingMinigame ),
        }, 0.1)

    local root = PriorityNode({
        WhileNode(function() return self.inst.sg:HasStateTag("jumping") end, "<busy state guard>",
            WaitNode(0.25)),
        WhileNode(function() return GetTime() < (self.inst._frightuntil or 0) end, "Lightning Fright",
            Leash(self.inst, function() return self.inst._frightpos end, 0.5, 0.5, true)),
        WhileNode(function() return FindThreat(self) end, "Hiss",
            ActionNode(function() Hiss(self) end)),
        WhileNode(function() return GetBegTarget(self.inst) ~= nil end, "Beg",
            PriorityNode{
                Leash(self.inst, function() local t = GetBegTarget(self.inst) return t and t:GetPosition() end, BEG_REACH, BEG_REACH, true),
                ActionNode(function() Beg(self) end),
            }),
        WhileNode( function() return GetOwner(self.inst) end, "Has Owner",
            PriorityNode{
				watch_game,
                -- Combat Avoidance
                PriorityNode{
                    RunAway(self.inst, {tags={"_combat", "_health"}, notags={"wall", "INLIMBO"}, fn=CombatAvoidanceFindEntityCheck(self)}, COMBAT_TOO_CLOSE_DIST, COMBAT_SAFE_TO_WATCH_FROM_DIST),
                    WhileNode( function() return ValidateCombatAvoidance(self) end, "Is Near Combat",
                        FaceEntity(self.inst, GetOwner, KeepFaceTargetFn)),
                },
                WhileNode(function() return FindPlaymate(self) end, "Playful",
                    SequenceNode{
                        WaitNode(6),
                        PriorityNode{
                            Leash(self.inst, function() return self.playfultarget:GetPosition() end, PLAYFUL_OFFSET, PLAYFUL_OFFSET),
                            ActionNode(function() PlayWithPlaymate(self) end),
                            StandStill(self.inst),
                        },
                    }),
                WhileNode(function() return FindPrey(self) end, "Pounce",
                    PriorityNode{
                        Leash(self.inst, function() return GetPreyPos(self) end, POUNCE_REACH, POUNCE_REACH, true),
                        ActionNode(function() Pounce(self) end),
                    }),
                WhileNode(function() return not OwnerIsIdle(self) end, "Owner Moving",
                    Follow(self.inst, function() return GetOwner(self.inst) end, 0, TARGET_FOLLOW_DIST, MAX_FOLLOW_DIST)),
                Follow(self.inst, function() return GetOwner(self.inst) end, 0, ROAM_TARGET_DIST, ROAM_WANDER_DIST),
                WhileNode(function() return WantsAffection(self) end, "Affection",
                    DoAction(self.inst, LoveOwner)),
                WhileNode(function() return OwnerIsIdle(self) and FindShelter(self) end, "Shelter",
                    PriorityNode{
                        Leash(self.inst, function() return GetShelterPos(self) end, SHELTER_REACH, SHELTER_REACH),
                        StandStill(self.inst),
                    }),
                WhileNode(function() return TheWorld.state.israining end, "Sit Out The Rain",
                    StandStill(self.inst)),
                WhileNode(function() return OwnerIsIdle(self) and FindItem(self) end, "Play With Item",
                    PriorityNode{
                        Leash(self.inst, function() return GetItemPos(self) end, ITEM_REACH, ITEM_REACH),
                        ActionNode(function() PlayWithItem(self) end),
                    }),
                WhileNode(function() return OwnerIsIdle(self) end, "Roam Near Owner",
                    Wander(self.inst, GetOwnerPos, ROAM_WANDER_DIST)),
                FailIfRunningDecorator(FaceEntity(self.inst, GetOwner, KeepFaceTargetFn)),
                StandStill(self.inst),
            }),

        -- nobody has fed her yet (or her player left): hunt butterflies and stay around home
        WhileNode(function() return FindShelter(self) end, "Shelter",
            PriorityNode{
                Leash(self.inst, function() return GetShelterPos(self) end, SHELTER_REACH, SHELTER_REACH),
                StandStill(self.inst),
            }),
        WhileNode(function() return TheWorld.state.israining end, "Sit Out The Rain",
            StandStill(self.inst)),
        WhileNode(function() return FindPrey(self) end, "Pounce",
            PriorityNode{
                Leash(self.inst, function() return GetPreyPos(self) end, POUNCE_REACH, POUNCE_REACH, true),
                ActionNode(function() Pounce(self) end),
            }),
        WhileNode(function() return FindItem(self) end, "Play With Item",
            PriorityNode{
                Leash(self.inst, function() return GetItemPos(self) end, ITEM_REACH, ITEM_REACH),
                ActionNode(function() PlayWithItem(self) end),
            }),
        Wander(self.inst, function() return self.inst.components.knownlocations:GetLocation("home") end, WANDER_HOME_DIST),
    }, .25)
    self.bt = BT(self.inst, root)
end

return IriskaBrain
