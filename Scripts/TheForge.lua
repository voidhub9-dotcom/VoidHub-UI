if getgenv().ForgeHub and getgenv().ForgeHub.Unload then pcall(getgenv().ForgeHub.Unload) end

local Players = game:GetService("Players")
local RS = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UIS = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local GuiService = game:GetService("GuiService")
local VirtualUser = game:GetService("VirtualUser")

local LP = Players.LocalPlayer
local Knit = require(RS.Shared.Packages.Knit)
local Svc = RS.Shared.Packages.Knit.Services
local DataFolder = RS.Shared.Data

local Hub = { Conns = {}, Running = true, Stats = { Rocks = 0, Kills = 0, Forged = 0, Sold = 0, Bought = 0 }, State = "Idle", Target = "-", LastError = "-" }
getgenv().ForgeHub = Hub

local function conn(c) table.insert(Hub.Conns, c) return c end
local function setState(s, t) Hub.State = s if t then Hub.Target = t end end
local function err(msg) Hub.LastError = tostring(msg) warn("[ForgeHub] " .. tostring(msg)) end

local function RF(service, name) return Svc[service].RF[name] end
local function invoke(service, name, ...)
	local args = table.pack(...)
	local ok, a, b = pcall(function() return RF(service, name):InvokeServer(table.unpack(args, 1, args.n)) end)
	if not ok then err(service .. "." .. name .. ": " .. tostring(a)) end
	return ok, a, b
end

-- Replica data (inventory, gold, potions, gamepasses)
local Replica
for _ = 1, 100 do
	local ok, c = pcall(Knit.GetController, "ToolController")
	if ok and c and c.replica then Replica = c.replica break end
	task.wait(0.1)
end
local function Data() return Replica and Replica.Data end
local function ItemTypes() return getrenv()._G.ItemTypes or {} end
local function itemKind(name) local t = ItemTypes()[name] return t and t[1] end

-- Game data tables
local OreInfo, OreNames, Rarities = {}, {}, {}
for _, o in pairs(require(DataFolder.Ore)) do
	if type(o) == "table" and o.Name and not OreInfo[o.Name] then
		OreInfo[o.Name] = o
		table.insert(OreNames, o.Name)
		Rarities[o.Rarity or "?"] = true
	end
end
table.sort(OreNames)
local RarityList = {}
for _, r in ipairs({ "Common", "Uncommon", "Rare", "Epic", "Legendary", "Mythic", "Relic", "Exotic", "Divine" }) do if Rarities[r] then table.insert(RarityList, r) end end
local RockData = require(DataFolder.Rock)
local RockNames = {}
for k in pairs(RockData) do table.insert(RockNames, k) end
table.sort(RockNames)
local PotionNames = {}
for k, v in pairs(ItemTypes()) do if type(v) == "table" and v[1] == "Potion" then table.insert(PotionNames, k) end end
table.sort(PotionNames)
local IslandNames = {}
pcall(function() for _, v in pairs(require(DataFolder.Islands).Data) do table.insert(IslandNames, v.Name) end end)

-- Character helpers
local function Char() return LP.Character end
local function Root() local c = Char() return c and c:FindFirstChild("HumanoidRootPart") end
local function Hum() local c = Char() return c and c:FindFirstChildOfClass("Humanoid") end
local function alive() local h = Hum() return h and h.Health > 0 and Root() ~= nil end
local function hpPct() local h = Hum() return h and h.MaxHealth > 0 and h.Health / h.MaxHealth * 100 or 0 end

local Flags -- set after window creation
local function F(name)
	local f = Flags and Flags[name]
	if not f then return nil end
	if f.Get then local ok, v = pcall(f.Get, f) if ok then return v end end
	return f.Value
end
local function list(name) local v = F(name) if type(v) == "table" then return v end if v == nil or v == "" then return {} end return { v } end
local function set(t) local s = {} for _, v in ipairs(t) do s[v] = true end return s end

-- Noclip during automation / movement
local noclipRefs = 0
conn(RunService.Stepped:Connect(function()
	if noclipRefs > 0 or F("Noclip") then
		local c = Char()
		if c then for _, p in ipairs(c:GetDescendants()) do if p:IsA("BasePart") and p.CanCollide then p.CanCollide = false end end end
	end
end))

-- Holding: keeps the character still at a CFrame without falling
local Hold = { cf = nil }
conn(RunService.Heartbeat:Connect(function(dt)
	local r = Root()
	if Hold.cf and r then
		-- never jump: move toward the hold point at most at travel speed (instant moves trip the server check)
		local delta = Hold.cf.Position - r.Position
		local step = (F("TweenSpeed") or 70) * dt
		if delta.Magnitude > step then
			r.CFrame = CFrame.new(r.Position + delta.Unit * step) * Hold.cf.Rotation
		else
			r.CFrame = Hold.cf
		end
		r.AssemblyLinearVelocity = Vector3.zero
		r.AssemblyAngularVelocity = Vector3.zero
	end
end))
local function hold(cf) Hold.cf = cf end
local function release() Hold.cf = nil end

-- Tween travel (instant teleports are reverted by the server; ~70 studs/s was stable in tests)
local travelId = 0
local function cancelTravel() travelId += 1 end
local function travel(cf, speed)
	local r = Root() if not r then return false end
	travelId += 1
	local my = travelId
	release()
	noclipRefs += 1
	local ok = pcall(function()
		local dist = (cf.Position - r.Position).Magnitude
		local tw = TweenService:Create(r, TweenInfo.new(math.max(dist / (speed or F("TweenSpeed") or 70), 0.05), Enum.EasingStyle.Linear), { CFrame = cf })
		tw:Play()
		while tw.PlaybackState == Enum.PlaybackState.Playing do
			if my ~= travelId or not Hub.Running or not alive() then tw:Cancel() break end
			r.AssemblyLinearVelocity = Vector3.zero
			task.wait()
		end
	end)
	noclipRefs -= 1
	return ok and my == travelId and alive()
end

local function equip(toolName)
	local c, h = Char(), Hum()
	if not c or not h then return false end
	if c:FindFirstChild(toolName) then return true end
	local t = LP.Backpack:FindFirstChild(toolName)
	if t then h:EquipTool(t) task.wait(0.25) return c:FindFirstChild(toolName) ~= nil end
	return false
end

local function closeDialogue()
	local h = LP.PlayerGui:FindFirstChild("DialogueUI")
	h = h and h:FindFirstChild("DialogueHandler")
	if h then pcall(function() local env = getsenv(h) if env and env.Close then env.Close() end end) end
end

local function nearestPlayerDist(pos)
	local best = math.huge
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= LP and p.Character and p.Character:FindFirstChild("HumanoidRootPart") then
			best = math.min(best, (p.Character.HumanoidRootPart.Position - pos).Magnitude)
		end
	end
	return best
end

-- ============================================================ Mobs
local function mobType(m) return (m.Name:gsub("%d+$", "")) end
local function isMob(m)
	if not m:GetAttribute("IsNpc") or m.Name:lower():find("dummy") then return false end
	local h = m:FindFirstChildOfClass("Humanoid")
	return h and h.Health > 0 and m:FindFirstChild("HumanoidRootPart") ~= nil
end
local function mobsNear(pos, radius)
	local out = {}
	local living = workspace:FindFirstChild("Living")
	if not living then return out end
	for _, m in ipairs(living:GetChildren()) do
		if isMob(m) and (m.HumanoidRootPart.Position - pos).Magnitude <= radius then table.insert(out, m) end
	end
	return out
end
local function mobTypeList()
	local s, out = {}, {}
	pcall(function() for k in pairs(require(DataFolder.Enemies)) do s[k] = true end end)
	if workspace:FindFirstChild("Living") then for _, m in ipairs(workspace.Living:GetChildren()) do if m:GetAttribute("IsNpc") then s[mobType(m)] = true end end end
	for k in pairs(s) do table.insert(out, k) end
	table.sort(out)
	return out
end

-- Block on the mob's ParryWindow (appears ~0.3 s before each hit)
local Blocking = false
local parryWatch = {}
local function watchParry(m, onHit)
	if parryWatch[m] then return end
	parryWatch[m] = m.DescendantAdded:Connect(function(d)
		if d.Name == "ParryWindow" then onHit(m) end
	end)
	m.AncestryChanged:Connect(function(_, p) if not p and parryWatch[m] then parryWatch[m]:Disconnect() parryWatch[m] = nil end end)
end
local function doBlock(m)
	if not F("AutoBlock") or Blocking or not alive() then return end
	if (m.HumanoidRootPart.Position - Root().Position).Magnitude > 18 then return end
	Blocking = true
	task.spawn(function()
		local prev = Char():FindFirstChildWhichIsA("Tool")
		equip("Weapon")
		invoke("ToolService", "StartBlock")
		task.wait(0.7)
		invoke("ToolService", "StopBlock")
		if prev and prev.Name ~= "Weapon" and prev.Parent then equip(prev.Name) end
		Blocking = false
	end)
end
local Dodging = false
local function doDodge(m)
	if not F("AutoDodge") or Dodging or not alive() or not Hold.cf then return end
	if (m.HumanoidRootPart.Position - Root().Position).Magnitude > 18 then return end
	Dodging = true
	task.spawn(function()
		local base = Hold.cf
		hold(base + Vector3.new(0, 14, 0))
		task.wait(0.8)
		if Hold.cf then hold(base) end
		Dodging = false
	end)
end
local function onParry(m) doBlock(m) doDodge(m) end

local function attack(heavy)
	if Blocking then return end
	if not equip("Weapon") then return end
	invoke("ToolService", "ToolActivated", "Weapon", heavy or nil)
end

local function mobCFrame(m)
	local mr = m.HumanoidRootPart
	local mode, dist, h = F("MobPosition") or "Below", F("MobDistance") or 6, F("MobHeight") or 0
	local p
	if mode == "Behind" then p = (mr.CFrame * CFrame.new(0, h, dist)).Position
	elseif mode == "Front" then p = (mr.CFrame * CFrame.new(0, h, -dist)).Position
	elseif mode == "Above" then p = mr.Position + Vector3.new(0, dist + h, 0)
	else p = mr.Position - Vector3.new(0, dist - h, 0) end
	local look = mr.Position
	if (look - p).Magnitude < 0.1 then look += Vector3.new(0.01, 0, 0) end
	return CFrame.lookAt(p, look)
end

local function camLock(target)
	local cam = workspace.CurrentCamera
	if target and cam then cam.CFrame = CFrame.lookAt(cam.CFrame.Position, target) end
end

-- Kill one mob, holding a position relative to it
local function fightMob(m, timeout)
	if not isMob(m) then return end
	watchParry(m, onParry)
	setState("Fighting", m.Name)
	if not travel(mobCFrame(m)) then return end
	local t0 = tick()
	while Hub.Running and isMob(m) and alive() and tick() - t0 < (timeout or 30) do
		if Hub.Paused then break end
		if F("RetreatEnabled") and hpPct() < (F("RetreatAt") or 35) then break end
		if not Dodging then hold(mobCFrame(m)) end
		if F("CamLockMob") then camLock(m.HumanoidRootPart.Position) end
		attack(F("HeavyAttacks"))
		task.wait(0.05)
	end
	if not isMob(m) then Hub.Stats.Kills += 1 end
	release()
end

-- ============================================================ Rocks
local function rockAlive(m)
	return m.Parent and m:FindFirstChild("Hitbox") and (m:GetAttribute("Health") or 0) > 0 and not m:GetAttribute("IsBroken")
end
local function revealedOres(m)
	local out = {}
	for _, c in ipairs(m:GetChildren()) do if c.Name == "Ore" and c:GetAttribute("Ore") then table.insert(out, c:GetAttribute("Ore")) end end
	return out
end
local function possibleOres(name)
	local d = RockData[name]
	local out = {}
	if d and d.Ores then for _, o in pairs(d.Ores) do table.insert(out, type(o) == "table" and (o.Name or o[1]) or o) end end
	return out
end
local badRock = {}
local badZone, zoneFails = {}, {}
local function zoneOf(m) local z = m.Parent and m.Parent.Parent return z and z.Name end
local function failZone(m, why)
	local z = zoneOf(m)
	if not z then return end
	zoneFails[z] = (zoneFails[z] or 0) + 1
	if zoneFails[z] >= 2 then
		badZone[z] = tick() + 300
		zoneFails[z] = 0
		err(("Avoiding zone %s for 5 min (%s)"):format(z, why))
	end
end
-- Money mode: expected ore multiplier per rock (average over its drop table x average ore count) divided by HP + 100 for travel time
local moneyRank
local function moneyScores()
	if moneyRank then return moneyRank end
	moneyRank = {}
	for name, d in pairs(RockData) do
		if type(d) == "table" and d.Health and d.Ores then
			local tot, cnt = 0, 0
			for _, o in ipairs(possibleOres(name)) do local info = OreInfo[o] if info then tot += info.Multiplier or 0 cnt += 1 end end
			local sc = d.SpawnCountRange
			local avg = type(sc) == "table" and (((sc.Min or sc[1] or 1) + (sc.Max or sc[2] or 1)) / 2) or 1
			moneyRank[name] = cnt > 0 and (tot / cnt) * avg / (d.Health + 100) or 0
		end
	end
	return moneyRank
end

local function rockOk(m, zoneSet, typeSet, neverSet, oreSet)
	if not rockAlive(m) or badRock[m] and badRock[m] > tick() then return false end
	local zn = zoneOf(m)
	if zn and badZone[zn] and badZone[zn] > tick() then return false end
	if next(typeSet) and not typeSet[m.Name] then return false end
	if neverSet[m.Name] then return false end
	local zone = m.Parent and m.Parent.Parent
	if next(zoneSet) and not (zone and zoneSet[zone.Name]) then return false end
	if next(oreSet) then
		local rev = revealedOres(m)
		if #rev > 0 then
			local hit = false for _, o in ipairs(rev) do if oreSet[o] then hit = true end end
			if not hit and F("SkipRevealedMismatch") then return false end
		end
		if F("SkipWithoutOre") then
			local hit = false for _, o in ipairs(possibleOres(m.Name)) do if oreSet[o] then hit = true end end
			if not hit then return false end
		end
	end
	local pos = m.Hitbox.Position
	if F("SkipOthersRocks") then
		local who, when = m:GetAttribute("LastHitPlayer"), m:GetAttribute("LastHitTime")
		if who and who ~= LP.Name and when and workspace:GetServerTimeNow() - when < 8 then return false end
	end
	if F("AvoidPlayers") and nearestPlayerDist(pos) < (F("PlayerDistance") or 30) then return false end
	if F("AvoidMobRocks") and #mobsNear(pos, F("MobAvoidRadius") or 25) > 0 then return false end
	return true
end

local function pickRock()
	local r = Root() if not r then return end
	local folder = workspace:FindFirstChild("Rocks") if not folder then return end
	local zoneSet, typeSet, neverSet, oreSet = set(list("MineZones")), set(list("RockTypes")), set(list("NeverMine")), set(list("OreFilter"))
	if Hub.QuestRocks then zoneSet, typeSet, neverSet, oreSet = {}, Hub.QuestRocks, {}, {} end
	local prio = {}
	for i, n in ipairs(F("RockPriority") or {}) do prio[n] = i end
	local range = Hub.QuestRocks and 1e6 or F("SearchRange") or 2000
	local best, bestScore
	for _, zone in ipairs(folder:GetChildren()) do
		for _, sp in ipairs(zone:GetChildren()) do
			for _, m in ipairs(sp:GetChildren()) do
				if m:IsA("Model") and m:GetAttribute("Health") and rockOk(m, zoneSet, typeSet, neverSet, oreSet) then
					local d = (m.Hitbox.Position - r.Position).Magnitude
					if d <= range then
						local score = (prio[m.Name] or 999) * 100000 + d
						if F("MoneyMode") and not Hub.QuestRocks then score = -(moneyScores()[m.Name] or 0) * 1e6 + d end
						if not bestScore or score < bestScore then best, bestScore = m, score end
					end
				end
			end
		end
	end
	return best
end

local function mineCFrame(m)
	local hb = m.Hitbox
	local gap = F("RockGap") or 2.5
	local mode = F("MinePosition") or "Side"
	local p
	if mode == "Above" then p = hb.Position + Vector3.new(0, hb.Size.Y / 2 + math.min(gap, 3.5), 0)
	elseif mode == "Below" then p = hb.Position - Vector3.new(0, hb.Size.Y / 2 + gap, 0)
	else
		local r = Root()
		local dir = r and (r.Position - hb.Position) * Vector3.new(1, 0, 1) or Vector3.new(0, 0, 1)
		if dir.Magnitude < 0.1 then dir = Vector3.new(0, 0, 1) end
		p = hb.Position + dir.Unit * (math.max(hb.Size.X, hb.Size.Z) / 2 + gap) + Vector3.new(0, F("MineHeight") or 0, 0)
	end
	local look = Vector3.new(hb.Position.X, mode == "Side" and p.Y or hb.Position.Y, hb.Position.Z)
	if mode ~= "Side" then look += Vector3.new(0.01, 0, 0) end
	return CFrame.lookAt(p, look)
