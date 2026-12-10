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

local trainingAreas = {}
local lastParriedSnapTime = nil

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

local function makeArgs()
	local b = buffer.create(35)
	buffer.writeu8(b, 0, 1)

	local cam = Workspace.CurrentCamera
	local cf = cam and cam.CFrame or CFrame.identity
	local pos = cf.Position
	local look = cf.LookVector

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
local Parried = false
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
