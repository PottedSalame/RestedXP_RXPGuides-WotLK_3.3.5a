local _, addon = ...

local _G = _G
local format = string.format
local time = _G.time
local tinsert = table.insert
local L = addon.locale.Get
local SCHEMA_VERSION = 3
local BACKUP_PREFIX = "RXPBACKUP1"
local MAX_BACKUP_SIZE = 16 * 1024 * 1024

addon.roadmap = addon.roadmap or {}
addon.guideState = addon.guideState or {}
local roadmap = addon.roadmap
local guideState = addon.guideState

local moduleSettingKeys = {
    ["communications"] = {"enableGroupQuests", "shareQuests"},
    ["targeting"] = {"enableTargeting", "hideTargetingFrame"},
    ["talents"] = {"enableTalentGuides"},
    ["leveling tracker"] = {"enableTracker"},
    ["tips"] = {"enableTips"},
    ["vendor treasures"] = {"enableVendorTreasure", "vendorTreasurePinScale"},
    ["item upgrades"] = {"enableItemUpgrades", "itemUpgradeSpec",
                           "itemUpgradeSpecManual"},
    ["party synchronization"] = {"partyGuideSync", "partyGuideWait"},
    ["accessibility"] = {"colorBlindMode"},
    ["route preflight"] = {"enableRoutePreflight", "preflightLookahead",
                             "enableXPShortfallPredictor", "enableItemReservations",
                             "reservationLookahead", "stuckWatchdogTimeout"},
    ["hunter pet assistant"] = {"enablePetAssistant"},
    ["performance inspector"] = {"enableAdaptivePerformance",
                                    "adaptivePerformanceFPSThreshold"},
    ["xp assistant"] = {"showXPRemaining", "enableMobXPEstimator",
                           "adaptiveMobXP", "xpEstimatorShowStockXP",
                           "xpEstimatorShowKills", "xpEstimatorShowAdaptive",
                           "xpEstimatorShowAdaptiveKills",
                           "xpEstimatorShowRested"},
    ["speedrunning suite"] = {"enableSpeedrunSuite", "enableSpeedrunCoach",
        "enableSpeedrunGrind", "enableSpeedrunPitStop", "enableSpeedrunRoute",
        "enableSpeedrunDeathwarp", "enableSpeedrunPractice",
        "enableSpeedrunAudio", "enableSpeedrunRules", "speedrunDisplayClock",
        "speedrunComparison", "speedrunPaceThreshold", "speedrunGrindLookahead",
        "speedrunPitStopLookahead", "speedrunRuleset", "speedrunCustomRules",
        "speedrunAudioMuteCombat", "speedrunAudioLeadSteps",
        "speedrunAudioCategories"}
}

local function CopySafe(value, depth, seen)
    local valueType = type(value)
    if valueType == "nil" or valueType == "boolean" or
        valueType == "number" or valueType == "string" then
        return value
    end
    if valueType ~= "table" or depth > 12 then return nil end
    seen = seen or {}
    if seen[value] then return nil end
    seen[value] = true
    local result = {}
    for key, child in pairs(value) do
        local keyType = type(key)
        if keyType == "string" or keyType == "number" then
            local copied = CopySafe(child, depth + 1, seen)
            if copied ~= nil then result[key] = copied end
        end
    end
    seen[value] = nil
    return result
end

local function ValidateTree(value, depth, count)
    local valueType = type(value)
    if valueType == "string" then
        return #value <= 65535, count + 1
    elseif valueType == "number" then
        return value == value and value > -math.huge and value < math.huge,
               count + 1
    elseif valueType == "boolean" or valueType == "nil" then
        return true, count + 1
    elseif valueType ~= "table" or depth > 12 then
        return false, count
    end
    for key, child in pairs(value) do
        if type(key) ~= "string" and type(key) ~= "number" then
            return false, count
        end
        count = count + 1
        if count > 750000 then return false, count end
        local valid
        valid, count = ValidateTree(child, depth + 1, count)
        if not valid then return false, count end
    end
    return true, count
end

