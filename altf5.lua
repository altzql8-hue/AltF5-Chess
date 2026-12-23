-- AltF5 — Play Chess! Stockfish suite (Rayfield Gen2)
-- Target: Play Chess! (placeId 93365009198479, universeId 10773837893)
-- Executor: Real (task.spawn + game:HttpGet + filesystem config; game's built-in arrow for hints)
-- Branding: AltF5. Config: AltF5/settings.json. Teleport snapshot: AltF5/main.luau.
-- Engine: Stockfish over HTTPS (stockfish.online, with Lichess cloud eval / ChessDB as fast
-- fallbacks and a local tactical chooser as the last resort). The game's own
-- Shared.Modules.Chess.Stockfish module is a client-side honeypot that calls Tempo.flag(3);
-- this script never requires it. Only read-only board state (BoardController / Engine), the
-- game's own move-submission path (BoardController.play + its onLocalMove callback) and its
-- own matchmaking / arrow APIs are used.

local RL_STATE = STATE
if not RL_STATE then
    RL_STATE = {
        onCleanup = function() end,
        connect = function(signal, fn) return signal:Connect(fn) end,
        alive = function() return true end,
    }
end

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer

local okLoad, Rayfield = pcall(function()
    return loadstring(game:HttpGet("https://sirius.menu/gen2"))()
end)
if not okLoad or not Rayfield then
    error("Rayfield Gen2 failed to load: " .. tostring(Rayfield))
end

local WINDOW_NAME = "AltF5"
local window = Rayfield:CreateWindow({
    name = WINDOW_NAME,
    subtitle = "Play Chess! · Stockfish suite · by AltF5",
    sidebarLayout = true,
})

-- Unload any window left behind by an earlier run (Gen2 windows are torn down with :Unload).
pcall(function()
    local filter = getgenv().filtergc or filtergc
    if type(filter) ~= "function" then return end
    for _, staleName in ipairs({ WINDOW_NAME, "Play Chess — Stockfish" }) do
        local found = filter("table", { Values = { name = staleName } }, false)
        if type(found) == "table" then
            for _, w in ipairs(found) do
                if w ~= window and typeof(rawget(w, "screenGui")) == "Instance" and rawget(w, "name") == staleName then
                    local mt = getmetatable(w)
                    if type(mt) == "table" and type(rawget(mt, "Unload")) == "function" then
                        pcall(function() w:Unload() end)
                    end
                end
            end
        end
    end
end)

-- AltF5 branding + configuration -------------------------------------------------
local BRAND = "AltF5"
local CONFIG_DIR = "AltF5"
local CONFIG_FILE = "AltF5/settings.json"
local SCRIPT_FILE = "AltF5/main.luau"
local GITHUB_RAW = "https://raw.githubusercontent.com/altzql8-hue/AltF5-Chess/main/altf5.lua"
local MATCH_TCS = { "10+0", "3+2", "1+2" }
local ARROW_MODES = { "Auto (eval)", "Green", "Gold", "Teal", "Coral", "Blue", "Violet" }

local DEFAULTS = {
    -- Automation
    autoPlay = true,
    autoHint = true,
    showArrow = true,
    arrowColorMode = "Auto (eval)",
    arrowOpacity = 1.0,

    -- Real-time evaluation bar (independent Stockfish feed, white POV)
    evalBar = true,
    evalBarUnrestricted = true,
    evalBarDepth = 15,
    evalBarWidth = 18,
    evalBarNumber = true,

    -- Engine
    strength = 16,
    maxDepth = 15,
    blunderChance = 0,
    cloudBoost = true,

    -- Time-aware pacing
    timeAware = true,
    minThink = 0.8,
    maxThink = 4.0,
    lowTime = 20,
    fallbackAfter = 2.5,
    primaryTimeout = 8.0,
    localFallbackAfter = 8.0,

    -- Fast mode (auto-detected Bullet / Blitz profile)
    fastMode = true,
    fastCloudFirst = true,
    fastBulletThink = 0.20,
    fastBlitzThink = 0.40,
    fastBulletDepth = 10,
    fastBlitzDepth = 12,

    -- Auto match
    autoMatch = true,
    matchTC = "10+0",
    matchDelay = 1.5,
    matchMaxGames = 0,
    matchGamesPlayed = 0,
    autoReload = true,

    -- Notifications + config
    notifyMoves = false,
    notifyMatch = true,
    autoSave = true,
}

local state = {}
for k, v in pairs(DEFAULTS) do state[k] = v end

local function sanitizeState()
    for k, def in pairs(DEFAULTS) do
        local v = state[k]
        if type(v) ~= type(def) or (type(v) == "number" and (v ~= v or v == math.huge or v == -math.huge)) then
            state[k] = def
        end
    end
    if not table.find(MATCH_TCS, state.matchTC) then state.matchTC = DEFAULTS.matchTC end
    if not table.find(ARROW_MODES, state.arrowColorMode) then state.arrowColorMode = DEFAULTS.arrowColorMode end
    state.strength = math.clamp(math.floor(state.strength + 0.5), 1, 20)
    state.maxDepth = math.clamp(math.floor(state.maxDepth + 0.5), 1, 15)
    state.blunderChance = math.clamp(state.blunderChance, 0, 60)
    state.lowTime = math.clamp(state.lowTime, 5, 120)
    state.matchGamesPlayed = math.max(0, math.floor(state.matchGamesPlayed))
    state.matchMaxGames = math.clamp(math.floor(state.matchMaxGames), 0, 100)
    state.arrowOpacity = math.clamp(state.arrowOpacity, 0.2, 1.0)
    state.evalBarDepth = math.clamp(math.floor(state.evalBarDepth + 0.5), 6, 15)
    state.evalBarWidth = math.clamp(math.floor(state.evalBarWidth + 0.5), 12, 40)
    state.fastBulletThink = math.clamp(tonumber(state.fastBulletThink) or 0.20, 0.05, 0.8)
    state.fastBlitzThink = math.clamp(tonumber(state.fastBlitzThink) or 0.40, 0.05, 1.2)
    state.fastBulletDepth = math.clamp(math.floor((tonumber(state.fastBulletDepth) or 10) + 0.5), 3, 14)
    state.fastBlitzDepth = math.clamp(math.floor((tonumber(state.fastBlitzDepth) or 12) + 0.5), 4, 15)
    state.primaryTimeout = math.clamp(tonumber(state.primaryTimeout) or 8, 0.5, 20)
    state.fallbackAfter = math.clamp(tonumber(state.fallbackAfter) or 2.5, 0.2, 10)
    state.localFallbackAfter = math.clamp(tonumber(state.localFallbackAfter) or 8, 0.5, 20)
    state.minThink = math.clamp(state.minThink, 0.1, 10)
    state.maxThink = math.clamp(state.maxThink, 0.5, 30)
    if state.minThink > state.maxThink then state.minThink = state.maxThink end
end

local CONFIG_VERSION = 5

local function loadConfigFromDisk()
    local loaded = false
    local version = 2
    pcall(function()
        if type(isfile) == "function" and type(readfile) == "function" and isfile(CONFIG_FILE) then
            local raw = readfile(CONFIG_FILE)
            if type(raw) == "string" and #raw > 0 then
                local data = HttpService:JSONDecode(raw)
                if type(data) == "table" then
                    version = tonumber(data._version) or 2
                    for k, def in pairs(DEFAULTS) do
                        local v = data[k]
                        if v ~= nil and type(v) == type(def) then
                            state[k] = v
                        end
                    end
                    loaded = true
                end
            end
        end
    end)
    -- v3: Fast Mode got smarter defaults. Older configs that still carry the weak shallow caps
    -- are lifted to the new floors once; anything the user raises above them is kept.
    if loaded and version < 3 then
        state.fastBulletDepth = math.max(tonumber(state.fastBulletDepth) or 0, DEFAULTS.fastBulletDepth)
        state.fastBlitzDepth = math.max(tonumber(state.fastBlitzDepth) or 0, DEFAULTS.fastBlitzDepth)
    end
    -- v4: the eval bar was redesigned wider; lift old skinny saved widths once.
    if loaded and version < 4 and (tonumber(state.evalBarWidth) or 0) < 34 then
        state.evalBarWidth = 38
    end
    -- v5: eval bar restyled after chess.com (18px slim bar + floating score chip).
    if loaded and version < 5 then
        state.evalBarWidth = DEFAULTS.evalBarWidth
    end
    sanitizeState()
    return loaded
end

local function saveConfig(force)
    if not state.autoSave and not force then return false end
    local data = { _brand = BRAND, _version = CONFIG_VERSION, _savedAt = os.time() }
    for k in pairs(DEFAULTS) do data[k] = state[k] end
    local ok = pcall(function()
        local json = HttpService:JSONEncode(data)
        if type(writefile) ~= "function" then error("writefile unavailable") end
        writefile(CONFIG_FILE, json)
    end)
    return ok
end

local configLoaded = loadConfigFromDisk()

-- Forward declarations used by UI callbacks ---------------------------------
local resetEngine = function() end
local clearHint = function() end
local requestHintNow = function() end
local playMove = function() return false, "not ready" end
local queueNow = function() return false, "not ready" end
local leaveQueue = function() end
local panicStop = function() end
local applyStateToUI = function() end
local disarmTeleportReload = function() end
local hideEvalBar = function() end
local resetEvalBar = function() end

local autoMatch = {
    searching = false,
    queuedAt = nil,
    lastEvent = "idle",
    lastEventAt = nil,
    foundAt = nil,
    lastLiveId = nil,
    idleSince = nil,
    retryAt = nil,
    cancelCooldownUntil = nil,
    manualHoldUntil = nil,
    lastError = nil,
    lastCancelReason = nil,
    teleportArmed = false,
    loadedAt = os.clock(),
}

local stats = { moves = 0, hints = 0, games = 0, totalResponse = 0, lastMove = nil, lastSource = nil, lastResponse = 0 }
local currentGame = nil

local function notify(title, content, duration)
    pcall(function()
        window:Notify({ title = title, content = content, duration = duration or 4 })
    end)
end

local function change() saveConfig() end

-- UI --------------------------------------------------------------------------
local ui = {}
local mainTab = window:CreateTab({ name = "Auto Play" })
local timingTab = window:CreateTab({ name = "Timing & Fast Mode" })
local matchTab = window:CreateTab({ name = "Auto Match" })
local evalTab = window:CreateTab({ name = "Eval Bar" })
local lookTab = window:CreateTab({ name = "Customize" })
local settingsTab = window:CreateTab({ name = "Settings" })
local infoTab = window:CreateTab({ name = "Info" })

-- Auto Play -------------------------------------------------------------------
local statusText = mainTab:CreateText({
    name = "AltF5 Status",
    text = "AltF5 booting Stockfish link…",
})
mainTab:CreateSection({ name = "Automation" })

ui.autoPlay = mainTab:CreateToggle({
    name = "Auto Play",
    description = "When it is your turn, Stockfish picks the move and AltF5 plays it through the game's own move path. No clicks needed.",
    value = state.autoPlay,
    forgetState = true,
    callback = function(enabled)
        state.autoPlay = enabled
        if enabled then resetEngine() else clearHint() end
        change()
    end,
})

ui.autoHint = mainTab:CreateToggle({
    name = "Auto Hint",
    description = "On every one of your turns, compute the best move and show it with the game's built-in arrow plus the status panel.",
    value = state.autoHint,
    forgetState = true,
    callback = function(enabled)
        state.autoHint = enabled
        if not enabled then clearHint() end
        change()
    end,
})

ui.showArrow = mainTab:CreateToggle({
    name = "Hint Arrow",
    description = "Shows the best move using the game's own built-in arrow, drawn on the board exactly like the game's hints.",
    value = state.showArrow,
    forgetState = true,
    callback = function(enabled)
        state.showArrow = enabled
        if not enabled then clearHint() end
        if ui.showArrowLook then pcall(function() ui.showArrowLook:Set(enabled, true) end) end
        change()
    end,
})

mainTab:CreateButton({
    name = "Hint Now",
    description = "Force a fresh Stockfish lookup for the current position.",
    callback = function() requestHintNow() end,
})

mainTab:CreateButton({
    name = "Stop Auto Play",
    description = "Disables move automation and hides the hint arrow. Auto Match and hints keep their own settings.",
    callback = function()
        state.autoPlay = false
        if ui.autoPlay then pcall(function() ui.autoPlay:Set(false, true) end) end
        clearHint()
        change()
        notify(BRAND, "Auto Play stopped. Hint Now still works; re-enable the Auto Play toggle to resume.", 3)
    end,
})

mainTab:CreateSection({ name = "Engine Strength" })

ui.strength = mainTab:CreateSlider({
    name = "Engine Strength",
    description = "1–20. Low values search shallow and play like a beginner; 17+ runs full-strength Stockfish with Cloud Boost.",
    range = { 1, 20 },
    increment = 1,
    value = state.strength,
    suffix = " / 20",
    forgetState = true,
    callback = function(value)
        state.strength = math.floor(value + 0.5)
        change()
    end,
})

ui.maxDepth = mainTab:CreateSlider({
    name = "Max Depth Cap",
    description = "Upper bound on Stockfish search depth, regardless of strength. Deeper is stronger but slower.",
    range = { 1, 15 },
    increment = 1,
    value = state.maxDepth,
    suffix = " ply",
    forgetState = true,
    callback = function(value)
        state.maxDepth = math.floor(value + 0.5)
        change()
    end,
})

ui.blunderChance = mainTab:CreateSlider({
    name = "Blunder Chance",
    description = "Percent chance per move to deliberately pick a random legal move. 0 plays every move at the chosen strength.",
    range = { 0, 60 },
    increment = 1,
    value = state.blunderChance,
    suffix = "%",
    forgetState = true,
    callback = function(value)
        state.blunderChance = value
        change()
    end,
})

ui.cloudBoost = mainTab:CreateToggle({
    name = "Cloud Boost",
    description = "Use Lichess's Stockfish cloud evaluation when the position is known: instant full-strength moves at strength 17+ and in Fast Mode at 13+.",
    value = state.cloudBoost,
    forgetState = true,
    callback = function(enabled)
        state.cloudBoost = enabled
        change()
    end,
})

-- Timing & Fast Mode ----------------------------------------------------------
timingTab:CreateSection({ name = "Time-Aware Pacing" })

ui.timeAware = timingTab:CreateToggle({
    name = "Time-Aware Response",
    description = "Scales think time and search depth against your remaining clock. In time trouble it answers almost instantly and caps depth so the engine never flags you.",
    value = state.timeAware,
    forgetState = true,
    callback = function(enabled)
        state.timeAware = enabled
        change()
    end,
})

ui.minThink = timingTab:CreateSlider({
    name = "Min Think Time",
    description = "Shortest pause before a move is played on a healthy clock.",
    range = { 0.1, 10 },
    increment = 0.1,
    value = state.minThink,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.minThink = value
        if state.minThink > state.maxThink then state.maxThink = state.minThink end
        if ui.maxThink then pcall(function() ui.maxThink:Set(state.maxThink, true) end) end
        change()
    end,
})

ui.maxThink = timingTab:CreateSlider({
    name = "Max Think Time",
    description = "Longest planned pause before a move is played on a healthy clock. The actual pause is randomised between Min and Max.",
    range = { 0.5, 30 },
    increment = 0.5,
    value = state.maxThink,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.maxThink = value
        if state.minThink > state.maxThink then state.minThink = state.maxThink end
        if ui.minThink then pcall(function() ui.minThink:Set(state.minThink, true) end) end
        change()
    end,
})

ui.lowTime = timingTab:CreateSlider({
    name = "Low-Time Threshold",
    description = "When your clock drops to this many seconds, pacing switches to emergency mode and searches go shallow.",
    range = { 5, 120 },
    increment = 5,
    value = state.lowTime,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.lowTime = value
        change()
    end,
})

ui.fallbackAfter = timingTab:CreateSlider({
    name = "Fallback After",
    description = "How long to wait for Stockfish before consulting the fast fallback engines (strong settings only).",
    range = { 0.5, 10 },
    increment = 0.5,
    value = state.fallbackAfter,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.fallbackAfter = value
        change()
    end,
})

ui.primaryTimeout = timingTab:CreateSlider({
    name = "Primary Timeout",
    description = "If the main Stockfish request has not answered by this many seconds, accept a fallback engine's move instead.",
    range = { 1, 20 },
    increment = 0.5,
    value = state.primaryTimeout,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.primaryTimeout = value
        change()
    end,
})

ui.localFallbackAfter = timingTab:CreateSlider({
    name = "Local Rescue After",
    description = "Worst-case wait: if every online engine is silent this long, play the best local tactical move instead of losing time.",
    range = { 1, 20 },
    increment = 0.5,
    value = state.localFallbackAfter,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.localFallbackAfter = value
        change()
    end,
})

timingTab:CreateSection({ name = "Fast Mode — Bullet & Blitz" })

ui.fastMode = timingTab:CreateToggle({
    name = "Fast Mode (Bullet & Blitz)",
    description = "Auto-detects the time-control category. Bullet and Blitz get near-instant replies, shallow depth caps, cloud-first lookups and short timeouts. Rapid and Classical keep standard pacing.",
    value = state.fastMode,
    forgetState = true,
    callback = function(enabled)
        state.fastMode = enabled
        change()
    end,
})

ui.fastCloudFirst = timingTab:CreateToggle({
    name = "Fast Mode Cloud-First",
    description = "At strength 13+ in Fast Mode, prefer Lichess cloud / ChessDB instant moves over waiting for the primary search.",
    value = state.fastCloudFirst,
    forgetState = true,
    callback = function(enabled)
        state.fastCloudFirst = enabled
        change()
    end,
})

ui.fastBulletThink = timingTab:CreateSlider({
    name = "Bullet Max Think Time",
    description = "Upper bound on the random pre-move pause in Bullet (Fast Mode). Lower = faster flagging-safe replies.",
    range = { 0.05, 0.8 },
    increment = 0.05,
    value = state.fastBulletThink,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.fastBulletThink = value
        change()
    end,
})

ui.fastBlitzThink = timingTab:CreateSlider({
    name = "Blitz Max Think Time",
    description = "Upper bound on the random pre-move pause in Blitz (Fast Mode).",
    range = { 0.05, 1.2 },
    increment = 0.05,
    value = state.fastBlitzThink,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.fastBlitzThink = value
        change()
    end,
})

ui.fastBulletDepth = timingTab:CreateSlider({
    name = "Bullet Depth Cap",
    description = "Maximum Stockfish depth requested in Bullet (Fast Mode). Cloud-first moves ignore this cap.",
    range = { 3, 14 },
    increment = 1,
    value = state.fastBulletDepth,
    suffix = " ply",
    forgetState = true,
    callback = function(value)
        state.fastBulletDepth = math.floor(value + 0.5)
        change()
    end,
})

ui.fastBlitzDepth = timingTab:CreateSlider({
    name = "Blitz Depth Cap",
    description = "Maximum Stockfish depth requested in Blitz (Fast Mode). Cloud-first moves ignore this cap.",
    range = { 4, 15 },
    increment = 1,
    value = state.fastBlitzDepth,
    suffix = " ply",
    forgetState = true,
    callback = function(value)
        state.fastBlitzDepth = math.floor(value + 0.5)
        change()
    end,
})

-- Auto Match ------------------------------------------------------------------
matchTab:CreateSection({ name = "Matchmaking" })

ui.autoMatch = matchTab:CreateToggle({
    name = "Auto Match",
    description = "When no live game is running, AltF5 queues the selected time control, lets the game's own matchmaker find an opponent, and resumes automation after the teleport.",
    value = state.autoMatch,
    forgetState = true,
    callback = function(enabled)
        state.autoMatch = enabled
        if enabled then
            autoMatch.idleSince = nil
            autoMatch.retryAt = nil
            autoMatch.foundAt = nil
            autoMatch.cancelCooldownUntil = nil
            autoMatch.manualHoldUntil = nil
        else
            leaveQueue()
        end
        change()
    end,
})

ui.matchTC = matchTab:CreateDropdown({
    name = "Match Time Control",
    description = "Quick-match pool supported by the game: 10+0 Rapid, 3+2 Blitz, 1+2 Bullet.",
    options = MATCH_TCS,
    value = state.matchTC,
    forgetState = true,
    callback = function(value)
        if type(value) == "table" then value = value[1] end
        if type(value) == "string" and table.find(MATCH_TCS, value) then
            state.matchTC = value
            change()
        end
    end,
})

ui.matchDelay = matchTab:CreateSlider({
    name = "Auto Match Delay",
    description = "Seconds to wait after a game ends (or after load with no game) before joining the queue.",
    range = { 0, 15 },
    increment = 0.5,
    value = state.matchDelay,
    suffix = " s",
    forgetState = true,
    callback = function(value)
        state.matchDelay = value
        change()
    end,
})

ui.matchMaxGames = matchTab:CreateSlider({
    name = "Max Games",
    description = "Stop Auto Match after this many games. 0 means unlimited. The counter persists across teleports.",
    range = { 0, 50 },
    increment = 1,
    value = state.matchMaxGames,
    suffix = " games",
    forgetState = true,
    callback = function(value)
        state.matchMaxGames = math.floor(value + 0.5)
        change()
    end,
})

ui.autoReload = matchTab:CreateToggle({
    name = "Requeue On Teleport",
    description = "Queues a loader with the executor so AltF5 reopens and keeps playing after the matchmaker teleports you. Uses the snapshot AltF5/main.luau and your saved settings.",
    value = state.autoReload,
    forgetState = true,
    callback = function(enabled)
        state.autoReload = enabled
        if not enabled then disarmTeleportReload() end
        change()
    end,
})

matchTab:CreateSection({ name = "Controls" })

matchTab:CreateButton({
    name = "Queue Now",
    description = "Join the matchmaking queue immediately with the selected time control.",
    callback = function()
        local ok, err = queueNow(true)
        if ok then
            notify(BRAND, "Queued for " .. tostring(state.matchTC) .. ". Waiting for an opponent…", 3)
        else
            notify(BRAND, "Queue not sent: " .. tostring(err), 3)
        end
    end,
})

matchTab:CreateButton({
    name = "Leave Queue",
    description = "Leave the matchmaking queue and pause automatic queueing for 15 seconds.",
    callback = function()
        leaveQueue()
        autoMatch.manualHoldUntil = os.clock() + 15
        notify(BRAND, "Left the queue. Auto Match is paused for 15 seconds.", 3)
    end,
})

matchTab:CreateButton({
    name = "Reset Games Counter",
    description = "Set the Auto Match games-played counter back to 0.",
    callback = function()
        state.matchGamesPlayed = 0
        change()
        notify(BRAND, "Auto Match games counter reset.", 2)
    end,
})

matchTab:CreateButton({
    name = "Stop Auto Match",
    description = "Turns Auto Match off, leaves the queue and clears the teleport reload queue.",
    callback = function()
        state.autoMatch = false
        if ui.autoMatch then pcall(function() ui.autoMatch:Set(false, true) end) end
        leaveQueue()
        change()
        notify(BRAND, "Auto Match stopped.", 3)
    end,
})

matchTab:CreateText({
    name = "Auto Match Notes",
    text = "The game's quick-match pool is 10+0 Rapid, 3+2 Blitz and 1+2 Bullet. When a match is found the game teleports to the match server, so Requeue On Teleport arms a loader that runs AltF5/main.luau from the executor workspace after the teleport. Your settings (AltF5/settings.json) restore Auto Play, Fast Mode, strength and Auto Match automatically.",
})

-- Eval Bar -------------------------------------------------------------------
evalTab:CreateText({
    name = "About Eval Bar",
    text = "A live evaluation bar styled after chess.com, drawn snug against the left edge of the board from an independent Stockfish feed. Warm charcoal fills from the top for Black's share, white fills from the bottom for White's share, and a faint green zero tick marks dead even at halfway. The floating score chip sits at the bottom (white chip, dark text) when White is ahead and at the top (charcoal chip, white text) when Black is ahead. Evaluation is always shown from White's point of view.",
})
evalTab:CreateSection({ name = "Live Evaluation" })

ui.evalBar = evalTab:CreateToggle({
    name = "Show Eval Bar",
    description = "Continuously evaluate every new position and draw the real-time evaluation bar next to the board.",
    value = state.evalBar,
    forgetState = true,
    callback = function(enabled)
        state.evalBar = enabled
        if enabled then
            resetEvalBar()
        else
            hideEvalBar()
        end
        change()
    end,
})

ui.evalBarUnrestricted = evalTab:CreateToggle({
    name = "Unrestricted Evaluation",
    description = "Ignore Engine Strength, Max Depth Cap, Fast Mode and your clock for the eval bar. It always asks Stockfish for its own maximum depth (and prefers full-strength cloud evaluation when available).",
    value = state.evalBarUnrestricted,
    forgetState = true,
    callback = function(enabled)
        state.evalBarUnrestricted = enabled
        resetEvalBar()
        change()
    end,
})

ui.evalBarDepth = evalTab:CreateSlider({
    name = "Eval Search Depth",
    description = "Stockfish depth requested for the eval bar when Unrestricted is on. Deeper = more accurate and slower; the bar updates as soon as each result arrives.",
    range = { 6, 15 },
    increment = 1,
    value = state.evalBarDepth,
    suffix = " ply",
    forgetState = true,
    callback = function(value)
        state.evalBarDepth = math.floor(value + 0.5)
        resetEvalBar()
        change()
    end,
})

ui.evalBarNumber = evalTab:CreateToggle({
    name = "Show Eval Number",
    description = "Print the numeric evaluation (pawns, or M# for mate) on the bar.",
    value = state.evalBarNumber,
    forgetState = true,
    callback = function(enabled)
        state.evalBarNumber = enabled
        change()
    end,
})

ui.evalBarWidth = evalTab:CreateSlider({
    name = "Eval Bar Width",
    description = "Width of the evaluation bar in pixels. 18 px matches chess.com's slim bar.",
    range = { 12, 40 },
    increment = 1,
    value = state.evalBarWidth,
    suffix = " px",
    forgetState = true,
    callback = function(value)
        state.evalBarWidth = math.floor(value + 0.5)
        change()
    end,
})

evalTab:CreateSection({ name = "Sources" })

evalTab:CreateText({
    name = "How the bar is scored",
    text = "Known positions use Lichess's full-strength Stockfish NNUE cloud evaluation (often depth 70+). Unknown positions run stockfish.online Stockfish at the Eval Search Depth, with an automatic retry if the service throttles. Requests are throttled and shared so the eval feed never starves your engine moves. The bar uses the chess.com / Lichess win-expectancy curve, forced mate fills the whole bar with an M# chip, and while a new position is being evaluated the chip shows ….",
})

-- Customize -------------------------------------------------------------------
lookTab:CreateSection({ name = "Hint Arrow" })

ui.showArrowLook = lookTab:CreateToggle({
    name = "Show Hint Arrow",
    description = "Draw the suggested move with the game's own arrow. Mirrors the toggle on the Auto Play tab.",
    value = state.showArrow,
    forgetState = true,
    callback = function(enabled)
        state.showArrow = enabled
        if not enabled then clearHint() end
        if ui.showArrow then pcall(function() ui.showArrow:Set(enabled, true) end) end
        change()
    end,
})

ui.arrowColorMode = lookTab:CreateDropdown({
    name = "Arrow Color",
    description = "Auto (eval) tints the game's arrow with the game's own palette: green winning, teal better, gold equal, coral worse. Or force a palette color.",
    options = ARROW_MODES,
    value = state.arrowColorMode,
    forgetState = true,
    callback = function(value)
        if type(value) == "table" then value = value[1] end
        if type(value) == "string" and table.find(ARROW_MODES, value) then
            state.arrowColorMode = value
            change()
        end
    end,
})

ui.arrowOpacity = lookTab:CreateSlider({
    name = "Arrow Opacity",
    description = "Opacity of the game's built-in hint arrow.",
    range = { 0.2, 1.0 },
    increment = 0.05,
    value = state.arrowOpacity,
    forgetState = true,
    callback = function(value)
        state.arrowOpacity = value
        change()
    end,
})

lookTab:CreateSection({ name = "Notifications" })

ui.notifyMoves = lookTab:CreateToggle({
    name = "Notify Move Played",
    description = "Show an AltF5 toast each time Auto Play submits a move, with SAN, source and response time.",
    value = state.notifyMoves,
    forgetState = true,
    callback = function(enabled)
        state.notifyMoves = enabled
        change()
    end,
})

ui.notifyMatch = lookTab:CreateToggle({
    name = "Notify Match Events",
    description = "Show AltF5 toasts for queue status, match found, cancellations and game transitions.",
    value = state.notifyMatch,
    forgetState = true,
    callback = function(enabled)
        state.notifyMatch = enabled
        change()
    end,
})

lookTab:CreateSection({ name = "Hotkeys" })

lookTab:CreateKeybind({
    name = "Panic Stop Key",
    description = "Stops Auto Play, turns Auto Match off, leaves the queue and clears the hint arrow.",
    value = Enum.KeyCode.F8,
    forgetState = true,
    callback = function()
        panicStop()
    end,
})

lookTab:CreateKeybind({
    name = "Toggle Auto Play Key",
    description = "Flip Auto Play on or off from anywhere.",
    value = Enum.KeyCode.F7,
    forgetState = true,
    callback = function()
        state.autoPlay = not state.autoPlay
        if ui.autoPlay then pcall(function() ui.autoPlay:Set(state.autoPlay, true) end) end
        if state.autoPlay then resetEngine() else clearHint() end
        change()
        notify(BRAND, "Auto Play " .. (state.autoPlay and "ON" or "OFF"), 2)
    end,
})

lookTab:CreateSection({ name = "Dashboard Tools" })

lookTab:CreateButton({
    name = "Copy Current FEN",
    description = "Copy the live board FEN to the clipboard.",
    callback = function()
        local g = currentGame
        if g and g.fen then
            local ok = pcall(function()
                if type(setclipboard) == "function" then setclipboard(g.fen) end
            end)
            notify(BRAND, ok and ("FEN copied: " .. g.fen) or "Clipboard unavailable in this executor.", 4)
        else
            notify(BRAND, "No live board to read yet.", 3)
        end
    end,
})

lookTab:CreateButton({
    name = "Reset Session Stats",
    description = "Clear moves, hints and average response time counters for this session.",
    callback = function()
        stats.moves = 0
        stats.hints = 0
        stats.totalResponse = 0
        stats.lastMove = nil
        stats.lastSource = nil
        stats.lastResponse = 0
        notify(BRAND, "Session stats cleared.", 2)
    end,
})

-- Settings --------------------------------------------------------------------
settingsTab:CreateText({
    name = "Config Info",
    text = "AltF5 keeps its settings in AltF5/settings.json in the executor workspace and restores them on every launch, including automatic reloads after an Auto Match teleport.",
})

settingsTab:CreateSection({ name = "Configuration" })

ui.autoSave = settingsTab:CreateToggle({
    name = "Auto-Save Settings",
    description = "Write every change to AltF5/settings.json immediately.",
    value = state.autoSave,
    forgetState = true,
    callback = function(enabled)
        state.autoSave = enabled
        if enabled then saveConfig(true) end
    end,
})

settingsTab:CreateButton({
    name = "Save Settings Now",
    description = "Force-write the current settings to AltF5/settings.json even if Auto-Save is off.",
    callback = function()
        local ok = saveConfig(true)
        notify(BRAND, ok and ("Settings saved to " .. CONFIG_FILE) or "Save failed: check executor filesystem access.", 3)
    end,
})

settingsTab:CreateButton({
    name = "Reload Saved Settings",
    description = "Re-read AltF5/settings.json and apply it to the UI and runtime immediately.",
    callback = function()
        local ok = loadConfigFromDisk()
        applyStateToUI()
        notify(BRAND, ok and "Settings reloaded from disk." or "No saved settings found; defaults kept.", 3)
    end,
})

settingsTab:CreateButton({
    name = "Reset To Defaults",
    description = "Restore every AltF5 setting to its factory default and save.",
    callback = function()
        for k, v in pairs(DEFAULTS) do state[k] = v end
        sanitizeState()
        applyStateToUI()
        saveConfig(true)
        clearHint()
        notify(BRAND, "All settings reset to AltF5 defaults.", 3)
    end,
})

settingsTab:CreateButton({
    name = "Panic Stop Everything",
    description = "Immediately stops Auto Play, Auto Match, leaves the queue, disarms teleport reload and hides the hint arrow.",
    callback = function()
        panicStop()
    end,
})

-- Info ------------------------------------------------------------------------
infoTab:CreateText({
    name = "About AltF5",
    text = "AltF5 is a Stockfish automation suite for Play Chess!: live hints drawn with the game's own arrow, auto play through the game's own move path, adjustable engine strength, time-aware pacing, a Bullet/Blitz Fast Mode, Auto Match with teleport reload, and a persistent settings profile.",
})
infoTab:CreateText({
    name = "How it works",
    text = "Stockfish is queried over HTTPS with the live FEN read from the game's own board controller. The returned UCI move is checked against the game's legal move generator, then submitted through BoardController.play and the same local-move callback a real click uses, so the board, move list, clocks and Match.Move remote all stay in sync.",
})
infoTab:CreateText({
    name = "Engine sources",
    text = "Primary: stockfish.online (Stockfish, depth chosen by Engine Strength and your clock). Cloud Boost: lichess.org cloud eval (Stockfish NNUE, full-strength cached positions). Quick fallback: chessdb.cn cloud engine. Last resort: a local one-ply tactical chooser inside AltF5.",
})
infoTab:CreateText({
    name = "Fast Mode",
    text = "When the time control is Bullet or Blitz, Fast Mode swaps the standard think window for a short random pause (Bullet Max Think / Blitz Max Think), caps depth (Bullet Depth Cap / Blitz Depth Cap), shortens the primary timeout, and at strength 13+ prefers instant cloud moves. In low time the pause collapses further so you never flag.",
})
infoTab:CreateText({
    name = "Auto Match",
    text = "When no game is live, AltF5 fires the game's own JoinQueue remote for the chosen quick-match time control. Queue events drive the status line. If Requeue On Teleport is on, a loader is queued so AltF5 reloads from AltF5/main.luau after the matchmaker teleports you. Panic Stop or Stop Auto Match clears the queue and disarms the loader.",
})
infoTab:CreateText({
    name = "Notes",
    text = "Hints never use the blunder roll; only Auto Play does. The game's Shared.Modules.Chess.Stockfish module is a honeypot that reports clients which require it, so AltF5 never touches it. The hint arrow uses the game's own drawArrow function directly, so it renders identically to the built-in arrow.",
})

-- Game module access ---------------------------------------------------------
local Engine = nil
local BoardController = nil
local GameController = nil
local Tempo = nil
local Net = nil
local GameConfig = nil
local onLocalMove = nil

local function tryRequire(inst)
    if not inst then return nil end
    local ok, mod = pcall(require, inst)
    if ok then return mod end
    return nil
end

local function refreshModules()
    -- After a teleport the loader can fire before LocalPlayer has re-attached to the new DataModel.
    if not LocalPlayer then LocalPlayer = Players.LocalPlayer end
    if not LocalPlayer then return end
    if not Engine then
        local shared = ReplicatedStorage:FindFirstChild("Shared")
        local modules = shared and shared:FindFirstChild("Modules")
        local chess = modules and modules:FindFirstChild("Chess")
        Engine = tryRequire(chess and chess:FindFirstChild("Engine"))
    end
    local scripts = LocalPlayer:FindFirstChild("PlayerScripts")
    local controllers = scripts and scripts:FindFirstChild("Controllers")
    if not BoardController then
        BoardController = tryRequire(controllers and controllers:FindFirstChild("BoardController"))
    end
    if not GameController then
        GameController = tryRequire(controllers and controllers:FindFirstChild("GameController"))
    end
    local modules = scripts and scripts:FindFirstChild("Modules")
    if not Tempo then
        Tempo = tryRequire(modules and modules:FindFirstChild("Tempo"))
    end
    if not Net then
        Net = tryRequire(modules and modules:FindFirstChild("Net"))
    end
    if not GameConfig then
        local shared = ReplicatedStorage:FindFirstChild("Shared")
        local config = shared and shared:FindFirstChild("Config")
        GameConfig = tryRequire(config and config:FindFirstChild("GameConfig"))
    end
    -- onLocalMove lives in the third upvalue slot of BoardController.setInput. Identify it by
    -- shape: a function with many upvalues that closes over the Net table ({fire, invoke, on}).
    if not onLocalMove and BoardController and type(BoardController.setInput) == "function" then
        for i = 1, 12 do
            local ok, v = pcall(debug.getupvalue, BoardController.setInput, i)
            if not ok then break end
            if type(v) == "function" then
                local okInfo, info = pcall(debug.getinfo, v, "u")
                if okInfo and type(info) == "table" and (info.nups or 0) >= 12 then
                    local hasNet, hasBoard = false, false
                    for j = 1, info.nups do
                        local okU, uv = pcall(debug.getupvalue, v, j)
                        if okU and type(uv) == "table" then
                            if type(uv.fire) == "function" and type(uv.invoke) == "function" and type(uv.on) == "function" then
                                hasNet = true
                            end
                            if type(uv.play) == "function" and type(uv.setInput) == "function" and type(uv.position) == "function" then
                                hasBoard = true
                            end
                        end
                    end
                    if hasNet and hasBoard then
                        onLocalMove = v
                        break
                    end
                end
            end
        end
    end
end

-- Clock helpers --------------------------------------------------------------
local function parseClock(text)
    if type(text) ~= "string" then return nil end
    local m, s = text:match("^(%d+):(%d%d)$")
    if m then return tonumber(m) * 60 + tonumber(s) end
    local sec = text:match("^(%d+%.%d+)$")
    if sec then return tonumber(sec) end
    local m2, s2 = text:match("^(%d+):(%d%d):(%d%d)$")
    if m2 then return tonumber(m2) * 3600 + tonumber(s2) * 60 + tonumber(sec or 0) end
    return nil
end

local function readClocks()
    local pg = LocalPlayer:FindFirstChild("PlayerGui")
    local gui = pg and pg:FindFirstChild("GameUI")
    local root = gui and gui:FindFirstChild("Root")
    local body = root and root:FindFirstChild("Body")
    local left = body and body:FindFirstChild("Left")
    local face = left and left:FindFirstChild("Face")
    local card = face and face:FindFirstChild("MatchCard")
    if not card then return nil, nil end
    local function clockOf(sideName)
        local holder = card:FindFirstChild(sideName)
        local clock = holder and holder:FindFirstChild("Clock")
        local label = clock and clock:FindFirstChild("Time")
        if label and label:IsA("TextLabel") then return parseClock(label.Text) end
        return nil
    end
    return clockOf("Me"), clockOf("Opp")
end

local function formatClock(sec)
    if type(sec) ~= "number" then return "—" end
    sec = math.max(0, sec)
    if sec < 20 then return string.format("%.1f", sec) end
    local whole = math.floor(sec)
    return string.format("%d:%02d", math.floor(whole / 60), whole % 60)
end

-- Board snapshot -------------------------------------------------------------
local function readGame()
    refreshModules()
    if not (Engine and BoardController and GameController) then return nil end
    local okPos, pos = pcall(BoardController.position)
    if not okPos or type(pos) ~= "table" then return nil end
    local okFen, fen = pcall(Engine.toFen, pos)
    if not okFen or type(fen) ~= "string" then return nil end
    local okCur, cur = pcall(GameController.current)
    if not okCur or type(cur) ~= "table" then cur = nil end
    local okLive, live = pcall(GameController.isLive)
    live = okLive and live == true
    local okPly, ply = pcall(BoardController.livePly)
    if not okPly or type(ply) ~= "number" then ply = tonumber(pos.ply) or 0 end
    local side = tonumber(pos.side) or Engine.WHITE
    local you = cur and tonumber(cur.you) or nil
    local ended = (not live) or (cur ~= nil and cur.state == "Ended")
    local ourTurn = live and (not ended) and you ~= nil and side == you
    local meClock, oppClock = readClocks()
    local inc, category, base = 0, nil, nil
    local tcName = cur and cur.tc
    if GameConfig and type(GameConfig) == "table" and GameConfig.TimeControls then
        local list = GameConfig.TimeControls.List
        local tc = type(list) == "table" and list[tcName]
        if type(tc) == "table" then
            inc = tonumber(tc.Inc) or 0
            category = tc.Category
            base = tonumber(tc.Base)
        end
    end
    local gid = tostring(cur and cur.id or "0")
    return {
        pos = pos,
        fen = fen,
        ply = ply,
        side = side,
        you = you,
        cur = cur,
        live = live,
        ended = ended,
        ourTurn = ourTurn,
        meClock = meClock,
        oppClock = oppClock,
        inc = inc,
        tc = tcName,
        category = category,
        base = base,
        gameId = gid,
        key = fen .. "|" .. gid .. "|" .. tostring(ply),
    }
end

-- Engine calls ---------------------------------------------------------------
local URL_STOCKFISH = "https://stockfish.online/api/s/v2.php"
local URL_CLOUD = "https://lichess.org/api/cloud-eval"
local URL_CHESSDB = "https://www.chessdb.cn/cdb.php"

-- Executor HTTP (`request`) with a browser UA gets clean JSON from stockfish.online; Roblox's
-- built-in game:HttpGet is answered with a Cloudflare challenge. Fall back to game:HttpGet when
-- the executor has no request function.
local BROWSER_UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
local execRequest = nil
do
    local okG, gv = pcall(getgenv)
    if okG and type(gv) == "table" then
        if type(gv.request) == "function" then execRequest = gv.request end
        if not execRequest and type(gv.http_request) == "function" then execRequest = gv.http_request end
    end
    if not execRequest then
        local okE, ev = pcall(getfenv)
        if okE and type(ev) == "table" then
            if type(ev.request) == "function" then execRequest = ev.request end
            if not execRequest and type(ev.http_request) == "function" then execRequest = ev.http_request end
        end
    end
end

local function httpGet(url)
    if type(execRequest) == "function" then
        local ok, res = pcall(execRequest, {
            Url = url,
            Method = "GET",
            Headers = {
                ["User-Agent"] = BROWSER_UA,
                ["Accept"] = "application/json,text/plain,*/*",
                ["Accept-Language"] = "en-US,en;q=0.9",
            },
        })
        if ok and type(res) == "table" then
            local body = res.Body or res.body
            local status = tonumber(res.StatusCode or res.Status or res.status or 0) or 0
            if type(body) == "string" and #body > 0 then return body, nil, status, res.Headers end
            return nil, "empty body", status, res.Headers
        end
    end
    local ok, res = pcall(function() return game:HttpGet(url) end)
    if ok and type(res) == "string" and #res > 0 then return res, nil, 200 end
    return nil, tostring(res)
end

-- stockfish.online rate-limits with HTTP 429 + Retry-After (~10s). Every request goes through
-- this gate, which spaces calls and parks all callers until the cooldown expires.
local sfGateNextAt = 0
local sfCooldownUntil = 0
local SF_GATE_GAP = 0.55
local function sfAcquire()
    local now = os.clock()
    local waitFor = math.max(sfGateNextAt, sfCooldownUntil) - now
    if waitFor > 0 then task.wait(waitFor) end
    sfGateNextAt = os.clock() + SF_GATE_GAP
end

local function headerValue(headers, name)
    if type(headers) ~= "table" then return nil end
    local want = tostring(name):lower()
    for k, v in pairs(headers) do
        if tostring(k):lower() == want then return tostring(v) end
    end
    return nil
end

local function queryStockfishRaw(fen, depth)
    local t0 = os.clock()
    local url = URL_STOCKFISH .. "?fen=" .. HttpService:UrlEncode(fen) .. "&depth=" .. tostring(depth)
    local lastErr = "http failed"
    for attempt = 1, 2 do
        sfAcquire()
        local body, err, status, headers = httpGet(url)
        if body then
            status = tonumber(status) or 0
            if status == 429 then
                local retry = tonumber(headerValue(headers, "retry-after")) or 10
                retry = math.clamp(retry, 1, 60)
                sfCooldownUntil = math.max(sfCooldownUntil, os.clock() + retry)
                lastErr = "rate limited"
                break
            end
            local ok, data = pcall(HttpService.JSONDecode, HttpService, body)
            if ok and type(data) == "table" then
                if data.success == true then
                    local bm = data.bestmove
                    local uci = type(bm) == "string" and bm:match("bestmove%s+(%S+)") or nil
                    if uci and uci ~= "(none)" then
                        return {
                            uci = uci:lower(),
                            depth = tonumber(data.depth) or depth,
                            eval = tonumber(data.evaluation),
                            mate = tonumber(data.mate),
                            line = type(data.continuation) == "string" and data.continuation or nil,
                            source = "Stockfish",
                            latency = os.clock() - t0,
                        }
                    end
                    lastErr = "no move"
                else
                    lastErr = tostring(data.err or "stockfish error")
                end
            elseif status == 429 or body:find("error code: 1015", 1, true) or body:find("Access denied", 1, true) then
                -- Cloudflare rate-limit page returned with a non-JSON body.
                local retry = tonumber(headerValue(headers, "retry-after")) or 10
                sfCooldownUntil = math.max(sfCooldownUntil, os.clock() + math.clamp(retry, 1, 60))
                lastErr = "rate limited"
                break
            else
                lastErr = "bad json"
            end
        else
            lastErr = err or "http failed"
        end
    end
    return nil, lastErr
end

-- In-flight coalescing: when the eval bar and the move engine ask the same question at the same
-- time, one HTTP request is made and every caller receives its answer.
local sfInflight = {}
local function queryStockfish(fen, depth)
    local k = tostring(fen) .. "#" .. tostring(depth)
    local pending = sfInflight[k]
    if pending then
        while not pending.done do task.wait(0.03) end
        return pending.res, pending.err
    end
    local entry = { done = false }
    sfInflight[k] = entry
    local ok, res, err = pcall(queryStockfishRaw, fen, depth)
    if not ok then res, err = nil, tostring(res) end
    entry.res, entry.err, entry.done = res, err, true
    task.delay(3, function()
        if sfInflight[k] == entry then sfInflight[k] = nil end
    end)
    return res, err
end

local function queryCloudRaw(fen)
    local t0 = os.clock()
    local url = URL_CLOUD .. "?fen=" .. HttpService:UrlEncode(fen) .. "&multiPv=1"
    local body, err = httpGet(url)
    if not body then return nil, err or "http failed" end
    local ok, data = pcall(HttpService.JSONDecode, HttpService, body)
    if not ok or type(data) ~= "table" or type(data.pvs) ~= "table" or type(data.pvs[1]) ~= "table" then
        return nil, "not in cloud"
    end
    local pv = data.pvs[1]
    local moves = type(pv.moves) == "string" and pv.moves or nil
    local uci = moves and moves:match("^(%S+)") or nil
    if not uci then return nil, "no move" end
    local eval = tonumber(pv.cp)
    if eval then eval = eval / 100 end
    return {
        uci = uci:lower(),
        depth = tonumber(data.depth),
        eval = eval,
        mate = tonumber(pv.mate),
        line = moves,
        source = "Lichess cloud",
        latency = os.clock() - t0,
    }
end

local cloudInflight = {}
local function queryCloud(fen)
    local pending = cloudInflight[fen]
    if pending then
        while not pending.done do task.wait(0.02) end
        return pending.res, pending.err
    end
    local entry = { done = false }
    cloudInflight[fen] = entry
    local ok, res, err = pcall(queryCloudRaw, fen)
    if not ok then res, err = nil, tostring(res) end
    entry.res, entry.err, entry.done = res, err, true
    task.delay(3, function()
        if cloudInflight[fen] == entry then cloudInflight[fen] = nil end
    end)
    return res, err
end

local function queryChessDB(fen)
    local t0 = os.clock()
    local url = URL_CHESSDB .. "?action=querybest&board=" .. HttpService:UrlEncode(fen)
    local body, err = httpGet(url)
    if not body then return nil, err or "http failed" end
    local uci = body:match("move:([%w]+)")
    if not uci then return nil, "no cloud move" end
    return {
        uci = uci:lower(),
        depth = nil,
        eval = nil,
        mate = nil,
        line = nil,
        source = "ChessDB cloud",
        latency = os.clock() - t0,
    }
end

-- Fast evaluation-only query. ChessDB returns {"status":"ok","eval":<cp from side to move>};
-- 29999/-29999 are mate scores for/against the side to move. Unknown positions answer "unknown".
local function queryChessDBScore(fen, whiteToMove)
    local t0 = os.clock()
    local url = URL_CHESSDB .. "?action=queryscore&board=" .. HttpService:UrlEncode(fen) .. "&json=1"
    local body = httpGet(url)
    if not body then return nil, "http failed" end
    local ok, data = pcall(HttpService.JSONDecode, HttpService, body)
    if not ok or type(data) ~= "table" or data.status ~= "ok" then return nil, "unknown" end
    local cp = tonumber(data.eval)
    if not cp then return nil, "no score" end
    local res = { source = "ChessDB eval", latency = os.clock() - t0, depth = 0 }
    if math.abs(cp) >= 20000 then
        local mateForMover = cp > 0 and 1 or -1
        if not whiteToMove then mateForMover = -mateForMover end
        res.mate = mateForMover
        res.rank = 2
        return res
    end
    local e = cp / 100
    if not whiteToMove then e = -e end
    res.eval = math.clamp(e, -30, 30)
    res.rank = 2
    return res
end

-- Local legality + tactical fallback -----------------------------------------
local function legalMap(pos)
    local map = {}
    if not (Engine and type(pos) == "table") then return map end
    local ok = pcall(function()
        for _, mv in Engine.legalMoves(pos) do
            local okU, u = pcall(Engine.uci, mv)
            if okU and type(u) == "string" then
                map[u:lower()] = mv
            end
        end
    end)
    if not ok then return {} end
    return map
end

local function sanFor(pos, mv, uci)
    if Engine then
        local ok, san = pcall(Engine.san, pos, mv)
        if ok and type(san) == "string" and #san > 0 then return san end
    end
    return uci
end

local function attachMove(res, pos)
    if type(res) ~= "table" or type(res.uci) ~= "string" then return nil end
    local map = legalMap(pos)
    local uci = res.uci:lower()
    local mv = map[uci]
    if not mv then return nil end
    res.uci = uci
    res.mv = mv
    res.san = sanFor(pos, mv, uci)
    return res
end

-- Local tactical search: used only as an emergency fallback when every cloud/engine source is
-- slower than the rescue deadline. Iterative-deepening alpha-beta over the game's own Engine
-- (material + piece-square tables + pawn structure + bishop pair + mobility), typically depth
-- 3-4 within the rescue window, so a late move is still a sensible move instead of a random grab.
local LOCAL_VAL = { [1] = 100, [2] = 320, [3] = 330, [4] = 500, [5] = 900, [6] = 0 }
local LOCAL_MATE = 100000
local LOCAL_INF = 1000000

local function localReadPiece(piece)
    if type(piece) ~= "number" or piece <= 0 then return nil, 0 end
    if piece >= 9 and piece <= 14 then return piece - 8, -1 end
    if piece >= 1 and piece <= 6 then return piece, 1 end
    return nil, 0
end

-- Precomputed material + piece-square tables for every board piece code (white 1..6, black
-- 9..14). Built once at load so the hot evaluation loop does zero table allocation per call.
local PIECE_MG, PIECE_EG = {}, {}
do
    local function build(color)
        local offset = color > 0 and 0 or 8
        for pt = 1, 6 do
            local code = pt + offset
            local mg, eg = {}, {}
            for idx = 1, 120 do
                mg[idx], eg[idx] = 0, 0
                local d = idx - 22
                local file = d % 10
                local rank = math.floor(d / 10)
                if file >= 0 and file <= 7 and rank >= 0 and rank <= 7 then
                    local centerDist = math.abs(file - 3.5) + math.abs(rank - 3.5)
                    local bonus, egBonus = 0, 0
                    if pt == 1 then
                        local adv = color > 0 and rank or (7 - rank)
                        bonus = adv * 8
                        if file >= 3 and file <= 4 then bonus += 12 end
                        if adv == 6 then bonus += 70 elseif adv == 5 then bonus += 25 end
                    elseif pt == 2 then
                        bonus = 34 - centerDist * 7
                    elseif pt == 3 then
                        bonus = 22 - centerDist * 4
                    elseif pt == 4 then
                        local adv = color > 0 and rank or (7 - rank)
                        if adv == 6 then bonus += 22 end
                        if file >= 2 and file <= 5 then bonus += 6 end
                    elseif pt == 5 then
                        bonus = 10 - centerDist * 2
                    elseif pt == 6 then
                        local adv = color > 0 and rank or (7 - rank)
                        bonus = adv == 0 and 18 or (adv == 1 and -4 or -18)
                        if file == 6 or file == 2 then bonus += 10 end
                        egBonus = 18 - centerDist * 5
                    end
                    mg[idx] = (LOCAL_VAL[pt] + bonus) * color
                    eg[idx] = (LOCAL_VAL[pt] + (pt == 6 and egBonus or bonus)) * color
                end
            end
            PIECE_MG[code] = mg
            PIECE_EG[code] = eg
        end
    end
    build(1)
    build(-1)
end

-- Scratch pawn-file counters: localEvalWhite never yields, so one shared pair is safe and
-- allocation-free.
local wPawnFiles = { 0, 0, 0, 0, 0, 0, 0, 0 }
local bPawnFiles = { 0, 0, 0, 0, 0, 0, 0, 0 }

local function localEvalWhite(pos)
    local sq = pos.sq
    local mgT, egT, valT = PIECE_MG, PIECE_EG, LOCAL_VAL
    local wf, bf = wPawnFiles, bPawnFiles
    for i = 1, 8 do wf[i] = 0; bf[i] = 0 end
    local mgScore, egScore = 0, 0
    local wB, bB, wP, bP, material = 0, 0, 0, 0, 0
    for idx = 1, 120 do
        local pc = sq[idx]
        if pc > 0 then
            local mg = mgT[pc]
            if mg then
                local pt = pc >= 9 and (pc - 8) or pc
                material += valT[pt]
                mgScore += mg[idx]
                egScore += egT[pc][idx]
                if pt == 1 then
                    local file = (idx - 22) % 10
                    if pc >= 9 then bP += 1; bf[file + 1] += 1 else wP += 1; wf[file + 1] += 1 end
                elseif pt == 3 then
                    if pc >= 9 then bB += 1 else wB += 1 end
                end
            end
        end
    end
    local score = material <= 2800 and egScore or mgScore
    if wB >= 2 then score += 32 end
    if bB >= 2 then score -= 32 end
    for f = 1, 8 do
        local wn = wf[f]
        if wn > 1 then score -= (wn - 1) * 14 end
        local bn = bf[f]
        if bn > 1 then score -= (bn - 1) * 14 end
    end
    if wP == 0 then score -= 15 end
    if bP == 0 then score -= 15 end
    return score
end

-- opts (all optional): budget seconds (default 0.20), maxDepth (default 4), onDepth(depth, score,
-- uci) called after every completed iteration for live evaluation streaming, shouldStop() checked
-- periodically to abandon the search when the eval bar already has a stronger answer.
local function pickLocalMove(pos, opts)
    if not (Engine and type(pos) == "table") then return nil end
    opts = type(opts) == "table" and opts or {}
    local started = os.clock()
    local budget = tonumber(opts.budget) or 0.12
    local maxDepth = math.min(6, math.max(1, math.floor(tonumber(opts.maxDepth) or 4)))
    local onDepth = type(opts.onDepth) == "function" and opts.onDepth or nil
    local shouldStop = type(opts.shouldStop) == "function" and opts.shouldStop or nil
    local yieldEvery = math.clamp(tonumber(opts.yieldEvery) or 0.006, 0.003, 0.05)
    local E = Engine
    local root = E.clone(pos)
    local nodes = 0
    local aborted = false

    -- CPU-sliced search: work is measured excluding time parked in task.wait(). Every few ms the
    -- search yields a frame, so a deep local search never freezes Roblox, and the total work is
    -- capped by `budget` so it cannot burn CPU for a whole second per position.
    local workUsed = 0
    local sliceStart = os.clock()
    local nextYieldAt = sliceStart + yieldEvery
    local function checkpoint()
        local now = os.clock()
        if workUsed + (now - sliceStart) >= budget then return false end
        if shouldStop and shouldStop() then return false end
        if now >= nextYieldAt then
            workUsed += now - sliceStart
            task.wait()
            sliceStart = os.clock()
            nextYieldAt = sliceStart + yieldEvery
            if shouldStop and shouldStop() then return false end
        end
        return true
    end

    local function sideEval(p)
        local white = localEvalWhite(p)
        if p.side == E.BLACK then return -white end
        return white
    end

    local function orderMoves(p, moves)
        local scored = {}
        for i = 1, #moves do
            local mv = moves[i]
            local info = E.moveInfo(p, mv)
            local s = 0
            if info then
                local capType = localReadPiece(p.sq[info.to])
                local ownType = localReadPiece(info.piece) or 1
                if capType then s += 100 + LOCAL_VAL[capType] * 10 - (LOCAL_VAL[ownType] or 0) end
                if info.promo and info.promo ~= 0 then
                    local promoType = localReadPiece(info.promo) or info.promo
                    s += 800 + (LOCAL_VAL[promoType] or 900)
                end
                if info.castle then s += 60 end
            end
            scored[i] = { mv = mv, s = s }
        end
        table.sort(scored, function(a, b) return a.s > b.s end)
        return scored
    end

    local function negamax(p, depth, alpha, beta, ply)
        nodes += 1
        if nodes % 16 == 0 and not checkpoint() then aborted = true; return 0 end
        local moves = E.legalMoves(p)
        if #moves == 0 then
            local st = E.status(p)
            if st == "checkmate" then return -LOCAL_MATE + ply end
            return 0
        end
        if depth <= 0 then return sideEval(p) end
        local ordered = orderMoves(p, moves)
        local best = -LOCAL_INF
        for i = 1, #ordered do
            local mv = ordered[i].mv
            E.make(p, mv)
            local sc = -negamax(p, depth - 1, -beta, -alpha, ply + 1)
            E.unmake(p, mv)
            if aborted then return 0 end
            if sc > best then best = sc end
            if best > alpha then alpha = best end
            if alpha >= beta then break end
        end
        return best
    end

    local okSearch, bestMv, bestScore, completedDepth = pcall(function()
        local moves = E.legalMoves(root)
        if #moves == 0 then return nil, 0, 0 end
        local ordered = orderMoves(root, moves)
        local bestMove, bestVal, bestDepth = nil, 0, 0
        for depth = 1, maxDepth do
            if not checkpoint() then aborted = true; break end
            local alpha = -LOCAL_INF
            local iterBest, iterVal = nil, -LOCAL_INF
            for i = 1, #ordered do
                local mv = ordered[i].mv
                E.make(root, mv)
                local sc = -negamax(root, depth - 1, -LOCAL_INF, -alpha, 1)
                E.unmake(root, mv)
                if aborted then break end
                sc += math.random() * 0.01
                if sc > iterVal then iterVal = sc; iterBest = mv end
                if sc > alpha then alpha = sc end
            end
            if aborted then break end
            bestMove, bestVal, bestDepth = iterBest, iterVal, depth
            if onDepth and iterBest then
                local okP, uNow = pcall(E.uci, iterBest)
                pcall(onDepth, depth, iterVal, (okP and type(uNow) == "string") and uNow:lower() or nil)
            end
            if math.abs(iterVal) >= LOCAL_MATE - 100 then break end
        end
        return bestMove, bestVal, bestDepth
    end)
    if not okSearch then
        getgenv().__AltF5LocalError = tostring(bestMv)
        return nil
    end
    if not bestMv then return nil end
    local okU, uci = pcall(E.uci, bestMv)
    if not okU or type(uci) ~= "string" then return nil end
    uci = uci:lower()
    local elapsed = os.clock() - started
    return {
        uci = uci,
        mv = bestMv,
        san = sanFor(pos, bestMv, uci),
        source = string.format("Local search d%s", tostring(completedDepth or "?")),
        latency = elapsed,
        depth = tonumber(completedDepth) or 0,
        localScore = tonumber(bestScore) or 0,
    }
end

local function randomLegalMove(pos)
    local map = legalMap(pos)
    local keys = {}
    for u in pairs(map) do keys[#keys + 1] = u end
    if #keys == 0 then return nil end
    local uci = keys[math.random(#keys)]
    local mv = map[uci]
    return { uci = uci, mv = mv, san = sanFor(pos, mv, uci), source = "Blunder roll", latency = 0, depth = 0 }
end

-- Strength / time planning ---------------------------------------------------
local latencyAvg = {}

local function depthForStrength(strength)
    local s = math.clamp(math.floor((tonumber(strength) or 16) + 0.5), 1, 20)
    if s <= 2 then return 1 end
    if s <= 4 then return 2 end
    if s <= 6 then return 3 end
    if s <= 8 then return 4 end
    if s <= 10 then return 5 end
    if s <= 12 then return 7 end
    if s <= 14 then return 9 end
    if s <= 16 then return 10 end
    if s <= 18 then return 12 end
    if s <= 19 then return 13 end
    return 15
end

-- Fast Mode profile: auto-detected from the live time control's category. Bullet and Blitz get
-- short random pauses, shallow depth caps, short primary timeouts and (at strength 13+) a
-- cloud-first lookup order. Rapid / Classical return nil and keep standard pacing.
local function fastProfileFor(g)
    if not state.fastMode then return nil end
    local cat = g and g.category
    local base = g and tonumber(g.base)
    if not cat and g and type(g.tc) == "string" then
        local m, s = g.tc:match("^(%d+)%+(%d+)$")
        if m then base = tonumber(m) * 60; cat = base <= 150 and "Bullet" or (base <= 300 and "Blitz" or "Rapid") end
    end
    if cat == "Bullet" then
        return {
            name = "Bullet",
            maxThink = math.clamp(tonumber(state.fastBulletThink) or 0.20, 0.05, 0.8),
            depthCap = math.clamp(math.floor((tonumber(state.fastBulletDepth) or 10) + 0.5), 3, 14),
            timeout = 2.2,
            rescue = 1.0,
        }
    elseif cat == "Blitz" then
        return {
            name = "Blitz",
            maxThink = math.clamp(tonumber(state.fastBlitzThink) or 0.40, 0.05, 1.2),
            depthCap = math.clamp(math.floor((tonumber(state.fastBlitzDepth) or 12) + 0.5), 4, 15),
            timeout = 2.8,
            rescue = 1.3,
        }
    end
    return nil
end

local function effectiveDepth(strength, rem, fast)
    local d = math.min(depthForStrength(strength), math.max(1, math.floor(state.maxDepth + 0.5)))
    if fast then
        d = math.min(d, math.max(1, fast.depthCap))
    end
    if state.timeAware and type(rem) == "number" then
        if rem <= state.lowTime * 0.5 then
            d = math.min(d, 2)
        elseif rem <= state.lowTime then
            d = math.min(d, 4)
        elseif rem <= 45 then
            d = math.min(d, 7)
        elseif rem <= 90 then
            d = math.min(d, 10)
        end
        if fast then
            -- Fast Mode: only trust measured latency, never the pessimistic fallback estimate.
            local budget = math.max(0.45, rem * 0.06)
            while d > 1 do
                local est = latencyAvg[d]
                if not est or est <= budget then break end
                d -= 1
            end
        else
            -- Do not ask for a depth whose recent latency is more than ~8% of the clock.
            local budget = math.max(0.5, rem * 0.08)
            while d > 1 do
                local est = latencyAvg[d] or (d * 0.45)
                if est <= budget then break end
                d -= 1
            end
        end
    end
    return math.max(1, d)
end

local function planThinkTime(rem, inc, strength, fast)
    if fast then
        local lo = 0.04
        local hi = math.max(lo, tonumber(fast.maxThink) or 0.3)
        if state.timeAware and type(rem) == "number" and rem <= state.lowTime then
            hi = math.min(hi, 0.12)
        end
        return lo + math.random() * math.max(0, hi - lo)
    end
    local minT = math.min(state.minThink, state.maxThink)
    local maxT = math.max(state.minThink, state.maxThink)
    local base = minT + math.random() * (maxT - minT)
    if not state.timeAware or type(rem) ~= "number" then
        return base
    end
    rem = math.max(0, rem) + math.max(0, inc or 0)
    if rem <= state.lowTime * 0.5 then
        return 0.04 + math.random() * 0.12
    end
    if rem <= state.lowTime then
        return 0.15 + math.random() * 0.45
    end
    -- On a healthy clock, richer time lets the pause reach the configured maximum; a tightening
    -- clock shrinks the planned pause toward the minimum.
    local richness = math.clamp(rem / 150, 0.15, 1.0)
    local frac = 0.012 + (math.clamp(strength, 1, 20) / 20) * 0.02
    local target = math.clamp(rem * frac * richness, minT, base)
    target = math.min(target, math.max(0.2, rem * 0.05))
    return math.max(0.05, target)
end

-- Engine slot ----------------------------------------------------------------
local slot = nil
local generation = 0

-- Forward hook: the eval bar listens to engine answers for the same position so a strong cloud /
-- Stockfish result that the move engine already paid for moves the bar immediately, no second call.
local offerEvalFromEngine = nil

local function accept(s, res)
    if not s or s.result then return end
    if type(res) ~= "table" then return end
    local checked = attachMove(res, s.posClone)
    if not checked then
        return
    end
    s.result = checked
    s.resultAt = os.clock()
    if offerEvalFromEngine then pcall(offerEvalFromEngine, checked, s.key) end
    if checked.latency then
        local d = s.depth or 0
        if d > 0 then
            local prev = latencyAvg[d]
            latencyAvg[d] = prev and (prev * 0.7 + checked.latency * 0.3) or checked.latency
        end
    end
end

local function startCloud(s)
    if s.startedCloud then return end
    s.startedCloud = true
    s.cloud.status = "pending"
    local fen = s.fen
    task.spawn(function()
        local res, err = queryCloud(fen)
        if slot ~= s then return end
        if res then
            s.cloud.status = "done"
            s.cloud.res = res
        else
            s.cloud.status = "error"
            s.cloud.err = err
        end
    end)
end

local function startQuick(s)
    if s.startedQuick then return end
    s.startedQuick = true
    s.quick.status = "pending"
    local fen = s.fen
    task.spawn(function()
        local res, err = queryChessDB(fen)
        if slot ~= s then return end
        if res then
            s.quick.status = "done"
            s.quick.res = res
        else
            s.quick.status = "error"
            s.quick.err = err
        end
    end)
end

local function startSlot(g)
    generation += 1
    local gen = generation
    local rem = g.meClock
    if type(rem) ~= "number" then rem = 600 end
    local fast = fastProfileFor(g)
    local depth = effectiveDepth(state.strength, rem, fast)
    local planDelay = planThinkTime(rem, g.inc, state.strength, fast)
    local posClone = Engine.clone(g.pos)
    -- Fast Mode leans on instant full-strength clouds: Lichess cloud evaluation and ChessDB best
    -- move both return in a few hundred ms, while stockfish.online is asked for a deeper search
    -- that is only accepted if it arrives first. Local alpha-beta is the last resort.
    local fastCloud = fast ~= nil and state.cloudBoost and state.fastCloudFirst and state.strength >= 11
    local s = {
        gen = gen,
        key = g.key,
        fen = g.fen,
        ply = g.ply,
        gameId = g.gameId,
        posClone = posClone,
        requestedAt = os.clock(),
        depth = depth,
        planDelay = planDelay,
        rem = rem,
        inc = g.inc or 0,
        fast = fast,
        fastName = fast and fast.name or nil,
        timeCritical = state.timeAware and rem <= state.lowTime,
        cloudPreferred = state.cloudBoost and (state.strength >= 17 or fastCloud),
        allowQuick = fast ~= nil and state.strength >= 11,
        primaryTimeout = fast and fast.timeout or state.primaryTimeout,
        primary = { status = "pending" },
        cloud = { status = "idle" },
        quick = { status = "idle" },
        result = nil,
        played = false,
        blunderRolled = false,
        blunder = false,
        startedCloud = false,
        startedQuick = false,
    }
    slot = s
    local fen = g.fen
    task.spawn(function()
        local res, err = queryStockfish(fen, depth)
        if slot ~= s then return end
        if res then
            s.primary.status = "done"
            s.primary.res = res
            if not s.cloudPreferred then accept(s, res) end
        else
            s.primary.status = "error"
            s.primary.err = err
        end
    end)
    if s.cloudPreferred or s.timeCritical or fastCloud then startCloud(s) end
    if s.timeCritical or s.allowQuick then startQuick(s) end
    return s
end

resetEngine = function()
    generation += 1
    slot = nil
    clearHint()
end

local function tickSlot(now)
    local s = slot
    if not s then return end
    local elapsed = now - s.requestedAt
    -- High strength / Fast Mode: fallback engines run alongside the primary search.
    if not s.startedQuick then
        if s.primary.status == "error" then
            startQuick(s)
        elseif s.allowQuick then
            startQuick(s)
        elseif state.strength >= 13 and elapsed >= state.fallbackAfter then
            startQuick(s)
        end
    end
    if s.result then return end
    local primaryDone = s.primary.status == "done" and s.primary.res ~= nil
    local primaryFailed = s.primary.status == "error"
    if primaryDone and not s.cloudPreferred then
        accept(s, s.primary.res)
        return
    end
    -- Cloud Boost: prefer the instant full-strength cloud move when it exists.
    if s.cloud.status == "done" and s.cloud.res and (s.cloudPreferred or s.timeCritical) then
        accept(s, s.cloud.res)
        if s.result then return end
    end
    -- Quick fallback is accepted early only for strong settings, Fast Mode 13+ or time trouble.
    if s.quick.status == "done" and s.quick.res and (s.timeCritical or state.strength >= 13 or s.allowQuick) then
        accept(s, s.quick.res)
        if s.result then return end
    end
    if primaryDone and s.cloudPreferred then
        -- Cloud Boost is on but the position was not in the cloud book: use primary Stockfish.
        accept(s, s.primary.res)
        return
    end
    if primaryFailed then
        if s.cloud.status == "done" and s.cloud.res then accept(s, s.cloud.res) end
        if not s.result and s.quick.status == "done" and s.quick.res then accept(s, s.quick.res) end
        return
    end
    local timeout = s.primaryTimeout or state.primaryTimeout
    if elapsed >= timeout then
        if s.cloud.status == "done" and s.cloud.res then
            accept(s, s.cloud.res)
        elseif s.quick.status == "done" and s.quick.res then
            accept(s, s.quick.res)
        end
    end
end

-- Move submission ------------------------------------------------------------
playMove = function(uci, sanHint, mvHint)
    refreshModules()
    local g = readGame()
    if not g or not g.live or g.ended then return false, "no live game" end
    if not (Engine and BoardController) then return false, "board modules unavailable" end
    uci = tostring(uci or ""):lower()
    local map = legalMap(g.pos)
    local mv = map[uci]
    if not mv then return false, "illegal move " .. uci end
    local san = sanHint
    if type(san) ~= "string" or #san == 0 then san = sanFor(g.pos, mv, uci) end
    local okPlay, info, playedSan = pcall(BoardController.play, uci, { animate = true })
    if not okPlay or info == nil then
        return false, "BoardController.play failed: " .. tostring(info)
    end
    if type(playedSan) == "string" and #playedSan > 0 then san = playedSan end
    local how = 2
    if Tempo and type(Tempo.touched) == "function" then
        pcall(Tempo.touched, 2, false)
        local okHow, h = pcall(Tempo.how, false)
        if okHow and type(h) == "number" and h > 0 then how = h end
    end
    local sent = false
    local errText = nil
    if type(onLocalMove) == "function" then
        local okCb, cbErr = pcall(onLocalMove, uci, san, how)
        sent = okCb
        if not okCb then errText = tostring(cbErr) end
    end
    if not sent and Net and type(Net.fire) == "function" then
        local stamp = nil
        if Tempo and type(Tempo.stamp) == "function" then
            local okS, st = pcall(Tempo.stamp, how, "Move")
            if okS then stamp = st end
        end
        local okFire, fireErr = pcall(Net.fire, "Move", uci, stamp, BoardController.livePly())
        sent = okFire
        if not okFire then errText = tostring(fireErr) end
    end
    if not sent then
        return false, errText or "no move transport available"
    end
    return true, san
end

-- Hint arrow (the game's own arrow) -------------------------------------------
-- Nothing is drawn by this script. BoardController.arrow is a thin wrapper around the game's
-- local drawArrow function, which clones the game's own Arrow template into the board's
-- Arrows layer — the exact arrow the game uses for its built-in move hints and annotations.
-- BC.arrow would also send a behavioural note in live games, so the underlying drawArrow is
-- called directly: identical rendering, no telemetry. The frame is destroyed when the hint
-- changes or clears, and redrawn automatically if the game wipes its arrows layer.
local hintFrame = nil
local hintShown = nil

local hintBindingCacheFor, hintBindingCacheFn, hintBindingCachePalette = nil, nil, nil
local function hintBindings()
    refreshModules()
    local arrowFn = BoardController and BoardController.arrow
    if type(arrowFn) ~= "function" then return nil end
    if hintBindingCacheFor == arrowFn then return hintBindingCacheFn, hintBindingCachePalette end
    local okInfo, info = pcall(debug.getinfo, arrowFn, "u")
    if not okInfo or type(info) ~= "table" then return nil end
    local drawArrow, theme = nil, nil
    for i = 1, (info.nups or 0) do
        local ok, v = pcall(debug.getupvalue, arrowFn, i)
        if ok then
            if type(v) == "function" and not drawArrow then
                local ok2, info2 = pcall(debug.getinfo, v, "u")
                -- drawArrow closes over 8 values (templates, TweenService, ...); the bind helper has 3.
                if ok2 and type(info2) == "table" and (info2.nups or 0) >= 6 then
                    drawArrow = v
                end
            elseif type(v) == "table" and type(v.Palette) == "table" then
                theme = v
            end
        end
    end
    if type(drawArrow) ~= "function" then return nil end
    hintBindingCacheFor = arrowFn
    hintBindingCacheFn = drawArrow
    hintBindingCachePalette = theme and theme.Palette or nil
    return hintBindingCacheFn, hintBindingCachePalette
end

local function arrowColor(res, palette)
    local P = palette or {}
    local green = P.Green or Color3.fromRGB(0, 214, 96)
    local teal = P.Teal or green
    local gold = P.Gold or Color3.fromRGB(255, 196, 0)
    local coral = P.Coral or P.Loss or Color3.fromRGB(255, 46, 84)
    local mode = state.arrowColorMode or "Auto (eval)"
    if mode ~= "Auto (eval)" then
        local forced = ({
            Green = P.Green,
            Gold = P.Gold,
            Teal = P.Teal,
            Coral = P.Coral or P.Loss,
            Blue = P.Blue,
            Violet = P.Violet,
        })[mode]
        return forced or green
    end
    if type(res) ~= "table" then return green end
    if type(res.mate) == "number" and res.mate ~= 0 then
        return res.mate > 0 and green or coral
    end
    local e = tonumber(res.eval)
    if not e then return green end
    if e >= 0.75 then return green end
    if e >= 0.2 then return teal end
    if e > -0.6 then return gold end
    return coral
end

clearHint = function()
    local frame = hintFrame
    hintFrame = nil
    hintShown = nil
    if frame then
        pcall(function()
            if typeof(frame) == "Instance" and frame.Parent ~= nil then
                frame:Destroy()
            end
        end)
    end
end

local function frameAlive(frame)
    if not frame then return false end
    local ok, res = pcall(function()
        return typeof(frame) == "Instance" and frame.Parent ~= nil and frame:IsDescendantOf(game)
    end)
    return ok and res == true
end

local function showArrow(uci, res)
    if not state.showArrow or type(uci) ~= "string" or #uci < 4 then
        clearHint()
        return
    end
    refreshModules()
    if not Engine then
        clearHint()
        return
    end
    local drawArrow, palette = hintBindings()
    if not drawArrow then
        clearHint()
        return
    end
    local green = (palette and palette.Green) or Color3.fromRGB(0, 214, 96)
    local color = arrowColor(res, palette) or green
    local opacity = math.clamp(tonumber(state.arrowOpacity) or 1, 0.2, 1)
    local colorKey = string.format("%.3f,%.3f,%.3f@%.2f", color.R, color.G, color.B, opacity)
    if hintShown and hintShown.uci == uci and hintShown.colorKey == colorKey and frameAlive(hintFrame) then
        return
    end
    local okFrom, fromSq = pcall(Engine.parseSquare, uci:sub(1, 2))
    local okTo, toSq = pcall(Engine.parseSquare, uci:sub(3, 4))
    if not okFrom or not okTo or fromSq == nil or toSq == nil or fromSq == toSq then
        clearHint()
        return
    end
    clearHint()
    local okDraw, frame = pcall(drawArrow, fromSq, toSq, color, opacity, true)
    if okDraw and frame then
        hintFrame = frame
        hintShown = { uci = uci, colorKey = colorKey }
    end
end

-- Real-time evaluation bar -----------------------------------------------------
-- Independent Stockfish feed for the board. Every new position is evaluated from White's point
-- of view and drawn as a vertical bar beside the board (white fill rises from the bottom as
-- White improves). Unrestricted mode ignores strength / max depth / Fast Mode / clock and asks
-- for the maximum eval depth; cloud evaluation at full NNUE strength is preferred when known.
-- A quick depth-12 pass returns first so the bar moves immediately, then deeper results and
-- cloud results upgrade the reading.
local evalObjs = { ready = false, visible = false }
local evalState = {
    key = nil,
    fen = nil,
    gameId = nil,
    generation = 0,
    status = "idle",
    result = nil,
    requestedAt = 0,
    updatedAt = 0,
    targetShare = 0.5,
    displayShare = 0.5,
    lastFrame = 0,
    label = "…",
    whiteAdv = true,
}

local function evalDraw(kind, props)
    local ok, obj = pcall(function() return Drawing.new(kind) end)
    if not ok or not obj then return nil end
    for k, v in pairs(props or {}) do
        pcall(function() obj[k] = v end)
    end
    return obj
end

-- Drawing property writes are the expensive part of the per-frame bar, so every write goes
-- through a shadow cache: unchanged Position / Size / Color / Text / Visible values cost nothing.
local evalShadow = setmetatable({}, { __mode = "k" })
local function dset(obj, prop, val)
    local s = evalShadow[obj]
    if not s then s = {}; evalShadow[obj] = s end
    if s[prop] == val then return end
    s[prop] = val
    obj[prop] = val
end

-- Chess.com-style bar, modelled from chess.com's own evaluation bar and the Patzer v5 fidelity
-- pass (EvalBar.tsx): 18px wide, snug against the left edge of the board, warm charcoal top for
-- Black's share and pure white bottom for White's share, thin border, a faint board-green zero
-- tick at the halfway line, and a floating score chip on the advantaged side (white chip with
-- dark text at the bottom when White is ahead, dark chip with white text at the top when Black
-- is ahead). Explicit ZIndex keeps the white fill above the dark backing.
local function ensureEvalDrawings()
    if evalObjs.ready then return end
    evalObjs.ready = true
    local E = evalObjs
    -- Real's Drawing backend treats Transparency as opacity (0 = invisible, 1 = solid), so solid
    -- fills use 1.0 here.
    E.dark = evalDraw("Square", { Filled = true, Thickness = 0, Color = Color3.fromRGB(38, 36, 33), Transparency = 1.0, ZIndex = 1, Visible = false })
    E.white = evalDraw("Square", { Filled = true, Thickness = 0, Color = Color3.fromRGB(255, 255, 255), Transparency = 1.0, ZIndex = 2, Visible = false })
    E.tick = evalDraw("Square", { Filled = true, Thickness = 0, Color = Color3.fromRGB(118, 150, 86), Transparency = 0.6, ZIndex = 3, Visible = false })
    E.frame = evalDraw("Square", { Filled = false, Thickness = 1.2, Color = Color3.fromRGB(104, 98, 90), Transparency = 0.5, ZIndex = 4, Visible = false })
    E.chip = evalDraw("Square", { Filled = true, Thickness = 0, Color = Color3.fromRGB(255, 255, 255), Transparency = 1.0, ZIndex = 5, Visible = false })
    E.chipRing = evalDraw("Square", { Filled = false, Thickness = 1.1, Color = Color3.fromRGB(208, 202, 192), Transparency = 0.35, ZIndex = 6, Visible = false })
    E.label = evalDraw("Text", { Text = "…", Size = 12, Font = Enum.Font.GothamBold, Color = Color3.fromRGB(38, 36, 33), Center = true, Outline = false, Transparency = 1.0, ZIndex = 7, Visible = false })
end

hideEvalBar = function()
    if not evalObjs.ready then return end
    if not evalObjs.visible then return end
    local E = evalObjs
    for _, key in ipairs({ "dark", "white", "tick", "frame", "chip", "chipRing", "label" }) do
        local obj = E[key]
        if obj then pcall(dset, obj, "Visible", false) end
    end
    evalObjs.visible = false
end

local function destroyEvalBar()
    hideEvalBar()
    for k, obj in pairs(evalObjs) do
        if k ~= "ready" and k ~= "visible" and typeof(obj) == "userdata" then
            pcall(function() obj:Remove() end)
        end
    end
    evalObjs = { ready = false, visible = false }
end

resetEvalBar = function()
    evalState.generation += 1
    evalState.key = nil
    evalState.result = nil
    evalState.status = "idle"
    evalState.updatedAt = 0
    evalState.label = "…"
    evalState.rectAt = nil
end

-- Chess.com / Lichess win-expectancy sigmoid over centipawns; forced mate fills the whole bar.
local function evalShareFor(res)
    if type(res) ~= "table" then return 0.5 end
    local mate = tonumber(res.mate)
    if mate and mate ~= 0 then
        return mate > 0 and 1.0 or 0.0
    end
    local e = tonumber(res.eval)
    if not e then return 0.5 end
    local cp = e * 100
    local share = 1 / (1 + math.exp(-0.00368208 * cp))
    return math.clamp(share, 0.03, 0.97)
end

local function evalLabelFor(res)
    if type(res) ~= "table" then return "—" end
    local mate = tonumber(res.mate)
    if mate and mate ~= 0 then
        return "M" .. tostring(math.abs(mate))
    end
    local e = tonumber(res.eval)
    if not e then return "—" end
    local tenths = math.floor(math.abs(e) * 10 + 0.5)
    if tenths == 0 then return "0.0" end
    local s = string.format("%.1f", tenths / 10)
    if e > 0 then return "+" .. s end
    return "-" .. s
end

-- Real-time eval pipeline. Every new position gets an answer immediately from local material /
-- position heuristics, refined every completed depth by an iterative-deepening local search
-- (~depth 1 in milliseconds, 2-4 within a second), while three remote sources race in parallel:
-- Lichess cloud (strongest, instant when known), ChessDB queryscore (~150 ms), stockfish.online
-- at full target depth (~0.7-1.3 s). Higher-trust answers override lower ones, deeper beats
-- shallower within a tier, and the best remote answers are cached by position. The bar therefore
-- moves on the same frame as every move and settles to the exact engine value when it lands.
local evalCache = {}
local evalCacheCount = 0
local evalOffer = nil

local function evalCacheKey(fen)
    if type(fen) ~= "string" then return "" end
    return fen:match("^(%S+%s+%S+%s+%S+%s+%S+)") or fen
end

local function evalRankOf(res)
    local r = tonumber(res.rank)
    if r then return r end
    local src = tostring(res.source or "")
    if src:find("Lichess", 1, true) then return 4 end
    if src:find("Stockfish", 1, true) then return 3 end
    if src:find("ChessDB", 1, true) then return 2 end
    if src:find("Local", 1, true) then return 1 end
    return 0
end

local function evalCacheStore(cacheKey, res, rank)
    if not cacheKey or cacheKey == "" or rank < 2 then return end
    local entry = { eval = res.eval, mate = res.mate, depth = res.depth, source = res.source, rank = rank, uci = res.uci }
    if evalCache[cacheKey] == nil then evalCacheCount += 1 end
    evalCache[cacheKey] = entry
    if evalCacheCount > 256 then
        evalCache = {}
        evalCacheCount = 1
        evalCache[cacheKey] = entry
    end
end

local function startEval(g)
    evalState.generation += 1
    local gen = evalState.generation
    local fen = g.fen
    local cacheKey = evalCacheKey(fen)
    evalState.key = g.key
    evalState.fen = fen
    evalState.gameId = g.gameId
    evalState.status = "thinking"
    evalState.requestedAt = os.clock()
    evalState.updatedAt = 0
    evalState.result = nil
    evalState.label = "…"
    evalState.targetShare = evalState.displayShare or 0.5
    evalState.trustedReady = false
    local posClone = nil
    if Engine and type(g.pos) == "table" then
        local okC, clone = pcall(Engine.clone, g.pos)
        if okC then posClone = clone end
    end
    local whiteToMove = true
    if posClone and Engine and posClone.side ~= nil then
        whiteToMove = posClone.side ~= Engine.BLACK
    elseif type(fen) == "string" then
        whiteToMove = fen:find(" w ", 1, true) ~= nil
    end
    local targetDepth
    if state.evalBarUnrestricted then
        targetDepth = math.clamp(math.floor((tonumber(state.evalBarDepth) or 15) + 0.5), 6, 15)
    else
        local fast = fastProfileFor(g)
        local rem = type(g.meClock) == "number" and g.meClock or 600
        targetDepth = effectiveDepth(state.strength, rem, fast)
    end
    local legalByUci = nil
    local function offer(res, fromEngine)
        if evalState.generation ~= gen or type(res) ~= "table" then return end
        local incoming = res
        if not fromEngine then
            incoming = {}
            for k, v in pairs(res) do incoming[k] = v end
        end
        local rank = evalRankOf(incoming)
        incoming.rank = rank
        local newDepth = tonumber(incoming.depth) or 0
        local cur = evalState.result
        if cur then
            local curRank = tonumber(cur.rank) or 0
            local curDepth = tonumber(cur.depth) or 0
            if rank < curRank then return end
            if rank == curRank then
                if newDepth < curDepth then return end
                if newDepth == curDepth and rank >= 2 then return end
            end
        end
        local uci = type(incoming.uci) == "string" and incoming.uci:lower() or nil
        if uci then
            if not legalByUci then legalByUci = legalMap(posClone or g.pos) end
            local mv = legalByUci[uci]
            if not mv then return end
            incoming.uci = uci
            incoming.san = sanFor(posClone or g.pos, mv, uci)
        end
        local evalV, mateV = tonumber(incoming.eval), tonumber(incoming.mate)
        if (evalV == nil) and (mateV == nil or mateV == 0) then return end
        if mateV == 0 then mateV = nil; incoming.mate = nil end
        evalState.result = incoming
        evalState.status = "ready"
        evalState.updatedAt = os.clock()
        evalState.targetShare = evalShareFor(incoming)
        evalState.label = evalLabelFor(incoming)
        if mateV and mateV ~= 0 then
            evalState.whiteAdv = mateV > 0
        else
            evalState.whiteAdv = (evalV or 0) >= 0
        end
        if rank >= 2 then
            evalState.trustedReady = true
            evalCacheStore(cacheKey, incoming, rank)
        end
    end
    evalOffer = offer

    -- 0) Exact repeat position seen earlier this session: instant engine-grade answer.
    local hit = evalCache[cacheKey]
    if hit then
        offer({ eval = hit.eval, mate = hit.mate, depth = hit.depth, source = hit.source, rank = hit.rank, uci = hit.uci })
    end

    -- Terminal positions: checkmate fills the bar for the winner, stalemate is dead even.
    if not evalState.trustedReady and posClone and Engine then
        local okSt, st = pcall(Engine.status, posClone)
        if okSt and st == "checkmate" then
            local whiteWon = not whiteToMove
            offer({ mate = whiteWon and 1 or -1, depth = 0, source = "Checkmate", rank = 5 })
        elseif okSt and st == "stalemate" then
            offer({ eval = 0, depth = 0, source = "Stalemate", rank = 5 })
        end
    end
    if evalState.trustedReady then return end

    -- 1) Instant baseline + streaming local search. Depth 1 lands in milliseconds, deeper
    -- iterations publish as they finish, and the search abandons itself once a remote answer wins.
    if posClone and Engine then
        local okStatic, staticWhite = pcall(localEvalWhite, posClone)
        if okStatic and type(staticWhite) == "number" and evalState.generation == gen then
            offer({ eval = math.clamp(staticWhite / 100, -30, 30), depth = 0, source = "Local static", rank = 0 })
        end
        task.spawn(function()
            local blackToMove = posClone.side == Engine.BLACK
            local function publish(depth, score, uci)
                if evalState.generation ~= gen then return end
                local whiteScore = blackToMove and -score or score
                local res
                if math.abs(whiteScore) >= LOCAL_MATE - 1000 then
                    local moves = math.max(1, math.ceil((LOCAL_MATE - math.abs(whiteScore)) / 2))
                    res = { mate = whiteScore > 0 and moves or -moves, depth = depth, source = "Local search", rank = 1 }
                else
                    res = { eval = math.clamp(whiteScore / 100, -30, 30), depth = depth, source = "Local search", rank = 1 }
                end
                if uci then res.uci = uci end
                offer(res)
            end
            pickLocalMove(posClone, {
                budget = 0.18,
                maxDepth = 4,
                yieldEvery = 0.006,
                onDepth = publish,
                shouldStop = function() return evalState.generation ~= gen or evalState.trustedReady == true end,
            })
        end)
    end

    -- 2) Lichess cloud: full-strength NNUE, instant when the position is known.
    task.spawn(function()
        local res = queryCloud(fen)
        if res and evalState.generation == gen then offer(res) end
    end)

    -- 3) ChessDB endgame-book score: cheap, fast, covers many positions beyond Lichess cloud.
    task.spawn(function()
        local res = queryChessDBScore(fen, whiteToMove)
        if res and evalState.generation == gen then offer(res) end
    end)

    -- 4) stockfish.online at the full target depth for anything the clouds do not know. If the
    -- shared rate limit answers 429, it is retried once after Retry-After when this position is
    -- still on the board; meanwhile the local search keeps the bar live.
    task.spawn(function()
        task.wait(0.30)
        if evalState.generation ~= gen or evalState.trustedReady then return end
        -- Our move engine already asks Stockfish about this exact position: ride its answer
        -- instead of spending a second request. Only query here if it settles without a score.
        local activeSlot = slot
        if activeSlot and activeSlot.key == g.key and not activeSlot.played then
            local waited = 0
            while slot == activeSlot and not activeSlot.played and not activeSlot.result and not activeSlot.rescueResult and not evalState.trustedReady and waited < 1.8 do
                task.wait(0.05)
                waited += 0.05
            end
            if evalState.generation ~= gen or evalState.trustedReady then return end
            local sr = activeSlot.result
            if sr and (tonumber(sr.eval) ~= nil or (tonumber(sr.mate) ~= nil and tonumber(sr.mate) ~= 0)) then
                return
            end
        end
        local res, err = queryStockfish(fen, targetDepth)
        if res then
            if evalState.generation == gen then offer(res) end
            return
        end
        if tostring(err) == "rate limited" and evalState.generation == gen and not evalState.trustedReady then
            local waitFor = math.max(0.2, (sfCooldownUntil or 0) - os.clock() + 0.15)
            if waitFor <= 12 then
                task.wait(waitFor)
                if evalState.generation == gen and not evalState.trustedReady then
                    local res2 = queryStockfish(fen, targetDepth)
                    if res2 and evalState.generation == gen then offer(res2) end
                end
            end
        end
        if evalState.generation == gen and not evalState.result then
            evalState.status = "error"
            evalState.label = "—"
        end
    end)
