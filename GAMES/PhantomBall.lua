-- [1/4] Services, UI, Config & Curve Modes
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