local function ValidateBackupPayload(payload)
    if type(payload) ~= "table" or
        (payload.schema ~= 1 and payload.schema ~= 2 and payload.schema ~= 3) or
        type(payload.settings) ~= "table" or
        type(payload.character) ~= "table" or
        type(payload.favorites) ~= "table" then return false end
    local rootFields = {
        schema = true, addon = true, created = true, settings = true,
        character = true, favorites = true, levelingArchives = true,
        speedrun = true
    }
    for key in pairs(payload) do if not rootFields[key] then return false end end
    local characterFields = {
        guideProgress = true, recentGuides = true, currentGuideGroup = true,
        currentGuideName = true, currentStep = true, currentStepId = true,
        stepSkip = true, completedWaypoints = true, discardPile = true,
        manualJunkOverrides = true, activeTalentGuide = true,
        levelingArchiveRunId = true, speedrunSession = true
    }
    for key in pairs(payload.character) do
        if not characterFields[key] then return false end
    end
    for _, key in ipairs({"guideProgress", "recentGuides", "stepSkip",
                           "completedWaypoints", "discardPile",
                           "manualJunkOverrides"}) do
        if payload.character[key] ~= nil and
            type(payload.character[key]) ~= "table" then return false end
    end
    if payload.character.currentStep ~= nil and
        type(payload.character.currentStep) ~= "number" then return false end
    if payload.character.currentStepId ~= nil and
        type(payload.character.currentStepId) ~= "number" and
        type(payload.character.currentStepId) ~= "string" then return false end
    for _, checkpoint in pairs(payload.character.guideProgress or {}) do
        if type(checkpoint) ~= "table" or type(checkpoint.group) ~= "string" or
            type(checkpoint.name) ~= "string" or
            (checkpoint.step ~= nil and type(checkpoint.step) ~= "number") then
            return false
        end
        if checkpoint.progress ~= nil and
            (not addon.guideState.ValidateFlags or
                not addon.guideState:ValidateFlags(checkpoint.progress)) then return false end
    end
    if payload.character.levelingArchiveRunId ~= nil and
        type(payload.character.levelingArchiveRunId) ~= "number" then return false end
    if payload.character.speedrunSession ~= nil and
        type(payload.character.speedrunSession) ~= "table" then return false end
    if payload.speedrun ~= nil and type(payload.speedrun) ~= "table" then return false end
    if payload.levelingArchives ~= nil then
        if type(payload.levelingArchives) ~= "table" or
            type(payload.levelingArchives.runs) ~= "table" then return false end
        local archiveFields = {nextId = true, runs = true}
        for key in pairs(payload.levelingArchives) do
            if not archiveFields[key] then return false end
        end
        local runFields = {id = true, class = true, race = true, faction = true,
            xpRate = true, startLevel = true, endLevel = true, startedAt = true,
            updatedAt = true, finishedAt = true, levels = true, route = true,
            finished = true, pinned = true, totalDuration = true,
            currentLevelElapsed = true}
        runFields.timingVersion = true
        runFields.segments = true
        runFields.deviations = true
        runFields.speedrunFingerprint = true
        runFields.speedrunRuleset = true
        runFields.speedrunWallStartedAt = true
        runFields.speedrunActiveDuration = true
        runFields.speedrunWallDuration = true
        runFields.segmentSummaryOnly = true
        runFields.timeLossReport = true
        runFields.speedrunRouteFingerprint = true
        runFields.speedrunIntegrityFingerprint = true
        for id, run in pairs(payload.levelingArchives.runs) do
            if type(id) ~= "number" or type(run) ~= "table" then return false end
            for key in pairs(run) do if not runFields[key] then return false end end
            if type(run.levels) ~= "table" or type(run.route) ~= "table" or
                type(run.class) ~= "string" or type(run.race) ~= "string" then
                return false
            end
        end
    end
    return true
end

local function GuideKey(guide)
    if type(guide) ~= "table" or guide.empty then return end
    return guide.key or addon.BuildGuideKey(guide)
end

function roadmap:InitializeSavedData()
    RXPData.featureSchemaVersion = tonumber(RXPData.featureSchemaVersion) or 0
    RXPData.guideHub = type(RXPData.guideHub) == "table" and
                           RXPData.guideHub or {}
    RXPData.guideHub.favorites =
        type(RXPData.guideHub.favorites) == "table" and
            RXPData.guideHub.favorites or {}
    RXPCData.guideProgress = type(RXPCData.guideProgress) == "table" and
                                RXPCData.guideProgress or {}
    RXPCData.recentGuides = type(RXPCData.recentGuides) == "table" and
                               RXPCData.recentGuides or {}
    RXPData.safeMode = type(RXPData.safeMode) == "table" and
                           RXPData.safeMode or {modules = {}}
    RXPData.safeMode.modules = type(RXPData.safeMode.modules) == "table" and
                                   RXPData.safeMode.modules or {}
    RXPData.diagnosticState = type(RXPData.diagnosticState) == "table" and
                                  RXPData.diagnosticState or {}
    RXPData.seenQuests = type(RXPData.seenQuests) == "table" and
                             RXPData.seenQuests or {}
    RXPData.compatibilityPacks =
        type(RXPData.compatibilityPacks) == "table" and
            RXPData.compatibilityPacks or {}
    RXPData.questXPObservations =
        type(RXPData.questXPObservations) == "table" and
            RXPData.questXPObservations or {}
    RXPData.levelingArchives =
        type(RXPData.levelingArchives) == "table" and
            RXPData.levelingArchives or {nextId = 1, runs = {}}
    RXPData.speedrun = type(RXPData.speedrun) == "table" and RXPData.speedrun or {}
    RXPData.speedrun.practice = type(RXPData.speedrun.practice) == "table" and
                                    RXPData.speedrun.practice or
                                    {definitions = {}, attempts = {}}
    RXPData.speedrun.practice.definitions =
        type(RXPData.speedrun.practice.definitions) == "table" and
            RXPData.speedrun.practice.definitions or {}
    RXPData.speedrun.practice.attempts =
        type(RXPData.speedrun.practice.attempts) == "table" and
            RXPData.speedrun.practice.attempts or {}
    RXPData.speedrun.branchObservations =
        type(RXPData.speedrun.branchObservations) == "table" and
            RXPData.speedrun.branchObservations or {}
    RXPData.speedrun.rulesets = type(RXPData.speedrun.rulesets) == "table" and
                                    RXPData.speedrun.rulesets or {}
    RXPCData.speedrunSession = type(RXPCData.speedrunSession) == "table" and
                                   RXPCData.speedrunSession or {}

    -- Seed the sparse checkpoint store from the legacy active-guide fields.
    if RXPData.featureSchemaVersion < 1 and
        type(RXPCData.currentGuideGroup) == "string" and
        RXPCData.currentGuideGroup ~= "" and
        type(RXPCData.currentGuideName) == "string" and
        RXPCData.currentGuideName ~= "" then
        local key = addon.BuildGuideKey(RXPCData.currentGuideGroup, "",
                                        RXPCData.currentGuideName)
        RXPCData.guideProgress[key] = {
            group = RXPCData.currentGuideGroup,
            name = RXPCData.currentGuideName,
            step = tonumber(RXPCData.currentStep) or 1,
            stepId = RXPCData.currentStepId,
            stepSkip = CopySafe(RXPCData.stepSkip or {}, 0),
            completedWaypoints = CopySafe(RXPCData.completedWaypoints or {}, 0),
            lastOpened = time()
        }
    end
    if RXPData.featureSchemaVersion < SCHEMA_VERSION then
        RXPData.featureSchemaVersion = SCHEMA_VERSION
    end
