-- DawnTools :: Tools :: Fall
-- A fall that will kill: what I wear that can break is put in the bags before the landing, so the death costs it
-- no durability. Put back on after the landing if I lived, or when I am alive again.
--
-- The game says only that I am falling (IsFalling), not how far: the yards are worked out from how long, as a fall
-- from rest. A jump's rise counts as falling too, so after a jump off an edge the gear goes a little early.
-- ponytail: the old world's numbers (as CMaNGOS has them): nobody has measured Forever's. Safe Fall and water
-- are not known of: the gear goes off all the same, and back on when I land alive.
-- A buff that slows the fall (Slow Fall, Levitate, a parachute) holds the count at nothing: it starts when the buff
-- ends. ponytail: found by its English name; an elixir's feather fall under another name is not.
-- ponytail: nothing in a fight (the game changes no armour then).

local _, DT = ...
local F = {}
DT.Fall = F

local G, TOP = 19.29, 60.148 -- yards a second faster each second; the fastest a fall gets
local SAFE, PER, LESS = 14.57, 0.018, 0.2426 -- no harm below so many yards; then this share of my health a yard, less this

-- yards fallen after so many seconds
function F.Yards(t)
	local top = TOP / G
	if t <= top then return G * t * t / 2 end
	return G * top * top / 2 + TOP * (t - top)
end

-- the share of my whole health a fall of so many yards takes
function F.Harm(yards)
	return yards < SAFE and 0 or math.max(0, PER * yards - LESS)
end

-- seconds of falling until the landing kills, at this share of my health
function F.Deadly(share)
	return math.sqrt(2 * math.max(SAFE, (share + LESS) / PER) / G)
end

local function Share()
	if not (UnitHealth and UnitHealthMax) then return nil end
	local hp, max = UnitHealth("player"), UnitHealthMax("player")
	if issecretvalue and (issecretvalue(hp) or issecretvalue(max)) then return nil end
	if type(hp) ~= "number" or type(max) ~= "number" or max <= 0 or hp <= 0 then return nil end
	return hp / max
end

-- a buff that slows my fall is on
local SLOW = { "slow fall", "levitate", "parachute", "feather fall" }
function F.Floating()
	for i = 1, 40 do
		local name
		if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
			-- (in a fight this client keeps buffs secret and the call fails: nothing comes off in a fight anyway)
			local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, "player", i, "HELPFUL")
			if not ok then return false end
			name = aura and aura.name
		elseif UnitBuff then
			name = UnitBuff("player", i)
		end
		if type(name) ~= "string" or (issecretvalue and issecretvalue(name)) then return false end
		name = name:lower()
		for _, word in ipairs(SLOW) do
			if name:find(word, 1, true) then return true end
		end
	end
	return false
end

