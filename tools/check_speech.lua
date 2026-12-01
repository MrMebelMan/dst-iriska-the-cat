-- Loads mod/modmain.lua in a fake mod environment (English, then with a fake Russification Pack) and checks that
-- every speaking character has an inspect line for Iriska's GENERIC state and every mood.
-- Run from the repo root with Lua 5.1: lua5.1 tools/check_speech.lua [--print]

local PRINT = arg[1] == "--print"
local CHARACTERS = {
    "GENERIC", "WILLOW", "WOLFGANG", "WENDY", "WX78", "WICKERBOTTOM", "WOODIE", "WAXWELL", "WATHGRITHR",
    "WEBBER", "WINONA", "WORTOX", "WORMWOOD", "WARLY", "WURT", "WALTER", "WANDA",
}
local KEYS = { "GENERIC", "ZOOMIES", "SLEEPING", "BEGGING", "WET", "HOT", "STARVING", "HUNGRY" }

package.path = "mod/scripts/?.lua;" .. package.path

local failures = 0
local function fail(msg)
    failures = failures + 1
    print("FAIL " .. msg)
end

local function load_strings(russian)
    package.loaded.iriska_speech = nil
    local strings = { NAMES = {}, CHARACTERS = {} }
    for _, c in ipairs(CHARACTERS) do
        strings.CHARACTERS[c] = { DESCRIBE = {} }
    end
    local registered
    local global = { STRINGS = strings, TheWorld = { ismastersim = true }, ACTIONS = { PET = {} }, rawget = rawget }
    if russian then
        global.mods = {
            RussianLanguagePack = {
                TranslationTypes = { Full = "1", FontsOnly = "0" },
                CurrentTranslationType = "1",
                RegisterRussianName = function(...) registered = { ... } end,
            },
        }
    end
    local env = setmetatable({
        GLOBAL = global,
        Asset = function(...) return { ... } end,
        pairs = pairs,
        table = table,
        require = require,
        AddPrefabPostInit = function() end,
        AddComponentAction = function() end,
    }, { __index = function(_, k) error("modmain read undefined global " .. tostring(k), 2) end })
    local fn = assert(loadfile("mod/modmain.lua"))
    setfenv(fn, env)
    fn()
    return strings, registered
end

for _, lang in ipairs({ "en", "ru" }) do
    local strings, registered = load_strings(lang == "ru")
    if lang == "ru" and (registered == nil or registered[2] ~= "Ириска" or registered[6] ~= true) then
        fail("ru: RegisterRussianName not called with the capitalized name")
    end
    for _, c in ipairs(CHARACTERS) do
        local lines = strings.CHARACTERS[c].DESCRIBE.IRISKA
        if type(lines) ~= "table" then
            fail(lang .. " " .. c .. ": no lines")
        else
            for _, k in ipairs(KEYS) do
                local line = lines[k]
                if type(line) ~= "string" or line == "" then
                    fail(lang .. " " .. c .. " " .. k .. ": missing")
                elseif c == "WX78" and lang == "en" and line ~= line:upper() then
                    fail("en WX78 " .. k .. ": not in capitals")
                elseif PRINT then
                    print(lang .. "\t" .. c .. "\t" .. k .. "\t" .. line)
                end
            end
        end
    end
end

if failures > 0 then
    os.exit(1)
end
print(("Speech OK (%d characters x %d lines, en + ru)"):format(#CHARACTERS, #KEYS))
