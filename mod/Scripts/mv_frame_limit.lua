-- Optional, process-local t.MaxFPS ceiling. Do not apply or save graphics
-- settings. Kismet and the player controller are resolved only on transitions.
local M = {}
local function read(system)
    local value = system:GetConsoleVariableFloatValue('t.MaxFPS')
    assert(type(value) == 'number' and math.abs(value) < math.huge, 'invalid t.MaxFPS')
    return value
end

function M.new(limit, log)
    local self = {active = false, attempts = 0}
    local function change()
        local system = StaticFindObject('/Script/Engine.Default__KismetSystemLibrary')
        if not system or not system:IsValid() then return false end
        local current = read(system)
        if self.active then
            if self.previous ~= nil and current ~= self.previous then
                -- A successful write may have lost its readback, or another
                -- tool may have selected a different cap before the retry.
                if current ~= limit then self.previous = nil end
                return true
            end
            if current > 0 and current <= limit then return true end
        elseif current ~= limit then
            -- Another setting took over while the mod was active.
            self.previous = nil
            return true
        end
        local player = FindFirstOf('PlayerController')
        if not player or not player:IsValid() then return false end
        local target = self.active and limit or self.previous
        -- Remember the old value even if the write succeeds but readback fails.
        if self.active then self.previous = current end
        system:ExecuteConsoleCommand(player, string.format('t.MaxFPS %.9g', target), player)
        if read(system) ~= target then return false end
        if not self.active then self.previous = nil end
        log((self.active and 'MV/live FPS limit applied: ' or 'MV/live FPS limit restored: ') .. target)
        return true
    end

    -- Called from the slow lifecycle tick, including during map travel. Leave
    -- the steady state alone, even if a player subsequently changes the cap.
    function self:update(active)
        if not limit or limit == 0 then return end
        if self.active ~= active then
            self.active = active
            self.attempts = (active or self.previous ~= nil) and 12 or 0
        end
        if self.attempts == 0 then return end
        self.attempts = self.attempts - 1
        local ok, done = pcall(change)
        if ok and done then
            self.attempts = 0
        elseif self.attempts == 0 then
            log('MV/live FPS limit could not be ' .. (active and 'applied.' or 'restored.') ..
                (ok and '' or ' ' .. tostring(done)))
        end
    end
    return self
end
return M
