-- Menu/name/backlog annotations have their own lifecycle: never advance lines.
local Registry = require('object_registry')
local Ruby = require('umg_ruby')
local Lookup = require('reading_lookup')
local Sha = require('sha256')
local M = {}
local DEFERRED, WAIT_LAYOUT, WAIT_VISIBLE = {}, {}, {}

local function valid(w) return w and w:IsValid() end

function M.eligible(w)
    if Ruby.is_generated(w) then return false end
    local name = w:GetFullName()
    if not name:find('/Engine/Transient.', 1, true) or not name:find('WBP_', 1, true) then return false end
    if name:find('WBP_Commu_MessageName', 1, true) then return true end
    if name:find('WBP_Commu_Message_C', 1, true) or name:find('WBP_Commu_Cinema_C', 1, true) or
        name:find('WBP_Commu_Text_C', 1, true) or name:find('WBP_Commu_NovelText_C', 1, true) or
        name:find('WBP_Commu_Select_C', 1, true) or name:lower():find('lyric', 1, true) then return false end
    return true
end

local function visible(w, renderer)
    local first, top, shared_parent = true, nil, false
    while valid(w) do
        if not w:IsVisible() then return false end
        if w:IsA('/Script/UMG.UserWidget') then top = w end
        -- The overlay inherits its CanvasPanel's fade. Prepare during that
        -- fade instead of waiting until the native text is already visible.
        if w:IsA('/Script/UMG.CanvasPanel') then shared_parent = true end
        if not shared_parent and w.RenderOpacity and w.RenderOpacity < 0.01 and
            not (first and renderer and not renderer.options.overlay_only) then return false end
        local parent, missing_getter = Ruby.parent_of(w)
        if missing_getter then return false end
        first, w = false, parent
    end
    return not top or top:IsInViewport()
end

