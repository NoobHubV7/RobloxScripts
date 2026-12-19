if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local chatInputBar = game:GetService("TextChatService"):WaitForChild("ChatInputBarConfiguration")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local tsFolder = ReplicatedStorage:WaitForChild("TS")
local Workspace = game:GetService("Workspace")
local Stats = game:GetService("Stats")
local gui = Instance.new("ScreenGui", game.CoreGui)
local btn = Instance.new("TextButton", gui)
local Compkiller = loadstring(game:HttpGet("https://raw.githubusercontent.com/NoobHubV7/RobloxScripts/refs/heads/main/library/Compkiller.luau"))()

Compkiller:Loader("rbxassetid://15544034532", 10).yield()

local FileWatcher = Compkiller:ConfigManager({
	Directory = "Compkiller",
	Config = "Example-Configs"
})

local Window = Compkiller.new({
	Keybind = "RightShift",
	Name = "Phantom Ball",
	Logo = "rbxassetid://15544034532",
	Scale = Compkiller.Scale.Mobile,
	TextSize = 15
})

local Watermark = Window:Watermark();

local interval = Watermark:AddText({
	Icon = "mouse-pointer-click",
	Text = "0/s",
});

local Notifier = Compkiller.newNotify()

local player = Players.LocalPlayer
local ball = Workspace:FindFirstChild("GameBall")
local g = (type(getrenv) == "function" and rawget(getrenv(), "_G")) or _G
local lastTime = 0
local seqCounter = math.random(0, 65535)
local lastDeflectCallAt = -math.huge
local trainingRemotes = ReplicatedStorage.Training.Remotes
local ballStateRemote = trainingRemotes.BallState
local eventRemote = trainingRemotes.Event
local Ownership, active = false, false

local trainingAreas = {}
local lastParriedSnapTime = nil
local cachedDeflectAbility
local ability, spamDist = nil, 15

local lastClickTime = nil
local realCPS = 0
local IDLE_RESET = 1
local windowStart = nil
local clickInstances = {}

local Config = {
	RayEnabled = true,
	BaseHorizonSec = 0.135,
	HorizonSec = 0.135,
	Samples = 16,
	CurvePull = 1,
	Thickness = 0.14,
	RayColor = Color3.fromRGB(0, 220, 255),
	AlertColor = Color3.fromRGB(255, 70, 70),
	RayTransparency = 0.2,
	TrimPassedTrail = true,
	OnlyWhenTargeted = true,
	ParryRadius = player:GetAttribute("DeflectRange") or 8.5,
	CooldownSec = 0.25,
	Step = 1 / 120,
    ParryMethod = "Keypress"
}

local function syncParryRadius()
	local attrRange = player:GetAttribute("DeflectRange")
	if type(attrRange) == "number" and attrRange > 0 then
		Config.ParryRadius = attrRange
	elseif type(Config.ParryRadius) ~= "number" or Config.ParryRadius <= 0 then
		Config.ParryRadius = 8.5
	end
	return Config.ParryRadius
end

syncParryRadius()
player:GetAttributeChangedSignal("DeflectRange"):Connect(syncParryRadius)

local function getBlock()
	local v = rawget(g, "pbq")
	if typeof(v) == "Instance" then
		return v
	end
end

local function getBaseCFrame()
	local char = player and player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp.CFrame
	end
	local cam = Workspace.CurrentCamera
	return (cam and cam.CFrame) or CFrame.identity
end

local function normalizeDir(vec, fallback)
	if typeof(vec) == "Vector3" and vec.Magnitude > 1e-4 then
		return vec.Unit
	end
	return fallback or Vector3.new(0, 0, -1)
end

-- 1. Bên trái nhân vật
local function getLeft()
	local cf = getBaseCFrame()
	return normalizeDir(-cf.RightVector)
end

-- 2. Bên phải nhân vật
local function getRight()
	local cf = getBaseCFrame()
	return normalizeDir(cf.RightVector)
end

-- 3. Phía sau nhân vật
local function getBack()
	local cf = getBaseCFrame()
	return normalizeDir(-cf.LookVector)
end

-- 4. Phía trước nhân vật
local function getFront()
	local cf = getBaseCFrame()
	return normalizeDir(cf.LookVector)
end

-- 5. Hướng xuống dưới
local function getDown()
	local cf = getBaseCFrame()
	return normalizeDir(-cf.UpVector)
end

-- 6. Đường chéo: random 45 độ sang trái hoặc phải quanh trục Y
local function getDiagonal()
	local cf = getBaseCFrame()
	local front = normalizeDir(cf.LookVector)
	local angle = math.random(0, 1) == 0 and math.rad(45) or math.rad(-45) -- +45 trái, -45 phải
	return normalizeDir(CFrame.Angles(0, angle, 0) * front)
end

local curveStep = 0
local lastYawSign = 1
local streakCount = 0

local curveBases = {
	getFront,
	getBack,
	getDown,
	getLeft,
	getRight,
	getDiagonal,
}

