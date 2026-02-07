-- // SERVICES // --
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")
local AnimalsData = require(ReplicatedStorage:WaitForChild("Datas"):WaitForChild("Animals"))

-- // SETTINGS SYSTEM // --
local SETTINGS_FILE = "ZLX_Settings.json"
local CONFIG = {
    AUTO_STEAL_NEAREST = false,
    SPEED_HACK_TOGGLE = false
}

local function LoadSettings()
    if isfile and isfile(SETTINGS_FILE) then
        local success, data = pcall(function() return HttpService:JSONDecode(readfile(SETTINGS_FILE)) end)
        if success and type(data) == "table" then
            for k, v in pairs(data) do CONFIG[k] = v end
        end
    end
end

local function SaveSettings()
    if writefile then writefile(SETTINGS_FILE, HttpService:JSONEncode(CONFIG)) end
end

LoadSettings()

-- // TELEPORT CONFIG // --
local WAYPOINT_1 = CFrame.new(-410.89, -6.11, 28.41)
local WAYPOINT_2 = CFrame.new(-408.59, -6.11, 119.49)
local WAYPOINT_3 = CFrame.new(-334.84, -4.65, 101.08)
local FINAL_DESTINATION = CFrame.new(-351.00, -7.30, 77.00) 

local isExecutingSequence = false
local canUseSpeedNow = true 

-- // SPEED CONFIG (ADJUSTED: +1 FASTER) // --
local BOOSTED_WALK_SPEED = 22 
local VELOCITY_MULT = 1.20

-- // DESYNC LOGIC // --
local desynced = false
local desyncReady = false 
local lockedPos = nil
local desyncLoopConnection = nil

local function FORCE_RESET_CHARACTER()
    local char = LocalPlayer.Character
    if not char then return end
    task.spawn(function()
        local hum = char:FindFirstChildOfClass("Humanoid")
        if hum then 
            hum.Health = 0 
            hum:ChangeState(Enum.HumanoidStateType.Dead)
        end
        char:BreakJoints()
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if hrp then hrp.CFrame = CFrame.new(999999, 999999, 999999) end
        task.wait(0.1)
        char:ClearAllChildren()
        char:Destroy()
    end)
end

local function PREPARE_DESYNC()
    local char = LocalPlayer.Character
    local hrp = char and char:FindFirstChild("HumanoidRootPart")
    if hrp then
        lockedPos = hrp.Position
        desyncReady = true
        desynced = false
        setfflag("NextGenReplicatorEnabledWrite4", "False")
        task.wait(0.01)
        setfflag("NextGenReplicatorEnabledWrite4", "True")
        FORCE_RESET_CHARACTER()
    end
end

local function ACTIVATE_DESYNC()
    if not desyncReady or desynced then return end
    desynced = true
    desyncReady = false
    if desyncLoopConnection then desyncLoopConnection:Disconnect() end
    desyncLoopConnection = RunService.Heartbeat:Connect(function()
        if desynced and lockedPos then
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then hrp.CFrame = CFrame.new(lockedPos) end
        end
    end)
end

-- // STEAL & CIRCLE CONFIG // --
local allAnimalsCache = {}
local InternalStealCache = {}
local AUTO_STEAL_PROX_RADIUS = 100 
local IsStealing = false
local StealProgress = 0
local circleParts = {}
local PartsCount = 65
local PART_COLOR = Color3.fromRGB(180, 0, 255)

-- // CORE UTILITIES // --
local function getHRP()
    local char = LocalPlayer.Character
    return char and (char:FindFirstChild("HumanoidRootPart") or char:FindFirstChild("UpperTorso"))
end

local function isMyBase(plotName)
    local plot = workspace.Plots:FindFirstChild(plotName)
    if not plot then return false end
    local sign = plot:FindFirstChild("PlotSign")
    if sign then
        local yourBase = sign:FindFirstChild("YourBase")
        if yourBase and yourBase:IsA("BillboardGui") then return yourBase.Enabled == true end
    end
    return false
end

