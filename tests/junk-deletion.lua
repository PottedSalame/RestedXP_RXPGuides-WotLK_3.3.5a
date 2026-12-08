return function(root)
    local file = assert(io.open(root .. "/Features/InventoryManager.lua", "rb"))
    local source = file:read("*a"); file:close()
    local first = assert(source:find("local function KnownQuestItem", 1, true))
    local last = assert(source:find("inventoryManager.itemsToOpen =", first, true))
    local function scenario(items)
        local state = {items = items, free = 0, enabled = true, deleted = {}, logs = {}, picks = 0}
        local manager = {bagUpdated = true, IsBagAutomationEnabled = function() return state.enabled end}
        local env = setmetatable({inventoryManager = manager,
            BACKPACK_CONTAINER = 0, NUM_BAG_FRAMES = 0,
            bit = {band = function(n) return n % 4 end},
            GetContainerNumFreeSlots = function() return state.free, state.family or 0 end,
            GetContainerNumSlots = function() return #state.items end,
            GetContainerItemID = function(_, slot) local i = state.items[slot]; return i and i.id end,
            GetContainerItemLink = function(_, slot) local i = state.items[slot]; return i and i.link end,
            GetContainerItemInfo = function(_, slot)
                local i = state.items[slot]; if not i then return end
                if state.tableAPI then return {stackCount = i.count, isLocked = i.locked} end
                return "texture", i.count, i.locked
            end,
            GetItemInfo = function(link)
                for _, i in pairs(state.items) do
                    if i.link == link then
                        return i.cached ~= false and "name" or nil, link, 0, nil, nil, nil, nil, i.max, nil, nil, i.price
                    end
                end
            end,
            GetProjectileSubclass = function() return nil end,
            IsJunk = function(id)
                if state.classify then return state.classify(id) end
                for _, i in pairs(state.items) do if i.id == id then return i.junk end end
            end,
            UnitIsDead = function() return state.dead end,
            InCombatLockdown = function() return state.combat end,
            GetCursorInfo = function()
                local i = state.cursor; if i then return "item", i.id, i.link end
            end,
            PickupContainerItem = function(_, slot)
                state.picks = state.picks + 1
                if state.pickupFails then return end
                state.cursor = state.wrongCursor or state.items[slot]
                state.cursorSlot = slot
            end,
            ClearCursor = function() state.cursor = nil end,
            DeleteCursorItem = function()
                if state.deleteFails then return end
                table.insert(state.deleted, state.cursor)
                state.items[state.cursorSlot] = nil
                state.cursor = nil
            end,
            addon = {guideTextColors = {RXP_WARN_ = "x"}, comms = {
                PrettyPrint = function(...) table.insert(state.logs, {...}) end}},
            L = function(s) return s end,
        }, {__index = _G})
        local chunk = assert(loadstring(source:sub(first, last - 1) ..
            " return FindJunk, DeleteItems, DeleteCheapestItem"))
        local find, delete, manual = setfenv(chunk, env)()
        return state, manager, find, delete, manual, env
    end
    local function item(id, count, price, max)
        return {id = id, link = "item:" .. id, count = count, price = price, max = max or 20, junk = true}
    end
    local s, m, find, delete, manual = scenario({item(1, 1, 10), item(2, 1, 50, 1)})
    find(); assert(m.deleteSlot == 1)
    delete(); assert(s.deleted[1].id == 1 and s.logs[1][3] == "item:1" and s.logs[1][4] == 1)

    s, m, find, delete = scenario({item(1, 20, 10), item(2, 1, 50, 1)})
    find(); assert(m.deleteSlot == 2) -- total stack cost, not unit price
    s.items[2] = item(3, 1, 500); s.items[2].junk = false
    delete(); assert(s.deleted[1].id == 1) -- never delete a stale replacement

    s, m, find, delete = scenario({item(1, 1, 10), item(2, 1, 50)})
    find(); s.free = 1; delete(); assert(#s.deleted == 0)
    s.free = nil; find(); assert(m.deleteBag == nil)

    s, m, find, delete = scenario({item(1, 1, nil), item(2, 1, 2)})
    find(); assert(m.deleteSlot == 2)
    s.items[1].price = 0; find(); assert(m.deleteSlot == 1) -- known zero is valid
    s.items[1].locked = true; find(); assert(m.deleteSlot == 2)
    s.items[1].locked = 0; s.tableAPI = true; find(); assert(m.deleteSlot == 1)
    s.items[1].cached = false; find(); assert(m.deleteSlot == 2)
    s.items[2].junk = false; find(); assert(m.deleteBag == nil)

    s, m, find, delete, manual = scenario({item(1, 1, 0)})
    s.family = 1; find(); assert(m.deleteBag == nil) -- cannot solve full bags by emptying a quiver
    manual(); assert(#s.deleted == 1)
    s, m, find, delete, manual = scenario({item(1, 1, 10), item(2, 2, 5)})
    assert(find() == "tie" and not m.deleteSlot)
    delete(); assert(#s.deleted == 0)
    manual(); assert(s.deleted[1].id == 1) -- only explicit deletion breaks an all-equal tie
    s, m, find = scenario({item(1, 1, 10), item(2, 2, 5), item(3, 1, 15)})
    find(); assert(m.deleteSlot == 1)

    local env
    s, m, find, delete, manual, env = scenario({item(1, 1, 1), item(2, 1, 9)})
    env.NUM_BAG_FRAMES = 4
    env.GetContainerNumFreeSlots = function(b)
        if b == 4 then return 5, 1 elseif b == 3 then return 0, nil end
        return 0, 0
    end
    env.GetContainerNumSlots = function(b) return b == 0 and 2 or b == 3 and 0 or 4 end
    env.ContainerIDToInventoryID = function(b) return 19 + b end
    env.GetInventoryItemID = function() return nil end
    env.GetContainerItemID = function(b, slot) return b == 0 and s.items[slot].id or nil end
    env.GetContainerItemQuestInfo = function(_, slot) return slot == 1 end
    find(); assert(m.deleteBag == 0 and m.deleteSlot == 2)
    env.GetInventoryItemID = function() return 500 end
    find(); assert(not m.deleteSlot, "equipped but unreadable bag is not safe")

    for _, flag in ipairs({"combat", "dead", "pickupFails", "deleteFails"}) do
        s, m, find, delete = scenario({item(1, 1, 10)})
        find(); s[flag] = true; delete()
        assert(#s.deleted == 0 and #s.logs == 0, flag)
    end
    s, m, find, delete = scenario({item(1, 1, 10)})
    find(); s.cursor = item(9, 1, 1); delete()
    assert(s.cursor.id == 9 and s.picks == 0)
    s.cursor = nil; s.wrongCursor = item(9, 1, 1); delete()
    assert(#s.deleted == 0 and s.cursor == nil)

    s, m, find, delete = scenario({item(1, 1, 10)})
    find(); s.enabled = false; delete(); assert(#s.deleted == 0)
    s, m, find, delete, manual = scenario({item(1, 1, 10)})
    s.free = 1; s.enabled = false; manual(nil, true); assert(#s.deleted == 0)
    manual(); assert(#s.deleted == 1) -- explicit keybinding still works with space

    s, m, find, delete = scenario({item(1, 1, 10)})
    find()
    local reads = 0
    s.classify = function() reads = reads + 1; return reads == 1 end
    delete(); assert(#s.deleted == 0) -- protection changed during revalidation
    -- Run the stock-client input and loot event code together. No bag deletion
    -- on the event itself; the new slot goes to an unlocked quest drop first.
    s, m, find, delete, manual, env = scenario({item(1, 1, 9)})
    local function span(a, b)
        local start = assert(source:find(a, 1, true))
        return source:sub(start, assert(source:find(b, start, true)) - 1)
    end
    local frame = {RegisterEvent = function() end,
        SetScript = function(self, _, fn) self.handler = fn end}
    env.f, env.FindJunk, env.DeleteItems = frame, find, delete
    env.OpenItems = function() end
    env.GetNumLootItems = function() return 3 end
    env.GetLootSlotInfo = function(i) return "icon", "item", 1, 1, i == 1 end
    env.LootSlotIsItem = function() return true end
    env.GetLootSlotLink = function(i) return "item:" .. i end
    env.GetItemInfo = function(link) return "name", link, 0, nil, nil,
        link == "item:2" and "Quest" or "Miscellaneous", nil, nil, nil, nil,
        link == "item:4" and 4 or 9 end
    local looted
    env.LootSlot = function(i) looted = i end
    local code = span("local function KnownQuestItem", "local function ReadJunkCandidate") ..
        span("local lootOpen, lootAuto", "local f = inventoryManager.DeleteJunkFrame") ..
        span('f:SetScript("OnEvent",function(self)', "    RXPCData.discardPile") ..
        "end) return WorldFrameHook"
    local click = setfenv(assert(loadstring(code)), env)()
    frame:handler() -- login installs real event dispatcher
    frame:handler("LOOT_OPENED", 1)
    assert(not looted and #s.deleted == 0)
    click(); assert(looted == 2 and #s.deleted == 1)
    s.items = {item(1, 1, 9), item(3, 1, 9)}
    frame:handler("LOOT_CLOSED")
    frame:handler("LOOT_OPENED", 1)
    assert(s.logs[#s.logs][1]:find("same vendor value", 1, true))
    local logCount = #s.logs
    frame:handler("BAG_UPDATE"); click()
    assert(#s.logs == logCount and #s.deleted == 1)
    frame:handler("LOOT_CLOSED")
    s.items = {item(3, 1, 9)}
    s.items[1].junk = false
    frame:handler("LOOT_OPENED", 1)
    assert(s.logs[#s.logs][1]:find("no eligible", 1, true))
    frame:handler("LOOT_CLOSED")
    s.items[1].junk = true
    looted = nil
    frame:handler("LOOT_OPENED", 0); click()
    assert(not looted and #s.deleted == 2, "manual loot remains manual")
    frame:handler("LOOT_CLOSED")
    env.GetLootSlotLink = function(i) return "item:" .. (10 + i) end
    s.items = {item(4, 1, 4), item(3, 1, 9)}
    frame:handler("LOOT_OPENED", 1); click()
    assert(looted == 3 and s.deleted[3].id == 4, "ordinary loot with no quest drop")
    print("Junk deletion regressions passed: Wrath bag layout, quest priority, ties, warnings and input guards.")
end