local function getRandom()
	local cf = getBaseCFrame()
	local baseFn = curveBases[math.random(1, #curveBases)]
	local baseDir = normalizeDir(baseFn(), normalizeDir(cf.LookVector))

	curveStep += 1

	-- Đổi chiều trái/phải không đều nhịp để tránh dễ đoán
	if streakCount >= math.random(1, 3) or math.random() < 0.35 then
		lastYawSign = -lastYawSign
		streakCount = 1
	else
		streakCount += 1
	end

	-- Tạo độ bẻ cong đa nhịp quanh hướng gốc (Front / Back / Down / Left / Right / Diagonal)
	local t = os.clock()
	local waveA = math.abs(math.sin(curveStep * 1.37 + t * 2.1))
	local waveB = math.sin(curveStep * 2.71 - t * 3.4) * 0.35

	local yawMag = math.clamp((0.35 + waveA * 0.65 + waveB) * math.random(22, 48), 10, 55)
	local yawDeg = yawMag * lastYawSign
	local pitchDeg = math.sin(curveStep * 0.93 + t * 1.7) * math.random(5, 14)
	local rollDeg = math.cos(curveStep * 1.61 + t * 2.9) * math.random(-25, 25)

	local rot = CFrame.Angles(math.rad(pitchDeg), math.rad(yawDeg), math.rad(rollDeg))
	local curvedDir = normalizeDir(rot * baseDir, baseDir)

	-- Xoáy nhẹ quanh trục đường bay để tạo cảm giác curve vặn
	local twist = math.rad(math.sin(curveStep * 2.13) * 20)
	return normalizeDir(CFrame.fromAxisAngle(curvedDir, twist) * curvedDir, curvedDir)
end

local function getCamera()
	local cam = Workspace.CurrentCamera
	local look = cam and cam.CFrame and cam.CFrame.LookVector
	return normalizeDir(look, normalizeDir(getBaseCFrame().LookVector))
end

local curveModes = {
	["Camera"] = getCamera,
	["Random"] = getRandom,
	["Front"] = getFront,
	["Back"] = getBack,
	["Down"] = getDown,
	["Left"] = getLeft,
	["Right"] = getRight,
	["Diagonal"] = getDiagonal,
	["Camera"] = getCamera
}

local selectedCurveMode = "Camera"

local function getCurveDirection()
	local fn = curveModes[selectedCurveMode]
	local cf = getBaseCFrame()
	return normalizeDir(fn(), normalizeDir(cf.LookVector))
end

local function makeArgs(look)
	local b = buffer.create(35)
	buffer.writeu8(b, 0, 1)

	local cam = Workspace.CurrentCamera
	local cf = cam and cam.CFrame or CFrame.identity
	local pos = cf.Position

	buffer.writef32(b, 1, pos.X)
	buffer.writef32(b, 5, pos.Y)
	buffer.writef32(b, 9, pos.Z)

	buffer.writef32(b, 13, look.X)
	buffer.writef32(b, 17, look.Y)
	buffer.writef32(b, 21, look.Z)

	seqCounter = (seqCounter + 1) % 65536
	buffer.writeu16(b, 25, seqCounter)

	buffer.writef64(b, 27, Workspace:GetServerTimeNow())
	return b
end

local BallReplicator
repeat
	local ok, mod = pcall(require, ReplicatedStorage.TS.BallReplicator.BallReplicator)
	if ok and type(mod) == "table" and type(mod.BallReplicator) == "table" then
		BallReplicator = mod.BallReplicator
	end
	if type(BallReplicator) ~= "table" then
		task.wait()
	end
until type(BallReplicator) == "table"

local PracticeBot
repeat
	local ok, mod = pcall(require, ReplicatedStorage.TS.Gameplay.PracticeBot)
	if ok and type(mod) == "table" and type(mod.Find) == "function" then
		PracticeBot = mod
	else
		task.wait()
	end
until type(PracticeBot) == "table"

local TrainingShared
repeat
	local ok, mod = pcall(require, ReplicatedStorage.Training.TrainingShared)
	if ok and type(mod) == "table" and type(mod.InZone) == "function" then
		TrainingShared = mod
	else
		task.wait()
	end
until type(TrainingShared) == "table"

local function getOrBuildAreaEntry(areaModel)
	if typeof(areaModel) ~= "Instance" or not areaModel:IsDescendantOf(Workspace) then
		return nil
	end
	local entry = trainingAreas[areaModel]
	if entry then
		return entry
	end
	local built = type(TrainingShared.BuildArea) == "function" and TrainingShared.BuildArea(areaModel) or nil
	if not built then
		return nil
	end
	entry = {
		Model = areaModel,
		Area = built,
		Snapshot = nil,
	}
	trainingAreas[areaModel] = entry
	return entry
end

if type(TrainingShared.Tag) == "string" then
	for _, model in ipairs(CollectionService:GetTagged(TrainingShared.Tag)) do
		task.spawn(getOrBuildAreaEntry, model)
	end
	CollectionService:GetInstanceAddedSignal(TrainingShared.Tag):Connect(function(model)
		task.spawn(getOrBuildAreaEntry, model)
	end)
	CollectionService:GetInstanceRemovedSignal(TrainingShared.Tag):Connect(function(model)
		trainingAreas[model] = nil
	end)
end

local function getCurrentTrainingEntry(hrpPos)
	for model, entry in pairs(trainingAreas) do
		if model.Parent == nil then
			trainingAreas[model] = nil
		elseif entry.Area and entry.Area.Zone and entry.Area.Zone.Parent and TrainingShared.InZone(entry.Area, hrpPos) then
			return entry
		end
	end
	return nil
end

local BASE_SPEED = 16

local function getClashMinWindow(speed)
	local ratio = 0
	if type(speed) == "number" then
		ratio = math.clamp((speed - BASE_SPEED) / 250, 0, 1)
	end
	return 0.22 + 0.1 * ratio
end

local function getClashHits()
	local hits = Workspace:GetAttribute("ClashHits")
	return type(hits) ~= "number" and 0 or hits
end

local function getClashElapsed(targetPlayer, isInClashFn)
	if not targetPlayer or not isInClashFn(targetPlayer, ball) then
		return nil
	end
	local startedAt = Workspace:GetAttribute("ClashStartedAt")
	if type(startedAt) ~= "number" or getClashHits() < 2 then
		return nil
	end
	return math.max(Workspace:GetServerTimeNow() - startedAt, 0)
end

local function isDeflectAbility(v)
	return type(v) == "table"
		and rawget(v, "Owner") == player
		and type(rawget(v, "Cooldown")) == "number"
		and tostring(getmetatable(v)) == "DeflectAbility"
end

local function findDeflectAbility()
	if cachedDeflectAbility and isDeflectAbility(cachedDeflectAbility) then
		return cachedDeflectAbility
	end
	if type(getgc) ~= "function" then
		return nil
	end
	local ok, gc = pcall(getgc, true)
	if not ok or type(gc) ~= "table" then
		return nil
	end
	for _, v in ipairs(gc) do
		if isDeflectAbility(v) then
			cachedDeflectAbility = v
			return v
		end
	end
	return nil
end

local function applyClashPressure(window, targetPlayer, isInClashFn)
	local elapsed = getClashElapsed(targetPlayer, isInClashFn)
	if elapsed == nil then
		return window
	end
	local val = window
	if val > 0.08 then
		val = val + (0.08 - val) * math.clamp((elapsed - 2) / 13, 0, 1)
	end
	return val * (1 - math.clamp((elapsed - 15) / 7, 0, 1))
end

local targetRemote = getBlock()
local enabled = false
local Parried, Parried2 = false, false
local SpamParry = false
local AutoSpam = false
local ShowVisualizer = false
local visual
local CPS = 1 / 30
local lastAutoParryAt = 0

local function getDataPingSeconds(maxLead)
	local ok, val = pcall(function()
		local net = Stats:FindFirstChild("Network")
		local item = net and net:FindFirstChild("ServerStatsItem") and net.ServerStatsItem:FindFirstChild("Data Ping")
		return item and item:GetValue()
	end)
	if not ok or type(val) ~= "number" or val < 0 or val ~= val then
		return 0
	end
	return math.clamp(val / 1000, 0, maxLead or 0.25)
end

function Config:SimulateFrom(snap, serverNow, maxLead)
	if not snap or typeof(snap.Position) ~= "Vector3" or typeof(snap.Velocity) ~= "Vector3" then
		return nil
	end

	if type(snap.ReceivedAt) == "number" and (os.clock() - snap.ReceivedAt) > 0.6 then
		return nil
	end

	local now = serverNow or Workspace:GetServerTimeNow()
	local baseDt = math.clamp(now - (snap.Time or now), 0, 0.25)
	local pingLead = getDataPingSeconds(maxLead or 0.25)

	return snap.Position + snap.Velocity * (baseDt + pingLead)
end

local function refreshBall()
	if not ball or not ball.Parent then
		ball = Workspace:FindFirstChild("GameBall")
	end
	return (ball and ball:IsA("BasePart")) and ball or nil
end

function Config:InZone(areaOrModel, pos)
	if typeof(pos) ~= "Vector3" then
		return false
	end
	local area = type(areaOrModel) == "table" and areaOrModel
		or (typeof(areaOrModel) == "Instance" and areaOrModel.Parent and TrainingShared and TrainingShared.BuildArea(areaOrModel))
	return area and area.Zone and area.Zone.Parent and TrainingShared.InZone(area, pos) == true or false
end

local function getRootPosition(plr)
	local targetPlr = plr or player
	local char = targetPlr and targetPlr.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return (root and root:IsA("BasePart")) and root.Position or nil
end

local function getSnapLatencySec(snap)
	if type(snap) ~= "table" or type(snap.serverTime) ~= "number" then
		return 0
	end
	local delta = Workspace:GetServerTimeNow() - snap.serverTime
	if delta < 0 or delta > 2 then
		return 0
	end
	return math.clamp(delta, 0, 0.5)
end

local function getTargetPosFromSnap(snap)
	if not snap then
		return nil
	end
	if typeof(snap.targetPosition) == "Vector3" then
		return snap.targetPosition
	end
	local tid = snap.targetId
	if type(tid) == "number" and tid ~= 0 then
		local plr = Players:GetPlayerByUserId(tid)
		local rootPos = getRootPosition(plr)
		if rootPos then
			return rootPos
		end
	end
	local dir = (typeof(snap.direction) == "Vector3" and snap.direction.Magnitude > 0.01)
		and snap.direction.Unit
		or Vector3.new(0, 0, 1)
	return (snap.position or Vector3.zero) + dir * 30
end

local function simulateAtOffset(br, baseSnap, targetPos, offsetSec)
	if offsetSec <= 0 then
		return baseSnap.position
	end
	local curSnap = baseSnap
	local remaining = offsetSec
	local pos = baseSnap.position

	while remaining > 1e-4 do
		local chunk = math.min(remaining, 1)
		local ok, nextPos = pcall(function()
			return br:SimulateFrom(curSnap, chunk, targetPos, 1)
		end)
		if not ok or typeof(nextPos) ~= "Vector3" then
			break
		end
		local delta = nextPos - pos
		local nextDir = delta.Magnitude > 1e-5 and delta.Unit or curSnap.direction
		pos = nextPos
		remaining = remaining - chunk

		if remaining > 1e-4 then
			curSnap = {
				position = nextPos,
				direction = nextDir,
				speed = curSnap.speed or 0,
				maxSpeed = curSnap.maxSpeed or curSnap.speed or 0,
				accel = curSnap.accel or 0,
				curveTime = (curSnap.curveTime or 0) + chunk,
				curveTimeMax = curSnap.curveTimeMax or 0,
				curveAxis = curSnap.curveAxis,
				grace = curSnap.grace or false,
				oldGrace = curSnap.oldGrace or false,
				possessed = curSnap.possessed or false,
				locked = curSnap.locked or false,
				bouncesLeft = curSnap.bouncesLeft or 0,
				flightTime = (curSnap.flightTime or 0) + chunk,
				noSpeedFeel = curSnap.noSpeedFeel or false,
				targetId = curSnap.targetId,
				targetPosition = targetPos,
				serverTime = (curSnap.serverTime or 0) + chunk,
			}
		end
	end

	return pos
end

local function buildSmoothCurvePoints(rawPts, pull)
	if #rawPts < 3 or pull <= 0 then
		return rawPts
	end

	local out = { rawPts[1] }
	for i = 2, #rawPts - 1 do
		local pPrev = rawPts[i - 1]
		local pCur = rawPts[i]
		local pNext = rawPts[i + 1]

		local a = pPrev:Lerp(pCur, 1 - pull * 0.5)
		local b = pCur:Lerp(pNext, pull * 0.5)

		table.insert(out, a)
		table.insert(out, (a * 0.25 + pCur * 0.5 + b * 0.25))
		table.insert(out, b)
	end
	table.insert(out, rawPts[#rawPts])
	return out
end

local function trimTrailBehindBall(points, ballPos)
	if not ballPos or #points < 2 then
		return points
	end

	local bestSeg = 1
	local bestT = 0
	local bestDist = math.huge

	for i = 1, #points - 1 do
		local a, b = points[i], points[i + 1]
		local ab = b - a
		local lenSq = ab.Magnitude ^ 2
		local t = 0
		if lenSq > 1e-6 then
			t = math.clamp((ballPos - a):Dot(ab) / lenSq, 0, 1)
		end
		local proj = a + ab * t
		local d = (ballPos - proj).Magnitude
		if d < bestDist then
			bestDist = d
			bestSeg = i
			bestT = t
		end
	end

	local cutPt = points[bestSeg]:Lerp(points[bestSeg + 1], bestT)
	local trimmed = { cutPt }
	for i = bestSeg + 1, #points do
		table.insert(trimmed, points[i])
	end
	return trimmed
end

local function getCurrentBallPosition(br, snap, targetPos, age)
	if br.lastRenderPosition then
		return br.lastRenderPosition
	end
	if type(br.SampleHistory) == "function" and br.history and #br.history > 0 then
		local nowServer = Workspace:GetServerTimeNow()
		local ok, okPos = pcall(function()
			return br:SampleHistory(br.history[1], br.history[2], nowServer)
		end)
		if ok and typeof(okPos) == "Vector3" then
			return okPos
		end
	end
	local simPos = simulateAtOffset(br, snap, targetPos, math.clamp(age, 0, 1))
	return simPos or snap.position
end

local runtimeLib
pcall(function()
	runtimeLib = require(ReplicatedStorage:WaitForChild("rbxts_include"):WaitForChild("RuntimeLib"))
end)

local moduleCache = {}
local function findModuleByName(name)
	if moduleCache[name] ~= nil then
		return moduleCache[name] or nil
	end
	for _, desc in ipairs(tsFolder:GetDescendants()) do
		if desc:IsA("ModuleScript") and desc.Name == name then
			moduleCache[name] = desc
			return desc
		end
	end
	moduleCache[name] = false
	return nil
end

local function requireByName(name, exportKey)
	local inst = findModuleByName(name)
	if not inst then
		return nil
	end

	local mod = runtimeLib.import(tsFolder, inst)
	if exportKey then
		return mod[exportKey] or mod
	end
	return mod
end

local BallFeel = requireByName("BallFeel", "BallFeel")
local GameBall = requireByName("GameBall", "GameBall")
local GameInfo = requireByName("GameInfo", "GameInfo")
local BindableEvent = game:GetService("ReplicatedStorage").TS.BindableManager["BE/LocalBlockFeedback"]
local TouchTap = ReplicatedStorage.TouchTap

local state = {
	Owner = player,
	PendingPredictUntil = nil,
	PendingPredictRange = nil,
	PendingPressAt = nil,
	PredictedResetUntil = nil,
	HeldServerCooldown = nil,
	HeldServerCooldownAt = nil,
	seq = math.random(0, 65535),
	pbq = nil,
}

local function isOwnerAlive(plr)
	local char = plr and plr.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	return (hum ~= nil and hum.Health > 0 and hrp ~= nil)
end

local function getBallSpeed()
	if type(BallReplicator) == "table" then
		local history = BallReplicator.history
		local snap = (type(history) == "table" and #history > 0) and history[#history] or nil
		if snap and type(snap.speed) == "number" and snap.speed > 0 then
			return snap.speed
		end
	end
end

function Config:IsAvailable()
	if type(BallReplicator) == "table" then
		local history = BallReplicator.history
		local snap = (type(history) == "table" and #history > 0) and history[#history] or nil
		if snap and type(snap.locked) == "boolean" then
			return not snap.locked
		end
	end
end

local function estimateWindow(speed, plr)
	local ok, win = pcall(function()
		local baseSpeed = GameBall:GetBaseSpeed()
		local maxSpeed = GameBall:GetMaxSpeed()
		local denom = math.max(maxSpeed - baseSpeed, 1e-4)
		local ratio = math.clamp((speed - baseSpeed) / denom, 0, 1)
		local w = ratio * -0.65 + 0.85
		if GameBall:IsInClash(plr) then
			w = GameBall:ApplyClashPressure(math.max(w, GameBall:GetClashMinWindow(speed)), plr)
		end
		return w
	end)
	return ok and win
end

local function getBallDistance(plr)
	local char = plr and plr.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return 10000
	end
	local ballModel = GameInfo and GameInfo.BallModel
	if ballModel and typeof(ballModel) == "Instance" and ballModel:IsA("BasePart") then
		return (ballModel.Position - hrp.Position).Magnitude
	end
	local gameBallPart = Workspace:FindFirstChild("GameBall")
	if gameBallPart and gameBallPart:IsA("BasePart") then
		return (gameBallPart.Position - hrp.Position).Magnitude
	end
	return 10000
end

local function PredictParry(predicted, now, look)
	local pendingRemaining = 0
	if state.PendingPredictUntil ~= nil then
		pendingRemaining = math.max(state.PendingPredictUntil - now, 0)
	end

	if pendingRemaining > 0 and typeof(look) == "Vector3" and look.Magnitude >= 1e-4
		and type(BallReplicator) == "table" and type(BallReplicator.PredictDeflect) == "function" and BallReplicator.hasState then
		local okTarget = type(BallReplicator.IsLocalTarget) ~= "function" or BallReplicator:IsLocalTarget()
		if okTarget then
			pcall(BallReplicator.PredictDeflect, BallReplicator, look, math.clamp(pendingRemaining, 0.05, 0.6))
		end
	end
end

function Config:getArgs()
	local range = syncParryRadius()
	local speed = getBallSpeed() or 0
	local dist = getBallDistance(player)
	local window = estimateWindow(speed, player) or 0

	local inRange = dist <= range
	local outOfRange = not inRange
	local outOfWindow = false

	if outOfRange and (dist - range) > 0 then
		if speed <= 0.0001 or ((dist - range) / speed) > (window * 0.3) then
			outOfWindow = true
		end
	end

	local windowArg = outOfRange and math.max((state.PendingPredictUntil or os.clock()) - os.clock(), 0) or 0
	return outOfWindow, outOfRange, windowArg
end

local function deflect(vector)
	local now = os.clock()

	if not isOwnerAlive(state.Owner) then
		return
	end
	local range = syncParryRadius()
	local predicted = false

	if BallFeel and type(BallFeel.TryPredictParry) == "function" and ability:IsAvailable(true) then
		local okPred, resPred = pcall(function()
			return BallFeel.TryPredictParry(range)
		end)
		if okPred and resPred then
			predicted = true
			local ping2 = state.Owner:GetNetworkPing() * 2
			state.PredictedResetUntil = now + math.clamp(ping2, 0, 1) + 0.25
			state.PendingPredictUntil = nil
		else
			state.PendingPredictUntil = now + estimateWindow(getBallSpeed(), state.Owner)
			state.PendingPredictRange = range
			state.PendingPressAt = now
		end
		ability:SetCooldown(ability:GetBlockCooldown(), true)
		BindableEvent:Fire(Config:getArgs())
	end
 getBlock():FireServer(makeArgs(vector))
end

local function onClientTick()
	local now = os.clock()

	local held = state.HeldServerCooldown
	if held ~= nil and now >= (state.PredictedResetUntil or 0) then
		state.HeldServerCooldown = nil
		state.HeldServerCooldownAt = nil
	end

	local pendingUntil = state.PendingPredictUntil
	if pendingUntil ~= nil then
		if pendingUntil <= now or not isOwnerAlive(state.Owner) then
			state.PendingPredictUntil = nil
		elseif BallFeel and type(BallFeel.TryPredictParry) == "function" then
			local okPred, resPred = pcall(function()
				return BallFeel.TryPredictParry(state.PendingPredictRange)
			end)
			if okPred and resPred then
				state.PendingPredictUntil = nil
				state.HeldServerCooldown = estimateWindow(getBallSpeed(), state.Owner)
				state.HeldServerCooldownAt = state.PendingPressAt or now
				local ping2 = state.Owner:GetNetworkPing() * 2
				state.PredictedResetUntil = now + math.clamp(ping2, 0, 1) + 0.25
			end
		end
	end
end

function Config:tryDeflect(br, snap, targetPos, age, snapLatency, deltaTime)
	if not br or not snap or typeof(snap.position) ~= "Vector3" then
		return false
	end
	if Config.OnlyWhenTargeted and Workspace:GetAttribute("GameBallTarget") ~= player.UserId then
		return false
	end

	local currentPos = getRootPosition(player)
	if not currentPos then
		return false
	end

	local deflectRange = syncParryRadius()
	local speed = (type(snap.speed) == "number" and snap.speed > 0 and snap.speed) or getBallSpeed()

	local stepPad = math.clamp(speed * 0.012, 0, deflectRange * 0.12)
	local triggerRadius = math.min(deflectRange + stepPad, deflectRange)

	local baseAge = math.max(age or 0, 0)
	local currentBallPos = getCurrentBallPosition(br, snap, targetPos, baseAge)
	if typeof(currentBallPos) ~= "Vector3" or not Config:IsAvailable() then
		return false
	end

	if (currentBallPos - currentPos).Magnitude <= triggerRadius then
		return true
	end

	local horizon = math.max((deltaTime or 0) + getDataPingSeconds(0.75), 0)
	local rem = horizon
	local stepElapsed = 0
	local prevPos = currentBallPos

	while rem > 1e-5 do
		local step = (rem < Config.Step) and rem or Config.Step
		rem -= step
		stepElapsed += step

		local nextPos = simulateAtOffset(br, snap, targetPos, baseAge + stepElapsed)
		if typeof(nextPos) ~= "Vector3" then
			break
		end

		local seg = nextPos - prevPos
		local segLenSq = seg:Dot(seg)
		local closestPos = nextPos
		if segLenSq > 1e-8 then
			local t = math.clamp((currentPos - prevPos):Dot(seg) / segLenSq, 0, 1)
			closestPos = prevPos + seg * t
		end

		if (closestPos - currentPos).Magnitude <= triggerRadius then
			return true
		end

		prevPos = nextPos
	end

	return false
end

function Config:getSpamDist(targetPlayer)
	local speed = getBallSpeed()
	if type(speed) ~= "number" or speed <= 0 or speed ~= speed then
		speed = BASE_SPEED
	end

	local win = estimateWindow(speed, targetPlayer)
	if type(win) ~= "number" or win <= 0 or win ~= win then
		win = 0.25
	end

	local clampedWin = math.clamp(win, 0.08, 0.85)
	local windowBoost = math.clamp((0.35 - clampedWin) * 25, -3, 8)
	local speedBoost = math.max(speed - BASE_SPEED, 0) * 0.045

	return math.clamp(12 + speedBoost + windowBoost, 10, 48)
end

local function isInClash(targetPlayer, ballPart)
	if not targetPlayer then
		return false
	end

	local lastParryAt = Workspace:GetAttribute("LastParryAt")
	if type(lastParryAt) ~= "number" then
		return false
	end

	local lastParryBy = Workspace:GetAttribute("LastParryBy")
	local lastParryTarget = Workspace:GetAttribute("LastParryTarget")
	local elapsed = Workspace:GetServerTimeNow() - lastParryAt

	if elapsed > 1 and (elapsed > 2.5 or Workspace:GetAttribute("GameBallTarget") ~= lastParryTarget) then
		return false
	end

	local otherId
	if lastParryBy == targetPlayer.UserId then
		otherId = lastParryTarget
	elseif lastParryTarget == targetPlayer.UserId then
		otherId = lastParryBy
	else
		return false
	end

	local otherEntity = nil
	if type(otherId) == "number" then
		otherEntity = Players:GetPlayerByUserId(otherId) or (PracticeBot and PracticeBot.Find(otherId))
	end

	local myChar = targetPlayer.Character
	local myRoot = myChar and myChar:FindFirstChild("HumanoidRootPart")

	local otherChar = otherEntity and otherEntity.Character
	local otherRoot = otherChar and otherChar:FindFirstChild("HumanoidRootPart")

	if not (myRoot and otherRoot and otherEntity ~= targetPlayer) then
		return false
	end

	if not (Workspace:GetAttribute("GameBallTarget") == player.UserId or Workspace:GetAttribute("GameBallTarget") == lastParryTarget) then
		return false
	end

	local playerPos = myRoot.Position
	local targetPos = otherRoot.Position
	local meDistToTarget = (playerPos - targetPos).Magnitude

	local history = type(BallReplicator) == "table" and BallReplicator.history
	local snap = (type(history) == "table" and #history > 0) and history[#history] or nil
	local snapLatency = snap and getSnapLatencySec(snap) or 0

	local baseBallPos
	if snap and typeof(snap.position) == "Vector3" then
		baseBallPos = getCurrentBallPosition(BallReplicator, snap, targetPos, snapLatency)
	elseif ballPart and typeof(ballPart) == "Instance" and ballPart:IsA("BasePart") then
		baseBallPos = ballPart.Position
	end

	if typeof(baseBallPos) ~= "Vector3" then
		return false
	end
    spamDist = Config:getSpamDist(targetPlayer)
	local rem = math.max(getDataPingSeconds(0.5), 0)
	local stepElapsed = 0

	while rem >= 0 do
		local step = (rem > 0) and math.min(rem, Config.Step or (1 / 120)) or 0
		stepElapsed += step

		local testBallPos = baseBallPos
		if snap and typeof(snap.position) == "Vector3" and type(BallReplicator) == "table" and stepElapsed > 0 then
			local simPos = simulateAtOffset(BallReplicator, snap, targetPos, snapLatency + stepElapsed)
			if typeof(simPos) == "Vector3" then
				testBallPos = simPos
			end
		end

		local ballDistToMe = (testBallPos - playerPos).Magnitude
		local ballDistToTarget = (testBallPos - targetPos).Magnitude

		if ballDistToMe <= spamDist and meDistToTarget <= spamDist then
			if ballDistToTarget <= meDistToTarget or meDistToTarget <= 4 then
				return true
			end
		end

		if rem <= 1e-5 then
			break
		end
		rem -= step
	end

	return false
end

local segmentPool = {}
local function renderCurve(points, activeColor)
	local colorToUse = activeColor or Config.RayColor
	local segs = math.max(0, #points - 1)
	for i = 1, math.max(segs, #segmentPool) do
		local part = segmentPool[i]
		if i <= segs then
			if not part then
				part = Instance.new("Part")
				part.Name = "BallCurveSegment_" .. i
				part.Anchored = true
				part.CanCollide = false
				part.CanTouch = false
				part.CanQuery = false
				part.CastShadow = false
				part.Material = Enum.Material.Neon
				segmentPool[i] = part
			end
			part.Color = colorToUse
			part.Transparency = Config.RayTransparency

			local a, b = points[i], points[i + 1]
			local dist = (b - a).Magnitude
			if dist >= 0.04 then
				if part.Parent ~= Workspace then
					part.Parent = Workspace
				end
				part.Size = Vector3.new(Config.Thickness, Config.Thickness, dist)
				part.CFrame = CFrame.lookAt((a + b) * 0.5, b)
			else
				part.Parent = nil
			end
		elseif part then
			part.Parent = nil
		end
	end
end

local function getData()
	return (type(BallReplicator) == "table") and BallReplicator.syncData or nil
end

function createVisualizer()
	visual = Instance.new("Part", Workspace)
	visual.Name = "visualizer"
	visual.Material = "ForceField"
	visual.Transparency = 0
	visual.Size = Vector3.new(7.5, 7.5, 7.5)
	visual.CanCollide = false
	visual.Anchored = true
	visual.Shape = "Ball"
	visual.CastShadow = true
	visual.Color = Color3.fromRGB(0, 255, 0)
end

Workspace:GetAttributeChangedSignal("GameBallTarget"):Connect(function()
	Parried = false
end)

btn.MouseButton1Click:Connect(function()
	active = not active
	Ownership = active
	SpamParry = active
	btn.Text = (active and "ON") or "OFF"
end)

ballStateRemote.OnClientEvent:Connect(function(areaModel, pos, vel, serverTime, goalUserId, goalTargetId, speed)
	if typeof(areaModel) == "Instance" and typeof(pos) == "Vector3" and typeof(vel) == "Vector3" and type(serverTime) == "number" then
		local entry = getOrBuildAreaEntry(areaModel)
		if not entry then
			return
		end
		if entry.Snapshot and serverTime <= entry.Snapshot.Time then
			return
		end
		if goalUserId ~= player.UserId then
			Parried2 = false
		end
		entry.Snapshot = {
			Position = pos,
			Velocity = vel,
			Time = serverTime,
			GoalUserId = goalUserId,
			GoalTargetId = goalTargetId,
			Speed = tonumber(speed) or vel.Magnitude,
			ReceivedAt = os.clock(),
		}
	end
end)

RunService.Heartbeat:Connect(function()
	if windowStart and (os.clock() - windowStart) >= 1 then
		windowStart = os.clock()
        table.clear(clickInstances)
        interval:SetText(string.format("%d/s", realCPS))
		realCPS = 0
	end
end)

local oldNamecall
oldNamecall = hookmetamethod(game, "__namecall", function(self, ...)
	if getnamecallmethod() == "FireServer" then
		local pbqRemote = getBlock()
		if pbqRemote and self == pbqRemote then
			local firstArg = select(1, ...)
			local valid = true
			if typeof(firstArg) == "buffer" then
				valid = buffer.len(firstArg) >= 1 and buffer.readu8(firstArg, 0) == 1
			end
			if valid then
   	            local now = os.clock()
                table.insert(clickInstances, now)
                realCPS = #clickInstances
				if not windowStart then
					windowStart = now
				end
            end
		end
	end
	return oldNamecall(self, ...)
end)

eventRemote.OnClientEvent:Connect(function(kind, areaModel)
	if kind == "BallDespawn" then
		if typeof(areaModel) == "Instance" and trainingAreas[areaModel] then
			trainingAreas[areaModel].Snapshot = nil
		end
	elseif kind == "Kill" then
		if typeof(areaModel) == "Instance" and trainingAreas[areaModel] then
			trainingAreas[areaModel].Snapshot = nil
		else
			for _, entry in pairs(trainingAreas) do
				entry.Snapshot = nil
			end
		end
	end
end)

task.spawn(function()
	while task.wait(0.1) do
		if ShowVisualizer and not visual then
			createVisualizer()
		elseif not ShowVisualizer and visual then
			visual:Destroy()
			visual = nil
		end
	end
end)

RunService.PreSimulation:Connect(function(dt)
	syncParryRadius()
	Config.HorizonSec = Config.BaseHorizonSec
	if not ability then ability = findDeflectAbility() end
    Config.Step = dt * 0.5
end)

RunService.Heartbeat:Connect(function(dt)
	onClientTick()
	if visual and player.Character and player.Character:FindFirstChild("HumanoidRootPart") then
		visual.CFrame = visual.CFrame:Lerp(player.Character.HumanoidRootPart.CFrame, 0.4)
		local hrp = player.Character.HumanoidRootPart
	    local diam = (getBallSpeed() * (dt + getDataPingSeconds(0.75))) * 2
		visual.Size = visual.Size:Lerp(Vector3.new(diam, diam, diam), 0.4)
	end

	if not Config.RayEnabled or type(BallReplicator) ~= "table" or not BallReplicator.hasState then
		renderCurve({})
		return
	end

	local history = BallReplicator.history
	local snap = history and history[#history]
	if not snap or typeof(snap.position) ~= "Vector3" then
		renderCurve({})
		return
	end

	local snapLatency = getSnapLatencySec(snap)

	local targetPos = getTargetPosFromSnap(snap)
	local age = snapLatency

	local rawPts = {}
	for i = 0, Config.Samples do
		local alpha = i / Config.Samples
		local offset = age + Config.HorizonSec * alpha
		local pt = simulateAtOffset(BallReplicator, snap, targetPos, offset)
		if pt then
			table.insert(rawPts, pt)
		end
	end

	local drawPts = buildSmoothCurvePoints(rawPts, Config.CurvePull)
	if Config.TrimPassedTrail and #drawPts >= 2 then
		local ballPos = getCurrentBallPosition(BallReplicator, snap, targetPos, age)
		drawPts = trimTrailBehindBall(drawPts, ballPos)
	end

	local ready = Config:tryDeflect(BallReplicator, snap, targetPos, age, snapLatency, dt)
	renderCurve(drawPts, ready and Config.AlertColor or Config.RayColor)

	if enabled and ready and not Parried and not SpamParry then
		Parried = true
		if Config.ParryMethod == "Remote" then
	      	deflect(getCurveDirection())
   elseif Config.ParryMethod == "Keypress" then
       TouchTap:Fire()
   end
	end
end)

local abc = os.clock
function doParry(time)
	if not SpamParry or (abc() - lastTime) < (CPS or time) then
		return
	end
	if SpamParry and (abc() - lastTime) >= (CPS or time) then
		lastTime = abc()
   if Config.ParryMethod == "Remote" then
	      	deflect(workspace.CurrentCamera.CFrame.LookVector)
   elseif Config.ParryMethod == "Keypress" then
       TouchTap:Fire()
   end
	end
end

task.spawn(function()
     RunService.PreRender:Connect(doParry)
	 RunService:BindToRenderStep("spam_parry", Enum.RenderPriority.First.Value, doParry)
     RunService:BindToRenderStep("spam_parry2", Enum.RenderPriority.Camera.Value, doParry)
	 RunService:BindToRenderStep("spam_parry3", Enum.RenderPriority.Character.Value, doParry)
     RunService.PreAnimation:Connect(doParry)
     RunService.PreSimulation:Connect(doParry)
     RunService.PostSimulation:Connect(doParry)
end)

RunService.PostSimulation:Connect(function()
	if Ownership then return end
	if AutoSpam then
		SpamParry = isInClash(player, refreshBall())
	else
		SpamParry = false
	end
end)

RunService.PreRender:Connect(function()
	if not visual then
		return
	end
	if isInClash(player, refreshBall()) then
		visual.Color = visual.Color:Lerp(Color3.fromRGB(0, 0, 0), 0.4)
	else
		visual.Color = visual.Color:Lerp(Color3.fromRGB(255, 255, 255), 0.4)
	end
end)

RunService.PostSimulation:Connect(function()
	if not enabled then
		return
	end

	local char = player.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	local cam = Workspace.CurrentCamera
	if not (hrp and cam) then
		return
	end

	local entry = getCurrentTrainingEntry(hrp.Position)
	local snap = entry and entry.Snapshot
	if not snap or snap.GoalUserId ~= player.UserId then
		return
	end

	local predictionPos = Config:SimulateFrom(snap, nil, 0.5)
	if not Parried2 and typeof(predictionPos) == "Vector3" and (predictionPos - hrp.Position).Magnitude <= (TrainingShared.DeflectDistance + 1) then
		Parried2 = true
		ReplicatedStorage.Training.Remotes.Block:FireServer(cam.CFrame.Position, cam.CFrame.LookVector)
	end
end)

task.wait(1.5)

do
	local combat = Window:DrawTab({
		Name = "Combat",
		Icon = "swords",
		Type = "Single"
	})
	local main = combat:DrawSection({ Name = "Combat" })
	main:AddSlider({
		Name = "Clicks Per Second",
		Min = 1,
		Max = 360,
		Default = 30,
		Round = 0,
		Flag = "dhjwidujd",
		Callback = function(Value)
			CPS = 1 / Value
		end
	})
	main:AddDropdown({
		Name = "Curve Ball",
		Default = selectedCurveMode,
		Values = {"Camera", "Random", "Front", "Back", "Down", "Left", "Right", "Diagonal"},
		Flag = "curve_ball_mode",
		Callback = function(Value)
			selectedCurveMode = Value
		end
	})
 main:AddDropdown({
		Name = "Parry Method",
		Default = Config.ParryMethod,
		Values = {"Remote","Keypress"},
		Flag = "parry_method",
		Callback = function(Value)
			Config.ParryMethod = Value
		end
	})
	main:AddToggle({
		Name = "Auto Parry",
		Flag = "zjwkdncheiw",
		Default = false,
		Callback = function(state)
			enabled = state
			if not state then
				Parried = false
				lastParriedSnapTime = nil
			end
		end
	})
	main:AddToggle({
		Name = "Auto Spam",
		Flag = "owkdjdiw",
		Default = false,
		Callback = function(state)
			AutoSpam = state
			if not state then
				SpamParry = false
			end
			btn.Visible = true
		end
	})
	main:AddToggle({
		Name = "Show Visualizer",
		Flag = "xhfwixfjwd",
		Default = false,
		Callback = function(state)
			ShowVisualizer = state
		end
	})
end
gui.Name = "ManualSpamGui"
gui.ResetOnSpawn = false
btn.Name = "ManualSpamBtn"
btn.Size = UDim2.fromOffset(120, 42)
btn.Position = UDim2.new(0.8, 0, 0.7, 0)
btn.Text = "Manual Spam"
btn.BackgroundColor3 = Color3.fromRGB(30, 30, 35)
btn.TextColor3 = Color3.fromRGB(255, 255, 255)
btn.Active = true
btn.Draggable = true
btn.Visible = false
Notifier.new({
	Title = "Loader Script!",
	Content = "Thank you for use this script!",
	Duration = 10,
	Icon = "rbxassetid://15544034532"
})
