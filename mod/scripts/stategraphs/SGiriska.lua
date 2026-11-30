require("stategraphs/commonstates")
require("stategraphs/SGcritter_common")

local SOUND_MEOW = "iriska/iriska/meow"
local SOUND_MEOW_ANNOYED = "iriska/iriska/meow_annoyed"
local SOUND_MURR = "iriska/iriska/murr"
local SOUND_HISS = "iriska/iriska/hiss"

local IDLE_MEOW_CHANCE = 0.05
local IDLE_MEOW_DELAY = 30

local EMOTE_CHANCE = 0.25
local EMOTE_CHANCE_PLAYFUL = 0.35
local EMOTE_DELAY = 15
local EMOTE_DELAY_PLAYFUL = 10
local PAW_EMOTE_CHANCE = 0.3
local NUDGE_DELAY = 12 * FRAMES
local NUDGE_REACH = 2.5
local NUDGE_SPEED_MIN, NUDGE_SPEED_MAX = 1.5, 3
local NUDGE_LIFT = 3
local HISS_DELAY = 35 * FRAMES  -- emote_combat_pre is 16 frames, the loop hisses at its frame 19

local ZOOM_SEGMENTS_MIN, ZOOM_SEGMENTS_MAX = 5, 8
local ZOOM_ZIG_CHANCE = 0.7
local ZOOM_SPRINT_SPEED = 10
local ZOOM_SPRINT_TIME_MIN, ZOOM_SPRINT_TIME_MAX = 0.6, 1.3
local ZOOM_RUN_ANIM_RATE = 1.8
local ZOOM_ZIG_SPEED = 3        -- sideways slide while interact_active hops back and forth along her facing
local ZOOM_ZIG_ANIM_RATE = 1.25
local ZOOM_LOOK_AHEAD = 1.2
-- interact_active sits at frames 0-4 and 68+; frames 24 and 64 are the same turning pose, so hops chain there
local ZIG_START_FRAME = 8
local ZIG_CHAIN_FRAME = 24
local ZIG_END_FRAME = 64
local ZIG_POUNCE_FRAMES = { 9, 20, 28, 36, 48, 60 }
local ZOOM_MEOW_CHANCE = 0.85        -- per change of direction (new segment); she always meows when the run starts
local ZOOM_MEOW_GAP = 1.5
local ZOOM_LICK_CHANCE = 0.4
local ZOOM_BLOCK_TAGS = {"wall", "structure", "blocker"}
local ZOOM_BLOCK_CANT_TAGS = {"INLIMBO"}

local actionhandlers =
{
}

local events =
{
	SGCritterEvents.OnEat(),
    SGCritterEvents.OnAvoidCombat(),
	SGCritterEvents.OnTraitChanged(),

    CommonHandlers.OnSleepEx(),
    CommonHandlers.OnWakeEx(),
    CommonHandlers.OnLocomote(false,true),
    CommonHandlers.OnHop(),
	CommonHandlers.OnSink(),
    CommonHandlers.OnFallInVoid(),
}

local states =
{
}