end

local function mineRock(m)
	setState("Mining", m.Name)
	local cf = mineCFrame(m)
	if not travel(cf) then return end
	task.wait(0.4)
	local r0 = Root()
	if r0 and (r0.Position - cf.Position).Magnitude > 15 then
		-- the server pushed us back: this rock is behind a locked door or region
		badRock[m] = tick() + 600
		failZone(m, "rubber-banded")
		return
	end
	hold(cf)
	local t0, lastHp, stuck = tick(), m:GetAttribute("Health"), 0
	while Hub.Running and (F("AutoMine") or Hub.QuestRocks) and rockAlive(m) and alive() and tick() - t0 < 40 do
		if Hub.Paused or F("RetreatEnabled") and hpPct() < (F("RetreatAt") or 35) then break end
		if F("FightBack") then
			local mobs = mobsNear(Root().Position, F("FightRange") or 15)
			for _, mob in ipairs(mobs) do watchParry(mob, onParry) end
			if #mobs > 0 then
				fightMob(mobs[1], 20)
				if not rockAlive(m) then break end
				if not travel(cf) then break end
			end
		end
		if not Dodging then hold(cf) end
		if F("CamLockRock") then camLock(m.Hitbox.Position) end
		if not Blocking then
			if equip("Pickaxe") then invoke("ToolService", "ToolActivated", "Pickaxe") end
		end
		local hp = m:GetAttribute("Health")
		if hp == lastHp then stuck += 1 else stuck, lastHp = 0, hp end
		if F("SkipHard") and stuck >= 6 then badRock[m] = tick() + 120 failZone(m, "no damage") err("Skipped rock (no damage): " .. m.Name) break end
		task.wait(F("SwingDelay") or 0.1)
	end
	if not rockAlive(m) and m:GetAttribute("LastHitPlayer") == LP.Name then Hub.Stats.Rocks += 1 end
	release()
end

-- ============================================================ Inventory / selling
local function invCount(name)
	local d = Data() if not d then return 0 end
	local v = d.Inventory[name]
	if type(v) == "number" then return v end
	for _, m in ipairs(d.Inventory.Misc or {}) do if m.Name == name then return m.Quantity or 1 end end
	return 0
end
local function oreTotal()
	local d = Data() if not d then return 0 end
	local n = 0
	for k, v in pairs(d.Inventory) do if type(v) == "number" and itemKind(k) == "Ore" then n += v end end
	return n
end
local function bagCapacity()
	local d = Data() if not d then return 0 end
	local c = 100 + (d.Level or 0) * 2
	if d.Gamepasses and d.Gamepasses.DoubleStorage then c *= 2 end
	return c
end

local function buildBasket()
	local d = Data() if not d then return {}, 0 end
	local oreSel, rarSel, never = set(list("SellOres")), set(list("SellRarities")), set(list("NeverSell"))
	local keep = F("KeepAmount") or 0
	local basket, count = {}, 0
	for k, v in pairs(d.Inventory) do
		if type(v) == "number" and v > 0 and itemKind(k) == "Ore" and not never[k] then
			local info = OreInfo[k]
			if oreSel[k] or (info and rarSel[info.Rarity]) then
				local n = v - keep
				if n > 0 then basket[k] = n count += n end
			end
		end
	end
	if F("SellRunes") then
		local tiers, kinds = set(list("RuneTiers")), set(list("RuneKinds"))
		local favs = d.Favorites or {}
		for _, m in ipairs(d.Inventory.Misc or {}) do
			if m.GUID and m.Id and itemKind(m.Id) == "Rune" and not favs[m.GUID] then
				local kind, tier = m.Id:match("^(.-)_(T%d+)$")
				if (not next(tiers) or tiers[tier]) and (not next(kinds) or kinds[kind]) then basket[m.GUID] = 1 count += 1 end
			end
		end
	end
	return basket, count
end

local function sellNow()
	local basket, count = buildBasket()
	if count == 0 then return false, "Nothing to sell" end
	local d = Data()
	local g0 = d and d.Gold or 0
	setState("Selling", count .. " items")
	if d and d.Gamepasses and d.Gamepasses.SellAnywhere then
		invoke("InventoryService", "SellAnywhere", basket)
	else
		local cey = workspace.Proximity:FindFirstChild("Greedy Cey")
		if not cey then return false, "Greedy Cey is not on this island" end
		local back = Root() and Root().CFrame
		if not travel(cey:GetPivot() * CFrame.new(0, 0, -5)) then return false, "Travel interrupted" end
		task.wait(0.3)
		invoke("ProximityService", "ForceDialogue", cey, "SellConfirmMisc")
		task.wait(0.3)
		invoke("DialogueService", "RunCommand", "SellConfirm", { Basket = basket })
		task.wait(0.5)
		closeDialogue()
		if F("ReturnAfterSell") and back then travel(back) end
	end
	task.wait(0.5)
	local gained = (Data() and Data().Gold or 0) - g0
	if gained > 0 then Hub.Stats.Sold += count end
	return gained > 0, ("+%d gold for %d items"):format(math.floor(gained), count)
end

-- Gear (weapons / armor): sold to Marbles, basket {[GUID] = true}
local function equippedGUIDs()
	local t = {}
	local d = Data()
	if d then for _, e in pairs(d.Equipped or {}) do if type(e) == "table" and e.GUID then t[e.GUID] = true end end end
	return t
end
local function buildGearBasket()
	local d = Data() if not d then return {}, 0 end
	local kinds = set(list("GearKinds"))
	local maxQ = F("GearMaxQuality") or 50
	local eq, favs = equippedGUIDs(), d.Favorites or {}
	local basket, n = {}, 0
	for _, e in ipairs(d.Inventory.Equipments or {}) do
		local kind = itemKind(e.Type)
		if e.GUID and e.Type and e.Quality and (kind == "Weapon" or kind == "Armor") and not eq[e.GUID] and not favs[e.GUID] and e.Quality <= maxQ and (not next(kinds) or kinds[kind]) then
			if not (F("GearKeepRuned") and e.Runes and next(e.Runes)) and (e.Upgrade or 0) <= (F("GearMaxUpgrade") or 0) then
				basket[e.GUID] = true n += 1
			end
		end
	end
	return basket, n
end
local function sellGear()
	local basket, n = buildGearBasket()
	if n == 0 then return false, "No gear matches" end
	local d = Data()
	local g0 = d.Gold
	setState("Selling gear", n .. " items")
	if d.Gamepasses and d.Gamepasses.SellAnywhere then
		invoke("InventoryService", "SellAnywhere", basket, true)
	else
		local npc = workspace.Proximity:FindFirstChild("Marbles")
		if not npc then return false, "Marbles is not on this island" end
		local back = Root() and Root().CFrame
		if not travel(npc:GetPivot() * CFrame.new(0, 0, -5)) then return false, "Travel interrupted" end
		task.wait(0.3)
		invoke("ProximityService", "ForceDialogue", npc, "SellConfirm")
		task.wait(0.3)
		invoke("DialogueService", "RunCommand", "SellConfirm", { Basket = basket })
		task.wait(0.5)
		closeDialogue()
		if F("ReturnAfterSell") and back then travel(back) end
	end
	task.wait(0.5)
	local gained = (Data().Gold or 0) - g0
	return gained > 0, ("+%d gold for %d gear"):format(math.floor(gained), n)
end

local function buildGolemBasket()
	local d = Data() if not d then return {}, 0 end
	local maxQ = F("GolemMaxQuality") or 80
	local favs = d.Favorites or {}
	local basket, n = {}, 0
	for _, g in ipairs(d.Golems or {}) do
		if g.GUID and (g.Quality or 0) <= maxQ and not favs[g.GUID] then
			table.insert(basket, g.GUID) n += 1
		end
	end
	return basket, n
end
local function recycleGolems()
	local basket, n = buildGolemBasket()
	if n == 0 then return false, "No golems match" end
	local ok, err = pcall(function() Knit.GetService("GolemService"):RecycleMany(basket):await() end)
	if not ok then return false, tostring(err) end
	return true, ("Recycled %d golems"):format(n)
end
local lastSell = 0
local function sellDue()
	if not F("AutoSell") then return false end
	local _, count = buildBasket()
	if count == 0 then return false end
	if F("SellMode") == "Interval" then return tick() - lastSell >= (F("SellInterval") or 300) end
	if F("SellMode") == "Bag full" then return oreTotal() >= bagCapacity() * 0.95 end
	return oreTotal() >= (F("SellThreshold") or 100)
end

-- ============================================================ Shop
local function buyItem(name, qty)
	local p = workspace.Proximity:FindFirstChild(name)
	if not p then return false, name .. " is not sold here" end
	local prompt = p:FindFirstChildWhichIsA("ProximityPrompt", true)
	setState("Buying", name)
	if not travel(CFrame.new(p:GetPivot().Position + Vector3.new(0, 2, 5))) then return false, "Travel interrupted" end
	task.wait(0.3)
	if prompt then pcall(fireproximityprompt, prompt) end
	task.wait(0.6)
	local before = invCount(name)
	local ok, res = invoke("ProximityService", "Purchase", name, qty)
	pcall(function() Knit.GetController("ProximityController").PurchaseModule:CloseUI() end)
	task.wait(0.5)
	local got = invCount(name) - before
	if got > 0 then Hub.Stats.Bought += got end
	if type(res) == "table" and res.Success == false then return false, tostring(res.WarnMessage) end
	return got > 0, ("Bought %d %s"):format(got, name)
end

local lastBuyCheck = 0
local function buyStep()
	if not F("AutoBuy") or tick() - lastBuyCheck < 10 then return false end
	lastBuyCheck = tick()
	local target = F("TargetStock") or 5
	for _, name in ipairs(list("BuyItems")) do
		local have = invCount(name)
		if have < target and workspace.Proximity:FindFirstChild(name) then
			buyItem(name, math.min(target - have, F("BuyMax") or 10))
			return true
		end
	end
	return false
end

-- ============================================================ Potions
local function usePotion(name)
	if invCount(name) <= 0 then return false end
	local prev = Char() and Char():FindFirstChildWhichIsA("Tool")
	if not LP.Backpack:FindFirstChild(name) and not Char():FindFirstChild(name) then
		invoke("CharacterService", "EquipMisc", name)
		task.wait(0.5)
	end
	if not equip(name) then return false end
	invoke("ToolService", "ToolActivated", name)
	task.wait(0.4)
	if prev and prev.Parent and prev.Name ~= name then equip(prev.Name) end
	return true
end
local lastPotion = 0
local function potionStep()
	if tick() - lastPotion < 2 then return end
	lastPotion = tick()
	local d = Data() if not d then return end
	if F("AutoPotions") then
		for _, name in ipairs(list("PotionList")) do
			if not tostring(name):find("Health") and not d.Potions[name] and invCount(name) > 0 then usePotion(name) end
		end
	end
	if F("AutoHealthPotion") and hpPct() < (F("HealthPotionAt") or 40) then
		for _, name in ipairs({ "HealthPotion3", "HealthPotion2", "HealthPotion1" }) do
			if invCount(name) > 0 then usePotion(name) break end
		end
	end
end

-- ============================================================ Forge
local FC = Knit.GetController("ForgeController")
local ForgeMods = RS.Controllers.ForgeController
local Mini = { Melt = require(ForgeMods.MeltMinigame), Pour = require(ForgeMods.PourMinigame), Hammer = require(ForgeMods.HammerMinigame), Golem = require(ForgeMods.GolemMinigame) }
local MiniOrig = { Melt = Mini.Melt.Start, Pour = Mini.Pour.Start, Note = Mini.Hammer.CreateNote, Mould = Mini.Golem.Mould, Awaken = Mini.Golem.Awaken }
-- Golem Build grades each strike through a local "timingNote" upvalue; accuracy is computed client-side
local golemNoteIdx
pcall(function()
	for i, v in ipairs(debug.getupvalues(Mini.Golem.Build)) do
		if type(v) == "function" then
			local ok, info = pcall(debug.getinfo, v)
			if ok and info and info.name == "timingNote" then golemNoteIdx = i MiniOrig.GolemNote = v end
		end
	end
end)

local function waitUntil(t) while workspace:GetServerTimeNow() < t do task.wait() end end
local function setPerfect(on)
	if on then
		Mini.Melt.Start = function(_, data) waitUntil(data.StartTime + data.RequiredTime + 0.05) return workspace:GetServerTimeNow() end
		Mini.Pour.Start = function(_, data) waitUntil(data.StartTime + data.RequiredTime + 0.05) return workspace:GetServerTimeNow() end
		Mini.Hammer.CreateNote = function(_, data) task.wait(data.Lifetime * 25 / 44) end
		Mini.Golem.Mould = function() task.wait(3) return 1 end
		Mini.Golem.Awaken = function() task.wait(0.3) end
		if golemNoteIdx then pcall(debug.setupvalue, Mini.Golem.Build, golemNoteIdx, function(_, life) task.wait(life * 25 / 44) return "Perfect" end) end
	else
		Mini.Melt.Start, Mini.Pour.Start, Mini.Hammer.CreateNote, Mini.Golem.Mould, Mini.Golem.Awaken = MiniOrig.Melt, MiniOrig.Pour, MiniOrig.Note, MiniOrig.Mould, MiniOrig.Awaken
		if golemNoteIdx then pcall(debug.setupvalue, Mini.Golem.Build, golemNoteIdx, MiniOrig.GolemNote) end
	end
end

local function forgeRecipe()
	local ores, total = {}, 0
	for i = 1, 4 do
		local o = F("ForgeOre" .. i)
		local q = F("ForgeQty" .. i) or 0
		if o and o ~= "" and o ~= "None" and q > 0 then ores[o] = (ores[o] or 0) + q total += q end
	end
	return ores, total
end
local function recipeReady()
	local ores, total = forgeRecipe()
	local minOres = F("ForgeType") == "Golem" and 10 or 3
	if total < minOres then return false, ("Need at least %d ores"):format(minOres) end
	if not Hub.BagInfo or tick() - Hub.BagInfo.t > 5 then
		local okInfo, res = pcall(function() return RF("StatusService", "GetPlayerEquipmentInfo"):InvokeServer() end)
		Hub.BagInfo = { t = tick(), ok = okInfo, info = res }
	end
	local okInfo, info = Hub.BagInfo.ok, Hub.BagInfo.info
	if F("ForgeType") ~= "Golem" and okInfo and type(info) == "table" and info.Count and info.Capacity and info.Count >= info.Capacity then
		return false, ("Equipment bag full (%d/%d)"):format(info.Count, info.Capacity)
	end
	for o, q in pairs(ores) do if invCount(o) < q then return false, ("Missing %s (%d/%d)"):format(o, invCount(o), q) end end
	return true
end

local function cancelForge()
	pcall(function() if FC.ForgeActive then FC:EndForge() end end)
end

