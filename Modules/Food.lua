-- DawnFood
-- Every food there is to cook, by what it gives, with who in the guild can cook it and which recipes this
-- character still lacks.
--
-- Where it comes from:
--   the Cooking window: opening it records every recipe it lists, and which of them this character knows
--   the guild: members who agreed tell each other which food their characters can cook (settings.share;
--   asked once, when the tab is first opened; off until then). Nothing else is sent.

local _, DT = ...
local Food = {}
DT.Food = Food

-- db: foods[itemID] = { cat = the Cooking window's own heading for it }     every food heard of
--     mine[guid] = { name, t, ids = { [itemID] = true } }                   what my characters can cook
--     guild[name] = { t, from = sender, ids = { [itemID] = true } }         what guild members said they can
--     types[itemID] = "Stamina"                                             worked out from the tooltip
-- On the wire:  KNOWN  "<character>;<itemID>,<itemID>,..."     REQUEST  "<member>": that member, send yours
-- The HELLO summary is how many foods my character can cook.

local MAX_IDS = 1000 -- foods taken from one message
local dirty = true

local function On()
	return DT:Shares()
end

local function Short(sender)
	return DT.Name(sender)
end

local function Count(set)
	local n = 0
	for _ in pairs(set or {}) do n = n + 1 end
	return n
end

local function Me()
	return Food.db.mine[Food.me]
end

---------------------------------------------------------------------------
-- The Cooking window
---------------------------------------------------------------------------

-- the item a recipe makes (the game may refuse to say for one that is not learned: then nothing)
local function OutputOf(T, recipe)
	local ok, id = pcall(function()
		local data = T.GetRecipeOutputItemData and T.GetRecipeOutputItemData(recipe)
		if data and data.itemID then return data.itemID end
		local s = T.GetRecipeSchematic(recipe, false)
		return s and s.outputItemID
	end)
	return ok and type(id) == "number" and id > 0 and id or nil
end

local function Send()
	local me = Me()
	if not (On() and me and next(me.ids)) then return end
	local ids = {}
	for id in pairs(me.ids) do ids[#ids + 1] = id end
	table.sort(ids)
	DT.Comms:Send("food", "KNOWN", me.name .. ";" .. table.concat(ids, ","), true)
end

local function ReadCooking()
	local T = C_TradeSkillUI
	if not (T and T.GetBaseProfessionInfo and T.GetAllRecipeIDs) then return end
	if (T.IsTradeSkillLinked and T.IsTradeSkillLinked()) or (T.IsTradeSkillGuild and T.IsTradeSkillGuild()) then return end
	local base = T.GetBaseProfessionInfo()
	if not base or not (base.profession == 5 or base.professionName == (PROFESSIONS_COOKING or "Cooking")) then return end
	local me, ids = Me(), {}
	for _, recipe in ipairs(T.GetAllRecipeIDs() or {}) do
		local info = T.GetRecipeInfo(recipe)
		local id = info and OutputOf(T, recipe)
		if id then
			local cat = info.categoryID and T.GetCategoryInfo and T.GetCategoryInfo(info.categoryID)
			Food.db.foods[id] = Food.db.foods[id] or {}
			Food.db.foods[id].cat = cat and cat.name or Food.db.foods[id].cat
			if info.learned then ids[id] = true end
		end
	end
	local changed = Count(ids) ~= Count(me.ids)
	me.ids, me.t = ids, DT.Now()
	dirty = true
	if changed then Send() end
end

---------------------------------------------------------------------------
-- The guild
---------------------------------------------------------------------------

local replied = {} -- [requester] = GetTime() of my last answer

local function OnMessage(kind, payload, sender)
	if not On() then return end
	if kind == "KNOWN" then
		local name, list = payload:match("^([^;]+);([%d,]*)$")
		if not name or #name > 40 then return end
		for _, c in pairs(Food.db.mine) do
			if c.name == name then return end -- one of my own: I know better
		end
		local ids, n = {}, 0
		for id in list:gmatch("%d+") do
			if n >= MAX_IDS then break end
			id = tonumber(id)
			-- (from another machine: a number no item has is left out)
			if id > 0 and id < 10000000 then
				ids[id], n = true, n + 1
				Food.db.foods[id] = Food.db.foods[id] or {}
			end
		end
		Food.db.guild[name] = { t = DT.Now(), from = Short(sender), ids = ids }
		dirty = true
	elseif kind == "REQUEST" then
		if payload ~= DT.Comms.self then return end
		if replied[sender] and GetTime() - replied[sender] < 60 then return end
		replied[sender] = GetTime()
		Send()
	end
end

-- a member whose count is not what I hold for them is asked for their list
-- ponytail: if all of an account's characters share one name on the wire, each login of another of them asks
-- again. One small message; the answer is limited to once a minute.
local asked = {}
local function OnHello(sender, summary)
	local theirs = tonumber(summary)
	if not On() or not theirs or asked[sender] == theirs then return end
	local who = Short(sender)
	for _, c in pairs(Food.db.guild) do
		if c.from == who and Count(c.ids) == theirs then return end
	end
	asked[sender] = theirs
	C_Timer.After(math.random() * 3, function() DT.Comms:Send("food", "REQUEST", sender) end)
end

---------------------------------------------------------------------------
-- What a food gives
---------------------------------------------------------------------------

-- the first of these its tooltip names; a food that names none only restores health
-- ponytail: reads the English tooltip. Another language, or a client without tooltip data, falls back to the
-- Cooking window's own heading.
-- A food that names none of them: what its tooltip says is gained ("gain 5 Swiftness for 10 min": Swiftness), else
-- "Special" where the use is not about health at all (a transformation, a breath of fire).
local GIVES = { "Fishing", "Stamina", "Spirit", "Strength", "Agility", "Intellect", "Attack Power", "Spell", "Mana",
	"Critical", "Hit", "Haste", "Defense", "Armor", "Dodge", "Resistance", "Healing", "Energy", "energy" }
local SHOWN = { Spell = "Spell power", Fishing = "Fishing skill", Critical = "Crit", Healing = "Healing Power", energy = "Energy" }
local TYPES = 5 -- (how foods are told apart: raise it with GIVES, and every food is read anew)

local function Type(id)
	local db = Food.db
	if db.types[id] then return db.types[id] end
	local fallback = db.foods[id] and db.foods[id].cat or "Other"
	local data = C_TooltipInfo and C_TooltipInfo.GetItemByID and C_TooltipInfo.GetItemByID(id)
	if not (data and data.lines) then return fallback end
	local parts = {}
	for i, line in ipairs(data.lines) do parts[#parts + 1] = i > 1 and line.leftText or "" end -- (not the name: "Hit..." would decide)
	local text = table.concat(parts, " ")
	if not text:find("Use:", 1, true) then return fallback end -- (not loaded yet, or nothing to eat)
	local gives = (text:find("camp feature", 1, true) or text:find("Use: Places", 1, true)) and "Camp" or nil -- (a campfire, an oven: cooked, not eaten)
	for _, word in ipairs(gives and {} or GIVES) do
		if text:find(word, 1, true) then
			gives = SHOWN[word] or word
			break
		end
	end
	if not gives then
		local gain = (text:match("gain (.-) for %d") or text:match("increase your (.-) by %d") or ""):gsub(" while .*", ""):gsub("[%d%%%.%+]+", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
		if gain ~= "" then
			gives = (gain:sub(1, 1):upper() .. gain:sub(2)):sub(1, 20)
		else
			gives = text:lower():find("heal", 1, true) and "Health only" or "Special"
		end
	end
	db.types[id] = gives
	return gives
end
Food.Type = Type

---------------------------------------------------------------------------
-- The tab
---------------------------------------------------------------------------

local ROW_H, SIDE_W, TOP_H, SIDE_H = 18, 150, 28, 20
-- (columns flow from the left in this order; one that does not fit the width is not drawn: DT.Craft.Flow)
-- "Cooking skill": the band of its recipe (DT.CraftSkill): learned at, yellow, green, grey; blank where none is known
-- "Profit (AH)" / "Profit (vendor)": what one cooking earns at today's prices, sold on the auction house or to a
-- vendor (DT.Craft.Profit); hover the row for how it is made up
-- "Where to get it" is four columns, as on the profession tabs: how, its zone or dungeon, the mob's level, the mob
local COLS = { { "Food", 168 }, { "Level", 52, true }, { "Cooking skill", 120 }, { "Gives", 84 }, { "Profit (AH)", 80, true }, { "Recipe", 170 },
	{ "Where", 84 }, { "Zone", 104 }, { "Lvl", 28, true }, { "Mob", 126 }, { "Profit (vendor)", 90, true }, { "This character", 84 }, { "Who can cook it", 0 } }
-- (these begin with the most when first clicked; the others with the least)
local DESC_FIRST = { ["Profit (AH)"] = true, ["Profit (vendor)"] = true, ["This character"] = true, ["Who can cook it"] = true }

-- Where a recipe item comes from: a vendor (of my side, where there is one), else a mob that drops it, else a
-- quest (a drop: a dungeon boss before any other mob). { kind = "buy" / "drop" / "quest", npc = id, name =, text = "Name  Zone", more = how many others,
-- zone = its zone or dungeon, mob = the mob (a quest: its name), level = the mob's (the highest it comes at),
-- quest = id, lines = every source, as the Items tab lists them }; nil for none known (or no QuestieDB).
-- Read through the Items tab's own listing of an item's sources; kept for the session.
-- ponytail: the first vendor of my side as QuestieDB lists them, not the nearest; a drop names one mob of
-- several and no chance (none is known here). The Items tab has them all: Shift-click the cell.
local sources = {}
local function Friendly(npc)
	local ok, to = pcall(function() return DT.DB.Q("npc", npc, "friendlyToFaction") end)
	if not ok or type(to) ~= "string" then return true end
	local mine = UnitFactionGroup and UnitFactionGroup("player")
	return to == "AH" or type(mine) ~= "string" or to == mine:sub(1, 1)
end

function Food.Source(scroll)
	if sources[scroll] ~= nil then return sources[scroll] or nil end
	local I = DT.Item
	if not (I and I.Sources and DT.DB.Lib()) then return nil end
	local ok, lines = pcall(I.Sources, { id = scroll, src = {} })
	if not ok then return nil end
	local by, head = {}, nil
	for _, line in ipairs(lines) do
		if line.head then
			head = line.head:match("^(.-) %(%d+%)$") or line.head
			by[head] = { n = tonumber(line.head:match("%((%d+)%)$")) or 0 }
		elseif head and (line.npc or line.quest) then
			table.insert(by[head], line)
		end
	end
	local found
	local function Pick(kind, list, friendly)
		if found or not (list and list[1]) then return end
		local line = list[1]
		for _, l in ipairs(friendly and list or {}) do
			if Friendly(l.npc) then line = l break end
		end
		found = { kind = kind, npc = line.npc, quest = line.quest, name = line.name or line.text, text = line.text, more = math.max(0, list.n - 1), zone = line.zone, mob = line.mob, level = line.level,
			foe = friendly and not Friendly(line.npc) or nil, lines = lines }
	end
	Pick("buy", by["Sold by"], true)
	-- (sold by the other side's vendors alone: a drop or a quest of it comes first, the vendor if there is none)
	local foe = found and found.foe and found
	if foe then found = nil end
	Pick("drop", by["Dungeon bosses"])
	Pick("drop", by["Dropped by"])
	Pick("quest", by["Reward of the quest"])
	found = found or foe or nil
	sources[scroll] = found or false
	return found
end

-- the Items tab's own window on an item: everywhere it comes from, each a click for a waypoint
function Food.OpenItem(id, name)
	local I = DT.Item
	if not (id and I and I.ShowInfo) then return end
	local ok = pcall(I.ShowInfo, { id = id, name = name or ("item " .. id), nameL = (name or ""):lower(), req = 0, ilvl = 0, c = 9, s = 0, src = {} })
	if not ok then DT:Print("Could not open that item's sources.") end
end

-- The frame over a row's "Where to get it" cell (the row's data has .src, .scroll, .scrollName): every source
-- on hover; a click sets a waypoint to the vendor or mob (a quest: its chain); Shift-click opens the recipe's
-- sources. `right`: how far from the row's right edge the cell ends. Used by the profession tabs too.
function Food.WhereFrame(row, width, right)
	local where = CreateFrame("Frame", nil, row)
	where:SetPoint("TOPRIGHT", -(right or 0), 0)
	where:SetPoint("BOTTOMRIGHT", -(right or 0), 0)
	where:SetWidth(width)
	where:EnableMouse(true)
	where:SetScript("OnEnter", function(self)
		local d = row.data
		if not (d and d.src) then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine(d.scrollName or "Recipe")
		for _, line in ipairs(d.src.lines) do
			if line.head then GameTooltip:AddLine(line.head, 1, 0.82, 0) else GameTooltip:AddLine("  " .. line.text, 1, 1, 1) end
		end
		if d.src.foe then GameTooltip:AddLine(Food.STAR_NOTE, 1, 1, 1, true) end
		GameTooltip:AddLine(d.src.quest and "Click: the quest's chain." or "Click: a waypoint to " .. (d.src.name or "it") .. ".", 0.5, 0.8, 1)
		GameTooltip:AddLine("Right-click: every source, on the Items tab.", 0.5, 0.8, 1)
		GameTooltip:Show()
	end)
	where:SetScript("OnLeave", function() GameTooltip:Hide() end)
	where:SetScript("OnMouseUp", function(_, button)
		local d = row.data
		if not (d and d.src) then return end
		-- (the held keys mean here what they mean on the recipe itself; the right button: all its sources)
		if d.scroll and DT:ItemClick(d.scroll, d.scrollName, button) then return end
		if button == "RightButton" then return Food.OpenItem(d.scroll, d.scrollName) end
		if d.src.quest then
			local quest = DT.Quest and DT.Quest.Entry and DT.Quest.Entry(d.src.quest)
			if quest then DT.Quest.ShowChain(quest) else DT:Print("Open World, Quests once, then click again: the quests are not read yet.") end
		elseif d.src.npc then
			DT.Npc.Waypoint({ id = d.src.npc, name = d.src.name, zone = 0 })
		end
	end)
	return where
end

-- (a red star before it: sold by the other faction's vendors alone, and nothing else gives it)
Food.STAR_NOTE = "|cffff4040*|r |cff888888the other faction's: yours through the cross-faction auction house|r"
Food.STAR_SHORT = "|cffff4040*|r |cff888888= the other faction's|r"
local KIND = { buy = "|cffffd100Buy|r", drop = "|cffff8040Drop|r", quest = "|cff66aaffQuest|r" }
-- the cell's words: "Buy 4s  Kira Cook  Booty Bay (+2)"; short: without who and where ("Buy 4s (+2)")
local function WhereText(scroll, src, short)
	if not src then return "" end
	local price = ""
	if src.kind == "buy" then
		local copper, _, _, limited = nil, nil, nil, nil
		if DawnMarket and DawnMarket.API.GetVendor then copper, _, _, limited = DawnMarket.API.GetVendor(scroll) end
		copper = copper or (DT.VendorPrice and DT.VendorPrice[scroll])
		price = " " .. (copper and DT.Money(copper) or "|cff888888price ?|r") .. (limited and " |cff888888(limited)|r" or "")
	end
	return (src.foe and "|cffff4040*|r " or "") .. KIND[src.kind] .. price .. (short and "" or "  " .. src.text) .. (src.more > 0 and (" |cff888888(+%d)|r"):format(src.more) or "")
end
Food.WhereText = WhereText
local panel, side, search, countText, bar, detail
local rows, heads, sideButtons, list, offset = {}, {}, {}, {}, 0
local sections, vis, sig, lastOffset -- (the side list; which columns fit; and what they were; where the table was scrolled to)
local picked -- the type picked on the left (nil = all)
local filter = {} -- the boxes ticked beside the search box (DT.Craft.FILTERS): known, missing, profit, mats
Food.filter = filter
local sortBy = { col = 2, desc = false } -- the column the table is sorted by, and which way

-- everyone who can cook it: this character first, then my others, then the guild
local function Cooks(id)
	local names = {}
	for guid, c in pairs(Food.db.mine) do
		if c.ids[id] and guid ~= Food.me then names[#names + 1] = "|cffffd100" .. c.name .. "|r" end
	end
	for name, c in pairs(Food.db.guild) do
		if c.ids[id] then names[#names + 1] = name end
	end
	table.sort(names)
	if Me().ids[id] then table.insert(names, 1, "|cff40ff40You|r") end
	return names
end

-- (an item the game has not loaded yet: the list is drawn again when its name comes)
local awaited = {}
local function Rebuild()
	local q, me, counts = (search:GetText() or ""):lower(), Me(), {}
	list = {}
	for id in pairs(Food.db.foods) do
		local name, _, quality, _, level, _, _, _, _, icon = C_Item.GetItemInfo(id)
		if not name then awaited[id] = true end
		local kind, known = Type(id), me.ids[id] or false
		-- (what Cooking makes for the camp, the campfires and the like, is listed on the Campsite tab, not here)
		local camp = DT.Craft and DT.Craft.IsCampItem and DT.Craft.IsCampItem(id)
		-- (a character whose Cooking window was never read, or who has no Cooking, knows none: all are missing)
		-- what cooking one earns (the profession tabs' sum: Modules/Craft.lua), and whether it passes the boxes ticked
		local C = DT.Craft
		local profit = C and C.Profit and C.Profit(C.ByItem(id)) or nil
		if not camp and (not C or C.Passes(filter, known, profit, C.Have(profit))) then
			-- (its recipe and where it is had: worked out for what is listed, and for what a search looks in)
			local show = not picked or picked == kind
			local band, b, skill, scroll, sName, sQuality, src
			if show or q ~= "" then
				band, b = DT.CraftBand(id), DT.CraftSkill and DT.CraftSkill[id]
				skill = b and (b[2] > 0 and b[2] or b[3]) -- (sorted by where it is learned; not known: by where it turns yellow)
				-- the recipe item that teaches it; none: a trainer does
				scroll = b and b[6] and b[6] > 0 and b[6] or nil
				if scroll then
					sName, _, sQuality = C_Item.GetItemInfo(scroll)
					if not sName then awaited[scroll] = true end
				end
				-- where to get the recipe: a vendor, a mob, a quest; a recipe without an item is taught by a trainer
				src = scroll and Food.Source(scroll) or nil
			end
			if q == "" or ((name or "") .. "\n" .. (src and ((src.zone or "") .. "\n" .. (src.mob or "")) or "") .. "\n" .. (sName or "")):lower():find(q, 1, true) then
				counts[kind] = (counts[kind] or 0) + 1
				if show then
					local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality] and ITEM_QUALITY_COLORS[quality].hex or "|cffffffff"
					local cooks = Cooks(id)
					local sColor = sQuality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[sQuality] and ITEM_QUALITY_COLORS[sQuality].hex or "|cffffffff"
					local recipe = scroll and (sColor .. DT.Favs.Star(scroll) .. (sName or ("item " .. scroll)) .. "|r") or b and "|cff888888trainer|r" or ""
					local state = not me.t and "|cff888888?|r" or known and "|cff40ff40known|r" or "|cffff4040missing|r"
					list[#list + 1] = { id = id, name = name or ("item " .. id), level = level or 0, cooks = cooks, makers = cooks, scroll = scroll, scrollName = sName, src = src, profit = profit, state = state,
						recipe = scroll and (sName or ("item " .. scroll)) or b and "trainer" or nil,
						(icon and ("|T%s:14|t "):format(icon) or "") .. DT.Favs.Star(id) .. color .. (name or ("item " .. id)) .. "|r",
						level and level > 1 and tostring(level) or "", band and ("  " .. band) or "", kind,
						profit and C.ProfitText(profit) or "", recipe,
						scroll and WhereText(scroll, src, true) or b and "|cff888888trainer|r" or "", src and src.zone or "", src and src.level and tostring(src.level) or "", src and src.mob or "",
						profit and C.ProfitText(profit, true) or "", state,
						cooks[1] and table.concat(cooks, ", ") or "|cff888888nobody known|r",
						-- what each column sorts by (empty text last; "who can cook it": by how many can; where: by kind)
						sort = { name or ("item " .. id), level or 0, skill or 0, kind, profit and profit.profit or -math.huge,
							scroll and (sName or "") or b and "~" or "~~",
							src and src.kind or b and not scroll and "trainer" or "~~", src and src.zone or "~~", src and tonumber(src.level) or 0, src and src.mob or "~~",
							profit and profit.vendorProfit or -math.huge,
							not me.t and 1 or known and 2 or 0, #cooks } }
				end
			end
		end
	end
	table.sort(list, function(a, b)
		local x, y = a.sort[sortBy.col], b.sort[sortBy.col]
		if x ~= y then
			if sortBy.desc then return x > y end
			return x < y
		end
		if a.level ~= b.level then return a.level < b.level end
		if a.name ~= b.name then return a.name < b.name end
		return a.id < b.id
	end)
	local kinds, total = {}, 0
	for kind, n in pairs(counts) do
		kinds[#kinds + 1] = kind
		total = total + n
	end
	table.sort(kinds)
	sections = { { label = ("All food (%d)"):format(total) } }
	for _, kind in ipairs(kinds) do sections[#sections + 1] = { label = ("%s (%d)"):format(kind, counts[kind]), kind = kind } end
end

-- a row's cells (and what lies over them) as the columns that fit now: vis
local function ApplyRow(row)
	local a, b
	for c, cell in ipairs(row.fcols) do
		cell:SetShown(vis[c] and true or false)
		if c >= 7 and c <= 10 and vis[c] then a, b = a or c, c end
	end
	row.where.on = a ~= nil
	if a then
		row.where:ClearAllPoints()
		row.where:SetPoint("TOPLEFT", row.fcols[a], "TOPLEFT", 0, 0)
		row.where:SetPoint("BOTTOMRIGHT", row.fcols[b], "BOTTOMRIGHT", 0, 0)
	end
	row.where:SetShown(a ~= nil and row.data and row.data.src and true or false)
	row.over:SetShown(vis[6] and row.data and row.data.scroll and true or false)
end

local function MakeRow(i)
	local row = CreateFrame("Frame", nil, panel)
	row:SetHeight(ROW_H)
	row:SetPoint("TOPLEFT", SIDE_W + 8, -TOP_H - ROW_H - (i - 1) * ROW_H)
	row:SetPoint("RIGHT", -12, 0)
	row.fcols = {}
	local x = 0
	for c, col in ipairs(COLS) do
		local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("LEFT", x, 0)
		if col[2] > 0 then fs:SetWidth(col[2] - 6) else fs:SetPoint("RIGHT", -6, 0) end
		fs:SetJustifyH(col[3] and "RIGHT" or "LEFT")
		fs:SetWordWrap(false)
		row.fcols[c] = fs
		x = x + math.max(0, col[2])
	end
	-- over the shown ones of the four columns of where (ApplyRow)
	row.where = Food.WhereFrame(row, 0, 0)
	-- over the Recipe column: the recipe's own tooltip and link, not the food's
	row.over = CreateFrame("Frame", nil, row)
	row.over:SetAllPoints(row.fcols[6])
	row.over:EnableMouse(true)
	row.over:SetScript("OnEnter", function(self)
		local d = row.data
		if not (d and d.scroll) then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetHyperlink("item:" .. d.scroll)
		DT:ItemTipEnd(self, d.scroll, nil)
	end)
	row.over:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row.over:SetScript("OnMouseUp", function(_, button)
		local d = row.data
		if d and d.scroll then DT:ItemClick(d.scroll, d.scrollName, button) end
	end)
	row:EnableMouse(true)
	row:SetScript("OnEnter", function(self)
		local d = self.data
		if not d then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetHyperlink("item:" .. d.id)
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine(d.cooks[1] and ("Can cook it: " .. table.concat(d.cooks, ", ")) or "Nobody known who can cook it.", 1, 1, 1, true)
		if d.profit and DT.Craft then DT.Craft.ProfitTip(GameTooltip, d.profit) end
		DT:ItemTipEnd(self, d.id, "Click: details.")
	end)
	row:SetScript("OnLeave", function() GameTooltip:Hide() end)
	row:SetScript("OnMouseUp", function(self, button)
		local d = self.data
		if not d or DT:ItemClick(d.id, d.name, button) then return end
		detail:Toggle(self, d.id, DT.Craft.DetailLines(d, "Who can cook it", true))
	end)
	rows[i] = row
	ApplyRow(row)
	return row
end

local function SideButton(i)
	local b = CreateFrame("Button", nil, side)
	b:SetHeight(SIDE_H)
	b:SetPoint("TOPLEFT", 2, -2 - (i - 1) * SIDE_H)
	b:SetPoint("RIGHT", -2, 0)
	b.sel = b:CreateTexture(nil, "BACKGROUND")
	b.sel:SetAllPoints()
	b.sel:SetColorTexture(1, 0.82, 0, 0.18)
	local highlight = b:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints()
	highlight:SetColorTexture(1, 1, 1, 0.08)
	b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.label:SetPoint("LEFT", 6, 0)
	b.label:SetPoint("RIGHT", -4, 0)
	b.label:SetJustifyH("LEFT")
	b.label:SetWordWrap(false)
	b:SetScript("OnClick", function(self)
		if not self.section then return end
		picked, offset, dirty = self.section.kind, 0, true
		detail:Close()
		Food.Refresh()
	end)
	sideButtons[i] = b
	return b
end

-- the headings and rows as the columns that fit the width now (only when that changed)
local function Layout()
	local W = (panel:GetWidth() or 0) - SIDE_W - 8 - 12
	local xs, v = DT.Craft.Flow(COLS, W)
	local s = ""
	for c = 1, #COLS do s = s .. (v[c] and "1" or "0") end
	vis = v
	for c, h in ipairs(heads) do
		if COLS[c][2] == 0 then h:SetWidth(math.max(1, math.min(160, W - xs[c] - 6))) end
	end
	if s == sig then return end
	sig = s
	for c, h in ipairs(heads) do h:SetShown(v[c] and true or false) end
	for _, row in ipairs(rows) do ApplyRow(row) end
end

-- Draws the rows from the list already built (scrolling, resizing); Refresh builds it first.
local function Paint()
	if not panel then return end
	if not sections then return Food.Refresh() end
	Layout()
	local fit = math.max(1, math.floor((panel:GetHeight() - TOP_H - ROW_H) / ROW_H))
	local max = math.max(0, #list - fit)
	offset = math.max(0, math.min(offset, max))
	if offset ~= lastOffset then detail:Close() end -- (the table scrolled)
	lastOffset = offset
	bar:SetMinMaxValues(0, max)
	bar:SetValue(offset)
	bar:SetShown(max > 0)
	bar.thumb:SetSize(8, math.max(16, fit * ROW_H * fit / math.max(fit, #list)))
	for i = 1, math.max(fit, #rows) do
		local d = i <= fit and list[offset + i]
		local row = rows[i] or (d and MakeRow(i))
		if row then
			-- (a tooltip that spoke of the food that was here)
			if (row.data and row.data.id) ~= (d and d.id) and GameTooltip.IsOwned and (GameTooltip:IsOwned(row) or row.over and GameTooltip:IsOwned(row.over) or row.where and GameTooltip:IsOwned(row.where)) then GameTooltip:Hide() end
			row.data = d or nil
			row:SetShown(d and true or false)
			for c, cell in ipairs(row.fcols) do cell:SetText(d and d[c] or "") end
			row.over:SetShown(vis[6] and d and d.scroll and true or false) -- (no recipe item: the row's own hover, the food)
			row.where:SetShown(row.where.on and d and d.src and true or false)
		end
	end
	for i = 1, math.max(#sections, #sideButtons) do
		local s = sections[i]
		local b = sideButtons[i] or (s and SideButton(i))
		if b then
			b.section = s
			b:SetShown(s ~= nil)
			if s then
				b.label:SetText(s.label)
				b.sel:SetShown(s.kind == picked)
			end
		end
	end
	for c, h in ipairs(heads) do
		h.text:SetText("|cffffd100" .. COLS[c][1] .. (sortBy.col == c and (sortBy.desc and " v" or " ^") or "") .. "|r")
	end
	-- (the box of details: on the row that still shows its food, else shut)
	if detail.key then
		local hit
		for _, row in ipairs(rows) do
			if row:IsShown() and row.data and row.data.id == detail.key then hit = row end
		end
		if hit then detail:Open(hit, detail.key, DT.Craft.DetailLines(hit.data, "Who can cook it", true)) else detail:Close() end
	end
end

local function Refresh()
	if not panel then return end
	dirty = false
	Rebuild()
	Paint()
	local me = Me()
	countText:SetText(not next(Food.db.foods) and "|cff888888Open your Cooking window once: the food list is read from it.|r"
		or not me.t and (filter.known and "|cff888888Nothing known on this character: it has no Cooking, or its Cooking window was never opened.|r"
			or ("%d foods  |cff888888Open the Cooking window on this character to see what it lacks.|r"):format(#list))
		or ("%d foods, %d of them known to this character"):format(#list, Count(me.ids)))
end
-- (from outside: the list is built anew, whatever was changed)
Food.Refresh = Refresh

local function Build(parent)
	panel = parent
	detail = DT.UI:DetailBox(panel)
	Food.detail, Food.panel = detail, panel
	-- (the sort of this table last time: a column number that is gone falls back to the default)
	local saved = Food.db.sorts and Food.db.sorts.food
	if type(saved) == "table" and type(saved.col) == "number" and COLS[saved.col] then
		sortBy = { col = saved.col, desc = saved.desc and true or false }
	end
	side = CreateFrame("Frame", nil, panel)
	side:SetPoint("TOPLEFT", 0, -2)
	side:SetPoint("BOTTOMLEFT", 0, 0)
	side:SetWidth(SIDE_W)
	local shade = side:CreateTexture(nil, "BACKGROUND")
	shade:SetAllPoints()
	shade:SetColorTexture(1, 1, 1, 0.04)

	search = CreateFrame("EditBox", nil, panel, "SearchBoxTemplate")
	search:SetSize(200, 20)
	search:SetPoint("TOPLEFT", SIDE_W + 16, -3)
	search:SetAutoFocus(false)
	search:HookScript("OnTextChanged", function() -- (hooked: the template's own handler shows the "Search" hint)
		offset, dirty = 0, true
		if sections then Refresh() end -- (at once: the list is narrowed as you type)
	end)
	search:SetScript("OnEnterPressed", search.ClearFocus)
	search:SetScript("OnEscapePressed", function(self)
		self:SetText("")
		self:ClearFocus()
	end)
	-- what to list: known, missing, profitable, what I have the materials for (the same boxes as the profession tabs)
	local last = search
	if DT.Craft and DT.Craft.Ticks then
		Food.ticks, last = DT.Craft.Ticks(panel, search, filter, function()
			offset = 0
			Refresh()
		end)
	end
	-- (top right: what the red star before a "Where" means; a small width of its own, the count line ends before it)
	local star = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	star:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -12, -8)
	star:SetWidth(130)
	star:SetJustifyH("RIGHT")
	star:SetWordWrap(false)
	star:SetText(Food.STAR_SHORT)
	countText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	countText:SetPoint("LEFT", last, "RIGHT", 12, 0)
	countText:SetPoint("RIGHT", star, "LEFT", -8, 0)
	countText:SetJustifyH("LEFT")
	countText:SetWordWrap(false)

	local x = SIDE_W + 8
	for c, col in ipairs(COLS) do
		-- click to sort, again to turn it round
		local h = CreateFrame("Button", nil, panel)
		h:SetPoint("TOPLEFT", x, -TOP_H)
		h:SetSize(col[2] > 0 and col[2] - 6 or 160, ROW_H)
		h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		h.text:SetAllPoints()
		h.text:SetJustifyH(col[3] and "RIGHT" or "LEFT")
		h.text:SetWordWrap(false)
		h:SetScript("OnClick", function()
			if sortBy.col == c then
				sortBy.desc = not sortBy.desc
			else
				-- (names and levels from the start; the profits, "this character" and "who can cook it" from the most)
				sortBy.col, sortBy.desc = c, DESC_FIRST[col[1]] or false
			end
			Food.db.sorts = Food.db.sorts or {}
			Food.db.sorts.food = { col = sortBy.col, desc = sortBy.desc }
			dirty = true
			Refresh()
		end)
		if DT.Craft then DT.Craft.HeadTip(h, col[1]) end
		heads[c] = h
		x = x + math.max(0, col[2])
	end

	bar = CreateFrame("Slider", nil, panel)
	bar:SetOrientation("VERTICAL")
	bar:SetWidth(8)
	bar:SetPoint("TOPRIGHT", -1, -TOP_H - ROW_H)
	bar:SetPoint("BOTTOMRIGHT", -1, 2)
	bar:SetValueStep(1)
	bar:SetObeyStepOnDrag(true)
	local track = bar:CreateTexture(nil, "BACKGROUND")
	track:SetAllPoints()
	track:SetColorTexture(0, 0, 0, 0.3)
	bar.thumb = bar:CreateTexture(nil, "OVERLAY")
	bar.thumb:SetColorTexture(0.78, 0.68, 0.37, 0.9)
	bar:SetThumbTexture(bar.thumb)
	bar:SetScript("OnValueChanged", function(_, value)
		value = math.floor(value + 0.5)
		if value == offset then return end -- (Paint sets the bar too)
		offset = value
		Paint()
	end)
	panel:EnableMouseWheel(true)
	panel:SetScript("OnMouseWheel", function(_, delta)
		offset = offset - delta * 3
		Paint()
	end)
	panel:SetScript("OnSizeChanged", Paint)
	local nextUpdate = 0
	DT.OnUpdate(panel, "tab: Cooking", function()
		if GetTime() < nextUpdate then return end
		nextUpdate = GetTime() + 0.5
		if dirty then Refresh() end
	end)
end

---------------------------------------------------------------------------
-- The module
---------------------------------------------------------------------------

DT:RegisterModule("food", {
	title = "Cooking",
	version = 1,
	slash = "/dtfood",
	tab = { id = "food", title = "Cooking", defaultOrder = 50, under = "craft", create = Build,
		onShow = function()
			if detail then detail:Close() end
			Refresh()
		end,
		onHide = function() if detail then detail:Close() end end },
	onEnable = function(mod)
		local db = mod.db
		db.foods, db.mine, db.guild, db.types = db.foods or {}, db.mine or {}, db.guild or {}, db.types or {}
		db.plain = nil -- (was: the tooltips of foods no group was found for, kept to look at)
		if db.typesV ~= TYPES then db.types, db.typesV = {}, TYPES end
		Food.db, Food.me = db, UnitGUID("player")
		local me = db.mine[Food.me] or { ids = {} }
		db.mine[Food.me] = me
		local first, surname = UnitName("player"), nil
		if UnitFullName then first, surname = UnitFullName("player") end
		me.name = (first or "?") .. (surname and surname ~= "" and (" " .. surname) or "")

		-- (the window fires both events in bursts: one read, a second after the first)
		local pending
		local function Soon()
			if pending then return end
			pending = true
			C_Timer.After(1, function() pending = nil; ReadCooking() end)
		end
		DT:On("TRADE_SKILL_SHOW", Soon)
		DT:On("TRADE_SKILL_LIST_UPDATE", Soon)
		DT:On("GET_ITEM_INFO_RECEIVED", function(id)
			if awaited[id] then awaited[id], dirty = nil, true end
		end)
		DT:On("DT_MARKET_UPDATE", function() dirty = true end) -- (the profit columns)
		DT:On("DT_FAVS", function() dirty = true end) -- (the star before a name)
		-- (recipes or the game database came from a guild member: where a recipe is had may be known now)
		DT:On("DT_DATA_UPDATE", function()
			sources = {}
			dirty = true
		end)
		DT:On("DT_SETTINGS", function(name, key)
			if name == "food" and key == "share" then Send() end
		end)
		C_Timer.After(30, Send) -- once a session, for members who came to the addon since
	end,
	held = function()
		return ("what %d guild characters can cook"):format(Count(Food.db.guild))
	end,
	progress = function()
		-- every Cooking recipe there is (the shipped list), or the foods heard of where that is more
		local all, heard, have = 0, 0, 0
		for _, b in pairs(DT.CraftSkill or {}) do
			if b[1] == 185 then all = all + 1 end
		end
		for id in pairs(Food.db.foods) do
			heard = heard + 1
			local known = false
			for _, c in pairs(Food.db.mine) do known = known or c.ids[id] or false end
			for _, c in pairs(Food.db.guild) do known = known or c.ids[id] or false end
			if known then have = have + 1 end
		end
		return {
			{ "Cooking recipes heard of", heard, math.max(all, heard), "open the Cooking window: it lists them" },
			{ "Foods somebody can cook", have, math.max(all, heard), "you, your characters, or the guild" },
		}
	end,
	hello = function()
		return On() and tostring(Count(Me().ids)) or nil
	end,
	onHello = function(_, sender, summary) OnHello(sender, summary) end,
	onMessage = function(_, kind, payload, sender) OnMessage(kind, payload, sender) end,
	status = function()
		return On() and ("Sharing: %d guild characters have told what they cook."):format(Count(Food.db.guild))
			or "Not sharing: nobody is told what you cook, and nobody's list comes in."
	end,
	selfTest = function(_, Try)
		Try("food list", Refresh)
	end,
})
