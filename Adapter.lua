local _, NS = ...
local Adapter = {}
NS.Adapter = Adapter

-- Permanent post-hooks dispatch only to the current Connect generation.
local active
local hooked = setmetatable({}, {__mode="k"})
local BATCH, RETRY, REFRESH, LIFETIME = 8, 3, 15, 60

local function readable(v)
    return not issecretvalue or not issecretvalue(v)
end

local function object(v)
    if readable(v) and type(v) == "table" then return v end
end

local function field(t, k)
    if object(t) then
        local v = t[k]
        if readable(v) then return v end
    end
    return nil
end

local function number(n)
    return readable(n) and type(n) == "number" and n > -math.huge and n < math.huge
end

local function id(n)
    if number(n) and n >= 1 and n <= 2147483647 and n % 1 == 0 then return n end
end

local function native(m)
    if id(m) and m < 100000 then return m end
end

local function name(v)
    if not readable(v) or type(v) ~= "string" or #v > 1024 then return end
    v = v:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^%s*(.-)%s*$")
    if v ~= "" and #v <= 180 and not v:find("[%c%[%];/|]") then return v end
end

local function point(m, x, y)
    if native(m) and number(x) and number(y) and x >= 0 and x <= 1 and y >= 0 and y <= 1
        and (x ~= 0 or y ~= 0) then return {mapID=m, x=x, y=y} end
end

local function coord(v)
    if not readable(v) then return end
    if type(v) == "string" then v = tonumber(v) end
    if number(v) then return v > 1 and v / 10000 or v end
end

local function library(key)
    local ok, lib = pcall(LibStub, key, true)
    if ok then return object(lib) end
end

local function database()
    local ace = library("AceAddon-3.0")
    if not ace then return end
    local ok, addon = pcall(ace.GetAddon, ace, "RareScanner", true)
    if ok then return object(field(addon, "db")) end
end

local supported = {[16001]=true, [11509]=true, [20506]=true, [50504]=true, [120107]=true}

local function available()
    local interface = select(4, GetBuildInfo())
    return readable(interface) and supported[interface] and type(hooksecurefunc) == "function"
        and type(field(RSOverlayMixin, "OnAcquired")) == "function" and database() ~= nil
end

function Adapter.IsAvailable(ctx)
    local ok, ready = pcall(available)
    return ok and ready == true
end

local function live(s)
    return s and active == s and s.ctx.IsCurrent() == true
end

local function area()
    return type(field(RSOverlayMixin, "SetInside")) == "function"
end

local function changed(s, location, evicted)
    if location and s.zone and s.zone.keys and not s.zone.keys[location]
        and not s.zone.keys[evicted] then return end
    s.prepared, s.pending = nil, nil
    -- One signal per redraw, including a burst of group members.
    if not s.dirty and not InCombatLockdown() then
        s.dirty = true
        s.ctx.Invalidate("rare_map")
    end
end

local function key(npc, map)
    return npc .. ":" .. map
end

-- Separate FIFO limits keep ordinary browsing from evicting complete overlays.
local function store(limit)
    return {limit=limit, cursor=1, queue={}, data={}}
end

local function put(cache, k, v)
    local old
    if not cache.data[k] then
        old = cache.queue[cache.cursor]
        if old then cache.data[old] = nil end
        cache.queue[cache.cursor] = k
        cache.cursor = cache.cursor % cache.limit + 1
    end
    cache.data[k] = v
    return old
end

local nonStatic = {"custom","worldmap","isDiscovered","foundTime"}
local function staticPin(s, poi)
    if field(poi, "isNpc") ~= true then return end
    for _, flag in ipairs(nonStatic) do
        if not readable(poi[flag]) or poi[flag] then return end
    end
    local npc, m = id(poi.entityID), native(poi.mapID)
    local p = point(m, poi.x, poi.y)
    if not npc or not p then return end
    local k = key(npc, m)
    local prior = s.pins.data[k]
    local areaData = s.areas.data[k]
    if (areaData and areaData.spots) or (prior and prior.x == poi.x and prior.y == poi.y) then return end
    changed(s, k, put(s.pins, k, p))
end

local function onPin(s, _, poi, provider)
    if not area() or not readable(provider) or not provider or not object(poi) then return end
    if field(poi, "isGroup") then
        for _, child in pairs(object(poi.POIs) or {}) do staticPin(s, child) end
    else
        staticPin(s, poi)
    end