-- // SCANNER LOGIC // --
local function scanSinglePlot(plot)
    if not plot or not plot:IsA("Model") or isMyBase(plot.Name) then return end
    local podiums = plot:FindFirstChild("AnimalPodiums")
    if not podiums then return end
    for _, podium in ipairs(podiums:GetChildren()) do
        if podium:IsA("Model") and podium:FindFirstChild("Base") then
            local animalName = "Unknown"
            local spawn = podium.Base:FindFirstChild("Spawn")
            if spawn then
                for _, child in ipairs(spawn:GetChildren()) do
                    if child:IsA("Model") and child.Name ~= "PromptAttachment" then
                        animalName = child.Name
                        local animalInfo = AnimalsData[animalName]
                        if animalInfo and animalInfo.DisplayName then animalName = animalInfo.DisplayName end
                        break
                    end
                end
            end
            table.insert(allAnimalsCache, {
                name = animalName, plot = plot.Name, slot = podium.Name,
                worldPosition = podium:GetPivot().Position,
                uid = plot.Name .. "_" .. podium.Name,
            })
        end
    end
end

local function initializeScanner()
    task.wait(2)
    local plots = workspace:WaitForChild("Plots", 10)
    if not plots then return end
    for _, plot in ipairs(plots:GetChildren()) do scanSinglePlot(plot) end
    task.spawn(function()
        while task.wait(5) do
            allAnimalsCache = {}
            for _, plot in ipairs(plots:GetChildren()) do if plot:IsA("Model") then scanSinglePlot(plot) end end
        end
    end)
end

-- // STEAL CALLBACKS // --
local function findProximityPromptForAnimal(animalData)
    local plot = workspace.Plots:FindFirstChild(animalData.plot)
    local podiums = plot and plot:FindFirstChild("AnimalPodiums")
    local podium = podiums and podiums:FindFirstChild(animalData.slot)
    local spawn = podium and podium.Base:FindFirstChild("Spawn")
    local attach = spawn and spawn:FindFirstChild("PromptAttachment")
    if attach then
        for _, p in ipairs(attach:GetChildren()) do if p:IsA("ProximityPrompt") then return p end end
    end
    return nil
end

