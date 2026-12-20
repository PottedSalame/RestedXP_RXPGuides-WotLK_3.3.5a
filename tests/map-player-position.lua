-- Issue #11: a client-only submap used to turn every player position into
-- the continent origin. Exercise the bundled geometry, bridge and HUD code.
return function(root)
    local function noop() end
    local env = setmetatable({}, {__index = _G})
    env._G = env
    local c, z, now, zooms, visible = 2, 1, 0, 0, false
    local parent = "Elwynn Forest"
    local positions = {[1] = {0.489, 0.402}, [2] = {0.34, 0.51}, [0] = {0, 0}}
    local function frame()
        return {Hide=noop, SetParent=noop, RegisterEvent=noop, SetScript=noop,
                UnregisterAllEvents=noop}
    end
    env.CreateFrame = frame
    env.WorldMapFrame = {IsShown=function() return visible end}
    env.ChatFrame1 = {AddMessage=noop}
    env.GetPlayerFacing = function() return 0 end
    env.GetUnitSpeed = function() return 7 end
    env.GetTime = function() return now end
    env.wipe = function(t) for k in pairs(t) do t[k] = nil end end
    local stock = assert(loadfile(root .. "/tests/map-geometry-335.lua"))()
    local tokens, names = {}, {}
    for i, zones in ipairs(stock) do
        tokens[i], names[i] = {}, {}
        for j, row in ipairs(zones) do
            names[i][j], tokens[i][j] = "Localized "..j, row[1]
        end
    end
    -- Preserve the simulated indices below while exercising every stock zone.
    local function first(i, token)
        for j, name in ipairs(tokens[i]) do
            if name == token then
                tokens[i][1], tokens[i][j] = token, tokens[i][1]
                stock[i][1], stock[i][j] = stock[i][j], stock[i][1]
                break
            end
        end
    end
    first(1, "Durotar")
    first(2, "Elwynn")
    names[2][1] = "Elwynn Forest"
    table.insert(names[2], 2, "Northshire Valley")
    table.insert(names[2], 3, "Elwynn Forest")
    table.insert(tokens[2], 2, "UnknownSubmap")
    table.insert(tokens[2], 3, "UnknownDuplicate")
    for i=32,35 do names[2][i] = "Extra "..i end
    tokens[2][35] = "Northshire"
    env.GetMapContinents = function() return "Kalimdor", "Eastern Kingdoms", "Outland", "Northrend" end
    env.GetMapZones = function(n)
        return unpack(names[n])
    end
    env.GetMapInfo = function()
        return tokens[c][z]
    end
    env.GetRealZoneText = function() return parent end
    env.GetCurrentMapContinent = function() return c end
    env.GetCurrentMapZone = function() return z end
    env.GetPlayerMapPosition = function() return unpack(positions[z]) end
    env.SetMapZoom = function(a,b)
        assert(not visible, "changed the visible world map")
        c, z, zooms = a, b or 0, zooms + 1
    end
    local actual = 2
    env.SetMapToCurrentZone = function() env.SetMapZoom(2, actual) end
    local astro, hbd = nil, {}
    env.DongleStub = setmetatable({
        IsNewerVersion = function() return true end,
        Register = function(_, lib, activate) astro = lib; activate(lib) end,
    }, {__call=function(_, name)
        if name == "AstrolabeMapMonitor" then return {RegisterAstrolabeLibrary=noop} end
        assert(name == "Astrolabe-0.4-RXP335")
        return astro
    end})
    env.LibStub = setmetatable({NewLibrary=function(_, name)
        if name == "HereBeDragons-2.0" then return hbd end
    end}, {__call=function() return hbd end})
    local addon = {
        settings={profile={showEnabled=true}}, locale={Get=function(s) return s end,
            GuideText=function(s) return s end}, activeWaypoints={}, linePoints={},
        RXPFrame={activeSteps={}}, comms={PrettyDebug=noop}}
    local db = assert(io.open(root.."/DB/wotlk/db.lua","rb"))
    local maps = assert(db:read("*a"):match("(addon%.mapId = .-)addon%.professionID"))
    db:close()
    assert(loadstring("local addon = ...; "..maps))(addon)
    for _, path in ipairs({"libs/Astrolabe/Astrolabe.lua","libs/HBD335/HereBeDragons-335.lua"}) do
        setfenv(assert(loadfile(root .. "/" .. path)), env)("RXPGuides", addon)
    end
    local seen, count = {}, 0
    env.WorldMapSize = {} -- another addon's data must be irrelevant
    for i, zones in ipairs(stock) do
        for j, row in ipairs(zones) do
            local token, map, left, top, width, height = unpack(row)
            c, z = i, i == 2 and j > 1 and j+2 or j
            positions[z] = {.5,.5}
            local id = hbd:GetPlayerZone()
            assert(id and not seen[id], token)
            seen[id], count = true, count+1
            local w, h = hbd:GetZoneSize(id)
            assert(math.abs(w-width)<1 and math.abs(h-height)<1, token)
            local x, y, instance = hbd:GetWorldCoordinatesFromZone(.5,.5,id)
            assert(instance == i, token)
            local u, v = hbd:GetZoneCoordinatesFromWorld(x,y,id)
            assert(math.abs(u-.5)<1e-6 and math.abs(v-.5)<1e-6, token)
            if map ~= 609 then
                local a, b, k = hbd:GetWorldCoordinatesFromLegacyPosition(top-height/2,left-width/2,map)
                assert(k == i and hbd:GetWorldDistance(i,x,y,a,b)<1, token)
            end
        end
    end
    assert(count == 74)
    positions[1], positions[2] = {.489,.402}, {.34,.51}
    c, z, zooms = 2, 1, 0
    local wx, wy, instance = hbd:GetWorldCoordinatesFromZone(.467, .3778, 1429)
    assert(instance == 2 and math.floor(hbd:GetWorldDistance(2, 0, 0, wx, wy)) == 27073)
    local ex, ey = hbd:GetPlayerWorldPosition()
    positions[0] = {ex, ey}
    local wp = {wx=wx, wy=wy, instance=instance, arrow=true, step={active=true,index=5},
                wpHash=123, radius=5, textOnly=true}
    addon.activeWaypoints = {wp}
    local af = {orientation=0, lowerbound=.05, upperbound=6.23,
        texture={SetRotation=function(self, angle) self.angle=angle end},
        text={SetText=function(self, text) self.label=text end},
        SetShown=function(self, value) self.shown=value end,
        IsShown=function(self) return self.shown end,
        Hide=function(self) self.shown=false end, SetAlpha=noop}
    env.UnitIsGhost, env.UnitIsDeadOrGhost, env.IsInInstance = noop, noop, noop
    env.DisplayLines = noop
    env.bit = {band=function(n) return n % 2 end}
    env.corpseWP, env.pendingCorpseWP = {}, {}
    env.addon, env.HBD, env.af = addon, hbd, af
    local file = assert(io.open(root .. "/UI/Map.lua", "rb"))
    local src = file:read("*a"); file:close()
    local function section(first, last)
        local start = assert(src:find(first, 1, true))
        return src:sub(start, assert(src:find(last, start, true)) - 1)
    end
    local update = setfenv(assert(loadstring(
        section("local ARROW_ETA_UPDATE_INTERVAL", "local function PinOnEnter") ..
        section("local function waitForPosition()", "-- Refresh death routing") ..
        section("function addon.UpdateGotoSteps()", "local function GetMapCoefficients") ..
        "return updateArrowData")), env)()
    update()
    addon.DrawArrow(af, .3)
    assert(af.shown and af.distance == 94 and af.etaText == "0:14" and zooms == 0)
    local angle = af.texture.angle
    assert(angle > .93 and angle < .95)

    z, visible = 2, true
    assert(not astro:TranslateWorldMapPosition(2,2,.34,.51,2,0))
    assert(not astro:TranslateWorldMapPosition(2,1,.48,.40,2,2))
    assert(not astro:ComputeDistance(2,2,.34,.51,2,1,.467,.3778))
    addon.DrawArrow(af,.3)
    assert(af.alpha == 0)
    addon.UpdateGotoSteps()
    assert(not af.shown and not af.distance and not af.wrongContinent and not wp.skip)
    update() -- a route refresh while the position is still unavailable
    assert(not af.shown and zooms == 0)
    visible = false
    addon.UpdateGotoSteps()
    addon.DrawArrow(af,.3)
    assert(af.shown and af.alpha == 1 and af.distance == 94 and af.texture.angle == angle)
    for i=1,100 do addon.DrawArrow(af,.01) end
    assert(z == 1 and zooms == 1, "parent recovery repeatedly changed zoom")

    parent, z = "Northshire Valley", 2
    addon.DrawArrow(af,.3)
    assert(z == 0 and zooms == 2 and af.distance == 94)
    z, positions[0] = 2, {0,0}
    for i=1,100 do addon.UpdateGotoSteps() end
    assert(z == 2 and zooms == 4 and not af.shown and not wp.skip)
    now, positions[0] = 2, {wx,wy}
    addon.UpdateGotoSteps()
    addon.DrawArrow(af,.3)
    assert(af.shown and af.distance == 0 and af.etaText == "0:00")
    addon.UpdateMap = function() addon.updated = true end
    addon.UpdateGotoSteps()
    assert(wp.skip and addon.updated, "real waypoint arrival was not processed")

    -- A temporary lack of position while browsing a different zone must
    -- not switch zoom or turn the previous waypoint into a valid reading.
    c, z, zooms, visible, positions[1] = 1, 1, 0, true, {0,0}
    assert(not hbd:GetPlayerWorldPosition() and zooms == 0)
    positions[1] = {.42, .69}
    local dx, dy, dc = hbd:GetPlayerWorldPosition()
    local tx, ty, tc = hbd:GetWorldCoordinatesFromZone(.42, .69, 1411)
    assert(dc == 1 and tc == dc and dx == tx and dy == ty and zooms == 0)
    assert(not addon.map.GetPlayerMapPosition(99999, "player"))
    -- Issue #11's exact native reading. The corresponding Elwynn rectangle
    -- is synthetic: clients can use different bounds for the same token.
    local u0, v0 = .33383655548096, .5785125490033
    local function move(u,v)
        positions[35] = {u,v}
        positions[1] = {.489 + (u-u0)*.20, .402 + (v-v0)*.25}
    end
    c, z, actual, visible, zooms = 2,35,35,false,0
    move(u0,v0)
    assert(hbd:GetPlayerZone() == 1429 and z == 1 and zooms == 1)
    for i=1,100 do hbd:GetPlayerWorldPosition() end
    move(u0+.1,v0)
    hbd:GetPlayerWorldPosition()
    assert(zooms == 1, "idle or single-axis movement caused a probe")
    move(u0+.1,v0+.1)
    visible = true
    hbd:GetPlayerWorldPosition()
    visible = false
    hbd:GetPlayerWorldPosition()
    assert(zooms == 3 and not astro:HasBaseZone(2,35))
    move(u0+.2,v0+.2)
    positions[35][1] = .9
    hbd:GetPlayerWorldPosition()
    assert(not astro:TranslateWorldMapPosition(2,35,u0,v0,2,1), "accepted inconsistent survey")
    z, zooms = 35, 0
    for _, d in ipairs({0,.1,.2}) do
        move(u0+d,v0-d)
        assert(hbd:GetPlayerZone() == 1429)
    end
    assert(zooms == 5 and not astro:HasBaseZone(2,35))
    z, visible = 35, true
    move(u0,v0)
    local x,y,k = hbd:GetPlayerWorldPosition()
    assert(k == 2 and hbd:GetWorldDistance(2,x,y,ex,ey)<.001)
    assert(math.floor(hbd:GetWorldDistance(2,x,y,wx,wy)) == 94)
    local pin = {ClearAllPoints=noop, Hide=noop, Show=function(icon) icon.shown=true end,
        SetPoint=function(icon,_,_,_,a,b) icon.x, icon.y=a,b end}
    astro:PlaceIconOnWorldMap({GetWidth=function() return 1000 end,
        GetHeight=function() return 700 end}, pin, 2,1,.489,.402)
    assert(pin.shown and math.abs(pin.x-1000*u0)<.001 and math.abs(pin.y+700*v0)<.001)
    assert(not astro:ComputeDistance(2,2,.34,.51,2,1,.467,.3778))
    assert(zooms == 5)

    -- Other outdoor insets can share their parent's localized name. Repeated
    -- resets by the client provide pairs without a second trip to the inset.
    actual, visible, zooms, parent = 3, false, 0, "Elwynn Forest"
    env.IsInInstance = function() return true end
    z = 3
    assert(not hbd:GetPlayerWorldPosition() and zooms == 0)
    env.IsInInstance = noop
    for _, d in ipairs({0,.1,.2}) do
        z, positions[3], positions[1] = 3, {.2+d,.3+d}, {.4+.2*d,.5+.3*d}
        assert(hbd:GetPlayerZone() == 1429)
    end
    assert(zooms == 3 and not astro:HasBaseZone(2,3))
    local a,b = astro:TranslateWorldMapPosition(2,3,.2,.3,2,1)
    assert(math.abs(a-.4)<1e-6 and math.abs(b-.5)<1e-6)
    print("Map positions passed: 74 stock zones, Northshire survey, pin placement, arrow and arrival.")
end
