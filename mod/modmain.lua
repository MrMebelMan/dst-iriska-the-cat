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
