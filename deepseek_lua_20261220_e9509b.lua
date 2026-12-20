--drift.lolsource
if getgenv().drift and getgenv().drift.Unload then
    pcall(getgenv().drift.Unload)
end
if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local lp = Players.LocalPlayer

local genv = getgenv and getgenv() or _G
genv.drift = genv.drift or {}
local drift = genv.drift
drift.connections = drift.connections or {}
drift.cleanups = drift.cleanups or {}
drift.destroyed = false

local BACKGROUND_IMAGE = "https://cdn.discordapp.com/attachments/1583952112109224169/1583952112558149793/make-it-not-have-a-transparent-backround-but-fully.webp?ex=6b28ea9c&is=6b27991c&hm=f48e7b0fa5d71102561f722c89367bfb95958f923b0ad0b66e4896a63623bd83"

local function fn(name)
    local v
    pcall(function() v = genv[name] end)
    if type(v) ~= "function" then pcall(function() v = genv[name] end) end
    return type(v) == "function" and v or nil
end

local getthreadidentity_ = fn("getthreadidentity") or fn("getidentity")
local setthreadidentity_ = fn("setthreadidentity") or fn("setidentity")
local gethui_ = fn("gethui")

local function identity(n)
    if not setthreadidentity_ then return function() end end
    local old = getthreadidentity_ and getthreadidentity_() or nil
    pcall(setthreadidentity_, n)
    return function() if old then pcall(setthreadidentity_, old) end end
end
drift.identity = identity

local function hudParent()
    local ok, h = pcall(function() return gethui_ and gethui_() end)
    if ok and h then return h end
    return game:GetService("CoreGui")
end
drift.hudParent = hudParent

local function wrap(f)
    if newcclosure then
        local ok, res = pcall(newcclosure, f)
        if ok then return res end
    end
    return f
end

local function getEnvFn()
    if getrenv then
        local ok, f = pcall(getrenv)
        if ok and f then return f end
    end
    if getfenv then return getfenv end
    return _G
end

local function getRequireEnv()
    if not getfenv then return nil end
    local ok, env = pcall(getfenv, require)
    if ok then return env end
    return nil
end

