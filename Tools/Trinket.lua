-- DawnTools :: Trinket (the file, the module id "carrot" and every saved key keep the old name: nobody's settings are lost)
-- A trinket put on when a rule says so, and the trinket it replaced put back a while after the rule stops. The
-- one rule that is on to begin with is the Carrot on a Stick (mount speed +3%) "while riding"; the three Argent Dawn
-- trinkets are rules too, off until ticked, "in the Plaguelands, Stratholme, Scholomance and Naxxramas". The player picks
-- which of the two trinket slots is given up. Local only: nothing is sent.
-- The game lets no trinket be changed in combat: knocked off the mount by a hit, the carrot stays on until the
-- fight is over, and is swapped back then. Dismounting to pick a herb and mounting again must not swap twice: the old
-- trinket may wait db.settings.delay seconds (0 = at once, as it is to begin with) and the wait is cancelled by mounting
-- again. It goes back at once when a fight is near: a hostile target, an instance, the end of a fight.
-- Nothing is tried while a spell is being cast (mining, picking a herb: the game refuses the swap with an error each
-- time): it waits for the cast's end.
-- ponytail: one trinket per rule, in the slot picked. Mithril Spurs (boots) and the riding enchant on gloves are the same
-- swap in other slots: give a rule a slot when somebody has them. An empty slot gets the trinket and keeps it (there is
-- nothing to put back). A trinket with a "use" starts its 30 seconds of cooldown when put back: the game's rule.
-- ponytail: the order of the rules is the order of C.RULES, no ordering by hand and no list of zones to edit.

local _, DT = ...
local C = {}
DT.Carrot = C

C.ITEM = 11122 -- Carrot on a Stick
C.SLOTS = { { 13, "Top trinket" }, { 14, "Bottom trinket" } }

local function Worn(slot)
	return GetInventoryItemID and GetInventoryItemID("player", slot) or nil
end

-- do I own one (worn or in the bags)? The carrot, or the item named.
function C.Have(item)
	local count = (C_Item and C_Item.GetItemCount) or GetItemCount
	local ok, n = pcall(function() return count(item or C.ITEM) end)
	return ok and (tonumber(n) or 0) > 0
end

local function Riding()
	return IsMounted and IsMounted() and not (UnitOnTaxi and UnitOnTaxi("player")) or false
end

-- ponytail: English zone names (the game says the zone in the client's language): other languages are not handled
-- unless DT.SamePlace knows the name. A zone says it is one of these by its name only.
local AD_ZONES = { "Western Plaguelands", "Eastern Plaguelands", "Stratholme", "Scholomance", "Naxxramas" }
local AD_LABEL = "in the Plaguelands, Stratholme, Scholomance and Naxxramas"
local function InArgentDawnLands()
	local zone = GetRealZoneText and GetRealZoneText()
	if type(zone) ~= "string" or zone == "" then return false end
	local same = DT.SamePlace or function(name) return name end
	zone = same(zone)
	for _, name in ipairs(AD_ZONES) do
		if same(name) == zone then return true end
	end
	return false
end

-- The rules, the first one ticked (key: its tick in db.settings) that holds, and whose item I carry, wins.
-- { item, when = fn -> true while it applies, label = what the page says, key, title = the item's name }
C.RULES = {
	{ key = "on", item = C.ITEM, when = Riding, label = "while riding", title = "Carrot on a Stick" },
	{ key = "rule_12846", item = 12846, when = InArgentDawnLands, label = AD_LABEL, title = "Argent Dawn Commission" },
	{ key = "rule_13209", item = 13209, when = InArgentDawnLands, label = AD_LABEL, title = "Seal of the Dawn" },
	{ key = "rule_19812", item = 19812, when = InArgentDawnLands, label = AD_LABEL, title = "Rune of the Dawn" },
}

-- a spell being cast or channelled: the game changes no gear meanwhile
local function Casting()
	local ok, name = pcall(function()
		return UnitCastingInfo and UnitCastingInfo("player") or UnitChannelInfo and UnitChannelInfo("player")
			or CastingInfo and CastingInfo() or ChannelInfo and ChannelInfo()
	end)
	return ok and name ~= nil
end

-- the rule that applies now, or nil
local function Wanted()
	local s = C.db.settings
	for _, rule in ipairs(C.RULES) do
		if s[rule.key] and rule.when() and C.Have(rule.item) then return rule end
	end
end

local function RuleOf(item)
	for _, rule in ipairs(C.RULES) do
		if rule.item == item then return rule end
	end
end

-- One swap at a time: the game takes a moment over it, and asking again meanwhile only gets "item is locked".
-- A second later it is looked at again, which is also the next try where the first did nothing.
local busy, tries = false, 0 -- (tries: how often in a row the old trinket did not go back on)
local function Equip(item, slot)
	local equip = (C_Item and C_Item.EquipItemByName) or EquipItemByName
	if not equip then return end
	busy = true
	pcall(equip, item, slot)
	C_Timer.After(1, function()
		busy = false
		C.Check(true)
	end)
end

local function NameOf(item)
	if not item then return "|cff888888empty|r" end
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local ok, name = pcall(function() return info(item) end)
	return ok and name or ("item " .. item)
end

-- the wait before the old trinket goes back: a timer that does nothing if the player mounted again meanwhile
C.timer = 0
local function Wait(seconds)
	C.due = GetTime() + seconds
	C.timer = C.timer + 1
	local mine = C.timer
	C_Timer.After(seconds, function()
		if C.timer == mine then C.Check() end
	end)
end

-- a fight may be near: the old trinket goes back without waiting (in a fight itself it cannot: then at its end)
function C.Near()
	C.soon = GetTime()
	C.Check()
end

-- Called whenever mounting, zone, combat or what I wear may have changed. db.back = { item, slot, with = what was put on }:
-- the trinket the swap replaced and where (saved: a /reload on the mount does not lose it).
function C.Check(again)
	if busy or not C.db or (InCombatLockdown and InCombatLockdown()) or Casting() then return end
	local s, back = C.db.settings, C.db.back
	-- (what each slot held last that was no rule's trinket: what goes back where the note of it was lost)
	local last = C.db.last or {}
	C.db.last = last
	for _, slot in ipairs(C.SLOTS) do
		local id = Worn(slot[1])
		if id and not RuleOf(id) then last[slot[1]] = id end
	end
	local rule = Wanted()
	-- A rule's trinket on, nothing applies, and no note of what it replaced (lost over a loading screen, say): left
	-- behind. The trinket that slot held last goes back, if I still have it and it is not in the other slot now.
	if not back and not rule then
		for _, slot in ipairs(C.SLOTS) do
			local at, id = slot[1], Worn(slot[1])
			local r = id and RuleOf(id)
			if not back and r and s[r.key] and last[at] and Worn(27 - at) ~= last[at] and C.Have(last[at]) then
				back = { last[at], at, with = id }
				C.db.back = back
			end
		end
	end
	if rule then
		-- (applies again: the wait is over, and so is the thought of a fight)
		-- (C.soon too: an enemy targeted from the saddle is no reason to swap at once a while later, off it for a herb)
		if C.due then C.timer = C.timer + 1 end
		C.due, C.soon = nil, nil
		tries = 0
		local slot = s.slot == 13 and 13 or 14
		local t = C.try
		if t then
			-- The first equip did not take (the slot was locked, a bag move was under way): again, a second apart, five
			-- tries in all while it still applies. What it replaced was written down once, with the first.
			if Worn(t.slot) == t.item then
				C.try = nil
			elseif t.n < 5 then
				t.n = t.n + 1
				Equip(t.item, t.slot)
			else
				C.try, C.gaveUp, C.db.back = nil, t.item, nil
				DT:Print("Trinket: the %s would not go on after 5 tries. It is left off until the rule applies again.", NameOf(t.item))
			end
		elseif back and back.with ~= rule.item and Worn(back[2]) == back.with and C.gaveUp ~= rule.item then
			-- Another rule's trinket is on from before (off the mount in the Plaguelands: the carrot, where the
			-- Seal is wanted now): this rule's takes its place. What goes back in the end stays as written down.
			back.with = rule.item
			C.try = { item = rule.item, slot = back[2], n = 1 }
			Equip(rule.item, back[2])
		elseif not back and C.gaveUp ~= rule.item then
			-- (a trinket of a rule worn in either slot by hand is left where it is)
			local worn = false
			for _, r in ipairs(C.RULES) do worn = worn or Worn(13) == r.item or Worn(14) == r.item end
			if not worn then
				local was = Worn(slot)
				if was then C.db.back = { was, slot, with = rule.item } end
				C.try = { item = rule.item, slot = slot, n = 1 }
				Equip(rule.item, slot)
			end
		end
	else
		C.try, C.gaveUp = nil, nil
		if back then
			-- (also when the tool was switched off meanwhile: what it took off, it puts back)
			local with = back.with or C.ITEM
			if Worn(back[2]) ~= with then
				C.db.back, C.due, C.soon = nil, nil, nil -- (put back, or changed by hand)
			else
				local now, delay = GetTime(), tonumber(s.delay) or 15
				local fast = delay <= 0 or (C.soon and now - C.soon < 30) -- (ponytail: a fight "near" is the last half minute)
				if fast or (C.due and now >= C.due - 0.05) then
					-- (it will not go on: dead, or the trinket is gone. Five tries a second apart, then it is said, once)
					tries = again and tries + 1 or 0
					if tries < 5 then
						Equip(back[1], back[2])
					else
						C.db.back, C.due, C.soon, tries = nil, nil, nil, 0
						DT:Print(C.Have(back[1]) and "Trinket: %s would not go back on after 5 tries. Put it on by hand."
							or "Trinket: %s is not with you any more, so it cannot go back on.", NameOf(back[1]))
					end
				elseif not C.due then
					Wait(delay)
				end
			end
		end
	end
	if C.Refresh then C.Refresh() end
end

---------------------------------------------------------------------------
-- The tool's page
---------------------------------------------------------------------------

local boxes, status, delayText = {}, nil, nil
C.boxes = boxes

function C.Refresh()
	-- (the page not looked at: nothing to draw; it is drawn when shown. This is asked at every change of my auras.)
	if not boxes.on or (boxes.on.IsVisible and not boxes.on:IsVisible()) then return end
	local s, back = C.db.settings, C.db.back
	for _, rule in ipairs(C.RULES) do
		local box = boxes[rule.key]
		box:SetChecked(s[rule.key] and true or false)
		box.label:SetText(box.text .. (C.Have(rule.item) and "  |cff40ff40(found)|r" or "  |cff888888(not with you)|r"))
	end
	for _, slot in ipairs(C.SLOTS) do
		local id = slot[1]
		boxes[id]:SetChecked((s.slot == 13 and 13 or 14) == id)
		-- (while a trinket is on, the slot is named by the one that comes back)
		local worn = back and back[2] == id and back[1] or Worn(id)
		boxes[id].label:SetText(slot[2] .. ": " .. NameOf(worn))
	end
	local delay = tonumber(s.delay) or 15
	delayText:SetText(delay > 0 and (delay .. " s") or "at once")
	status:SetText(s.on and not C.Have() and "|cffff6060You have no Carrot on a Stick.|r It is the reward of the quest \"Gahz'rilla\" in Zul'Farrak."
		or back and ("|cff40ff40Trinket on.|r " .. NameOf(back[1]) .. " comes back "
			.. (delay > 0 and (delay .. " seconds after the rule stops applying") or "when the rule stops applying")
			.. " (at once if a fight is near, after the fight if you are in one).")
		or "")
end

function C.Set(key, value)
	C.db.settings[key] = value
	C.Check()
	C.Refresh()
	if key == "on" then DT.Tools.Show() end -- (its sub-tab changes colour)
end

function C.SetDelay(seconds)
	C.db.settings.delay = math.max(0, math.min(120, math.floor(seconds + 0.5)))
	C.Refresh()
end

local function Build(panel)
	local y = -6
	local function Line(font, text, height)
		local fs = panel:CreateFontString(nil, "OVERLAY", font)
		fs:SetPoint("TOPLEFT", 6, y)
		fs:SetPoint("RIGHT", -6, 0)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(true)
		fs:SetText(text)
		y = y - height
		return fs
	end
	local function Box(key, text, click)
		local box = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
		box:SetSize(22, 22)
		box:SetPoint("TOPLEFT", 4, y)
		box.label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		box.label:SetPoint("LEFT", box, "RIGHT", 2, 0)
		box.label:SetText(text)
		box.text = text
		box:SetScript("OnClick", click)
		boxes[key] = box
		y = y - 24
	end
	Line("GameFontNormal", "Trinket", 20)
	Line("GameFontHighlightSmall", "Puts a trinket on when a rule applies, and the trinket it replaced back a while after it stops. "
		.. "The Carrot on a Stick goes on while you ride (not on a flight path). A trinket of a rule found on you with nothing applying is taken for "
		.. "left behind, and swapped for the trinket that slot held before.", 44)
	Box("on", "Carrot on a Stick: swap it in while riding", function(self) C.Set("on", self:GetChecked() and true or false) end)
	for _, rule in ipairs(C.RULES) do
		if rule.key ~= "on" then
			Box(rule.key, rule.title .. ": swap it in " .. rule.label, function(self) C.Set(rule.key, self:GetChecked() and true or false) end)
		end
	end
	y = y - 6
	Line("GameFontNormalSmall", "The trinket that makes room for it:", 16)
	for _, slot in ipairs(C.SLOTS) do
		Box(slot[1], slot[2], function() C.Set("slot", slot[1]) end)
	end
	y = y - 6
	local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	label:SetPoint("TOPLEFT", 8, y - 4)
	label:SetText("Put my trinket back")
	local function Step(text, x, by)
		local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		b:SetSize(22, 20)
		b:SetPoint("TOPLEFT", x, y)
		b:SetText(text)
		b:SetScript("OnClick", function() C.SetDelay((tonumber(C.db.settings.delay) or 15) + by) end)
		return b
	end
	C.less = Step("-", 150, -5)
	delayText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	delayText:SetPoint("TOPLEFT", 176, y - 4)
	delayText:SetWidth(54)
	delayText:SetJustifyH("CENTER")
	C.more = Step("+", 234, 5)
	local after = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	after:SetPoint("LEFT", C.more, "RIGHT", 6, 0)
	after:SetText("after the mount, or the lands, are left")
	y = y - 30
	status = Line("GameFontHighlightSmall", "", 30)
	Line("GameFontDisableSmall", "Nothing is swapped while you cast (mining, picking a herb): it waits for the cast to end. With a wait set, mounting again within it cancels the swap back, which still happens at once when you target an enemy you can attack, "
		.. "enter an instance, or when a fight ends. The game changes no trinket in combat: knocked off your mount by a hit, you keep the trinket until the fight is over. "
		.. "A trinket with a \"use\" has 30 seconds of cooldown after it is put back on. Nothing is said in chat unless a trinket will not go on. "
		.. "One rule at a time: a rule's trinket is not swapped for another rule's.", 56)
end

DT:RegisterModule("carrot", {
	kind = "tool", -- (Settings > Tabs & Modules lists it under Tools)
	title = "Trinket",
	version = 1,
	defaults = { on = false, slot = 14, delay = 0, rule_12846 = false, rule_13209 = false, rule_19812 = false },
	onEnable = function(mod)
		C.db = mod.db
		-- (what is owed and what was worn are a character's own, though the tool's table is the account's: each
		-- keeps its own, laid aside while another plays)
		local me = UnitGUID and UnitGUID("player")
		C.db.by = type(C.db.by) == "table" and C.db.by or {}
		if me and C.db.who and C.db.who ~= me then
			C.db.by[C.db.who] = { C.db.back, C.db.last }
			local mine = C.db.by[me] or {}
			C.db.back, C.db.last, C.db.by[me] = mine[1], mine[2], nil
		end
		C.db.who = me or C.db.who
		DT:RegisterTool({ id = "carrot", title = "Trinket", order = 38, create = Build, onShow = C.Refresh,
			active = function() -- (any rule ticked: it is at work)
				local s = C.db.settings
				return s.on or s.rule_12846 or s.rule_13209 or s.rule_19812
			end })
		for _, event in ipairs({ "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_UNGHOST", "PLAYER_ALIVE",
			"ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS" }) do
			DT:On(event, function() C.Check() end)
		end
		-- (a fight is near, or over: the old trinket goes back at once)
		DT:On("PLAYER_REGEN_ENABLED", C.Near)
		DT:On("PLAYER_ENTERING_WORLD", function()
			if IsInInstance and IsInInstance() and C.db.back then C.Near() end
		end)
		DT:On("PLAYER_TARGET_CHANGED", function()
			if not C.db.back then return end
			local ok, hostile = pcall(function() return UnitExists("target") and UnitCanAttack("player", "target") end)
			if ok and hostile == true then C.Near() end
		end)
		-- (the trinkets changed by hand: the page names them anew; and a client without the mount event still
		-- gets told of the mount through its aura)
		DT:On("UNIT_INVENTORY_CHANGED", function(unit) if unit == "player" then C.Check() end end)
		DT:On("UNIT_AURA", function(unit) if unit == "player" then C.Check() end end)
		-- (a cast held a swap up: looked at again a moment after it ends)
		for _, event in ipairs({ "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_CHANNEL_STOP" }) do
			DT:On(event, function(unit)
				if unit == "player" and (C.db.back or C.try) then C_Timer.After(0.2, function() C.Check() end) end
			end)
		end
		if not SLASH_DAWNTOOLS_CARROT1 then
			SlashCmdList.DAWNTOOLS_CARROT = function() DT.Tools.Open("carrot") end
			SLASH_DAWNTOOLS_CARROT1 = "/dtcarrot"
		end
		DT.Tools.Slash("TRINKET", "/dttrinket", "carrot")
	end,
	selfTest = function(_, Try)
		Try("carrot check", C.Check)
	end,
})
