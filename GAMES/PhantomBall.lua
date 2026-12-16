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
	Snapshot = {}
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

-- [2/4] Module Loading, DeflectAbility, & ParryPhysics Simulation
local brFolder = ReplicatedStorage.TS.BallReplicator

local BallReplicator
repeat
	local ok, mod = pcall(require, brFolder:WaitForChild("BallReplicator"))
	if ok and type(mod) == "table" and type(mod.BallReplicator) == "table" then
		BallReplicator = mod.BallReplicator
	end
	if type(BallReplicator) ~= "table" then
		task.wait()
	end
until type(BallReplicator) == "table"

local ParryPhysics
repeat
	local ok, mod = pcall(require, brFolder:WaitForChild("ParryPhysics"))
	if ok and type(mod) == "table" and type(mod.step) == "function" then
		ParryPhysics = mod
	else
		task.wait()
	end
until type(ParryPhysics) == "table"

local BallBounce
repeat
	local ok, mod = pcall(require, brFolder:WaitForChild("BallBounce"))
	if ok and type(mod) == "table" and type(mod.Move) == "function" then
		BallBounce = mod
	else
		task.wait()
	end
until type(BallBounce) == "table"

local ParryConfig
pcall(function()
	ParryConfig = require(brFolder:WaitForChild("ParryConfig"))
end)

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

local function cloneFlight(flight)
	if type(flight) ~= "table" then
		return nil
	end
	return table.clone(flight)
end

local function getTargetPosFromReplicator(br)
	local tid = Workspace:GetAttribute("GameBallTarget")
	if type(tid) == "number" and tid ~= 0 then
		local entity = Players:GetPlayerByUserId(tid) or (PracticeBot and PracticeBot.Find(tid))
		local char = entity and entity.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			return root.Position
		end
	end
	return getRootPosition(player)
end

local function getCurrentBallPosition(br)
	if type(br) ~= "table" then
		return nil
	end
	if typeof(br.lastRenderPosition) == "Vector3" then
		return br.lastRenderPosition
	end
	if typeof(br.pos) == "Vector3" then
		return br.pos
	end
	local sync = br.syncData
	if type(sync) == "table" then
		if typeof(sync.RealPosition) == "Vector3" then
			return sync.RealPosition
		end
		if typeof(sync.TeleportPosition) == "Vector3" then
			return sync.TeleportPosition
		end
	end
	return nil
end

local function simulateAtOffset(br, startPos, targetPos, offsetSec)
	if typeof(startPos) ~= "Vector3" then
		return nil
	end
	if type(offsetSec) ~= "number" or offsetSec <= 0 then
		return startPos
	end
	if type(br) ~= "table" or br.held or typeof(targetPos) ~= "Vector3" then
		return startPos
	end

	local flight = cloneFlight(br.flight)
	if not flight then
		return startPos
	end

	local pos = startPos
	local rem = math.min(offsetSec, 1)
	local hitRange = (ParryConfig and ParryConfig.HitRange) or 1000
	local curveScale = (ParryConfig and ParryConfig.CurveScale) or 1

	while rem > 1e-4 do
		local dtStep = math.min(rem, 1 / 120)
		rem -= dtStep

		local prevSpeed = flight.speed or 0
		local speedRate = flight.speedRate or 0
		local speedLimit = flight.speedLimit or prevSpeed
		local nextSpeed = math.min(speedLimit, prevSpeed + speedRate * dtStep)
		flight.speed = (prevSpeed + nextSpeed) * 0.5

		if (flight.bouncesLeft or 0) > 0 then
			local stepPos = ParryPhysics.step(dtStep, pos, targetPos, flight)
			local delta = stepPos - pos
			local dist = delta.Magnitude
			if dist > 1e-4 then
				local movePos, bounceDir = BallBounce.Move(pos, delta / dist, dist, targetPos, hitRange)
				if bounceDir ~= nil then
					flight.bouncesLeft = (flight.bouncesLeft or 0) - 1
					pos = movePos
					local launched = ParryPhysics.launch(movePos, targetPos, bounceDir, nextSpeed, curveScale, false)
					launched.id = flight.id
					launched.speedRate = flight.speedRate
					launched.speedLimit = flight.speedLimit
					launched.bouncesLeft = flight.bouncesLeft
					flight = launched
				else
					pos = stepPos
				end
			end
		else
			pos = ParryPhysics.step(dtStep, pos, targetPos, flight)
		end

		flight.speed = nextSpeed
	end

	return pos
end