end

local function ErrorFingerprint(errorText)
    errorText = tostring(errorText or L("Unknown error"))
    errorText = errorText:gsub("Interface[/\\].-AddOns[/\\]", "AddOns/")
    errorText = errorText:gsub(":%d+:", ":#:")
    return errorText:sub(1, 500)
end

function roadmap:RunOptional(name, callback, resetCallback)
    local modules = RXPData.safeMode.modules
    local state = type(modules[name]) == "table" and modules[name] or {}
    modules[name] = state
    self.optionalCallbacks = self.optionalCallbacks or {}
    self.optionalCallbacks[name] = {run = callback, reset = resetCallback}
    if state.disabled then return false, "disabled by safe mode" end
    local ok, result = pcall(callback)
    if ok then
        state.failures = 0
        state.fingerprint = nil
        state.lastError = nil
        return true, result
    end
    local fingerprint = ErrorFingerprint(result)
    if state.fingerprint == fingerprint then
        state.failures = (tonumber(state.failures) or 0) + 1
    else
        state.fingerprint = fingerprint
        state.failures = 1
    end
    state.lastError = tostring(result):sub(1, 2000)
    state.lastFailure = time()
    if state.failures >= 2 then state.disabled = true end
    if _G.geterrorhandler then _G.geterrorhandler()(result) end
    return false, result
end

function roadmap:RetryOptional(name, reset)
    local callbacks = self.optionalCallbacks and self.optionalCallbacks[name]
    local state = RXPData.safeMode.modules[name]
    if not callbacks or not state then return end
    if reset then
        if callbacks.reset then
            pcall(callbacks.reset)
        else
            local defaults = addon.settings and addon.settings.defaults and
                                 addon.settings.defaults.profile
            local profile = addon.settings and addon.settings.profile
            for _, key in ipairs(moduleSettingKeys[name] or {}) do
                if profile then
                    profile[key] = defaults and CopySafe(defaults[key], 0) or nil
                end
            end
        end
    end
    state.disabled = nil
    state.failures = 0
    state.fingerprint = nil
    local ok = self:RunOptional(name, callbacks.run, callbacks.reset)
    if ok and self.safeModeFrame then self.safeModeFrame:Hide() end
end

function roadmap:BuildSafeModeReport()
    local lines = {"RXPGuides safe-mode report", "Addon: " ..
                       tostring(addon.release), "Client: " ..
                       tostring(select(1, GetBuildInfo())), ""}
    for name, state in pairs(RXPData.safeMode.modules or {}) do
        if state.disabled or (state.failures or 0) > 0 then
            table.insert(lines, format("%s: failures=%d disabled=%s", name,
                tonumber(state.failures) or 0, tostring(state.disabled == true)))
            if state.lastError then table.insert(lines, state.lastError) end
        end
    end
    return table.concat(lines, "\n")
end

