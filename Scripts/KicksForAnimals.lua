if getgenv().VoidHubKFA then pcall(getgenv().VoidHubKFA.Unload) end
local Hub = { Running = true, Conns = {}, Log = {}, Stats = { Kicks = 0, Perfect = 0, Sold = 0, Money0 = 0, T0 = os.clock() } }
getgenv().VoidHubKFA = Hub

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local RS = game:GetService("ReplicatedStorage")
local VirtualUser = game:GetService("VirtualUser")
local GuiService = game:GetService("GuiService")
local TeleportService = game:GetService("TeleportService")
local HttpService = game:GetService("HttpService")
local LP = Players.LocalPlayer

local function conn(c) table.insert(Hub.Conns, c) return c end
local function log(s) table.insert(Hub.Log, 1, os.date("%X ") .. tostring(s)) if #Hub.Log > 60 then table.remove(Hub.Log) end end
local function char() return LP.Character end
local function root() local c = char() return c and c:FindFirstChild("HumanoidRootPart") end
local function hum() local c = char() return c and c:FindFirstChildOfClass("Humanoid") end
local function money() local l = LP:FindFirstChild("leaderstats") local m = l and l:FindFirstChild("Money") return m and m.Value or 0 end

conn(LP.Idled:Connect(function() pcall(function() VirtualUser:CaptureController() VirtualUser:ClickButton2(Vector2.new()) end) end))

local function wait4(parent, name, t)
	local o = parent:WaitForChild(name, t or 15)
	return o
end
local KickFolder = wait4(RS, "SKFA_Kick")
local K = KickFolder and wait4(wait4(KickFolder, "Remotes"), "Kick")
local Config = KickFolder and require(wait4(KickFolder, "Config"))
local Econ = wait4(RS, "SKFA_EconRemotes")
local ShopR = RS:FindFirstChild("SKFA_Shop") and RS.SKFA_Shop:FindFirstChild("Remotes")
local ItemsR = RS:FindFirstChild("SKFA_Items") and RS.SKFA_Items:FindFirstChild("Remotes")
local IndexR = RS:FindFirstChild("SKFA_Index") and RS.SKFA_Index:FindFirstChild("Remotes")
local ItemsConfig = RS:FindFirstChild("SKFA_Items") and require(RS.SKFA_Items.Config)
local PetsFn = Econ and Econ:FindFirstChild("GetPets")
assert(K and Config and Econ, "Kicks For Animals remotes not found")

local Pads = {
	Strip = Vector3.new(0, 17, 6),
	Sell = Vector3.new(-57, 17, 19),
	Shop = Vector3.new(57, 17, 19),
	Items = Vector3.new(85, 17, 19),
}
local Biomes = { "Forest", "Savanna", "Desert", "Jungle", "PirateCove", "FrostyTundra", "MistyMarsh", "ThunderCanyon", "BlossomGardens", "GlowcapGrotto" }
local BarbellCost = { 1000, 15000, 22500, 34000, 51000, 76000, 114000, 171000, 256000, 384000, 577000 }

local origZone = getgenv().KFA_origZone or Config.InKickZone
getgenv().KFA_origZone = origZone

local Library = loadstring(game:HttpGet("https://raw.githubusercontent.com/voidhub9-dotcom/VoidHub-UI/main/Source.lua"))()
local Window = Library:CreateVoidHubWindow({
	Name = "VoidHub", Title = "VoidHub", LoadingTitle = "VoidHub",
	ToggleUIKeybind = "RightControl",
	ConfigurationSaving = { Enabled = true, FolderName = "VoidHub_KFA" },
	Home = { Welcome = "Kicks For Animals" },
})
Hub.Window = Window
local function F(flag)
	local f = Window.Flags[flag]
	if not f then return nil end
	if f.Value ~= nil then return f.Value end
	if f.Get then
		local ok, g = pcall(f.Get, f)
		if ok then if type(g) == "table" then return g[1] end return g end
	end
end

Config.InKickZone = function(...)
	if Hub.Running and F("AutoKick") then return false end
	return origZone(...)
end