end

-- Engine answers for the position currently on the board feed the bar instantly.
offerEvalFromEngine = function(res, key)
    if not state.evalBar or type(res) ~= "table" or type(evalOffer) ~= "function" then return end
    if evalState.key ~= key then return end
    local evalV, mateV = tonumber(res.eval), tonumber(res.mate)
    if evalV == nil and (mateV == nil or mateV == 0) then return end
    local src = tostring(res.source or "")
    local rank = 1
    if src:find("Lichess", 1, true) then rank = 4
    elseif src:find("Stockfish", 1, true) then rank = 3
    elseif src:find("ChessDB", 1, true) then rank = 2
    end
    if rank < 2 then return end
    evalOffer({ uci = res.uci, eval = evalV, mate = mateV, depth = tonumber(res.depth) or 0, source = src, rank = rank }, true)
end

local function evalBarTick(g)
    if not state.evalBar then return end
    if not g or not g.fen then return end
    if not (g.live or g.ended) then return end
    if g.key == evalState.key then return end
    startEval(g)
end

local function boardRect()
    local ok, ap, asz = pcall(function()
        local lp = LocalPlayer
        local pg = lp and lp:FindFirstChild("PlayerGui")
        local gui = pg and pg:FindFirstChild("GameUI")
        local root = gui and gui:FindFirstChild("Root")
        local body = root and root:FindFirstChild("Body")
        local center = body and body:FindFirstChild("Center")
        local holder = center and center:FindFirstChild("BoardHolder")
        local face = holder and holder:FindFirstChild("Face")
        local board = face and face:FindFirstChild("Board")
        if board and board:IsA("GuiObject") and board.Visible then
            local pos = board.AbsolutePosition
            local size = board.AbsoluteSize
            if size.X > 40 and size.Y > 40 then
                return Vector2.new(pos.X, pos.Y), Vector2.new(size.X, size.Y)
            end
        end
        return nil, nil
    end)
    if ok and ap and asz then return ap, asz end
    return nil, nil