function roadmap:ShowSafeModeRecovery()
    local failedName
    for name, state in pairs(RXPData.safeMode.modules or {}) do
        if state.disabled then failedName = name break end
    end
    if not failedName then return end
    if self.safeModeFrame then
        self.safeModeFrame.failedName = failedName
        self.safeModeFrame:Show()
        return
    end
    local frame = CreateFrame("Frame", "RXPSafeModeRecovery", UIParent)
    frame:SetSize(470, 190)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetBackdrop({bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                       edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                       tile = true, tileSize = 32, edgeSize = 32,
                       insets = {left = 8, right = 8, top = 8, bottom = 8}})
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -18)
    title:SetText(L("RXPGuides Safe Mode"))
    frame.message = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.message:SetPoint("TOPLEFT", 24, -50)
    frame.message:SetPoint("TOPRIGHT", -24, -50)
    frame.message:SetJustifyH("LEFT")
    frame.message:SetText(L("An optional feature failed repeatedly. The guide window remains available."))
    local function Button(text, x, callback)
        local button = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        button:SetSize(100, 24)
        button:SetPoint("BOTTOMLEFT", x, 24)
        button:SetText(text)
        if addon.locale and addon.locale.AttachStatusTooltip then
            addon.locale.AttachStatusTooltip(button, text)
        end
        button:SetScript("OnClick", callback)
    end
    Button(L("Retry Once"), 22, function()
        roadmap:RetryOptional(frame.failedName, false)
    end)
    Button(L("Keep Disabled"), 132, function() frame:Hide() end)
    Button(L("Reset Settings"), 242, function()
        roadmap:RetryOptional(frame.failedName, true)
    end)
    Button(L("Copy Report"), 352, function()
        addon.comms.OpenBrandedExport(L("Safe-mode report"),
            L("Copy this sanitized report."), roadmap:BuildSafeModeReport(), 620,
            360)
    end)
    frame:SetScript("OnShow", function(self)
        local state = RXPData.safeMode.modules[self.failedName]
        self.message:SetText(format(
            L("The optional '%s' subsystem failed repeatedly and was disabled.\n%s"),
            tostring(self.failedName), tostring(state and state.lastError or "")))
    end)
    frame.failedName = failedName
    self.safeModeFrame = frame
    table.insert(_G.UISpecialFrames, "RXPSafeModeRecovery")
end

function guideState:SaveCurrent()
    local guide = addon.currentGuide
    local key = GuideKey(guide)
    if not key or not RXPCData or type(RXPCData.guideProgress) ~= "table" then
        return
    end
    local step = tonumber(RXPCData.currentStep) or 1
    if not guide.steps or step < 1 or step > #guide.steps then step = 1 end
    local stepData = guide.steps and guide.steps[step]
    local previous = RXPCData.guideProgress[key]
    RXPCData.guideProgress[key] = {
        group = guide.group,
        subgroup = guide.subgroup,
        name = guide.name,
        step = step,
        stepId = stepData and stepData.stepId or RXPCData.currentStepId,
        stepSkip = CopySafe(RXPCData.stepSkip or {}, 0),
        completedWaypoints = CopySafe(RXPCData.completedWaypoints or {}, 0),
        lastOpened = time()
    }
    RXPCData.guideProgress[key].progress = self:CaptureFlags(guide,
        type(previous) == "table" and previous.progress)
end

function guideState:Get(guide)
    local key = GuideKey(guide)
    -- A same-key imported route may have a completely different step layout.
    -- Do not apply its numeric/line-derived checkpoint to the bundled route;
    -- start the maintained guide coherently once, then save a fresh checkpoint.
    if key and addon.bundledGuideReplacements and
        addon.bundledGuideReplacements[key] then
        return nil, key
    end
    local progress = key and RXPCData.guideProgress
    local checkpoint = progress and progress[key]
    if type(checkpoint) == "table" then return checkpoint, key end

    -- Schema-0 saves did not retain the subgroup. Find that one legacy entry
    -- by its stable group/name pair, then move it to the current key. This is
    -- deliberately lazy so loading the save never requires parsing every guide.
    if progress and guide then
        for oldKey, candidate in pairs(progress) do
            if type(candidate) == "table" and candidate.group == guide.group and
                candidate.name == guide.name then
                progress[key] = candidate
                if oldKey ~= key then progress[oldKey] = nil end
                candidate.subgroup = guide.subgroup
                return candidate, key
            end
        end
    end
    return nil, key
end

function guideState:Apply(guide, restart)
    local checkpoint = not restart and self:Get(guide)
    if checkpoint then
        RXPCData.currentStep = tonumber(checkpoint.step) or 1
        RXPCData.currentStepId = checkpoint.stepId
        RXPCData.stepSkip = CopySafe(checkpoint.stepSkip or {}, 0)
        RXPCData.completedWaypoints =
            CopySafe(checkpoint.completedWaypoints or {}, 0)
    else
        RXPCData.currentStep = 1
        RXPCData.currentStepId = nil
        RXPCData.stepSkip = {}
        RXPCData.completedWaypoints = {}
    end
    RXPCData.currentGuideGroup = guide.group
    RXPCData.currentGuideName = guide.name
    return checkpoint ~= nil
end

