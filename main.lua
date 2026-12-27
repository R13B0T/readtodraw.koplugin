local Container = require("ui/widget/container/widgetcontainer")
local UI = require("ui/uimanager")
local Time = require("ui/time")
local Info = require("ui/widget/infomessage")
local Input = require("ui/widget/inputdialog")
local Buttons = require("ui/widget/buttondialog")
local Store = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/readtodraw.lua")
local state = Store:readSetting("family", {
    goal = 10, minutes = 15, dwell = 10, count = 0, seen = {}, balance = 0, until_at = 0,
})
local Plugin = Container:extend{ name = "readtodraw", is_doc_only = false }
local function save()
    Store:saveSetting("family", state)
    Store:flush()
end
local function now() return Time.to_s(Time.monotonic()) end
local function paused() return state.until_at > os.time() end
local function tell(message, seconds)
    UI:show(Info:new{ text = message, timeout = seconds })
end
local function award()
    state.balance = state.minutes * 60
    state.count, state.seen = 0, {}
end
local function status()
    if state.off then return "Read to Draw is off. Drawing is unrestricted." end
    if paused() then return "Free drawing until " .. os.date("%a %H:%M", state.until_at) .. "." end
    if state.balance > 0 then
        local s = math.ceil(state.balance)
        return string.format("Drawing time left: %d min %02d sec.", math.floor(s / 60), s % 60)
    end
    return string.format("%d of %d pages read. Read %d more to draw.", state.count, state.goal, state.goal - state.count)
end

-- One drawing clock is shared by the library and the book reader.
local clock = {}
local function settle()
    if not clock.last then return end
    local mono, wall = now(), os.time()
    local elapsed = math.max(0, mono - clock.last)
    if clock.free_until and clock.free_until > clock.wall then
        elapsed = math.min(elapsed, math.max(0, wall - clock.free_until))
    end
    clock.last, clock.wall, clock.free_until = mono, wall, state.until_at
    state.balance = math.max(0, state.balance - elapsed)
end
local function rootCanvas()
    for i = #UI._window_stack, 1, -1 do
        local w = UI._window_stack[i].widget
        if w.name == "inkaway_view" or (w.name == "inkaway_board" and not w.book) then return w end
    end
end
local function finish(view)
    view:flushPending()
    if view.editing_text and view.finishTextEdit then view:finishTextEdit(true) end
    if view.name == "inkaway_view" and view.resetLasso then view:resetLasso() end
    if view:saveDocument(true) == false then return false end
    UI:close(view)
    return true
end
local drawTick
local function nextDraw(seconds)
    UI:unschedule(drawTick)
    UI:scheduleIn(seconds, drawTick)
end
drawTick = function()
    if clock.asleep then return end
    local view = rootCanvas()
    if state.off then clock.last = nil; return end
    if not view then
        if clock.last then settle(); save() end
        clock.last, clock.warned, clock.expiring = nil, nil, nil
        return
    end
    if not clock.last then
        clock.last, clock.wall, clock.free_until = now(), os.time(), state.until_at
        clock.saved = clock.last
    end
    if not view._read_to_draw_close then
        local close = view.onCloseWidget
        view.onCloseWidget = function(widget, ...)
            if clock.last then settle(); save(); clock.last = nil end
            if clock.reader then clock.reader:armPage(clock.reader.page) end
            nextDraw(0)
            return close(widget, ...)
        end
        view._read_to_draw_close = true
    end
    local before = state.balance
    settle()
    if not paused() and state.balance <= 0 then
        if not clock.expiring then
            save()
            clock.expiring = true
            if UI:getTopmostVisibleWidget() ~= view then
                tell("Drawing time is up. Finish the open Ink Away dialog to save and return.", 3)
            end
        end
        -- Let an open keyboard, export or modal finish before removing its owner.
        if UI:getTopmostVisibleWidget() == view then
            local ok, closed = pcall(finish, view)
            if ok and closed then
                clock.last, clock.warned, clock.expiring = nil, nil, nil
                tell("Drawing time is up. Your work is saved.", 3)
                nextDraw(0.2)
                return
            end
            if not clock.save_error then
                tell("The drawing could not be saved. Keep Ink Away open and save your work.")
                clock.save_error = true
            end
        end
    elseif not paused() and before > 60 and state.balance <= 60 and not clock.warned then
        clock.warned = true
        tell("One minute of drawing time left.", 3)
    end
    if not clock.expiring and now() - clock.saved >= 15 and not paused() then save(); clock.saved = now() end
    nextDraw(1)
