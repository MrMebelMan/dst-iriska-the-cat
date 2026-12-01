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
-- inspect lines per character and mood (scripts/iriska_speech.lua); Russian when the Russification Pack for DST
-- (loads earlier, priority 2023) runs in full mode, with the name registered for its cases
local speech = require("iriska_speech")
local lines = speech.en

local mods = GLOBAL.rawget(GLOBAL, "mods")
local rlp = mods ~= nil and mods.RussianLanguagePack or nil
if rlp ~= nil and rlp.RegisterRussianName ~= nil
    and rlp.CurrentTranslationType ~= (rlp.TranslationTypes ~= nil and rlp.TranslationTypes.FontsOnly or nil) then
    rlp.RegisterRussianName("IRISKA", "Ириска", "she", "Ириске", "Ириску", true) -- true: a name, keep it capitalized in actions
    lines = speech.ru
end

for character, moods in pairs(lines) do
    if STRINGS.CHARACTERS[character] ~= nil then
        STRINGS.CHARACTERS[character].DESCRIBE.IRISKA = moods
    end
end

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