function guideState:Load(guide, restart, source, onLoaded, canLoad)
    if addon.hardcoreGuides and addon.hardcoreGuides.CancelPendingSelection then
        addon.hardcoreGuides:CancelPendingSelection()
    end
    if type(guide) ~= "table" or guide.empty then return end
    if guide.disabled or guide.internal or
        (addon.IsGuideActive and not addon.IsGuideActive(guide)) then return end
    if canLoad and not canLoad() then return end
    if addon.PrepareGuideLoad335 then
        guide = addon:PrepareGuideLoad335(guide)
        if not guide then return end
    end
    if addon.hardcoreGuides and not addon.hardcoreGuides:BeforeLoad(
        guide, false, source, function()
            self:Load(guide, restart, source, onLoaded, canLoad)
        end, canLoad) then return end
    self:SaveCurrent()
    local result = addon:LoadGuide(guide, nil, source or "manual", nil,
        {restart = restart, directed = onLoaded ~= nil})
    local current = addon.currentGuide
    if onLoaded and result and result == current and current.group == guide.group and
        current.name == guide.name and current.key == guide.key then
        onLoaded(current)
    end
    return result
end

function guideState:RecordLoaded(guide)
    local key = GuideKey(guide)
    if not key then return end
    local recent = RXPCData.recentGuides
    for index = #recent, 1, -1 do
        if recent[index] == key then table.remove(recent, index) end
    end
    table.insert(recent, 1, key)
    while #recent > 20 do table.remove(recent) end
    self:SaveCurrent()
    if addon.bundledGuideReplacements then
        addon.bundledGuideReplacements[key] = nil
    end
    if addon.guideHub and addon.guideHub.Refresh then
        addon.guideHub:Refresh()
    end
end

function roadmap:BuildBackup()
    guideState:SaveCurrent()
    if addon.runArchive and addon.runArchive.Snapshot then
        addon.runArchive:Snapshot()
    end
    local speedrunSession = CopySafe(RXPCData.speedrunSession or {}, 0)
    -- A practice rollback snapshot is local crash/reload recovery state, not
    -- portable run history. Importing it on another character could restore a
    -- guide unexpectedly, so it is deliberately excluded from backups.
    speedrunSession.practiceRestore = nil
    local payload = {
        schema = 3,
        addon = addon.release,
        created = time(),
        settings = CopySafe(addon.settings and addon.settings.profile or {}, 0),
        character = {
            guideProgress = CopySafe(RXPCData.guideProgress or {}, 0),
            recentGuides = CopySafe(RXPCData.recentGuides or {}, 0),
            currentGuideGroup = RXPCData.currentGuideGroup,
            currentGuideName = RXPCData.currentGuideName,
            currentStep = RXPCData.currentStep,
            currentStepId = RXPCData.currentStepId,
            stepSkip = CopySafe(RXPCData.stepSkip or {}, 0),
            completedWaypoints = CopySafe(RXPCData.completedWaypoints or {}, 0),
            discardPile = CopySafe(RXPCData.discardPile or {}, 0),
            manualJunkOverrides =
                CopySafe(RXPCData.manualJunkOverrides or {}, 0),
            activeTalentGuide = RXPCData.activeTalentGuide,
            levelingArchiveRunId = RXPCData.levelingArchiveRunId,
            speedrunSession = speedrunSession
        },
        favorites = CopySafe(RXPData.guideHub.favorites or {}, 0),
        levelingArchives = CopySafe(RXPData.levelingArchives or
                                        {nextId = 1, runs = {}}, 0),
        speedrun = self:BuildSanitizedSpeedrunBackup()
    }
    local serializer = LibStub("AceSerializer-3.0")
    local deflate = LibStub("LibDeflate")
    local serialized = serializer:Serialize(payload)
    local checksum = deflate:Adler32(serialized)
    local compressed = deflate:CompressDeflate(serialized)
    return format("%s:%u:%s", BACKUP_PREFIX, checksum,
                  deflate:EncodeForPrint(compressed))
end

function roadmap:BuildSanitizedSpeedrunBackup()
    local source = type(RXPData.speedrun) == "table" and RXPData.speedrun or {}
    local result = {
        version = tonumber(source.version) or 1,
        branchObservations = CopySafe(source.branchObservations or {}, 0),
        mobObservations = CopySafe(source.mobObservations or {}, 0),
        rulesets = {},
        practice = {definitions = {}, attempts = {}}
    }
    local practice = type(source.practice) == "table" and source.practice or {}
    for id, rule in pairs(type(source.rulesets) == "table" and source.rulesets or {}) do
        if (id == "solo-any" or id == "solo-deathless" or id == "custom") and
            type(rule) == "table" then
            result.rulesets[id] = {id = id, solo = rule.solo == true,
                deathless = rule.deathless == true, builtIn = rule.builtIn == true}
        end
    end
    for _, definition in ipairs(type(practice.definitions) == "table" and
                                     practice.definitions or {}) do
        tinsert(result.practice.definitions, {
            id = definition.id, guideKey = definition.guideKey,
            startId = definition.startId, startIndex = definition.startIndex,
            endId = definition.endId, endIndex = definition.endIndex,
            updatedAt = definition.updatedAt
        })
    end
    for id, attempts in pairs(type(practice.attempts) == "table" and
                                   practice.attempts or {}) do
        if type(id) == "string" and type(attempts) == "table" then
            local clean = {}
            for _, attempt in ipairs(attempts) do
                local splits = {}
                for _, split in ipairs(type(attempt.splits) == "table" and
                                            attempt.splits or {}) do
                    tinsert(splits, {elapsed = tonumber(split.elapsed) or 0,
                                     duration = tonumber(split.duration) or 0})
                end
                tinsert(clean, {duration = tonumber(attempt.duration) or 0,
                                splits = splits,
                                finishedAt = tonumber(attempt.finishedAt) or 0})
            end
            result.practice.attempts[id] = clean
        end
    end
    -- Custom ruleset labels/notes are deliberately excluded. Only anonymous
    -- built-in identifiers and aggregate numeric observations are portable.
    return result
