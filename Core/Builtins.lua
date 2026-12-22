-- DawnTools :: Built-ins
-- A page of the Settings tab with switches of the game's own that are hard to find in its menus. Each is one or
-- more of the game's settings (CVars): the game keeps them, nothing is saved here, and a box shows what the
-- game is set to now. A setting this client does not have greys its box.
-- ponytail: CVars only. "Raid-style party frames" is not here: on this client it is an Edit Mode setting (click
-- the party frames in Edit Mode), kept in the layout, not a CVar. It would mean rewriting the player's layout.

local _, DT = ...
local B = {}
DT.Builtins = B

-- cvars: { name, value when on, value when off }; on = every one of them the client has is at its "on" value
-- after: run when it was switched (out of combat)
B.LIST = {
	{ id = "autoLoot", label = "Auto loot", cvars = { { "autoLootDefault", "1", "0" } } },
	{ id = "cooldownNumbers", label = "Show numbers for cooldowns", cvars = { { "countdownForCooldowns", "1", "0" } } },
	{ id = "actionBars", label = "All action bars shown (bars 2 to 8)", cvars = { { "enableMultiActionBars", "127", "0" } },
		tip = "Per character. If the bars do not appear at once: /reload.",
		after = function() if MultiActionBar_Update then pcall(MultiActionBar_Update) end end },
	-- (ticked = the voice is off: the box is the wish, "silence it", so its "on" value is the setting's 0)
	{ id = "errorSpeech", label = "Silence error speech: my character saying \"That ability isn't ready yet\", \"Not enough mana\"",
		cvars = { { "Sound_EnableErrorSpeech", "0", "1" } }, tip = "The red text in the middle of the screen stays; only the voice goes." },
	{ id = "statusText", label = "Status text on health and mana bars: both the number and the percent",
		cvars = { { "statusText", "1", "0" }, { "statusTextDisplay", "BOTH", "NONE" } } },
	{ id = "targetOfTarget", label = "Target of target", cvars = { { "showTargetOfTarget", "1", "0" } } },
	{ id = "raidPower", label = "Raid frames: show power bars (mana, rage, energy)", cvars = { { "raidFramesDisplayPowerBars", "1", "0" } }, tip = "Per character." },
	{ id = "raidClass", label = "Raid frames: class colours", cvars = { { "raidFramesDisplayClassColor", "1", "0" } }, tip = "Per character." },
	{ id = "combatText", label = "Scrolling combat text: on me, and my damage on enemies",
		cvars = { { "enableFloatingCombatText", "1", "0" }, { "floatingCombatTextCombatDamage", "1", "0" } } },
	-- (ticked: the spacing begins close together; the two steppers under the list change it from there)
	-- (Forever has nameplateStackingTypes in place of the old nameplateMotion: a bit for enemies and one for friends,
	-- kept as a text of the game's own making, so set and read bit by bit with the game's calls. Ticked: the
	-- enemies' bit alone; friends' nameplates overlap)
	{ id = "stackPlates", label = "Enemy nameplates stack instead of overlapping", cvars = { { "nameplateMotion", "1", "0" } },
		bits = { "nameplateStackingTypes", "NamePlateStackType", "Enemy" },
		after = function(on) if on then for cvar, value in pairs(B.CLOSE) do B.Space(cvar, value) end end end },
}

-- how far stacked nameplates keep apart: { the game's setting, its words }
B.SPACE = { { "nameplateOverlapH", "side to side" }, { "nameplateOverlapV", "up and down" } }
B.CLOSE = { nameplateOverlapH = 0.5, nameplateOverlapV = 0.6 } -- (what ticking the box begins with)

local function Get(cvar)
	local get = (C_CVar and C_CVar.GetCVar) or GetCVar
	local ok, value = pcall(function() return get(cvar) end)
	return ok and value ~= nil and tostring(value) or nil -- nil: this client has no such setting
end

function B.Entry(id)
	for _, entry in ipairs(B.LIST) do
		if entry.id == id then return entry end
	end
end

-- an entry's bits = { setting, the name of the game's list of its bits, the one bit that is "on" }: the list,
-- where this client has it all
local function Bits(entry)
	local list = entry.bits and Enum and Enum[entry.bits[2]]
	if list and list[entry.bits[3]] and C_CVar and C_CVar.GetCVarBitfield and C_CVar.SetCVarBitfield and Get(entry.bits[1]) then return list end
end

-- has the client any of its settings?
function B.Has(entry)
	if Bits(entry) then return true end
	for _, c in ipairs(entry.cvars) do
		if Get(c[1]) then return true end
	end
	return false
end

function B.On(entry)
	local any = false
	local bits = Bits(entry)
	if bits then
		local ok, on = pcall(C_CVar.GetCVarBitfield, entry.bits[1], bits[entry.bits[3]])
		if not (ok and on) then return false end
		any = true
	end
	for _, c in ipairs(entry.cvars) do
		local value = Get(c[1])
		if value then
			any = true
			-- (a number is the same however the game writes it: "0.5", "0.500000")
			if value:upper() ~= c[2] and not (tonumber(value) and tonumber(value) == tonumber(c[2])) then return false end
		end
	end
	return any
end

function B.Set(entry, on)
	-- (the game changes some of these in a fight only with a complaint: asked for again afterwards)
	if InCombatLockdown and InCombatLockdown() then
		DT:Print("Not in combat: switch \"%s\" again after the fight.", entry.label)
		return false
	end
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	for _, c in ipairs(entry.cvars) do
		if set and Get(c[1]) then pcall(set, c[1], on and c[2] or c[3]) end
	end
	local bits = Bits(entry)
	if bits then
		-- (first to what the game ships with: a value written as a plain number, as 0.66.1 did, is one it cannot read)
		local default = C_CVar.GetCVarDefault and select(2, pcall(C_CVar.GetCVarDefault, entry.bits[1]))
		if set and type(default) == "string" then pcall(set, entry.bits[1], default) end
		for name, bit in pairs(bits) do pcall(C_CVar.SetCVarBitfield, entry.bits[1], bit, on and name == entry.bits[3]) end
	end
	if entry.after then entry.after(on) end
	return true
end

-- a spacing set to a value (0.1 to 2, in tenths); false in a fight.
-- The game forgets these two at a login, so what was set is kept here (DawnToolsDB.plateSpace) and set again
-- (B.Keep): the one thing of this page that is saved.
function B.Space(cvar, value)
	if InCombatLockdown and InCombatLockdown() then
		DT:Print("Not in combat: change the nameplate spacing after the fight.")
		return false
	end
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	if set and Get(cvar) then
		value = ("%.1f"):format(math.max(0.1, math.min(2, value)))
		pcall(set, cvar, value)
		if DawnToolsDB then
			DawnToolsDB.plateSpace = DawnToolsDB.plateSpace or {}
			DawnToolsDB.plateSpace[cvar] = value
		end
	end
	return true
end
-- the spacings kept, set again where the game has them otherwise (in a fight: after it). None kept yet (set
-- before they were kept) and the box ticked: what ticking it begins with.
function B.Keep()
	if InCombatLockdown and InCombatLockdown() then return end
	local set = (C_CVar and C_CVar.SetCVar) or SetCVar
	local kept = DawnToolsDB and DawnToolsDB.plateSpace
	if not kept and DawnToolsDB and B.On(B.Entry("stackPlates")) then
		kept = { nameplateOverlapH = "0.5", nameplateOverlapV = "0.6" }
		DawnToolsDB.plateSpace = kept
	end
	for cvar, value in pairs(kept or {}) do
		if set and tonumber(Get(cvar)) and tonumber(Get(cvar)) ~= tonumber(value) then pcall(set, cvar, value) end
	end
end
DT:On("PLAYER_ENTERING_WORLD", B.Keep)
DT:On("PLAYER_REGEN_ENABLED", B.Keep)

local boxes = {}
B.boxes = boxes

DT.UI:Section("builtins", "Built-ins", 40, function(panel, kit)
	local y = -2
	kit.Text(panel, "GameFontNormal", 4, y, "Built-ins")
	local note = kit.Text(panel, "GameFontDisableSmall", 4, y - 20, "The game's own settings, gathered here because they are hard to find in its menus. They are the game's: they stay as set without DawnTools.")
	note:SetWidth(560)
	note:SetWordWrap(true)
	y = y - 50
	for _, entry in ipairs(B.LIST) do
		local box = kit.Toggle(panel, 4, y, entry.label,
			function(self)
				local has = B.Has(entry)
				self:SetEnabled(has)
				self.label:SetText((has and "" or "|cff888888") .. entry.label .. (has and "" or "  (not a setting of this client)|r"))
				return has and B.On(entry)
			end,
			function(on) B.Set(entry, on) end)
		if entry.tip then
			box:SetScript("OnEnter", function(self)
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:AddLine(entry.tip, 1, 1, 1, true)
				GameTooltip:Show()
			end)
			box:SetScript("OnLeave", function() GameTooltip:Hide() end)
		end
		boxes[entry.id] = box
		y = y - 22
	end
	B.space = {}
	for _, s in ipairs(B.SPACE) do
		kit.Text(panel, "GameFontHighlightSmall", 30, y - 5, "Stacked nameplates, space " .. s[2])
		local value = kit.Text(panel, "GameFontHighlight", 262, y - 4, "")
		value:SetWidth(40)
		value:SetJustifyH("CENTER")
		value.Load = function(self) self:SetText(Get(s[1]) and ("%.1f"):format(tonumber(Get(s[1])) or 0) or "|cff888888-|r") end
		kit.controls[#kit.controls + 1] = value
		local function Step(by) return function() B.Space(s[1], (tonumber(Get(s[1])) or 0) + by) end end
		B.space[s[1]] = { value = value, less = kit.Arrow(panel, 238, y, "-", Step(-0.1)), more = kit.Arrow(panel, 304, y, "+", Step(0.1)) }
		y = y - 22
	end
end)