local function walkTo(pos, within)
	within = within or 3
	local r, h = root(), hum()
	if not (r and h) then return false end
	local t0 = os.clock()
	while Hub.Running and ((r.Position - pos) * Vector3.new(1, 0, 1)).Magnitude > within and os.clock() - t0 < 12 do
		h:MoveTo(pos)
		task.wait(0.2)
		r = root() if not r then return false end
	end
	if ((r.Position - pos) * Vector3.new(1, 0, 1)).Magnitude > within then
		r.CFrame = CFrame.new(pos)
		task.wait(0.4)
	end
	return ((root().Position - pos) * Vector3.new(1, 0, 1)).Magnitude <= within + 2
end

local function inStrip()
	local r = root()
	if not r then return false end
	local p = r.Position
	return math.abs(p.X) <= 46 and p.Z >= 1 and p.Z <= 11 and math.abs(p.Y - 16) < 8
end
local function toStrip()
	if inStrip() then return true end
	return walkTo(Pads.Strip, 2)
end

local function waitServerTime(target)
	while Hub.Running and workspace:GetServerTimeNow() < target - 0.004 do RunService.Heartbeat:Wait() end
end

local function perfectStop(b)
	local now = workspace:GetServerTimeNow()
	local startDt, endDt
	for dt = 0.1, 2.5, 0.002 do
		local x = Config.Needle(now + dt, b.T0, b.Phase0)
		if Config.Rating(x) == 1 then
			if not startDt then startDt = dt end
			endDt = dt
		elseif startDt then
			break
		end
	end
	if not startDt then return now + 0.5 end
	return now + (startDt + endDt) / 2
end

local lastKick = 0
local function kickOnce()
	if F("AutoLucky") and (LP:GetAttribute("SKFA_LuckyThrows") or 0) > 0 and not LP:GetAttribute("SKFA_LuckyEquipped") and (LP:GetAttribute("KickPower") or 0) >= (F("LuckyMinPower") or 0) then
		pcall(function() K:InvokeServer("Lucky") end)
	end
	local ok, b = pcall(function() return K:InvokeServer("Begin") end)
	if not ok or type(b) ~= "table" then return false, "begin error" end
	if not b.ok then return false, b.reason or "begin refused" end
	local target = perfectStop(b)
	waitServerTime(target)
	local stop = workspace:GetServerTimeNow()
	local x = Config.Needle(stop, b.T0, b.Phase0)
	local ok2, rel = pcall(function() return K:InvokeServer("Release", { StopTime = stop, X = x }) end)
	if not ok2 or type(rel) ~= "table" or not rel.ok then
		pcall(function() K:InvokeServer("Done") end)
		return false, "release failed"
	end
	Hub.Stats.Kicks += 1
	if rel.Rating == 1 then Hub.Stats.Perfect += 1 end
	local pick, crack
	pcall(function() pick = K:InvokeServer("Pick", { Egg = 1 }) end)
	Hub.LastPick = pick
	pcall(function() crack = K:InvokeServer("Crack", { Taps = F("EggTaps") or 98 }) end)
	pcall(function() K:InvokeServer("Return") end)
	pcall(function() K:InvokeServer("Done") end)
	lastKick = os.clock()
	Hub.LastKick = { Distance = rel.Distance, Rating = rel.Rating, Biome = rel.Biome, Luck = rel.Luck, Pet = pick and pick.PoolName, Egg = crack and crack.Level, Mult = crack and crack.Mult }
	return true, rel
end

local function incomeOf(p) return math.max(1, math.floor(math.max(1, p.OneIn or 1) ^ 0.55 * 2 * (p.Size or 1) + 0.5)) end
local function myBase()
	local id = LP:GetAttribute("BaseId")
	local lobby = workspace:FindFirstChild("SKFA_Map") and workspace.SKFA_Map:FindFirstChild("Lobby")
	local bases = lobby and lobby:FindFirstChild("Bases")
	return id and bases and bases:FindFirstChild("Base" .. tostring(id))
end
local function padPoint()
	local base = myBase()
	local pad = base and base:FindFirstChild("Pad")
	if not pad then return nil end
	local rx = (math.random() - 0.5) * math.max(2, pad.Size.X - 8)
	local rz = (math.random() - 0.5) * math.max(2, pad.Size.Z - 8)
	return pad.CFrame:PointToWorldSpace(Vector3.new(rx, pad.Size.Y / 2, rz))
end

local function getPets()
	local ok, d = pcall(function() return PetsFn:InvokeServer() end)
	if ok and type(d) == "table" and type(d.Pets) == "table" then return d.Pets, d.Max or 15 end
