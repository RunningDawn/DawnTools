-- DawnMarket :: Capture
-- Records auction prices from what the player already sees: it listens to the results of searches and scans
-- that the player, or any addon they run, started. On its own it never asks the auction house for anything;
-- the one scan it can run is started by the player's click (M:Scan).
-- Also the price lookups the other tabs use (DawnMarket.API).

local _, DT = ...
local L = DT.Logic
local M = { items = {}, callbacks = {} }
DT.Market = M

local REFRESH = 900         -- an unchanged price is recorded again after this long, so its age stays honest
local AH = C_AuctionHouse

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------

local touched = false
-- tells the window and the API's listeners, once for a burst of changes
function M:Touch()
	if touched then return end
	touched = true
	C_Timer.After(0.5, function()
		touched = false
		DT:Fire("DT_MARKET_UPDATE")
		for _, fn in ipairs(M.callbacks) do
			local ok, err = pcall(fn)
			if not ok then geterrorhandler()(err) end
		end
	end)
end

---------------------------------------------------------------------------
-- Houses
---------------------------------------------------------------------------
-- Prices are kept per auction house: "H" / "A" (a faction's own) and "X" (the cross-faction one); db.houses[key]
-- is that house's item table. M.at: the house the player stands at (nil away from one). M.view: the house
-- shown in the window, on tooltips and to the other tabs; M.items is its table.

M.HOUSE_NAMES = { H = "Horde", A = "Alliance", X = "X-Faction" }

function M:House(key)
	local houses = self.db.houses
	houses[key] = houses[key] or {}
	return houses[key]
end

function M:SetView(key)
	self.view, self.db.view = key, key
	self.items = self:House(key)
	self:Touch()
end

-- which auctioneer this is: its NPC id, or the place where the game gives none
local function Auctioneer()
	local guid = UnitGUID and UnitGUID("npc")
	local sub, zone = GetSubZoneText and GetSubZoneText(), GetZoneText and GetZoneText()
	return guid and guid:match("%-(%d+)%-%x+$") or (sub and sub ~= "" and sub) or zone or "?"
end

-- The house the player named for this auctioneer wins. Otherwise an auctioneer of the other faction, or of
-- none, is the cross-faction house.
-- ponytail: rests on the auctioneer's faction as the game reports it (not reported = my own house). If Forever
-- reports it otherwise, the "Wrong house?" button on the Market tab ("You are at:" names the house it is taken
-- for) sets it right, once per auctioneer.
local function Detect()
	local known = M.db.auctioneers[Auctioneer()]
	if known then return known end
	local theirs = UnitFactionGroup and UnitFactionGroup("npc")
	if theirs and theirs ~= UnitFactionGroup("player") then return "X" end
	-- the goblin towns' auctioneers report no faction at all: known by the place
	-- ponytail: English place names; another language's client uses the "Wrong house?" button
	local sub, zone = GetSubZoneText and GetSubZoneText() or "", GetZoneText and GetZoneText() or ""
	for _, town in ipairs({ "Booty Bay", "Gadgetzan", "Everlook" }) do
		if sub:find(town, 1, true) or zone:find(town, 1, true) then return "X" end
	end
	return M.faction
end

-- the player says which house this auctioneer is: remembered for it
-- ponytail: prices recorded here under the wrong house before that stay where they are until they age out
function M:SetAt(key)
	if not self.at then return end
	self.db.auctioneers[Auctioneer()] = key
	self.at = key
	self:SetView(key)
end

-- where what the player sees right now belongs
local function Here()
	return M.at or M.view
end

-- Item names and classes, for the search box. The game may not know an item yet: those are asked for a few
-- at a time and filled in when GET_ITEM_INFO_RECEIVED says so (or when a row showing them is drawn).
-- (queued: asked for and waiting; tries: how often an item was put in the queue, the third is the last)
local queue, queued, tries = {}, {}, {}

local function Info(id)
	for _, items in pairs(M.db.houses) do
		local item = items[id]
		if item and not (item.n and item.s and item.e) then
			local name, _, _, _, _, _, _, _, slot, _, _, class, sub = C_Item.GetItemInfo(id)
			if not name then return false end
			-- name, class, subclass, and where it is worn ("INVTYPE_HEAD"; "" for what is not worn)
			item.n, item.c, item.s, item.e = name, class, sub or 0, slot or ""
		end
	end
	return true
end

local function Pump()
	for _ = 1, 25 do
		local id = table.remove(queue)
		if not id then return end
		-- (an item the game does not answer for is let go of: asked again the next time it is met, up to 3 times)
		queued[id] = nil
		if Info(id) then tries[id] = nil else C_Item.RequestLoadItemDataByID(id) end
	end
	C_Timer.After(1, Pump)
end

function M:Resolve(id)
	if Info(id) or queued[id] or (tries[id] or 0) >= 3 then return end
	queued[id], tries[id] = true, (tries[id] or 0) + 1
	queue[#queue + 1] = id
	if #queue == 1 then C_Timer.After(1, Pump) end
end

-- an observation that was taken: `mine` = seen by this player just now (as against merged from the guild)
function M:Accepted(ob, mine)
	local stats, today = self.db.stats, math.floor(DT.Now() / L.DAY)
	if stats.day ~= today then stats.day, stats.n = today, 0 end
	stats.n = stats.n + 1
	if not ob.loc and ob.t > (self.db.newest or 0) then self.db.newest = ob.t end
	self:Resolve(ob.id)
	if not mine then
		-- (a guild member's newer price is no look of mine: the stock I counted is not of this one)
		local item = self:House(ob.h)[ob.id]
		if item and item.t == ob.t then item.u = nil end
	end
	if mine and not ob.loc then self.Sync:Queue(ob) end
	self:Touch()
end

-- A price this player sees right now. qty: all the units seen in that look (the sum over its auctions); kept as
-- item.q, and as item.u ("stock": how many were up at my last look; local: an older version reads no extra field).
function M:Record(id, price, qty)
	local now = DT.Now()
	local items = self:House(Here())
	local item = items[id]
	if item and item.p == price and item.t and now - item.t < REFRESH then
		item.u = qty -- (the price is not recorded again, the count is)
		return
	end
	local ob = { id = id, p = price, q = qty, t = now, o = DT.me, h = Here() }
	if L.Observe(items, ob, now, true) then
		if items[id].t == now then items[id].u = qty end -- (not when the price stayed one that is newer)
		DT:Debug("market", "saw item %d at %dc, %d listed", id, price, qty) -- (no money text: built for every price of a scan, shown or not)
		self:Accepted(ob, true)
	end
end

---------------------------------------------------------------------------
-- Sources
---------------------------------------------------------------------------

local function Commodity(id)
	local min, qty = nil, 0
	for i = 1, AH.GetNumCommoditySearchResults(id) do
		local r = AH.GetCommoditySearchResultInfo(id, i)
		if r then
			qty = qty + r.quantity
			if not min or r.unitPrice < min then min = r.unitPrice end
		end
	end
	if min then M:Record(id, min, qty) end
end

-- ponytail: one price per item ID. Gear that comes in several variants (suffix, item level) shares it;
-- key by the whole item key if that turns out to mislead.
local function Items(key)
	if type(key) ~= "table" or not key.itemID then return end
	local min, qty = nil, 0
	for i = 1, AH.GetNumItemSearchResults(key) do
		local r = AH.GetItemSearchResultInfo(key, i)
		if r and r.buyoutAmount and r.buyoutAmount > 0 then
			local count = math.max(r.quantity or 1, 1)
			local unit = r.buyoutAmount -- (already for one; quantity = how many are sold at that price)
			qty = qty + count
			if not min or unit < min then min = unit end
		end
	end
	if min then M:Record(key.itemID, min, qty) end
end

-- Browse rows give the lowest price per item: taken for everything listed, as Auctionator does.
-- ponytail: for things that can be bid on, that lowest price may be a bid under the buyout. Opening the
-- item's auctions records its real buyout; search each such item instead if bids mislead too often.
-- One item may come in several rows (suffixes, item levels): the cheapest of one list counts.
local low = {} -- [itemID] = lowest price in the list being read
local function Browse(rows)
	if not rows then low = {} end -- a new list
	for _, row in ipairs(rows or AH.GetBrowseResults()) do
		local key, price = row.itemKey, row.minPrice
		local id = key and key.itemID
		if id and price and price > 0 and (row.totalQuantity or 0) > 0 and not (low[id] and low[id] <= price) then
			low[id] = price
			M:Record(id, price, row.totalQuantity)
		end
	end
end

-- A full scan (the replicate list): every auction, so real buyouts. Ours (the button) or one another addon
-- ran. Read a slice per frame: it can be tens of thousands long.
-- The game takes one about every 15 minutes, whoever asked: db.lastFull is when the last one was.
local FULL_EVERY = 15 * 60
local FULL_CANCELLED = "Full scan cancelled: nothing recorded. The game allows the next in 15 minutes; a quick scan works meanwhile."
local scan -- { paging, waiting, t, ticker, full } while one the player asked for runs
local StopScan

-- seconds until the game takes another full scan (0: now)
function M:FullWait()
	return math.max(0, FULL_EVERY - (DT.Now() - (self.db.lastFull or 0)))
end

local replicating, lastRead = false, nil
local function Replicate()
	if replicating or not AH.GetNumReplicateItems then return end
	-- (the event comes again as the items of a list load: a list just read is not read again, unless it is
	-- the answer to a scan of our own that is waiting)
	if not (scan and scan.full) and lastRead and GetTime() - lastRead < 30 then return end
	local n, i, min, qty = AH.GetNumReplicateItems(), 0, {}, {}
	if n == 0 then return end -- (not there yet: the event comes again when it is)
	replicating = true
	if not (scan and scan.full) then M.db.lastFull = DT.Now() end -- (another addon's: the wait is the same)
	local ids, j -- (once all is read: the items to record, a slice of them a frame)
	local function Slice()
		-- The auction house closed half way: what was read is thrown away. The lowest of half the auctions
		-- is not the lowest price, and where it belongs is no longer known.
		if not M.ahOpen then
			replicating = false
			return
		end
		if ids then
			for _ = 1, 300 do
				j = j + 1
				local id = ids[j]
				if not id then
					replicating, lastRead = false, GetTime()
					if scan and scan.full then StopScan(("Full scan done: %d auctions, %d items."):format(n, #ids)) end
					return
				end
				M:Record(id, min[id], qty[id])
			end
			if scan and scan.full then
				M.scanStatus = ("Full scan: recording %d of %d items..."):format(j, #ids)
				M:Touch()
			end
			return C_Timer.After(0, Slice)
		end
		if scan and scan.full then
			M.scanStatus = ("Full scan: reading %d of %d auctions..."):format(i, n)
			M:Touch()
		end
		for _ = 1, 2000 do
			if i >= n then
				ids, j = {}, 0
				for id in pairs(min) do ids[#ids + 1] = id end
				return C_Timer.After(0, Slice)
			end
			local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, id = AH.GetReplicateItemInfo(i)
			i = i + 1
			if id and buyout and buyout > 0 then
				count = math.max(count or 1, 1)
				local unit = math.floor(buyout / count)
				qty[id] = (qty[id] or 0) + count
				if not min[id] or unit < min[id] then min[id] = unit end
			end
		end
		C_Timer.After(0, Slice)
	end
	Slice()
end

---------------------------------------------------------------------------
-- A scan the player asks for (the button on the Market tab)
---------------------------------------------------------------------------
-- Quick: one read of the auction house's item list, page by page: what an empty search shows. The pages
-- arrive through the browse events and are recorded by Browse above.
-- Full: ReplicateItems, read by Replicate above.

function StopScan(text)
	scan.ticker:Cancel()
	scan, M.scanning, M.scanStatus = nil, false, text
	M:Touch()
end

local function ScanTick()
	if not scan then return end -- (a tick already on its way when the scan ended)
	if not M.ahOpen then return StopScan(scan.full and FULL_CANCELLED or "Scan stopped: the auction house closed.") end
	if scan.full then
		-- (the game does not say when it refuses one: its own 15 minutes may not be over)
		if not replicating and GetTime() - scan.t > 90 then
			StopScan("Full scan: no answer. The game allows one every 15 minutes, counting other addons' scans.")
		end
	elseif scan.waiting then
		if GetTime() - scan.t > 15 then StopScan("Scan stopped: no answer from the auction house.") end
	elseif scan.paging and AH.HasFullBrowseResults() then
		StopScan(("Scan done: %d items listed."):format(#AH.GetBrowseResults()))
	elseif not AH.IsThrottledMessageSystemReady or AH.IsThrottledMessageSystemReady() then
		if scan.paging then
			M.scanStatus = ("Scanning: %d items so far..."):format(#AH.GetBrowseResults())
			AH.RequestMoreBrowseResults()
		else
			local filters = {}
			for _, name in ipairs({ "PoorQuality", "CommonQuality", "UncommonQuality", "RareQuality", "EpicQuality", "LegendaryQuality" }) do
				filters[#filters + 1] = Enum.AuctionHouseFilter[name]
			end
			AH.SendBrowseQuery({ searchString = "", minLevel = 0, maxLevel = 0, filters = filters, itemClassFilters = {},
				sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } } })
		end
		scan.paging, scan.waiting, scan.t = true, true, GetTime()
		M:Touch()
	end
end

-- Only ever called from the button's click.
function M:Scan(full)
	if scan or not self.ahOpen then return end
	if full then
		local wait = self:FullWait()
		if not (AH.ReplicateItems and AH.GetNumReplicateItems) then
			self.scanStatus = "This game version has no full scan."
		elseif wait > 0 then
			self.scanStatus = ("Full scan: possible again in %d min."):format(math.ceil(wait / 60))
		else
			self.db.lastFull = DT.Now() -- (counted from the asking: a cancelled one uses the game's turn up too)
			scan = { full = true, t = GetTime(), ticker = C_Timer.NewTicker(0.5, function() DT.Timed("market: scan step", ScanTick) end) }
			self.scanning, self.scanStatus = true, "Full scan: waiting for the auction house (up to a minute)..."
			AH.ReplicateItems()
		end
		return self:Touch()
	end
	if not (AH.SendBrowseQuery and AH.RequestMoreBrowseResults and AH.HasFullBrowseResults) then return end
	scan = { ticker = C_Timer.NewTicker(0.5, function() DT.Timed("market: scan step", ScanTick) end) }
	self.scanning, self.scanStatus = true, "Scanning..."
	ScanTick()
end

local function ScanAnswer()
	if scan then scan.waiting = false end
end

-- Auctionator's latest prices, for this player alone. Only its public API is asked (nothing of its own tables is
-- read): when it updated, the price it holds for each item that has a row in the house shown here, and for
-- each favourite, a slice of them a frame. A price is taken only where it is newer than ours; its age is in days,
-- so it is placed that many days (and half a day, the middle of its day) back, with no observer, and never sent to
-- the guild (loc: not queued, and left out of what is sent when asked for).
local importing = false
local function Import()
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	local Price, Age = api and api.GetAuctionPriceByItemID, api and api.GetAuctionAgeByItemID
	if importing or not M.db.settings.auctionator or type(Price) ~= "function" or type(Age) ~= "function" then return end
	importing = true
	-- (its prices are of my own faction's house, whichever one the window shows)
	local own, ids, i, taken = M.faction and M:House(M.faction) or M.items, {}, 0, 0
	for id in pairs(own) do ids[#ids + 1] = id end
	for id in pairs(DT.Favs.All()) do
		if not own[id] then ids[#ids + 1] = id end
	end
	local function Step()
		local now = DT.Now()
		for _ = 1, 300 do
			i = i + 1
			local id = ids[i]
			if not id then
				importing = false
				DT:Debug("market", "took %d prices from Auctionator", taken)
				if taken > 0 then M:Touch() end
				return
			end
			local ok, price, age = pcall(function() return Price("DawnTools", id), Age("DawnTools", id) end)
			if ok and type(price) == "number" and price > 0 and type(age) == "number" and age >= 0 then
				local t, item = math.floor(now - (age + 0.5) * L.DAY), own[id]
				if not (item and item.t and item.t >= t) and L.Observe(own, { id = id, p = price, q = 0, t = t, o = "", loc = true }, now) then
					own[id].u = nil -- (it is no look of mine: no stock to name)
					taken = taken + 1
					M:Resolve(id)
				end
			end
		end
		C_Timer.After(0, Step)
	end
	Step()
end

---------------------------------------------------------------------------
-- Start (from the module's onEnable, in Market/UI.lua)
---------------------------------------------------------------------------

function M:Enable(mod)
	local db = mod.db
	db.favs, db.stats, db.houses, db.auctioneers = db.favs or {}, db.stats or {}, db.houses or {}, db.auctioneers or {}
	if db.vendors or db.vpeers then
		local ok, err = pcall(M.MigrateVendors, db)
		if not ok then geterrorhandler()(err) end -- (what was not moved is still there for the next login)
	end
	self.db = db
	self.faction = (UnitFactionGroup and UnitFactionGroup("player")) == "Alliance" and "A" or "H"
	if db.items then -- from before the houses were told apart: all of it counts as my faction's
		db.houses[self.faction], db.items = db.houses[self.faction] or db.items, nil
	end
	self.view = db.view == "X" and "X" or self.faction
	self.items = self:House(self.view)
	-- (the history as kept before 0.52, a table a price: turned into a line a day, once)
	if db.hv ~= L.HISTORY_VERSION then
		for _, items in pairs(db.houses) do L.Upgrade(items) end
		db.hv = L.HISTORY_VERSION
	end
	-- (old history pruned once a day, not at every login: half a second over a big guild's prices)
	local prune = DT.Now() - (db.prunedAt or 0) >= 86400
	if prune then db.prunedAt = DT.Now() end
	DT.Timed("start: market, prices pruned and names asked", function()
		for _, items in pairs(db.houses) do
			if prune then L.Prune(items, DT.Now()) end
			for id, item in pairs(items) do
				if not (item.n and item.s and item.e) then self:Resolve(id) end
			end
		end
	end)

	DT:On("COMMODITY_SEARCH_RESULTS_UPDATED", Commodity)
	DT:On("ITEM_SEARCH_RESULTS_UPDATED", Items)
	DT:On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function()
		Browse()
		ScanAnswer()
	end)
	DT:On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(rows)
		Browse(rows)
		ScanAnswer()
	end)
	DT:On("AUCTION_HOUSE_BROWSE_FAILURE", function()
		if scan then StopScan("Scan stopped: the auction house refused.") end
	end)
	DT:On("REPLICATE_ITEM_LIST_UPDATE", Replicate)
	DT:On("AUCTION_HOUSE_SHOW", function()
		M.ahOpen = true
		M.at = Detect()
		M:SetView(M.at) -- (touches)
	end)
	DT:On("AUCTION_HOUSE_CLOSED", function()
		M.ahOpen, M.at = false, nil
		if not scan then M.scanStatus = nil end -- (a running scan says why it stopped on its next tick)
		M:Touch()
	end)
	DT:On("GET_ITEM_INFO_RECEIVED", function(id, ok)
		if not tries[id] then return end
		queued[id] = nil
		if ok and Info(id) then
			tries[id] = nil
			M:Touch()
		end
	end)

	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if api then
		local pending = false
		local function Later()
			if pending then return end
			pending = true
			C_Timer.After(3, function()
				pending = false
				Import()
			end)
		end
		if api.RegisterForDBUpdate then pcall(api.RegisterForDBUpdate, "DawnTools", Later) end
		C_Timer.After(10, Later)
	end
end

---------------------------------------------------------------------------
-- Vendors: what they sell, read whenever the player opens one
---------------------------------------------------------------------------
-- A row of the game database, "vendor:<item>" (DB.Vendor, Core/DB.lua): { p = copper for one, v = the vendor's name,
-- z = where, l = true for limited stock, t = seen }. It goes to the guild with the rest of the store, where the
-- player agreed to share it (settings.share), and is otherwise kept on this computer. Items paid for in anything
-- but money are left out.

local function Secret(v) return issecretvalue and issecretvalue(v) or false end
local function Plain(text) -- (what is kept of a name: no colour code, link or line break; nothing of a secret one)
	if Secret(text) then return "" end
	return (tostring(text or ""):gsub("[|%c]", ""):sub(1, 60))
end

-- The vendor prices of before (the saved file has db.vendors[item] = { p, v, z, l, t, r }) moved into the store:
-- each kept where the store holds nothing newer for that item, so that a second run, or one on a half-moved file,
-- changes nothing; then the table goes (with db.vpeers, the sync of before).
function M.MigrateVendors(db)
	for id, v in pairs(type(db.vendors) == "table" and db.vendors or {}) do
		id = tonumber(id)
		local p = type(v) == "table" and tonumber(v.p)
		if id and id > 0 and id == math.floor(id) and p and p > 0 and p < 1e10 and type(v.v) == "string" and Plain(v.v) ~= "" then
			DT.DB.Keep(("vendor:%d"):format(id), DT.DB.VendorText(math.floor(p), v.l, Plain(v.v), Plain(v.z)), tonumber(v.t) or 1)
		end
	end
	db.vendors, db.vpeers = nil, nil
	db.moved = true
end

local function Merchant()
	local npc = UnitName("npc")
	if not (npc and GetMerchantNumItems and GetMerchantItemID) then return end
	npc = Plain(npc)
	if npc == "" then return end -- (a name the game keeps secret: nothing to file the prices under)
	local zone, sub = GetRealZoneText and GetRealZoneText() or "?", GetSubZoneText and GetSubZoneText() or ""
	local where = sub ~= "" and sub ~= zone and (sub .. ", " .. zone) or zone
	for i = 1, GetMerchantNumItems() do
		local id, price, stack, left, extended = GetMerchantItemID(i), nil, nil, nil, nil
		if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
			local info = C_MerchantFrame.GetItemInfo(i)
			if info then price, stack, left, extended = info.price, info.stackCount, info.numAvailable, info.hasExtendedCost end
		elseif GetMerchantItemInfo then
			local _
			_, _, price, stack, left, _, _, extended = GetMerchantItemInfo(i)
		end
		if id and price and not Secret(id) and not Secret(price) and not Secret(stack) and not Secret(left) and price > 0 and not extended then
			local unit, old = math.ceil(price / math.max(1, stack or 1)), DT.DB.Vendor(id)
			-- the cheapest seller is kept; a seller's own price is brought up to date (a price only seen again writes nothing)
			if not old or unit <= old.p or old.v == npc then
				DT.DB.Put("vendor:" .. id, DT.DB.VendorText(unit, (left or -1) >= 0, npc, Plain(where)))
			end
		end
	end
	M:Touch()
end
-- (not while the module is switched off: it has no saved data then)
DT:On("MERCHANT_SHOW", function() if M.db then Merchant() end end)
DT:On("MERCHANT_UPDATE", function() if M.db then Merchant() end end)

---------------------------------------------------------------------------
-- Price lookups for the other tabs (read-only). Work with the module switched off: they then know no prices.
---------------------------------------------------------------------------

local API = {}
DawnMarket = { API = API }

-- unit price in copper, quantity listed, observedAt (server time), observer; nothing when unknown.
-- house ("H", "A", "X"): of that house, whichever is shown
function API.GetLatest(itemID, house)
	local item = (house and M.db and M:House(house) or M.items)[itemID]
	if item and item.t then return item.p, item.q, item.t, item.o end
end

-- median unit price over the last `days` days (default 7), or nil
function API.GetMedian(itemID, days)
	local item = M.items[itemID]
	if item then return (L.Median(item, days or 7, DT.Now())) end
end

-- { { day, min, median, n, q }, ... } oldest first; day = days since the epoch
function API.GetHistory(itemID)
	local item = M.items[itemID]
	return item and L.History(item) or {}
end

-- fn(itemID, unit price, quantity, observedAt, observer) for every item with a latest price
function API.Each(fn)
	for id, item in pairs(M.items) do
		if item.t then fn(id, item.p, item.q, item.t, item.o) end
	end
end

-- what a vendor asks for one, the vendor's name, where, whether the stock is limited; nothing when none is known
function API.GetVendor(itemID)
	local v = DT.DB.Vendor(itemID)
	if v then return v.p, v.v, v.z, v.l or false end
end

-- how many vendor prices are held (mine and the guild's: the store does not say whose)
function M.VendorCount()
	local n = 0
	for _ in pairs(DT.DB.Vendors()) do n = n + 1 end
	return n
end

-- the auction house the prices given here are of: its key ("H", "A", "X") and its name. At an auctioneer
-- that is the house the player stands at.
function API.GetHouse()
	local key = M.at or M.view
	if key then return key, M.HOUSE_NAMES[key] end
end

-- callback() after new prices were recorded or merged
function API.RegisterForUpdate(callback)
	M.callbacks[#M.callbacks + 1] = callback
end