end

local function rememberArea(s, poi, k, list)
    if not readable(poi.custom) or poi.custom then return end
    local prior = s.areas.data[k]
    if prior and not prior.spots then prior = nil end
    local count, n, spots = 0, 0
    for index, v in pairs(list) do
        count = count + 1
        if count > 512 then return staticPin(s, poi) end
        if number(index) and readable(v) and type(v) == "string" and #v == 9
            and v ~= "0000-0000" and v:match("^%d%d%d%d%-%d%d%d%d$") then
            n = n + 1
            if not spots and (not prior or prior.spots[n] ~= v) then
                spots = {}
                for i = 1, n-1 do spots[i] = prior.spots[i] end
            end
            if spots then spots[n] = v end
        end
    end
    if n == 0 then return staticPin(s, poi) end
    if not spots then
        if n == #prior.spots then return end
        spots = {}
        for i = 1, n do spots[i] = prior.spots[i] end
    end
    changed(s, k, put(s.areas, k, {spots=spots}))
end

local function overlays(db)
    return object(field(field(db, "char"), "overlayActive"))
end

local function onOverlay(s, _, x, y, _, _, blue, source, group)
    local list
    if area() then
        if not object(x) then return end
        list, source, group = x, blue, source
    end
    if not object(source) or not readable(group) then return end
    local poi = group and source or field(source, "POI") or source
    local npc = id(field(poi, "entityID"))
    local record = npc and object(field(overlays(s.db), npc))
    if not record or not readable(poi.isNpc) then return end
    local mark = s.marks[npc]
    if not mark or mark.record ~= record or mark.npc ~= (poi.isNpc == true) then
        mark = {record=record, npc=poi.isNpc == true, icons={}}
        s.marks[npc] = mark
        changed(s)
    end
    local m = native(poi.mapID)
    if not mark.npc then
        if list and m then
            local location = s.areas.data[key(npc,m)]
            if location and location.spots then
                location.spots, location.points = nil, nil
                changed(s)
            end
        end
        return
    end
    local label = name(poi.name) or mark.name
    if label ~= mark.name or (m and m ~= mark.map) then
        mark.name, mark.map = label, m or mark.map
        changed(s)
    end
    if not m then return end
    if list then return rememberArea(s, poi, key(npc,m), list) end
    local p = point(m, coord(x), coord(y))
    if p then
        local token = m .. ":" .. p.x .. ":" .. p.y
        if not mark.icons[token] then
            mark.icons[token] = p
            changed(s)
        end
    end
end

-- Only read active IDs from the two potentially large host databases.
local function marked(s, m, collect)
    local ctx, global = s.ctx, field(s.db, "global")
    local records, locale = overlays(s.db) or {}, GetLocale()
    if not readable(locale) or type(locale) ~= "string" then return {} end
    local saved = ctx.GetMarks()
    local dirty = not object(saved) or saved.locale ~= locale or not object(saved.names)
    if dirty then saved = {locale=locale, names={}, maps={}} end
    if not object(saved.maps) then saved.maps, dirty = {}, true end
    local labels = field(field(global, "rare_names"), locale)
    local found = field(global, "rares_found")
    local rows = {}
    for npc, seen in pairs(s.marks) do
        if seen.record ~= field(records, npc) then s.marks[npc] = nil end
    end
    for npc in pairs(saved.names) do
        if not object(field(records, npc)) then saved.names[npc], dirty = nil, true end
    end
    for npc in pairs(saved.maps) do
        if not saved.names[npc] then saved.maps[npc], dirty = nil, true end
    end
    for npc, record in pairs(records) do
        if id(npc) and object(record) then
            local seen = s.marks[npc]
            if seen then
                local label = seen.npc and (seen.name or saved.names[npc] or true) or nil
                local map = seen.npc and (seen.map or saved.maps[npc]) or nil
                if label ~= saved.names[npc] or map ~= saved.maps[npc] then
                    saved.names[npc], saved.maps[npc], dirty = label, map, true
                end
            end
            if collect and (not seen or seen.npc) then
                local sight = field(found, npc)
                if saved.names[npc] or sight then
                    local label = name(field(labels,npc)) or name(saved.names[npc])
                    if label then
                        rows[#rows+1] = {npc=npc, name=label, map=m, icons=seen and seen.icons,
                            other=native(saved.maps[npc]) or native(field(sight, "mapID"))}
                    end
                end
            end
        end
    end
    if dirty and live(s) then ctx.SaveMarks(saved) end
    return rows