end

function Plugin:installGate()
    local ink = self.ui["ink-away"] or self.ui.inkaway
    if not ink or type(ink.openCanvas) ~= "function" then return end
    if ink._read_to_draw then self.connected = true; return end
    local open = ink.openCanvas
    ink.openCanvas = function(instance, ...)
        if state.off then return open(instance, ...) end
        if not state.pin then tell("Ask a parent to set up Read to Draw in Tools."); return end
        if not paused() and state.balance <= 0 then tell(status(), 4); return end
        local view = open(instance, ...)
        clock.save_error = false
        drawTick()
        return view
    end
    -- Upstream's PDF import expects a canvas even when the entry was declined.
    if ink.openPdfAsNotebook then
        local import = ink.openPdfAsNotebook
        ink.openPdfAsNotebook = function(instance, ...)
            if not state.off and (not state.pin or (not paused() and state.balance <= 0)) then
                instance:openCanvas()
                return
            end
            return import(instance, ...)
        end
    end
    ink._read_to_draw = true
    self.connected = true
end

function Plugin:init()
    self.ui.menu:registerToMainMenu(self)
    self.ui:registerPostInitCallback(function() self:installGate() end)
    self.sample = function() self:samplePage() end
end

-- Store EPUB text positions, then map those positions to the current layout.
function Plugin:pageSeen(page, list)
    if not self.document.getPageXPointer then return list[tostring(page)] end
    if self.cache_list ~= list then
        self.cache_list, self.mapped = list, {}
        for anchor in pairs(list) do
            local p = self.document:getPageFromXPointer(anchor)
            if p then self.mapped[p] = true end
        end
    end
    return self.mapped[page]
end
function Plugin:armPage(page)
    UI:unschedule(self.sample)
    self.page, self.visible_since = page, nil
    if self.ready and not self.sleeping and type(page) == "number" and page >= 1 then
        UI:scheduleIn(0, self.sample)
    end
end
function Plugin:samplePage()
    if state.off or not self.ready or self.sleeping or not self.page or not state.pin or state.balance > 0 then return end
    local file = self.document.file
    if not file then return end
    if paused() then
        self.visible_since = nil
        UI:scheduleIn(math.max(1, state.until_at - os.time()), self.sample)
        return
    end
    local list = state.seen[file] or {}
    if self:pageSeen(self.page, list) then return end
    if UI:getTopmostVisibleWidget() == self.ui then
        self.visible_since = self.visible_since or now()
        if now() - self.visible_since >= state.dwell then
            local anchor = self.document.getPageXPointer and self.document:getPageXPointer(self.page) or tostring(self.page)
            list[anchor] = true
            state.seen[file] = list
            if self.mapped then self.mapped[self.page] = true end
            state.count = state.count + 1
            if state.count >= state.goal then
                award()
                tell("Reading goal reached! You have " .. state.minutes .. " minutes in Ink Away.", 3)
            end
            save()
            return
        end
    else
        self.visible_since = nil
    end
    UI:scheduleIn(1, self.sample)
end
function Plugin:onReaderReady()
    clock.reader = self
    self.ready = true
    self:armPage(self.ui:getCurrentPage())
end
function Plugin:onPageUpdate(page)
    if page ~= self.page then self:armPage(page) end
end
function Plugin:onDocumentRerendered()
    self.cache_list = nil
    if self.ready then self:armPage(self.ui:getCurrentPage()) end
end
function Plugin:onCloseDocument()
    if clock.reader == self then clock.reader = nil end
    self.ready = false
    self:armPage(nil)
end
function Plugin:onSuspend()
    self.sleeping = true
    self:armPage(self.page)
    if clock.last then settle(); save(); clock.last = nil end
    clock.asleep = true
    UI:unschedule(drawTick)
end
function Plugin:onResume()
    self.sleeping, clock.asleep = false, false
    self:armPage(self.page)
    if rootCanvas() then nextDraw(0) end
end
function Plugin:onFlushSettings()
    if clock.last then settle(); save() end
end

