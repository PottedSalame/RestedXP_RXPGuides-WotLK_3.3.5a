-- Issue #12. Real bundled routes, quest indexes, checkpoint services, menu and
-- window loader. Only the client, map geometry and widget operations are inert.
return function(root)
    local new, _, slice = assert(loadfile(root .. "/tests/lazy-guides.lua"))()(root, true)
    local install = assert(loadfile(root .. "/tests/hardcore-load-contract.lua"))()
    local function run(faction, race, class)
        local function coords(_,x,y) return x,y,1 end
        local f,a,e = new({class=class, race=race, faction=faction, maxlevel=80, level=20},
            {GetWorldCoordinatesFromZone=coords, GetZoneCoordinatesFromWorld=coords})
        local data = e.RXPCData
        local horde = faction=="Horde"
        local group = "RestedXP Speedrun Guide (" .. (horde and "H" or "A") .. ")"
        a.GetMapInfo=function(zone,x,y) return 1411,tonumber(x),tonumber(y) end
        a.mapConversion,a.FPDB={},{}
        a.GetMapId=function() return 1411 end
        a.map.GetAreaInfo=tostring
        a.map.GetWorldPosFromMapPos=function() return 1,{} end
        a.map.GetMapInfo=function(id) return {mapID=id,name="Map"} end
        e.C_Spell={IsSpellDataCached=function() return true end}
        e.UnitSex=function() return 2 end
        e.UnitLevel=function() return 20 end
        e.UnitClass=function() return class,class end
        e.UnitRace=function() return race,race end
        e.UnitFactionGroup=function() return faction end
        a.stepLogic={}
        a.player.season=0
        a.settings.profile.enableXpStepSkipping=true
        f.execute(slice("Core/Addon.lua","function addon.stepLogic.PhaseCheck","addon.facade:ExposeGlobal"))
        e.RXPGuides=a
        e.time=function() return 1 end
        e.QUESTS_LABEL="quest"
        f.execute(slice("DB/shared.lua","addon.repStandingID =","addon.repStartValue ="))
        f.execute(slice("DB/wotlk/db.lua","addon.skipPreReq =","addon.professionID ="))
        f.load("DB/wotlk/questPrerequisites_335.lua")
        f.load("DB/questDB.lua")
        f.load("Guide/Hardcore.lua")
        f.turnedIn=horde and {[831]=true,[805]=true} or {[270]=true}
        a.IsQuestTurnedIn=function(id) return f.turnedIn[id] or false end
        local messages={}
        a.comms.PrettyPrint=function(...) messages[#messages+1]=string.format(...) end
        a.comms.PrettyDebug=error
        local files = horde and {"1-13 Troll-Orc","1-20 BloodElf","13-23 Barrens","20-30"}
            or {"11-23","23-30"}
        for _,file in ipairs(files) do f.load("Guides/RestedXP "..faction.." "..file..".lua") end
        -- Real one-predecessor chains: Cutting Teeth -> Sting of the Scorpid
        -- and A Threat Within -> the Northshire starter quests.
        local reward,follow = horde and 788 or 783, horde and 789 or 7
        local prefix = "<< ac335 "..faction.."\n#group Entry Fixture\n#name "
        a.RegisterGuide(prefix.."Before\n#next After\nstep\n.turnin "..reward.."\n")
        a.RegisterGuide(prefix.."After\nstep\n.accept "..follow.."\n")
        a.LoadEmbeddedGuides()
        local parse,parses=a.ParseGuide,0
        a.ParseGuide=function(...) parses=parses+1; return parse(...) end
        f.load("Guide/State.lua")
        f.load("Features/Roadmap.lua")
        a.questAutomation=nil
        data.recentGuides={}
        install(root,f)
        e.GAMEOPTIONS_MENU,e.CLOSE="Options","Close"
        e.IsGuideActive=a.IsGuideActive
        a.farmGuides=0
        f.execute(slice("UI/GuideWindow.lua","local function MenuWithAdvice(","GuideName.OnMouseDown =")..
            slice("UI/GuideWindow.lua","function RXPFrame:GenerateMenuTable(","function addon.UpdateGuideFontSize("))
        local menu
        e.RXPFrame.menuList={{text="original"}}
        e.EasyMenu=function(list) menu=list end
        local loads=0
        a.QueueMessage=function(_,event,g)
            if event=="RXP_GUIDE_LOADED" then loads=loads+1 end
        end
        local conditional = horde and "22-25 Hillsbrad / South Barrens" or "21-23 Ashenvale"
        local requested = horde and "20-23 Stonetalon / The Barrens" or "27-30 Wetlands/Hillsbrad"
        local previous = horde and "16-20 Ghostlands" or "24-27 Redridge/Duskwood"
        local quest = horde and 9813 or 2923
        local function open(name, restart)
            local before=loads
            messages={}
            local source=assert(a.GetGuideTable(group,name),name)
            local g
            if restart then g=a.guideState:Load(source,true,"manual")
            else g=a:LoadGuideTable(group,name) end
            assert(g and g==a.currentGuide and g.key==source.key and g.name==name and
                data.currentGuideName==name and data.currentGuideGroup==group and loads==before+1,
                race..": manual selection redirected or loaded multiple chapters: "..name)
            e.RXPFrame.DropDownMenu()
            assert(#e.RXPFrame.menuList==1,"Advice polluted the cached menu")
            return g
        end
        local function quiet()
            assert(menu==e.RXPFrame.menuList and #messages==0, race..": unexpected advice "..table.concat(messages))
        end

        -- The conditional .isOnQuest can be before or after its hand-in.
        open(conditional)
        quiet()
        local g=open(requested)
        assert(parses==2,"Advice parsed chapters the player did not select")
        -- The Ironforge hand-in is explicitly excluded for Mages.
        if class=="MAGE" then quiet(); return end
        local action=menu[1]
        assert(#messages==1 and messages[1]:find(tostring(quest),1,true) and
            action.text:find(previous,1,true) and action.atStep==2, race..": missing voluntary advice")
        local minimap={}
        assert(e.RXPFrame:GenerateMenuTable(minimap)==minimap and minimap[1]==action)
        local before=loads
        local prev=assert(a.GetGuideTable(group,previous))
        local signature=prev.sourceSignature
        prev.sourceSignature="replaced"
        action.func()
        assert(loads==before,"Action used a changed previous chapter")
        prev.sourceSignature=signature
        f.log[quest]=true
        action.func()
        assert(a.currentGuide==g and loads==before, "Action ignored updated quest state")
        f.log[quest]=nil
        data.currentStep=3
        e.RXPFrame.DropDownMenu()
        assert(menu==e.RXPFrame.menuList)
        action.func()
        assert(a.currentGuide==g and loads==before, "Action ignored advancement")
        data.stepSkip[1]=true
        -- Supply the hash normally assigned by the live map on first display.
        local waypoint,hash
        for i,step in ipairs(g.steps) do
            for _,element in ipairs(step.elements) do
                if element.tag=="goto" then
                    element.wpHash=123
                    waypoint,hash=i,a.guideState:WaypointKey(step,element)
                    if hash then break end
                end
            end
            if hash then break end
        end
        data.completedWaypoints[assert(waypoint)]={[123]=true}
        open(previous)
        data.currentStep=4
        before=loads
        action.func()
        assert(loads==before,"Obsolete recommendation survived a switch")
        open(requested)
        quiet()
        assert(data.currentStep==3 and data.stepSkip[1] and a.currentGuide.steps[waypoint].pendingCheckpointWaypoints[hash],
            race..": destination checkpoint changed")
        g=open(requested,true)
        assert(data.currentStep==1 and menu[1].func)
        before=loads
        action.func()
        assert(loads==before,"Obsolete recommendation survived a same-guide restart")
        data.currentStep=2
        action=menu[1]
        action.func()
        action.func()
        assert(loads==before+1 and a.currentGuide.name==previous and data.currentStep==4 and
            not a.currentGuide.entryAdvice335, race..": previous chapter did not resume exactly once")
        open(requested)
        assert(data.currentStep==2 and menu[1].func, "Return lost the original chapter or its advice")
        f.turnedIn[quest]=true
        open(requested,true)
        quiet()
        f.turnedIn[quest]=nil
        a.GetQuestLogPresence335=function() return nil end
        open(requested,true)
        quiet()
        a.GetQuestLogPresence335=function() return false end
        -- A fresh acceptance can precede the quest log update.
        a.recentAccept[quest]=e.GetTime()
        open(requested,true)
        quiet()
        a.recentAccept[quest]=nil
        local target=a.GetGuideTable(group,requested)
        local callbacks=0
        a.guideState:Load(target,true,"manual",function(loaded)
            callbacks=callbacks+1
            assert(loaded.key==target.key and not loaded.entryAdvice335)
        end)
        assert(callbacks==1 and #messages==0,"Directed selection did not reach the requested step")
        assert(a:LoadGuide(target).key==target.key and not a.currentGuide.entryAdvice335,
            "An automatic load ran manual advice")

        -- A pickup may need a previous reward, even with no hand-in in this chapter.
        group="Entry Fixture"
        open("After")
        assert(#messages==1 and messages[1]:find(tostring(reward),1,true) and
            menu[1].text:find("Before",1,true),"Missing previous reward was not explained")
        f.turnedIn[reward]=true
        open("After",true)
        quiet()
    end
    run("Horde","Orc","HUNTER")
    run("Horde","Troll","HUNTER")
    run("Alliance","Human","WARRIOR")
    run("Alliance","NightElf","HUNTER")
    run("Alliance","Human","MAGE")
    print("Manual guide selection passed: Horde and Alliance routes, optional advice, stale actions and checkpoint restoration.")
end