local emotes =
{
	{ anim="emote_stretch",
      timeline=
 		{
			TimeEvent(22*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/yawn") end),
		},
	},
	{ anim="emote_lick",
      timeline=
 		{
			TimeEvent(14*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/emote_lick") end),
			TimeEvent(36*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/emote_lick") end),
			TimeEvent(58*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/emote_lick") end),
		},
	},
	{ anim="emote_cute",
      timeline=
 		{
			TimeEvent(7*FRAMES, function(inst) inst.SoundEmitter:PlaySound(SOUND_MEOW) end),
		},
	},
}

-- emote_paw is only drawn for the diagonal facings
local function FacesDiagonal(inst)
	inst.AnimState:MakeFacingDirty()
	local facing = inst.AnimState:GetCurrentFacing()
	return facing >= FACING_UPRIGHT and facing <= FACING_DOWNLEFT
end

-- three-part emote (<name>_pre/_loop/_pst); ends on animqueueover
local function PlayEmoteSequence(inst, name)
	inst.AnimState:PlayAnimation(name.."_pre")
	inst.AnimState:PushAnimation(name.."_loop", false)
	inst.AnimState:PushAnimation(name.."_pst", false)
end

local LICK_STATE = "idle"
for i, v in ipairs(emotes) do
	if v.anim == "emote_lick" then
		LICK_STATE = "emote_"..i
	end
end

-- world direction of a Transform rotation (EntityScript:GetAngleToPoint: atan2(-dz, dx))
local function Forward(rot)
	local r = rot * DEGREES
	return math.cos(r), -math.sin(r)
end

local function CanZoomTo(inst, dx, dz, dist)
	local x, y, z = inst.Transform:GetWorldPosition()
	local px, pz = x + dx * dist, z + dz * dist
	return TheWorld.Map:IsPassableAtPoint(px, 0, pz, false, true)
		and #TheSim:FindEntities(px, 0, pz, 0.8, nil, ZOOM_BLOCK_CANT_TAGS, ZOOM_BLOCK_TAGS) == 0
end

local function FacesSide(inst)
	inst.AnimState:MakeFacingDirty()
	local facing = inst.AnimState:GetCurrentFacing()
	return facing == FACING_LEFT or facing == FACING_RIGHT
end

local function ZoomMeow(inst)
	local t = GetTime()
	if t - (inst.sg.mem.prevzoommeowtime or 0) > ZOOM_MEOW_GAP then
		inst.sg.mem.prevzoommeowtime = t
		inst.SoundEmitter:PlaySound(SOUND_MEOW)
	end
end

local function NextZoomSegment(inst)
	if math.random() < ZOOM_MEOW_CHANCE then
		ZoomMeow(inst)
	end
	local left = inst.sg.mem.zoomleft or 0
	inst.sg.mem.zoomleft = left - 1
	if left <= 0 then
		inst.sg:GoToState("zoomies_pst")
		return
	end

	local rot = inst.Transform:GetRotation()
	if math.random() < ZOOM_ZIG_CHANCE then
		local chain = inst.sg.mem.lastzoom == "zig"
		local dist = ZOOM_ZIG_SPEED * (ZIG_END_FRAME - (chain and ZIG_CHAIN_FRAME or ZIG_START_FRAME)) * FRAMES / ZOOM_ZIG_ANIM_RATE
		for k = 0, 3 do
			inst.Transform:SetRotation(rot + 90 * k)
			if FacesSide(inst) then
				local r = (rot + 90 * k) * DEGREES
				local sx, sz = math.sin(r), math.cos(r)
				local sign = math.random() < 0.5 and 1 or -1
				for _ = 1, 2 do
					if CanZoomTo(inst, sign * sx, sign * sz, dist) then
						inst.sg:GoToState("zoomies_zig", { sx = sign * sx, sz = sign * sz, chain = chain })
						return
					end
					sign = -sign
				end
			end
		end
		inst.Transform:SetRotation(rot)
	end

	local time = GetRandomMinMax(ZOOM_SPRINT_TIME_MIN, ZOOM_SPRINT_TIME_MAX)
	for _ = 1, 8 do
		local newrot = rot + GetRandomMinMax(90, 270)
		local dx, dz = Forward(newrot)
		if CanZoomTo(inst, dx, dz, ZOOM_SPRINT_SPEED * time) then
			inst.sg:GoToState("zoomies_sprint", { rot = newrot, time = time })
			return
		end
	end
	inst.sg:GoToState("zoomies_pst")
end

-- after leaving the zoomies states, by finishing or by interruption
local function CheckZoomiesOver(inst)
	inst:DoTaskInTime(0, function()
		if inst._zooming and not inst.sg:HasStateTag("zoomies") then
			inst._zooming = nil
			inst:RestartBrain("zoomies")
		end
	end)
end

local function PlayIdle(inst)
	inst.AnimState:PlayAnimation("idle_loop")
	local t = GetTime()
	if math.random() < IDLE_MEOW_CHANCE and t - (inst.sg.mem.prevmeowtime or 0) > IDLE_MEOW_DELAY then
		inst.sg.mem.prevmeowtime = t
		inst.SoundEmitter:PlaySound(SOUND_MEOW)
	end
end

-- SGCritterStates.AddIdle (SGcritter_common) with more frequent emotes
table.insert(states, State{
	name = "idle",
	tags = { "idle", "canrotate" },

	onenter = function(inst, pushanim)
		if inst.components.locomotor ~= nil then
			inst.components.locomotor:StopMoving()
		end

		local curtime = GetTime()
		local playful = inst.components.crittertraits:IsDominantTrait("playful")

		if inst.sg.mem.queuenewdominanttraitemote or inst.sg.mem.queuecraftyemote then
			inst.sg.mem.queuenewdominanttraitemote = nil
			inst.sg.mem.queuecraftyemote = nil
			inst.sg.mem.prevemotetime = curtime
			inst.sg:GoToState("emote_cute")
		elseif inst.sg.mem.avoidingcombat and inst.components.crittertraits:IsDominantTrait("combat") then
			if curtime - (inst.sg.mem.prevemotetime or 0) > TUNING.CRITTER_DOMINANTTRAIT_COMBAT_EMOTE_DELAY then
				inst.sg.mem.prevemotetime = curtime
				inst.sg:GoToState("combat_pre")
			else
				PlayIdle(inst)
			end
		elseif inst.sg.mem.queuedplayfultarget ~= nil then
			inst.sg.mem.prevemotetime = curtime
			inst.sg.mem.prevplayfultime = curtime
			inst.sg:GoToState("playful", inst.sg.mem.queuedplayfultarget)
			inst.sg.mem.queuedplayfultarget = nil
		else
			local r = math.random()
			if r <= inst:GetPeepChance() then
				inst.sg:GoToState("hungry")
			elseif r <= (playful and EMOTE_CHANCE_PLAYFUL or EMOTE_CHANCE) * (inst.GetActivity ~= nil and inst:GetActivity() or 1)
				and curtime - (inst.sg.mem.prevemotetime or 0) > (playful and EMOTE_DELAY_PLAYFUL or EMOTE_DELAY) then
				inst.sg.mem.prevemotetime = curtime
				if inst.sg.mem.avoidingcombat then
					inst.sg:GoToState("combat_pre")
				else
					if math.random() < PAW_EMOTE_CHANCE and FacesDiagonal(inst) then
						inst.sg:GoToState("emote_paw")
					else
						inst.sg:GoToState("emote_"..math.random(#emotes))
					end
					local leader = inst.components.follower and inst.components.follower:GetLeader()
					if leader then
						leader:PushEvent("critter_doemote", { critter = inst })
					end
				end
			else
				PlayIdle(inst)
			end
		end
	end,

	events =
	{
		EventHandler("animover", function(inst)
			if inst.AnimState:AnimDone() then
				inst.sg:GoToState("idle")
			end
		end),
	},
})
SGCritterStates.AddRandomEmotes(states, emotes)
SGCritterStates.AddEmote(states, "cute",
		{
			TimeEvent(7*FRAMES, function(inst) inst.SoundEmitter:PlaySound(SOUND_MEOW) end),
		})
table.insert(states, State{
	name = "emote_paw",
	tags = {"busy"},

	onenter = function(inst)
		PlayEmoteSequence(inst, "emote_paw")
	end,

	events =
	{
		EventHandler("animqueueover", function(inst)
			if inst.AnimState:AnimDone() then
				inst.sg:GoToState("idle")
			end
		end),
	},
})

-- SGCritterStates.AddPetEmote with a random petting anim
table.insert(states, State{
	name = "emote_pet",
	tags = {"busy"},

	onenter = function(inst)
		if inst.components.locomotor ~= nil then
			inst.components.locomotor:StopMoving()
		end
		if math.random() < 0.5 then
			inst.AnimState:PlayAnimation("emote_pet")
		else
			PlayEmoteSequence(inst, "emote_combat2")
		end
	end,

	timeline =
	{
		TimeEvent(9*FRAMES, function(inst) inst.SoundEmitter:PlaySound(SOUND_MURR) end),
	},

	events =
	{
		EventHandler("animqueueover", function(inst)
			if inst.AnimState:AnimDone() then
				inst:PushEvent("critter_onpet")
				inst.sg:GoToState("idle")
			end
		end),
	},
})

-- batting at an item lying on the ground
table.insert(states, State{
	name = "playwithitem",
	tags = {"busy", "canrotate"},

	onenter = function(inst, item)
		if inst.components.locomotor ~= nil then
			inst.components.locomotor:StopMoving()
		end
		if item ~= nil and item:IsValid() then
			inst:ForceFacePoint(item:GetPosition())
			inst.sg.statemem.item = item
		end
		local choices = { "interact_active", "interact_passive", "emote_nuzzle", "emote_combat2" }
		if FacesDiagonal(inst) then
			table.insert(choices, "emote_paw")
		end
		local anim = choices[math.random(#choices)]
		if anim == "emote_combat2" or anim == "emote_paw" then
			PlayEmoteSequence(inst, anim)
		else
			inst.AnimState:PlayAnimation(anim)
		end
	end,

	timeline =
	{
		-- knock the item a little way off, like Launch() but low and short
		TimeEvent(NUDGE_DELAY, function(inst)
			local item = inst.sg.statemem.item
			if item == nil or not item:IsValid() or item:IsInLimbo() or item.Physics == nil
				or not item.Physics:IsActive() or not inst:IsNear(item, NUDGE_REACH) then
				return
			end
			local x, y, z = item.Transform:GetWorldPosition()
			local x1, y1, z1 = inst.Transform:GetWorldPosition()
			local angle = math.atan2(z - z1, x - x1) + (math.random() * 40 - 20) * DEGREES
			local speed = GetRandomMinMax(NUDGE_SPEED_MIN, NUDGE_SPEED_MAX)
			item.Physics:Teleport(x, .1, z)
			item.Physics:SetVel(math.cos(angle) * speed, NUDGE_LIFT, math.sin(angle) * speed)
			if item.components.inventoryitem ~= nil then
				item.components.inventoryitem:SetLanded(false, true)
			end
		end),
	},

	events =
	{
		EventHandler("animqueueover", function(inst)
			if inst.AnimState:AnimDone() then
				inst.sg:GoToState("idle")
			end
		end),
	},
})
SGCritterStates.AddCombatEmote(states,
		{
			loop =
			{
				TimeEvent(19*FRAMES, function(inst) inst.SoundEmitter:PlaySound(SOUND_HISS) end),
			},
		})
SGCritterStates.AddPlayWithOtherCritter(states, events,
	{
		active =
		{
			TimeEvent(9*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/pounce") end),
			TimeEvent(20*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/pounce") end),
			TimeEvent(28*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/pounce") end),
			TimeEvent(36*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/pounce") end),
			TimeEvent(48*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/pounce") end),
			TimeEvent(60*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/pounce") end),
		},
	})
SGCritterStates.AddEat(states,
        {
            TimeEvent(21*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/eat") end),
        })
SGCritterStates.AddHungry(states,
        {
            TimeEvent(23*FRAMES, function(inst) inst.SoundEmitter:PlaySound(SOUND_MEOW_ANNOYED) end),
        })
SGCritterStates.AddNuzzle(states, actionhandlers,
        {
            TimeEvent(12*FRAMES, function(inst) inst.SoundEmitter:PlaySound(SOUND_MURR) end),
        })

table.insert(states, State{
	name = "hiss",
	tags = {"busy"},

	onenter = function(inst)
		if inst.components.locomotor ~= nil then
			inst.components.locomotor:StopMoving()
		end
		PlayEmoteSequence(inst, "emote_combat")
	end,

	timeline =
	{
		TimeEvent(HISS_DELAY, function(inst) inst.SoundEmitter:PlaySound(SOUND_HISS) end),
	},

	events =
	{
		EventHandler("animqueueover", function(inst)
			if inst.AnimState:AnimDone() then
				inst.sg:GoToState("idle")
			end
		end),
	},
})

table.insert(states, State{
	name = "zoomies",
	tags = {"busy", "nosleep", "zoomies"},

	onenter = function(inst)
		inst._zooming = true
		inst:StopBrain("zoomies")
		if inst.components.locomotor ~= nil then
			inst.components.locomotor:Stop()
		end
		inst.sg.mem.zoomleft = math.random(ZOOM_SEGMENTS_MIN, ZOOM_SEGMENTS_MAX)
		inst.sg.mem.lastzoom = nil
		ZoomMeow(inst)
		NextZoomSegment(inst)
	end,

	onexit = CheckZoomiesOver,
})

table.insert(states, State{
	name = "zoomies_sprint",
	tags = {"busy", "nosleep", "zoomies"},

	onenter = function(inst, data)
		inst.sg.mem.lastzoom = "sprint"
		inst.Transform:SetRotation(data.rot)
		inst.AnimState:PlayAnimation("walk_loop", true)
		inst.AnimState:SetDeltaTimeMultiplier(ZOOM_RUN_ANIM_RATE)
		inst.Physics:SetMotorVelOverride(ZOOM_SPRINT_SPEED, 0, 0)
		inst.sg:SetTimeout(data.time)
	end,

	onupdate = function(inst)
		local dx, dz = Forward(inst.Transform:GetRotation())
		if not CanZoomTo(inst, dx, dz, ZOOM_LOOK_AHEAD) then
			NextZoomSegment(inst)
		end
	end,

	ontimeout = NextZoomSegment,

	onexit = function(inst)
		inst.Physics:ClearMotorVelOverride()
		inst.Physics:Stop()
		inst.AnimState:SetDeltaTimeMultiplier(1)
		CheckZoomiesOver(inst)
	end,
})

table.insert(states, State{
	name = "zoomies_zig",
	tags = {"busy", "nosleep", "zoomies"},

	onenter = function(inst, data)
		inst.sg.statemem.sx, inst.sg.statemem.sz = data.sx, data.sz
		inst.AnimState:PlayAnimation("interact_active")
		local startframe = data.chain and ZIG_CHAIN_FRAME or ZIG_START_FRAME
		inst.AnimState:SetFrame(startframe)
		inst.AnimState:SetDeltaTimeMultiplier(ZOOM_ZIG_ANIM_RATE)
		inst.sg.statemem.lastframe = startframe
		inst.sg.mem.lastzoom = "zig"
	end,

	onupdate = function(inst, dt)
		local frame = inst.AnimState:GetCurrentAnimationFrame()
		for _, f in ipairs(ZIG_POUNCE_FRAMES) do
			if f > inst.sg.statemem.lastframe and f <= frame then
				inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/pounce")
			end
		end
		inst.sg.statemem.lastframe = frame
		if frame >= ZIG_END_FRAME then
			NextZoomSegment(inst)
			return
		end

		local sx, sz = inst.sg.statemem.sx, inst.sg.statemem.sz
		if dt ~= nil and dt > 0 and CanZoomTo(inst, sx, sz, 0.6) then
			local x, y, z = inst.Transform:GetWorldPosition()
			inst.Physics:Teleport(x + sx * ZOOM_ZIG_SPEED * dt, 0, z + sz * ZOOM_ZIG_SPEED * dt)
		end
	end,

	events =
	{
		EventHandler("animover", function(inst)
			if inst.AnimState:AnimDone() then
				NextZoomSegment(inst)
			end
		end),
	},

	onexit = function(inst)
		inst.AnimState:SetDeltaTimeMultiplier(1)
		CheckZoomiesOver(inst)
	end,
})

table.insert(states, State{
	name = "zoomies_pst",
	tags = {"busy"},

	onenter = function(inst)
		inst.AnimState:PlayAnimation("walk_pst")
	end,

	events =
	{
		EventHandler("animover", function(inst)
			if inst.AnimState:AnimDone() then
				-- like a real cat: act as if nothing happened
				inst.sg:GoToState(math.random() < ZOOM_LICK_CHANCE and LICK_STATE or "idle")
			end
		end),
	},
})

SGCritterStates.AddWalkStates(states, nil, true)
CommonStates.AddSleepExStates(states,
		{
			starttimeline =
			{
				TimeEvent(12*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/yawn") end),
			},
			sleeptimeline =
			{
				TimeEvent(31*FRAMES, function(inst) inst.SoundEmitter:PlaySound("dontstarve_DLC001/creatures/together/kittington/sleep") end),
			},
		})

CommonStates.AddHopStates(states, true)
CommonStates.AddSinkAndWashAshoreStates(states)
CommonStates.AddVoidFallStates(states)

return StateGraph("SGiriska", states, events, "idle", actionhandlers)