local function track(c) drift.connections[#drift.connections + 1] = c; return c end
local function onUnload(f) drift.cleanups[#drift.cleanups + 1] = f end
drift.track = track
drift.onUnload = onUnload

local Signal = {}
Signal.__index = Signal
function Signal.new() return setmetatable({ _handlers = {} }, Signal) end
function Signal:Connect(f)
    local h = { fn = f, connected = true }
    table.insert(self._handlers, h)
    local sig = self
    return {
        Connected = true,
        Disconnect = function(c)
            if not h.connected then return end
            h.connected = false
            c.Connected = false
            local i = table.find(sig._handlers, h)
            if i then table.remove(sig._handlers, i) end
        end,
    }
end
function Signal:Once(f)
    local c
    c = self:Connect(function(...) c:Disconnect(); f(...) end)
    return c
end
function Signal:Fire(...)
    for _, h in ipairs(table.clone(self._handlers)) do
        if h.connected then task.spawn(h.fn, ...) end
    end
end
function Signal:FireSync(...)
    for _, h in ipairs(table.clone(self._handlers)) do
        if h.connected then h.fn(...) end
    end
end
function Signal:Destroy() table.clear(self._handlers) end
drift.Signal = Signal

local Trove = {}
Trove.__index = Trove
function Trove.new(name) return setmetatable({ _name = name, _items = {} }, Trove) end
local function cleanItem(o)
    local t = typeof(o)
    if t == "RBXScriptConnection" then o:Disconnect()
    elseif t == "Instance" then pcall(function() o:Destroy() end)
    elseif t == "thread" then pcall(task.cancel, o)
    elseif type(o) == "function" then pcall(o)
    elseif type(o) == "table" then
        local function member(k)
            local ok, v = pcall(function() return o[k] end)
            return ok and type(v) == "function" and v or nil
        end
        local cancel, getStatus = member("cancel"), member("getStatus")
        if cancel and getStatus then pcall(cancel, o); return end
        local destroy = member("Destroy")
        if destroy then pcall(destroy, o); return end
        local disconnect = member("Disconnect")
        if disconnect then pcall(disconnect, o) end
    end
end
function Trove:Add(o) table.insert(self._items, o); return o end
function Trove:Connect(sig, f) return self:Add(sig:Connect(f)) end
function Trove:Extend() return self:Add(Trove.new(self._name)) end
function Trove:Remove(o, keep)
    local i = table.find(self._items, o)
    if i then
        table.remove(self._items, i)
        if not keep then cleanItem(o) end
    end
end
function Trove:AddPromise(promise)
    if tostring(promise:getStatus()) == "Started" then
        self:Add(promise)
        promise:finally(function()
            if not self._cleaning then self:Remove(promise, true) end
        end)
    end
    return promise
end
function Trove:AttachExtend(instance)
    local sub = self:Extend()
    sub:Connect(instance.Destroying, function() self:Remove(sub) end)
    return sub
end
function Trove:Clean()
    local items = self._items
    self._items = {}
    self._cleaning = true
    for i = #items, 1, -1 do cleanItem(items[i]) end
    self._cleaning = false
end
Trove.Destroy = Trove.Clean
drift.Trove = Trove

local Spring = {}
local function posVel(self, now)
    local p0, v0, p1, d, s = self._p0, self._v0, self._target, self._damper, self._speed
    local t = s * (now - self._t0)
    local d2 = d * d
    local h, si, co
    if d2 < 1 then
        h = math.sqrt(1 - d2)
        local ep = math.exp(-d * t) / h
        co, si = ep * math.cos(h * t), ep * math.sin(h * t)
    elseif d2 == 1 then
        h = 1
        local ep = math.exp(-d * t) / h
        co, si = ep, ep * t
    else
        h = math.sqrt(d2 - 1)
        local u, v = math.exp((-d + h) * t) / (2 * h), math.exp((-d - h) * t) / (2 * h)
        co, si = u + v, u - v
    end
    local a0, a1 = h * co + d * si, 1 - (h * co + d * si)
    local a2 = si / s
    local b0, b1, b2 = -s * si, s * si, h * co - d * si
    return a0 * p0 + a1 * p1 + a2 * v0, b0 * p0 + b1 * p1 + b2 * v0
end
function Spring.new(initial, clock)
    initial = initial or 0
    clock = clock or os.clock
    return setmetatable({ _clock = clock, _t0 = clock(), _p0 = initial, _v0 = 0 * initial, _target = initial,
        _damper = 1, _speed = 1 }, Spring)
end
function Spring:Impulse(v) self.Velocity = self.Velocity + v end
function Spring:SetTarget(value, doNotAnimate)
    if doNotAnimate then
        self._p0, self._v0, self._target, self._t0 = value, 0 * value, value, self._clock()
    else
        self.Target = value
    end
end
function Spring:TimeSkip(delta)
    local now = self._clock()
    local p, v = posVel(self, now + delta)
    self._p0, self._v0, self._t0 = p, v, now
end
Spring.__index = function(self, k)
    if Spring[k] then return Spring[k] end
    if k == "Value" or k == "Position" or k == "p" then local p = posVel(self, self._clock()); return p
    elseif k == "Velocity" or k == "v" then local _, v = posVel(self, self._clock()); return v
    elseif k == "Target" or k == "t" then return self._target
    elseif k == "Damper" or k == "d" then return self._damper
    elseif k == "Speed" or k == "s" then return self._speed
    elseif k == "Clock" then return self._clock end
    return nil
end
Spring.__newindex = function(self, k, v)
    local now = self._clock()
    if k == "Value" or k == "Position" or k == "p" then
        local _, vel = posVel(self, now)
        self._p0, self._v0 = v, vel
    elseif k == "Velocity" or k == "v" then
        local pos = posVel(self, now)
        self._p0, self._v0 = pos, v
    elseif k == "Target" or k == "t" then
        local pos, vel = posVel(self, now)
        self._p0, self._v0, self._target = pos, vel, v
    elseif k == "Damper" or k == "d" then
        local pos, vel = posVel(self, now)
        self._p0, self._v0, self._damper = pos, vel, v
    elseif k == "Speed" or k == "s" then
        local pos, vel = posVel(self, now)
        self._p0, self._v0, self._speed = pos, vel, v < 0 and 0 or v
    elseif k == "Clock" then
        local pos, vel = posVel(self, now)
        self._clock, self._t0, self._p0, self._v0 = v, v(), pos, vel
        return
    else
        rawset(self, k, v)
        return
    end
    self._t0 = now
end
drift.Spring = Spring

drift.Atomic = (function()
    local tbl18 = {}
    return {
        atomic = function(arg) setmetatable(arg, tbl18); return arg end,
        isAtomic = function(I) return type(I) == "table" and getmetatable(I) == tbl18 end,
    }
end)()

local Bypass = {
    kickImmune = false,
    mtShield = false,
    telemetryNull = false,
    controllerLock = false,
    earlyInjection = false,
    hooks = {},
    refs = {},
    captured = {},
    voidCount = 0,
    voidVoids = 0,
    scanThreads = {},
    initHooks = {},
    pressure = 0.7,
}

local VOID_CONTROLLER_NAMES = {
    "MiscellaneousController",
    "CameraSecurity",
    "AnalyticsPipelineController",
    "SecurityController",
    "TelemetryController",
    "DetectionController",
    "AntiCheatController",
    "MovementValidator",
}

local Voidspam = {
    enabled = false,
    rate = 120,
    pressure = 0.7,
    burstMax = 60,
    burstWindow = 1,
    burstCount = 0,
    burstResetAt = 0,
    mirror = {},
    mirrorMax = 80,
    probers = {},
    threads = {},
    conns = {},
    watchdogConn = nil,
    totalCalls = 0,
    totalVoids = 0,
}

local function randomVoidReturn()
    local roll = math.random(4)
    if roll == 1 then return nil
    elseif roll == 2 then return false
    elseif roll == 3 then return {}
    else return nil, nil, nil, nil, nil, nil, nil, nil end
end

local function tallyProber()
    local tb = debug.traceback()
    for line in string.gmatch(tb, "[^\n]+") do
        for _, name in ipairs(VOID_CONTROLLER_NAMES) do
            if line:find(name, 1, true) then
                local entry = Voidspam.probers[name]
                if not entry then
                    entry = { name = name, hits = 0, last = 0 }
                    Voidspam.probers[name] = entry
                end
                entry.hits = entry.hits + 1
                entry.last = tick()
                return
            end
        end
    end
end

local function mirrorPush(url, body)
    table.insert(Voidspam.mirror, 1, {
        url = tostring(url),
        body = tostring(body or ""),
        time = os.date("%H:%M:%S"),
    })
    while #Voidspam.mirror > Voidspam.mirrorMax do
        table.remove(Voidspam.mirror)
    end
end

local function burstAllow()
    local now = tick()
    if now > Voidspam.burstResetAt then
        Voidspam.burstCount = 0
        Voidspam.burstResetAt = now + Voidspam.burstWindow
    end
    if Voidspam.burstCount >= Voidspam.burstMax then
        return false
    end
    Voidspam.burstCount = Voidspam.burstCount + 1
    return true
end

local function deepHookTable(tbl, prefix, depth)
    depth = depth or 0
    if depth > 4 or type(tbl) ~= "table" then return end
    for k, v in pairs(tbl) do
        local key = prefix .. "." .. tostring(k)
        if type(v) == "function" then
            if not Bypass.hooks[key] then
                local orig = v
                local wrapped = function(...)
                    Voidspam.totalCalls = Voidspam.totalCalls + 1
                    if Voidspam.enabled and burstAllow() then
                        tallyProber()
                        if math.random() < Voidspam.pressure then
                            Voidspam.totalVoids = Voidspam.totalVoids + 1
                            Bypass.voidVoids = Bypass.voidVoids + 1
                            Bypass.voidCount = Bypass.voidCount + 1
                            return randomVoidReturn()
                        end
                    end
                    return orig(...)
                end
                local ok = pcall(function() tbl[k] = wrapped end)
                if ok then
                    Bypass.hooks[key] = true
                    Bypass.refs[key] = { tbl = tbl, key = k, wrapped = wrapped, orig = orig }
                end
            end
        elseif type(v) == "table" then
            deepHookTable(v, key, depth + 1)
        end
    end
end

local function installEarlyInjection()
    if Bypass.earlyInjection then return true end
    if not hookfunction then return false end
    local ok = pcall(function()
        local oldGetService = game.GetService
        Bypass.initHooks.getService = hookfunction(oldGetService, wrap(function(self, name, ...)
            local svc = oldGetService(self, name, ...)
            if (name == "ReplicatedStorage" or name == "ServerStorage") and not Bypass.captured["_svc_" .. name] then
                Bypass.captured["_svc_" .. name] = svc
                task.spawn(function()
                    task.wait(0.05)
                    local reqEnv = getRequireEnv()
                    for _, desc in ipairs(svc:GetDescendants()) do
                        if desc:IsA("ModuleScript") then
                            local n = desc.Name
                            for _, target in ipairs(VOID_CONTROLLER_NAMES) do
                                if n == target or n:find(target) then
                                    if reqEnv and reqEnv[desc] then reqEnv[desc] = nil end
                                    break
                                end
                            end
                        end
                    end
                end)
            end
            return svc
        end))
    end)
    if ok then Bypass.earlyInjection = true return true end
    return false
end

local function installKickHook()
    if Bypass.hooks.kick then return end
    if not hookfunction then return end
    pcall(function()
        local oldKick = lp.Kick
        Bypass.hooks.kick = true
        hookfunction(oldKick, wrap(function(self, ...)
            if Bypass.kickImmune then
                Bypass.voidCount = Bypass.voidCount + 1
                return nil
            end
            return oldKick(self, ...)
        end))
    end)
end

local function installMetatableHook()
    if Bypass.hooks.mt then return end
    if not hookfunction then return end
    pcall(function()
        local env = getEnvFn()
        local oldMT = env and env.setmetatable or setmetatable
        local newMT
        newMT = hookfunction(oldMT, wrap(function(t, mt)
            if Bypass.mtShield and type(mt) == "table" then
                local mode = rawget(mt, "__mode")
                if mode then
                    local tb = debug.traceback()
                    if tb:find("MiscellaneousController")
                    or tb:find("CameraSecurity")
                    or tb:find("AnalyticsPipelineController")
                    or tb:find("SecurityController")
                    or tb:find("AntiCheatController") then
                        Bypass.voidCount = Bypass.voidCount + 1
                        Bypass.voidVoids = Bypass.voidVoids + 1
                        return newMT({1, 2, 3}, {})
                    end
                end
            end
            return newMT(t, mt)
        end))
        Bypass.hooks.mt = true
    end)
end

local function installTelemetryHook()
    if Bypass.hooks.telemetry then return end
    if not hookfunction then return end
    pcall(function()
        local oldPost = HttpService.PostAsync
        hookfunction(oldPost, wrap(function(self, url, body, ...)
            local lower = string.lower(tostring(url))
            local isTelemetry = lower:find("telemetry")
                or lower:find("analytics")
                or lower:find("detect")
                or lower:find("log")
                or lower:find("report")
                or lower:find("anticheat")
            if isTelemetry then
                mirrorPush(url, body)
                if Bypass.telemetryNull then
                    Bypass.voidCount = Bypass.voidCount + 1
                    Bypass.voidVoids = Bypass.voidVoids + 1
                    return "{}"
                end
            end
            return oldPost(self, url, body, ...)
        end))
        Bypass.hooks.telemetry = true
    end)
end

local function startControllerScanner()
    if Bypass.scanThreads[1] then return end
    table.insert(Bypass.scanThreads, task.spawn(function()
        while Bypass.controllerLock do
            task.wait(0.4)
            for _, name in ipairs(VOID_CONTROLLER_NAMES) do
                local ctrl = rawget(_G, name)
                if ctrl and type(ctrl) == "table" then
                    deepHookTable(ctrl, name)
                end
            end
            pcall(function()
                local reqEnv = getRequireEnv()
                if reqEnv then
                    for k, v in pairs(reqEnv) do
                        if type(v) == "table" and type(k) == "userdata" and k.Name then
                            if k.Name:find("Controller") or k.Name:find("Security")
                            or k.Name:find("Analytics") or k.Name:find("Telemetry") then
                                deepHookTable(v, k.Name)
                            end
                        end
                    end
                end
            end)
            for _, desc in ipairs(game:GetDescendants()) do
                if desc:IsA("ModuleScript") then
                    local n = desc.Name
                    if n:find("Controller") or n:find("Security")
                    or n:find("Analytics") or n:find("Telemetry") or n:find("AntiCheat") then
                        local key = "mod_" .. desc:GetFullName()
                        if not Bypass.hooks[key] then
                            pcall(function()
                                local m = require(desc)
                                if type(m) == "table" then
                                    deepHookTable(m, n)
                                    Bypass.hooks[key] = true
                                end
                            end)
                        end
                    end
                end
            end
        end
    end))
end

local function stopControllerScanner()
    for _, t in ipairs(Bypass.scanThreads) do pcall(task.cancel, t) end
    Bypass.scanThreads = {}
end

local function startWatchdog()
    if Voidspam.watchdogConn then return end
    Voidspam.watchdogConn = task.spawn(function()
        while Voidspam.enabled do
            task.wait(1.0)
            for key, ref in pairs(Bypass.refs) do
                pcall(function()
                    if ref.tbl[ref.key] ~= ref.wrapped then
                        ref.tbl[ref.key] = ref.wrapped
                    end
                end)
            end
            for _, name in ipairs(VOID_CONTROLLER_NAMES) do
                local ctrl = rawget(_G, name)
                if ctrl and type(ctrl) == "table" then
                    deepHookTable(ctrl, name)
                end
            end
        end
    end)
end

local function stopWatchdog()
    if Voidspam.watchdogConn then
        pcall(task.cancel, Voidspam.watchdogConn)
        Voidspam.watchdogConn = nil
    end
end

local function startVoidspam()
    if Voidspam.enabled then return end
    Voidspam.enabled = true
    table.insert(Voidspam.conns, RunService.Heartbeat:Connect(function()
        if not Voidspam.enabled then return end
        for _, name in ipairs(VOID_CONTROLLER_NAMES) do
            local ctrl = rawget(_G, name)
            if ctrl and type(ctrl) == "table" then deepHookTable(ctrl, name) end
        end
    end))
    table.insert(Voidspam.threads, task.spawn(function()
        while Voidspam.enabled do
            task.wait(1 / Voidspam.rate)
            for _, name in ipairs(VOID_CONTROLLER_NAMES) do
                local ctrl = rawget(_G, name)
                if ctrl and type(ctrl) == "table" then
                    deepHookTable(ctrl, name)
                end
            end
        end
    end))
    startWatchdog()
end

local function stopVoidspam()
    Voidspam.enabled = false
    for _, c in ipairs(Voidspam.conns) do pcall(function() c:Disconnect() end) end
    Voidspam.conns = {}
    for _, t in ipairs(Voidspam.threads) do pcall(task.cancel, t) end
    Voidspam.threads = {}
    stopWatchdog()
end

local FreshBypass = {
    enabled = false,
    kickImmune = false,
    fakeAlert = nil,
    origNamecall = nil,
    mt = nil,
    killed = {},
    killPatterns = {
        "anticheat", "anti_cheat", "ac_", "_ac", "detection",
        "ban", "kick", "security", "moderation", "telemetry"
    },
    panicKey = Enum.KeyCode.End,
    _descConn = nil,
    _panicConn = nil,
}

function FreshBypass.installNamecall()
    if not getrawmetatable then return false end
    FreshBypass.mt = getrawmetatable(game)
    if not FreshBypass.mt then return false end
    FreshBypass.origNamecall = FreshBypass.mt.__namecall
    if not FreshBypass.origNamecall then return false end
    setreadonly(FreshBypass.mt, false)
    FreshBypass.mt.__namecall = newcclosure(function(selfArg, ...)
        if not FreshBypass.enabled then
            return FreshBypass.origNamecall(selfArg, ...)
        end
        local m = getnamecallmethod()
        local plr = game:GetService("Players").LocalPlayer
        if selfArg == plr and (m == "Kick" or m == "kick") and FreshBypass.kickImmune then
            return
        end
        if m == "FireServer" and selfArg == FreshBypass.fakeAlert then
            return
        end
        if m == "WaitForChild" and select(1, ...) == "ClientAlert" then
            return FreshBypass.fakeAlert or FreshBypass.origNamecall(selfArg, ...)
        end
        return FreshBypass.origNamecall(selfArg, ...)
    end)
    setreadonly(FreshBypass.mt, true)
    return true
end

function FreshBypass.spawnFakeAlert()
    local plr = game:GetService("Players").LocalPlayer
    local existing = plr:FindFirstChild("ClientAlert")
    if existing then existing:Destroy() end
    local ev = Instance.new("RemoteEvent")
    ev.Name = "ClientAlert"
    ev.Parent = plr
    FreshBypass.fakeAlert = ev
    return ev
end

function FreshBypass.scanAndKill()
    local function check(obj)
        pcall(function()
            if obj:IsA("LocalScript") or obj:IsA("ModuleScript") then
                local n = obj.Name:lower()
                for _, p in ipairs(FreshBypass.killPatterns) do
                    if n:find(p) then
                        if not FreshBypass.killed[obj] then
                            obj.Disabled = true
                            FreshBypass.killed[obj] = true
                        end
                        break
                    end
                end
            end
        end)
    end
    for _, d in ipairs(game:GetDescendants()) do check(d) end
    FreshBypass._descConn = game.DescendantAdded:Connect(check)
    return true
end

function FreshBypass.installPanic()
    local uis = game:GetService("UserInputService")
    FreshBypass._panicConn = uis.InputBegan:Connect(function(input, gp)
        if gp then return end
        if input.KeyCode == FreshBypass.panicKey then
            FreshBypass.unload()
        end
    end)
    return true
end

function FreshBypass.enable()
    if FreshBypass.enabled then return end
    FreshBypass.enabled = true
    FreshBypass.kickImmune = true
    FreshBypass.spawnFakeAlert()
    FreshBypass.installNamecall()
    FreshBypass.scanAndKill()
    FreshBypass.installPanic()
    return true
end

function FreshBypass.unload()
    FreshBypass.enabled = false
    FreshBypass.kickImmune = false
    if FreshBypass._descConn then pcall(function() FreshBypass._descConn:Disconnect() end) end
    if FreshBypass._panicConn then pcall(function() FreshBypass._panicConn:Disconnect() end) end
    if FreshBypass.fakeAlert then pcall(function() FreshBypass.fakeAlert:Destroy() end) end
    if FreshBypass.mt and FreshBypass.origNamecall then
        pcall(function()
            setreadonly(FreshBypass.mt, false)
            FreshBypass.mt.__namecall = FreshBypass.origNamecall
            setreadonly(FreshBypass.mt, true)
        end)
    end
    FreshBypass.fakeAlert = nil
    return true
end

function FreshBypass.toggle(on)
    if on then FreshBypass.enable() else FreshBypass.unload() end
end

local Sentinel = {
    enabled = true,
    blocked = 0,
    reportRemote = nil,
    origNamecall = nil,
    installed = false,
}

local function resolveReportRemote()
    local rs = game:GetService("ReplicatedStorage")
    if not rs then return nil end
    local remotes = rs:FindFirstChild("Remotes")
    if not remotes then return nil end
    local pipeline = remotes:FindFirstChild("AnalyticsPipeline")
    if not pipeline then return nil end
    return pipeline:FindFirstChild("RemoteEvent")
end

local function isReportPayload(...)
    if select("#", ...) < 2 then return false end
    local status = select(1, ...)
    if type(status) ~= "table" or next(status) == nil then return false end
    local identityArg = select(3, ...)
    if type(identityArg) == "table" and type(identityArg[1]) == "string" and type(identityArg[2]) == "number" then
        if string.find(identityArg[1], ":", 1, true) ~= nil then return true end
    end
    for _, value in pairs(status) do
        if typeof(value) == "string" and string.len(value) == 64 and string.find(value, "^%x+$") ~= nil then
            return true
        end
    end
    return false
end

function Sentinel.install()
    if Sentinel.installed then return false end
    if not getrawmetatable then return false end
    local mt = getrawmetatable(game)
    if not mt then return false end
    local orig = rawget(mt, "__namecall")
    if type(orig) ~= "function" then return false end
    Sentinel.origNamecall = orig
    Sentinel.reportRemote = resolveReportRemote()
    local function hooked(self, ...)
        if getnamecallmethod() == "FireServer" then
            if self == Sentinel.reportRemote and Sentinel.enabled and isReportPayload(...) then
                Sentinel.blocked = Sentinel.blocked + 1
                return
            end
        end
        return orig(self, ...)
    end
    setreadonly(mt, false)
    rawset(mt, "__namecall", hooked)
    setreadonly(mt, true)
    Sentinel.installed = true
    return true
end

function Sentinel.uninstall()
    if not Sentinel.installed then return end
    local mt = getrawmetatable(game)
    setreadonly(mt, false)
    rawset(mt, "__namecall", Sentinel.origNamecall)
    setreadonly(mt, true)
    Sentinel.installed = false
end

local function resolveGuiHost()
    local plr = Players.LocalPlayer
    if not plr then
        local waited = 0
        repeat task.wait(0.1); waited += 0.1 until Players.LocalPlayer or waited >= 5
        plr = Players.LocalPlayer
    end
    if plr then
        local pg = plr:FindFirstChildOfClass("PlayerGui") or plr:WaitForChild("PlayerGui", 5)
        if pg then return pg end
    end
    local ok, cg = pcall(function() return game:GetService("CoreGui") end)
    if ok then return cg end
    return nil
end

getfenv().UE_GUI_HOST = resolveGuiHost

drift.core = drift.core or {}
drift.core.bypass = FreshBypass
drift.core.bypassModule = Bypass
drift.core.sentinel = Sentinel

local BACKGROUND_IMAGE = "https://cdn.discordapp.com/attachments/1583952112109224169/1583952112558149793/make-it-not-have-a-transparent-backround-but-fully.webp?ex=6b28ea9c&is=6b27991c&hm=f48e7b0fa5d71102561f722c89367bfb95958f923b0ad0b66e4896a63623bd83"

local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

local TITLE = "drift.lolsource"
local GUI_NAME = "KiciaUI"
local FONT = Enum.Font.Ubuntu
local TEXT_SIZE = 14

local ROW_TOGGLE = 19
local ROW_SLIDER = 30
local ROW_FIELD = 24
local SECTION_HEADER = 23
local SECTION_GAP = 5
local SWATCH_WIDTH = 40
local SWATCH_PITCH = 43.5
local POPUP_ROW = 18
local POPUP_MAX_ROWS = 8
local LABEL_OFFSET = 18
local WINDOW_WIDTH = 500
local WINDOW_HEIGHT = 350
local FIT_MARGIN = 8
local MIN_FIT_SCALE = 0.25
local REFERENCE_WIDTH = 1172
local REFERENCE_HEIGHT = 764
local MIN_SHRINK = 0.6
local MAX_GROWTH = 1.6
local RESIZE_OUTSIDE = 8
local RESIZE_INSIDE = 6
local RESIZE_TOP_INSIDE = 2
local BIND_MENU_ROW = 14
local BIND_MENU_TEXT = 12
local MOBILE_BOX_WIDTH = 64
local MOBILE_BOX_HEIGHT = 26
local TAP_SLOP = 6

local BLACK = Color3.fromRGB(0, 0, 0)
local WHITE = Color3.fromRGB(255, 255, 255)
local ACCENT = Color3.fromRGB(58, 164, 210)
local ACCENT_DARK = Color3.fromRGB(26, 72, 92)
local MAIN = Color3.fromRGB(31, 31, 31)
local BACKGROUND = Color3.fromRGB(26, 26, 26)
local SECTION = Color3.fromRGB(24, 24, 24)
local OUTLINE = Color3.fromRGB(50, 50, 50)
local CONTROL = Color3.fromRGB(32, 32, 32)
local FIELD = Color3.fromRGB(27, 27, 27)
local SHADE_CONTROL = Color3.fromRGB(196, 196, 196)
local SHADE_ACCENT = Color3.fromRGB(136, 136, 136)

local RED = Color3.fromRGB(255, 0, 0)
local GREEN = Color3.fromRGB(0, 255, 0)
local CYAN = Color3.fromRGB(0, 216, 255)
local GREY = Color3.fromRGB(180, 180, 180)
local PALE_YELLOW = Color3.fromRGB(255, 255, 160)
local GOLD = Color3.fromRGB(220, 200, 10)

local BIND_MODES = { "Hold", "Toggle", "Always" }
local MATERIALS = { "ForceField", "Neon", "Glass", "SmoothPlastic" }

local RAINBOW = ColorSequence.new({
    ColorSequenceKeypoint.new(0, Color3.fromHSV(0, 1, 1)),
    ColorSequenceKeypoint.new(1 / 6, Color3.fromHSV(1 / 6, 1, 1)),
    ColorSequenceKeypoint.new(2 / 6, Color3.fromHSV(2 / 6, 1, 1)),
    ColorSequenceKeypoint.new(3 / 6, Color3.fromHSV(3 / 6, 1, 1)),
    ColorSequenceKeypoint.new(4 / 6, Color3.fromHSV(4 / 6, 1, 1)),
    ColorSequenceKeypoint.new(5 / 6, Color3.fromHSV(5 / 6, 1, 1)),
    ColorSequenceKeypoint.new(1, Color3.fromHSV(1, 1, 1)),
})

local function create(className, properties)
    local instance = Instance.new(className)
    for name, value in pairs(properties) do
        if name ~= "Parent" then
            instance[name] = value
        end
    end
    instance.Parent = properties.Parent
    return instance
end

local function box(parent, position, size, color, borderColor, inset)
    return create("Frame", {
        BackgroundColor3 = color,
        BorderColor3 = borderColor or BLACK,
        BorderMode = inset and Enum.BorderMode.Inset or Enum.BorderMode.Outline,
        BorderSizePixel = borderColor and 1 or 0,
        Position = position,
        Size = size,
        Parent = parent,
    })
end

local function panel(parent, position, size)
    return create("Frame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = position,
        Size = size,
        Parent = parent,
    })
end

local function well(parent, position, size, color)
    local outer = box(parent, position, size, color, BLACK)
    local inner = box(outer, UDim2.new(), UDim2.fromScale(1, 1), color, OUTLINE, true)
    return outer, inner
end

local function shade(frame, bottom)
    return create("UIGradient", {
        Color = ColorSequence.new(WHITE, bottom),
        Rotation = 90,
        Parent = frame,
    })
end

local function textObject(className, parent, text, position, size, alignment)
    return create(className, {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Font = FONT,
        Position = position,
        Size = size,
        Text = text,
        TextColor3 = WHITE,
        TextSize = TEXT_SIZE,
        TextXAlignment = alignment or Enum.TextXAlignment.Left,
        Parent = parent,
    })
end

local function textWidth(text, size)
    return TextService:GetTextSize(text, size, FONT, Vector2.new(1000, 20)).X
end

local function hitbox(parent, position, size)
    return create("TextButton", {
        AutoButtonColor = false,
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        Position = position,
        Size = size,
        Text = "",
        Parent = parent,
    })
end

local function accentFill(parent, size)
    local fill = box(parent, UDim2.new(), size, ACCENT, ACCENT_DARK, true)
    shade(fill, SHADE_ACCENT)
    return fill
end

local function clippedText(parent, text, position, size)
    local clip = panel(parent, position, size)
    clip.ClipsDescendants = true
    textObject("TextLabel", clip, text, UDim2.new(), UDim2.new(0, 400, 1, 0))
    return clip
end

local function roundTo(value, decimals)
    local factor = 10 ^ decimals
    return math.floor(value * factor + 0.5) / factor
end

local function isPress(input)
    return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end

local function isPointerPress(input)
    return isPress(input) or input.UserInputType == Enum.UserInputType.MouseButton2
end

local function isSamePress(input, press)
    if press.UserInputType == Enum.UserInputType.Touch then
        return input == press
    end
    return input.UserInputType == press.UserInputType
end

local function isInside(object, position)
    local origin = object.AbsolutePosition
    local size = object.AbsoluteSize
    return position.X >= origin.X
        and position.X <= origin.X + size.X
        and position.Y >= origin.Y
        and position.Y <= origin.Y + size.Y
end

local function inputName(input)
    local kind = input.UserInputType
    if kind == Enum.UserInputType.Keyboard or string.sub(kind.Name, 1, 7) == "Gamepad" then
        if input.KeyCode ~= Enum.KeyCode.Unknown then
            return input.KeyCode.Name
        end
        return nil
    end
    if
        kind == Enum.UserInputType.MouseButton1
        or kind == Enum.UserInputType.MouseButton2
        or kind == Enum.UserInputType.MouseButton3
    then
        return kind.Name
    end
    return nil
end

local function trackDrag(press, onMove, onRelease)
    local moved
    local released
    moved = UserInputService.InputChanged:Connect(function(input)
        if input == press or input.UserInputType == Enum.UserInputType.MouseMovement then
            onMove(input.Position)
        end
    end)
    released = UserInputService.InputEnded:Connect(function(input)
        if isSamePress(input, press) then
            moved:Disconnect()
            released:Disconnect()
            if onRelease then
                onRelease()
            end
        end
    end)
end

local function bindDrag(handle, onMove, onPress, onRelease)
    handle.InputBegan:Connect(function(input)
        if isPress(input) then
            if onPress then
                onPress(input)
            end
            onMove(input.Position)
            trackDrag(input, onMove, onRelease)
        end
    end)
end

local function bindHover(handle, target)
    handle.MouseEnter:Connect(function()
        target.BorderColor3 = ACCENT
    end)
    handle.MouseLeave:Connect(function()
        target.BorderColor3 = OUTLINE
    end)
end

local previous = playerGui:FindFirstChild(GUI_NAME)
if previous then
    previous:Destroy()
end

local screen = create("ScreenGui", {
    DisplayOrder = 1000,
    Name = GUI_NAME,
    ResetOnSpawn = false,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    Parent = playerGui,
})

local topInset = GuiService:GetGuiInset()
local window = box(
    screen,
    UDim2.new(0.5, 0, 0.5, -topInset.Y / 2),
    UDim2.fromOffset(WINDOW_WIDTH, WINDOW_HEIGHT),
    BLACK
)
window.Active = true
window.AnchorPoint = Vector2.new(0.5, 0.5)
local menuScale = create("UIScale", { Parent = window })
local customScale

local bgImage = create("ImageLabel", {
    BackgroundTransparency = 1,
    BorderSizePixel = 0,
    Image = BACKGROUND_IMAGE,
    ScaleType = Enum.ScaleType.Crop,
    Size = UDim2.fromScale(1, 1),
    ZIndex = 0,
    Parent = window,
})

local function getScaleLimits()
    local available = screen.AbsoluteSize
    local fullHeight = available.Y + topInset.Y
    local fit = math.max(
        MIN_FIT_SCALE,
        math.min((available.X - FIT_MARGIN * 2) / WINDOW_WIDTH, (fullHeight - FIT_MARGIN * 2) / WINDOW_HEIGHT)
    )
    local proportional = math.min(available.X / REFERENCE_WIDTH, fullHeight / REFERENCE_HEIGHT)
    local default = math.min(fit, math.max(1, proportional))
    return default, default * MIN_SHRINK, math.min(fit, default * MAX_GROWTH)
end

local function keepWindowOnScreen()
    local limit = screen.AbsoluteSize
    if limit.X <= 0 or limit.Y <= 0 then
        return
    end
    local halfWidth = WINDOW_WIDTH * menuScale.Scale / 2
    local halfHeight = WINDOW_HEIGHT * menuScale.Scale / 2
    local position = window.Position
    local minimumY = halfHeight - topInset.Y
    local centerX = math.clamp(limit.X / 2 + position.X.Offset, halfWidth, math.max(halfWidth, limit.X - halfWidth))
    local centerY = math.clamp(limit.Y / 2 + position.Y.Offset, minimumY, math.max(minimumY, limit.Y - halfHeight))
    window.Position = UDim2.new(0.5, centerX - limit.X / 2, 0.5, centerY - limit.Y / 2)
end

local function applyScale()
    local default, lower, upper = getScaleLimits()
    menuScale.Scale = customScale and math.clamp(customScale, lower, upper) or default
    keepWindowOnScreen()
end

applyScale()
screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyScale)