local function forgeOnce()
	local ok, why = recipeReady()
	if not ok then return false, why end
	local forge = workspace.Proximity:FindFirstChild("Forge")
	if not forge then return false, "No forge on this island" end
	setState("Forging", F("ForgeType") or "Weapon")
	if not travel(CFrame.new(forge.Position + Vector3.new(0, 0, 6))) then return false, "Travel interrupted" end
	setPerfect(true)
	local isGolem = F("ForgeType") == "Golem"
	local function made() local d = Data() return d and (isGolem and #(d.Golems or {}) or #d.Inventory.Equipments) or 0 end
	local eq0 = made()
	invoke("ProximityService", "Forge", forge)
	local t0 = tick()
	while FC.Sequence ~= "OreSelect" and tick() - t0 < 6 do task.wait(0.1) end
	if FC.Sequence ~= "OreSelect" then cancelForge() return false, "Forge did not open" end
	task.wait(2) -- the forge UI opens ~0.4 s after OreSelect and resets state; melting earlier double-fires Melt and burns the ores
	local ores = forgeRecipe()
	FC.Ores = ores
	FC.ItemType = F("ForgeType") or "Weapon"
	pcall(function()
		local ui = Knit.GetController("UIController").Modules.Forge
		if F("FastForge") and Data().Gamepasses.FastForge then ui:ChangeFastForge(true) end
	end)
	task.spawn(function() FC:ChangeSequence("Melt") end)
	local clicked = false
	t0 = tick()
	while Hub.Running and tick() - t0 < 150 do
		if FC.Sequence == "Hammer" then
			local mold, t1 = nil, tick()
			while not mold and tick() - t1 < 3 and FC.Sequence == "Hammer" do
				for _, v in ipairs(workspace.Debris:GetChildren()) do
					if v:IsA("Model") and v:FindFirstChild("ClickDetector") then mold = v break end
				end
				if not mold then task.wait(0.1) end
			end
			if mold then
				local cd = mold:FindFirstChild("ClickDetector")
				if cd then for _ = 1, 3 do pcall(fireclickdetector, cd) task.wait(0.35) end end
			end
			clicked = true
			task.wait(0.5)
		end
		if FC.Sequence == "Water" and F("ForgeType") == "Golem" then
			local forgeGui = LP.PlayerGui:FindFirstChild("Forge")
			local hmGui = forgeGui and forgeGui:FindFirstChild("HammerMinigame")
			if hmGui then
				local btn, t1 = nil, tick()
				while not btn and tick() - t1 < 5 and FC.Sequence == "Water" do
					btn = hmGui:FindFirstChild("Frame")
					if not btn then task.wait(0.1) end
				end
				if btn then pcall(firesignal, btn.MouseButton1Click) task.wait(0.2) end
			end
		end
		if FC.Sequence == "Showcase" then task.wait(F("ForgeType") == "Golem" and 4 or 2.5) break end
		if FC.Sequence == "OreSelect" and tick() - t0 > 15 then break end
		if Hub.ForgeCancel then break end
		task.wait(0.1)
	end
	Hub.ForgeCancel = false
	cancelForge()
	if not F("PerfectForge") then setPerfect(false) end
	task.wait(1)
	if made() > eq0 then
		Hub.Stats.Forged += 1
		local list_ = isGolem and Data().Golems or Data().Inventory.Equipments
		local e = list_[#list_]
		if isGolem then return true, ("%s golem (%s), quality %.1f"):format(tostring(e.Ore), tostring(e.Rarity), e.Quality or 0), e end
		return true, ("%s, quality %.1f"):format(tostring(e.Type), e.Quality or 0), e
	end
	return false, "Forge ended without a new item"
end

-- ============================================================ Webhook
local function webhook(title, fields, color)
	local url = F("WebhookURL")
	if not url or url == "" then return false end
	local req = request or http_request or (syn and syn.request)
	if not req then return false end
	local c = F("WebhookColor") or Color3.fromRGB(230, 230, 230)
	local body = HttpService:JSONEncode({ embeds = { {
		title = title,
		color = math.floor(c.R * 255) * 65536 + math.floor(c.G * 255) * 256 + math.floor(c.B * 255),
		fields = fields,
		footer = { text = "The Forge hub" },
		timestamp = DateTime.now():ToIsoDate(),
	} } })
	local ok, res = pcall(req, { Url = url, Method = "POST", Headers = { ["Content-Type"] = "application/json" }, Body = body })
	return ok and res and (res.StatusCode == 204 or res.StatusCode == 200)
end

local lastInv = {}
local function snapshotOres()
	local d = Data() local t = {}
	if d then for k, v in pairs(d.Inventory) do if type(v) == "number" then t[k] = v end end end
	return t
end
lastInv = snapshotOres()
local function webhookStep()
	local now = snapshotOres()
	if F("WebhookOres") then
		local watch = set(list("WebhookOreList"))
		for k, v in pairs(now) do
			local gain = v - (lastInv[k] or 0)
			if gain > 0 and watch[k] then
				local info = OreInfo[k] or {}
				webhook("Ore found: " .. k, {
					{ name = "Amount", value = "+" .. gain .. " (total " .. v .. ")", inline = true },
					{ name = "Rarity", value = tostring(info.Rarity or "?"), inline = true },
					{ name = "Chance", value = info.Chance and ("1 in " .. tostring(info.Chance)) or "?", inline = true },
					{ name = "Player", value = F("WebhookHideName") and "hidden" or LP.Name, inline = true },
				})
			end
		end
	end
	lastInv = now
end

-- ============================================================ Staff
local function isStaff(p)
	local ok, rank = pcall(function() return p:GetRankInGroup(35489258) end)
	return ok and rank and rank >= 35 and rank ~= 64
end
local function staffInServer()
	for _, p in ipairs(Players:GetPlayers()) do if p ~= LP and isStaff(p) then return p end end
end

-- ============================================================ Mastery
local MasteryStatic
pcall(function()
	MasteryStatic = require(RS.Shared.Data:FindFirstChild("WeaponMastery") or RS.Shared.Data:FindFirstChild("Mastery"))
end)
local WeaponSkills
pcall(function() WeaponSkills = require(RS.Shared.Data.WeaponSkills) end)
local function masteryScrollCount(name)
	local d = Data() if not d then return 0 end
	local misc = d.Inventory and d.Inventory.Misc or {}
	for _, item in pairs(misc) do
		if type(item) == "table" and item.Name == name then return item.Quantity or 0 end
	end
	return 0
end
local function equippedMasteryType()
	local d = Data() if not d then return nil end
	local eq = d.Equipped and d.Equipped.Weapon if not eq then return nil end
	local it = ItemTypes()
	local td = it[eq.Type]
	return td and td[2]
end
local function masteryTypeList(all)
	local d = Data() if not d then return {} end
	local mastery = d.WeaponMastery if not mastery then return {} end
	if not all then
		local t = equippedMasteryType()
		return t and { t } or {}
	end
	local types = {}
	for typeName in pairs(mastery.Types) do table.insert(types, typeName) end
	return types
end
local function claimMasteryMilestones()
	local d = Data() if not d then return end
	local mastery = d.WeaponMastery if not mastery then return end
	local MSvc = Knit.GetService("MasteryService")
	local thresholds = MasteryStatic and MasteryStatic.Thresholds or {}
	for typeName, typeData in pairs(mastery.Types) do
		local xp = typeData.XP or 0
		local claimed = typeData.Claimed or 0
		local maxClaim = 0
		for i, threshold in ipairs(thresholds) do
			if xp >= threshold then maxClaim = i end
		end
		for i = claimed + 1, maxClaim do
			pcall(function() MSvc:Claim(typeName, i):await() end)
			task.wait(0.3)
		end
	end
end
local function useMasteryScrolls()
	if masteryScrollCount("MasteryScroll") == 0 then return end
	local MSvc = Knit.GetService("MasteryService")
	local all = F("ScrollWeapon") ~= "Equipped"
	for _, typeName in ipairs(masteryTypeList(all)) do
		if masteryScrollCount("MasteryScroll") == 0 then break end
		pcall(function() MSvc:UseScroll(typeName, 1):await() end)
		task.wait(0.3)
	end
end
local function useDoubleXPScroll()
	if masteryScrollCount("MasteryDoubleScroll") == 0 then return end
	local MSvc = Knit.GetService("MasteryService")
	pcall(function() MSvc:UseDouble():await() end)
end
local function upgradeMasterySkills()
	local d = Data() if not d then return end
	if F("KeepMasteryGold") then
		local limit = F("MasteryGoldLimit") or 100000
		if (d.Gold or 0) <= limit then return end
	end
	if not WeaponSkills then return end
	local MSvc = Knit.GetService("MasteryService")
	local optionMap = { Passive = 1, Cooldown = 2, Special = 3 }
	local optionIdx = optionMap[F("MasterySkillType") or "Passive"] or 1
	local all = F("ScrollWeapon") ~= "Equipped"
	for _, typeName in ipairs(masteryTypeList(all)) do
		local skills = WeaponSkills.Get(typeName)
		if skills then
			for _, skill in ipairs(skills) do
				pcall(function() MSvc:UpgradeSkill(typeName, skill.Id, optionIdx):await() end)
				task.wait(0.3)
			end
		end
	end
end

-- ============================================================ Raid Shop
local function raidShopRevealAll()
	local RSvc = Knit.GetService("RaidShopService")
	local d = Data() if not d then return end
	local shop = d.RaidShop or {}
	for slotId, slot in pairs(shop) do
		if not slot.Revealed then
			pcall(function() RSvc:Reveal(slotId):await() end)
			task.wait(0.3)
		end
	end
end
local function raidShopBuyAll()
	local RSvc = Knit.GetService("RaidShopService")
	local d = Data() if not d then return end
	local shop = d.RaidShop or {}
	for slotId, slot in pairs(shop) do
		if slot.Revealed and not slot.Bought then
			pcall(function() RSvc:Buy(slotId):await() end)
			task.wait(0.3)
		end
	end
end
local function raidShopBuyRecipes()
	local RSvc = Knit.GetService("RaidShopService")
	local d = Data() if not d then return end
	local recipes = d.RaidShopRecipes or {}
	for recipeId, bought in pairs(recipes) do
		if not bought then
			pcall(function() RSvc:BuyRecipe(recipeId):await() end)
			task.wait(0.3)
		end
	end
end

-- ============================================================ Weapon Skills
local function weaponSkillStep()
	if not alive() then return end
	local now = workspace:GetServerTimeNow()
	local WSvc = Knit.GetService("WeaponSkillService")
	if F("AutoSkillZ") then
		local ready = LP:GetAttribute("SkillReadyAt_A") or 0
		if now >= ready then pcall(function() WSvc:Begin("A"):await() WSvc:Release("A"):await() end) end
	end
	if F("AutoSkillX") then
		local ready = LP:GetAttribute("SkillReadyAt_B") or 0
		if now >= ready then pcall(function() WSvc:Begin("B"):await() WSvc:Release("B"):await() end) end
	end
end

local function raidShopReroll()
	local RSvc = Knit.GetService("RaidShopService")
	pcall(function() RSvc:Reroll():await() end)
end

-- ============================================================ Brain
local function retreatStep()
	if not (F("RetreatEnabled") and hpPct() < (F("RetreatAt") or 35)) then return false end
	setState("Retreating", "HP " .. math.floor(hpPct()) .. "%")
	local r = Root()
	local spot = CFrame.new(r.Position + Vector3.new(0, F("RetreatHeight") or 60, 0))
	travel(spot)
	hold(spot)
	while Hub.Running and alive() and hpPct() < (F("ResumeAt") or 80) do task.wait(0.5) end
	release()
	return true
end

local function mobFarmStep()
	local r = Root() if not r then return false end
	local types = Hub.QuestMob and { [Hub.QuestMob] = true } or set(list("MobTypes"))
	local best, bd
	for _, m in ipairs(workspace.Living:GetChildren()) do
		if isMob(m) and (not next(types) or types[mobType(m)]) then
			local d = (m.HumanoidRootPart.Position - r.Position).Magnitude
			if d <= (Hub.QuestMob and 1e6 or F("FarmRange") or 500) and (not F("MobAvoidPlayers") or nearestPlayerDist(m.HumanoidRootPart.Position) > (F("MobPlayerDist") or 30)) then
				if not bd or d < bd then best, bd = m, d end
			end
		end
	end
	if not best then setState("Waiting for mobs", "-") return false end
	fightMob(best, 60)
	return true
end

-- ============================================================ Quests
local CaveData = require(DataFolder.Cave)
local EnemyData = require(DataFolder.Enemies)
local IslandByIndex = {}
pcall(function() for i, v in pairs(require(DataFolder.Islands).Data) do IslandByIndex[i] = v.Name end end)
local function currentIsland() return Data() and Data().CurrentIsland end
local function rockIsland(rockName)
	for zone, v in pairs(CaveData) do
		if type(v) == "table" and v.Rocks then
			for _, r in pairs(v.Rocks) do
				if r.Name == rockName then local n = tonumber(tostring(zone):match("^Island(%d+)")) return n and IslandByIndex[n] end
			end
		end
	end
end
local function rocksDropping(ore)
	local t = {}
	for name, d in pairs(RockData) do for _, o in ipairs(possibleOres(name)) do if o == ore then t[name] = true end end end
	return t
end
local function questDone(q)
	for _, p in pairs(q.Progress or {}) do if (p.currentProgress or 0) < (p.requiredAmount or 1) then return false end end
	return true
end
local function compact(s) return tostring(s):lower():gsub("[%s%p]", "") end

-- quest name -> dialogue folder, tree, NPC and its Finish commands (scanned from the dialogue modules)
local turnInCache = {}
local function turnInInfo(questName)
	if turnInCache[questName] ~= nil then return turnInCache[questName] end
	local prefix = questName:match("^(.-)Quest") or questName
	local folder = RS.Dialogues:FindFirstChild(prefix)
	local info = false
	if folder then
		local tree
		for _, c in ipairs(folder:GetChildren()) do if c:GetAttribute("NodeTree") or c:IsA("Configuration") then tree = c.Name break end end
		local cmds = {}
		for _, m in ipairs(folder:GetDescendants()) do
			if m:IsA("ModuleScript") then
				local ok, src = pcall(decompile, m)
				if ok and type(src) == "string" then for c in src:gmatch('RunCommand%("([%w_]+)"') do if c:find("Finish") then cmds[c] = true end end end
			end
		end
		local npc
		local want = compact(prefix)
		for _, p in ipairs(workspace.Proximity:GetChildren()) do if compact(p.Name) == want then npc = p end end
		if not npc then for _, p in ipairs(workspace.Proximity:GetChildren()) do if compact(p.Name):gsub("%d", "") == want:gsub("%d", "") then npc = p end end end
		local list_ = {}
		local suffix = questName:match("Quest(%w*)$") or ""
		for c in pairs(cmds) do if suffix ~= "" and c:sub(-#suffix) == suffix then table.insert(list_, 1, c) else table.insert(list_, c) end end
		info = { folder = folder.Name, tree = tree, npc = npc, cmds = list_ }
	end
	turnInCache[questName] = info
	return info
end

local function talkTo(npc, tree)
	if not npc then return false end
	if not travel(npc:GetPivot() * CFrame.new(0, 0, -5)) then return false end
	task.wait(0.3)
	if tree then invoke("ProximityService", "ForceDialogue", npc, tree) else invoke("ProximityService", "Dialogue", npc) end
	task.wait(0.5)
	return true
end

local function turnIn(name)
	local info = turnInInfo(name)
	if not info or not info.npc then return false, "No turn-in NPC found for " .. name end
	setState("Turning in", name)
	if not talkTo(info.npc, info.tree) then return false, "Travel interrupted" end
	for _, c in ipairs(info.cmds) do
		invoke("DialogueService", "RunCommand", c)
		task.wait(0.4)
		if not (Data().Quests or {})[name] then break end
	end
	closeDialogue()
	return not (Data().Quests or {})[name], name
end

Hub.QuestLog = {}
local function qlog(t) table.insert(Hub.QuestLog, 1, os.date("%H:%M ") .. t) if #Hub.QuestLog > 30 then table.remove(Hub.QuestLog) end end

local function goIsland(name)
	if not name or name == currentIsland() then return false end
	if not F("QuestTravel") then return false end
	qlog("Travelling to " .. name)
	invoke("PortalService", "TeleportToIsland", name)
	task.wait(20)
	return true
end

local function questStep()
	Hub.QuestMob, Hub.QuestRocks = nil, nil
	local d = Data()
	if not d then return false end
	local only = set(list("QuestFilter"))
	-- turn in finished quests first
	if F("QuestTurnIn") then
		for name, q in pairs(d.Quests or {}) do
			if (not next(only) or only[name]) and questDone(q) and not (Hub.QuestSkip[name] and Hub.QuestSkip[name] > tick()) then
				local ok, msg = turnIn(name)
				qlog((ok and "Turned in " or "Couldn't turn in ") .. name .. (ok and "" or (": " .. tostring(msg))))
				if not ok then Hub.QuestSkip[name] = tick() + 300 end
				return true
			end
		end
	end
	if not F("QuestObjectives") then return false end
	for name, q in pairs(d.Quests or {}) do
		if (not next(only) or only[name]) and not (Hub.QuestSkip[name] and Hub.QuestSkip[name] > tick()) then
			for _, p in pairs(q.Progress or {}) do
				if (p.currentProgress or 0) < (p.requiredAmount or 1) then
					local kind, target = p.questType, p.target
					Hub.QuestNow = ("%s: %s %s (%d/%d)"):format(name, tostring(kind), tostring(target), p.currentProgress or 0, p.requiredAmount or 1)
					if kind == "Kill" then
						local isl = EnemyData[target] and EnemyData[target].Island
						if isl and isl ~= currentIsland() then if goIsland(isl) then return true end Hub.QuestSkip[name] = tick() + 120 break end
						Hub.QuestMob = target
						if mobFarmStep() then return true end
					elseif kind == "Mine" then
						local isl = rockIsland(target)
						if isl and isl ~= currentIsland() then if goIsland(isl) then return true end Hub.QuestSkip[name] = tick() + 120 break end
						Hub.QuestRocks = { [target] = true }
						local rock = pickRock()
						if rock then mineRock(rock) Hub.QuestRocks = nil return true end
					elseif kind == "Collect" and OreInfo[target] then
						Hub.QuestRocks = rocksDropping(target)
						local rock = pickRock()
						if rock then mineRock(rock) Hub.QuestRocks = nil return true end
					elseif kind == "Talk" then
						local want = compact(target)
						for _, npc in ipairs(workspace.Proximity:GetChildren()) do
							if compact(npc.Name) == want then talkTo(npc) task.wait(1) closeDialogue() qlog("Talked to " .. target) return true end
						end
					elseif kind == "Forge" and F("QuestForge") then
						local best, bn = nil, 0
						for k, v in pairs(d.Inventory) do if type(v) == "number" and itemKind(k) == "Ore" and v > bn then best, bn = k, v end end
						if best and bn >= 3 then
							Flags.ForgeType:Set(target == "Armor" and "Armor" or "Weapon")
							Flags.ForgeOre1:Set(best) Flags.ForgeQty1:Set(3)
							for i = 2, 4 do Flags["ForgeOre" .. i]:Set("None") end
							local ok, msg = forgeOnce()
							qlog("Quest forge: " .. tostring(msg))
							return true
						end
					end
					Hub.QuestSkip[name] = tick() + 60
					break
				end
			end
		end
	end
	Hub.QuestNow = "Nothing doable right now"
	return false
end
Hub.QuestSkip = {}

local function brain()
	while Hub.Running do
		local ok, e = pcall(function()
			if not alive() then setState("Dead / respawning") task.wait(1) return end
			if Hub.Paused then setState("Paused (staff)") release() task.wait(1) return end
			potionStep()
			if retreatStep() then return end
			if sellDue() then local _, msg = sellNow() lastSell = tick() Hub.LastSell = msg return end
			if buyStep() then return end
			if F("AutoSellGear") then
				local _, n = buildGearBasket()
				if n >= (F("GearSellAt") or 3) then local _, msg = sellGear() Hub.LastGear = msg return end
			end
			if F("AutoRecycleGolems") then
				local _, n = buildGolemBasket()
				if n >= 1 then pcall(recycleGolems) return end
			end
			if F("AutoClaimMastery") then pcall(claimMasteryMilestones) end
			if F("AutoUseDouble") then pcall(useDoubleXPScroll) end
			if F("AutoUseScrolls") then pcall(useMasteryScrolls) end
			if F("AutoUpgradeSkills") then pcall(upgradeMasterySkills) end
			if F("AutoForge") and recipeReady() then local _, msg = forgeOnce() Hub.LastForge = msg return end
			if F("AbyssCollect") and Hub.DropQueue and #Hub.DropQueue > 0 then
				local pos = table.remove(Hub.DropQueue, 1)
				setState("Collecting drop", "")
				travel(CFrame.new(pos + Vector3.new(0, 2, 0)))
				task.wait(0.3)
				return
			end
			if F("HuntGoblin") and workspace:FindFirstChild("Living") then
				for _, m in ipairs(workspace.Living:GetChildren()) do
					if isMob(m) and m.Name:find("Treasure Goblin") then fightMob(m, 60) return end
				end
			end
			if F("AutoQuest") then if questStep() then return end end
			if F("MobFarm") then if mobFarmStep() then return end end
			if F("AutoMine") then
				local rock = pickRock()
				if rock then mineRock(rock) return end
				setState("No rock matches filters", "-")
			end
			if not (F("MobFarm") or F("AutoMine")) then setState("Idle", "-") end
			task.wait(0.5)
		end)
		if not ok then err(e) release() task.wait(1) end
		task.wait()
	end
end

-- ============================================================ ESP
local ESP = { objs = {}, draw = {} }
Hub.ESP = ESP
local hasDrawing = pcall(function() local l = Drawing.new("Line") l:Remove() end)
local espFolder = Instance.new("Folder")
espFolder.Name = "ForgeHubESP"
espFolder.Parent = (gethui and gethui()) or game:GetService("CoreGui")

local function espColor(kind) return F(kind .. "Color") or Color3.new(1, 1, 1) end
local function newDraw(kind, props)
	if not hasDrawing then return end
	local d = Drawing.new(kind)
	for k, v in pairs(props or {}) do d[k] = v end
	return d
end

local function makeEsp(model, kind)
	local o = { kind = kind, model = model }
	local hl = Instance.new("Highlight")
	hl.FillTransparency = 1
	hl.OutlineTransparency = 0
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.Adornee = model
	hl.Parent = espFolder
	o.hl = hl
	local bb = Instance.new("BillboardGui")
	bb.AlwaysOnTop = true
	bb.Size = UDim2.fromOffset(200, 60)
	bb.StudsOffset = Vector3.new(0, 3, 0)
	bb.Adornee = model:FindFirstChild("HumanoidRootPart") or model:FindFirstChild("Hitbox") or model.PrimaryPart
	bb.Parent = espFolder
	local tl = Instance.new("TextLabel")
	tl.BackgroundTransparency = 1
	tl.Size = UDim2.new(1, 0, 1, -6)
	tl.Font = Enum.Font.GothamBold
	tl.TextStrokeTransparency = 0.3
	tl.TextYAlignment = Enum.TextYAlignment.Bottom
	tl.Parent = bb
	local bar = Instance.new("Frame")
	bar.Size = UDim2.new(0.5, 0, 0, 4)
	bar.Position = UDim2.new(0.25, 0, 1, -4)
	bar.BackgroundColor3 = Color3.new(0, 0, 0)
	bar.BorderSizePixel = 0
	bar.Parent = bb
	local fill = Instance.new("Frame")
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(1, 1)
	fill.Parent = bar
	o.bb, o.tl, o.bar, o.fill = bb, tl, bar, fill
	if hasDrawing then
		o.box = newDraw("Square", { Thickness = 1, Filled = false })
		o.boxFill = newDraw("Square", { Thickness = 0, Filled = true, Transparency = 0.2 })
		o.tracer = newDraw("Line", { Thickness = 1 })
		o.arrow = newDraw("Triangle", { Filled = true })
		o.lines = {}
		for i = 1, 12 do o.lines[i] = newDraw("Line", { Thickness = 1 }) end
	end
	ESP.objs[model] = o
	return o
end

local function hideDraw(o)
	if not o.box then return end
	o.box.Visible, o.boxFill.Visible, o.tracer.Visible, o.arrow.Visible = false, false, false, false
	for _, l in ipairs(o.lines) do l.Visible = false end
end
local function killEsp(model)
	local o = ESP.objs[model]
	if not o then return end
	o.hl:Destroy() o.bb:Destroy()
	if o.box then
		o.box:Remove() o.boxFill:Remove() o.tracer:Remove() o.arrow:Remove()
		for _, l in ipairs(o.lines) do l:Remove() end
	end
	ESP.objs[model] = nil
end

local function espCandidates()
	local out = {}
	local onlyRocks = set(list("EspRockTypes"))
	if F("RockESP") and workspace:FindFirstChild("Rocks") then
		for _, z in ipairs(workspace.Rocks:GetChildren()) do for _, sp in ipairs(z:GetChildren()) do for _, m in ipairs(sp:GetChildren()) do
			if m:IsA("Model") and rockAlive(m) and (not next(onlyRocks) or onlyRocks[m.Name]) then out[m] = "Rock" end
		end end end
	end
	if workspace:FindFirstChild("Living") then
		for _, m in ipairs(workspace.Living:GetChildren()) do
			if F("MobESP") and isMob(m) then out[m] = "Mob"
			elseif F("PlayerESP") and m ~= Char() and Players:GetPlayerFromCharacter(m) and m:FindFirstChild("HumanoidRootPart") then out[m] = "Player" end
		end
	end
	return out
end

local function espLabel(m, kind, dist)
	local parts = {}
	if F("EspNames") then
		if kind == "Player" and F("EspAnon") then table.insert(parts, "Player")
		elseif kind == "Mob" then table.insert(parts, mobType(m))
		else table.insert(parts, m.Name) end
	end
	if F("EspDistance") then table.insert(parts, ("[%dm]"):format(dist)) end
	local h = m:FindFirstChildOfClass("Humanoid")
	if F("EspHealthText") then
		if h then table.insert(parts, ("%d/%d"):format(h.Health, h.MaxHealth))
		elseif m:GetAttribute("Health") then table.insert(parts, ("%d/%d"):format(m:GetAttribute("Health"), m:GetAttribute("MaxHealth") or 0)) end
	end
	local text = table.concat(parts, " ")
	if kind == "Rock" then
		local rev = revealedOres(m)
		if F("RevealedOreLabels") and #rev > 0 then text = text .. "\n" .. table.concat(rev, ", ")
		elseif F("PossibleOres") then text = text .. "\n" .. table.concat(possibleOres(m.Name), ", ") end
	end
	return text
end

local function hpFrac(m)
	local h = m:FindFirstChildOfClass("Humanoid")
	if h then return math.clamp(h.Health / math.max(h.MaxHealth, 1), 0, 1) end
	local mh = m:GetAttribute("MaxHealth")
	if mh and mh > 0 then return math.clamp((m:GetAttribute("Health") or 0) / mh, 0, 1) end
	return 1
end

local function updateEspList()
	local want = espCandidates()
	local r = Root()
	local maxD, maxN = F("EspMaxDistance") or 1000, F("EspMaxShown") or 60
	local arr = {}
	if r then for m, kind in pairs(want) do
		local pivot = m:GetPivot().Position
		local d = (pivot - r.Position).Magnitude
		if d <= maxD then table.insert(arr, { m = m, kind = kind, d = d }) end
	end end
	table.sort(arr, function(a, b) return a.d < b.d end)
	local keep = {}
	for i = 1, math.min(#arr, maxN) do keep[arr[i].m] = arr[i] end
	for m in pairs(ESP.objs) do if not keep[m] then killEsp(m) end end
	for m, e in pairs(keep) do
		local o = ESP.objs[m] or makeEsp(m, e.kind)
		o.d = e.d
		local col = espColor(e.kind)
		local fade = F("EspFade") and math.clamp(e.d / maxD, 0, 0.8) or 0
		o.hl.Enabled = F("EspOutlines") ~= false
		o.hl.OutlineColor = col
		o.hl.FillColor = col
		o.hl.FillTransparency = F("EspBoxFill") and 0.7 or 1
		o.hl.OutlineTransparency = fade
		o.tl.Text = espLabel(m, e.kind, e.d)
		o.tl.TextColor3 = col
		o.tl.TextTransparency = fade
		o.tl.TextSize = F("EspTextSize") or 13
		o.bar.Visible = F("EspHealthBars") == true
		local f = hpFrac(m)
		o.fill.Size = UDim2.fromScale(f, 1)
		o.fill.BackgroundColor3 = Color3.fromRGB(255 * (1 - f), 255 * f, 60)
	end
end

local function project(p)
	local cam = workspace.CurrentCamera
	local v, on = cam:WorldToViewportPoint(p)
	return Vector2.new(v.X, v.Y), on and v.Z > 0, v.Z
end

local function renderDrawings()
	if not hasDrawing then return end
	local cam = workspace.CurrentCamera
	local vp = cam.ViewportSize
	local center = vp / 2
	for m, o in pairs(ESP.objs) do
		if not m.Parent then hideDraw(o) continue end
		local col = espColor(o.kind)
		local cf, size = m:GetBoundingBox()
		local scr, on = project(cf.Position)
		if not on then
			hideDraw(o)
			if F("EspArrows") then
				local rel = cam.CFrame:PointToObjectSpace(cf.Position)
				local dir = Vector2.new(rel.X, -rel.Y)
				if rel.Z > 0 then dir = -dir end
				if dir.Magnitude > 0 then
					dir = dir.Unit
					local tip = center + dir * (math.min(vp.X, vp.Y) / 2 - 30)
					local perp = Vector2.new(-dir.Y, dir.X)
					o.arrow.PointA, o.arrow.PointB, o.arrow.PointC = tip, tip - dir * 16 + perp * 8, tip - dir * 16 - perp * 8
					o.arrow.Color, o.arrow.Visible = col, true
				end
			end
			continue
		end
		o.arrow.Visible = false
		local corners = {}
		local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
		local allOn = true
		for i = 0, 7 do
			local off = Vector3.new((i % 2 == 0) and -1 or 1, (math.floor(i / 2) % 2 == 0) and -1 or 1, (i < 4) and -1 or 1) * size / 2
			local p, ok = project((cf * CFrame.new(off)).Position)
			if not ok then allOn = false end
			corners[i + 1] = p
			minX, minY, maxX, maxY = math.min(minX, p.X), math.min(minY, p.Y), math.max(maxX, p.X), math.max(maxY, p.Y)
		end
		local show2d = F("EspBoxes") and allOn
		o.box.Visible = show2d
		o.boxFill.Visible = show2d and F("EspBoxFill") == true
		if show2d then
			o.box.Position, o.box.Size, o.box.Color = Vector2.new(minX, minY), Vector2.new(maxX - minX, maxY - minY), col
			o.boxFill.Position, o.boxFill.Size, o.boxFill.Color = o.box.Position, o.box.Size, col
		end
		local edges = { { 1, 2 }, { 3, 4 }, { 5, 6 }, { 7, 8 }, { 1, 3 }, { 2, 4 }, { 5, 7 }, { 6, 8 }, { 1, 5 }, { 2, 6 }, { 3, 7 }, { 4, 8 } }
		for i, e in ipairs(edges) do
			local l = o.lines[i]
			l.Visible = F("Esp3DBoxes") == true and allOn
			if l.Visible then l.From, l.To, l.Color = corners[e[1]], corners[e[2]], col end
		end
		o.tracer.Visible = F("EspTracers") == true
		if o.tracer.Visible then o.tracer.From, o.tracer.To, o.tracer.Color = Vector2.new(center.X, vp.Y), scr, col end
	end
end

-- ============================================================ Rendering tweaks
local savedLighting
local function fullbright(on)
	if on then
		savedLighting = savedLighting or { Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime, FogEnd = Lighting.FogEnd, GlobalShadows = Lighting.GlobalShadows, Ambient = Lighting.Ambient, OutdoorAmbient = Lighting.OutdoorAmbient }
	elseif savedLighting then
		for k, v in pairs(savedLighting) do Lighting[k] = v end
		savedLighting = nil
	end
end
conn(RunService.RenderStepped:Connect(function()
	if F("Fullbright") then
		Lighting.Brightness, Lighting.ClockTime, Lighting.FogEnd, Lighting.GlobalShadows = 2, 14, 1e6, false
		Lighting.Ambient, Lighting.OutdoorAmbient = Color3.new(1, 1, 1), Color3.new(1, 1, 1)
	end
	renderDrawings()
end))

local lowGfxChanged = {}
local function lowGraphics(on)
	if on then
		pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
		for _, d in ipairs(workspace:GetDescendants()) do
			if d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Smoke") or d:IsA("Fire") or d:IsA("Sparkles") then
				if d.Enabled then d.Enabled = false table.insert(lowGfxChanged, d) end
			end
		end
		for _, e in ipairs(Lighting:GetChildren()) do if e:IsA("PostEffect") and e.Enabled then e.Enabled = false table.insert(lowGfxChanged, e) end end
	else
		for _, d in ipairs(lowGfxChanged) do pcall(function() d.Enabled = true end) end
		lowGfxChanged = {}
	end
end

-- ============================================================ Movement
local flyBV, flyBG
local function setFly(on)
	if flyBV then flyBV:Destroy() flyBV = nil end
	if flyBG then flyBG:Destroy() flyBG = nil end
	if on and Root() then
		flyBV = Instance.new("BodyVelocity") flyBV.MaxForce = Vector3.one * 1e9 flyBV.Velocity = Vector3.zero flyBV.Parent = Root()
		flyBG = Instance.new("BodyGyro") flyBG.MaxTorque = Vector3.one * 1e9 flyBG.P = 9e4 flyBG.Parent = Root()
	end
end
conn(RunService.RenderStepped:Connect(function()
	local h = Hum()
	if F("WalkSpeedOn") and h then h.WalkSpeed = F("WalkSpeed") or 30 end
	if F("JumpPowerOn") and h then h.UseJumpPower = true h.JumpPower = F("JumpPower") or 60 end
	if F("Fly") and flyBV and h then
		local cam = workspace.CurrentCamera
		local md = h.MoveDirection
		local v = Vector3.zero
		if md.Magnitude > 0 then
			local look = cam.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			local fwd = flat.Magnitude > 0 and md:Dot(flat.Unit) or 0
			v = md * (F("FlySpeed") or 60) + Vector3.new(0, look.Y * fwd * (F("FlySpeed") or 60), 0)
		end
		if UIS:IsKeyDown(Enum.KeyCode.Space) then v += Vector3.new(0, F("FlySpeed") or 60, 0) end
		if UIS:IsKeyDown(Enum.KeyCode.LeftControl) then v -= Vector3.new(0, F("FlySpeed") or 60, 0) end
		flyBV.Velocity = v
		flyBG.CFrame = cam.CFrame
	end
end))
-- the game rewrites WalkSpeed every frame, so re-apply it whenever it changes
local wsConn
local function hookWalkSpeed()
	if wsConn then wsConn:Disconnect() end
	local h = Hum()
	if not h then return end
	wsConn = h:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
		local want = F("WalkSpeedOn") and (F("WalkSpeed") or 30)
		if want and h.WalkSpeed ~= want then h.WalkSpeed = want end
	end)
	table.insert(Hub.Conns, wsConn)
end
hookWalkSpeed()
conn(LP.CharacterAdded:Connect(function() task.wait(0.5) hookWalkSpeed() end))
conn(UIS.JumpRequest:Connect(function()
	if F("InfJump") and Hum() then Hum():ChangeState(Enum.HumanoidStateType.Jumping) end
end))
conn(LP.Idled:Connect(function()
	if F("AntiAFK") ~= false then VirtualUser:CaptureController() VirtualUser:ClickButton2(Vector2.zero) end
end))
conn(LP.CharacterAdded:Connect(function()
	task.wait(1)
	if F("Fly") then setFly(true) end
end))
conn(GuiService.ErrorMessageChanged:Connect(function(msg)
	if F("AutoRejoin") and msg and msg ~= "" then
		task.wait(3)
		pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LP) end)
		task.wait(5)
		pcall(function() TeleportService:Teleport(game.PlaceId, LP) end)
	end
end))

-- ============================================================ UI
local Library = loadstring(game:HttpGet("https://raw.githubusercontent.com/voidhub9-dotcom/VoidHub-UI/main/Source.lua"))()
local Window = Library:CreateVoidHubWindow({
	Name = "The Forge",
	Title = "The Forge",
	LoadingTitle = "The Forge",
	ToggleUIKeybind = "RightControl",
	ConfigurationSaving = { Enabled = true, FolderName = "ForgeHub" },
	Home = { Welcome = "Forge hub" },
	ToggleButton = { Platform = "Mobile" },
})
Flags = Window.Flags
Hub.Window = Window
local function notify(title, content, kind) Window:Notify({ Title = title, Content = content, Type = kind, Duration = 4 }) end

local AutoToggles = { "AbyssFarm", "RaidFarm", "AbyssPick", "RaidRetry", "AutoChests", "HuntGoblin", "AutoQuest", "AutoSellGear", "AutoClaim", "AutoMine", "MobFarm", "AutoForge", "AutoSell", "AutoBuy", "AutoPotions", "AutoHealthPotion", "Fly", "Noclip", "WalkSpeedOn", "JumpPowerOn", "InfJump", "AutoSkillZ", "AutoSkillX", "AutoServerHop", "AutoBreakMold", "AutoClaimMastery", "AutoUseDouble", "AutoUseScrolls", "AutoUpgradeSkills", "AutoRecycleGolems" }

-- Farm tab ------------------------------------------------------------
local Farm = Window:CreateTab({ Name = "Farm", Desc = "Mining, combat, forge, selling, potions", Icon = "pickaxe" })
local MinePage = Farm:CreateSubTab({ Name = "Mining", Icon = "pickaxe" })
local CombatPage = Farm:CreateSubTab({ Name = "Combat", Icon = "swords" })
local ForgePage = Farm:CreateSubTab({ Name = "Forge", Icon = "flame" })
local SellPage = Farm:CreateSubTab({ Name = "Sell & Shop", Icon = "coins" })
local PotionPage = Farm:CreateSubTab({ Name = "Potions", Icon = "flask-conical" })

do
local zoneNames = {}
if workspace:FindFirstChild("Rocks") then for _, z in ipairs(workspace.Rocks:GetChildren()) do table.insert(zoneNames, z.Name) end end

local MineBox = MinePage:CreateGroupbox({ Name = "Auto mine", Side = "Left", Icon = "pickaxe" })
MineBox:CreateToggle({ Name = "Money mode", Desc = "Picks rocks by expected ore value per HP instead of the priority list.", Flag = "MoneyMode", CurrentValue = false })
MineBox:CreateToggle({ Name = "Auto mine", Desc = "Flies to the best matching rock and swings the pickaxe.", Flag = "AutoMine", CurrentValue = false })
MineBox:CreateDropdown({ Name = "Rock types", Options = RockNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "Any rock", Flag = "RockTypes" })
MineBox:CreateDropdown({ Name = "Never mine", Options = RockNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "None", Flag = "NeverMine" })
MineBox:CreateDropdown({ Name = "Mining zones", Options = zoneNames, MultipleOptions = true, AllowNone = true, NoneText = "All zones", Flag = "MineZones" })
local prioList = MineBox:CreateOrderList({ Name = "Rock priority", Items = RockNames, MaxRows = 6, Numbered = true, Arrows = true, Flag = "RockPriority" })
MineBox:CreateButton({ Name = "Reset rock priority", Callback = function() prioList:Set(RockNames) end })
MineBox:CreateButton({ Name = "Refresh zones", Callback = function()
	local z = {} for _, c in ipairs(workspace.Rocks:GetChildren()) do table.insert(z, c.Name) end
	Flags.MineZones:SetOptions(z)
end })

local OreBox = MinePage:CreateGroupbox({ Name = "Ore filter", Side = "Left", Icon = "gem" })
OreBox:CreateDropdown({ Name = "Wanted ores", Options = OreNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "No filter", Flag = "OreFilter" })
OreBox:CreateToggle({ Name = "Skip rocks that can't drop them", Desc = "Uses the rock's drop table.", Flag = "SkipWithoutOre", CurrentValue = false })
OreBox:CreateToggle({ Name = "Skip revealed mismatches", Desc = "Leaves a rock once its revealed ores don't match.", Flag = "SkipRevealedMismatch", CurrentValue = false })

local PosBox = MinePage:CreateGroupbox({ Name = "Position", Side = "Right", Icon = "move" })
PosBox:CreateDropdown({ Name = "Mine from", Options = { "Side", "Above", "Below" }, CurrentOption = "Side", AllowNone = false, Flag = "MinePosition",
	Desc = "Side and Above hit in tests. Below did no damage in tests." })
PosBox:CreateSlider({ Name = "Gap from rock", Range = { 0, 6 }, Increment = 0.5, CurrentValue = 2.5, Suffix = " st", Flag = "RockGap", Desc = "Reach is about 3 studs above the rock." })
PosBox:CreateSlider({ Name = "Height offset (side)", Range = { -4, 4 }, Increment = 0.5, CurrentValue = 0, Flag = "MineHeight" })
PosBox:CreateSlider({ Name = "Search range", Range = { 50, 3000 }, Increment = 50, CurrentValue = 2000, Suffix = " st", Flag = "SearchRange" })
PosBox:CreateSlider({ Name = "Swing delay", Range = { 0, 1 }, Increment = 0.05, CurrentValue = 0.1, Suffix = " s", Flag = "SwingDelay" })
PosBox:CreateToggle({ Name = "Camera lock to rock", Flag = "CamLockRock", CurrentValue = false })

local SafeBox = MinePage:CreateGroupbox({ Name = "Safety while mining", Side = "Right", Icon = "shield" })
SafeBox:CreateToggle({ Name = "Skip rocks with mobs nearby", Flag = "AvoidMobRocks", CurrentValue = true })
SafeBox:CreateSlider({ Name = "Mob check radius", Range = { 5, 80 }, Increment = 1, CurrentValue = 25, Flag = "MobAvoidRadius" })
SafeBox:CreateToggle({ Name = "Fight back while mining", Flag = "FightBack", CurrentValue = true })
SafeBox:CreateSlider({ Name = "Fight back range", Range = { 5, 50 }, Increment = 1, CurrentValue = 25, Flag = "FightRange" })
SafeBox:CreateToggle({ Name = "Skip rocks others mine", Flag = "SkipOthersRocks", CurrentValue = true })
SafeBox:CreateToggle({ Name = "Avoid players", Flag = "AvoidPlayers", CurrentValue = false })
SafeBox:CreateSlider({ Name = "Player distance", Range = { 5, 150 }, Increment = 5, CurrentValue = 30, Flag = "PlayerDistance" })
SafeBox:CreateToggle({ Name = "Skip rocks too hard", Desc = "Leaves a rock after 6 swings without damage.", Flag = "SkipHard", CurrentValue = true })
SafeBox:CreateStatus({ Name = "Rocks broken", Style = "Stat", Value = 0, Update = function() return Hub.Stats.Rocks end })

local MobBox = CombatPage:CreateGroupbox({ Name = "Mob farm", Side = "Left", Icon = "swords" })
MobBox:CreateToggle({ Name = "Mob farm", Flag = "MobFarm", CurrentValue = false })
MobBox:CreateDropdown({ Name = "Mobs", Options = mobTypeList(), MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "Any mob", Flag = "MobTypes" })
MobBox:CreateButton({ Name = "Refresh mob list", Callback = function() Flags.MobTypes:SetOptions(mobTypeList()) end })
MobBox:CreateSlider({ Name = "Farm range", Range = { 25, 3000 }, Increment = 25, CurrentValue = 500, Flag = "FarmRange" })
MobBox:CreateToggle({ Name = "Heavy attacks", Flag = "HeavyAttacks", CurrentValue = false })
MobBox:CreateToggle({ Name = "Keep away from players", Flag = "MobAvoidPlayers", CurrentValue = false })
MobBox:CreateSlider({ Name = "Player distance", Range = { 5, 150 }, Increment = 5, CurrentValue = 30, Flag = "MobPlayerDist" })
MobBox:CreateStatus({ Name = "Kills", Style = "Stat", Value = 0, Update = function() return Hub.Stats.Kills end })

local MobPosBox = CombatPage:CreateGroupbox({ Name = "Positioning", Side = "Right", Icon = "crosshair" })
MobPosBox:CreateDropdown({ Name = "Stand", Options = { "Below", "Above", "Behind", "Front" }, CurrentOption = "Below", Desc = "Below/Above: 5-10 studs hit and took 0 damage in tests.", AllowNone = false, Flag = "MobPosition" })
MobPosBox:CreateSlider({ Name = "Distance", Range = { 1, 15 }, Increment = 0.5, CurrentValue = 6, Flag = "MobDistance" })
MobPosBox:CreateSlider({ Name = "Height offset", Range = { -10, 10 }, Increment = 0.5, CurrentValue = 0, Flag = "MobHeight" })
MobPosBox:CreateToggle({ Name = "Camera lock to mob", Flag = "CamLockMob", CurrentValue = false })

local DefBox = CombatPage:CreateGroupbox({ Name = "Defense", Side = "Right", Icon = "shield" })
DefBox:CreateToggle({ Name = "Auto block (parry)", Desc = "Blocks on the mob's ParryWindow cue. 0 damage taken in tests.", Flag = "AutoBlock", CurrentValue = true })
DefBox:CreateToggle({ Name = "Auto dodge", Desc = "Hops above for 0.8 s when a mob winds up.", Flag = "AutoDodge", CurrentValue = false })
DefBox:CreateToggle({ Name = "Retreat on low health", Flag = "RetreatEnabled", CurrentValue = true })
DefBox:CreateSlider({ Name = "Retreat below", Range = { 5, 90 }, Increment = 1, CurrentValue = 55, Suffix = "%", Desc = "Some late-island mobs hit for 80%+ HP in one swing; keep this high if your gear is low.", Flag = "RetreatAt" })
DefBox:CreateSlider({ Name = "Resume at", Range = { 20, 100 }, Increment = 1, CurrentValue = 80, Suffix = "%", Flag = "ResumeAt" })
DefBox:CreateSlider({ Name = "Retreat height", Range = { 20, 200 }, Increment = 5, CurrentValue = 60, Flag = "RetreatHeight" })

local SkillBox = CombatPage:CreateGroupbox({ Name = "Weapon skills", Side = "Left", Icon = "zap" })
SkillBox:CreateToggle({ Name = "Auto use Z skill (slot A)", Flag = "AutoSkillZ", CurrentValue = false })
SkillBox:CreateToggle({ Name = "Auto use X skill (slot B)", Flag = "AutoSkillX", CurrentValue = false })
SkillBox:CreateButton({ Name = "Use Z skill now", Callback = function() task.spawn(function() pcall(function() local W = Knit.GetService("WeaponSkillService") W:Begin("A"):await() W:Release("A"):await() end) end) end })
SkillBox:CreateButton({ Name = "Use X skill now", Callback = function() task.spawn(function() pcall(function() local W = Knit.GetService("WeaponSkillService") W:Begin("B"):await() W:Release("B"):await() end) end) end })

local MasteryBox = CombatPage:CreateGroupbox({ Name = "Weapon mastery", Side = "Right", Icon = "star" })
MasteryBox:CreateDropdown({ Name = "Scroll weapon", Options = { "Equipped", "Any Type" }, CurrentOption = "Equipped", AllowNone = false, Flag = "ScrollWeapon" })
MasteryBox:CreateToggle({ Name = "Auto claim milestones", Flag = "AutoClaimMastery", CurrentValue = false })
MasteryBox:CreateButton({ Name = "Claim all milestones now", Style = "Primary", Callback = function()
	task.spawn(function()
		claimMasteryMilestones()
		notify("Mastery", "Milestones claimed", "Success")
	end)
end })
MasteryBox:CreateToggle({ Name = "Auto use mastery scrolls", Flag = "AutoUseScrolls", CurrentValue = false })
MasteryBox:CreateButton({ Name = "Use mastery scrolls now", Callback = function()
	task.spawn(function()
		useMasteryScrolls()
		notify("Mastery", "Mastery scrolls used", "Success")
	end)
end })
MasteryBox:CreateToggle({ Name = "Auto double XP scroll", Flag = "AutoUseDouble", CurrentValue = false })
MasteryBox:CreateButton({ Name = "Use double XP scrolls now", Callback = function()
	task.spawn(function()
		useDoubleXPScroll()
		notify("Mastery", "Double XP scrolls used", "Success")
	end)
end })
MasteryBox:CreateToggle({ Name = "Auto upgrade weapon skills", Flag = "AutoUpgradeSkills", CurrentValue = false })
MasteryBox:CreateDropdown({ Name = "Skill upgrade type", Options = { "Passive", "Cooldown", "Special" }, CurrentOption = "Passive", AllowNone = false, Flag = "MasterySkillType" })
MasteryBox:CreateToggle({ Name = "Keep gold limit", Flag = "KeepMasteryGold", CurrentValue = false })
MasteryBox:CreateSlider({ Name = "Gold limit", Range = { 0, 10000000 }, Increment = 10000, CurrentValue = 100000, Flag = "MasteryGoldLimit" })
MasteryBox:CreateStatusList({ Name = "Mastery status", MaxRows = 6, EmptyText = "No mastery data", Update = function()
	local rows, d = {}, Data()
	local md = d and d.WeaponMastery
	if not md or not md.Types then return rows end
	local thresholds = MasteryStatic and MasteryStatic.Thresholds or {}
	local rankFromXP = MasteryStatic and MasteryStatic.RankFromXP
	for typeName, typeData in pairs(md.Types) do
		local xp = typeData.XP or 0
		local claimed = typeData.Claimed or 0
		local maxClaim = 0
		for i, t in ipairs(thresholds) do if xp >= t then maxClaim = i end end
		local unclaimed = maxClaim - claimed
		local rank = "-"
		if rankFromXP then local ok, r = pcall(rankFromXP, xp) if ok then rank = tostring(r) end end
		table.insert(rows, { Text = typeName, Value = ("Rank %s XP:%d +%d"):format(tostring(rank), xp, unclaimed) })
	end
	table.sort(rows, function(a,b) return a.Text < b.Text end)
	local scrolls = masteryScrollCount("MasteryScroll")
	local doubles = masteryScrollCount("MasteryDoubleScroll")
	table.insert(rows, { Text = "Scrolls", Value = ("%d scroll / %d 2x"):format(scrolls, doubles) })
	return rows
end })

local RaidShopBox = CombatPage:CreateGroupbox({ Name = "Raid shop", Side = "Right", Icon = "store" })
RaidShopBox:CreateButton({ Name = "Reveal all draws", Style = "Primary", Callback = function()
	task.spawn(function() raidShopRevealAll() notify("Raid Shop", "Revealed all draws", "Success") end)
end })
RaidShopBox:CreateButton({ Name = "Buy all revealed", Callback = function()
	task.spawn(function() raidShopBuyAll() notify("Raid Shop", "Bought all", "Success") end)
end })
RaidShopBox:CreateButton({ Name = "Buy recipes", Callback = function()
	task.spawn(function() raidShopBuyRecipes() notify("Raid Shop", "Bought recipes", "Success") end)
end })
RaidShopBox:CreateButton({ Name = "Reroll draws", Style = "Danger", Callback = function()
	task.spawn(function() raidShopReroll() notify("Raid Shop", "Rerolled", "Success") end)
end })

local FBox = ForgePage:CreateGroupbox({ Name = "Auto forge", Side = "Left", Icon = "flame" })
FBox:CreateToggle({ Name = "Auto forge", Desc = "Repeats the recipe while you have the ores.", Flag = "AutoForge", CurrentValue = false })
FBox:CreateToggle({ Name = "Perfect melt, pour and hammer", Desc = "Also applies when you forge by hand.", Flag = "PerfectForge", CurrentValue = true, Callback = function(on) setPerfect(on) end })
FBox:CreateToggle({ Name = "Auto break mold", Desc = "Clicks the mold ClickDetector when it appears. Works when forging manually too.", Flag = "AutoBreakMold", CurrentValue = true })
FBox:CreateDropdown({ Name = "Item type", Desc = "Golems need at least 10 ores.", Options = { "Weapon", "Armor", "Golem" }, CurrentOption = "Weapon", AllowNone = false, Flag = "ForgeType" })
FBox:CreateToggle({ Name = "Fast forge (gamepass)", Flag = "FastForge", CurrentValue = false })
FBox:CreateButton({ Name = "Forge once", Icon = "hammer", Callback = function() task.spawn(function() local ok, msg = forgeOnce() notify("Forge", msg, ok and "Success" or "Warning") end) end })
FBox:CreateButton({ Name = "Cancel forge", Style = "Danger", Callback = function() Hub.ForgeCancel = true cancelForge() end })
FBox:CreateStatus({ Name = "Forged", Style = "Stat", Value = 0, Update = function() return Hub.Stats.Forged end })
FBox:CreateLabel({ Text = "-", Update = function() return "Last: " .. tostring(Hub.LastForge or "-") end })

local RecBox = ForgePage:CreateGroupbox({ Name = "Recipe", Side = "Right", Icon = "list" })
local oreOpts = { "None" }
for _, n in ipairs(OreNames) do table.insert(oreOpts, n) end
for i = 1, 4 do
	RecBox:CreateDropdown({ Name = "Ore slot " .. i, Options = oreOpts, CurrentOption = "None", AllowNone = false, Searchable = true, Flag = "ForgeOre" .. i })
	RecBox:CreateStepper({ Name = "Amount " .. i, Range = { 0, 99 }, Increment = 1, CurrentValue = i == 1 and 3 or 0, Flag = "ForgeQty" .. i })
end
RecBox:CreateStatusList({ Name = "Recipe preview", MaxRows = 6, EmptyText = "Pick ores", Update = function()
	local rows = {}
	local ores, total = forgeRecipe()
	for o, q in pairs(ores) do
		local have = invCount(o)
		table.insert(rows, { Text = o, Value = ("%d / %d"):format(q, have), Tone = have >= q and "Success" or "Error" })
	end
	local ok, why = recipeReady()
	table.insert(rows, { Text = "Total " .. total, Value = ok and "Ready" or why, Tone = ok and "Success" or "Warning" })
	return rows
end })

local SBox = SellPage:CreateGroupbox({ Name = "Auto sell", Side = "Left", Icon = "coins" })
SBox:CreateToggle({ Name = "Auto sell", Flag = "AutoSell", CurrentValue = false })
SBox:CreateDropdown({ Name = "Sell ores", Options = OreNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "None", Flag = "SellOres" })
SBox:CreateDropdown({ Name = "Sell by rarity", Options = RarityList, MultipleOptions = true, AllowNone = true, NoneText = "None", Flag = "SellRarities" })
SBox:CreateDropdown({ Name = "Never sell", Options = OreNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "None", Flag = "NeverSell" })
SBox:CreateStepper({ Name = "Keep of each ore", Range = { 0, 500 }, Increment = 1, CurrentValue = 0, Flag = "KeepAmount" })
SBox:CreateDropdown({ Name = "Sell when", Options = { "Ore count", "Bag full", "Interval" }, CurrentOption = "Ore count", AllowNone = false, Flag = "SellMode" })
SBox:CreateSlider({ Name = "Ore count", Range = { 10, 1000 }, Increment = 10, CurrentValue = 150, Flag = "SellThreshold" })
SBox:CreateSlider({ Name = "Interval", Range = { 60, 1800 }, Increment = 30, CurrentValue = 300, Suffix = " s", Flag = "SellInterval" })
SBox:CreateToggle({ Name = "Sell runes too", Desc = "Favorited runes are kept.", Flag = "SellRunes", CurrentValue = false })
local runeKinds, runeSeen = {}, {}
for k, v in pairs(ItemTypes()) do
	if type(v) == "table" and v[1] == "Rune" then local kind = tostring(k):match("^(.-)_T%d+$") if kind and not runeSeen[kind] then runeSeen[kind] = true table.insert(runeKinds, kind) end end
end
table.sort(runeKinds)
SBox:CreateDropdown({ Name = "Rune tiers", Options = { "T1", "T2", "T3", "T4", "T5" }, MultipleOptions = true, AllowNone = true, NoneText = "All tiers", Flag = "RuneTiers" })
SBox:CreateDropdown({ Name = "Rune types", Options = runeKinds, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "All types", Flag = "RuneKinds" })
SBox:CreateToggle({ Name = "Fly back after selling", Flag = "ReturnAfterSell", CurrentValue = true })
SBox:CreateButton({ Name = "Sell now", Style = "Primary", Callback = function() task.spawn(function() local ok, msg = sellNow() notify("Sell", msg, ok and "Success" or "Warning") end) end })

local BasketBox = SellPage:CreateGroupbox({ Name = "Basket preview", Side = "Right", Icon = "shopping-basket" })
BasketBox:CreateStatusList({ Name = "Will sell", MaxRows = 8, EmptyText = "Nothing selected", Update = function()
	local rows = {}
	for k, v in pairs((buildBasket())) do table.insert(rows, { Text = OreInfo[k] and k or "Rune " .. tostring(k):sub(1, 8), Value = "x" .. v }) end
	return rows
end })
BasketBox:CreateStatus({ Name = "Bag", Style = "Row", Update = function() return ("%d / %d ores"):format(oreTotal(), bagCapacity()) end })

local GearBox = SellPage:CreateGroupbox({ Name = "Gear sell", Side = "Left", Icon = "sword" })
GearBox:CreateToggle({ Name = "Auto sell gear", Desc = "Never sells equipped or favorited gear.", Flag = "AutoSellGear", CurrentValue = false })
GearBox:CreateDropdown({ Name = "Gear types", Options = { "Weapon", "Armor" }, MultipleOptions = true, AllowNone = true, NoneText = "Weapons and armor", Flag = "GearKinds" })
GearBox:CreateSlider({ Name = "Sell at or below quality", Range = { 0, 100 }, Increment = 1, CurrentValue = 50, Flag = "GearMaxQuality" })
GearBox:CreateStepper({ Name = "Max upgrade level", Range = { 0, 20 }, Increment = 1, CurrentValue = 0, Flag = "GearMaxUpgrade" })
GearBox:CreateToggle({ Name = "Keep gear with runes", Flag = "GearKeepRuned", CurrentValue = true })
GearBox:CreateStepper({ Name = "Sell when this many match", Range = { 1, 50 }, Increment = 1, CurrentValue = 3, Flag = "GearSellAt" })
GearBox:CreateStatusList({ Name = "Will sell", MaxRows = 6, EmptyText = "Nothing matches", Update = function()
	local rows, d = {}, Data()
	local b = buildGearBasket()
	for _, e in ipairs(d and d.Inventory.Equipments or {}) do if b[e.GUID] then table.insert(rows, { Text = tostring(e.Type), Value = ("Q%.0f %s"):format(e.Quality or 0, tostring(e.Ore)) }) end end
	return rows
end })
GearBox:CreateButton({ Name = "Sell gear now", Style = "Primary", Callback = function() task.spawn(function() local ok, msg = sellGear() notify("Gear", msg, ok and "Success" or "Warning") end) end })

local GolemSellBox = SellPage:CreateGroupbox({ Name = "Golem recycle", Side = "Left", Icon = "golem" })
GolemSellBox:CreateToggle({ Name = "Auto recycle golems", Desc = "Never recycles favorited golems.", Flag = "AutoRecycleGolems", CurrentValue = false })
GolemSellBox:CreateSlider({ Name = "Recycle at or below quality", Range = { 0, 100 }, Increment = 1, CurrentValue = 80, Flag = "GolemMaxQuality" })
GolemSellBox:CreateStatusList({ Name = "Will recycle", MaxRows = 5, EmptyText = "Nothing matches", Update = function()
	local rows, d = {}, Data()
	local b = buildGolemBasket()
	local bset = {}
	for _, guid in ipairs(b) do bset[guid] = true end
	for _, g in ipairs(d and d.Golems or {}) do if bset[g.GUID] then table.insert(rows, { Text = tostring(g.Ore), Value = ("Q%.0f %s"):format(g.Quality or 0, tostring(g.Rarity)) }) end end
	return rows
end })
GolemSellBox:CreateButton({ Name = "Recycle golems now", Style = "Primary", Callback = function() task.spawn(function() local ok, msg = recycleGolems() notify("Golems", msg, ok and "Success" or "Warning") end) end })

local ShopBox = SellPage:CreateGroupbox({ Name = "Shop", Side = "Right", Icon = "store" })
local shopItems = {}
for _, p in ipairs(workspace.Proximity:GetChildren()) do if ItemTypes()[p.Name] then table.insert(shopItems, p.Name) end end
table.sort(shopItems)
ShopBox:CreateToggle({ Name = "Auto buy", Desc = "Keeps the stock of each picked item.", Flag = "AutoBuy", CurrentValue = false })
ShopBox:CreateDropdown({ Name = "Items", Options = shopItems, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "None", Flag = "BuyItems" })
ShopBox:CreateStepper({ Name = "Target stock", Range = { 1, 99 }, Increment = 1, CurrentValue = 5, Flag = "TargetStock" })
ShopBox:CreateStepper({ Name = "Max per purchase", Range = { 1, 99 }, Increment = 1, CurrentValue = 10, Flag = "BuyMax" })
ShopBox:CreateButton({ Name = "Buy one of each now", Callback = function() task.spawn(function()
	for _, n in ipairs(list("BuyItems")) do local ok, msg = buyItem(n, 1) notify("Shop", msg, ok and "Success" or "Warning") end
end) end })

local PBox = PotionPage:CreateGroupbox({ Name = "Potions", Side = "Left", Icon = "flask-conical" })
PBox:CreateToggle({ Name = "Auto drink potions", Desc = "Drinks each picked buff potion when it runs out.", Flag = "AutoPotions", CurrentValue = false })
PBox:CreateDropdown({ Name = "Potions", Options = PotionNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "None", Flag = "PotionList" })
PBox:CreateButton({ Name = "Refresh potions", Callback = function()
	local t = {} for k, v in pairs(ItemTypes()) do if type(v) == "table" and v[1] == "Potion" then table.insert(t, k) end end table.sort(t)
	Flags.PotionList:SetOptions(t)
end })
PBox:CreateToggle({ Name = "Health potion on low HP", Flag = "AutoHealthPotion", CurrentValue = false })
PBox:CreateSlider({ Name = "Health threshold", Range = { 5, 95 }, Increment = 1, CurrentValue = 40, Suffix = "%", Flag = "HealthPotionAt" })
PBox:CreateButton({ Name = "Drink picked now", Callback = function() task.spawn(function() for _, n in ipairs(list("PotionList")) do usePotion(n) end end) end })
local PotStat = PotionPage:CreateGroupbox({ Name = "Active", Side = "Right", Icon = "timer" })
PotStat:CreateStatusList({ Name = "Active potions", MaxRows = 8, EmptyText = "None active", Update = function()
	local rows = {}
	for k, v in pairs(Data() and Data().Potions or {}) do table.insert(rows, { Text = k, Value = tostring(v) .. " s" }) end
	return rows
end })

end

-- Events tab ------------------------------------------------------------
do
	local Events = Window:CreateTab({ Name = "Events", Desc = "Abyss, raids, world events, chests, bosses", Icon = "swords" })
	local AbyssPage = Events:CreateSubTab({ Name = "Abyss", Icon = "flame" })
	local RaidPage = Events:CreateSubTab({ Name = "Raids", Icon = "castle" })
	local WorldPage = Events:CreateSubTab({ Name = "World", Icon = "globe" })
	local AbyssSvc = Knit.GetService("AbyssService")
	local RaidSvc = Knit.GetService("RaidService")
	local evLog
	local function elog(t) if evLog then evLog:Push(t) end end

	-- Abyss
	local AB = AbyssPage:CreateGroupbox({ Name = "Abyss", Side = "Left", Icon = "flame" })
	AB:CreateStatus({ Name = "Abyss", Style = "Row", UpdateRate = 15, Update = function()
		local ok, _, info = pcall(function() return AbyssSvc:GetInfo():await() end)
		if not ok or type(info) ~= "table" then return "<Muted>Unknown</Muted>" end
		return ("%s, cleared %s"):format(info.Unlocked and "<Success>Unlocked</Success>" or "<Error>Locked</Error>", tostring(info.Cleared or 0))
	end })
	AB:CreateButton({ Name = "Start Abyss run", Desc = "Enters the lobby, makes a party and starts.", Style = "Primary", Callback = function()
		task.spawn(function()
			local party = workspace.Proximity:FindFirstChild("AbyssCreateParty")
			if not party then
				local ok, _, r = pcall(function() return AbyssSvc:Enter():await() end)
				elog("Enter lobby: " .. tostring(ok and r))
				task.wait(4)
				party = workspace.Proximity:FindFirstChild("AbyssCreateParty")
			end
			if not party then elog("Abyss lobby not found") return end
			local prompt = party:FindFirstChildWhichIsA("ProximityPrompt", true)
			local kind = prompt and prompt:GetAttribute("PartyType") or party:GetAttribute("PartyType")
			local PartySvc = Knit.GetService("PartyService")
			if not Knit.GetController("PartyController").CurrentParty then pcall(function() PartySvc:CreateParty(kind):await() end) task.wait(1) end
			local _, ok = pcall(function() return PartySvc:Activate():await() end)
			elog("Start run: " .. tostring(ok))
		end)
	end })
	AB:CreateButton({ Name = "Leave Abyss", Style = "Danger", Callback = function() pcall(function() AbyssSvc:Leave() end) end })
	AB:CreateToggle({ Name = "Auto farm inside", Desc = "Fights every enemy in the run (uses Combat settings).", Flag = "AbyssFarm", CurrentValue = false, Callback = function(on)
		if on then Flags.MobTypes:Set({}) Flags.MobFarm:Set(true) end
	end })
	AB:CreateToggle({ Name = "Auto collect shard drops", Flag = "AbyssCollect", CurrentValue = true })
	AB:CreateToggle({ Name = "Auto pick buff cards", Flag = "AbyssPick", CurrentValue = false })
	AB:CreateInput({ Name = "Card priority", PlaceholderText = "words, best first: damage, health, luck", Flag = "AbyssCardPrio" })
	AB:CreateToggle({ Name = "Skip cards instead", Flag = "AbyssSkip", CurrentValue = false })
	AB:CreateToggle({ Name = "Re-enter after a run", Flag = "AbyssRepeat", CurrentValue = false })

	local function cardText(c)
		if type(c) ~= "table" then return tostring(c):lower() end
		local t = {}
		for k, v in pairs(c) do if type(v) ~= "table" then t[#t + 1] = tostring(k) .. " " .. tostring(v) end end
		return table.concat(t, " "):lower()
	end
	pcall(function()
		conn(Svc.AbyssService.RE.CardOffer.OnClientEvent:Connect(function(offer)
			if not (F("AbyssPick") or F("AbyssSkip")) then return end
			task.wait(1)
			if F("AbyssSkip") then pcall(function() AbyssSvc:SkipCards() end) elog("Skipped cards") return end
			local cards = type(offer) == "table" and (offer.Cards or offer) or {}
			local best, bestRank
			local words = {}
			for w in tostring(F("AbyssCardPrio") or ""):gmatch("[^,]+") do words[#words + 1] = w:gsub("^%s+", ""):gsub("%s+$", ""):lower() end
			for _, c in pairs(cards) do
				local txt, rank = cardText(c), 999
				for i, w in ipairs(words) do if w ~= "" and txt:find(w, 1, true) then rank = i break end end
				if not bestRank or rank < bestRank then best, bestRank = c, rank end
			end
			if best then pcall(function() AbyssSvc:PickCard(best) end) elog("Picked card: " .. cardText(best):sub(1, 60)) end
		end))
		Hub.DropQueue = {}
		conn(Svc.AbyssService.RE.Drops.OnClientEvent:Connect(function(d)
			if type(d) == "table" and d.Kind == "Drop" and typeof(d.Position) == "Vector3" then table.insert(Hub.DropQueue, d.Position) end
		end))
		conn(Svc.AbyssService.RE.Progress.OnClientEvent:Connect(function(...) elog("Abyss progress: " .. table.concat((function(...) local t = {} for _, v in ipairs({ ... }) do t[#t + 1] = type(v) == "table" and "{..}" or tostring(v) end return t end)(...), " ")) end))
	end)

	local AS = AbyssPage:CreateGroupbox({ Name = "Abyss shop", Side = "Right", Icon = "store" })
	AS:CreateInput({ Name = "Supply id", PlaceholderText = "id from the shop", Flag = "AbyssSupplyId" })
	AS:CreateButton({ Name = "Buy supply", Callback = function()
		task.spawn(function() local _, ok, r = pcall(function() return Knit.GetService("AbyssShopService"):BuySupply(F("AbyssSupplyId")):await() end) elog("Supply: " .. tostring(r or ok)) end)
	end })
	evLog = AS:CreateLog({ Name = "Event log", MaxRows = 10, Timestamps = true })

	-- Raids
	local RB = RaidPage:CreateGroupbox({ Name = "Raid", Side = "Left", Icon = "castle" })
	RB:CreateToggle({ Name = "Auto farm raid waves", Flag = "RaidFarm", CurrentValue = false, Callback = function(on)
		if on then Flags.MobTypes:Set({}) Flags.MobFarm:Set(true) end
	end })
	RB:CreateToggle({ Name = "Auto retry", Desc = "Retries when the raid ends (leader only in a party).", Flag = "RaidRetry", CurrentValue = false })
	RB:CreateToggle({ Name = "Auto revive", Flag = "RaidRevive", CurrentValue = false })
	RB:CreateButton({ Name = "Retry now", Callback = function() task.spawn(function() local _, r = pcall(function() return RaidSvc:Retry():await() end) elog("Retry: " .. tostring(r)) end) end })
	RB:CreateButton({ Name = "Back to island", Callback = function() pcall(function() RaidSvc:GoToIsland() end) end })
	RB:CreateStatus({ Name = "Wave", Style = "Row", Value = "-", Flag = nil, Update = function() return tostring(Hub.RaidWave or "-") end })
	pcall(function()
		local RE = Svc.RaidService.RE
		conn(RE.CurrentWave.OnClientEvent:Connect(function(w) Hub.RaidWave = type(w) == "table" and (w.Wave or w[1]) or w end))
		conn(RE.RaidEnded.OnClientEvent:Connect(function(...)
			elog("Raid ended")
			if F("WebhookRaid") then webhook("Raid ended", { { name = "Wave", value = tostring(Hub.RaidWave or "?") } }) end
			if F("RaidRetry") then task.wait(4) pcall(function() RaidSvc:Retry():await() end) elog("Retried raid") end
		end))
		conn(RE.ReviveOffer.OnClientEvent:Connect(function()
			if F("RaidRevive") then task.wait(0.5) pcall(function() RaidSvc:Revive():await() end) elog("Revived") end
		end))
	end)
	RB:CreateToggle({ Name = "Webhook on raid end", Flag = "WebhookRaid", CurrentValue = false })

	local RSBox = RaidPage:CreateGroupbox({ Name = "Raid shop", Side = "Right", Icon = "store" })
	RSBox:CreateButton({ Name = "Reveal all items", Style = "Primary", Callback = function()
		task.spawn(function() raidShopRevealAll() elog("Raid shop: revealed all") end)
	end })
	RSBox:CreateButton({ Name = "Buy all items", Callback = function()
		task.spawn(function() local n = raidShopBuyAll() elog("Raid shop: bought " .. tostring(n or 0) .. " items") end)
	end })
	RSBox:CreateButton({ Name = "Reroll shop", Style = "Danger", Callback = function()
		task.spawn(function() raidShopReroll() elog("Raid shop: rerolled") end)
	end })

	-- World events, chests, goblin
	local WB = WorldPage:CreateGroupbox({ Name = "World events", Side = "Left", Icon = "globe" })
	WB:CreateToggle({ Name = "Notify on world events", Flag = "WorldNotify", CurrentValue = true })
	WB:CreateToggle({ Name = "Webhook on world events", Flag = "WorldWebhook", CurrentValue = false })
	WB:CreateToggle({ Name = "Hunt Treasure Goblin", Desc = "Drops everything to kill one when it spawns.", Flag = "HuntGoblin", CurrentValue = false })
	pcall(function()
		conn(Svc.WorldEventService.RE.StartEvent.OnClientEvent:Connect(function(name, ...)
			local n = type(name) == "table" and (name.Name or name.Id) or name
			elog("World event: " .. tostring(n))
			if F("WorldNotify") then notify("World event", tostring(n), "Warning") end
			if F("WorldWebhook") then webhook("World event started", { { name = "Event", value = tostring(n) }, { name = "Island", value = tostring(Data() and Data().CurrentIsland) } }) end
		end))
	end)
	local CB = WorldPage:CreateGroupbox({ Name = "Event chests", Side = "Right", Icon = "package" })
	CB:CreateToggle({ Name = "Auto collect signature chests", Flag = "AutoChests", CurrentValue = false })
	local SigSvc = Knit.GetService("SignatureEventService")
	local function claimChest(c)
		if not F("AutoChests") then return end
		local ok, _, r = pcall(function() return SigSvc:ClaimChest(c):await() end)
		elog("Chest: " .. tostring(ok and (type(r) == "table" and (r.Message or r.Ok) or r)))
	end
	pcall(function() conn(Svc.SignatureEventService.RE.ChestSpawned.OnClientEvent:Connect(function(c) task.wait(0.5) claimChest(c) end)) end)
	CB:CreateButton({ Name = "Collect open chests now", Callback = function()
		task.spawn(function()
			local ok, _, list_ = pcall(function() return SigSvc:GetChests():await() end)
			if not ok or type(list_) ~= "table" or not next(list_) then elog("No chests open") return end
			local was = F("AutoChests") Flags.AutoChests:Set(true)
			for k, c in pairs(list_) do claimChest(type(c) == "table" and c or k) end
			Flags.AutoChests:Set(was)
		end)
	end })
	local WC = WorldPage:CreateGroupbox({ Name = "Witch cauldron", Side = "Right", Icon = "flask-round" })
	WC:CreateParagraph({ Name = "Seasonal", Content = "Uses the event candy and needs you within 25 studs of the cauldron." })
	WC:CreateStepper({ Name = "Throws", Range = { 1, 100 }, Increment = 1, CurrentValue = 1, Flag = "WitchThrows" })
	WC:CreateButton({ Name = "Throw", Callback = function()
		task.spawn(function() local ok, _, r = pcall(function() return Knit.GetService("WitchCauldronService"):Throw(F("WitchThrows") or 1):await() end) elog("Cauldron: " .. tostring(ok and r)) end)
	end })
end

do
-- Visuals tab ---------------------------------------------------------
local Visuals = Window:CreateTab({ Name = "Visuals", Desc = "ESP and rendering", Icon = "eye" })
local EspPage = Visuals:CreateSubTab({ Name = "ESP", Icon = "scan" })
local RenderPage = Visuals:CreateSubTab({ Name = "Rendering", Icon = "sun" })

local EBox = EspPage:CreateGroupbox({ Name = "Targets", Side = "Left", Icon = "scan" })
EBox:CreateToggle({ Name = "Rock ESP", Flag = "RockESP", CurrentValue = false })
EBox:CreateDropdown({ Name = "Only these rocks", Options = RockNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "All rocks", Flag = "EspRockTypes" })
EBox:CreateToggle({ Name = "Revealed ore labels", Flag = "RevealedOreLabels", CurrentValue = true })
EBox:CreateToggle({ Name = "Show possible ores", Flag = "PossibleOres", CurrentValue = false })
EBox:CreateToggle({ Name = "Mob ESP", Flag = "MobESP", CurrentValue = false })
EBox:CreateToggle({ Name = "Player ESP", Flag = "PlayerESP", CurrentValue = false })
EBox:CreateColorPicker({ Name = "Rock color", Color = Color3.fromRGB(120, 200, 255), Flag = "RockColor" })
EBox:CreateColorPicker({ Name = "Mob color", Color = Color3.fromRGB(255, 90, 90), Flag = "MobColor" })
EBox:CreateColorPicker({ Name = "Player color", Color = Color3.fromRGB(120, 255, 140), Flag = "PlayerColor" })

local EOpt = EspPage:CreateGroupbox({ Name = "Style", Side = "Right", Icon = "palette" })
EOpt:CreateToggle({ Name = "Outlines", Flag = "EspOutlines", CurrentValue = true })
EOpt:CreateToggle({ Name = "Names", Flag = "EspNames", CurrentValue = true })
EOpt:CreateToggle({ Name = "Anonymous player names", Flag = "EspAnon", CurrentValue = false })
EOpt:CreateToggle({ Name = "Distance", Flag = "EspDistance", CurrentValue = true })
EOpt:CreateToggle({ Name = "Health numbers", Flag = "EspHealthText", CurrentValue = false })
EOpt:CreateToggle({ Name = "Health bars", Flag = "EspHealthBars", CurrentValue = false })
EOpt:CreateToggle({ Name = "Boxes", Flag = "EspBoxes", CurrentValue = false, Disabled = not hasDrawing })
EOpt:CreateToggle({ Name = "Box fill", Flag = "EspBoxFill", CurrentValue = false })
EOpt:CreateToggle({ Name = "3D boxes", Flag = "Esp3DBoxes", CurrentValue = false, Disabled = not hasDrawing })
EOpt:CreateToggle({ Name = "Tracers", Flag = "EspTracers", CurrentValue = false, Disabled = not hasDrawing })
EOpt:CreateToggle({ Name = "Off-screen arrows", Flag = "EspArrows", CurrentValue = false, Disabled = not hasDrawing })
EOpt:CreateToggle({ Name = "Fade with distance", Flag = "EspFade", CurrentValue = false })
EOpt:CreateSlider({ Name = "Max shown", Range = { 5, 200 }, Increment = 5, CurrentValue = 60, Flag = "EspMaxShown" })
EOpt:CreateSlider({ Name = "Max distance", Range = { 50, 5000 }, Increment = 50, CurrentValue = 1000, Flag = "EspMaxDistance" })
EOpt:CreateSlider({ Name = "Text size", Range = { 8, 24 }, Increment = 1, CurrentValue = 13, Flag = "EspTextSize" })

local RBox = RenderPage:CreateGroupbox({ Name = "Rendering", Side = "Left", Icon = "sun" })
RBox:CreateToggle({ Name = "Fullbright", Flag = "Fullbright", CurrentValue = false, Callback = fullbright })
RBox:CreateToggle({ Name = "Low graphics / FPS boost", Flag = "LowGfx", CurrentValue = false, Callback = lowGraphics })
RBox:CreateToggle({ Name = "Streamer mode", Desc = "Hides your name and avatar in the hub.", Flag = "Streamer", CurrentValue = false, Callback = function(on)
	pcall(function() Window:SetHideName(on) Window:SetHideAvatar(on) end)
end })

end

-- Misc tab ------------------------------------------------------------
local Misc = Window:CreateTab({ Name = "Misc", Desc = "Player, travel, staff, webhook, settings", Icon = "settings" })
local PlayerPage = Misc:CreateSubTab({ Name = "Player", Icon = "user" })
local TravelPage = Misc:CreateSubTab({ Name = "Travel", Icon = "map" })
local StaffPage = Misc:CreateSubTab({ Name = "Staff", Icon = "shield-alert" })
local HookPage = Misc:CreateSubTab({ Name = "Webhook", Icon = "webhook" })
local SetPage = Misc:CreateSubTab({ Name = "Settings", Icon = "sliders-horizontal" })

do
local MoveBox = PlayerPage:CreateGroupbox({ Name = "Movement", Side = "Left", Icon = "footprints" })
MoveBox:CreateToggle({ Name = "Anti AFK", Flag = "AntiAFK", CurrentValue = true })
MoveBox:CreateToggle({ Name = "Noclip", Flag = "Noclip", CurrentValue = false })
MoveBox:CreateToggle({ Name = "Infinite jump", Flag = "InfJump", CurrentValue = false })
MoveBox:CreateToggle({ Name = "Walk speed", Flag = "WalkSpeedOn", CurrentValue = false, Callback = function(on) if not on and Hum() then Hum().WalkSpeed = 16 end end })
MoveBox:CreateSlider({ Name = "Speed", Range = { 16, 120 }, Increment = 1, CurrentValue = 30, Flag = "WalkSpeed" })
MoveBox:CreateToggle({ Name = "Jump power", Flag = "JumpPowerOn", CurrentValue = false })
MoveBox:CreateSlider({ Name = "Power", Range = { 30, 200 }, Increment = 5, CurrentValue = 60, Flag = "JumpPower" })
MoveBox:CreateToggle({ Name = "Fly", Desc = "Move stick steers; look up or down to climb.", Flag = "Fly", CurrentValue = false, Callback = setFly })
MoveBox:CreateSlider({ Name = "Fly speed", Range = { 10, 150 }, Increment = 5, CurrentValue = 60, Flag = "FlySpeed" })

local ServerBox = PlayerPage:CreateGroupbox({ Name = "Server", Side = "Right", Icon = "server" })
ServerBox:CreateButton({ Name = "Rejoin", Callback = function() Window:Rejoin() end })
ServerBox:CreateButton({ Name = "Server hop", Callback = function() Window:ServerHop() end })
ServerBox:CreateButton({ Name = "Smallest server", Callback = function() Window:JoinLowestServer() end })
ServerBox:CreateToggle({ Name = "Auto rejoin on disconnect", Flag = "AutoRejoin", CurrentValue = false })
ServerBox:CreateToggle({ Name = "Auto server hop timer", Desc = "Hops to a new server on the interval below.", Flag = "AutoServerHop", CurrentValue = false })
ServerBox:CreateSlider({ Name = "Hop interval", Range = { 300, 7200 }, Increment = 60, CurrentValue = 1800, Suffix = " s", Flag = "ServerHopInterval" })

local TBox = TravelPage:CreateGroupbox({ Name = "Locations", Side = "Left", Icon = "map-pin" })
local function locationNames()
	local t = {} for _, p in ipairs(workspace.Proximity:GetChildren()) do table.insert(t, p.Name) end table.sort(t) return t
end
TBox:CreateSlider({ Name = "Travel speed", Range = { 20, 150 }, Increment = 5, CurrentValue = 70, Suffix = " st/s", Flag = "TweenSpeed", Desc = "Instant teleports get reverted by the server." })
TBox:CreateDropdown({ Name = "Destination", Options = locationNames(), Searchable = true, AllowNone = true, NoneText = "Pick a place", Flag = "TravelTarget" })
TBox:CreateButtonRow({
	{ Name = "Go", Style = "Primary", Callback = function()
		local p = workspace.Proximity:FindFirstChild(F("TravelTarget") or "")
		if p then task.spawn(travel, CFrame.new(p:GetPivot().Position + Vector3.new(0, 3, 5))) end
	end },
	{ Name = "Stop", Style = "Danger", Callback = cancelTravel },
})
TBox:CreateButton({ Name = "Refresh destinations", Callback = function() Flags.TravelTarget:SetOptions(locationNames()) end })

local IBox = TravelPage:CreateGroupbox({ Name = "Islands", Side = "Right", Icon = "globe" })
IBox:CreateDropdown({ Name = "Island", Options = IslandNames, AllowNone = true, NoneText = "Pick an island", Flag = "Island" })
IBox:CreateButton({ Name = "Travel to island", Style = "Primary", Callback = function()
	local n = F("Island")
	if n then task.spawn(function() local ok, r = invoke("PortalService", "TeleportToIsland", n) notify("Island", tostring(r), ok and "Success" or "Error") end) end
end })

local StBox = StaffPage:CreateGroupbox({ Name = "Staff watch", Side = "Left", Icon = "shield-alert" })
StBox:CreateToggle({ Name = "Watch for staff", Desc = "Group 35489258, rank 35 and up.", Flag = "StaffWatch", CurrentValue = true })
StBox:CreateDropdown({ Name = "When staff join", Options = { "Notify only", "Pause farming", "Leave (server hop)", "Keep farming" }, CurrentOption = "Pause farming", AllowNone = false, Flag = "StaffAction" })
StBox:CreateStatus({ Name = "Staff here", Style = "Badge", Update = function() local s = staffInServer() return s and ("<Error>" .. s.Name .. "</Error>") or "<Success>None</Success>" end })

local HBox = HookPage:CreateGroupbox({ Name = "Discord webhook", Side = "Left", Icon = "webhook" })
HBox:CreateInput({ Name = "Webhook URL", PlaceholderText = "https://discord.com/api/webhooks/...", Flag = "WebhookURL" })
HBox:CreateToggle({ Name = "Ore gain alerts", Flag = "WebhookOres", CurrentValue = false })
HBox:CreateDropdown({ Name = "Alert ores", Options = OreNames, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "None", Flag = "WebhookOreList" })
HBox:CreateToggle({ Name = "Forged item alerts", Flag = "WebhookForge", CurrentValue = false })
HBox:CreateToggle({ Name = "Hide my name", Flag = "WebhookHideName", CurrentValue = false })
HBox:CreateColorPicker({ Name = "Embed color", Color = Color3.fromRGB(230, 230, 230), Flag = "WebhookColor" })
HBox:CreateButton({ Name = "Test webhook", Callback = function()
	local ok = webhook("Webhook test", { { name = "Status", value = "Working" } })
	notify("Webhook", ok and "Sent" or "Failed (check the URL)", ok and "Success" or "Error")
end })

end

do
-- Runes ----------------------------------------------------------------
local RunePage = Farm:CreateSubTab({ Name = "Runes", Icon = "sparkles" })
local EquipData = require(DataFolder.Equipments)
local function runeTargets()
	local out, d = {}, Data()
	if not d then return out end
	local function add(e, label)
		local ok, slots = pcall(EquipData.GetRuneSlots, EquipData, e)
		if ok and slots and slots > 0 then out[#out + 1] = { id = e.GUID or e.Name, label = ("%s (%d/%d)"):format(label, #(e.Runes or {}), slots), e = e } end
	end
	if type(d.Equipped.Pickaxe) == "table" then add(d.Equipped.Pickaxe, tostring(d.Equipped.Pickaxe.Name or "Pickaxe")) end
	for _, e in ipairs(d.Inventory.Equipments or {}) do if e.Type then add(e, ("%s Q%d"):format(e.Type, math.floor(e.Quality or 0))) end end
	return out
end
local function runeLabels() local t = {} for _, x in ipairs(runeTargets()) do t[#t + 1] = x.label end return t end
local function findTarget(label) for _, x in ipairs(runeTargets()) do if x.label == label then return x end end end
local function runesOf(id)
	local out = {}
	for _, m in ipairs(Data() and Data().Inventory.Misc or {}) do if m.GUID and m.Id == id then out[#out + 1] = m end end
	return out
end
local runeIds = {}
for k, v in pairs(ItemTypes()) do if type(v) == "table" and v[1] == "Rune" then runeIds[#runeIds + 1] = k end end
table.sort(runeIds)
local RuneSvc = Knit.GetService("RuneService")
local SmithSvc = Knit.GetService("RunesmithService")

local RA = RunePage:CreateGroupbox({ Name = "Attach / detach", Side = "Left", Icon = "link" })
RA:CreateParagraph({ Name = "Slots", Content = "Only gear with rune slots is listed. At upgrade 0 weapons and armor had 0 slots in testing; the pickaxe had 3." })
RA:CreateDropdown({ Name = "Gear", Options = runeLabels(), AllowNone = true, NoneText = "Pick gear", Flag = "RuneGear" })
RA:CreateDropdown({ Name = "Rune", Options = runeIds, AllowNone = true, Searchable = true, NoneText = "Pick rune", Flag = "RuneAttachId" })
RA:CreateButton({ Name = "Refresh gear", Callback = function() Flags.RuneGear:SetOptions(runeLabels()) end })
RA:CreateLabel({ Text = "-", Update = function()
	local t, id = findTarget(F("RuneGear") or ""), F("RuneAttachId")
	if not t or not id then return "Pick gear and a rune" end
	local r = runesOf(id)[1]
	if not r then return "You have no " .. id end
	local ok, _, price = pcall(function() return RuneSvc:GetPriceInfo(t.id, r.GUID, "Attach"):await() end)
	return ok and price and ("Attach cost: %s gold"):format(tostring(price)) or "This rune can't go on that gear"
end, UpdateRate = 3 })
RA:CreateButton({ Name = "Attach", Style = "Primary", Callback = function()
	local t, id = findTarget(F("RuneGear") or ""), F("RuneAttachId")
	local r = id and runesOf(id)[1]
	if not t or not r then notify("Runes", "Pick gear and a rune you own", "Warning") return end
	task.spawn(function()
		local _, ok = RuneSvc:PurchaseAttach(t.id, r.GUID):await()
		notify("Runes", ok and ("Attached " .. id) or "Attach failed", ok and "Success" or "Error")
		Flags.RuneGear:SetOptions(runeLabels())
	end)
end })
RA:CreateButton({ Name = "Detach all from gear", Style = "Danger", Confirm = true, Callback = function()
	local t = findTarget(F("RuneGear") or "")
	if not t then return end
	task.spawn(function()
		for _, r in ipairs(t.e.Runes or {}) do
			local rid = type(r) == "table" and (r.GUID or r.Id) or r
			local _, ok = RuneSvc:PurchaseDetach(t.id, rid):await()
			if not ok then notify("Runes", "Detach failed for " .. tostring(rid), "Error") end
		end
		Flags.RuneGear:SetOptions(runeLabels())
	end)
end })

local RS2 = RunePage:CreateGroupbox({ Name = "Runesmith", Side = "Right", Icon = "dices" })
RS2:CreateStatus({ Name = "Runesmith", Style = "Badge", UpdateRate = 10, Update = function()
	local ok, _, st = pcall(function() return SmithSvc:GetState():await() end)
	if not ok or type(st) ~= "table" then return "<Muted>Unknown</Muted>" end
	return st.Active and "<Success>Here</Success>" or "<Warning>Not here</Warning>"
end })
RS2:CreateDropdown({ Name = "Rune type", Options = runeIds, AllowNone = true, Searchable = true, NoneText = "Pick rune", Flag = "SmithRune" })
RS2:CreateDropdown({ Name = "Reroll", Options = { "Values", "Traits" }, CurrentOption = "Values", AllowNone = false, Flag = "SmithMode" })
RS2:CreateStepper({ Name = "Rolls", Range = { 1, 50 }, Increment = 1, CurrentValue = 1, Flag = "SmithRolls" })
RS2:CreateToggle({ Name = "Apply after rolling", Flag = "SmithApply", CurrentValue = false })
local smithLog = RS2:CreateLog({ Name = "Runesmith log", MaxRows = 6 })
RS2:CreateButton({ Name = "Roll", Style = "Primary", Callback = function()
	local id = F("SmithRune")
	local r = id and runesOf(id)[1]
	if not r then notify("Runesmith", "Pick a rune you own", "Warning") return end
	task.spawn(function()
		for i = 1, F("SmithRolls") or 1 do
			local _, res = SmithSvc:Roll(r.GUID, F("SmithMode") or "Values", {}):await()
			smithLog:Push(("Roll %d: %s"):format(i, type(res) == "table" and tostring(res.Message or (res.Ok and "ok")) or tostring(res)))
			if type(res) == "table" and res.Ok == false then break end
			task.wait(0.4)
		end
		if F("SmithApply") then local _, res = SmithSvc:Apply(r.GUID):await() smithLog:Push("Apply: " .. tostring(type(res) == "table" and (res.Message or res.Ok) or res)) end
	end)
end })

do
	local QPage = Farm:CreateSubTab({ Name = "Quests", Icon = "scroll" })
	local QB = QPage:CreateGroupbox({ Name = "Auto quest", Side = "Left", Icon = "scroll" })
	QB:CreateToggle({ Name = "Auto quest", Desc = "Kill, mine, collect, talk and forge objectives, then turns in.", Flag = "AutoQuest", CurrentValue = false })
	QB:CreateToggle({ Name = "Do objectives", Flag = "QuestObjectives", CurrentValue = true })
	QB:CreateToggle({ Name = "Turn in finished quests", Flag = "QuestTurnIn", CurrentValue = true })
	QB:CreateToggle({ Name = "Forge for forge quests", Desc = "Uses your biggest ore stack.", Flag = "QuestForge", CurrentValue = false })
	QB:CreateToggle({ Name = "Travel to the quest's island", Flag = "QuestTravel", CurrentValue = false })
	local names = {}
	for k in pairs(Data() and Data().Quests or {}) do names[#names + 1] = k end
	table.sort(names)
	local qf = QB:CreateDropdown({ Name = "Only these quests", Options = names, MultipleOptions = true, AllowNone = true, Searchable = true, NoneText = "All quests", Flag = "QuestFilter" })
	QB:CreateButton({ Name = "Refresh quests", Callback = function()
		local t = {} for k in pairs(Data().Quests or {}) do t[#t + 1] = k end table.sort(t) qf:SetOptions(t)
	end })
	QB:CreateButton({ Name = "Turn in all finished now", Callback = function()
		task.spawn(function() for n, q in pairs(Data().Quests or {}) do if questDone(q) then local ok = turnIn(n) qlog((ok and "Turned in " or "Couldn't turn in ") .. n) end end end)
	end })
	QB:CreateStatus({ Name = "Now", Style = "Row", Update = function() return tostring(Hub.QuestNow or "-") end })
	local QL = QPage:CreateGroupbox({ Name = "Quest list", Side = "Right", Icon = "list" })
	QL:CreateStatusList({ Name = "Progress", MaxRows = 10, EmptyText = "No quests", Update = function()
		local rows = {}
		for n, q in pairs(Data() and Data().Quests or {}) do
			local parts = {}
			for _, p in pairs(q.Progress or {}) do parts[#parts + 1] = ("%s %s %d/%d"):format(tostring(p.questType), tostring(p.target), p.currentProgress or 0, p.requiredAmount or 1) end
			rows[#rows + 1] = { Text = n .. ": " .. table.concat(parts, ", "), Value = questDone(q) and "Done" or "", Tone = questDone(q) and "Success" or nil }
		end
		return rows
	end })
	QL:CreateStatusList({ Name = "Quest log", MaxRows = 8, EmptyText = "Nothing yet", Update = function()
		local rows = {} for _, l in ipairs(Hub.QuestLog) do rows[#rows + 1] = l end return rows
	end })
end

local ClaimPage = Misc:CreateSubTab({ Name = "Claims", Icon = "gift" })
local function claimAll()
	local res = {}
	local function try(label, service, name, ...)
		local ok, a, b = invoke(service, name, ...)
		local msg = type(a) == "table" and (a.Message or (a.Ok and "ok") or "done") or tostring(a)
		if b ~= nil then msg = msg .. " " .. tostring(b) end
		table.insert(res, label .. ": " .. (ok and msg or "error"))
	end
	if F("ClaimMail") then try("Mail", "MailService", "ClaimAll") end
	if F("ClaimLevel") then try("Level rewards", "LevelRewardsService", "ClaimAll") end
	if F("ClaimDaily") then for day = 1, 7 do invoke("DailyLoginService", "Claim", day) end table.insert(res, "Daily login: checked days 1-7") end
	if F("ClaimCodex") then try("Codex", "CodexService", "ClaimAll") end
	if F("ClaimSeasonal") then try("Event milestones", "SeasonalEventService", "ClaimAllMilestones") try("Event quests", "SeasonalEventService", "ClaimAll") end
	if F("ClaimAltar") then try("Twilight altar", "TwilightAltarService", "ClaimDaily") end
	if F("ClaimGroup") then try("Group reward", "GroupRewardService", "Claim") end
	return res
end
local CBox = ClaimPage:CreateGroupbox({ Name = "Auto claim", Side = "Left", Icon = "gift" })
CBox:CreateToggle({ Name = "Auto claim every 5 min", Flag = "AutoClaim", CurrentValue = false })
CBox:CreateToggle({ Name = "Mail", Flag = "ClaimMail", CurrentValue = true })
CBox:CreateToggle({ Name = "Level rewards", Flag = "ClaimLevel", CurrentValue = true })
CBox:CreateToggle({ Name = "Daily login", Flag = "ClaimDaily", CurrentValue = true })
CBox:CreateToggle({ Name = "Codex", Flag = "ClaimCodex", CurrentValue = true })
CBox:CreateToggle({ Name = "Event quests and milestones", Flag = "ClaimSeasonal", CurrentValue = true })
CBox:CreateToggle({ Name = "Twilight altar daily", Flag = "ClaimAltar", CurrentValue = true })
CBox:CreateToggle({ Name = "Group reward", Flag = "ClaimGroup", CurrentValue = true })
local claimLog = ClaimPage:CreateGroupbox({ Name = "Results", Side = "Right", Icon = "list" }):CreateLog({ Name = "Claim log", MaxRows = 10, Timestamps = true })
CBox:CreateButton({ Name = "Claim now", Style = "Primary", Callback = function()
	task.spawn(function() for _, line in ipairs(claimAll()) do claimLog:Push(line) end end)
end })
local CodeBox = ClaimPage:CreateGroupbox({ Name = "Codes", Side = "Right", Icon = "ticket" })
CodeBox:CreateInput({ Name = "Codes", PlaceholderText = "CODE1, CODE2, ...", Flag = "CodeList" })
CodeBox:CreateButton({ Name = "Redeem all", Callback = function()
	task.spawn(function()
		for code in tostring(F("CodeList") or ""):gmatch("[^,%s]+") do
			local ok, r = invoke("CodeService", "RedeemCode", code)
			claimLog:Push(code .. ": " .. tostring(type(r) == "table" and r.Message or r))
			task.wait(0.5)
		end
	end)
end })
task.spawn(function()
	while Hub.Running do
		if F("AutoClaim") then for _, line in ipairs(claimAll()) do claimLog:Push(line) end end
		for _ = 1, 300 do if not Hub.Running then break end task.wait(1) end
	end
end)

end

local DiagBox = SetPage:CreateGroupbox({ Name = "Runtime", Side = "Left", Icon = "activity" })
DiagBox:CreateStatus({ Name = "State", Style = "Row", Pin = true, Update = function() return Hub.State end })
DiagBox:CreateStatus({ Name = "Target", Style = "Row", Update = function() return Hub.Target end })
DiagBox:CreateStatus({ Name = "Last error", Style = "Row", Update = function() return Hub.LastError end })
DiagBox:CreateStatus({ Name = "Drawing API", Style = "Row", Value = hasDrawing and "<Success>Yes</Success>" or "<Warning>No</Warning>" })
local function emergencyStop()
	for _, f in ipairs(AutoToggles) do if Flags[f] and Flags[f].Value then Flags[f]:Set(false) end end
	cancelTravel() release() cancelForge()
	notify("Stopped", "All automation is off.", "Warning")
end
DiagBox:CreateKeybind({ Name = "Emergency stop", CurrentKeybind = "F8", Flag = "StopKey", Callback = emergencyStop })
DiagBox:CreateKeybind({ Name = "Unload", CurrentKeybind = "F9", Flag = "UnloadKey", Callback = function() Hub.Unload() end })
DiagBox:CreateButton({ Name = "Emergency stop", Style = "Danger", Callback = emergencyStop })
DiagBox:CreateButton({ Name = "Unload hub", Style = "Danger", Confirm = true, Callback = function() Hub.Unload() end })
SetPage:CreateConfigManager({ Side = "Right" })
SetPage:CreateThemeManager({ Side = "Right" })

-- ============================================================ Loops
task.spawn(brain)
task.spawn(function()
	while Hub.Running do
		if F("AutoSkillZ") or F("AutoSkillX") then pcall(weaponSkillStep) end
		task.wait(0.5)
	end
end)
task.spawn(function()
	local lastHop = tick()
	while Hub.Running do
		if F("AutoServerHop") and tick() - lastHop >= (F("ServerHopInterval") or 1800) then
			lastHop = tick()
			Window:ServerHop()
		end
		task.wait(5)
	end
end)
conn(workspace.Debris.ChildAdded:Connect(function(v)
	task.spawn(function()
		setthreadidentity(8)
		if not F("AutoBreakMold") then return end
		if not v:IsA("Model") then return end
		local cd, t1 = nil, tick()
		while not cd and tick() - t1 < 2 do
			cd = v:FindFirstChild("ClickDetector")
			if not cd then task.wait(0.05) end
		end
		if not cd then return end
		for _ = 1, 3 do
			if not v.Parent then break end
			pcall(fireclickdetector, cd)
			task.wait(0.35)
		end
	end)
end))
task.spawn(function()
	while Hub.Running do
		pcall(updateEspList)
		task.wait(0.25)
	end
end)
task.spawn(function()
	local lastEq = Data() and #Data().Inventory.Equipments or 0
	while Hub.Running do
		pcall(webhookStep)
		pcall(function()
			local eqs = Data().Inventory.Equipments
			if #eqs > lastEq and F("WebhookForge") then
				local e = eqs[#eqs]
				webhook("Forged: " .. tostring(e.Type), { { name = "Quality", value = ("%.1f"):format(e.Quality or 0), inline = true }, { name = "Main ore", value = tostring(e.Ore), inline = true } })
			end
			lastEq = #eqs
		end)
		local s = F("StaffWatch") and staffInServer()
		local act = F("StaffAction")
		Hub.Paused = s ~= nil and act == "Pause farming"
		if s and not Hub.StaffSeen then
			Hub.StaffSeen = true
			notify("Staff in server", s.Name, "Warning")
			if act == "Leave (server hop)" then Window:ServerHop() end
		elseif not s then Hub.StaffSeen = false end
		task.wait(2)
	end
end)

function Hub.Unload()
	Hub.Running = false
	cancelTravel() release() setFly(false) setPerfect(false) fullbright(false) lowGraphics(false)
	for _, c in ipairs(Hub.Conns) do pcall(function() c:Disconnect() end) end
	for m in pairs(ESP.objs) do killEsp(m) end
	for _, c in pairs(parryWatch) do pcall(function() c:Disconnect() end) end
	espFolder:Destroy()
	pcall(function() Window:Destroy() end)
	getgenv().ForgeHub = nil
end

setPerfect(true)
Window:LoadAutoload()
notify("The Forge", "Hub loaded. F8 stops everything, F9 unloads.", "Success")
return Hub
