local C = C_Container
local lastBag = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
local getInfo = C_Item and C_Item.GetItemInfo or GetItemInfo
local lower = strlower or string.lower
local db, items, rows, headers = nil, {}, {}, {}
local offset, capacity = 0, 0
local pageSize = 14
local refresh, scan

-- Keep the original semantics for previously saved categories.
local function legacyMatch(item, query)
    for word in lower(query):gmatch("%S+") do
        if not item.search:find(word, 1, true) then return false end
    end
    return true
end

local qualities = {poor=0,junk=0,common=1,uncommon=2,rare=3,epic=4,legendary=5,artifact=6,heirloom=7}
for i=0,7 do
    local name = _G["ITEM_QUALITY"..i.."_DESC"]
    if name then qualities[lower(name)] = i end
end

local scanner
local function tooltipText(item)
    if item.tooltip then return item.tooltip end
    scanner = scanner or CreateFrame("GameTooltip","InventoryListScanTip",UIParent,"GameTooltipTemplate")
    scanner:SetOwner(UIParent,"ANCHOR_NONE")
    scanner:ClearLines()
    scanner:SetBagItem(item.bag,item.slot)
    local lines = {}
    for i=1,scanner:NumLines() do
        local left = _G["InventoryListScanTipTextLeft"..i]
        local right = _G["InventoryListScanTipTextRight"..i]
        lines[#lines+1] = left and left:GetText() or ""
        if right and right:IsShown() then lines[#lines+1] = right:GetText() or "" end
    end
    scanner:Hide()
    item.tooltip = lower(table.concat(lines," "))
    return item.tooltip
end

local function contains(text,word)
    return text:find(word,1,true) ~= nil
end

local numbers = {id="id",ilvl="level",level="level",stack="count",count="count",req="required"}
local function term(word)
    local field,value = word:match("^(%a+):(.+)$")
    local key = numbers[field]
    if key or word:match("^[<>=%d]") then
        key = key or "level"
        value = value or word
        local lo,hi = value:match("^(%d+)%-(%d+)$")
        local op,n = value:match("^([<>]?=?)(%d+)$")
        if n or lo then
            n = tonumber(n)
            lo,hi = tonumber(lo) or n, tonumber(hi) or n
            if op and op:sub(1,1)=="<" then lo = 0 end
            if op and op:sub(1,1)==">" then hi = math.huge end
            return function(item)
                local v = item[key]
                return v ~= nil and v >= lo and v <= hi
            end
        end
        if numbers[field] or word:match("^[<>=]") then return nil end
    end
    if field=="quality" then word=value end
    if field=="class" then
        local id = tonumber(value)
        if id then return function(item) return item.class==id end end
    end
    local q = qualities[word]
    if q then return function(item) return item.quality==q end end
    if field=="quality" then return nil end
    if field=="name" or field=="type" or field=="slot" or field=="subtype" then
        local property = field=="slot" and "equip" or field
        return function(item) return contains(item[property],value) end
    end
    if field=="tooltip" then return function(item) return contains(tooltipText(item),value) end end
    if word=="gear" or word=="equipment" then return function(item) return item.gear end end
    if word=="armor" then return function(item) return item.class==4 end end
    if word=="weapon" then return function(item) return item.class==2 end end
    if word=="consumable" then return function(item) return item.class==0 end end
    if word=="boe" then return function(item) return item.bind==2 and not item.bound end end
    if word=="bop" or word=="soulbound" then return function(item) return item.bound or item.bind==1 end end
    if word=="quest" then return function(item) return item.class==12 or item.bind==4 end end
    if word=="reagent" then return function(item) return item.reagent or item.class==5 or item.class==7 end end
    if word=="potion" then return function(item) return contains(item.search,"potion") or contains(item.search,"elixir") end end
    return function(item)
        return contains(item.search,word) or contains(item.equip,word) or contains(tooltipText(item),word)
    end
end

-- Compile once per search change. Adjacent words are implicit AND.
local function combine(a,b,either)
    if either then return function(item) return a(item) or b(item) end end
    return function(item) return a(item) and b(item) end
end
local function compile(query)
    local tokens,pos = {},1
    local text = lower(query):gsub("||","|"):gsub("([!&|()])"," %1 ")
    for token in text:gmatch("%S+") do tokens[#tokens+1]=token end
    if #tokens==0 then return function() return true end end
    local expression
    local function atom()
        local token = tokens[pos]
        pos = pos+1
        if not token or token==")" or token=="&" or token=="|" then return nil end
        if token=="!" then
            local test = atom()
            if test then return function(item) return not test(item) end end
        elseif token=="(" then
            local test = expression()
            if tokens[pos] ~= ")" then return nil end
            pos = pos+1
            return test
        else
            return term(token)
        end
    end
    local function conjunction()
        local test = atom()
        while test and tokens[pos] and tokens[pos]~=")" and tokens[pos]~="|" do
            if tokens[pos]=="&" then pos=pos+1 end
            local nextTest = atom()
            if not nextTest then return nil end
            test = combine(test,nextTest,false)
        end
        return test
    end
    expression = function()
        local test = conjunction()
        while test and tokens[pos]=="|" do
            pos = pos+1
            local nextTest = conjunction()
            if not nextTest then return nil end
            test = combine(test,nextTest,true)
        end
        return test
    end
    local result = expression()
    if not tokens[pos] then return result end
end

local rules = setmetatable({}, {__mode="k"})
local function belongs(item, category)
    if not category then return true end
    local manual = category.ids[item.id]
    if manual ~= nil then return manual end
    if category.rule=="" then return false end
    if not category.query then return legacyMatch(item,category.rule) end
    if not rules[category] then rules[category] = compile(category.rule) end
    return rules[category] and rules[category](item)
end

local function compare(a, b)
    local key = db.sort
    if a[key] ~= b[key] then
        if db.desc then return a[key] > b[key] end
        return a[key] < b[key]
    end
    if a.name ~= b.name then return a.name < b.name end
    if a.bag ~= b.bag then return a.bag < b.bag end
    return a.slot < b.slot
end

local f = CreateFrame("Frame", "InventoryListWindow", UIParent, "BackdropTemplate")
f:Hide()
f:SetSize(548, 557)
f:SetPoint("RIGHT", UIParent, "RIGHT", -50, 0)
f:SetFrameStrata("HIGH")
f:SetClampedToScreen(true)
f:SetMovable(true)
f:SetResizable(true)
if f.SetResizeBounds then
    f:SetResizeBounds(438,455)
else
    f:SetMinResize(438,455)
end
f:EnableMouse(true)
f:RegisterForDrag("LeftButton")
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", f.StopMovingOrSizing)
f:SetBackdrop({bgFile="Interface\\Buttons\\WHITE8X8", edgeFile="Interface\\Tooltips\\UI-Tooltip-Border", edgeSize=14})
f:SetBackdropColor(.035,.045,.065,.98)
f:SetBackdropBorderColor(.85,.68,.39)
table.insert(UISpecialFrames, "InventoryListWindow")

local function label(parent, x, y, width, font)
    local t = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    t:SetPoint("TOPLEFT", x, -y)
    t:SetSize(width, 24)
    t:SetJustifyH("LEFT")
    t:SetWordWrap(false)
    return t
end

local function button(x,y,w,title,click,parent)
    local b = CreateFrame("Button", nil, parent or f, "UIPanelButtonTemplate")
    b:SetPoint("TOPLEFT", x, -y)
    b:SetSize(w,24)
    b:SetText(title)
    b:SetScript("OnClick",click)
    return b
end

local function input(x,y,w,parent)
    local e = CreateFrame("EditBox", nil, parent or f, "InputBoxTemplate")
    e:SetPoint("TOPLEFT",x,-y)
    e:SetSize(w,24)
    e:SetAutoFocus(false)
    e:SetMaxLetters(80)
    e:SetScript("OnEscapePressed",function(self) self:SetText("") self:ClearFocus() end)
    e:SetScript("OnEnterPressed",e.ClearFocus)
    return e
end

label(f,16,7,116,"GameFontNormalLarge"):SetText("Inventory")
local function storeCursorItem()
    if not CursorHasItem() then return end
    for bag=0,lastBag do
        local free, family = C.GetContainerNumFreeSlots(bag)
        -- Gear can go in the backpack or a general-purpose bag.
        if free and free > 0 and (bag == 0 or family == 0) then
            for slot=1,C.GetContainerNumSlots(bag) do
                if not C.GetContainerItemInfo(bag,slot) then
                    C.PickupContainerItem(bag,slot)
                    return
                end
            end
        end
    end
    UIErrorsFrame:AddMessage("No free space in general-purpose bags.",1,.2,.2)
end

f:SetScript("OnReceiveDrag",storeCursorItem)

-- Only drags started on the player's equipment slots should cover bag rows.
local gearOverlay = CreateFrame("Button",nil,f,"BackdropTemplate")
gearOverlay:SetAllPoints(f)
gearOverlay:SetFrameLevel(f:GetFrameLevel()+50)
gearOverlay:SetBackdrop(f:GetBackdrop())
gearOverlay:SetBackdropColor(.02,.09,.08,.86)
gearOverlay:SetBackdropBorderColor(.4,1,.65)
gearOverlay:EnableMouse(true)
gearOverlay:RegisterForDrag("LeftButton")
gearOverlay:Hide()
local prompt = gearOverlay:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
prompt:SetPoint("CENTER")
prompt:SetText("Drop anywhere to store gear")
prompt:SetTextColor(.6,1,.75)

local draggedID
local function endGearDrag()
    draggedID = nil
    gearOverlay:Hide()
end
local function stillDraggingGear()
    local kind,id = GetCursorInfo()
    return kind == "item" and draggedID and id == draggedID
end
local function receiveGear()
    if stillDraggingGear() then storeCursorItem() end
    if not stillDraggingGear() then endGearDrag() end
end
gearOverlay:SetScript("OnReceiveDrag",receiveGear)
gearOverlay:SetScript("OnClick",receiveGear)

local function startGearDrag(slot)
    local kind,id = GetCursorInfo()
    if kind == "item" and id and id == GetInventoryItemID("player",slot:GetID()) then
        draggedID = id
        gearOverlay:Show()
    end
end
local function hookEquipmentSlots()
    if not CharacterHeadSlot then return end
    gearOverlay:UnregisterEvent("ADDON_LOADED")
    for _,name in ipairs({"Head","Neck","Shoulder","Back","Chest","Shirt","Tabard",
        "Wrist","Hands","Waist","Legs","Feet","Finger0","Finger1","Trinket0",
        "Trinket1","MainHand","SecondaryHand","Ranged","Ammo"}) do
        local slot = _G["Character"..name.."Slot"]
        if slot then slot:HookScript("OnDragStart",startGearDrag) end
    end
end
gearOverlay:SetScript("OnEvent",function(_,event)
    if event == "ADDON_LOADED" then
        hookEquipmentSlots()
    elseif draggedID and not stillDraggingGear() then
        endGearDrag()
    end
end)
gearOverlay:RegisterEvent("CURSOR_CHANGED")
gearOverlay:RegisterEvent("ADDON_LOADED")
hookEquipmentSlots()

local status = label(f,230,7,160)
status:SetJustifyH("RIGHT")
local close = CreateFrame("Button",nil,f,"UIPanelCloseButton")
close:SetPoint("TOPRIGHT",-4,-4)
close:SetScript("OnClick",function() f:Hide() end)
label(f,16,36,55,"GameFontNormal"):SetText("Search")
local search = input(76,36,220)
search:SetMaxLetters(160)
local function groupItems(groups, matches)
    local buckets = {}
    for i=1,#groups+1 do buckets[i] = {} end
    for _,item in ipairs(items) do
        if matches and matches(item) then
            local first = #groups+1
            for index,group in ipairs(groups) do
                if belongs(item,group) then
                    first = index
                    break
                end
            end
            local bucket = buckets[first]
            bucket[#bucket+1] = item
        end
    end
    return buckets
end

local allItems = compile("")
local filter = allItems
button(368,36,56,"Clear",function() search:SetText("") search:ClearFocus() end)

local help = CreateFrame("Frame", nil, f, "BackdropTemplate")
help:Hide()
help:SetPoint("TOPLEFT", 10, -63)
help:SetSize(418, 352)
help:SetFrameLevel(f:GetFrameLevel() + 10)
help:EnableMouse(true)
help:SetBackdrop(f:GetBackdrop())
help:SetBackdropColor(.035,.045,.065,1)
help:SetBackdropBorderColor(.85,.68,.39)
button(304,36,60,"Help",function() help:SetShown(not help:IsShown()) end)
button(344,8,64,"Close",function() help:Hide() end,help)
label(help,16,8,320,"GameFontNormalLarge"):SetText("Search help")

local function helpLine(y, text, heading)
    label(help,16,y,386,heading and "GameFontNormal" or "GameFontHighlightSmall"):SetText(text)
end
helpLine(34,"Type a word like healing, or limit it to a field.",true)
helpLine(56,"name:healing  type:armor  subtype:cloth  slot:head  tooltip:mana")
helpLine(78,"Use the names and slot labels shown in your game.")
helpLine(108,"Keywords and quality",true)
helpLine(130,"gear, armor, weapon, consumable, potion, reagent, quest")
helpLine(152,"boe (unbound bind-on-equip), bop (soulbound or bind-on-pickup)")
helpLine(174,"poor, common, uncommon, rare, epic, legendary, artifact, heirloom")
helpLine(204,"Numbers (level: also works for ilvl: and count: for stack:)",true)
helpLine(226,"ilvl:25 (or 25)    req:20 (required level)    stack:>5    id:6948")
helpLine(248,"< and > include the limit. 20-40 includes both item levels.")
helpLine(278,"Combine terms with spaces or & (AND), || (OR), and ! (NOT).",true)
helpLine(300,"gear & (rare || epic) & 20-40        potion stack:>5")
helpLine(322,"quality:rare & !soulbound        name:healing & !tooltip:mana")

label(f,16,65,82,"GameFontNormal"):SetText("New group")
local categoryInput = input(102,65,121)
categoryInput:SetMaxLetters(24)
local function add()
    if not filter then print("InventoryList - Finish the search expression first.") return end
    local name = strtrim(categoryInput:GetText())
    if name == "" or name:find("|",1,true) or (lower(name) == "all items" or lower(name) == "ungrouped") then
        print("InventoryList - Enter a new category name beside the + Add button.")
        categoryInput:SetFocus()
        return
    end
    for _,cat in ipairs(db.categories) do
        if lower(cat.name) == lower(name) then
            print("InventoryList - That category already exists.")
            return
        end
    end
    table.insert(db.categories,{name=name,rule=strtrim(search:GetText()),query=true,ids={}})
    categoryInput:SetText("")
    categoryInput:ClearFocus()
    search:SetText("")
    offset = 0
    refresh()
end
categoryInput:SetScript("OnEnterPressed",add)
button(231,65,69,"+ Add",add)

local editor = CreateFrame("Frame",nil,f,"BackdropTemplate")
editor:Hide()
editor:SetPoint("TOPLEFT",8,-32)
editor:SetPoint("BOTTOMRIGHT",-8,8)
editor:SetFrameLevel(f:GetFrameLevel()+15)
editor:EnableMouse(true)
editor:SetBackdrop(f:GetBackdrop())
editor:SetBackdropColor(.035,.045,.065,1)
editor:SetBackdropBorderColor(.85,.68,.39)
label(editor,14,8,200,"GameFontNormalLarge"):SetText("Edit Groups")
label(editor,14,35,390):SetText("Separate IDs with spaces. Use 123 to include or -123 to exclude.")
local scrollBox = CreateFrame("ScrollFrame","InventoryListGroupScroll",editor,"UIPanelScrollFrameTemplate")
scrollBox:SetPoint("TOPLEFT",12,-64)
scrollBox:SetPoint("BOTTOMRIGHT",-34,12)
local content = CreateFrame("Frame",nil,scrollBox)
content:SetSize(374,1)
scrollBox:SetScrollChild(content)
local noGroups = label(content,4,0,360,"GameFontNormal")
noGroups:SetText("Create a group with + Add in the inventory.")
local cards, drafts = {}, {}
local render, save
local picking, choices, headings = nil, {}, {}
local picker = CreateFrame("Frame",nil,content)
picker:SetWidth(364)
picker:Hide()
local tip = label(picker,0,0,364,"GameFontNormalSmall")

local function toggleItem(self)
    local tokens, included = {}, false
    for token in picking.manual:gmatch("[^,%s]+") do
        local id = tonumber(token:match("^%-?(%d+)$") or "")
        if id ~= self.itemID then
            tokens[#tokens+1] = token
        elseif token:sub(1,1) ~= "-" then
            included = true
        end
    end
    if not included then tokens[#tokens+1] = tostring(self.itemID) end
    picking.manual = table.concat(tokens," ")
    picker:GetParent().manual:SetText(picking.manual)
    render(false)
end

local function showItems(card)
    picker:SetParent(card)
    picker:ClearAllPoints()
    picker:SetPoint("TOPLEFT",5,-84)
    tip:SetText(#items == 0 and "Bags are empty." or "Click or Alt+click to toggle an item ID for all stacks.")
    local selected, seen, n = {}, {}, 0
    for token in picking.manual:gmatch("[^,%s]+") do
        if token:match("^%d+$") then selected[tonumber(token)] = true end
    end
    -- Use saved groups so toggling a draft ID never moves the row under the cursor.
    local groups = db.categories
    local row, sections = 0, 0
    for index,bucket in ipairs(groupItems(groups,allItems)) do
        table.sort(bucket,compare)
        local heading
        for _,item in ipairs(bucket) do
            if not seen[item.id] then
                seen[item.id] = true
                if not heading and #groups > 0 then
                    sections = sections+1
                    row = row+1
                    heading = headings[sections] or label(picker,2,0,360,"GameFontNormal")
                    headings[sections] = heading
                    heading:SetPoint("TOPLEFT",2,-24*row)
                    heading:SetText(groups[index] and groups[index].name or "Ungrouped")
                    heading:Show()
                end
                n = n+1
                local choice = choices[n]
                if not choice then
                    choice = CreateFrame("Button",nil,picker)
                    choices[n] = choice
                    choice:SetSize(364,24)
                    choice:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
                    choice.title = label(choice,2,0,360)
                    choice:SetScript("OnClick",toggleItem)
                end
                row = row+1
                choice:SetPoint("TOPLEFT",0,-24*row)
                choice.itemID = item.id
                local mark = selected[item.id] and "|cff66ff66[x]|r" or "[  ]"
                choice.title:SetText(mark.."  |T"..(item.icon or 134400)..":18|t  "..item.id.."  "..item.title)
                choice:Show()
            end
        end
    end
    for i=sections+1,#headings do headings[i]:Hide() end
    for i=n+1,#choices do choices[i]:Hide() end
    picker:SetHeight(24*(row+1))
    picker:Show()
    return picker:GetHeight()
end

editor:SetScript("OnHide",function() picking = nil end)
local function changeOrder(i,delta)
    local j = i+delta
    if not drafts[j] then return end
    drafts[i],drafts[j] = drafts[j],drafts[i]
    render(true)
end

local function createCard(i)
    local card = CreateFrame("Frame",nil,content)
    cards[i] = card
    card:SetWidth(374)
    local bg = card:CreateTexture(nil,"BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(.38,.29,.12,.22)
    local function field(key,title,y,width,limit)
        label(card,5,y,60,"GameFontNormal"):SetText(title)
        local box = input(73,y,width,card)
        box:SetMaxLetters(limit)
        box:SetScript("OnEscapePressed",box.ClearFocus)
        box:SetScript("OnTextChanged",function(self,user)
            if user then
                drafts[i][key] = self:GetText()
                render(false)
            end
        end)
        card[key] = box
    end
    field("name","Name",4,128,24)
    field("rule","Query",31,290,160)
    field("manual","Item IDs",58,190,0)
    card.pick = button(270,58,102,"From bags",function()
        if picking == drafts[i] then picking = nil else picking = drafts[i] end
        render(false)
        if picking then scrollBox:SetVerticalScroll(card.top) end
    end,card)
    card.up = button(207,4,40,"Up",function() changeOrder(i,-1) end,card)
    card.down = button(248,4,53,"Down",function() changeOrder(i,1) end,card)
    card.delete = button(302,4,70,"Delete",function(self)
        if self:GetText()~="Confirm" then self:SetText("Confirm") return end
        if picking == drafts[i] then picking = nil end
        table.remove(drafts,i)
        render(true)
    end,card)
    card.preview = label(card,6,86,360)
    card.preview:SetWordWrap(true)
    card.preview:SetHeight(0)
    return card
end

local function validateDraft(d,names,checkOnly)
    local name = strtrim(d.name)
    local key = lower(name)
    if key=="" or key=="all items" or key=="ungrouped" or name:find("|",1,true) then
        return nil,"Enter a valid group name."
    end
    if names[key] then return nil,"Duplicate group name." end
    names[key] = true
    local old = d.original
    local rule = strtrim(d.rule)
    local group = {name=name,rule=rule,ids={},collapsed=old.collapsed,
                   query=old.query or rule~=old.rule}
    if group.query then
        rules[group] = compile(rule)
        if not rules[group] then return nil,"Incomplete query." end
    end
    local explicit = {}
    for token in d.manual:gmatch("[^,%s]+") do
        local id = tonumber(token:match("^%-?(%d+)$") or "")
        if not id or id<1 or id>2147483647 or group.ids[id]~=nil then
            return nil,"Enter each positive item ID once, with a minus sign to exclude."
        end
        local include = token:sub(1,1)~="-"
        group.ids[id] = include
        if not checkOnly then
            explicit[#explicit+1] = (include and "+ " or "- ")..(getInfo(id) or "#"..id)
        end
    end
    if checkOnly then return group end
    local matches = {}
    for _,item in ipairs(items) do
        if belongs(item,group) then
            matches[#matches+1] = item.title.." x"..item.count.." (#"..item.id..")"
        end
    end
    local summary = #explicit>0 and ("Overrides  "..table.concat(explicit,", ").."\n") or ""
    return group,summary.."Bag matches ("..#matches..")  "..table.concat(matches,", ")
end

render = function(reload)
    local y,names,groups,valid = 0,{},{},true
    noGroups:SetShown(#drafts==0)
    if not picking then picker:Hide() end
    for i,d in ipairs(drafts) do
        local card = cards[i] or createCard(i)
        if reload then
            for _,key in ipairs({"name","rule","manual"}) do
                card[key]:ClearFocus()
                card[key]:SetText(d[key])
                card[key]:SetCursorPosition(0)
            end
            card.delete:SetText("Delete")
        end
        card.up:SetEnabled(i>1)
        card.down:SetEnabled(i<#drafts)
        local group,message = validateDraft(d,names)
        if group then groups[i]=group else valid=false end
        card.preview:SetText(group and message or ("|cffff7777"..message.."|r"))
        card.top = y
        card.pick:SetText(picking == d and "Done" or "From bags")
        local extra = picking == d and showItems(card) or 0
        card.preview:SetPoint("TOPLEFT",6,-86-extra)
        card:SetPoint("TOPLEFT",0,-y)
        card:SetHeight(96+extra+card.preview:GetStringHeight())
        card:Show()
        y = y+card:GetHeight()+7
    end
    for i=#drafts+1,#cards do cards[i]:Hide() end
    content:SetHeight(math.max(26,y))
    save:SetEnabled(valid)
    return valid and groups
end
save = button(222,8,90,"Save all",function()
    local groups = render(false)
    if not groups then return end
    db.categories = groups
    db.groupsChosen = true
    editor:Hide()
    offset = 0
    refresh()
end,editor)
button(314,8,90,"Cancel",function() editor:Hide() end,editor)
local function manualIDs(group)
    local ids = {}
    for id,include in pairs(group.ids) do ids[#ids+1] = include and id or -id end
    table.sort(ids)
    return table.concat(ids," ")
end

local function editGroups(groups)
    search:ClearFocus()
    categoryInput:ClearFocus()
    help:Hide()
    wipe(drafts)
    for i,group in ipairs(groups) do
        drafts[i] = {original=group,name=group.name,rule=group.rule,manual=manualIDs(group)}
    end
    editor:Show()
    render(true)
    scrollBox:SetVerticalScroll(0)
end
button(308,65,116,"Edit Groups",function() editGroups(db.categories) end)

-- Use numeric item classes so the preset also matches localized item names.
local function auctionGroups()
    local groups = {}
    for _,entry in ipairs({
        {2,"Weapons"},{4,"Armor"},{1,"Containers"},{3,"Gems"},
        {0,"Consumables"},{5,"Reagents"},{6,"Projectiles"},{7,"Trade Goods"},
        {8,"Item Enhancements"},{9,"Recipes"},{11,"Quivers"},{12,"Quest Items"},
        {13,"Keys"},{16,"Glyphs"},{17,"Battle Pets"},{18,"WoW Token"},
        {19,"Profession Equipment"},{15,"Miscellaneous"},
    }) do
        groups[#groups+1] = {name=entry[2],rule="class:"..entry[1],query=true,ids={}}
    end
    return groups
end

-- A single clipboard line. Hex keeps delimiters and WoW formatting out of the text.
local function encode(s)
    return (s:gsub(".",function(c) return string.format("%02x",c:byte()) end))
end
local function decode(s,limit)
    if #s%2~=0 or #s>limit*8 then return nil end
    local value = s:gsub("%x%x",function(pair) return string.char(tonumber(pair,16)) end)
    local _,letters = value:gsub("[^\128-\191]","")
    if value:find("%c") or letters>limit then return nil end
    return value
end
local function exportGroups(groups)
    local records = {"IL1:"..#groups}
    for _,g in ipairs(groups) do
        records[#records+1] = table.concat({g.query and "1" or "0",g.collapsed and "1" or "0",
            encode(g.name),encode(g.rule),(manualIDs(g):gsub(" ",","))},":")
    end
    return table.concat(records,";")..";END"
end
local function importGroups(text)
    if #text>100000 then return end
    local count,body = strtrim(text):match("^IL1:(%d+)(.*);END$")
    count = tonumber(count)
    if not count or count>200 then return end
    local groups,names = {},{}
    local pos = 1
    while pos<=#body do
        local start,stop,q,c,n,r,ids = body:find(";([01]):([01]):(%x+):(%x*):([%d,%-]*)",pos)
        if start~=pos or #groups>=count then return end
        local name,rule = decode(n,24),decode(r,160)
        if not name or not rule then return end
        local original = {query=q=="1",collapsed=c=="1",rule=rule}
        local group = validateDraft({original=original,name=name,rule=rule,manual=ids},names,true)
        if not group then return end
        groups[#groups+1] = group
        pos = stop+1
    end
    if #groups==count then return groups end
end

local setupPanel = CreateFrame("Frame",nil,f,"BackdropTemplate")
setupPanel:Hide()
setupPanel:SetPoint("TOPLEFT",8,-32)
setupPanel:SetPoint("BOTTOMRIGHT",-8,8)
setupPanel:SetFrameLevel(f:GetFrameLevel()+20)
setupPanel:EnableMouse(true)
setupPanel:SetBackdrop(f:GetBackdrop())
setupPanel:SetBackdropColor(.035,.045,.065,1)
setupPanel:SetBackdropBorderColor(.85,.68,.39)
label(setupPanel,18,14,280,"GameFontNormalLarge"):SetText("Group setup")
label(setupPanel,18,50,386):SetText("Start with an empty list or group items by Auction House category.")
label(setupPanel,18,118,386):SetText("Review changes in Edit Groups. Save all replaces your groups.")
label(setupPanel,18,142,386):SetText("Cancel keeps your saved groups.")
label(setupPanel,18,194,386,"GameFontNormal"):SetText("Share groups")
label(setupPanel,18,220,386):SetText("Export and copy with Ctrl+C, or paste a code below with Ctrl+V.")
local code = input(24,252,370,setupPanel)
code:SetMaxLetters(0)
local feedback = label(setupPanel,18,322,386)
local function closeSetup()
    code:ClearFocus()
    code:SetText("")
    feedback:SetText("")
    setupPanel:Hide()
end
local function review(groups)
    closeSetup()
    editGroups(groups)
end
button(312,14,90,"Close",closeSetup,setupPanel)
button(18,84,180,"Start from scratch",function()
    if #db.categories>0 then review({}) else
        db.groupsChosen = true
        closeSetup()
    end
end,setupPanel)
button(206,84,194,"Auction House groups",function() review(auctionGroups()) end,setupPanel)
button(18,288,180,"Export saved groups",function()
    local value = exportGroups(db.categories)
    if #db.categories>200 or #value>100000 then
        feedback:SetText("Too large to share (200 groups or 100,000 characters).")
        return
    end
    code:SetText(value)
    code:SetFocus()
    code:HighlightText()
    feedback:SetText("Press Ctrl+C to copy the selected code.")
end,setupPanel)
button(206,288,194,"Preview import",function()
    local ok,groups = pcall(importGroups,code:GetText())
    if ok and groups then review(groups) else
        feedback:SetText("Invalid or incomplete code. Check the copy and try again.")
    end
end,setupPanel)
local function showSetup()
    if editor:IsShown() then return end
    search:ClearFocus()
    categoryInput:ClearFocus()
    help:Hide()
    setupPanel:Show()
end
button(122,7,104,"Group setup",showSetup)


local function alignRight(widget,x,y)
    widget:ClearAllPoints()
    widget:SetPoint("TOPRIGHT",x,-y)
end

local function header(key,title,x,w)
    local b = button(x,96,w,title,function()
        if db.sort == key then db.desc = not db.desc
        else db.sort, db.desc = key, key ~= "name" end
        offset = 0
        refresh()
    end)
    if key == "name" then
        b:SetPoint("TOPRIGHT",-223,-96)
    else
        alignRight(b,x+w-438,96)
    end
    headers[key] = {button=b,title=title}
end
header("name","Item",48,167)
header("quality","Quality",216,98)
header("vendor","Vendor",315,109)

local function vendorText(value)
    if value <= 0 then return "-" end
    local gold = math.floor(value / 10000)
    local silver = math.floor(value / 100) % 100
    local copper = value % 100
    local result = gold > 0 and gold.."|cffffd700g|r " or ""
    if silver > 0 then result = result..silver.."|cffc7c7cfs|r " end
    if copper > 0 then result = result..copper.."|cffeda574c|r" end
    return result
end

local function tooltip(row)
    local item = row.item
    if not item then return end
    GameTooltip:SetOwner(row,"ANCHOR_LEFT")
    GameTooltip:SetBagItem(item.bag,item.slot)
    GameTooltip:Show()
end
-- Keep Blizzard's native bag click and drag handlers intact. Classic reads
-- the bag from the parent ID and the slot from the button ID.
local function createSlot(row,index)
    local slot = CreateFrame("Button","InventoryListSlot"..index,row,"ContainerFrameItemButtonTemplate")
    slot:ClearAllPoints()
    slot:SetAllPoints(row)
    slot:SetFrameLevel(row:GetFrameLevel()+1)
    slot:RegisterForClicks("LeftButtonUp","RightButtonUp")
    slot:RegisterForDrag("LeftButton")
    slot:SetAlpha(0)
    slot:SetScript("OnEnter",function()
        row:LockHighlight()
        tooltip(row)
    end)
    local function leave()
        row:UnlockHighlight()
        if GameTooltip:IsOwned(row) then GameTooltip:Hide() end
    end
    slot:SetScript("OnLeave",leave)
    slot:SetScript("OnHide",leave)
    return slot
end

local function rowLeftClick(row)
    local item = row.item
    if not item or C.GetContainerItemID(item.bag,item.slot) ~= item.id then scan() return end
    if not (item.link and HandleModifiedItemClick(item.link)) then
        C.PickupContainerItem(item.bag,item.slot)
    end
end

-- Separate header buttons keep item clicks and drag handlers off group rows.
local sections = {}
local function createRow(i)
    local section = CreateFrame("Button",nil,f)
    section:RegisterForDrag("LeftButton")
    section:SetScript("OnReceiveDrag",storeCursorItem)
    sections[i] = section
    section:SetPoint("TOPLEFT",14,-123-(i-1)*26)
    section:SetPoint("TOPRIGHT",-14,-123-(i-1)*26)
    section:SetHeight(26)
    local tint = section:CreateTexture(nil,"BACKGROUND")
    tint:SetAllPoints()
    tint:SetColorTexture(.38,.29,.12,.58)
    section.title = label(section,7,1,325,"GameFontNormal")
    section.title:SetPoint("TOPRIGHT",-8,-1)
    section:SetScript("OnClick",function(self)
        self.group.collapsed = not self.group.collapsed
        refresh()
    end)

    local r = CreateFrame("Button",nil,f)
    rows[i] = r
    r:SetPoint("TOPLEFT",14,-123-(i-1)*26)
    r:SetPoint("TOPRIGHT",-14,-123-(i-1)*26)
    r:SetHeight(26)
    local bg = r:CreateTexture(nil,"BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(.45,.58,.76,i%2==0 and .12 or .05)
    local highlight = r:CreateTexture(nil,"HIGHLIGHT")
    highlight:SetAllPoints()
    highlight:SetColorTexture(1,.8,.3,.16)
    r.icon = r:CreateTexture(nil,"ARTWORK")
    r.icon:SetPoint("LEFT",34,0)
    r.icon:SetSize(22,22)
    r.title = label(r,62,1,246,"GameFontHighlight")
    r.quality = label(r,313,1,96)
    r.count = label(r,2,1,26)
    r.title:SetPoint("TOPRIGHT",-212,-1)
    alignRight(r.quality,-111,1)
    r.vendor = label(r,0,1,105)
    alignRight(r.vendor,-4,1)
    r.vendor:SetJustifyH("RIGHT")
    r.quality:SetJustifyH("CENTER")
    r.count:SetJustifyH("RIGHT")
    r.slot = createSlot(r,i)
    r:RegisterForClicks("LeftButtonUp")
    r:RegisterForDrag("LeftButton")
    r:SetScript("OnClick",rowLeftClick)
    r:SetScript("OnDragStart",rowLeftClick)
    r:SetScript("OnReceiveDrag",rowLeftClick)
    r:SetScript("OnEnter",tooltip)
    r:SetScript("OnLeave",function() GameTooltip:Hide() end)
    r:SetScript("OnHide",function(self)
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
end

for i=1,pageSize do createRow(i) end

local hint = label(f,16,524,405)
local empty = label(f,20,260,398,"GameFontNormal")
empty:ClearAllPoints()
empty:SetPoint("CENTER")
empty:SetJustifyH("CENTER")
local function setAllCollapsed(collapsed)
    db.collapsed = collapsed
    for _,group in ipairs(db.categories) do group.collapsed = collapsed end
    offset = 0
    refresh()
end
local expandAll = button(14,494,110,"Expand all",function() setAllCollapsed(false) end)
local collapseAll = button(128,494,110,"Collapse all",function() setAllCollapsed(true) end)
local range = label(f,250,494,170)
range:SetJustifyH("RIGHT")
expandAll:ClearAllPoints()
expandAll:SetPoint("BOTTOMLEFT",14,39)
collapseAll:ClearAllPoints()
collapseAll:SetPoint("LEFT",expandAll,"RIGHT",4,0)
range:ClearAllPoints()
range:SetPoint("BOTTOMRIGHT",-18,39)
hint:ClearAllPoints()
hint:SetPoint("BOTTOMLEFT",16,9)
hint:SetPoint("BOTTOMRIGHT",-30,9)

local grip = CreateFrame("Button",nil,f)
grip:SetSize(22,22)
grip:SetPoint("BOTTOMRIGHT",-4,4)
grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
local resizing = false
grip:SetScript("OnMouseDown",function(_,buttonName)
    if buttonName ~= "LeftButton" then return end
    resizing = true
    f:StartSizing("BOTTOMRIGHT")
end)
local function finishResize()
    if not resizing then return end
    resizing = false
    f:StopMovingOrSizing()
    if db then db.width,db.height = f:GetSize() end
end
grip:SetScript("OnMouseUp",finishResize)
grip:SetScript("OnHide",finishResize)

f:SetScript("OnSizeChanged",function(_,width,height)
    -- Reserve 123 pixels above the list and 63 below it.
    local count = math.max(1,math.floor((height-186)/26))
    if count == pageSize then return end
    pageSize = count
    for i=#rows+1,count do createRow(i) end
    if f:IsShown() then refresh() end
end)
local function scroll(n)
    offset = offset+n
    refresh()
end
f:EnableMouseWheel(true)
f:SetScript("OnMouseWheel",function(_,delta) scroll(-delta*3) end)

refresh = function()
    if not db then return end
    if editor:IsShown() then render(false) end
    if #db.categories>0 then

        hint:SetText("Click a group to fold it. The first matching group gets the stack.")
    else
        hint:SetText("Enter a group name beside + Add. Current search becomes its rule.")
    end
    local visible = {}
    if not filter then
        hint:SetText("Incomplete search. Try (armor || weapon) & !junk")
    elseif search:HasFocus() then
        hint:SetText("AND &    OR ||    NOT !      Try (armor || weapon) & !junk & 10-30")
    end
    local groups = db.categories
    local buckets = groupItems(groups,filter)
    local searching = strtrim(search:GetText()) ~= ""
    local grouped = #groups>0
    expandAll:SetEnabled(grouped and not searching)
    collapseAll:SetEnabled(grouped and not searching)
    for index,bucket in ipairs(buckets) do
        local group = groups[index] or db
        local folded = grouped and group.collapsed and not searching
        if grouped and (#bucket>0 or (not searching and groups[index])) then
            visible[#visible+1] = {section=group,index=index,size=#bucket,folded=folded}
        end
        if not folded then
            table.sort(bucket,compare)
            for _,item in ipairs(bucket) do visible[#visible+1] = item end
        end
    end
    for key,h in pairs(headers) do
        h.button:SetText(h.title..(key == db.sort and (db.desc and " v" or " ^") or ""))
    end
    offset = math.max(0,math.min(offset,#visible-pageSize))
    range:SetText(("%d-%d of %d rows"):format(#visible>0 and offset+1 or 0,math.min(#visible,offset+pageSize),#visible))
    status:SetText(("%d / %d slots used    %d free"):format(#items,capacity,capacity-#items))
    empty:SetText(#items == 0 and "Bags are empty" or "No matching items")
    empty:SetShown(#visible==0)
    for i,r in ipairs(rows) do
        local entry = i <= pageSize and visible[offset+i] or nil
        local section = sections[i]
        section:SetShown(entry ~= nil and entry.section ~= nil)
        local item = entry
        if entry and entry.section then
            item = nil
            section.group,section.index = entry.section,entry.index
            local custom = entry.index<=#groups
            local prefix = searching and "" or (entry.folded and "[+]  " or "[-]  ")
            section.title:SetText(prefix..(custom and entry.section.name or "Ungrouped").."  ("..entry.size..")")
            section:SetEnabled(not searching)
        end
        r.item = item
        if item then
            r:SetID(item.bag)
            r.slot:SetID(item.slot)
            -- The native template can start hidden independently of its parent.
            r.slot:Enable()
            r.slot:Show()
        else
            r.slot:Hide()
        end
        r:SetShown(item ~= nil)
        if item then
            r.icon:SetTexture(item.icon or 134400)
            r.title:SetText(item.title)
            local color = ITEM_QUALITY_COLORS[item.quality] or NORMAL_FONT_COLOR
            r.title:SetTextColor(color.r,color.g,color.b)
            r.quality:SetText(item.rarity)
            r.vendor:SetText(vendorText(item.vendor))
            r.count:SetText(item.count>1 and item.count.."x" or "")
            r:SetAlpha(item.locked and .5 or 1)
            if GameTooltip:IsOwned(r) then tooltip(r) end
        end
    end
end
search:SetScript("OnTextChanged",function(self)
    filter = compile(self:GetText())
    offset = 0
    refresh()
end)
search:SetScript("OnEditFocusGained",refresh)
search:SetScript("OnEditFocusLost",refresh)

local waiting = {}
scan = function()
    wipe(items)
    wipe(waiting)
    capacity = 0
    for bag=0,lastBag do
        local slots = C.GetContainerNumSlots(bag) or 0
        capacity = capacity+slots
        for slot=1,slots do
            local info = C.GetContainerItemInfo(bag,slot)
            if info and info.itemID then
                local id, link = info.itemID,info.hyperlink
                local title,_,quality,level,required,kind,subtype,_,loc,_,sellPrice,class,_,bind,_,_,reagent = getInfo(link or id)
                local count = info.stackCount or 1
                if not title then waiting[id] = true end
                title = title or (link and link:match("%[(.-)%]")) or ("Item #"..id)
                quality = info.quality or quality or -1
                local rarity = _G["ITEM_QUALITY"..quality.."_DESC"] or ""
                items[#items+1] = {
                    id=id, bag=bag, slot=slot, link=link, icon=info.iconFileID,
                    title=title, name=lower(title), quality=quality, rarity=rarity,
                    count=count, locked=info.isLocked,
                    vendor=info.hasNoValue and 0 or (sellPrice or 0) * count,
                    level=level, required=required, bind=bind, bound=info.isBound,
                    type=lower(kind or ""), subtype=lower(subtype or ""), class=class, reagent=reagent,
                    equip=lower(_G[loc or ""] or ""),
                    gear=loc and loc~="" and loc~="INVTYPE_NON_EQUIP" and loc~="INVTYPE_BAG" and loc~="INVTYPE_QUIVER",
                    search=lower(table.concat({title,kind or "",subtype or "",rarity,tostring(id)}," "))
                }
            end
        end
    end
    refresh()
end
f:SetScript("OnShow",function()
    scan()
    if not db.groupsChosen and #db.categories==0 then showSetup() end
end)
f:SetScript("OnHide",function()
    closeSetup()
    help:Hide()
    editor:Hide()
    search:ClearFocus()
    categoryInput:ClearFocus()
end)

local function toggle()
    f:SetShown(not f:IsShown())
end

-- Redirect only carried bags. Keep bank bag calls and native mode intact.
local function redirect(name,action,single)
    local original = _G[name]
    if type(original) ~= "function" then return end
    _G[name] = function(...)
        local bag = ...
        if db.native or (single and (type(bag) ~= "number" or bag<0 or bag>lastBag)) then
            return original(...)
        end
        action()
    end
end
local function open() f:Show() end
local function hide() f:Hide() end
local function setup()
    InventoryListDB = InventoryListDB or {categories={},sort="name",desc=false}
    db = InventoryListDB
    if db.sort=="member" or db.sort=="count" then db.sort,db.desc="name",false end
    -- Preserve extra width from user resizing when switching to the compact layout.
    if not db.compactWidthApplied then
        if db.width then db.width = math.max(438, db.width - 100) end
        db.compactWidthApplied = true
    end
    if db.width and db.height then
        f:SetSize(math.max(438,math.min(db.width,UIParent:GetWidth())),
                  math.max(455,math.min(db.height,UIParent:GetHeight())))
    end
    redirect("ToggleAllBags",toggle)
    redirect("ToggleBackpack",toggle)
    redirect("ToggleBag",toggle,true)
    redirect("OpenAllBags",open)
    redirect("OpenBackpack",open)
    redirect("OpenBag",open,true)
    for _,name in ipairs({"CloseAllBags","CloseBackpack"}) do
        if type(_G[name])=="function" then hooksecurefunc(name,hide) end
    end
    SLASH_INVENTORYLIST1 = "/il"
    SLASH_INVENTORYLIST2 = "/inventorylist"
    SlashCmdList.INVENTORYLIST = function(msg)
        if msg == "native" then
            hide()
            db.native = true
            OpenAllBags()
        elseif msg == "list" then
            CloseAllBags()
            db.native = false
            open()
        else
            toggle()
        end
    end
end

local pending = false
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:RegisterEvent("ITEM_LOCK_CHANGED")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:SetScript("OnEvent",function(_,event,id,success)
    if event=="PLAYER_LOGIN" then setup() return end
    if not f:IsShown() or pending then return end
    if event=="GET_ITEM_INFO_RECEIVED" and (not success or not waiting[id]) then return end
    pending = true
    C_Timer.After(0,function()
        pending = false
        if f:IsShown() then scan() end
    end)
end)