local chrome = box(window, UDim2.fromOffset(1, 1), UDim2.new(1, -2, 1, -2), MAIN, ACCENT, true)
chrome.BackgroundTransparency = 0.35
chrome.ZIndex = 1
textObject("TextLabel", chrome, TITLE, UDim2.fromOffset(6, 1), UDim2.new(1, -12, 0, 20)).ZIndex = 2

local bodyOuter = box(chrome, UDim2.fromOffset(5, 19), UDim2.new(1, -10, 1, -24), BACKGROUND, OUTLINE, true)
bodyOuter.BackgroundTransparency = 0.45
bodyOuter.ZIndex = 2
local body = box(bodyOuter, UDim2.fromOffset(1, 1), UDim2.new(1, -2, 1, -2), BACKGROUND, BLACK, true)
body.BackgroundTransparency = 0.55
body.ZIndex = 3

local overlay = panel(screen, UDim2.new(), UDim2.fromScale(1, 1))
overlay.ZIndex = 10

local connections = {}
local activePopup
local activeCapture
local menuKey = "RightShift"

local function closePopup()
    if activePopup then
        local popup = activePopup
        activePopup = nil
        popup.Frame:Destroy()
        if popup.OnClose then
            popup.OnClose()
        end
    end
end

local function isPopupAnchor(object)
    return activePopup ~= nil and activePopup.Anchor == object