-- everything worn that can break, each into an empty slot of an ordinary bag. db.off = { { item, slot } }: what
-- went, and from where (saved: a /reload as a ghost does not lose it).
function F.Strip()
	if InCombatLockdown and InCombatLockdown() then return 0 end
	local free = {}
	for bag = 0, 4 do
		local n, family = C_Container.GetContainerNumFreeSlots(bag)
		if (n or 0) > 0 and (family or 0) == 0 then
			for _, slot in ipairs(C_Container.GetContainerFreeSlots(bag) or {}) do free[#free + 1] = { bag, slot } end
		end
	end
	local off = F.db.off or {}
	F.db.off = off
	local n = 0
	for slot = 1, 18 do
		local id = GetInventoryItemID("player", slot)
		local _, most = GetInventoryItemDurability(slot)
		if id and most and most > 0 and free[1] then
			local to = table.remove(free)
			ClearCursor()
			PickupInventoryItem(slot)
			C_Container.PickupContainerItem(to[1], to[2])
			off[#off + 1] = { id, slot }
			n = n + 1
		end
	end
	if n > 0 then DT:Print("Fall: %d piece%s taken off before the landing.", n, n == 1 and "" or "s") end
	return n
end

-- what was taken off goes back on: now, and once more a moment later for what did not take
function F.Back(again)
	local off = F.db and F.db.off
	if not off or not off[1] or (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")) then return end
	local equip = (C_Item and C_Item.EquipItemByName) or EquipItemByName
	for _, it in ipairs(off) do
		if GetInventoryItemID("player", it[2]) ~= it[1] then pcall(equip, it[1], it[2]) end
	end
	if again then F.db.off = nil else C_Timer.After(1, function() F.Back(true) end) end
end

-- every frame. now: GetTime()
function F.Tick(now)
	if not (IsFalling and IsFalling()) or (UnitOnTaxi and UnitOnTaxi("player")) then
		if F.t0 then
			F.t0, F.done = nil, nil
			F.Back() -- (landed: alive, it goes back on; dead, when I am alive again)
		end
		return
	end
	F.t0 = F.t0 or now
	if F.Floating() then
		-- (the fall is slowed: no count while it is; what went off before the buff came goes back on)
		F.t0 = now
		if F.done then F.done = nil F.Back() end
		return
	end
	local s = F.db.settings
	if F.done or not s.on then return end
	local share = Share()
	if share and F.Harm(F.Yards(now - F.t0 + (tonumber(s.margin) or 0.3))) >= share then
		F.done = true
		F.Strip()
	end
end

---------------------------------------------------------------------------
-- The tool's page
---------------------------------------------------------------------------

local box, marginText, status

function F.Refresh()
	if not box or (box.IsVisible and not box:IsVisible()) then return end
	local s = F.db.settings
	box:SetChecked(s.on and true or false)
	local margin = tonumber(s.margin) or 0.3
	marginText:SetText(("%.1f s"):format(margin))
	local share = Share()
	local t = share and F.Deadly(share)
	status:SetText(t and ("At your health now a fall kills after %.1f seconds (about %d yards). Your gear would go off at %.1f seconds."):format(t, math.floor(F.Yards(t) + 0.5), math.max(0, t - margin)) or "")
end

function F.Set(key, value)
	F.db.settings[key] = value
	F.Refresh()
	if key == "on" then
		-- (switched off: no work in any frame; what is off goes back on)
		if F.driver then F.driver:SetShown(value and true or false) end
		if not value then
			F.t0, F.done = nil, nil
			F.Back()
		end
		DT.Tools.Show() -- (its sub-tab changes colour)
	end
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
	Line("GameFontNormal", "Fall", 20)
	Line("GameFontHighlightSmall", "Falling to your death costs what you wear its durability. This takes off everything that can break, into your bags, "
		.. "just before a fall has become long enough to kill you at the health you have, and puts it back on when you land alive or are alive again.", 32)
	box = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
	box:SetSize(22, 22)
	box:SetPoint("TOPLEFT", 4, y)
	box.label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	box.label:SetPoint("LEFT", box, "RIGHT", 2, 0)
	box.label:SetText("Take off what can break before a deadly landing")
	box:SetScript("OnClick", function(self) F.Set("on", self:GetChecked() and true or false) end)
	F.box = box
	y = y - 30
	local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	label:SetPoint("TOPLEFT", 8, y - 4)
	label:SetText("How early")
	local function Step(text, x, by)
		local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
		b:SetSize(22, 20)
		b:SetPoint("TOPLEFT", x, y)
		b:SetText(text)
		b:SetScript("OnClick", function() F.Set("margin", math.max(0, math.min(1.5, math.floor(((tonumber(F.db.settings.margin) or 0.3) + by) * 10 + 0.5) / 10))) end)
		return b
	end
	F.less = Step("-", 150, -0.1)
	marginText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	marginText:SetPoint("TOPLEFT", 176, y - 4)
	marginText:SetWidth(54)
	marginText:SetJustifyH("CENTER")
	F.more = Step("+", 234, 0.1)
	local after = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	after:SetPoint("LEFT", F.more, "RIGHT", 6, 0)
	after:SetText("before the fall is long enough to kill")
	y = y - 30
	status = Line("GameFontHighlightSmall", "", 20)
	F.status = status
	Line("GameFontDisableSmall", "The game does not say how far you fall, only that you do: the distance is worked out from the time, by the old world's numbers "
		.. "(no harm below 15 yards, dead from full health at about 69). A jump's way up counts as falling, so after a jump the gear goes a little early. "
		.. "With Slow Fall, Levitate or a parachute on you nothing is counted: the count begins when the buff ends. "
		.. "Safe Fall and water are not known of: the gear goes off all the same and back on when you land. "
		.. "Nothing is taken off in a fight, and only as many pieces as your ordinary bags have room for.", 56)
end

DT:RegisterModule("fall", {
	kind = "tool",
	title = "Fall",
	version = 1,
	defaults = { on = false, margin = 0.3 },
	onEnable = function(mod)
		F.db = mod.db
		DT:RegisterTool({ id = "fall", title = "Fall", order = 39, create = Build, onShow = F.Refresh,
			active = function() return F.db.settings.on end })
		local driver = CreateFrame("Frame")
		F.driver = driver
		driver:SetShown(F.db.settings.on and true or false)
		DT.OnUpdate(driver, "tool: Fall", function() F.Tick(GetTime()) end)
		-- (alive again after the death: what was taken off goes back on)
		for _, event in ipairs({ "PLAYER_UNGHOST", "PLAYER_ALIVE", "PLAYER_ENTERING_WORLD" }) do
			DT:On(event, function() if not F.t0 then F.Back() end end)
		end
		DT.Tools.Slash("FALL", "/dtfall", "fall")
	end,
	selfTest = function(_, Try)
		Try("fall tick", function() F.Tick(GetTime()) end)
	end,
})
