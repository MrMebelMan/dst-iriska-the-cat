local SPAWN_RADIUS = 3

local function FindIriska()
    return TheSim:FindFirstEntityWithTag("iriska")
end

local function SpawnNear(target)
    local pt = target:GetPosition()
    local offset = FindWalkableOffset(pt, math.random() * TWOPI, SPAWN_RADIUS, 12, true)
    if offset ~= nil then
        pt = pt + offset
    end
    local iriska = SpawnPrefab("iriska")
    iriska.Transform:SetPosition(pt:Get())
    iriska.components.knownlocations:RememberLocation("home", pt)
    return iriska
end

local IriskaSpawner = Class(function(self, inst)
    self.inst = inst
    self.waiting_for_player = false

    inst:DoTaskInTime(0, function() self:EnsureIriska() end)
    inst:WatchWorldState("cycles", function() self:EnsureIriska() end)
    inst:ListenForEvent("ms_playerjoined", function(_, player) self:OnPlayerJoined(player) end)
end)

function IriskaSpawner:EnsureIriska()
    if FindIriska() ~= nil then
        return
    end
    local portal = TheSim:FindFirstEntityWithTag("multiplayer_portal")
    if portal ~= nil then
        SpawnNear(portal)
    else
        self.waiting_for_player = true
    end
end

function IriskaSpawner:OnPlayerJoined(player)
    if self.waiting_for_player and FindIriska() == nil and player ~= nil and player:IsValid() then
        self.waiting_for_player = false
        SpawnNear(player)
    end
end

return IriskaSpawner