local function buildStealCallbacks(prompt)
    if InternalStealCache[prompt] then return end
    local data = { holdCallbacks = {}, triggerCallbacks = {}, ready = true }
    local ok1, conns1 = pcall(getconnections, prompt.PromptButtonHoldBegan)
    if ok1 and type(conns1) == "table" then
        for _, conn in ipairs(conns1) do if type(conn.Function) == "function" then table.insert(data.holdCallbacks, conn.Function) end end
    end
    local ok2, conns2 = pcall(getconnections, prompt.Triggered)
    if ok2 and type(conns2) == "table" then
        for _, conn in ipairs(conns2) do if type(conn.Function) == "function" then table.insert(data.triggerCallbacks, conn.Function) end end
    end
    if (#data.holdCallbacks > 0) or (#data.triggerCallbacks > 0) then InternalStealCache[prompt] = data end
end

local function executeInternalStealAsync(prompt)
    local data = InternalStealCache[prompt]
    if not data or not data.ready then return end
    data.ready = false
    IsStealing = true
    task.spawn(function()
        for _, fn in ipairs(data.holdCallbacks) do task.spawn(fn) end
        local startTime = tick()
        while tick() - startTime < 1.3 do
            StealProgress = (tick() - startTime) / 1.3
            task.wait(0.05)
        end
        StealProgress = 1
        for _, fn in ipairs(data.triggerCallbacks) do task.spawn(fn) end
        task.wait(0.1)
        data.ready = true
        task.wait(0.3)
        IsStealing = false
        StealProgress = 0
    end)
end

-- // GUI CONSTRUCTION // --
local mainGui = Instance.new("ScreenGui", PlayerGui)
mainGui.Name = "ZLXHubMain"
mainGui.ResetOnSpawn = false

local dragFrame = Instance.new("Frame", mainGui)
dragFrame.Size = UDim2.new(0, 320, 0, 440)
dragFrame.Position = UDim2.new(0.5, -160, 0.5, -220)
dragFrame.BackgroundColor3 = Color3.fromRGB(10, 10, 10)
dragFrame.BorderSizePixel = 0
Instance.new("UICorner", dragFrame).CornerRadius = UDim.new(0, 15)

local mainStroke = Instance.new("UIStroke", dragFrame)
mainStroke.Thickness = 4
mainStroke.Color = Color3.fromRGB(160, 0, 255)

local title = Instance.new("TextLabel", dragFrame)
title.Size = UDim2.new(1, 0, 0, 60)
title.Text = "ZLX HUB"
title.Font = Enum.Font.GothamBold; title.TextColor3 = Color3.fromRGB(200, 100, 255); title.TextSize = 28; title.BackgroundTransparency = 1

local container = Instance.new("Frame", dragFrame)
container.Size = UDim2.new(0.9, 0, 0.72, 0); container.Position = UDim2.new(0.05, 0, 0.16, 0); container.BackgroundTransparency = 1
local layout = Instance.new("UIListLayout", container)
layout.Padding = UDim.new(0, 12); layout.HorizontalAlignment = Enum.HorizontalAlignment.Center

local function createBtn(txt, col)
    local b = Instance.new("TextButton", container)
    b.Size = UDim2.new(1, 0, 0, 42); b.Text = txt; b.Font = Enum.Font.GothamBold; b.TextColor3 = Color3.new(1,1,1); b.BackgroundColor3 = col; b.BorderSizePixel = 0
    Instance.new("UICorner", b).CornerRadius = UDim.new(0, 8)
    local bs = Instance.new("UIStroke", b); bs.Thickness = 2; bs.Color = Color3.fromRGB(180, 0, 255)
    return b
end

local grabButton = createBtn("INSTA GRAB: OFF", Color3.fromRGB(25, 25, 25))
local startButton = createBtn("START TELEPORT", Color3.fromRGB(60, 0, 150))
local desyncBtn = createBtn("ENABLE DESYNC (K)", Color3.fromRGB(90, 0, 180))
local speedBtn = createBtn("SPEED HACK: OFF", Color3.fromRGB(25, 25, 25))

local footer = Instance.new("TextLabel", dragFrame)
footer.Size = UDim2.new(1, 0, 0, 30); footer.Position = UDim2.new(0, 0, 0.93, 0); footer.Text = "https://discord.gg/768gtbVB28"
footer.TextColor3 = Color3.fromRGB(160, 0, 255); footer.Font = Enum.Font.Gotham; footer.TextSize = 14; footer.BackgroundTransparency = 1

local showbarFrame = Instance.new("Frame", dragFrame)
showbarFrame.Size = UDim2.new(0.9, 0, 0, 8)
showbarFrame.Position = UDim2.new(0.05, 0, 0.88, 0)
showbarFrame.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
Instance.new("UICorner", showbarFrame)
local progressBarFill = Instance.new("Frame", showbarFrame)
progressBarFill.Size = UDim2.new(0, 0, 1, 0); progressBarFill.BackgroundColor3 = Color3.fromRGB(180, 0, 255); Instance.new("UICorner", progressBarFill)

local function updateUI()
    grabButton.Text = CONFIG.AUTO_STEAL_NEAREST and "INSTA GRAB: ON" or "INSTA GRAB: OFF"
    grabButton.BackgroundColor3 = CONFIG.AUTO_STEAL_NEAREST and Color3.fromRGB(120, 0, 255) or Color3.fromRGB(25, 25, 25)
    speedBtn.Text = CONFIG.SPEED_HACK_TOGGLE and "SPEED HACK: ON" or "SPEED HACK: OFF"
    speedBtn.BackgroundColor3 = CONFIG.SPEED_HACK_TOGGLE and Color3.fromRGB(120, 0, 255) or Color3.fromRGB(25, 25, 25)
end
updateUI()

-- // DRAGGABLE // --
local function makeDraggable(gui)
    local dragging, dragInput, dragStart, startPos
    gui.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true; dragStart = input.Position; startPos = gui.Position
            input.Changed:Connect(function() if input.UserInputState == Enum.UserInputState.End then dragging = false end end)
        end
    end)
    UserInputService.InputChanged:Connect(function(input)
        if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
            local delta = input.Position - dragStart
            gui.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
        end
    end)