end

local function createPopup(width, height, color)
    local frame, inner = well(overlay, UDim2.new(), UDim2.fromOffset(width, height), color)
    create("UIScale", { Scale = menuScale.Scale, Parent = frame })
    return frame, inner
end

local function placePopup(frame, anchor, width, height, alignRight)
    local scale = menuScale.Scale
    local scaledWidth = width * scale
    local scaledHeight = height * scale
    local origin = anchor.AbsolutePosition
    local limit = screen.AbsoluteSize
    local left = alignRight and origin.X + anchor.AbsoluteSize.X - scaledWidth or origin.X
    local x = math.clamp(left, 2, math.max(2, limit.X - scaledWidth - 2))
    local y = origin.Y + anchor.AbsoluteSize.Y + 3
    if y + scaledHeight > limit.Y then
        y = math.max(2, origin.Y - scaledHeight - 3)
    end
    frame.Position = UDim2.fromOffset(x, y)
end

local function openList(anchor, options, isSelected, onPick, layout)
    closePopup()
    local rowHeight = layout.RowHeight or POPUP_ROW
    local width = layout.Width
    local height = math.min(#options, POPUP_MAX_ROWS) * rowHeight + 2
    local frame, inner = createPopup(width, height, FIELD)
    local list = create("ScrollingFrame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        CanvasSize = UDim2.fromOffset(0, #options * rowHeight),
        ElasticBehavior = Enum.ElasticBehavior.Never,
        Position = UDim2.fromOffset(1, 1),
        ScrollBarThickness = 0,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        Size = UDim2.new(1, -2, 1, -2),
        Parent = inner,
    })

    local buttons = {}

    local function refresh()
        for index, button in ipairs(buttons) do
            button.TextColor3 = isSelected(options[index]) and ACCENT or WHITE
        end
    end

    for index, option in ipairs(options) do
        local button = textObject(
            "TextButton",
            list,
            option,
            UDim2.fromOffset(0, (index - 1) * rowHeight),
            UDim2.new(1, 0, 0, rowHeight)
        )
        button.AutoButtonColor = false
        button.BackgroundColor3 = MAIN
        button.TextSize = layout.TextSize or TEXT_SIZE
        create("UIPadding", { PaddingLeft = UDim.new(0, 5), Parent = button })
        button.MouseEnter:Connect(function()
            button.BackgroundTransparency = 0
        end)
        button.MouseLeave:Connect(function()
            button.BackgroundTransparency = 1
        end)
        button.Activated:Connect(function()
            onPick(option)
            refresh()
        end)
        buttons[index] = button
    end

    refresh()
    placePopup(frame, anchor, width, height, layout.AlignRight)
    activePopup = { Frame = frame, Anchor = anchor, OnClose = layout.OnClose }