function M.new(database, bridge, image_bindings, log)
    local self = {entries = {}, order = {}, listed = {}, urgent = {}, groups = {}, active = {}, cursor = 1, enabled = true,
        waiting = {}, frame = 0,
        geometry = require('ui_geometry').new(bridge), bindings = image_bindings or {},
        backlog = require('backlog').new(),
        lookup = {}, lookup_keys = {}, lookup_cursor = 1}
    local now = function() return bridge and bridge.clock and bridge.clock() or os.clock() end
    local function budget()
        local started = now()
        local window = math.floor(started / 0.016)
        if self.budget_window ~= window then self.budget_window, self.budget_spent = window, 0 end
        return started, math.max(0, 0.006 - self.budget_spent)
    end
    local function candidate(w)
        if not M.eligible(w) then return false end
        -- Notifications may wait for an entire MV. Recheck the live class
        -- before walking a transient object whose address was reused.
        if not w:IsA('/Script/UMG.Image') then
            return w:IsA('/Script/UMG.TextBlock') or w:IsA('/Script/UMG.RichTextBlock')
        end
        local name = w:GetFName():ToString():lower()
        if name:find('name', 1, true) or name:find('text', 1, true) or name:find('title', 1, true) then return true end
        local resource = w.Brush.ResourceObject
        if not valid(resource) then return false end
        local asset = resource:GetFName():ToString():lower()
        -- These are the three texture families emitted by build_ui.py.
        -- Do not hash every cursor and background while a screen is opening.
        return asset:find('wdt_name_',1,true) or asset:find('wdt_dlc_name_',1,true) or
            asset:find('name_jp_',1,true)
    end
    self.registry = Registry.new({'/Script/UMG.TextBlock', '/Script/UMG.RichTextBlock'}, candidate,
        {incremental = true, admit_limit = 64})
    self.images = Registry.new({'/Script/UMG.Image'}, candidate, {incremental = true, admit_limit = 24})
    function self:group_for(w)
        local root, parent = nil, w
        for _ = 1, 48 do
            if not valid(parent) then break end
            if parent:IsA('/Script/UMG.UserWidget') then root = parent end
            parent = Ruby.parent_of(parent)
        end
        if not root then return nil end
        local address, name = root:GetAddress(), root:GetFullName()
        local group = self.groups[address]
        if not group or group.name ~= name then
            group = {owner = root, name = name, active = false}
            self.groups[address] = group
        end
        return group
    end
    function self:clear_overlays()
        self.urgent, self.waiting = {}, {}
        self.work = nil
        self.active = {}
        self.backlog:clear()
        for _, entry in pairs(self.entries) do
            if entry.renderer then entry.renderer:detach() end
        end
        for _, entry in pairs(self.entries) do
            entry.renderer, entry.key, entry.pending_key, entry.retries = nil, nil, nil, nil
        end
    end
    function self:set_enabled(value)
        self.enabled = value
        for _, entry in pairs(self.entries) do entry.next_poll = 0 end
        if not value then self:clear_overlays() end
    end
    function self:set_suspended(value)
        if self.suspended == value then return end
        self.suspended = value
        if value then self:clear_overlays()
        else
            for _, group in pairs(self.groups) do group.next_check = 0 end
            for _, entry in pairs(self.entries) do entry.next_poll = 0 end
        end
    end
    function self:segments(text)
        local cached = self.lookup[text]
        if cached ~= nil then return cached or nil end
        local result = Lookup.get(database, text)
        local old = self.lookup_keys[self.lookup_cursor]
        if old then self.lookup[old] = nil end
        self.lookup_keys[self.lookup_cursor] = text
        self.lookup_cursor = self.lookup_cursor % 2048 + 1
        self.lookup[text] = result or false
        return result
    end
    function self:inspect(entry, deadline)
        self.deadline = deadline
        local w = entry.source
        if entry.backlog == nil and not w:IsA('/Script/UMG.Image') then
            entry.backlog = entry.name:find('WBP_Commu_LogNode', 1, true) and self.backlog:describe(w) or false
        end
        local in_range = entry.backlog and self.backlog:in_range(entry.backlog, self.geometry)
        if entry.backlog and in_range == nil then return WAIT_LAYOUT end
        if entry.backlog and not in_range then
            if entry.renderer then entry.renderer:detach(); entry.renderer = nil end
            entry.key, entry.pending_key = nil, nil
            return
        end
        if not visible(w, entry.renderer) then
            if entry.renderer then entry.renderer:detach(); entry.renderer = nil end
            entry.pending_key = nil
            entry.key = nil; return WAIT_VISIBLE
        end
        if w:IsA('/Script/UMG.Image') then
            local resource = w.Brush.ResourceObject
            if not valid(resource) then
                if entry.renderer then entry.renderer:detach(); entry.renderer = nil end
                entry.image, entry.binding = nil, nil
                return WAIT_VISIBLE
            end
            local identity = resource:GetFName():ToString():lower()
            if identity ~= entry.image then
                if entry.renderer then entry.renderer:detach(); entry.renderer = nil end
                entry.image = identity
                entry.binding = (self.bindings.images or {})[Sha.hex(identity)]
            end
            if not entry.binding then return end
            if not entry.renderer then
                entry.renderer = Ruby.attach_image(w, function(source, parent) return self.geometry:relative(source, parent) end)
                self.active[w:GetAddress()] = entry
            end
            if not entry.renderer:update(entry.binding) then return WAIT_LAYOUT end
            return
        end
        local text = w:GetText():ToString()
        local plain = w:IsA('/Script/UMG.TextBlock')
        if not plain and not w.bOverrideDefaultStyle then
            -- A table-backed rich style has no reflected resolved font. Never
            -- guess its native metrics when placing a ruby-only overlay.
            if entry.renderer then entry.renderer:detach(); entry.renderer = nil end
            entry.key, entry.pending_key = nil, nil
            return
        end
        if entry.person_name == nil then
            entry.person_name = (entry.name:find('WBP_Commu_MessageName', 1, true) or
                entry.name:find('Idol_name', 1, true) or (entry.backlog and
                w:GetFName():ToString():lower():find('name', 1, true))) and true or false
        end
        local person_name = entry.person_name
        if text ~= entry.text then
            if entry.renderer and (entry.key or entry.pending_key) then entry.renderer:hide() end
            entry.text, entry.segments, entry.key, entry.pending_key = text, nil, nil, nil
            if text ~= '' and not text:find('<[^>]+>') and
                (not person_name or (self.bindings.names or {})[Sha.hex(text)]) then
                entry.segments = self:segments(text)
            end
        end
        if not entry.segments then return end
        if plain then
            local f, c = w.Font, w.ColorAndOpacity.SpecifiedColor
            local style = string.format('%s:%s:%s:%s:%s:%s', f.Size, f.OutlineSettings.OutlineSize, c.R, c.G, c.B, c.A)
            if entry.style and entry.style ~= style and entry.renderer then
                entry.renderer:detach(); entry.renderer, entry.key, entry.pending_key = nil, nil, nil
            end
            entry.style = style
        end
        if not entry.renderer then
            local parent = Ruby.parent_of(w)
            while valid(parent) and not parent:IsA('/Script/UMG.CanvasPanel') do parent = Ruby.parent_of(parent) end
            if not valid(parent) or not self.geometry:relative(w, parent) then return WAIT_LAYOUT end
            local backlog = entry.backlog
            local menu_min = w:IsA('/Script/UMG.TextBlock') and math.max(7, math.min(11, math.floor(w.Font.Size*0.6))) or 11
            entry.renderer = Ruby.attach(w, {fixed_size = true, min_ruby_size = (backlog or person_name) and 14 or menu_min,
                ruby_scale = (backlog or person_name) and 0.5 or 0.4,
                overlay_only = not (backlog and backlog.message), gap = -12, line_gap = 4,
                pad_overlay = not backlog, ruby_outline = 1,
                compact_plain_runs = backlog and backlog.message,
                -- UE4SS binds reflected calls to its registered Lua state;
                -- coroutines have an unregistered state. Stop after a cached
                -- measurement/run and restart from that cache next tick.
                yield_work = function()
                    if self.deadline and now() >= self.deadline then error(DEFERRED, 0) end
                end,
                grow = backlog and backlog.message and function(height) self.backlog:grow(backlog, height) end or nil,
                geometry = function(source, host) return self.geometry:relative(source, host) end,
                fallback_style = {font_asset = '/Game/Widget/Font/FONT-JP.FONT-JP', face = 'Text', size = 29,
                    color = {0.033105, 0.033105, 0.033105, 1}},
            })
            self.active[w:GetAddress()] = entry
        end
        local geometry = entry.renderer:geometry_key()
        if not geometry then
            if entry.key or entry.pending_key then entry.renderer:hide() end
            entry.key, entry.pending_key = nil, nil
            return WAIT_LAYOUT
        end
        local key = text .. '\0' .. geometry
        if key ~= entry.key then
            if entry.pending_key ~= key then
                entry.renderer:hide()
                entry.pending_key = key
            end
            local resumed, applied, reason = pcall(entry.renderer.update, entry.renderer, entry.segments, utf8.len(text))
            if not resumed then
                if applied == DEFERRED then self.work = entry; return end
                error(applied)
            end
            entry.pending_key = nil
            if self.work == entry then self.work = nil end
            entry.key = applied and key or nil
            if applied then entry.applied = true end
            if not applied and not entry.refused then
                log('UI annotation kept native layout (' .. tostring(reason) .. '): ' .. entry.name)
                entry.refused = true
            end
        end
    end
    -- A cold assignment may precede the first Slate pass. Give layout a
    -- short run of fast retries, then fall back to normal polling. Hidden
    -- controls only need a few retries before their screen opens.
    local function attempt(address, entry, started, deadline)
        self.urgent[address], self.waiting[address] = nil, nil
        entry.frame = self.frame
        local ok, reason = pcall(self.inspect, self, entry, deadline)
        if not ok then
            if entry.renderer then entry.renderer:detach() end
            entry.renderer, entry.key, entry.pending_key = nil, nil, nil
            if not entry.reported then log('UI annotation retained native text: ' .. tostring(reason)); entry.reported = true end
        end
        if reason == WAIT_LAYOUT or reason == WAIT_VISIBLE then
            entry.retries = (entry.retries or 0) + 1
            if entry.retries <= (reason == WAIT_LAYOUT and 16 or 3) then
                self.waiting[address] = entry
            end
        else
            entry.retries = nil
        end
        entry.next_poll = entry.pending_key and 0 or started + (entry.renderer and 0.05 or 0.25)
        if not entry.renderer then self.active[address] = nil end
    end
    local function admit(w, address, name)
        local entry = self.entries[address]
        if entry and entry.name == name then return entry end
        if entry and entry.renderer then entry.renderer:detach() end
        self.active[address], self.waiting[address] = nil, nil
        entry = {source = w, name = name, address = address, group = self:group_for(w)}
        self.entries[address], self.urgent[address] = entry, entry
        if not self.listed[address] then
            self.order[#self.order+1] = address
            self.listed[address] = true
        end
        return entry
    end
    function self:changed(w, immediate)
        if not self.enabled or self.suspended or not valid(w) or not M.eligible(w) then return end
        local address, name = w:GetAddress(), w:GetFullName()
        local entry = admit(w, address, name)
        if entry.renderer and (entry.key or entry.pending_key) then
            -- Repeated native setters must not blank or restart the same line.
            if entry.text == w:GetText():ToString() then return end
            entry.renderer:hide()
            entry.key, entry.pending_key = nil, nil
        end
        entry.next_poll, entry.retries = 0, nil
        self.urgent[address], self.waiting[address] = entry, nil
        if entry.group then entry.group.next_check = 0 end
        if immediate and not self.ticking and not self.changing then
            local started, remaining = budget()
            remaining = math.min(remaining, 0.004)
            if remaining > 0 then
                self.changing = true
                -- The previous UI tick may have cached missing or old geometry.
                self.geometry:begin_frame()
                attempt(address, entry, started, started + remaining)
                self.changing = false
                self.budget_spent = self.budget_spent + now() - started
            end
        end
    end
    local function current(entry)
        return valid(entry.source) and entry.source:GetFullName() == entry.name
    end
    local function ready(address, entry, started, deadline)
        if entry.frame == self.frame or self.entries[address] ~= entry then return end
        if entry.group and (entry.group.expired or not entry.group.active) then return end
        if current(entry) then attempt(address, entry, started, deadline) end
    end
    local function tick(self, started, deadline)
        self.frame = self.frame + 1
        self.geometry:begin_frame()
        self.backlog:begin_frame()
        self.backlog:prune()
        -- Charge parent traversal to discovery, including the first snapshot.
        -- Leave the rest of this tick for existing sources and layout.
        local function discover(registry, until_time)
            registry:take_new(function() return now() >= until_time end, admit)
        end
        discover(self.registry, math.min(deadline, started + 0.0015))
        discover(self.images, math.min(deadline, started + 0.002))
        local count = #self.order
        for address, group in pairs(self.groups) do
            if started >= (group.next_check or 0) then
                if not valid(group.owner) or group.owner:GetFullName() ~= group.name then
                    group.active, group.expired = false, true
                    self.groups[address] = nil
                else
                    local was_active = group.active
                    group.active = group.owner:IsInViewport() and group.owner:IsVisible()
                    group.next_check = started + (group.active and 0.1 or 0.016)
                    if group.active and not was_active then
                        for id, entry in pairs(self.entries) do
                            if entry.group == group then
                                self.urgent[id], entry.next_poll, entry.retries = entry, 0, nil
                            end
                        end
                    end
                end
                if now() >= deadline then return end
            end
        end
        -- Resume interrupted layout before a new burst can use the whole tick.
        if self.work then
            local entry = self.work
            self.work = nil
            ready(entry.address, entry, started, deadline)
            if now() >= deadline then return end
        end
        -- Rotate existing overlays within one millisecond. The regular pass
        -- below skips anything already inspected in this tick.
        local active_order = {}
        for address in pairs(self.active) do active_order[#active_order+1] = address end
        for _ = 1, #active_order do
            self.active_cursor = (self.active_cursor or 0) % #active_order + 1
            local address = active_order[self.active_cursor]
            local entry = self.active[address]
            if not entry.renderer then self.active[address] = nil
            elseif started >= (entry.next_poll or 0) then
                ready(address, entry, started, entry.pending_key and deadline or math.min(deadline, started + 0.001))
            end
            if now() - started >= 0.001 then break end
        end
        if now() >= deadline then return end
        -- Snapshot retries so a second miss never requeues into its own loop.
        local waiting = self.waiting
        self.waiting = {}
        local retry_deadline = math.min(deadline, started + 0.003)
        for address, entry in pairs(waiting) do
            if entry.frame ~= self.frame and not self.urgent[address] then
                if now() < retry_deadline then ready(address, entry, started, deadline)
                else self.waiting[address] = entry end
            end
        end
        for address, entry in pairs(self.urgent) do
            self.urgent[address] = nil
            ready(address, entry, started, deadline)
            if now() >= deadline then return end
        end
        for index = 1, count do
            if self.cursor > #self.order then self.cursor = 1 end
            local address = self.order[self.cursor]
            if not address then break end
            local entry = self.entries[address]
            if entry and entry.group and not entry.group.active and not entry.group.expired then
                if entry.renderer then entry.renderer:detach(); entry.renderer = nil; entry.key = nil end
                entry.pending_key = nil
                if entry.backlog then self.backlog:release(entry.backlog.node); entry.backlog = nil end
                self.cursor = self.cursor + 1
            elseif entry and (entry.frame == self.frame or started < (entry.next_poll or 0)) then
                self.cursor = self.cursor + 1
            elseif not entry or (entry.group and entry.group.expired) or not current(entry) then
                if entry and entry.renderer then entry.renderer:detach() end
                self.entries[address], self.active[address], self.waiting[address] = nil, nil, nil
                self.listed[address] = nil
                self.registry:forget(address)
                self.images:forget(address)
                table.remove(self.order, self.cursor)
            else
                attempt(address, entry, started, deadline)
                self.cursor = self.cursor + 1
                if now() >= deadline then break end
            end
            if index % 32 == 0 and now() >= deadline then break end
        end
    end
    function self:stats()
        local renderers, widgets, cached = 0, 0, 0
        for _, entry in pairs(self.entries) do
            if entry.renderer then
                renderers = renderers + 1
                widgets = widgets + #(entry.renderer.widgets or {})
            end
        end
        for _ in pairs(self.lookup) do cached = cached + 1 end
        return #self.order, renderers, widgets, cached, collectgarbage('count')
    end
    function self:tick()
        if self.suspended or not self.enabled then return end
        local started, remaining = budget()
        if remaining <= 0 then return end
        self.ticking = true
        local ok, reason = pcall(tick, self, started, started + remaining)
        self.ticking = false
        self.budget_spent = self.budget_spent + now() - started
        if not ok then error(reason, 0) end
    end
    if RegisterHook then
        for _, class in ipairs({'TextBlock', 'RichTextBlock'}) do
            pcall(RegisterHook, '/Script/UMG.' .. class .. ':SetText', function() end, function(context)
                if not self.enabled or self.suspended then return end
                local ok, w = pcall(function() return context:get() end)
                if ok then pcall(self.changed, self, w, true) end
            end)
        end
    end
    return self
end
return M
