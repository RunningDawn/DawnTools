-- DawnTools :: Tools
-- A tab of small tools, each on a sub-tab of its own: a row of buttons like the window's own tabs, and the
-- picked tool's panel beneath. A tool is not a module's whole tab but something a module adds here:
--   DT:RegisterTool({ id = "range", title = "Range", order = 10, create = function(parent) end, onShow = fn,
--                     active = function() return true / false end })   optional: a tool that can be on or off;
--                     its sub-tab's name is green while it is on, yellow while it is off
-- (called from the module's onEnable, so a module that is switched off has no sub-tab).

local _, DT = ...
local T = { list = {} }
DT.Tools = T

function DT:RegisterTool(tool)
	T.list[#T.list + 1] = tool
	table.sort(T.list, function(a, b)
		if (a.order or 100) ~= (b.order or 100) then return (a.order or 100) < (b.order or 100) end
		return a.id < b.id
	end)
end

local function Find(id)
	for _, tool in ipairs(T.list) do
		if tool.id == id then return tool end
	end
end

function T.Has(id)
	return Find(id) ~= nil
end

---------------------------------------------------------------------------
-- Moving an on-screen tool: one way for all of them (Range, FPS, MP5, Stats, Enemies, Tracker)
---------------------------------------------------------------------------
-- T.Movable(frame, { settings = fn -> the tool's settings (locked, tips), save = fn(frame) after a drop,
--     title = "FPS", lines = { "what it is", ... } or fn, anchor = tooltip anchor, wheel = fn(delta) the size,
--     secure = true for a secure button, shift = fn(held) }):
--   hold Shift and drag to move it; locked: not at all. Without Shift it takes no click and no turn of the wheel
--   (they go through to the world); it still feels the mouse for its tooltip. A secure button is not touched in
--   combat: a drag under way when a fight starts is finished when the fight is over.
-- T.Sync(frame) after the lock or the frame's own state changed.
T.MOVE = "Hold Shift and drag to move."
T.LOCKED = "Locked in place (unlock it on the Tools tab to move it)."
T.SIZE = "Size: with Locked unticked, hold Shift and turn the mouse wheel over it; or use - and +."
T.TIPS = "This tooltip can be switched off on the Tools tab."
local moves, Drop = {}, nil

local function Held() return IsShiftKeyDown and IsShiftKeyDown() or false end
local function Fight() return InCombatLockdown and InCombatLockdown() or false end

function T.Sync(frame, held)
	local o = moves[frame]
	if not o then return end
	if held == nil then held = Held() end
	local on = held and not o.settings().locked
	if not o.secure then
		if frame.SetMouseClickEnabled then
			frame:EnableMouse(true)
			frame:SetMouseClickEnabled(on)
		else
			frame:EnableMouse(on) -- (a client without it: no tooltip, and no click taken without Shift)
		end
	end
	if o.wheel then frame:EnableMouseWheel(on) end
	if o.shift then o.shift(on) end
end

function Drop(frame)
	local o = moves[frame]
	if not (o and frame.dtMoving) then return end
	if o.secure and Fight() then return end -- (finished when the fight ends)
	frame.dtMoving = nil
	frame:StopMovingOrSizing()
	o.save(frame)
end

local function Tip(frame)
	local o = moves[frame]
	local s = o.settings()
	if not s.tips or Held() then return end -- (Shift: about to be dragged, the tooltip would be in the way)
	GameTooltip:SetOwner(frame, o.anchor or "ANCHOR_RIGHT")
	GameTooltip:AddLine(o.title)
	for _, text in ipairs(type(o.lines) == "function" and o.lines() or o.lines or {}) do GameTooltip:AddLine(text, 1, 1, 1, true) end
	GameTooltip:AddLine(s.locked and T.LOCKED or T.MOVE, 0.5, 0.8, 1)
	GameTooltip:AddLine(T.TIPS, 0.6, 0.6, 0.6)
	GameTooltip:Show()
end

function T.Movable(frame, o)
	if not next(moves) then
		DT:On("MODIFIER_STATE_CHANGED", function(key, down)
			if type(key) ~= "string" or not key:find("SHIFT", 1, true) then return end
			local held = down == 1 or Held()
			for f in pairs(moves) do
				if not held then Drop(f) end -- (Shift let go in mid-drag: it is put down where it is)
				if held and f.dtOver then GameTooltip:Hide() end
				T.Sync(f, held)
			end
		end)
		DT:On("PLAYER_REGEN_ENABLED", function()
			for f in pairs(moves) do Drop(f) end
		end)
	end
	moves[frame] = o
	frame:SetMovable(true)
	frame:SetClampedToScreen(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self)
		if Held() and not o.settings().locked and not (o.secure and Fight()) then
			GameTooltip:Hide()
			self.dtMoving = true
			self:StartMoving()
		end
	end)
	frame:SetScript("OnDragStop", Drop)
	frame:SetScript("OnEnter", function(self)
		self.dtOver = true
		Tip(self)
	end)
	frame:SetScript("OnLeave", function(self)
		self.dtOver = false
		GameTooltip:Hide()
	end)
	if o.wheel then frame:SetScript("OnMouseWheel", function(_, delta) o.wheel(delta) end) end
	T.Sync(frame)
end

-- the command of a tool's page: SLASH_DAWNTOOLS_<KEY>1, unless something has it already
function T.Slash(key, cmd, id)
	if _G["SLASH_DAWNTOOLS_" .. key .. "1"] then return end
	SlashCmdList["DAWNTOOLS_" .. key] = function() T.Open(id) end
	_G["SLASH_DAWNTOOLS_" .. key .. "1"] = cmd
end

local panel, body, line, none
local buttons, panels, current = {}, {}, nil

-- shows a tool: the one asked for, else the last one used, else the first
function T.Show(id)
	if not panel then return end
	local tool = Find(id or T.want) or Find(current) or Find(T.db.last) or T.list[1]
	T.want = nil
	none:SetShown(tool == nil)
	local cols = math.max(1, math.floor(((panel:GetWidth() or 780) - 4) / 88))
	local rows = math.max(1, math.ceil(#T.list / cols))
	local topH = 5 + rows * 25
	if line then
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", 0, -(topH - 3))
		line:SetPoint("TOPRIGHT", 0, -(topH - 3))
	end
	if body then
		body:ClearAllPoints()
		body:SetPoint("TOPLEFT", 0, -topH)
		body:SetPoint("BOTTOMRIGHT", 0, 0)
	end
	for i = 1, math.max(#T.list, #buttons) do
		local t, b = T.list[i], buttons[i]
		if t and not b then
			b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
			if DT.SkinButton then DT:SkinButton(b) end
			b:SetSize(84, 22)
			b:SetScript("OnClick", function(self) T.Show(self.id) end)
			buttons[i] = b
		end
		if b then
			b:SetShown(t ~= nil)
			if t then
				local row = math.floor((i - 1) / cols)
				local col = (i - 1) % cols
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", 2 + col * 88, -2 - row * 25)
				b.id = t.id
				local on = t.active and t.active()
				b:SetText(on == nil and t.title or ((on and "|cff40ff40" or "|cffffd100") .. t.title .. "|r"))
				if t == tool then b:LockHighlight() else b:UnlockHighlight() end
			end
		end
	end
	if not tool then return end
	if current and current ~= tool.id and panels[current] then panels[current]:Hide() end
	current, T.db.last = tool.id, tool.id
	if not panels[tool.id] then
		local p = CreateFrame("Frame", nil, body)
		p:SetAllPoints()
		local ok, err = pcall(tool.create, p)
		if not ok then
			p:Hide()
			geterrorhandler()(err)
			return
		end
		panels[tool.id] = p
	end
	panels[tool.id]:Show()
	if tool.onShow then tool.onShow() end
end
T.buttons = buttons

-- opens the window on the Tools tab, at one tool
function T.Open(id)
	T.want = id -- (the tab's own showing then goes straight to it)
	DT.UI:Show("tools")
end

local function Build(parent)
	panel = parent
	body = CreateFrame("Frame", nil, panel)
	body:SetPoint("TOPLEFT", 0, -30)
	body:SetPoint("BOTTOMRIGHT", 0, 0)
	line = panel:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 1, 1, 0.12)
	line:SetPoint("TOPLEFT", 0, -27)
	line:SetPoint("TOPRIGHT", 0, -27)
	line:SetHeight(1)
	none = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	none:SetPoint("TOPLEFT", 6, -8)
	none:SetText("No tool is switched on. (Settings: Modules.)")
end

DT:RegisterModule("tools", {
	profile = { "last" }, -- (what of its saved table is how it is set up: goes with a profile)
	title = "Tools",
	version = 1,
	slash = "/dttools",
	-- group 3: behind a separator of its own, after Combat
	tab = { id = "tools", title = "Tools", defaultOrder = 70, group = 3, create = Build, onShow = function() T.Show() end },
	onEnable = function(mod)
		T.db = mod.db
	end,
	selfTest = function(_, Try)
		for _, tool in ipairs(T.list) do
			Try("tool " .. tool.id, function() T.Show(tool.id) end)
		end
	end,
})