end

local function openPicker(anchor, initial, onChange)
    closePopup()
    local hue, saturation, brightness = initial:ToHSV()
    local width = 186
    local height = 172
    local frame, inner = createPopup(width, height, SECTION)
    box(inner, UDim2.fromOffset(1, 1), UDim2.new(1, -2, 0, 2), ACCENT)

    local square = box(inner, UDim2.fromOffset(7, 9), UDim2.fromOffset(150, 130), WHITE, BLACK)
    local saturationLayer = box(square, UDim2.new(), UDim2.fromScale(1, 1), WHITE)
    create("UIGradient", { Transparency = NumberSequence.new(0, 1), Parent = saturationLayer })
    local brightnessLayer = box(square, UDim2.new(), UDim2.fromScale(1, 1), BLACK)
    create("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(1, 0), Parent = brightnessLayer })
    local squareCursor = box(square, UDim2.new(), UDim2.fromOffset(4, 4), WHITE, BLACK)
    local squareHit = hitbox(square, UDim2.new(), UDim2.fromScale(1, 1))

    local hueBar = box(inner, UDim2.fromOffset(164, 9), UDim2.fromOffset(14, 130), WHITE, BLACK)
    create("UIGradient", { Color = RAINBOW, Rotation = 90, Parent = hueBar })
    local hueCursor = box(hueBar, UDim2.new(), UDim2.new(1, 2, 0, 2), WHITE, BLACK)
    local hueHit = hitbox(hueBar, UDim2.new(), UDim2.fromScale(1, 1))

    local _, hexInner = well(inner, UDim2.fromOffset(7, 147), UDim2.new(1, -14, 0, 18), FIELD)
    local hexBox = textObject("TextBox", hexInner, "", UDim2.fromOffset(5, 0), UDim2.new(1, -10, 1, 0))
    hexBox.ClearTextOnFocus = false

    local function refresh()
        local color = Color3.fromHSV(hue, saturation, brightness)
        square.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
        squareCursor.Position = UDim2.new(saturation, -2, 1 - brightness, -2)
        hueCursor.Position = UDim2.new(0, -1, hue, -1)
        hexBox.Text = "#" .. string.upper(color:ToHex())
        onChange(color)
    end

    bindDrag(squareHit, function(position)
        saturation = math.clamp((position.X - square.AbsolutePosition.X) / square.AbsoluteSize.X, 0, 1)
        brightness = 1 - math.clamp((position.Y - square.AbsolutePosition.Y) / square.AbsoluteSize.Y, 0, 1)
        refresh()
    end)

    bindDrag(hueHit, function(position)
        hue = math.clamp((position.Y - hueBar.AbsolutePosition.Y) / hueBar.AbsoluteSize.Y, 0, 1)
        refresh()
    end)

    hexBox.FocusLost:Connect(function()
        local valid, color = pcall(Color3.fromHex, hexBox.Text)
        if valid then
            hue, saturation, brightness = color:ToHSV()
        end
        refresh()
    end)

    refresh()
    placePopup(frame, anchor, width, height)
    activePopup = { Frame = frame, Anchor = anchor }
end

local function addRow(section, height)
    local row = panel(section.Frame, UDim2.fromOffset(7, section.Height), UDim2.new(1, -14, 0, height))
    section.Height = section.Height + height
    return row
end

local function buildBind(row, bind, onResize, isMenuKey)
    local mode = bind[1]
    local key = bind[2]
    local capturing = false
    local longPressed = false
    local outer, inner = well(row, UDim2.fromScale(1, 0), UDim2.fromOffset(0, 13), SECTION)
    outer.AnchorPoint = Vector2.new(1, 0)
    local keyLabel = textObject("TextLabel", inner, "", UDim2.new(), UDim2.fromScale(1, 1), Enum.TextXAlignment.Center)
    local hit = hitbox(outer, UDim2.new(), UDim2.fromScale(1, 1))
    bindHover(hit, inner)

    local function refresh()
        local text = mode .. ": " .. (capturing and "..." or key)
        local width = textWidth(text, TEXT_SIZE) + 6
        keyLabel.Text = text
        outer.Size = UDim2.fromOffset(width, 13)
        onResize(width + 1)
    end

    local function finishCapture(name)
        capturing = false
        activeCapture = nil
        if name == "Backspace" then
            if not isMenuKey then
                key = "None"
            end
        elseif name and name ~= "Escape" and not (isMenuKey and string.sub(name, 1, 5) == "Mouse") then
            key = name
            if isMenuKey then
                menuKey = name
            end
        end
        refresh()
    end

    local function startCapture()
        closePopup()
        capturing = true
        activeCapture = { Anchor = outer, Finish = finishCapture }
        refresh()
    end

    local function toggleModes()
        if isPopupAnchor(outer) then
            closePopup()
            return
        end
        local widest = 0
        for _, option in ipairs(BIND_MODES) do
            widest = math.max(widest, textWidth(option, BIND_MENU_TEXT))
        end
        openList(outer, BIND_MODES, function(option)
            return option == mode
        end, function(option)
            mode = option
            refresh()
            closePopup()
        end, {
            Width = widest + 12,
            RowHeight = BIND_MENU_ROW,
            TextSize = BIND_MENU_TEXT,
            AlignRight = true,
        })
    end

    hit.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.Touch then
            longPressed = false
        end
    end)

    hit.Activated:Connect(function(input)
        if longPressed then
            longPressed = false
        elseif capturing then
            finishCapture(input.UserInputType == Enum.UserInputType.MouseButton1 and "MouseButton1" or nil)
        else
            startCapture()
        end
    end)

    hit.MouseButton2Click:Connect(function()
        if capturing then
            finishCapture("MouseButton2")
        elseif not isMenuKey then
            toggleModes()
        end
    end)

    if not isMenuKey then
        hit.TouchLongPress:Connect(function(_, state)
            if state == Enum.UserInputState.Begin and not capturing then
                longPressed = true
                toggleModes()
            end
        end)
    end

    refresh()
end