end
makeDraggable(dragFrame)

-- // TELEPORT SEQUENCE // --
local function RunTeleportSequence()
    if isExecutingSequence then return end
    local hrp = getHRP()
    if not hrp then return end
    isExecutingSequence = true
    canUseSpeedNow = false
    
    hrp.CFrame = WAYPOINT_1; task.wait(0.1)
    hrp.CFrame = WAYPOINT_2; task.wait(0.1)
    hrp.CFrame = WAYPOINT_3
    
    CONFIG.AUTO_STEAL_NEAREST = true
    updateUI()
    
    task.wait(1.3)
    hrp.CFrame = FINAL_DESTINATION
    task.wait(0.2)
    
    CONFIG.AUTO_STEAL_NEAREST = false
    updateUI()
    isExecutingSequence = false
    canUseSpeedNow = true
end

-- // CLICK EVENTS // --
grabButton.MouseButton1Click:Connect(function() CONFIG.AUTO_STEAL_NEAREST = not CONFIG.AUTO_STEAL_NEAREST; updateUI(); SaveSettings() end)
speedBtn.MouseButton1Click:Connect(function() CONFIG.SPEED_HACK_TOGGLE = not CONFIG.SPEED_HACK_TOGGLE; updateUI(); SaveSettings() end)
startButton.MouseButton1Click:Connect(RunTeleportSequence)
desyncBtn.MouseButton1Click:Connect(PREPARE_DESYNC)

-- // MAIN LOOPS // --
RunService.RenderStepped:Connect(function()
    progressBarFill.Size = IsStealing and UDim2.new(StealProgress, 0, 1, 0) or UDim2.new(0, 0, 1, 0)
    
    local hrp = getHRP()
    if hrp and #circleParts > 0 then
        for i, part in ipairs(circleParts) do
            local angle = math.rad(i * 360 / PartsCount)
            local pos = hrp.Position + Vector3.new(math.cos(angle) * AUTO_STEAL_PROX_RADIUS, -2.5, math.sin(angle) * AUTO_STEAL_PROX_RADIUS)
            part.CFrame = CFrame.new(pos, hrp.Position)
        end
    end
end)

RunService.Heartbeat:Connect(function()
    if CONFIG.SPEED_HACK_TOGGLE and canUseSpeedNow then
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hrp and hum and hum.MoveDirection.Magnitude > 0 then
            hrp.Velocity = Vector3.new(hum.MoveDirection.X * BOOSTED_WALK_SPEED * VELOCITY_MULT, hrp.Velocity.Y, hum.MoveDirection.Z * BOOSTED_WALK_SPEED * VELOCITY_MULT)
        end
    end

    if not CONFIG.AUTO_STEAL_NEAREST or IsStealing then return end
    local hrp = getHRP()
    if not hrp then return end
    local nearest, minDist = nil, math.huge
    for _, animalData in ipairs(allAnimalsCache) do
        local dist = (hrp.Position - animalData.worldPosition).Magnitude
        if dist < minDist and dist <= AUTO_STEAL_PROX_RADIUS then
            minDist = dist; nearest = animalData
        end
    end
    if nearest then
        local prompt = findProximityPromptForAnimal(nearest)
        if prompt then buildStealCallbacks(prompt); executeInternalStealAsync(prompt) end
    end
end)

UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    if input.KeyCode == Enum.KeyCode.K then PREPARE_DESYNC()
    elseif input.KeyCode == Enum.KeyCode.F then ACTIVATE_DESYNC() end
end)

-- // INIT // --
local function createCircle()
    for _, v in ipairs(circleParts) do v:Destroy() end
    circleParts = {}
    for i = 1, PartsCount do
        local p = Instance.new("Part", workspace)
        p.Anchored = true; p.CanCollide = false; p.Material = Enum.Material.Neon; p.Color = PART_COLOR; p.Transparency = 0.3
        p.Size = Vector3.new(1, 0.2, 0.3)
        table.insert(circleParts, p)
    end
end

initializeScanner()
createCircle()