end

function roadmap:DecodeBackup(text)
    if type(text) ~= "string" then return nil, L("Backup is not text.") end
    if #text > MAX_BACKUP_SIZE * 2 then return nil, L("Backup text is too large.") end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    local checksumText, encoded = text:match("^" .. BACKUP_PREFIX ..
                                                 ":(%d+):(.+)$")
    if not checksumText or not encoded then return nil, L("Unknown backup format.") end
    local deflate = LibStub("LibDeflate")
    local decoded = deflate:DecodeForPrint(encoded)
    if not decoded then return nil, L("Backup encoding is damaged.") end
    local serialized = deflate:DecompressDeflate(decoded)
    if not serialized or #serialized > MAX_BACKUP_SIZE then
        return nil, L("Backup is damaged or too large.")
    end
    if deflate:Adler32(serialized) ~= tonumber(checksumText) then
        return nil, L("Backup checksum does not match.")
    end
    local ok, payload = LibStub("AceSerializer-3.0"):Deserialize(serialized)
    if not ok or not ValidateBackupPayload(payload) then
        return nil, L("Unsupported backup schema.")
    end
    local valid = ValidateTree(payload, 0, 0)
    if not valid then return nil, L("Backup contains invalid data.") end
    return payload
end

local function MergeInto(target, source)
    if type(target) ~= "table" or type(source) ~= "table" then return end
    for key, value in pairs(source) do
        if type(value) == "table" then
            if type(target[key]) ~= "table" then target[key] = {} end
            MergeInto(target[key], value)
        else
            target[key] = value
        end
    end
end

local function MergeArchiveStore(target, source)
    target = type(target) == "table" and target or {nextId = 1, runs = {}}
    target.runs = type(target.runs) == "table" and target.runs or {}
    source = type(source) == "table" and source or {}
    local nextId = math.max(1, math.floor(tonumber(target.nextId) or 1))
    local remap = {}
    for oldId, sourceRun in pairs(type(source.runs) == "table" and
                                      source.runs or {}) do
        while target.runs[nextId] do nextId = nextId + 1 end
        local run = CopySafe(sourceRun, 0)
        run.id = nextId
        target.runs[nextId] = run
        remap[tonumber(oldId)] = nextId
        nextId = nextId + 1
    end
    target.nextId = math.max(nextId, math.floor(tonumber(source.nextId) or 1))
    return target, remap
end

