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
			elseif r <= (playful and EMOTE_CHANCE_PLAYFUL or EMOTE_CHANCE)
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
		end
		if FacesDiagonal(inst) and math.random() < 0.5 then
			PlayEmoteSequence(inst, "emote_paw")
		else
			inst.AnimState:PlayAnimation(math.random() < 0.5 and "interact_active" or "interact_passive")
		end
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