local function buildSwatches(row, colors)
    local count = #colors
    for index, initial in ipairs(colors) do
        local color = initial
        local offset = (count - index) * SWATCH_PITCH + SWATCH_WIDTH
        local outer, inner = well(row, UDim2.new(1, -offset, 0, 0), UDim2.fromOffset(SWATCH_WIDTH, 13), color)
        local shine = box(inner, UDim2.fromOffset(1, 1), UDim2.new(1, -2, 1, -2), WHITE)
        shine.BackgroundTransparency = 0.92
        create("UIGradient", { Color = ColorSequence.new(WHITE, BLACK), Rotation = 90, Parent = shine })
        local hit = hitbox(row, UDim2.new(1, -offset, 0, 0), UDim2.fromOffset(SWATCH_WIDTH, 13))
        bindHover(hit, inner)
        hit.Activated:Connect(function()
            if isPopupAnchor(outer) then
                closePopup()
                return
            end
            openPicker(outer, color, function(value)
                color = value
                outer.BackgroundColor3 = value
                inner.BackgroundColor3 = value
            end)
        end)
    end
    return (count - 1) * SWATCH_PITCH + SWATCH_WIDTH + 1
end

local Builders = {}

function Builders.Toggle(section, spec)
    local row = addRow(section, ROW_TOGGLE)
    local outer, inner = well(row, UDim2.new(), UDim2.fromOffset(13, 13), CONTROL)
    shade(inner, SHADE_CONTROL)
    local fill = accentFill(outer, UDim2.fromScale(1, 1))
    local enabled = spec.Enabled
    fill.Visible = enabled

    local label = clippedText(row, spec.Text, UDim2.fromOffset(LABEL_OFFSET, 0), UDim2.new(1, -LABEL_OFFSET, 0, 14))
    local hit = hitbox(row, UDim2.new(), UDim2.new(1, 0, 0, 13))
    bindHover(hit, inner)

    local function reserve(width)
        label.Size = UDim2.new(1, -LABEL_OFFSET - width, 0, 14)
        hit.Size = UDim2.new(1, -width, 0, 13)
    end

    if spec.Bind then
        buildBind(row, spec.Bind, reserve, false)
    elseif spec.Colors then
        reserve(buildSwatches(row, spec.Colors))
    end

    hit.Activated:Connect(function()
        enabled = not enabled
        fill.Visible = enabled
    end)
end

function Builders.Slider(section, spec)
    local row = addRow(section, ROW_SLIDER)
    local minimum = spec.Min
    local maximum = spec.Max
    local maximumText = tostring(maximum)
    textObject("TextLabel", row, spec.Text, UDim2.new(), UDim2.new(1, 0, 0, 13))
    local valueLabel = textObject("TextLabel", row, "", UDim2.new(), UDim2.new(1, -2, 0, 13), Enum.TextXAlignment.Right)
    local outer, inner = well(row, UDim2.fromOffset(0, 14), UDim2.new(1, 0, 0, 10), CONTROL)
    shade(inner, SHADE_CONTROL)
    local fill = accentFill(outer, UDim2.fromScale(0, 1))
    local hit = hitbox(row, UDim2.fromOffset(0, 11), UDim2.new(1, 0, 0, 16))

    local function setValue(value)
        local current = math.clamp(roundTo(value, spec.Decimals), minimum, maximum)
        local alpha = (current - minimum) / (maximum - minimum)
        fill.Size = UDim2.new(alpha, 2 - 2 * alpha, 1, 0)
        fill.Visible = alpha > 0
        valueLabel.Text = tostring(current) .. "/" .. maximumText
    end

    bindDrag(hit, function(position)
        local alpha = math.clamp((position.X - outer.AbsolutePosition.X) / outer.AbsoluteSize.X, 0, 1)
        setValue(minimum + (maximum - minimum) * alpha)
    end, function()
        closePopup()
        section.Column.ScrollingEnabled = false
    end, function()
        section.Column.ScrollingEnabled = true
    end)

    bindHover(hit, inner)
    setValue(spec.Value)
end

function Builders.Caption(section, spec)
    local row = addRow(section, ROW_TOGGLE)
    textObject("TextLabel", row, spec.Text, UDim2.new(), UDim2.new(1, 0, 0, 14))
end

function Builders.Dropdown(section, spec)
    local row = addRow(section, ROW_FIELD)
    local outer, inner = well(row, UDim2.fromOffset(0, -1), UDim2.new(1, 0, 0, 18), FIELD)
    local valueLabel = textObject("TextLabel", inner, "", UDim2.fromOffset(5, 0), UDim2.new(1, -22, 1, 1))
    valueLabel.TextTruncate = Enum.TextTruncate.AtEnd
    local icon = textObject("TextLabel", inner, "+", UDim2.fromOffset(0, -1), UDim2.new(1, -4, 1, 0), Enum.TextXAlignment.Right)
    local hit = hitbox(row, UDim2.fromOffset(0, -1), UDim2.new(1, 0, 0, 18))
    bindHover(hit, inner)

    local chosen = {}
    for _, option in ipairs(spec.Default) do
        chosen[option] = true
    end

    local function refresh()
        local names = {}
        for _, option in ipairs(spec.Options) do
            if chosen[option] then
                names[#names + 1] = option
            end
        end
        valueLabel.Text = #names > 0 and table.concat(names, ", ") or "None"
    end

    hit.Activated:Connect(function()
        if isPopupAnchor(outer) then
            closePopup()
            return
        end
        openList(outer, spec.Options, function(option)
            return chosen[option] == true
        end, function(option)
            if spec.Multi then
                chosen[option] = not chosen[option] and true or nil
                refresh()
            else
                chosen = { [option] = true }
                refresh()
                closePopup()
            end
        end, {
            Width = outer.AbsoluteSize.X / menuScale.Scale,
            OnClose = function()
                icon.Text = "+"
            end,
        })
        icon.Text = "-"
    end)

    refresh()
end

function Builders.Button(section, spec)
    local row = addRow(section, ROW_FIELD)
    local _, inner = well(row, UDim2.fromOffset(0, -1), UDim2.new(1, 0, 0, 18), FIELD)
    local hit = textObject(
        "TextButton",
        inner,
        spec.Text,
        UDim2.new(),
        UDim2.fromScale(1, 1),
        Enum.TextXAlignment.Center
    )
    hit.AutoButtonColor = false
    bindHover(hit, inner)
    hit.MouseButton1Down:Connect(function()
        inner.BackgroundColor3 = MAIN
    end)
    hit.MouseButton1Up:Connect(function()
        inner.BackgroundColor3 = FIELD
    end)
    hit.MouseLeave:Connect(function()
        inner.BackgroundColor3 = FIELD
    end)
    if spec.Action then
        hit.Activated:Connect(spec.Action)
    end
end

function Builders.Field(section, spec)
    local row = addRow(section, ROW_FIELD)
    local _, inner = well(row, UDim2.fromOffset(0, -1), UDim2.new(1, 0, 0, 18), FIELD)
    local input = textObject("TextBox", inner, "", UDim2.fromOffset(5, 0), UDim2.new(1, -10, 1, 0))
    input.ClearTextOnFocus = false
    input.ClipsDescendants = true
    input.PlaceholderText = spec.Placeholder
    input.PlaceholderColor3 = GREY
end

function Builders.MenuKey(section, spec)
    local row = addRow(section, ROW_TOGGLE)
    local label = clippedText(row, spec.Text, UDim2.new(), UDim2.new(1, 0, 0, 13))
    buildBind(row, { "Toggle", spec.Key }, function(width)
        label.Size = UDim2.new(1, -width, 0, 13)
    end, true)
end

local function buildSection(column, spec)
    local frame = box(column, UDim2.new(), UDim2.new(1, 1, 0, 0), SECTION, OUTLINE, true)
    box(frame, UDim2.fromOffset(1, 1), UDim2.new(1, -2, 1, -2), SECTION, BLACK, true)
    box(frame, UDim2.fromOffset(2, 2), UDim2.new(1, -4, 0, 2), ACCENT)
    textObject("TextLabel", frame, spec.Title, UDim2.fromOffset(5, 4), UDim2.new(1, -10, 0, 18))

    local section = { Column = column, Frame = frame, Height = SECTION_HEADER }
    for _, row in ipairs(spec.Rows) do
        Builders[row.Kind](section, row)
    end
    frame.Size = UDim2.new(1, 1, 0, section.Height + 1)
    return section
end

local function buildColumn(host, position, sections)
    local column = create("ScrollingFrame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ElasticBehavior = Enum.ElasticBehavior.Never,
        Position = position,
        ScrollBarThickness = 0,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        Size = UDim2.new(0.5, -10, 1, -11),
        Parent = host,
    })

    local offset = 0
    for _, spec in ipairs(sections) do
        local section = buildSection(column, spec)
        section.Frame.Position = UDim2.fromOffset(0, offset)
        offset = offset + section.Height + 1 + SECTION_GAP
    end

    column.CanvasSize = UDim2.fromOffset(0, math.max(offset - SECTION_GAP, 0))
    column:GetPropertyChangedSignal("CanvasPosition"):Connect(closePopup)
end