function roadmap:ApplyBackup(payload, replace)
    if type(payload) ~= "table" or type(payload.character) ~= "table" then
        return false, L("Backup has no character data.")
    end
    if not ValidateBackupPayload(payload) then
        return false, L("Unsupported backup schema.")
    end
    self.backupRollback = {
        settings = CopySafe(addon.settings.profile, 0),
        character = CopySafe(RXPCData, 0),
        guideHub = CopySafe(RXPData.guideHub, 0),
        levelingArchives = CopySafe(RXPData.levelingArchives, 0),
        speedrun = CopySafe(RXPData.speedrun, 0)
    }
    if replace then
        for key in pairs(addon.settings.profile) do addon.settings.profile[key] = nil end
        MergeInto(addon.settings.profile, payload.settings or {})
        RXPCData.guideProgress = CopySafe(payload.character.guideProgress or {}, 0)
        RXPCData.recentGuides = CopySafe(payload.character.recentGuides or {}, 0)
    else
        MergeInto(addon.settings.profile, payload.settings or {})
        -- A checkpoint is an atomic snapshot. Recursively mixing two layouts
        -- can combine old numeric flags with a newer identity map.
        RXPCData.guideProgress = RXPCData.guideProgress or {}
        for key, checkpoint in pairs(payload.character.guideProgress or {}) do
            RXPCData.guideProgress[key] = CopySafe(checkpoint, 0)
        end
        RXPCData.recentGuides = CopySafe(payload.character.recentGuides or
                                            RXPCData.recentGuides, 0)
    end
    local replaceFields = {"currentGuideGroup", "currentGuideName",
                           "currentStep", "currentStepId", "stepSkip",
                           "completedWaypoints", "discardPile",
                           "manualJunkOverrides", "activeTalentGuide"}
    table.insert(replaceFields, "speedrunSession")
    if replace then
        for _, key in ipairs(replaceFields) do RXPCData[key] = nil end
    end
    for _, key in ipairs(replaceFields) do
        local value = payload.character[key]
        if value ~= nil then RXPCData[key] = CopySafe(value, 0) end
    end
    if replace then RXPData.guideHub.favorites = {} end
    MergeInto(RXPData.guideHub.favorites, payload.favorites or {})
    if payload.levelingArchives then
        if replace then
            RXPData.levelingArchives = CopySafe(payload.levelingArchives, 0)
            RXPCData.levelingArchiveRunId =
                payload.character.levelingArchiveRunId
        else
            RXPData.levelingArchives = type(RXPData.levelingArchives) == "table" and
                                           RXPData.levelingArchives or
                                           {nextId = 1, runs = {}}
            local remap
            RXPData.levelingArchives, remap =
                MergeArchiveStore(RXPData.levelingArchives,
                                  payload.levelingArchives)
            if not RXPCData.levelingArchiveRunId and
                payload.character.levelingArchiveRunId then
                RXPCData.levelingArchiveRunId =
                    remap[tonumber(payload.character.levelingArchiveRunId)]
            end
        end
    elseif replace then
        RXPCData.levelingArchiveRunId = nil
    end
    if payload.speedrun then
        if replace then
            RXPData.speedrun = CopySafe(payload.speedrun, 0)
        else
            RXPData.speedrun = type(RXPData.speedrun) == "table" and
                                   RXPData.speedrun or {}
            MergeInto(RXPData.speedrun, payload.speedrun)
        end
    elseif replace then
        RXPData.speedrun = {}
    end
    if addon.runArchive then
        addon.runArchive.current = nil
        if addon.runArchive.Prune then addon.runArchive:Prune() end
        if addon.runArchive.Refresh then addon.runArchive:Refresh() end
    end
    addon:RestoreCharacterGuideProgress()
    if addon.guideHub then addon.guideHub:Refresh() end
    if addon.presentation then addon.presentation:SettingsChanged() end
    return true
end

function roadmap:OpenBackupExport()
    addon.comms.OpenBrandedExport(L("Backup Export"),
        L("Copy this text and store it somewhere safe."), self:BuildBackup(),
        620, 420)
end

function roadmap:RollbackBackup()
    local rollback = self.backupRollback
    if type(rollback) ~= "table" then return false end
    for key in pairs(addon.settings.profile) do addon.settings.profile[key] = nil end
    MergeInto(addon.settings.profile, rollback.settings or {})
    for key in pairs(RXPCData) do RXPCData[key] = nil end
    MergeInto(RXPCData, rollback.character or {})
    RXPData.guideHub = CopySafe(rollback.guideHub or {}, 0)
    RXPData.levelingArchives =
        CopySafe(rollback.levelingArchives or {nextId = 1, runs = {}}, 0)
    RXPData.speedrun = CopySafe(rollback.speedrun or {}, 0)
    if addon.runArchive then
        addon.runArchive.current = nil
        if addon.runArchive.Refresh then addon.runArchive:Refresh() end
    end
    self.backupRollback = nil
    addon:RestoreCharacterGuideProgress()
    if addon.guideHub then addon.guideHub:Refresh() end
    if addon.presentation then addon.presentation:SettingsChanged() end
    return true
end

function roadmap:OpenBackupImport(replace)
    addon.comms.OpenBrandedExport(L("Backup Import"),
        replace and
            L("Paste an RXPGuides backup and press Enter. Replacement requires one final confirmation.") or
            L("Paste an RXPGuides backup and press Enter to merge it into this character."),
        "", 620, 420, function(text)
            local payload, errorText = self:DecodeBackup(text)
            if not payload then
                addon.comms:PopupNotification("RXP_BACKUP_ERROR", errorText)
                return
            end
            local function Apply()
                local ok, applyError = roadmap:ApplyBackup(payload, replace)
                addon.comms:PopupNotification("RXP_BACKUP_RESULT",
                    ok and L("Backup imported successfully. An Undo button remains available until reload.") or applyError)
            end
            if replace then
                addon.comms:ConfirmChoice("RXP_BACKUP_REPLACE",
                    L("Replace this character's backed-up RXPGuides data? A temporary rollback is retained until reload."),
                    Apply)
            else
                Apply()
            end
        end)
end