end

local function renderEvalBar()
    if not state.evalBar then
        hideEvalBar()
        return
    end
    local now = os.clock()
    -- The board's absolute rectangle is polled at ~8 Hz instead of walking the PlayerGui tree on
    -- every render step; the drawings are then positioned from the cached rectangle.
    if not evalState.rectAt or now - evalState.rectAt >= 0.12 then
        evalState.rectAt = now
        evalState.rectAP, evalState.rectASZ = boardRect()
    end
    local ap, asz = evalState.rectAP, evalState.rectASZ
    if not ap or not asz then
        hideEvalBar()
        return
    end
    ensureEvalDrawings()
    local E = evalObjs
    local dt = math.min(0.1, math.max(0, now - (evalState.lastFrame or now)))
    evalState.lastFrame = now
    local target = evalState.targetShare or 0.5
    local share = evalState.displayShare or 0.5
    local k = 1 - math.exp(-dt * 10)
    share = share + (target - share) * k
    if math.abs(share - target) < 0.0005 then share = target end
    evalState.displayShare = share
    local w = math.clamp(math.floor((tonumber(state.evalBarWidth) or 18) + 0.5), 12, 40)
    local h = asz.Y
    local gap = 8
    local x = ap.X - gap - w
    local onLeft = true
    if x < 8 then
        x = ap.X + asz.X + gap
        onLeft = false
    end
    local y = ap.Y
    local fillH = h * share
    local boundaryY = y + h - fillH
    dset(E.dark, "Position", Vector2.new(x, y))
    dset(E.dark, "Size", Vector2.new(w, h))
    dset(E.dark, "Visible", true)
    if fillH > 0.5 then
        dset(E.white, "Position", Vector2.new(x, boundaryY))
        dset(E.white, "Size", Vector2.new(w, fillH))
        dset(E.white, "Visible", true)
    else
        dset(E.white, "Visible", false)
    end
    -- Faint board-green zero tick at the halfway line.
    dset(E.tick, "Position", Vector2.new(x, y + h * 0.5 - 0.5))
    dset(E.tick, "Size", Vector2.new(w, 1))
    dset(E.tick, "Visible", true)
    dset(E.frame, "Position", Vector2.new(x, y))
    dset(E.frame, "Size", Vector2.new(w, h))
    dset(E.frame, "Visible", true)
    -- Floating score chip on the advantaged side: bottom for White, top for Black.
    local labelOn = state.evalBarNumber ~= false
    local text = evalState.label or "…"
    local glyphs = (text == "…") and 1 or #text
    local chipH = 17
    local chipW = math.clamp(math.ceil(11 + glyphs * 6.4), w + 8, 64)
    local whiteAdv = evalState.whiteAdv ~= false
    local chipY = whiteAdv and (y + h - 4 - chipH) or (y + 4)
    local chipX = x + w / 2 - chipW / 2
    if onLeft then
        local maxRight = ap.X - 2
        if chipX + chipW > maxRight then chipX = maxRight - chipW end
    end
    if whiteAdv then
        dset(E.chip, "Color", Color3.fromRGB(255, 255, 255))
        dset(E.chipRing, "Color", Color3.fromRGB(190, 184, 172))
        dset(E.chipRing, "Transparency", 0.35)
        dset(E.label, "Color", Color3.fromRGB(38, 36, 33))
    else
        dset(E.chip, "Color", Color3.fromRGB(38, 36, 33))
        dset(E.chipRing, "Color", Color3.fromRGB(112, 105, 94))
        dset(E.chipRing, "Transparency", 0.45)
        dset(E.label, "Color", Color3.fromRGB(255, 255, 255))
    end
    dset(E.chip, "Position", Vector2.new(chipX, chipY))
    dset(E.chip, "Size", Vector2.new(chipW, chipH))
    dset(E.chip, "Visible", labelOn)
    dset(E.chipRing, "Position", Vector2.new(chipX, chipY))
    dset(E.chipRing, "Size", Vector2.new(chipW, chipH))
    dset(E.chipRing, "Visible", labelOn)
    dset(E.label, "Visible", labelOn)
    if labelOn then
        dset(E.label, "Text", text)
        dset(E.label, "Position", Vector2.new(chipX + chipW / 2, chipY + chipH / 2))
    end
    evalObjs.visible = true