local function buildTabs(host, pages, renderPage)
    local count = #pages
    local strip = panel(host, UDim2.fromOffset(6, 7), UDim2.new(1, -12, 0, 21))
    strip.ZIndex = 2
    local _, container = well(host, UDim2.fromOffset(6, 27), UDim2.new(1, -12, 1, -33), MAIN)
    local tabs = {}

    local function select(selected)
        closePopup()
        for index, tab in ipairs(tabs) do
            local active = index == selected
            tab.Face.BackgroundColor3 = active and MAIN or BACKGROUND
            tab.Blocker.Visible = active
            tab.Content.Visible = active
        end
    end

    for index, page in ipairs(pages) do
        local slot = panel(
            strip,
            UDim2.new((index - 1) / count, index - 1, 0, 0),
            UDim2.new(1 / count, index == count and -3 or -5, 1, 0)
        )
        box(slot, UDim2.fromOffset(-1, -1), UDim2.new(1, 2, 1, 0), BLACK)
        local face = box(slot, UDim2.new(), UDim2.fromScale(1, 1), BACKGROUND, OUTLINE, true)
        local blocker = box(slot, UDim2.new(0, 1, 1, -1), UDim2.new(1, -2, 0, 1), MAIN)
        local button = textObject(
            "TextButton",
            slot,
            page.Name,
            UDim2.fromOffset(0, -1),
            UDim2.new(1, 0, 1, 1),
            Enum.TextXAlignment.Center
        )
        button.AutoButtonColor = false
        button.Activated:Connect(function()
            select(index)
        end)

        local content = panel(container, UDim2.new(), UDim2.fromScale(1, 1))
        tabs[index] = { Face = face, Blocker = blocker, Content = content }
        renderPage(content, page)
    end

    select(1)
end

local function renderPage(host, page)
    if page.Pages then
        buildTabs(host, page.Pages, renderPage)
    else
        buildColumn(host, UDim2.fromOffset(6, 5), page.Left)
        buildColumn(host, UDim2.new(0.5, 3, 0, 5), page.Right)
    end
end

local mobileBox, mobileBoxInner = well(
    screen,
    UDim2.fromOffset(FIT_MARGIN, FIT_MARGIN),
    UDim2.fromOffset(MOBILE_BOX_WIDTH, MOBILE_BOX_HEIGHT),
    MAIN
)
mobileBox.Visible = UserInputService.TouchEnabled
mobileBox.ZIndex = 5
box(mobileBoxInner, UDim2.fromOffset(1, 1), UDim2.new(1, -2, 0, 2), ACCENT)
local mobileButton = textObject(
    "TextButton",
    mobileBoxInner,
    "Close",
    UDim2.new(),
    UDim2.fromScale(1, 1),
    Enum.TextXAlignment.Center
)
mobileButton.AutoButtonColor = false

local function setMenuVisible(visible)
    closePopup()
    window.Visible = visible
    mobileButton.Text = visible and "Close" or "Open"
end

local mobileBoxStart
local mobileBoxOrigin
local mobileBoxDragged = false

bindDrag(mobileButton, function(position)
    local delta = position - mobileBoxOrigin
    if delta.Magnitude > TAP_SLOP then
        mobileBoxDragged = true
    end
    if mobileBoxDragged then
        local limit = screen.AbsoluteSize
        mobileBox.Position = UDim2.fromOffset(
            math.clamp(mobileBoxStart.X.Offset + delta.X, 0, math.max(0, limit.X - MOBILE_BOX_WIDTH)),
            math.clamp(mobileBoxStart.Y.Offset + delta.Y, 0, math.max(0, limit.Y - MOBILE_BOX_HEIGHT))
        )
    end
end, function(input)
    mobileBoxDragged = false
    mobileBoxStart = mobileBox.Position
    mobileBoxOrigin = input.Position
end)

mobileButton.Activated:Connect(function()
    if not mobileBoxDragged then
        setMenuVisible(not window.Visible)
    end
end)

local dragHandle = hitbox(chrome, UDim2.new(), UDim2.new(1, 0, 0, 19))
dragHandle.Modal = true
local dragStart
local dragOrigin
bindDrag(dragHandle, function(position)
    local delta = position - dragOrigin
    window.Position = UDim2.new(
        dragStart.X.Scale,
        dragStart.X.Offset + delta.X,
        dragStart.Y.Scale,
        dragStart.Y.Offset + delta.Y
    )
    keepWindowOnScreen()
end, function(input)
    closePopup()
    dragStart = window.Position
    dragOrigin = input.Position
end)

local resizeStart
local resizeOrigin

local function addResizeHandle(position, size, horizontal, vertical)
    local handle = hitbox(window, position, size)
    handle.ZIndex = 3
    bindDrag(handle, function(pointer)
        local growthX = (pointer.X - resizeOrigin.X) * horizontal * 2 / WINDOW_WIDTH
        local growthY = (pointer.Y - resizeOrigin.Y) * vertical * 2 / WINDOW_HEIGHT
        local growth = growthX
        if horizontal == 0 then
            growth = growthY
        elseif vertical ~= 0 then
            growth = math.max(growthX, growthY)
        end
        customScale = resizeStart + growth
        applyScale()
    end, function(input)
        closePopup()
        resizeStart = menuScale.Scale
        resizeOrigin = input.Position
    end)
end

local edgeThickness = RESIZE_OUTSIDE + RESIZE_INSIDE
local cornerSize = UDim2.fromOffset(edgeThickness, edgeThickness)
local sideLength = -2 * RESIZE_INSIDE

addResizeHandle(
    UDim2.fromOffset(-RESIZE_OUTSIDE, RESIZE_INSIDE),
    UDim2.new(0, edgeThickness, 1, sideLength),
    -1,
    0
)
addResizeHandle(
    UDim2.new(1, -RESIZE_INSIDE, 0, RESIZE_INSIDE),
    UDim2.new(0, edgeThickness, 1, sideLength),
    1,
    0
)
addResizeHandle(
    UDim2.fromOffset(RESIZE_INSIDE, -RESIZE_OUTSIDE),
    UDim2.new(1, sideLength, 0, RESIZE_OUTSIDE + RESIZE_TOP_INSIDE),
    0,
    -1
)
addResizeHandle(
    UDim2.new(0, RESIZE_INSIDE, 1, -RESIZE_INSIDE),
    UDim2.new(1, sideLength, 0, edgeThickness),
    0,
    1
)
addResizeHandle(UDim2.fromOffset(-RESIZE_OUTSIDE, -RESIZE_OUTSIDE), cornerSize, -1, -1)
addResizeHandle(UDim2.new(1, -RESIZE_INSIDE, 0, -RESIZE_OUTSIDE), cornerSize, 1, -1)
addResizeHandle(UDim2.new(0, -RESIZE_OUTSIDE, 1, -RESIZE_INSIDE), cornerSize, -1, 1)
addResizeHandle(UDim2.new(1, -RESIZE_INSIDE, 1, -RESIZE_INSIDE), cornerSize, 1, 1)

local function toggle(text, enabled, options)
    local row = options or {}
    row.Kind = "Toggle"
    row.Text = text
    row.Enabled = enabled
    return row
end

local function slider(text, value, minimum, maximum, decimals)
    return { Kind = "Slider", Text = text, Value = value, Min = minimum, Max = maximum, Decimals = decimals }
end

local function caption(text)
    return { Kind = "Caption", Text = text }
end

local function dropdown(options, default, multi)
    return { Kind = "Dropdown", Options = options, Default = default, Multi = multi }
end

local function button(text, action)
    return { Kind = "Button", Text = text, Action = action }
end

local function field(placeholder)
    return { Kind = "Field", Placeholder = placeholder }
end

local function menuKeyRow(text, key)
    return { Kind = "MenuKey", Text = text, Key = key }
end

local function bindable(mode, key)
    return { Bind = { mode, key } }
end

local function tinted(...)
    return { Colors = { ... } }
end

local function espRows(states)
    return {
        toggle("Enabled", states[1]),
        toggle("Bounding Box", states[2], tinted(WHITE, BLACK)),
        dropdown({ "Full", "Corners", "3D" }, { "Full" }),
        toggle("Name", states[3], tinted(WHITE, BLACK)),
        toggle("Health Bar", states[4], tinted(GREEN, RED, BLACK)),
        toggle("Weapon Text", states[5], tinted(WHITE, BLACK)),
        toggle("Ammo", states[6], tinted(WHITE, BLACK)),
        toggle("Distance", states[7], tinted(WHITE, BLACK)),
        toggle("Katana Status", states[8], tinted(RED, BLACK)),
        toggle("Chams", states[9], tinted(WHITE, GREY)),
        toggle("Chams Behind Walls", states[10], tinted(PALE_YELLOW, GOLD)),
    }
end

local ALL_OFF = { false, false, false, false, false, false, false, false, false, false }
local ENEMY_DEFAULTS = { true, true, true, true, true, false, true, true, false, false }
local HITPARTS = { "Head", "Torso", "Arms", "Legs" }