function roadmap:OpenBackupWindow()
    if self.backupFrame then
        self.backupFrame:SetShown(not self.backupFrame:IsShown())
        return
    end
    local frame = CreateFrame("Frame", "RXPBackupWindow", UIParent)
    addon.toolWindows:SetEscapeClose(frame, true)
    frame:SetSize(440, 132)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetBackdrop({bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                       edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                       tile = true, tileSize = 32, edgeSize = 32,
                       insets = {left = 8, right = 8, top = 8, bottom = 8}})
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -18)
    title:SetText(L("RXPGuides Backup"))
    local export = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    export:SetSize(92, 24)
    export:SetPoint("BOTTOMLEFT", 18, 22)
    export:SetText(L("Export"))
    export:SetScript("OnClick", function() roadmap:OpenBackupExport() end)
    local import = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    import:SetSize(102, 24)
    import:SetPoint("LEFT", export, "RIGHT", 7, 0)
    import:SetText(L("Merge"))
    import:SetScript("OnClick", function() roadmap:OpenBackupImport(false) end)
    local replace = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    replace:SetSize(102, 24)
    replace:SetPoint("LEFT", import, "RIGHT", 7, 0)
    replace:SetText(L("Replace"))
    replace:SetScript("OnClick", function() roadmap:OpenBackupImport(true) end)
    local undo = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    undo:SetSize(92, 24)
    undo:SetPoint("LEFT", replace, "RIGHT", 7, 0)
    undo:SetText(L("Undo Import"))
    undo:SetScript("OnClick", function()
        if not roadmap:RollbackBackup() then
            addon.comms:PopupNotification("RXP_BACKUP_NO_ROLLBACK",
                L("There is no import to undo in this session."))
        end
    end)
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -4)
    self.backupFrame = frame
end

function roadmap:Setup()
    self:InitializeSavedData()
    -- The Hub is part of the recovery surface and is intentionally initialized
    -- outside optional-module state. A caught failure is still reported, but it
    -- never prevents the existing guide window from finishing initialization.
    if addon.guideHub and addon.guideHub.Setup then
        local ok, errorText = pcall(addon.guideHub.Setup, addon.guideHub)
        if not ok and _G.geterrorhandler then _G.geterrorhandler()(errorText) end
    end
    if addon.goldAssistant and addon.goldAssistant.Setup then
        self:RunOptional("gold assistant",
            function() addon.goldAssistant:Setup() end,
            function() RXPCData.goldAssistant = nil end)
    end
    if addon.diagnostics and addon.diagnostics.Setup then
        self:RunOptional("step doctor",
            function() addon.diagnostics:Setup() end)
    end
    if addon.partySync and addon.partySync.Setup then
        self:RunOptional("party synchronization",
            function() addon.partySync:Setup() end)
    end
    if addon.supplies and addon.supplies.Setup then
        self:RunOptional("class supplies",
            function() addon.supplies:Setup() end,
            function() RXPCData.supplyTargets = {} end)
    end
    if addon.gearAdvisor and addon.gearAdvisor.Setup then
        self:RunOptional("gear advisor",
            function() addon.gearAdvisor:Setup() end)
    end
    if addon.activityPlanner and addon.activityPlanner.Setup then
        self:RunOptional("activity planner",
            function() addon.activityPlanner:Setup() end,
            function() RXPCData.activityPlanner = nil end)
    end
    if addon.accessibility and addon.accessibility.Setup then
        self:RunOptional("accessibility",
            function() addon.accessibility:Setup() end)
    end
    if addon.guideRecorder and addon.guideRecorder.Setup then
        self:RunOptional("guide recorder",
            function() addon.guideRecorder:Setup() end,
            function() RXPCData.recorderDraft = nil end)
    end
    if addon.performanceInspector and addon.performanceInspector.Setup then
        self:RunOptional("performance inspector",
            function() addon.performanceInspector:Setup() end)
    end
    if addon.routePreflight and addon.routePreflight.Setup then
        self:RunOptional("route preflight",
            function() addon.routePreflight:Setup() end)
    end
    if addon.runArchive and addon.runArchive.Setup then
        self:RunOptional("personal-best archives",
            function() addon.runArchive:Setup() end)
    end
    if addon.speedrun and addon.speedrun.Setup and addon.settings.profile.enableSpeedrunSuite then
        self:RunOptional("speedrunning suite", function()
            addon.speedrun:Setup()
            if addon.speedrunAdvisors then addon.speedrunAdvisors:Setup() end
            if addon.speedrunPractice then addon.speedrunPractice:Setup() end
        end, function()
            if addon.speedrun then addon.speedrun:Shutdown() end
            if addon.speedrunAdvisors then addon.speedrunAdvisors:Shutdown() end
            if addon.speedrunPractice then addon.speedrunPractice:Shutdown() end
        end)
    end
    -- Recover a saved shadow session even when the suite is now disabled.
    if not addon.settings.profile.enableSpeedrunSuite and addon.speedrunPractice and
        RXPCData.speedrunSession and RXPCData.speedrunSession.practiceRestore then
        addon.speedrunPractice:Setup()
        addon.speedrunPractice:Shutdown()
    end
    if addon.petAssistant and addon.petAssistant.Setup and
        addon.settings.profile.enablePetAssistant then
        self:RunOptional("hunter pet assistant",
            function() addon.petAssistant:Setup() end)
    end
    self:ShowSafeModeRecovery()
end
