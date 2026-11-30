local STRINGS = GLOBAL.STRINGS

PrefabFiles = {
    "iriska",
}

Assets = {
    Asset("ANIM", "anim/iriska_build.zip"),
    Asset("ANIM", "anim/iriska_basic.zip"),
    Asset("ANIM", "anim/iriska_emotes.zip"),
    Asset("ANIM", "anim/iriska_traits.zip"),
    Asset("ANIM", "anim/iriska_jump.zip"),
    Asset("SOUNDPACKAGE", "sound/iriska.fev"),
    Asset("SOUND", "sound/iriska.fsb"),
}

STRINGS.NAMES.IRISKA = "Iriska"
STRINGS.CHARACTERS.GENERIC.DESCRIBE.IRISKA = "A very chubby, very fluffy cat. She looks unimpressed."

AddPrefabPostInit("forest", function(inst)
    if GLOBAL.TheWorld.ismastersim then
        inst:AddComponent("iriskaspawner")
    end
end)

-- the game offers Pet only to a critter's leader; Iriska is everyone's cat
AddComponentAction("SCENE", "crittertraits", function(inst, doer, actions, right)
    if not right and inst:HasTag("iriska") and doer:HasTag("player")
        and (inst.replica.follower == nil or inst.replica.follower:GetLeader() ~= doer) then
        table.insert(actions, GLOBAL.ACTIONS.PET)
    end
end)

-- Iriska's manure: the regular item, drawn smaller; the flag is networked and saved
local IRISKA_POOP_SCALE = 0.5

AddPrefabPostInit("poop", function(inst)
    inst._iriskasized = GLOBAL.net_bool(inst.GUID, "poop._iriskasized", "iriskasizeddirty")
    local function applyscale()
        if inst._iriskasized:value() then
            inst.Transform:SetScale(IRISKA_POOP_SCALE, IRISKA_POOP_SCALE, IRISKA_POOP_SCALE)
        end
    end
    inst:ListenForEvent("iriskasizeddirty", applyscale)

    if not GLOBAL.TheWorld.ismastersim then
        return
    end

    function inst:MakeIriskaSized()
        self._iriskasized:set(true)
        applyscale()
    end

    local onsave, onload = inst.OnSave, inst.OnLoad
    inst.OnSave = function(inst, data)
        if onsave ~= nil then
            onsave(inst, data)
        end
        data.iriskasized = inst._iriskasized:value() or nil
    end
    inst.OnLoad = function(inst, data, ...)
        if onload ~= nil then
            onload(inst, data, ...)
        end
        if data ~= nil and data.iriskasized then
            inst:MakeIriskaSized()
        end
    end
end)