local function ask(title, initial, password, accept, numeric)
    local dialog
    dialog = Input:new{
        title = title, input = initial or "", input_type = numeric and "number" or nil,
        text_type = password and "password" or nil,
        buttons = {{
            { text = "Cancel", callback = function() UI:close(dialog) end },
            { text = "OK", is_enter_default = true, callback = function()
                local value = dialog:getInputText()
                UI:close(dialog)
                accept(value)
            end },
        }},
    }
    UI:show(dialog)
    dialog:onShowKeyboard()
end
local function setPin(done)
    ask("Choose a parent PIN (4 to 8 digits)", "", true, function(pin)
        if not pin:match("^%d+$") or #pin < 4 or #pin > 8 then tell("Use 4 to 8 digits."); return end
        ask("Enter the new PIN again", "", true, function(check)
            if pin ~= check then tell("The PINs did not match."); return end
            state.pin = require("ffi/sha2").sha256(pin)
            save()
            done()
        end)
    end)
end

function Plugin:settings()
    local dialog
    local rows = {}
    local function add(label, action)
        rows[#rows + 1] = {{ text = label, callback = function() UI:close(dialog); action() end }}
    end
    local function toggle()
        settle()
        state.off = not state.off
        state.until_at = 0
        clock.last, clock.free_until = nil, nil
        UI:unschedule(drawTick)
        save()
        self:armPage(self.page)
        if not state.off and rootCanvas() then nextDraw(0) end
        tell(state.off and "Read to Draw is off until you turn it on again." or "Read to Draw is on.", 3)
    end
    if state.off then
        add("Turn Read to Draw on", toggle)
        add("Done", function() end)
        dialog = Buttons:new{ title = "Parent settings | Read to Draw is off", buttons = rows }
        UI:show(dialog)
        return
    end
    local function number(label, key, max)
        add(label .. ": " .. state[key], function()
            ask(label .. " (1 to " .. max .. ")", tostring(state[key]), false, function(value)
                local n = tonumber(value)
                if not n or n ~= math.floor(n) or n < 1 or n > max then tell("Choose a whole number from 1 to " .. max .. "."); return end
                state[key] = n
                if state.balance == 0 and state.count >= state.goal then award() end
                save()
                self:armPage(self.page)
                self:settings()
            end, true)
        end)
    end
    local function override(until_at)
        settle()
        state.until_at = until_at
        clock.free_until = until_at
        save()
        self:armPage(self.page)
        tell(status(), 4)
    end
    number("Pages to earn drawing", "goal", 500)
    number("Drawing minutes", "minutes", 240)
    number("Seconds on each page", "dwell", 300)
    add("Pause for 30 minutes", function() override(os.time() + 1800) end)
    add("Pause for 1 hour", function() override(os.time() + 3600) end)
    add("Pause until a time…", function()
        ask("End time on the Kobo (24-hour HH:MM)", "", false, function(value)
            local h, m = value:match("^(%d%d?):(%d%d)$")
            if not h or tonumber(h) > 23 or tonumber(m) > 59 then tell("Enter a time such as 16:30."); return end
            local t = os.date("*t")
            t.hour, t.min, t.sec, t.isdst = tonumber(h), tonumber(m), 0, nil
            if os.time(t) <= os.time() then t.day = t.day + 1; t.isdst = nil end
            override(os.time(t))
        end)
    end)
    if paused() then add("End pause now", function() override(0) end) end
    add("Turn Read to Draw off", toggle)
    add("Change parent PIN", function() setPin(function() tell("Parent PIN changed.", 2) end) end)
    add("Done", function() end)
    dialog = Buttons:new{ title = "Read to Draw | Parent settings", buttons = rows }
    UI:show(dialog)
end
function Plugin:parent()
    if not state.pin then
        setPin(function() self:armPage(self.page); self:settings() end)
    else
        ask("Parent PIN", "", true, function(pin)
            if require("ffi/sha2").sha256(pin) == state.pin then self:settings() else tell("Incorrect PIN.", 2) end
        end)
    end
end
function Plugin:addToMainMenu(items)
    items.readtodraw = { text = "Read to Draw", sorting_hint = "tools", sub_item_table = {
        { text = "Reading and drawing progress", callback = function()
            if not self.connected then tell("Ink Away canvas control is unavailable. Check that Ink Away 4.8.0 is enabled.")
            elseif not state.pin then tell("Open Parent settings to set a PIN.")
            else tell(status()) end
        end },
        { text = "Parent settings", callback = function() self:parent() end },
    }}
end
return Plugin