end

-- These are RareScanner catalogue keys. Never send a synthetic wing to C_Map
-- for a spawn lookup or to the optional NPC database.
local wings = {
    [33]={100003}, [34]={100020}, [36]={100001}, [43]={100002}, [47]={100004}, [90]={100006},
    [109]={100005,100022}, [129]={100045}, [189]={100007,100033,100034,100035}, [209]={100010},
    [229]={100009,100012}, [230]={100008}, [329]={100011,100036}, [349]={100015},
    [429]={100013,100014,100032}, [2959]={100044}, [2970]={100027}, [2974]={100030,100042},
    [2999]={100023}, [3001]={100031}, [3039]={100028},
}

local function noop() end
local function description(self) return self end
local ignore = {
    SetTag=noop, SetScrollMode=noop, SetEnabled=noop, SetResponder=noop, SetOnEnter=noop,
    CreateDivider=noop, CreateButton=description, CreateTitle=description, CreateCheckbox=description,
}

local function menuText(text)
    if not readable(text) or type(text) ~= "string" then return "" end
    return (text:gsub("|T.-|t",""):gsub("|A.-|a",""):match("^%s*(.-)%s*$"))
end

local function labels()
    local ace = library("AceLocale-3.0")
    if ace then
        local ok, t = pcall(ace.GetLocale, ace, "RareScanner", true)
        if ok then return object(t) end
    end
end