end

local function organizePets()
	local pets, max = getPets()
	if not pets then return 0, 0, "no pet data" end
	table.sort(pets, function(a, b) return incomeOf(a) > incomeOf(b) end)
	local placed, loose = {}, {}
	for _, p in ipairs(pets) do if p.Placed then placed[#placed + 1] = p else loose[#loose + 1] = p end end
	local swapped = 0
	if F("AutoPlace") then
		table.sort(placed, function(a, b) return incomeOf(a) < incomeOf(b) end)
		local i = 1
		for _, p in ipairs(loose) do
			if #placed < max then
				local pt = padPoint()
				if pt then
					local ok, r1 = pcall(function() return Econ.PlacePet:InvokeServer(p.Id, pt) end)
					if ok and r1 then p.Placed = true placed[#placed + 1] = p swapped += 1 end
				end
			elseif placed[i] and incomeOf(p) > incomeOf(placed[i]) then
				local low = placed[i]
				local ok0 = pcall(function() return Econ.PetAction:InvokeServer(low.Id, "PickUp") end)
				local pt = padPoint()
				if ok0 and pt then
					local ok, r1 = pcall(function() return Econ.PlacePet:InvokeServer(p.Id, pt) end)
					if ok and r1 then p.Placed = true low.Placed = false placed[i] = p swapped += 1 end
				end
				i += 1
			end
		end
	end
	local sold, total = 0, 0
	if F("AutoSell") then
		local ids = {}
		local keepTier = F("KeepTier") or 8
		local fresh = getPets()
		if fresh then
			for _, p in ipairs(fresh) do
				if not p.Placed and (p.Tier or 1) < keepTier then ids[#ids + 1] = p.Id end
			end
		end
		if #ids > 0 then
			local ok, a, b2, b3 = pcall(function() return Econ.SellPets:InvokeServer(ids) end)
			if ok and a == true then sold = tonumber(b3) or #ids total = tonumber(b2) or 0 end
		end
	end
	return swapped, sold, total
end

local function backpackCount() return LP:GetAttribute("BackpackCount") or 0 end

local lastDaily, lastIndex, lastItems, lastPotion, lastOrganize = 0, 0, 0, 0, 0
local function dailyStep()
	if not ShopR or os.clock() - lastDaily < 90 then return end
	lastDaily = os.clock()
	local ok, st = pcall(function() return ShopR.GetState:InvokeServer() end)
	if not (ok and type(st) == "table") then return end
	if F("AutoDaily") and st.CanClaim then
		local ok2, r = pcall(function() return ShopR.ClaimDaily:InvokeServer() end)
		if ok2 and type(r) == "table" and r.ok then log("daily claimed: " .. tostring(r.prize)) end
	end
	if F("AutoPotions") then
		local potions = st.Potions or {}
		if (potions.Luck or 0) > 0 and (LP:GetAttribute("ShopLuckUntil") or 0) < workspace:GetServerTimeNow() then
			pcall(function() ShopR.UsePotion:InvokeServer("Luck") end) log("used luck potion")
		end
		if (potions.Money or 0) > 0 and (LP:GetAttribute("ShopMoneyUntil") or 0) < workspace:GetServerTimeNow() then
			pcall(function() ShopR.UsePotion:InvokeServer("Money") end) log("used money potion")
		end
	end
end
local function indexStep()
	if not IndexR or not F("AutoIndex") or os.clock() - lastIndex < 120 then return end
	lastIndex = os.clock()
	for _, b in ipairs(Biomes) do
		local ok, r = pcall(function() return IndexR.Claim:InvokeServer(b) end)
		if ok and r == true then log("index claimed: " .. b) end
	end
end
local function indexUnlockAll()
	if not IndexR then return end
	local ok, Rolls = pcall(require, RS.SKFA_Kick.Rolls)
	if not ok or not Rolls or not Rolls.Tiers then log("index unlock: no Rolls") return end
	local count = 0
	for biome, tiers in pairs(Rolls.Tiers) do
		for _, petData in pairs(tiers) do
			if type(petData) == "table" and petData.Name then
				local key = biome .. "/" .. petData.Name:gsub(" ", "")
				pcall(function() IndexR.Seen:FireServer(key) end)
				count += 1
				task.wait(0.03)
			end
		end
	end
	task.wait(0.5)
	local claimed = 0
	for _, b in ipairs(Biomes) do
		local ok2, r = pcall(function() return IndexR.Claim:InvokeServer(b) end)
		if ok2 and r == true then claimed += 1 end
	end
	log(("index: marked %d pets, claimed %d biomes"):format(count, claimed))
end
local function itemsStep()
	if not ItemsR or not ItemsConfig or not F("AutoItems") or os.clock() - lastItems < 20 then return end
	lastItems = os.clock()
	local ok, st = pcall(function() return ItemsR.GetItems:InvokeServer() end)
	if not (ok and type(st) == "table") then return end
	local owned = st.Owned or {}
	local bestKey, bestLuck
	for _, it in ipairs(ItemsConfig.List) do
		local have = owned[it.Key] or it.Price == 0
		if not have and it.Price <= (st.Money or money()) then
			local ok2 = pcall(function() return ItemsR.BuyItem:InvokeServer(it.Key) end)
			if ok2 then log("bought item " .. it.Name) have = true end
		end
		if have and (not bestLuck or it.Luck > bestLuck) then bestKey, bestLuck = it.Key, it.Luck end
	end
	if bestKey and st.Equipped ~= bestKey then pcall(function() ItemsR.EquipItem:InvokeServer(bestKey) end) log("equipped " .. bestKey) end
end

local function stationAnchor()
	local base = myBase()
	local st = base and base:FindFirstChild("SquatStation")
	return st and st:FindFirstChild("PromptAnchor")
end
local function holdPrompt(p, t)
	if not p then return end
	pcall(function() p:InputHoldBegin() end)
	task.wait(t or (p.HoldDuration + 0.2))
	pcall(function() p:InputHoldEnd() end)
end
local PPS = game:GetService("ProximityPromptService")
local function trainStep()
	local a = stationAnchor()
	if not a then return false end
	local r = root()
	if r then
		local d = (r.Position - a.Position).Magnitude
		if d > 7 or d < 1.5 then walkTo(a.Position + Vector3.new(-3, -1.5, 1), 2) end
	end
	local c = char()
	if c and c:GetAttribute("Squatting") ~= true then
		local sp = a:FindFirstChild("SquatPrompt")
		if sp then
			sp.Style = Enum.ProximityPromptStyle.Custom
			sp.Enabled = false
			task.wait(0.2)
			sp.Enabled = true
			local shown = false
			local cn = PPS.PromptShown:Connect(function(p) if p == sp then shown = true end end)
			local t0 = os.clock()
			while not shown and os.clock() - t0 < 4 do task.wait(0.1) end
			cn:Disconnect()
			if shown then holdPrompt(sp, sp.HoldDuration + 0.3) task.wait(0.5) end
		end
	end
	return true
end
local function upgradeBarbell()
	local base = myBase()
	local st = base and base:FindFirstChild("SquatStation")
	local sign = st and st:FindFirstChild("UpgradeSign")
	local cd = sign and sign:FindFirstChildWhichIsA("ClickDetector", true)
	if not cd then return end
	local lvl = LP:GetAttribute("Barbell") or 0
	local cost = BarbellCost[lvl + 1]
	if not cost or money() < cost then return end
	local r = root()
	if r and (sign:GetPivot().Position - r.Position).Magnitude > cd.MaxActivationDistance - 3 then
		walkTo(sign:GetPivot().Position - Vector3.new(0, 0, 0) + Vector3.new(0, 1, 6), 5)
	end
	pcall(fireclickdetector, cd)
	task.wait(0.8)
	local now = LP:GetAttribute("Barbell") or 0
	log(now > lvl and ("barbell upgraded to level " .. now) or ("barbell upgrade did nothing at level " .. lvl))
	if F("AutoKick") and not inStrip() then toStrip() end
end

Hub.Stats.Taps = 0
if Econ:FindFirstChild("TrainBoost") then
	conn(Econ.TrainBoost.OnClientEvent:Connect(function(kind, id)
		if not (Hub.Running and F("AutoBoostTap")) then return end
		if kind == "spawn" and type(id) == "number" then
			Hub.Stats.Taps += 1
			pcall(function() Econ.TrainBoost:FireServer("tap", id) end)
		end
	end))
end

task.spawn(function()
	while Hub.Running do
		local ok, err = pcall(function()
			local mode = F("FarmMode") or "Kick"
			if mode == "Balanced" then
				local tm, km = (F("TrainMin") or 3) * 60, (F("KickMin") or 2) * 60
				mode = (os.clock() % (tm + km)) < tm and "Train" or "Kick"
			end
			if mode == "Train" and F("AutoTrain") then
				trainStep()
				task.wait(1)
			elseif F("AutoKick") then
				if backpackCount() >= (F("SellAt") or 30) and F("AutoSell") then
					Hub.sellNow()
				end
				if not toStrip() then task.wait(1) return end
				local c = char()
				if c and c:GetAttribute("Squatting") == true then pcall(function() Econ.SquatStop:FireServer() end) task.wait(0.5) end
				local ok2, why = kickOnce()
				if not ok2 then
					if why == "BackpackFull" then Hub.sellNow() end
					task.wait(why == "Cooldown" and 0.3 or 1)
				else
					task.wait(math.max(0, (Config.Kick and Config.Kick.Cooldown or 1.5) + 0.1 - (os.clock() - lastKick)))
				end
			else
				task.wait(0.5)
			end
		end)
		if not ok then log("farm: " .. tostring(err)) task.wait(1) end
		task.wait()
	end
end)

function Hub.sellNow()
	local sw, sold, total = organizePets()
	if sold == 0 and F("AutoSell") and backpackCount() > 0 then
		local r = root()
		local keep = r and r.Position
		walkTo(Pads.Sell, 5)
		sw, sold, total = organizePets()
		if keep and not inStrip() then walkTo(keep, 4) end
	end
	if sold and sold > 0 then Hub.Stats.Sold += sold log(("sold %d pets for %s, placed/swapped %s"):format(sold, tostring(total), tostring(sw))) end
	return sold, total
end

task.spawn(function()
	while Hub.Running do
		pcall(dailyStep)
		pcall(indexStep)
		pcall(itemsStep)
		if F("AutoUpgrade") and os.clock() - lastPotion > 15 then lastPotion = os.clock() pcall(upgradeBarbell) end
		if F("AutoPlace") and os.clock() - lastOrganize > 45 then lastOrganize = os.clock() pcall(organizePets) end
		task.wait(2)
	end
end)

local function hop()
	local ok, body = pcall(function() return game:HttpGet(("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&limit=100"):format(game.PlaceId)) end)
	if not ok then return "server list failed" end
	local list = {}
	for _, s in ipairs(HttpService:JSONDecode(body).data or {}) do if s.id ~= game.JobId and s.playing < s.maxPlayers then list[#list + 1] = s.id end end
	if #list == 0 then return "no other server" end
	TeleportService:TeleportToPlaceInstance(game.PlaceId, list[math.random(#list)], LP)
	return "hopping"
end
conn(GuiService.ErrorMessageChanged:Connect(function(msg)
	if Hub.Running and F("AutoRejoin") and msg and msg ~= "" then
		task.wait(2)
		pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LP) end)
		task.wait(8)
		pcall(function() TeleportService:Teleport(game.PlaceId, LP) end)
	end
end))

local function act(fn, ...)
	local a = table.pack(...)
	task.spawn(function()
		local ok, res = pcall(fn, table.unpack(a, 1, a.n))
		local text = ok and tostring(res) or ("error: " .. tostring(res))
		log(text)
		pcall(function() Library:Notify({ Title = "VoidHub", Content = text, Duration = 4 }) end)
	end)
end

local Farm = Window:CreateTab({ Name = "Farm", Desc = "Perfect kicks, training, selling", Icon = "zap" })
local KickSub = Farm:CreateSubTab({ Name = "Kick", Icon = "target" })
local TrainSub = Farm:CreateSubTab({ Name = "Train", Icon = "dumbbell" })

local kg = KickSub:CreateGroupbox({ Name = "Auto Kick", Side = "Left", Icon = "target" })
kg:CreateToggle({ Name = "Auto Kick (100% Perfect)", Desc = "Stands on the kick strip and releases at needle 0 every kick", Flag = "AutoKick", CurrentValue = false })
kg:CreateDropdown({ Name = "Farm Mode", Options = { "Kick", "Train", "Balanced" }, CurrentOption = "Kick", Flag = "FarmMode" })
kg:CreateSlider({ Name = "Balanced: Train Minutes", Range = { 1, 20 }, Increment = 1, CurrentValue = 3, Flag = "TrainMin" })
kg:CreateSlider({ Name = "Balanced: Kick Minutes", Range = { 1, 20 }, Increment = 1, CurrentValue = 2, Flag = "KickMin" })
kg:CreateSlider({ Name = "Egg Taps", Range = { 0, 98 }, Increment = 1, CurrentValue = 98, Flag = "EggTaps" })
kg:CreateToggle({ Name = "Auto Lucky Throw (x100 luck)", Flag = "AutoLucky", CurrentValue = false })
kg:CreateSlider({ Name = "Lucky Throw Min Kick Power", Desc = "Save Lucky Throws for stronger kicks", Range = { 150, 2392 }, Increment = 10, CurrentValue = 150, Flag = "LuckyMinPower" })
kg:CreateButton({ Name = "Go To Kick Strip", Icon = "navigation", Callback = function() act(function() return toStrip() and "on strip" or "failed" end) end })
local kr = KickSub:CreateGroupbox({ Name = "Pets", Side = "Right", Icon = "paw-print" })
kr:CreateToggle({ Name = "Auto Sell Pets", Flag = "AutoSell", CurrentValue = true })
kr:CreateSlider({ Name = "Sell When Backpack Has", Range = { 5, 45 }, Increment = 1, CurrentValue = 30, Flag = "SellAt" })
kr:CreateSlider({ Name = "Never Sell Tier At Or Above", Range = { 3, 18 }, Increment = 1, CurrentValue = 8, Flag = "KeepTier" })
kr:CreateToggle({ Name = "Auto Place Best Pets", Flag = "AutoPlace", CurrentValue = true })
kr:CreateButton({ Name = "Sell + Organize Now", Icon = "coins", Callback = function() act(function() local s, t = Hub.sellNow() return ("sold %d for %d"):format(s or 0, t or 0) end) end })

local tg = TrainSub:CreateGroupbox({ Name = "Training", Side = "Left", Icon = "dumbbell" })
tg:CreateToggle({ Name = "Auto Train (Squat)", Desc = "Used when Farm Mode is Train or Balanced", Flag = "AutoTrain", CurrentValue = true })
tg:CreateToggle({ Name = "Auto Tap Train Boost", Flag = "AutoBoostTap", CurrentValue = true })
tg:CreateToggle({ Name = "Auto Upgrade Barbell", Flag = "AutoUpgrade", CurrentValue = true })
tg:CreateButton({ Name = "Go To My Barbell", Icon = "navigation", Callback = function() act(function() local a = stationAnchor() if a then return walkTo(a.Position - Vector3.new(0, 1, 0), 4) and "at barbell" or "failed" end return "no base" end) end })
tg:CreateButton({ Name = "Stop Squatting", Callback = function() pcall(function() Econ.SquatStop:FireServer() end) end })

local Rew = Window:CreateTab({ Name = "Rewards", Desc = "Daily, items, index, potions", Icon = "gift" })
local rg = Rew:CreateGroupbox({ Name = "Automation", Side = "Left", Icon = "gift" })
rg:CreateToggle({ Name = "Auto Claim Daily", Flag = "AutoDaily", CurrentValue = true })
rg:CreateToggle({ Name = "Auto Use Potions", Flag = "AutoPotions", CurrentValue = true })
rg:CreateToggle({ Name = "Auto Buy + Equip Best Kick Item", Flag = "AutoItems", CurrentValue = true })
rg:CreateToggle({ Name = "Auto Claim Index Rewards", Flag = "AutoIndex", CurrentValue = true })
local rb = Rew:CreateGroupbox({ Name = "Manual", Side = "Right", Icon = "mouse-pointer" })
rb:CreateButton({ Name = "Claim Daily Now", Callback = function() act(function() lastDaily = 0 dailyStep() return "daily checked" end) end })
rb:CreateButton({ Name = "Use Luck Potion", Callback = function() act(function() local ok, r = pcall(function() return ShopR.UsePotion:InvokeServer("Luck") end) return ok and (type(r) == "table" and r.ok and "luck potion used" or "none left") or "failed" end) end })
rb:CreateButton({ Name = "Use Money Potion", Callback = function() act(function() local ok, r = pcall(function() return ShopR.UsePotion:InvokeServer("Money") end) return ok and (type(r) == "table" and r.ok and "money potion used" or "none left") or "failed" end) end })
rb:CreateButton({ Name = "Toggle Lucky Throw", Callback = function() act(function() local ok, r = pcall(function() return K:InvokeServer("Lucky") end) return ok and type(r) == "table" and ("lucky equipped: " .. tostring(r.Lucky)) or "failed" end) end })
rb:CreateButton({ Name = "Claim All Index Rewards", Callback = function() act(function() lastIndex = 0 indexStep() return "index checked" end) end })
rb:CreateButton({ Name = "Unlock All Index Pets", Desc = "Marks every pet as seen and claims all biome bonuses", Callback = function() act(function() indexUnlockAll() return "done" end) end })

local Tel = Window:CreateTab({ Name = "Teleport", Desc = "Hop around the lobby", Icon = "map-pin" })
local tt = Tel:CreateGroupbox({ Name = "Lobby", Side = "Left", Icon = "map" })
for _, n in ipairs({ "Strip", "Sell", "Shop", "Items" }) do
	tt:CreateButton({ Name = ({ Strip = "Kick Strip", Sell = "Sell Pad", Shop = "Shop Pad", Items = "Items Pad" })[n], Callback = function() act(function() return walkTo(Pads[n], 3) and "arrived" or "failed" end) end })
end
tt:CreateButton({ Name = "My Base", Callback = function() act(function() local b = myBase() local pad = b and b:FindFirstChild("Pad") if pad then return walkTo(pad.Position + Vector3.new(0, 3, 0), 4) and "at base" or "failed" end return "no base" end) end })

local Misc = Window:CreateTab({ Name = "Misc", Desc = "Stats and utility", Icon = "settings" })
local mg = Misc:CreateGroupbox({ Name = "Utility", Side = "Left", Icon = "wrench" })
mg:CreateToggle({ Name = "Auto Rejoin On Kick", Flag = "AutoRejoin", CurrentValue = true })
mg:CreateButton({ Name = "Server Hop", Callback = function() act(hop) end })
mg:CreateButton({ Name = "Rejoin", Callback = function() pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LP) end) end })
mg:CreateButton({ Name = "Unload", Style = "Danger", Callback = function() Hub.Unload() end })
local sg = Misc:CreateGroupbox({ Name = "Stats", Side = "Right", Icon = "activity" })
sg:CreateLabel({ Text = "", Update = function()
	return ("Money %s | Power %s | Strength %s"):format(tostring(money()), tostring(LP:GetAttribute("KickPower") or 0), tostring(LP:GetAttribute("Strength") or 0))
end })
sg:CreateLabel({ Text = "", Update = function()
	local mins = math.max((os.clock() - Hub.Stats.T0) / 60, 0.01)
	return ("Kicks %d (%d perfect) | %.1f kicks/min | Sold %d | Boost taps %d"):format(Hub.Stats.Kicks, Hub.Stats.Perfect, Hub.Stats.Kicks / mins, Hub.Stats.Sold, Hub.Stats.Taps)
end })
sg:CreateLabel({ Text = "", Update = function()
	local k = Hub.LastKick
	return k and ("Last: %s studs, %s, rating %s, luck %s"):format(tostring(k.Distance), tostring(k.Biome), tostring(k.Rating), tostring(k.Luck and math.floor(k.Luck))) or "No kick yet"
end })
sg:CreateLabel({ Text = "", Update = function() return Hub.Log[1] or "" end })

function Hub.Unload()
	Hub.Running = false
	Config.InKickZone = origZone
	for _, c in ipairs(Hub.Conns) do pcall(function() c:Disconnect() end) end
	pcall(function() Window:Destroy() end)
	getgenv().VoidHubKFA = nil
end

Hub.kickOnce, Hub.organizePets, Hub.walkTo, Hub.toStrip, Hub.trainStep, Hub.upgradeBarbell, Hub.dailyStep, Hub.itemsStep, Hub.indexStep, Hub.indexUnlockAll = kickOnce, organizePets, walkTo, toStrip, trainStep, upgradeBarbell, dailyStep, itemsStep, indexStep, indexUnlockAll
Hub.resetTimers = function() lastDaily, lastIndex, lastItems = 0, 0, 0 end
Window:LoadAutoload()
return Hub