end

local evalRenderConn = RL_STATE.connect(RunService.RenderStepped, function()
    local ok = pcall(renderEvalBar)
    if not ok then hideEvalBar() end
end)


-- Stats + status -------------------------------------------------------------
local lastGameId = nil
local lastKey = nil
local hintWanted = false
local lastHintShownKey = nil

local function evalToText(res)
    if not res then return "—" end
    if type(res.mate) == "number" and res.mate ~= 0 then
        return string.format("mate %+d", res.mate)
    end
    if type(res.eval) == "number" then
        return string.format("%+.2f", res.eval)
    end
    return "—"
end

local lastStatusUpdate = 0
local lastStatusBody = nil

local function autoMatchSummary(now)
    if not state.autoMatch then
        return "Auto Match: OFF · " .. string.format("games %d", tonumber(state.matchGamesPlayed) or 0)
    end
    local parts = { "Auto Match: ON", "TC " .. tostring(state.matchTC) }
    local played = tonumber(state.matchGamesPlayed) or 0
    local maxGames = tonumber(state.matchMaxGames) or 0
    if maxGames > 0 then
        parts[#parts + 1] = string.format("games %d/%d", played, maxGames)
    else
        parts[#parts + 1] = string.format("games %d", played)
    end
    if autoMatch.searching then
        local qAge = now - (autoMatch.queuedAt or now)
        parts[#parts + 1] = string.format("SEARCHING %.0fs (%s)", qAge, tostring(autoMatch.lastEvent or "queued"))
    elseif autoMatch.foundAt and now - autoMatch.foundAt < 25 then
        parts[#parts + 1] = "MATCH FOUND — teleporting"
    else
        parts[#parts + 1] = tostring(autoMatch.lastEvent or "idle")
        if autoMatch.lastCancelReason then
            parts[#parts + 1] = "last reason: " .. tostring(autoMatch.lastCancelReason)
        end
    end
    return table.concat(parts, " · ")
end

local function buildStatus()
    local g = currentGame
    local now = os.clock()
    local lines = { "AltF5 · Play Chess! Stockfish suite" }
    if not g then
        lines[#lines + 1] = "Waiting for a live game…"
        lines[#lines + 1] = autoMatchSummary(now)
        lines[#lines + 1] = state.autoMatch and "Auto Match is ON: AltF5 queues automatically once the game UI is idle." or "Open Play and start a match, or turn Auto Match on. Auto Play picks it up on your turn."
        return table.concat(lines, "\n")
    end
    local colorText = "White"
    if Engine and g.you == Engine.BLACK then colorText = "Black" end
    local turnText
    if g.ended then
        turnText = "game over"
    elseif g.ourTurn then
        turnText = "YOUR turn"
    else
        turnText = "opponent's turn"
    end
    local fast = fastProfileFor(g)
    local modeText
    if fast then
        modeText = string.format("FAST MODE · %s (think ≤ %.2fs · depth ≤ %d · timeout %.1fs)", fast.name, fast.maxThink, fast.depthCap, fast.timeout)
    else
        modeText = "Standard pacing"
    end
    lines[#lines + 1] = string.format("Game %s · %s · you are %s · ply %d", g.ended and "ended" or "live", turnText, colorText, g.ply)
    lines[#lines + 1] = string.format("Mode: %s · Time: %s (%s)", modeText, tostring(g.tc or "—"), tostring(g.category or "—"))
    lines[#lines + 1] = string.format("Clock — You %s · Opponent %s · inc %.0fs", formatClock(g.meClock), formatClock(g.oppClock), tonumber(g.inc) or 0)
    lines[#lines + 1] = autoMatchSummary(now)
    local s = slot
    if s and s.key == g.key then
        local elapsed = os.clock() - s.requestedAt
        if s.result then
            local res = s.result
            lines[#lines + 1] = string.format("Best: %s (%s) · eval %s · depth %s · %s · %.2fs", tostring(res.san or "?"), tostring(res.uci), evalToText(res), tostring(res.depth or "—"), tostring(res.source or "?"), tonumber(res.latency) or 0)
            if type(res.line) == "string" and #res.line > 0 then
                lines[#lines + 1] = "Line: " .. res.line:sub(1, 96)
            end
        elseif s.primary.status == "pending" then
            lines[#lines + 1] = string.format("Stockfish thinking… target depth %d · %.2fs elapsed%s", s.depth, elapsed, s.fastName and (" · Fast " .. s.fastName) or "")
        elseif s.primary.status == "error" then
            lines[#lines + 1] = "Primary Stockfish failed: " .. tostring(s.primary.err or "?") .. " — trying fallbacks…"
        else
            lines[#lines + 1] = "Resolving engine move…"
        end
        lines[#lines + 1] = string.format("Plan: think %.2fs · elapsed %.2fs · target depth %d · timeout %.1fs · cloud %s · %s", s.planDelay, elapsed, s.depth, s.primaryTimeout or state.primaryTimeout, tostring(s.cloud.status), state.autoPlay and "Auto Play ON" or "Auto Play off")
    else
        lines[#lines + 1] = g.ourTurn and "Waiting for engine slot…" or "Engine idle — opponent is thinking."
    end
    if state.evalBar then
        local es = evalState
        if es.result then
            local res = es.result
            lines[#lines + 1] = string.format("Eval bar: %s (White POV) · best %s · depth %s · %s%s", evalToText(res), tostring(res.san or res.uci or "—"), tostring(res.depth or "—"), tostring(res.source or "?"), state.evalBarUnrestricted and " · unrestricted" or "")
        elseif es.status == "thinking" then
            lines[#lines + 1] = string.format("Eval bar: Stockfish evaluating… %.2fs", os.clock() - (es.requestedAt or os.clock()))
        else
            lines[#lines + 1] = "Eval bar: waiting for position…"
        end
    end
    local avg = stats.moves > 0 and (stats.totalResponse / stats.moves) or 0
    lines[#lines + 1] = string.format("Session: %d moves · %d hints · avg response %.2fs · last: %s", stats.moves, stats.hints, avg, tostring(stats.lastMove or "—"))
    lines[#lines + 1] = "FEN: " .. g.fen
    return table.concat(lines, "\n")
end

local function pushStatus(force)
    local now = os.clock()
    if not force and now - lastStatusUpdate < 0.2 then return end
    lastStatusUpdate = now
    local text = buildStatus()
    if text ~= lastStatusBody then
        lastStatusBody = text
        pcall(function() statusText:Set(text) end)
    end
end

requestHintNow = function()
    hintWanted = true
    local g = currentGame
    if g then
        resetEngine()
        lastKey = nil
    end
end

-- Auto Match ------------------------------------------------------------------
-- The game's quick-match pool is JoinQueue(timeControl) on the Queue remote. QueueEvent pushes
-- Searching / Wider / Connecting / Teleporting / Found / Cancelled. When a match is found the
-- game teleports to the match server, which destroys this VM, so a loader is queued through the
-- executor to re-run AltF5/main.luau after the teleport; settings are already on disk.
-- Teleport reload: prefer the live GitHub copy so a loadstring-only install stays current, and
-- fall back to the executor-local snapshot when GitHub cannot be reached. (Real's Drawing
-- Transparency is opacity-based: 0 invisible, 1 solid, handled in ensureEvalDrawings.)
local RELOAD_LOADER = [==[task.wait(0.4); local src = nil; local ok, res = pcall(function() return game:HttpGet("https://raw.githubusercontent.com/altzql8-hue/AltF5-Chess/main/altf5.lua") end); if ok and type(res) == "string" and #res > 5000 then src = res end; if not src then local okR, file = pcall(readfile, "AltF5/main.luau"); if okR and type(file) == "string" and #file > 0 then src = file end end; if type(src) == "string" and #src > 0 then local fn, err = loadstring(src, "=AltF5"); if fn then local ok2, e = pcall(fn); if not ok2 then warn("[AltF5] reload error: " .. tostring(e)) end end end]==]

local function armTeleportReload()
    if not state.autoReload then return false end
    if autoMatch.teleportArmed then return true end
    if type(queue_on_teleport) ~= "function" then return false end
    local ok = pcall(queue_on_teleport, RELOAD_LOADER)
    autoMatch.teleportArmed = ok
    return ok
end

disarmTeleportReload = function()
    if autoMatch.teleportArmed then
        autoMatch.teleportArmed = false
        if type(clear_teleport_queue) == "function" then
            pcall(clear_teleport_queue)
        end
    end
end

local queueHooked = false
local queueConn = nil

local function notifyMatchEvent(text)
    if state.notifyMatch then notify(BRAND, text, 3) end
end

local function onQueueEvent(kind, data)
    kind = tostring(kind)
    local now = os.clock()
    local reason = type(data) == "table" and data.reason or nil
    autoMatch.lastEventAt = now
    if kind == "Searching" then
        autoMatch.searching = true
        autoMatch.foundAt = nil
        if not autoMatch.queuedAt then autoMatch.queuedAt = now end
        if type(data) == "table" and type(data.tc) == "string" then autoMatch.tc = data.tc end
        autoMatch.lastEvent = "Searching " .. tostring(autoMatch.tc or state.matchTC)
    elseif kind == "Wider" then
        autoMatch.searching = true
        autoMatch.lastEvent = "Searching all servers"
    elseif kind == "Connecting" then
        autoMatch.searching = true
        autoMatch.lastEvent = "Opponent found · connecting"
    elseif kind == "Teleporting" then
        autoMatch.searching = true
        autoMatch.lastEvent = "Teleporting to match"
    elseif kind == "Found" then
        autoMatch.searching = false
        autoMatch.foundAt = now
        autoMatch.lastEvent = "Match found — teleporting"
        notifyMatchEvent("Match found! Teleporting into the game…")
    elseif kind == "Cancelled" then
        autoMatch.searching = false
        autoMatch.queuedAt = nil
        autoMatch.cancelCooldownUntil = now + 8
        autoMatch.lastCancelReason = reason and tostring(reason):sub(1, 60) or nil
        autoMatch.lastEvent = "Cancelled" .. (autoMatch.lastCancelReason and (" · " .. autoMatch.lastCancelReason) or "")
        notifyMatchEvent("Queue cancelled" .. (autoMatch.lastCancelReason and (": " .. autoMatch.lastCancelReason) or "."))
    else
        autoMatch.lastEvent = kind .. (reason and (" · " .. tostring(reason)) or "")
    end
end

local function ensureQueueHook()
    if queueHooked then return end
    if not (Net and type(Net.on) == "function") then return end
    queueHooked = true
    local ok, conn = pcall(function() return Net.on("QueueEvent", onQueueEvent) end)
    if ok then
        queueConn = conn
    else
        queueHooked = false
    end
end

queueNow = function(manual)
    refreshModules()
    ensureQueueHook()
    if not Net or type(Net.fire) ~= "function" then return false, "Net module unavailable" end
    if GameController and type(GameController.isLive) == "function" then
        local okLive, live = pcall(GameController.isLive)
        if okLive and live then return false, "a game is already live" end
    end
    local now = os.clock()
    if autoMatch.searching and not manual then return false, "already searching" end
    if autoMatch.searching and manual and now - (autoMatch.queuedAt or 0) < 2 then return false, "already searching" end
    if manual then
        if autoMatch.searching then pcall(Net.fire, "LeaveQueue") end
        autoMatch.manualHoldUntil = nil
        autoMatch.retryAt = nil
        autoMatch.cancelCooldownUntil = nil
        autoMatch.foundAt = nil
        autoMatch.searching = false
    end
    armTeleportReload()
    local okFire, fired = pcall(Net.fire, "JoinQueue", state.matchTC)
    if okFire and fired then
        autoMatch.searching = true
        autoMatch.queuedAt = now
        autoMatch.lastEventAt = now
        autoMatch.tc = state.matchTC
        autoMatch.lastEvent = "JoinQueue sent · " .. tostring(state.matchTC)
        autoMatch.lastCancelReason = nil
        return true
    end
    autoMatch.lastEvent = "JoinQueue rejected or throttled"
    return false, "JoinQueue rejected or throttled"
end

leaveQueue = function()
    refreshModules()
    autoMatch.searching = false
    autoMatch.queuedAt = nil
    autoMatch.foundAt = nil
    autoMatch.lastEvent = "Left queue"
    if Net and type(Net.fire) == "function" then
        pcall(Net.fire, "LeaveQueue")
    end
    disarmTeleportReload()
end

panicStop = function()
    state.autoPlay = false
    state.autoMatch = false
    if ui.autoPlay then pcall(function() ui.autoPlay:Set(false, true) end) end
    if ui.autoMatch then pcall(function() ui.autoMatch:Set(false, true) end) end
    leaveQueue()
    clearHint()
    saveConfig(true)
    notify(BRAND, "PANIC STOP — Auto Play off, Auto Match off, queue cleared, hint hidden.", 4)
end

local function autoMatchTick(now, g)
    refreshModules()
    ensureQueueHook()
    if not (Net and GameController) then return end
    local live = g ~= nil and g.live and not g.ended
    if live then
        if autoMatch.searching or autoMatch.teleportArmed then
            -- A queue fired while the post-teleport board was still loading: cancel it.
            if autoMatch.searching and Net and type(Net.fire) == "function" then
                pcall(Net.fire, "LeaveQueue")
            end
            if autoMatch.teleportArmed then disarmTeleportReload() end
        end
        autoMatch.searching = false
        autoMatch.foundAt = nil
        autoMatch.idleSince = nil
        autoMatch.queuedAt = nil
        autoMatch.lastCancelReason = nil
        autoMatch.lastEvent = "In game — queues next"
        if g.gameId ~= autoMatch.lastLiveId then
            autoMatch.lastLiveId = g.gameId
            if state.autoMatch then
                state.matchGamesPlayed = (tonumber(state.matchGamesPlayed) or 0) + 1
                saveConfig()
                notifyMatchEvent(string.format("Game #%d started (%s, you are %s). Auto Play %s.", state.matchGamesPlayed, tostring(g.tc or "?"), (g.you == 8) and "Black" or "White", state.autoPlay and "ON" or "off"))
            end
        end
        return
    end
    autoMatch.lastLiveId = nil
    if not state.autoMatch then return end
    if now - (autoMatch.loadedAt or now) < 4 + math.max(0, tonumber(state.matchDelay) or 1.5) then return end
    if autoMatch.manualHoldUntil and now < autoMatch.manualHoldUntil then return end
    local played = tonumber(state.matchGamesPlayed) or 0
    local maxGames = tonumber(state.matchMaxGames) or 0
    if maxGames > 0 and played >= maxGames then
        state.autoMatch = false
        if ui.autoMatch then pcall(function() ui.autoMatch:Set(false, true) end) end
        leaveQueue()
        saveConfig(true)
        notify(BRAND, string.format("Auto Match finished: %d/%d games played. Auto Play stays ready.", played, maxGames), 5)
        return
    end
    if autoMatch.foundAt and now - autoMatch.foundAt < 25 then return end
    if not autoMatch.idleSince then autoMatch.idleSince = now end
    if autoMatch.searching then
        local qAge = now - (autoMatch.queuedAt or now)
        local eventAge = now - (autoMatch.lastEventAt or autoMatch.queuedAt or now)
        if qAge > 120 then
            autoMatch.searching = false
            autoMatch.queuedAt = nil
            if Net and type(Net.fire) == "function" then pcall(Net.fire, "LeaveQueue") end
            autoMatch.retryAt = now + 2
            autoMatch.lastEvent = "Queue stale — retrying"
        elseif eventAge > 30 and qAge > 30 then
            armTeleportReload()
            local okFire, fired = pcall(Net.fire, "JoinQueue", state.matchTC)
            if okFire and fired then
                autoMatch.queuedAt = now
                autoMatch.lastEventAt = now
                autoMatch.lastEvent = "Re-queued " .. tostring(state.matchTC)
            end
        end
        return
    end
    if autoMatch.retryAt and now < autoMatch.retryAt then return end
    if autoMatch.cancelCooldownUntil and now < autoMatch.cancelCooldownUntil then return end
    local delay = math.max(0, tonumber(state.matchDelay) or 1.5)
    if now - autoMatch.idleSince >= delay then
        queueNow(false)
    end
end

applyStateToUI = function()
    local function set(el, v)
        if el and type(el.Set) == "function" then pcall(el.Set, el, v, true) end
    end
    set(ui.autoPlay, state.autoPlay)
    set(ui.autoHint, state.autoHint)
    set(ui.showArrow, state.showArrow)
    set(ui.showArrowLook, state.showArrow)
    set(ui.arrowColorMode, state.arrowColorMode)
    set(ui.arrowOpacity, state.arrowOpacity)
    set(ui.evalBar, state.evalBar)
    set(ui.evalBarUnrestricted, state.evalBarUnrestricted)
    set(ui.evalBarDepth, state.evalBarDepth)
    set(ui.evalBarWidth, state.evalBarWidth)
    set(ui.evalBarNumber, state.evalBarNumber)
    set(ui.strength, state.strength)
    set(ui.maxDepth, state.maxDepth)
    set(ui.blunderChance, state.blunderChance)
    set(ui.cloudBoost, state.cloudBoost)
    set(ui.timeAware, state.timeAware)
    set(ui.minThink, state.minThink)
    set(ui.maxThink, state.maxThink)
    set(ui.lowTime, state.lowTime)
    set(ui.fallbackAfter, state.fallbackAfter)
    set(ui.primaryTimeout, state.primaryTimeout)
    set(ui.localFallbackAfter, state.localFallbackAfter)
    set(ui.fastMode, state.fastMode)
    set(ui.fastCloudFirst, state.fastCloudFirst)
    set(ui.fastBulletThink, state.fastBulletThink)
    set(ui.fastBlitzThink, state.fastBlitzThink)
    set(ui.fastBulletDepth, state.fastBulletDepth)
    set(ui.fastBlitzDepth, state.fastBlitzDepth)
    set(ui.autoMatch, state.autoMatch)
    set(ui.matchTC, state.matchTC)
    set(ui.matchDelay, state.matchDelay)
    set(ui.matchMaxGames, state.matchMaxGames)
    set(ui.autoReload, state.autoReload)
    set(ui.notifyMoves, state.notifyMoves)
    set(ui.notifyMatch, state.notifyMatch)
    set(ui.autoSave, state.autoSave)
    lastStatusBody = nil
end

-- Main loop ------------------------------------------------------------------
local running = true
local lastTick = 0

local function alive()
    if not running then return false end
    local ok, res = pcall(RL_STATE.alive)
    if ok then return res ~= false end
    return true
end

local function tick()
    local now = os.clock()
    local g = readGame()
    currentGame = g
    pcall(autoMatchTick, now, g)
    pcall(evalBarTick, g)
    if not g then
        clearHint()
        pushStatus()
        return
    end
    if g.gameId ~= lastGameId then
        lastGameId = g.gameId
        hintWanted = false
        lastHintShownKey = nil
        resetEngine()
        lastKey = nil
    end
    local needEngine = (g.ourTurn and (state.autoPlay or state.autoHint)) or hintWanted
    if g.key ~= lastKey then
        lastKey = g.key
        hintWanted = false
        resetEngine()
        if needEngine and g.live and not g.ended then
            startSlot(g)
        end
    elseif needEngine and not slot and g.live and not g.ended then
        startSlot(g)
    end
    if slot and slot.key == g.key then
        tickSlot(now)
        if state.autoPlay and g.ourTurn and not g.ended and not slot.played then
            local elapsed = now - slot.requestedAt
            local chosen = nil
            if slot.result then
                if not slot.blunderRolled then
                    slot.blunderRolled = true
                    slot.blunder = state.blunderChance > 0 and (math.random() * 100 < state.blunderChance)
                end
                if slot.blunder then
                    chosen = randomLegalMove(slot.posClone)
                end
                if not chosen then chosen = slot.result end
            else
                local rescueAfter
                if slot.fast then
                    rescueAfter = slot.fast.rescue
                elseif slot.timeCritical then
                    rescueAfter = 0.7
                else
                    rescueAfter = math.min(state.localFallbackAfter, math.max(0.6, (slot.rem or 600) * 0.12))
                end
                if slot.rescueResult then
                    chosen = slot.rescueResult
                elseif elapsed >= rescueAfter and not slot.rescuing then
                    -- Local rescue runs in its own slice-yielding thread; the main tick loop keeps
                    -- servicing the board, arrow and status while it searches.
                    local s = slot
                    s.rescuing = true
                    task.spawn(function()
                        local res = pickLocalMove(s.posClone, {
                            budget = s.fast and 0.10 or 0.14,
                            maxDepth = 4,
                            yieldEvery = 0.008,
                            shouldStop = function()
                                return slot ~= s or s.played or s.result ~= nil
                            end,
                        })
                        if slot == s and not s.played and not s.result and res then
                            s.rescueResult = res
                        end
                        if slot == s then s.rescuing = false end
                    end)
                end
            end
            if chosen and elapsed >= slot.planDelay then
                local okPlay, resOrErr = playMove(chosen.uci, chosen.san, chosen.mv)
                slot.played = true
                if okPlay then
                    stats.moves += 1
                    stats.totalResponse += elapsed
                    stats.lastResponse = elapsed
                    stats.lastMove = string.format("%s (%s)", tostring(chosen.san or chosen.uci), tostring(chosen.source or "?"))
                    stats.lastSource = chosen.source
                    if state.notifyMoves then
                        notify(BRAND .. " · Move played", string.format("%s · %s · %.2fs%s", tostring(chosen.san or chosen.uci), tostring(chosen.source or "?"), elapsed, slot.fastName and (" · Fast " .. slot.fastName) or ""), 3)
                    end
                else
                    stats.lastMove = "error: " .. tostring(resOrErr)
                end
            end
        end
    end
    -- Arrow visibility: show for auto hints on our turn or a manual hint request.
    local showNow = false
    local arrowUci = nil
    if slot and slot.key == g.key and slot.result then
        if hintWanted or (g.ourTurn and state.autoHint) then
            showNow = true
            arrowUci = slot.result.uci
        end
    end
    if showNow and state.showArrow then
        showArrow(arrowUci, slot.result)
        if lastHintShownKey ~= g.key .. "|" .. tostring(arrowUci) then
            lastHintShownKey = g.key .. "|" .. tostring(arrowUci)
            stats.hints += 1
        end
    else
        clearHint()
    end
    pushStatus()
end

local loopThread = task.spawn(function()
    refreshModules()
    while alive() do
        local ok, err = pcall(tick)
        if not ok then
            lastStatusBody = nil
            pcall(function() statusText:Set("Tick error: " .. tostring(err)) end)
        end
        task.wait(0.08)
    end
end)

-- Teardown -------------------------------------------------------------------
local function teardown()
    running = false
    state.autoPlay = false
    generation += 1
    slot = nil
    disarmTeleportReload()
    evalState.generation += 1
    if evalRenderConn then pcall(function() evalRenderConn:Disconnect() end) end
    destroyEvalBar()
    if queueConn and type(queueConn.Disconnect) == "function" then
        pcall(queueConn.Disconnect, queueConn)
    end
    queueHooked = false
    queueConn = nil
    clearHint()
    pcall(function() window:Unload() end)
    for _, key in ipairs({ "__AltF5", "__PlayChess" }) do
        local api = getgenv()[key]
        if type(api) == "table" and api.window == window then
            getgenv()[key] = nil
        end
    end
end

RL_STATE.onCleanup(teardown)

window:Navigate(mainTab)
local api = {
    brand = BRAND,
    state = state,
    stats = stats,
    window = window,
    rayfield = Rayfield,
    running = alive,
    getGame = readGame,
    getSlot = function() return slot end,
    requestHint = requestHintNow,
    playUci = playMove,
    queueNow = queueNow,
    leaveQueue = leaveQueue,
    panicStop = panicStop,
    saveConfig = saveConfig,
    loadConfig = loadConfigFromDisk,
    applyConfig = applyStateToUI,
    autoMatch = autoMatch,
    fastProfile = fastProfileFor,
    debug = {
        refreshModules = refreshModules,
        queryStockfish = queryStockfish,
        queryCloud = queryCloud,
        queryChessDB = queryChessDB,
        queryChessDBScore = queryChessDBScore,
        httpGet = httpGet,
        evalCache = function() return evalCache end,
        legalMap = legalMap,
        pickLocalMove = pickLocalMove,
        hasOnLocalMove = function() return type(onLocalMove) == "function" end,
        depthForStrength = depthForStrength,
        effectiveDepth = effectiveDepth,
        planThinkTime = planThinkTime,
        latencyAvg = latencyAvg,
        hintFrame = function() return hintFrame end,
        hintBindings = hintBindings,
        evalState = evalState,
        evalObjs = evalObjs,
        evalShareFor = evalShareFor,
        evalLabelFor = evalLabelFor,
        startEval = startEval,
        armTeleportReload = armTeleportReload,
        disarmTeleportReload = disarmTeleportReload,
        ui = ui,
    },
}
getgenv().__AltF5 = api
getgenv().__PlayChess = api

local bootParts = {}
bootParts[#bootParts + 1] = state.autoPlay and "Auto Play ON" or "Auto Play off"
bootParts[#bootParts + 1] = state.fastMode and "Fast Mode ON" or "Fast Mode off"
bootParts[#bootParts + 1] = state.autoMatch and ("Auto Match " .. tostring(state.matchTC)) or "Auto Match off"
bootParts[#bootParts + 1] = configLoaded and "settings restored" or "defaults loaded"
notify(BRAND .. " armed", table.concat(bootParts, " · ") .. " · config AltF5/settings.json", 5)