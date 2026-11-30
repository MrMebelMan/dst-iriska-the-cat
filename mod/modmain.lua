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
local DESCRIBE = {
    GENERIC = "A very chubby, very fluffy cat. She looks unimpressed.",
    WILLOW = "She'd look great by the fire. Next to it. Not in it.",
    WOLFGANG = "Tiny round cat! Is strong like Wolfgang?",
    WENDY = "She stares into nothing. I understand her completely.",
    WX78 = "A FURRY HEATING UNIT WITH AN ATTITUDE MODULE.",
    WICKERBOTTOM = "Felis catus, rather well-fed. Do not encourage her.",
    WOODIE = "Ha! Little fuzzball's got more fur than Lucy has bark.",
    WAXWELL = "She regards me with the contempt I usually reserve for others.",
    WATHGRITHR = "A noble beast of the hearth! Fierce of glare, round of belly.",
    WEBBER = "Can we keep her? We promise we'll share our snacks!",
    WINONA = "Built like a boiler, and twice as warm.",
    WORTOX = "Hyuyu, a fellow mischief-maker! She knows a prank or two.",
    WORMWOOD = "Soft friend. Very round. Sits on Wormwood's leaves.",
    WARLY = "Non, mademoiselle, the fish sticks are not for you. ...Fine, one.",
    WURT = "Fuzzy and round, florp! Not scaly, but okay.",
    WALTER = "Woby, be nice! She was here first.",
    WANDA = "She's been napping in the same spot for ages. Lucky her.",
}
local DESCRIBE_RU = {
    GENERIC = "Очень круглая, очень пушистая кошка. Выглядит не впечатлённой.",
    WILLOW = "Ей бы у костра погреться. Рядом с ним. Не в нём.",
    WOLFGANG = "Маленькая круглая кошка! Сильная как Вольфганг?",
    WENDY = "Она смотрит в пустоту. Я её прекрасно понимаю.",
    WX78 = "ПУШИСТЫЙ ОБОГРЕВАТЕЛЬ С МОДУЛЕМ ВЫСОКОМЕРИЯ.",
    WICKERBOTTOM = "Felis catus, весьма упитанная. Не поощряйте её.",
    WOODIE = "Ха! У этого клубка шерсти меха больше, чем у Люси коры.",
    WAXWELL = "Она смотрит на меня с тем презрением, которое я обычно берегу для других.",
    WATHGRITHR = "Благородный зверь очага! Грозный взгляд, круглое брюхо.",
    WEBBER = "Можно мы её оставим? Мы обещаем делиться вкусняшками!",
    WINONA = "Сложена как котёл и вдвое теплее.",
    WORTOX = "Хью-хью, родственная душа! Уж она-то знает толк в проделках.",
    WORMWOOD = "Мягкий друг. Очень круглый. Сидит на листьях Вормвуда.",
    WARLY = "Нет, мадемуазель, рыбные палочки не для вас. ...Ладно, одну.",
    WURT = "Пушистая и круглая, флорп! Не чешуйчатая, но ничего.",
    WALTER = "Воби, будь вежлива! Она была здесь первой.",
    WANDA = "Она дремлет на одном месте целую вечность. Везёт же.",
}

-- Russification Pack for DST (loads earlier, priority 2023): Russian name with cases and lines, unless it runs in fonts-only mode
local mods = GLOBAL.rawget(GLOBAL, "mods")
local rlp = mods ~= nil and mods.RussianLanguagePack or nil
if rlp ~= nil and rlp.RegisterRussianName ~= nil
    and rlp.CurrentTranslationType ~= (rlp.TranslationTypes ~= nil and rlp.TranslationTypes.FontsOnly or nil) then
    rlp.RegisterRussianName("IRISKA", "Ириска", "she", "Ириске", "Ириску")
    DESCRIBE = DESCRIBE_RU
end

for character, line in pairs(DESCRIBE) do
    if STRINGS.CHARACTERS[character] ~= nil then
        STRINGS.CHARACTERS[character].DESCRIBE.IRISKA = line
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
