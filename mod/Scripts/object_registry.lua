-- One initial snapshot, then construction notifications. Drain on the game thread:
-- notification callbacks can run before reflected fields have been initialized.
local M = {}
function M.new(classes, accept, options)
    local self = {pending = {}, entries = {}, names = {}, classes = classes, added = {}, options = options or {}}
    if NotifyOnNewObject then
        for _, class in ipairs(classes) do
            NotifyOnNewObject(class, function(object)
                self.pending[#self.pending + 1] = object
            end)
        end
    end
    function self:objects(stop, on_new)
        if not self.initialized then
            self.initialized = true
            for _, class in ipairs(self.classes) do
                for _, object in ipairs(FindAllOf(class:match('%.([^%.]+)$') or class) or {}) do
                    self.pending[#self.pending + 1] = object
                end
            end
        end
        if not self.batch then
            self.batch, self.pending, self.batch_cursor = self.pending, {}, 1
        end
        -- Live construction must not wait behind a large initial snapshot.
        -- Keep the snapshot cursor and give new notifications a bounded turn.
        local fresh = self.options.incremental and self.batch_cursor > 1 and #self.pending > 0
        local pending = fresh and self.pending or self.batch
        local limit = self.options.admit_limit or #pending
        local first = fresh and math.max(1, #pending - limit + 1) or self.batch_cursor
        local last = math.min(#pending, first + limit - 1)
        local processed = 0
        for offset = 0, last - first do
            -- Drain fresh arrivals from the end so a time slice can stop
            -- partway through without losing a notification or moving a tail.
            local index = fresh and last - offset or first + offset
            local object = pending[index]
            if object:IsValid() and (not accept or accept(object)) then
                local address = object:GetAddress()
                local name = object:GetFullName()
                if self.options.incremental and self.names[address] ~= name then
                    if on_new then on_new(object, address, name)
                    else self.added[#self.added + 1] = object end
                end
                self.entries[address], self.names[address] = object, name
            end
            processed = processed + 1
            if fresh then pending[index] = nil end
            if stop and processed % 4 == 0 and stop() then break end
        end
        if not fresh then
            self.batch_cursor = first + processed
            if self.batch_cursor > #pending then self.batch = nil end
        end
        if not self.options.incremental then for address, object in pairs(self.entries) do
            if not object:IsValid() or object:GetFullName() ~= self.names[address] then
                self.entries[address], self.names[address] = nil, nil
            end
        end end
        return self.entries
    end
    -- A native choice event needs every label that existed on entry, even
    -- when ordinary dialogue discovery is partway through a previous batch.
    function self:drain()
        repeat self:objects() until not self.batch and #self.pending == 0
        return self.entries
    end
    function self:take_new(stop, on_new)
        self:objects(stop, on_new)
        local added = self.added
        self.added = {}
        return added
    end
    function self:forget(address)
        self.entries[address], self.names[address] = nil, nil
    end
    function self:find(address)
        local object = self:objects()[address]
        if object then return object end
        -- A native assignment can precede UE4SS's queued construction callback.
        -- Recover only on that miss, without scanning all text widgets.
        for _, class in ipairs(self.classes) do
            for _, candidate in ipairs(FindAllOf(class:match('%.([^%.]+)$') or class) or {}) do
                if candidate:IsValid() and candidate:GetAddress() == address and (not accept or accept(candidate)) then
                    self.entries[address], self.names[address] = candidate, candidate:GetFullName()
                    return candidate
                end
            end
        end
    end
    return self
end
return M