local Menu = {
    {
        Name = "Combat",
        Pages = {
            {
                Name = "Legitbot",
                Left = {
                    {
                        Title = "Main Settings",
                        Rows = {
                            toggle("Enabled", true, bindable("Toggle", "ButtonL3")),
                            slider("Speed", 0.84, 0.1, 5, 2),
                            slider("Speed (in attack)", 2, 0.1, 5, 2),
                            slider("Speed scale - FOV", 100, 0, 100, 0),
                            slider("Maximum lock-on time", 3, 0.5, 10, 1),
                            slider("Reaction time (ms)", 100, 0, 500, 0),
                            toggle("Team Check", true),
                            toggle("Visible Check", false),
                            caption("Targeting Hitparts"),
                            dropdown(HITPARTS, { "Head" }, true),
                        },
                    },
                },
                Right = {
                    {
                        Title = "FOV Settings",
                        Rows = {
                            slider("Maximum FOV", 120, 0, 600, 0),
                            toggle("Draw FOV", false, tinted(CYAN)),
                            toggle("Dynamic FOV", false),
                        },
                    },
                },
            },
            {
                Name = "Silent Aim",
                Left = {
                    {
                        Title = "Main Settings",
                        Rows = {
                            toggle("Enabled", false, bindable("Always", "None")),
                            slider("Hit Chance", 100, 0, 100, 0),
                            toggle("Team Check", true),
                            toggle("Visible Check", false),
                            caption("Targeting Hitparts"),
                            dropdown(HITPARTS, { "Head" }, true),
                        },
                    },
                },
                Right = {
                    {
                        Title = "FOV Settings",
                        Rows = {
                            slider("Maximum FOV", 120, 0, 600, 0),
                            toggle("Draw FOV", false, tinted(CYAN)),
                            toggle("Dynamic FOV", false),
                        },
                    },
                },
            },
            {
                Name = "Triggerbot",
                Left = {
                    {
                        Title = "Main",
                        Rows = {
                            toggle("Enabled", true, bindable("Always", "None")),
                            slider("Delay (ms)", 0, 0, 500, 0),
                            slider("Grace (ms)", 0, 0, 500, 0),
                        },
                    },
                    {
                        Title = "Targeting",
                        Rows = {
                            toggle("Visible Check", true),
                            dropdown({ "Head", "Torso", "Random" }, { "Head" }),
                        },
                    },
                },
                Right = {
                    {
                        Title = "Advanced",
                        Rows = {
                            toggle("Random Delay", false),
                            slider("Min Delay", 40, 0, 300, 0),
                            slider("Max Delay", 120, 50, 500, 0),
                        },
                    },
                },
            },
            {
                Name = "Rage",
                Left = {
                    {
                        Title = "Main",
                        Rows = {
                            toggle("Enabled", false),
                            slider("Field Of View (°)", 181, 0, 360, 0),
                            toggle("Orbit Aura", false),
                            toggle("Orbit Resolver", true),
                            toggle("Orbit Anti Riot", false),
                            toggle("Orbit Strike On Melee", false),
                            slider("Orbit TP Delay", 1.3, 1, 5, 1),
                            slider("Orbit Shot Interval", 0.4, 0, 2, 1),
                        },
                    },
                },
                Right = {
                    {
                        Title = "Anti Aim",
                        Rows = {
                            toggle("Enabled", false),
                            caption("Pitch"),
                            dropdown({ "Down", "Up", "Zero", "Random" }, { "Down" }),
                            caption("Yaw Base"),
                            dropdown({ "At Targets", "Camera", "Static" }, { "At Targets" }),
                            caption("Yaw"),
                            dropdown({ "Stutter Spin", "Spin", "Jitter", "Static" }, { "Stutter Spin" }),
                            slider("Yaw Angle (°)", 0, -180, 180, 0),
                            caption("Roll"),
                            dropdown({ "Random", "None", "Left", "Right" }, { "Random" }),
                            toggle("Jitter", false),
                        },
                    },
                },
            },
        },
    },
    {
        Name = "Visuals",
        Pages = {
            {
                Name = "ESP",
                Left = {
                    {
                        Title = "Main",
                        Rows = {
                            toggle("Enabled", true),
                            caption("Bounding Box Size"),
                            dropdown({ "Static", "Dynamic" }, { "Static" }),
                        },
                    },
                    { Title = "Team ESP", Rows = espRows(ALL_OFF) },
                },
                Right = {
                    { Title = "Enemy ESP", Rows = espRows(ENEMY_DEFAULTS) },
                    { Title = "Friend ESP", Rows = espRows(ALL_OFF) },
                },
            },
            {
                Name = "Overrides",
                Left = {
                    {
                        Title = "Viewmodel",
                        Rows = {
                            toggle("Enabled", false),
                            slider("Offset X", 0, -10, 10, 1),
                            slider("Offset Y", 0, -10, 10, 1),
                            slider("Offset Z", 0, -10, 10, 1),
                            slider("Field Of View", 70, 30, 120, 0),
                        },
                    },
                },
                Right = {
                    {
                        Title = "Weapon",
                        Rows = {
                            toggle("Weapon Chams", false, tinted(WHITE, GREY)),
                            caption("Weapon Material"),
                            dropdown(MATERIALS, { "ForceField" }),
                            slider("Transparency", 0, 0, 100, 0),
                        },
                    },
                    {
                        Title = "Arms",
                        Rows = {
                            toggle("Arm Chams", false, tinted(WHITE, GREY)),
                            caption("Arm Material"),
                            dropdown(MATERIALS, { "ForceField" }),
                        },
                    },
                },
            },
            {
                Name = "World",
                Left = {
                    {
                        Title = "Lighting",
                        Rows = {
                            toggle("Ambient", false, tinted(WHITE)),
                            toggle("Color Shift", false, tinted(WHITE, BLACK)),
                            slider("Brightness", 2, 0, 10, 1),
                            slider("Clock Time", 14, 0, 24, 1),
                            toggle("No Shadows", false),
                        },
                    },
                },
                Right = {
                    {
                        Title = "Atmosphere",
                        Rows = {
                            toggle("Fog", false, tinted(GREY)),
                            slider("Fog Start", 0, 0, 1000, 0),
                            slider("Fog End", 1000, 0, 5000, 0),
                            caption("Skybox"),
                            dropdown({ "Default", "Night", "Sunset", "Space" }, { "Default" }),
                        },
                    },
                },
            },
            {
                Name = "Player",
                Left = {
                    {
                        Title = "Local Player",
                        Rows = {
                            toggle("Self Chams", false, tinted(CYAN, GREY)),
                            caption("Material"),
                            dropdown(MATERIALS, { "ForceField" }),
                            toggle("Hide Accessories", false),
                            toggle("Trail", false, tinted(CYAN)),
                        },
                    },
                },
                Right = {
                    {
                        Title = "Camera",
                        Rows = {
                            slider("Field Of View", 70, 30, 120, 0),
                            toggle("Third Person", false, bindable("Toggle", "None")),
                            slider("", 12, 2, 40, 0),
                            toggle("No Camera Shake", false),
                        },
                    },
                },
            },
        },
    },
    {
        Name = "Misc",
        Left = {
            {
                Title = "Movement",
                Rows = {
                    toggle("Bunny Hop", false, bindable("Always", "None")),
                    toggle("Auto Slide Jump", false),
                    toggle("Jump Bug", false, bindable("Hold", "X")),
                    toggle("Edge Jump", false, bindable("Always", "V")),
                    toggle("Auto Strafe", false),
                    caption("Auto Strafe Pattern"),
                    dropdown({ "Adaptive", "Forward", "Sideways" }, { "Adaptive" }),
                    slider("Auto Strafe Intensity", 80, 0, 100, 0),
                    toggle("Auto View Angle", false),
                },
            },
            {
                Title = "Character",
                Rows = {
                    toggle("Enable Walk Speed", false, bindable("Always", "None")),
                    slider("", 45, 0, 150, 0),
                    toggle("Enable Slide Boost", false, bindable("Always", "None")),
                    slider("", 5, 1, 10, 0),
                    toggle("Enable Jump Power", false, bindable("Always", "None")),
                    slider("", 100, 0, 150, 0),
                    toggle("Enable Fly", false, bindable("Always", "None")),
                    slider("", 50, 0, 10000, 0),
                },
            },
        },
        Right = {
            {
                Title = "Weapons",
                Rows = {
                    toggle("Unlock All", true),
                    toggle("Recoil Modifier (%)", false),
                    slider("", 100, 0, 100, 0),
                    toggle("No Spread", true),
                    toggle("Rapid Fire", false),
                    toggle("Automatic Weapon", false),
                    toggle("Instant Scope", false),
                    toggle("Always Backstab", true),
                    toggle("Anti Katana", true),
                },
            },
            {
                Title = "World",
                Rows = {
                    toggle("Prevent Out Of Bounds", false),
                    toggle("Remove Killers", false),
                    toggle("No Fire Damage", false),
                },
            },
        },
    },
    {
        Name = "Settings",
        Left = {
            {
                Title = "Menu",
                Rows = {
                    menuKeyRow("Menu Key", "RightShift"),
                    button("Hide Menu", function()
                        setMenuVisible(false)
                    end),
                    button("Unload", function()
                        FreshBypass.unload()
                        Sentinel.uninstall()
                        stopVoidspam()
                        screen:Destroy()
                    end),
                },
            },
        },
        Right = {
            {
                Title = "Configuration",
                Rows = {
                    field("Config name"),
                    caption("Config List"),
                    dropdown({ "Default" }, { "Default" }),
                    button("Create"),
                    button("Save"),
                    button("Load"),
                    button("Delete"),
                },
            },
        },
    },
}

buildTabs(body, Menu, renderPage)

table.insert(
    connections,
    UserInputService.InputBegan:Connect(function(input, processed)
        if activeCapture then
            local capture = activeCapture
            if not (isPointerPress(input) and isInside(capture.Anchor, input.Position)) then
                if isPress(input) then
                    capture.Finish(nil)
                else
                    local name = inputName(input)
                    if name then
                        capture.Finish(name)
                    end
                end
            end
            return
        end

        if
            activePopup
            and isPointerPress(input)
            and not isInside(activePopup.Frame, input.Position)
            and not isInside(activePopup.Anchor, input.Position)
        then
            closePopup()
        end

        if not processed and inputName(input) == menuKey then
            setMenuVisible(not window.Visible)
        end
    end)
)

screen.Destroying:Connect(function()
    for _, connection in ipairs(connections) do
        connection:Disconnect()
    end
end)

installEarlyInjection()
installKickHook()
installMetatableHook()
installTelemetryHook()

print("[drift.lolsource] loaded")