-- Collect descriptions on a hidden, inert dropdown. Nothing selects a menu
-- item, runs a predicate or responder, or initializes the real map button.
local function readMenu(m, rows, translations)
    local usedParent
    local map = {GetMapID=function() usedParent = true; return m end}
    local owner = {GetParent=function() return map end, IsShown=function() return false end}
    RSWorldMapButtonMixin.SetupMenu(owner)
    -- Era/TBC/Mists capture WorldMapFrame:GetMapID() on the owner. Never
    -- enumerate a different zone or change the player's map to force a match.
    -- Other hosts can read our requested map directly from the parent.
    local captured = owner.mapID
    if not readable(captured) or (captured ~= m and (captured ~= nil or not usedParent)) then return end
    local function label(k)
        -- AceLocale can write missing keys through __index.
        local v = translations and rawget(translations, "MAP_MENU_" .. k)
        if readable(v) and type(v) == "string" then return v end
    end
    local complete, start = {}, #rows
    local seen, filtered, showing, enabled, title, pending, bad
    local root, npcs, filter, other = {}, {}, {}, {}
    for _, node in ipairs({root,npcs,filter,other}) do setmetatable(node, {__index=ignore}) end
    function root:CreateButton(text)
        local titleText = menuText(text)
        if seen and titleText == (label("CONTAINERS") or "Containers") then error(complete,0) end
        if titleText ~= (label("RARE_NPCS") or "NPCs") then return ignore end
        if seen then bad = true end
        seen = true
        return npcs
    end
    function npcs:CreateTitle(text)
        local t = menuText(text)
        if t == label("SHOW") then showing = true end
        if t == label("FILTER") then title = true end
        return ignore
    end
    function npcs:CreateCheckbox(text)
        if menuText(text) == label("SHOW_RARE_NPCS") then enabled = true end
        return ignore
    end
    function npcs:CreateButton(text)
        local t = menuText(text)
        if t ~= (label("FILTER_NPCS") or "Filter NPCs") and (translations or t ~= "Filter") then
            return other
        end
        if filtered then bad = true end
        filtered = true
        return filter
    end
    function other:CreateCheckbox()
        bad = true
        return ignore
    end
    function filter:CreateCheckbox(text)
        local t = menuText(text)
        local raw, digits = t:match("^(.-)%s+%((%d+)%)$")
        if t:match("^%d+$") then
            pending = true
        elseif not digits or not id(tonumber(digits)) then
            bad = true
        else
            local safe = name(raw)
            if safe then rows[#rows+1] = {map=m, npc=tonumber(digits), name=safe} end
        end
        return ignore
    end
    local ok, reason = pcall(owner.menuGenerator, owner, root)
    if not ok and reason ~= complete then return end
    if bad or not seen or not (filtered or (showing and enabled and not title)) then return end
    if #rows == start and not pending then
        if title then return end
        if native(m) and C_Map.GetMapArtID and not id(C_Map.GetMapArtID(m)) then pending = true end
    end
    return true, pending
end

local function catalogue(m, instance)
    local rows, visited, text = {}, {}, labels()
    local unresolved, failed
    local function add(map)
        if failed or not id(map) or visited[map] then return end
        visited[map] = true
        local valid, pending = readMenu(map, rows, text)
        if not valid then failed = true end
        if pending then unresolved = true end
    end
    local info = instance and m and C_Map.GetMapInfo and C_Map.GetMapInfo(m)
    local kind = field(info, "mapType")
    local dungeon = field(field(Enum, "UIMapType"), "Dungeon")
    -- The reported player map can still be outdoors at the instance portal.
    if m and (not instance or not number(kind) or not number(dungeon) or kind >= dungeon) then
        add(m)
        local group = instance and C_Map.GetMapGroupID and id(C_Map.GetMapGroupID(m))
        if group and C_Map.GetMapGroupMembersInfo then
            for _, member in ipairs(object(C_Map.GetMapGroupMembersInfo(group)) or {}) do
                add(native(field(member,"mapID")))
            end
        end
    end
    for _, wing in ipairs(wings[instance] or {}) do add(wing) end
    if failed or not next(visited) or (unresolved and #rows == 0) then return end
    return rows, unresolved
end

local function zoneRows(s, m, instance, now)
    if not (m or instance) or type(field(RSWorldMapButtonMixin,"SetupMenu")) ~= "function"
        or type(field(DropdownButtonMixin,"SetupMenu")) ~= "function" then return end
    local z = s.zone
    if not z or z.map ~= m or z.instance ~= instance or now >= z.expires then
        local ok, rows, pending = pcall(catalogue, m, instance)
        if not ok then rows = nil end
        z = {map=m, instance=instance, rows=rows,
            expires=now + ((pending or not rows) and RETRY or REFRESH)}
        if rows then
            z.keys = {}
            for _, row in ipairs(rows) do z.keys[key(row.npc,row.map)] = true end
        end
        s.zone = z
    end
    return z.rows
end

-- The older Explorer draws icons on a unit surface. Exit before the handler
-- touches item groups. Reject partial data on any other exception.
local function iconPoints(npc, m)
    local selectRow = field(RSExplorerRareList, "OnElementSelectionChanged")
    if type(selectRow) ~= "function" or area() then return end
    local art = id(C_Map.GetMapArtID(m))
    if not art then return end
    local function one() return 1 end
    local map = {GetWidth=one, GetHeight=one, mapID=m, mapArtID=art}
    local points, done, selected = {}, {}
    local icon = {Show=noop, GetParent=function() return map end,
        Texture={SetVertexColor=noop,SetTexture=noop,SetDrawLayer=noop}}
    function icon:SetPoint(_, _, _, x, y)
        if not number(x) or not number(y) then error("Invalid icon") end
        if x == 0 and y == 0 then return end
        points[#points+1] = assert(point(map.mapID,x,-y))
    end
    local detail = {Show=noop, SetMapAndLayer=noop, SetAllPoints=noop}
    local function pool(item)
        return {Acquire=function() return item end, ReleaseAll=noop}
    end
    map.detailLayerPool, map.iconsPool, map.overlayIconsPool = pool(detail), pool(icon), pool(icon)
    local parent = {
        RareInfo={Name={SetText=noop}, Map=map, AchievementIcon={Show=noop,Hide=noop}},
        lootItemsPool={ReleaseAll=function() error(done,0) end},
    }
    local selection = {Selected={Show=function() selected = true end}}
    local list = {mapID=m, GetParent=function() return parent end,
        scrollView={FindFrame=function() return selection end}}
    local ok, err = pcall(selectRow, list, {entityID=npc, isNpc=true, name=""}, true)
    if (ok or err == done) and (selected or #points > 0) and native(map.mapID) and id(map.mapArtID) then
        return points
    end
end

local function questPoints(ctx, npc, m)
    local data, problem = ctx.NpcMapPoints(npc, m)
    if not readable(data) or not readable(problem) or problem then return nil, RETRY end
    if data == nil then return nil, REFRESH end
    if not object(data) then return nil, RETRY end
    local values = {}
    for _, v in ipairs(data) do
        if field(v, "mapID") == m then
            local p = point(m, v.x, v.y)
            if p then values[#values+1] = p end
        end
    end
    if #data > 0 and #values == 0 then return nil, RETRY end
    return values
end

local function decode(location, m)
    local seen, result = {}, {}
    for _, spot in ipairs(location.spots) do
        if not seen[spot] then
            seen[spot] = true
            result[#result+1] = point(m, tonumber(spot:sub(1,4))/10000, tonumber(spot:sub(6))/10000)
        end
    end
    location.points = result
    return result
end


local function location()
    local m, instance
    if C_Map and C_Map.GetBestMapForUnit then m = native(C_Map.GetBestMapForUnit("player")) end
    if GetInstanceInfo then
        local _, kind, _, _, _, _, _, n = GetInstanceInfo()
        if readable(kind) and kind == "party" then instance = id(n) end
    end
    return m, instance
end

-- Cache provider lookups separately from pin observations. A failed read is
-- eligible for a short retry. A missing optional record waits one menu cycle.
local function spawns(s, job, npc, m)
    if not native(m) then return end
    local k = key(npc,m)
    local loc = s.area and s.areas.data[k]
    local pin = s.area and s.pins.data[k]
    if loc and loc.spots then
        if loc.points then return loc.points end
        pin = nil
    else
        local prior = s.cache[k]
        if prior and (not prior.retry or job.now < prior.retry) then
            if prior.retry then job.expires = math.min(job.expires,prior.retry) end
            return prior.points, pin
        end
    end
    if s.left == 0 then
        job.deferred = true
        return nil, pin
    end
    s.left = s.left - 1
    if loc and loc.spots then return decode(loc,m) end
    local ok, points, delay
    if s.area then
        ok, points, delay = pcall(questPoints, s.ctx, npc, m)
    else
        ok, points = pcall(iconPoints, npc, m)
    end
    if not ok or not points then
        local retry = job.now + (delay or RETRY)
        job.expires = math.min(job.expires,retry)
        s.cache[k] = {retry=retry}
        return nil, pin
    end
    s.cache[k] = {points=points}
    return points, pin
end

local function insert(group, p)
    if not p then return end
    local token = p.mapID .. ":" .. p.x .. ":" .. p.y
    if not group.seen[token] then
        group.seen[token] = true
        group.points[#group.points+1] = p
    end
end

local function merge(s, job, group, npc, m)
    local points, pin = spawns(s, job, npc, m)
    if points then
        for _, p in ipairs(points) do insert(group,p) end
    end
    insert(group, pin)
end

local function groupRows(s, rows, job)
    local result, names = {}, {}
    local sightings = field(field(s.db,"global"),"rares_found")
    for _, row in ipairs(rows) do
        local group = names[row.name]
        if not group then
            group = {name=row.name, points={}, seen={}}
            names[row.name] = group
            result[#result+1] = group
        end
        if row.icons then
            for _, p in pairs(row.icons) do insert(group,p) end
        end
        merge(s, job, group, row.npc, row.map)
        if row.other and row.other ~= row.map then merge(s, job, group, row.npc, row.other) end
        if #group.points == 0 and not group.fallback then
            local found = field(sightings, row.npc)
            local m = native(field(found, "mapID"))
            if m and (not job.zoneRows or not s.area or not native(row.map) or m == row.map) then
                group.fallback = point(m, coord(found.coordX), coord(found.coordY))
            end
        end
    end
    for _, group in ipairs(result) do
        if #group.points == 0 then group.points[1] = group.fallback end
        group.seen, group.fallback = nil, nil
    end
    table.sort(result, function(a,b) return a.name < b.name end)
    return result
end

local function stillValid(s, job)
    if not live(s) or InCombatLockdown() or s.db ~= database() or s.overlay ~= RSOverlayMixin
        or s.area ~= area() or s.ctx.ZoneMode() ~= job.zone or s.ctx.ProviderRevision() ~= s.provider then
        return false
    end
    local m, instance = location()
    return m == job.map and instance == job.instance and s.zone == job.catalogue
end

local function resume(s, job)
    if not stillValid(s,job) then return end
    s.left, s.stamp = BATCH, GetTime()
    job.now, job.deferred = s.stamp, false
    if job.zoneRows then
        -- Continue at the first unhydrated ID. Never regenerate the menu from
        -- a timer. Pin or overlay changes detach this job before it can run.
        while job.cursor <= #job.zoneRows do
            local row = job.zoneRows[job.cursor]
            spawns(s, job, row.npc, row.map)
            if job.deferred then break end
            job.cursor = job.cursor + 1
        end
    else
        -- Marks may disappear or change character record between frames.
        for _, row in ipairs(marked(s, job.map, true)) do
            spawns(s, job, row.npc, row.map)
            if row.other and row.other ~= row.map then spawns(s, job, row.npc, row.other) end
            if job.deferred then break end
        end
    end
    if live(s) and job.deferred then
        s.pending = job
        C_Timer.After(0, job.run)
    end
    if live(s) then s.ctx.Invalidate("rare_spawns") end
end

local function groups(s, m, instance, mode)
    local now, provider, layout = GetTime(), s.ctx.ProviderRevision(), area()
    if s.provider ~= provider or s.area ~= layout or now >= s.expires then
        s.provider, s.area, s.cache, s.expires = provider, layout, {}, now + LIFETIME
        s.prepared, s.pending = nil, nil
    end
    if now ~= s.stamp then s.stamp, s.left = now, BATCH end
    if not mode then s.zone, s.prepared = nil, nil end
    local rows = mode and zoneRows(s, m, instance, now) or nil
    local marks = marked(s, m, not rows)
    local prior = s.pending
    if prior and (prior.zone ~= mode or prior.map ~= m or prior.instance ~= instance
        or prior.catalogue ~= s.zone or prior.zoneRows ~= rows) then s.pending = nil end
    local ready = s.prepared
    if rows and ready and ready.rows == rows and now < ready.expires then return ready.groups end
    local job = {now=now, map=m, instance=instance, zone=mode, zoneRows=rows,
        catalogue=s.zone, cursor=1, expires=s.expires}
    local result = groupRows(s, rows or marks, job)
    if job.deferred and not s.pending and C_Timer and C_Timer.After then
        s.pending = job
        function job.run()
            if s.pending ~= job or not live(s) then return end
            s.pending = nil
            local ok = pcall(resume,s,job)
            if not ok and live(s) then s.ctx.Invalidate("rare_retry") end
        end
        C_Timer.After(0,job.run)
    elseif not job.deferred and rows then
        s.prepared = {rows=rows,groups=result,expires=job.expires}
    end
    return result
end

local function player(m)
    if not m or not C_Map.GetPlayerMapPosition then return end
    local v = C_Map.GetPlayerMapPosition(m, "player")
    if not readable(v) or not v then return end
    if v.GetXY then return point(m,v:GetXY()) end
    return point(m,v.x,v.y)
end

local function distance(p, origin)
    if origin and p.mapID == origin.mapID then return (p.x-origin.x)^2 + (p.y-origin.y)^2 end
    return math.huge
end

-- Retain all internal positions for movement. Only sort by local distance
-- when the source contract would otherwise discard names or spawn points.
local function candidates(list, m)
    local needPosition = #list > 64
    for _, g in ipairs(list) do
        if #g.points > 8 then needPosition = true; break end
    end
    local origin
    if needPosition then
        local ok, p = pcall(player, m)
        if ok then origin = p end
    end
    if #list > 64 and origin then
        for _, g in ipairs(list) do
            g.distance = math.huge
            for _, p in ipairs(g.points) do g.distance = math.min(g.distance,distance(p,origin)) end
        end
        table.sort(list,function(a,b)
            if a.distance == b.distance then return a.name < b.name end
            return a.distance < b.distance
        end)
    end
    local out = {}
    for i = 1, math.min(64,#list) do
        local g = list[i]
        local c = {targetName=g.name, scope="rare", intent="rare", entityKind="mob"}
        if #g.points > 8 and origin then
            table.sort(g.points, function(a,b)
                local da, db = distance(a,origin), distance(b,origin)
                if da ~= db then return da < db end
                if a.mapID ~= b.mapID then return a.mapID < b.mapID end
                if a.x ~= b.x then return a.x < b.x end
                return a.y < b.y
            end)
        end
        if #g.points > 0 then
            c.knownSpawns = {}
            for j=1,math.min(8,#g.points) do
                local p = g.points[j]
                c.knownSpawns[j] = {mapID=p.mapID,x=p.x,y=p.y}
            end
        end
        out[i] = c
    end
    return out
end


-- Native hooks cannot be removed. Capture only the hooked instance, and
-- dispatch through the live generation so disabling releases the context.
local function watch(obj, method, handler, script, passive)
    if not object(obj) then return end
    local methods = hooked[obj]
    if methods and methods[method] then return true end
    local function dispatch(...)
        local s = active
        if live(s) and (passive or not InCombatLockdown()) then pcall(handler,s,...) end
    end
    local ok, success
    if script and type(obj.HookScript) == "function" then
        ok, success = pcall(obj.HookScript,obj,method,dispatch)
    elseif not script and type(obj[method]) == "function" then
        ok, success = pcall(hooksecurefunc,obj,method,dispatch)
    end
    if not ok or success == false then return false end
    methods = methods or {}
    methods[method], hooked[obj] = true, methods
    return true
end

local strata = {}
for layer in ("BACKGROUND LOW MEDIUM HIGH DIALOG FULLSCREEN FULLSCREEN_DIALOG TOOLTIP"):gmatch("%S+") do
    strata[layer] = true
end

local function belongs(pin)
    local handler = field(RSMinimapPinMixin,"OnEnter")
    if type(handler) ~= "function" or field(pin,"OnEnter") ~= handler then return false end
    local parent = pin:GetParent()
    return readable(parent) and parent == Minimap
end

local function geometry(pin, prior)
    if not belongs(pin) then return end
    local visible = pin:IsVisible()
    if not readable(visible) or visible ~= true then return end
    local poi = field(pin,"POI")
    if field(poi,"isNpc") ~= true or not readable(poi.worldmap) or poi.worldmap then return end
    local npc = poi.entityID
    if not readable(npc) or (npc ~= nil and not id(npc)) then return end
    if prior and (not rawequal(prior.poi,poi) or prior.npc ~= npc) then return end
    local label = name(poi.name)
    if not label then return end
    local x,y = pin:GetCenter()
    local w,h = pin:GetWidth(), pin:GetHeight()
    local scale, parent = pin:GetEffectiveScale(), UIParent:GetEffectiveScale()
    local layer, level = pin:GetFrameStrata(), pin:GetFrameLevel()
    if not number(x) or not number(y) or not number(w) or not number(h)
        or not number(scale) or scale <= 0 or not number(parent) or parent <= 0
        or not readable(layer) or not strata[layer] or not number(level)
        or level % 1 ~= 0 or level < 0 or level > 65530 then return end
    scale = scale / parent
    x,y,w,h = x*scale, y*scale, w*scale, h*scale
    if not number(x) or not number(y) or not number(w) or not number(h)
        or w <= 0 or h <= 0 or w > 512 or h > 512 then return end
    return {name=label,x=x,y=y,width=w,height=h,strata=layer,level=level}
end

local function hover(s, pin, pulse)
    if s.forwarding or not s.minipins[pin] then return end
    s.hover = nil
    if not geometry(pin) then return end
    s.hover = {pin=pin, poi=pin.POI, npc=pin.POI.entityID}
    s.ctx.Hover(pulse)
end

local function entered(s, pin)
    hover(s,pin,false)
end

local function attach(s, pin)
    if belongs(pin) and watch(pin,"OnEnter",entered,true) then s.minipins[pin] = true end
end

local function underMouse(pin)
    local over = pin:IsMouseOver()
    if readable(over) and over == true then return geometry(pin) end
end

local function mouseUp(s, frame, button)
    if frame ~= Minimap or not readable(button) or button ~= "LeftButton" then return end
    local shift, ctrl, alt = IsShiftKeyDown(), IsControlKeyDown(), IsAltKeyDown()
    if not readable(shift) or not readable(ctrl) or not readable(alt) or shift or ctrl or alt then return end
    local best, level
    for pin in pairs(s.minipins) do
        local ok, r = pcall(underMouse,pin)
        if ok and r and (not best or r.level > level) then best, level = pin, r.level end
    end
    if best then hover(s,best,true) end
end

local function minimap(s)
    if not Minimap or not RSMinimapPinMixin or type(s.ctx.Hover) ~= "function" then return end
    local hbd = library("HereBeDragons-Pins-2.0")
    if hbd and s.hbd ~= hbd then
        if watch(hbd,"AddMinimapIconMap",function(state, _, _, pin)
            if state.hbd == hbd then attach(state,pin) end
        end) then s.hbd = hbd end
    end
    if s.minimap == Minimap and s.miniMixin == RSMinimapPinMixin then return end
    s.minipins, s.hover = setmetatable({}, {__mode="k"}), nil
    watch(Minimap,"OnMouseUp",mouseUp,true)
    for _, pin in ipairs({Minimap:GetChildren()}) do pcall(attach,s,pin) end
    s.minimap, s.miniMixin = Minimap, RSMinimapPinMixin
end

function Adapter.GetHover(ctx)
    local s = active
    if not live(s) or s.ctx ~= ctx or not s.hover then return end
    if not InCombatLockdown() then
        local ok, result = pcall(geometry,s.hover.pin,s.hover)
        if ok and result then return result end
    end
    s.hover = nil
end

function Adapter.HoverEvent(ctx,event)
    local s = active
    if not live(s) or s.ctx ~= ctx or s.forwarding then return end
    if event == "clear" then s.hover = nil; return end
    if (event ~= "enter" and event ~= "leave") or not Adapter.GetHover(ctx) then return end
    local pin = s.hover.pin
    s.forwarding = true
    -- Forward the native tooltip only. Some script dispatchers include hooks.
    pcall(function()
        local script = pin:GetScript(event == "enter" and "OnEnter" or "OnLeave")
        if readable(script) and type(script) == "function" then script(pin) end
    end)
    s.forwarding = nil
    if event == "leave" then s.hover = nil end
end

local function install(s)
    local overlay, pins = RSOverlayMixin, RSPinMixin
    if overlay ~= s.overlay then
        if not watch(overlay,"OnAcquired",function(state,...)
            if overlay == RSOverlayMixin and overlay == state.overlay then onOverlay(state,...) end
        end, false, true) then return false end
        watch(overlay,"OnMouseDown",function(state)
            if overlay == RSOverlayMixin and overlay == state.overlay then changed(state) end
        end)
        s.overlay = overlay
    end
    if area() and pins and pins ~= s.pinMixin then
        if watch(pins,"OnAcquired",function(state,...)
            if pins == RSPinMixin and pins == state.pinMixin then onPin(state,...) end
        end, false, true) then s.pinMixin = pins end
    end
    pcall(minimap,s)
    return true
end

function Adapter.OnEnable(ctx)
    if not ctx or type(ctx.IsCurrent) ~= "function" or not ctx.IsCurrent()
        or InCombatLockdown() or not Adapter.IsAvailable(ctx) then return false end
    local s = {ctx=ctx, db=database(), marks={}, pins=store(1024), areas=store(512),
        expires=0, revision=0}
    if not s.db or not install(s) then return false end
    active = s
    return true
end

function Adapter.OnDisable(ctx)
    if active and (not ctx or active.ctx == ctx) then active = nil end
end

-- Keep only a private comparison key. Callers can edit a returned snapshot
-- without ever changing ranking, cache entries, or a subsequent revision.
local function signature(rows)
    local parts = {}
    for _, row in ipairs(rows) do
        parts[#parts+1] = row.targetName
        for _, p in ipairs(row.knownSpawns or {}) do
            parts[#parts+1] = string.format("\001%d:%.17g:%.17g",p.mapID,p.x,p.y)
        end
    end
    return table.concat(parts,"\002")
end

local function snapshot(s, request)
    local db = database()
    if not db or not install(s) then return {status="unavailable", revision=s.revision} end
    if db ~= s.db then
        s.db, s.marks, s.zone, s.expires = db, {}, nil, 0
        s.pins, s.areas = store(1024), store(512)
    end
    s.dirty = nil
    local m, instance = location()
    local rows = candidates(groups(s,m,instance,s.ctx.ZoneMode()),m)
    local stamp = signature(rows)
    local floor = id(field(request,"revision")) or 0
    local requested = id(field(request,"requestedRevision"))
    if stamp ~= s.stampKey or requested or floor > s.revision then
        s.revision = math.max(s.revision+1, floor+1, requested or 0)
        s.stampKey = stamp
    end
    return {status="ready", revision=s.revision, candidates=rows}
end

function Adapter.GetSnapshot(ctx, request)
    local s = active
    if not live(s) or s.ctx ~= ctx or InCombatLockdown() then
        return {status="unavailable", revision=0}
    end
    local ok, result = pcall(snapshot,s,request)
    if ok and live(s) then return result end
    s.stampKey, s.revision = nil, s.revision+1
    return {status="error", revision=s.revision}
end
