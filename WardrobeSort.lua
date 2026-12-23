_addon.name    = 'WardrobeSort'
_addon.author  = 'Valdimar @ Phoenix'
_addon.version = '1.14'
_addon.commands = {'wardrobesort', 'wsort'}

--[[
    WardrobeSort: put each job's gear into its own bag.

    //wsort                 start the setup questions (shows your bags first)
    //wsort DRG WAR RUN BST  focus these jobs, then pick a bag for each
    //wsort plan [full|JOB]  what would move
    //wsort go               move it
    //wsort help             every command
]]

local config = require('config')
local res    = require('resources')
local texts  = require('texts')

local defaults = {
    jobs            = '',      -- DRG,WAR,RUN,BST
    assign          = '',      -- DRG=wardrobe,WAR=wardrobe2,...
    mode            = 'auto',  -- auto | gearswap | jobs
    shared          = '',      -- bag for gear used by 2+ focus jobs ('' = first job listed wins)
    rules           = '',      -- weapons=wardrobe5;DRG:ammo=satchel;item:warp ring=wardrobe5
    overflow        = '',      -- wardrobe=wardrobe7+wardrobe8;all=satchel  extra pieces when a bag is full
    evict           = '',      -- bags to move everything else out of the job bags into, filled in order ('' = off)
    files           = '',      -- DRG=MyDRG.lua,...  GearSwap file overrides
    ignore          = '',      -- item names never moved, comma separated
    ignore_bags     = '',      -- bags never touched (nothing taken out or put in), comma separated
    keep_inventory  = false,   -- leave what's already in the inventory where it is
    follow_includes = false,   -- also read files a GearSwap file include()s from GearSwap/data
    items_file      = 'auto',  -- file defining augmented gear as variables (gear.Brig_STRSTP = {name=...}); auto | off | name
    skip_all_jobs   = true,    -- job-list mode: leave "All Jobs" gear where it is
    delay           = 0.6,     -- seconds between moves
    keep_free       = 1,       -- inventory slots left free when making room
    ui = {visible = true, x = 300, y = 300, size = 10, font = 'Consolas', alpha = 200, locked = false, bags = true,
          engine = 'auto'},   -- engine: auto = the NUI window (game art) when it can start, else plain text; texts = always plain text
}
------------------------------------------------------------------------
-- settings: one file per character, data/<Name>.xml
------------------------------------------------------------------------
local function deep_copy(v)
    if type(v) ~= 'table' then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = deep_copy(x) end
    return out
end

local settings = deep_copy(defaults)   -- placeholder until a character is logged in
local settings_for = nil               -- whose settings are loaded

local function save_settings()
    if settings_for and settings.save then settings:save('all') end
end

-- The old shared data/settings.xml kept a <Name> section per character: read this character's values.
local function xml_unescape(s)
    s = s:match('^%s*<!%[CDATA%[(.-)%]%]>%s*$') or s
    return (s:gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&quot;', '"'):gsub('&apos;', "'"):gsub('&amp;', '&'))
end
local function xml_value(raw, default)
    raw = xml_unescape(raw)
    if type(default) == 'boolean' then return raw:lower():match('^%s*true%s*$') ~= nil end
    if type(default) == 'number' then return tonumber(raw) or default end
    return (raw:gsub('^%s+', ''):gsub('%s+$', ''))
end
local function old_section(name)
    local f = io.open(windower.addon_path .. 'data/settings.xml', 'r')
    if not f then return nil end
    local text = f:read('*a')
    f:close()
    local body = text:match('<' .. name .. '>(.-)</' .. name .. '>')
    if not body then return nil end
    local out = {}
    for k, d in pairs(defaults) do
        if type(d) == 'table' then
            local sub = body:match('<' .. k .. '>(.-)</' .. k .. '>')
            if sub then
                out[k] = {}
                for k2, d2 in pairs(d) do
                    local v = sub:match('<' .. k2 .. '>(.-)</' .. k2 .. '>')
                    if v then out[k][k2] = xml_value(v, d2) end
                end
            end
        else
            local v = body:match('<' .. k .. '>(.-)</' .. k .. '>')
            if v then out[k] = xml_value(v, d) end
        end
    end
    return out
end

local function load_character_settings(name)
    if not name or name == '' then return false end
    if settings_for == name then return true end
    if windower.dir_exists and not windower.dir_exists(windower.addon_path .. 'data') then
        windower.create_dir(windower.addon_path .. 'data')
    end
    local path = 'data/' .. name .. '.xml'
    local existed = windower.file_exists(windower.addon_path .. path)
    settings = config.load(path, defaults)
    settings_for = name
    if not existed then
        local old = old_section(name)
        if old then
            for k, v in pairs(old) do
                if type(v) == 'table' then
                    for k2, v2 in pairs(v) do settings[k][k2] = v2 end
                else
                    settings[k] = v
                end
            end
            save_settings()
            windower.add_to_chat(207, '[WardrobeSort] Moved ' .. name .. '\'s settings into data/' .. name .. '.xml.')
        else
            save_settings()
        end
    end
    return true
end

do  -- already logged in when the addon loads
    local p = windower.ffxi.get_player()
    if p and p.name then load_character_settings(p.name) end
end

local ui_refresh = function() end   -- set by the display window section
local ui_last = nil                  -- result of the last move, shown in the window
local ui_recent = {}                 -- the last few pieces put away, newest first
local ui_recent_ids = {}             -- their item ids (for the icons in the NUI window)
local export_csv                     -- set by the CSV export section
local start_files                    -- set by the setup questions section
local brought = {}                   -- pieces this addon pulled into the inventory this session

------------------------------------------------------------------------
-- chat
------------------------------------------------------------------------
local C_MAIN, C_GOOD, C_WARN, C_BAD, C_DIM = 207, 158, 200, 167, 160

local function say(msg, col)  windower.add_to_chat(col or C_MAIN, '[WardrobeSort] ' .. msg) end
local function line(msg, col) windower.add_to_chat(col or C_MAIN, '   ' .. msg) end

------------------------------------------------------------------------
-- small helpers
------------------------------------------------------------------------
local function trim(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end

local function split(s, sep)
    local out = {}
    for part in (s or ''):gmatch('[^' .. sep .. ']+') do
        part = trim(part)
        if part ~= '' then out[#out + 1] = part end
    end
    return out
end

local function parse_map(s)
    local m = {}
    for _, kv in ipairs(split(s, ',')) do
        local k, v = kv:match('^([^=]+)=(.*)$')
        if k then m[trim(k):upper()] = trim(v) end
    end
    return m
end

local function join_map(m, order)
    local parts = {}
    for _, k in ipairs(order) do
        if m[k] and m[k] ~= '' then parts[#parts + 1] = k .. '=' .. m[k] end
    end
    return table.concat(parts, ',')
end

local function plural(n, word) return n .. ' ' .. word .. (n == 1 and '' or 's') end

------------------------------------------------------------------------
-- bags
------------------------------------------------------------------------
local BAGS = {
    {id = 0,  key = 'inventory', name = 'Inventory',   mobile = true},
    {id = 5,  key = 'satchel',   name = 'Mog Satchel', mobile = true},
    {id = 6,  key = 'sack',      name = 'Mog Sack',    mobile = true},
    {id = 7,  key = 'case',      name = 'Mog Case',    mobile = true},
    {id = 8,  key = 'wardrobe',  name = 'Wardrobe 1',  mobile = true, wardrobe = 1},
    {id = 10, key = 'wardrobe2', name = 'Wardrobe 2',  mobile = true, wardrobe = 2},
    {id = 11, key = 'wardrobe3', name = 'Wardrobe 3',  mobile = true, wardrobe = 3},
    {id = 12, key = 'wardrobe4', name = 'Wardrobe 4',  mobile = true, wardrobe = 4},
    {id = 13, key = 'wardrobe5', name = 'Wardrobe 5',  mobile = true, wardrobe = 5},
    {id = 14, key = 'wardrobe6', name = 'Wardrobe 6',  mobile = true, wardrobe = 6},
    {id = 15, key = 'wardrobe7', name = 'Wardrobe 7',  mobile = true, wardrobe = 7},
    {id = 16, key = 'wardrobe8', name = 'Wardrobe 8',  mobile = true, wardrobe = 8},
    {id = 1,  key = 'safe',      name = 'Mog Safe',    mobile = false},
    {id = 9,  key = 'safe2',     name = 'Mog Safe 2',  mobile = false},
    {id = 2,  key = 'storage',   name = 'Storage',     mobile = false},
    {id = 4,  key = 'locker',    name = 'Mog Locker',  mobile = false},
}
local BAG_BY_KEY, BAG_BY_ID, WARDROBES = {}, {}, {}
for _, b in ipairs(BAGS) do
    BAG_BY_KEY[b.key] = b
    BAG_BY_ID[b.id] = b
    if b.wardrobe then WARDROBES[b.wardrobe] = b end
end

local ALIASES = {
    inv = 'inventory', inventory = 'inventory', satchel = 'satchel', mogsatchel = 'satchel',
    sack = 'sack', mogsack = 'sack', case = 'case', mogcase = 'case',
    safe = 'safe', safe1 = 'safe', mogsafe = 'safe', safe2 = 'safe2', mogsafe2 = 'safe2',
    storage = 'storage', locker = 'locker', moglocker = 'locker',
    w = 'wardrobe', wardrobe = 'wardrobe', mogwardrobe = 'wardrobe',
}

local function find_bag(s)
    if not s or s == '' then return nil end
    s = s:lower():gsub('[%s_%-]', '')
    local n = tonumber(s)
    if n then return WARDROBES[n] end
    local w = s:match('^w(%d)$') or s:match('^wardrobe(%d)$') or s:match('^mogwardrobe(%d)$')
    if w then return WARDROBES[tonumber(w)] end
    return BAG_BY_KEY[ALIASES[s] or s]
end

local function accessible(b, s) return b.mobile or s.mog end
local function short_key(b) return b.wardrobe and ('w' .. b.wardrobe) or b.key end

-- Words -> bags, allowing two-word names ("wardrobe 5", "mog satchel"). Returns list, or nil + bad word.
local function parse_bag_words(list)
    local words, out = {}, {}
    for _, w in ipairs(list) do
        local prev = words[#words]
        if prev and not tonumber(prev) and find_bag(prev .. w) and (tonumber(w) or not find_bag(prev)) then
            words[#words] = prev .. w
        else
            words[#words + 1] = w
        end
    end
    for _, w in ipairs(words) do
        local b = find_bag(w)
        if not b then return nil, w end
        out[#out + 1] = b
    end
    return out
end

-- Read every bag once: what's enabled, how full, and every item in it.
local function snapshot()
    local info = windower.ffxi.get_info() or {}
    local s = {bags = {}, items = {}, hidden = {}, mog = info.mog_house and true or false}
    local skip = {}
    for _, k in ipairs(split(settings.ignore_bags, ',')) do
        local b = find_bag(k)
        if b and b.id ~= 0 then skip[b.id] = true end
    end
    for _, b in ipairs(BAGS) do
        local bi = windower.ffxi.get_bag_info(b.id)
        local max = bi and bi.max or 0
        local rec = {bag = b, enabled = (bi and bi.enabled and max > 0) and true or false,
                     max = max, used = 0, free = 0, ignored = skip[b.id] or false}
        if rec.enabled then
            local list = windower.ffxi.get_items(b.id)
            for slot = 1, max do
                local it = list and list[slot]
                if it and it.id and it.id ~= 0 and it.id ~= 65535 then
                    rec.used = rec.used + 1
                    local entry = {bag = b, slot = slot, id = it.id, count = it.count or 1,
                                   status = it.status or 0, ext = it.extdata}
                    -- items in an ignored bag aren't sorted at all
                    if rec.ignored then s.hidden[#s.hidden + 1] = entry else s.items[#s.items + 1] = entry end
                end
            end
            rec.free = max - rec.used
        end
        s.bags[b.id] = rec
    end
    return s
end

------------------------------------------------------------------------
-- jobs and items
------------------------------------------------------------------------
local JOB_IDS = {}
for id, j in pairs(res.jobs) do
    if j.ens and id >= 1 and id <= 22 then JOB_IDS[j.ens:upper()] = id end
end

local function item_name(id)
    local it = res.items[id]
    return it and it.en or ('item #' .. tostring(id))
end

local function is_gear(it) return it and (it.category == 'Armor' or it.category == 'Weapon') end

local function can_equip(it, jid)
    local j = it and it.jobs
    if type(j) == 'table'  then return j[jid] == true end
    if type(j) == 'number' then return math.floor(j / 2 ^ jid) % 2 == 1 end
    return false
end

local function job_count(it)
    local n = 0
    for jid = 1, 22 do if can_equip(it, jid) then n = n + 1 end end
    return n
end

local NAME_IDS
local function name_ids()
    if NAME_IDS then return NAME_IDS end
    NAME_IDS = {}
    for id, it in pairs(res.items) do
        if is_gear(it) then
            for _, n in ipairs({it.en or '', it.enl or ''}) do
                if n ~= '' then
                    local k = n:lower()
                    NAME_IDS[k] = NAME_IDS[k] or {}
                    NAME_IDS[k][id] = true
                end
            end
        end
    end
    return NAME_IDS
end

local function parse_jobs(words)
    local jobs, bad, seen = {}, {}, {}
    for _, w in ipairs(split(table.concat(words, ' '):gsub(',', ' '), ' ')) do
        local J = w:upper()
        if JOB_IDS[J] then
            if not seen[J] then jobs[#jobs + 1] = J; seen[J] = true end
        else
            bad[#bad + 1] = w
        end
    end
    return jobs, bad
end

------------------------------------------------------------------------
-- GearSwap files
------------------------------------------------------------------------
local GS_DATA = windower.windower_path .. 'addons/GearSwap/data/'

local function player_name()
    local p = windower.ffxi.get_player()
    return p and p.name or ''
end

local function read_file(path)
    local f = io.open(path, 'r')
    if not f then return nil end
    local t = f:read('*a')
    f:close()
    return t
end

local function list_dir(dir)
    if not windower.get_dir then return nil end
    local ok, files = pcall(windower.get_dir, dir)
    if ok and type(files) == 'table' then return files end
end

-- Is this file name one of the job's GearSwap files?
--   DRG.lua  DRG_Gear.lua  Valdimar_DRG.lua  Valdimar-DRG.lua  Valdimar_DRG_Gear.lua  ...
local function is_job_file(f, name, job)
    f, name, job = f:lower(), name:lower(), job:lower()
    if not f:match('%.lua$') then return false end
    local stem = f:sub(1, -5)
    if name ~= '' then
        local rest = stem:match('^' .. name .. '[_%-](.+)$')
        if rest then stem = rest end
    end
    return stem == job or stem:match('^' .. job .. '[_%-]') ~= nil
end

-- Every GearSwap file for a job, in the character folder and the main data folder.
-- auto = ignore what the player picked and search again.
-- Returns paths, error, use_job_list (the player chose "no GearSwap file" for this job).
local function gs_files(job, auto)
    local name = player_name()
    local over = not auto and parse_map(settings.files)[job]
    if over and over:lower() == 'none' then return {}, nil, true end
    if over and over ~= '' then
        local paths, missing = {}, {}
        for _, f in ipairs(split(over, '+')) do
            local found
            if f:match('^%a:[\\/]') or f:match('^[\\/]') then
                found = windower.file_exists(f) and f
            else
                for _, p in ipairs({GS_DATA .. name .. '/' .. f, GS_DATA .. f}) do
                    if windower.file_exists(p) then found = p break end
                end
            end
            if found then paths[#paths + 1] = found else missing[#missing + 1] = f end
        end
        return paths, (#missing > 0 and ('not found: ' .. table.concat(missing, ', ')) or nil)
    end

    local paths, seen = {}, {}
    local function add(p)
        if not seen[p:lower()] then seen[p:lower()] = true paths[#paths + 1] = p end
    end
    for _, dir in ipairs({GS_DATA .. name .. '/', GS_DATA}) do
        local files = list_dir(dir)
        if files then
            table.sort(files)
            for _, f in ipairs(files) do
                if is_job_file(f, name, job) then add(dir .. f) end
            end
        else
            -- no folder listing: try the usual names
            local J = job:upper()
            for _, f in ipairs({name .. '_' .. J, name .. '-' .. J, J,
                                name .. '_' .. J .. '_Gear', name .. '-' .. J .. '-Gear', J .. '_Gear',
                                name .. '_' .. J .. '_Sets', J .. '_Sets'}) do
                local p = dir .. f .. '.lua'
                if windower.file_exists(p) then add(p) end
            end
        end
    end
    return paths
end

local function short_names(paths)
    local out = {}
    for _, p in ipairs(paths) do out[#out + 1] = p:match('([^/\\]+)$') or p end
    return table.concat(out, ' + ')
end

-- Every string literal in a Lua file, skipping comments (so commented-out gear doesn't count).
local function lua_strings(text, out)
    local i, n = 1, #text
    while i <= n do
        local c = text:sub(i, i)
        if c == '-' and text:sub(i + 1, i + 1) == '-' then
            local lvl = text:match('^%[(=*)%[', i + 2)
            if lvl then
                local close = ']' .. lvl .. ']'
                local e = text:find(close, i + 4 + #lvl, true)
                i = e and (e + #close) or (n + 1)
            else
                local e = text:find('\n', i + 2, true)
                i = e and (e + 1) or (n + 1)
            end
        elseif c == '"' or c == "'" then
            local buf, j = {}, i + 1
            while j <= n do
                local d = text:sub(j, j)
                if d == '\\' then
                    buf[#buf + 1] = text:sub(j + 1, j + 1)
                    j = j + 2
                elseif d == c or d == '\n' then
                    break
                else
                    buf[#buf + 1] = d
                    j = j + 1
                end
            end
            out[#out + 1] = table.concat(buf)
            i = j + 1
        elseif c == '[' then
            local lvl = text:match('^%[(=*)%[', i)
            if lvl then
                local close = ']' .. lvl .. ']'
                local st = i + 2 + #lvl
                local e = text:find(close, st, true)
                if e then
                    out[#out + 1] = text:sub(st, e - 1)
                    i = e + #close
                else
                    i = n + 1
                end
            else
                i = i + 1
            end
        else
            i = i + 1
        end
    end
    return out
end

local function resolve_include(name)
    local f = name:match('%.lua$') and name or (name .. '.lua')
    for _, p in ipairs({GS_DATA .. player_name() .. '/' .. f, GS_DATA .. f}) do
        if windower.file_exists(p) then return p end
    end
end

------------------------------------------------------------------------
-- Lua tokens (for the items file: gear.Brig_STRSTP = {name="Brigantia's Mantle", augments={...}})
------------------------------------------------------------------------
local function lua_tokens(text)
    local toks, i, n = {}, 1, #text
    while i <= n do
        local c = text:sub(i, i)
        if c:match('%s') then
            i = i + 1
        elseif c == '-' and text:sub(i + 1, i + 1) == '-' then
            local lvl = text:match('^%[(=*)%[', i + 2)
            if lvl then
                local e = text:find(']' .. lvl .. ']', i + 4 + #lvl, true)
                i = e and (e + #lvl + 2) or (n + 1)
            else
                local e = text:find('\n', i + 2, true)
                i = e and (e + 1) or (n + 1)
            end
        elseif c == '"' or c == "'" then
            local buf, j = {}, i + 1
            while j <= n do
                local d = text:sub(j, j)
                if d == '\\' then buf[#buf + 1] = text:sub(j + 1, j + 1) j = j + 2
                elseif d == c or d == '\n' then break
                else buf[#buf + 1] = d j = j + 1 end
            end
            toks[#toks + 1] = {t = 'str', v = table.concat(buf)}
            i = j + 1
        elseif c == '[' and text:match('^%[=*%[', i) then
            local lvl = text:match('^%[(=*)%[', i)
            local st = i + 2 + #lvl
            local e = text:find(']' .. lvl .. ']', st, true)
            toks[#toks + 1] = {t = 'str', v = e and text:sub(st, e - 1) or ''}
            i = e and (e + #lvl + 2) or (n + 1)
        elseif c:match('[%a_]') then
            local id = text:match('^[%w_]+', i)
            toks[#toks + 1] = {t = 'id', v = id}
            i = i + #id
        elseif c:match('%d') then
            local num = text:match('^[%w%.]+', i)
            toks[#toks + 1] = {t = 'num', v = num}
            i = i + #num
        else
            local two = text:sub(i, i + 1)
            if two == '==' or two == '~=' or two == '<=' or two == '>=' or two == '..' then
                toks[#toks + 1] = {t = 'sym', v = two}
                i = i + 2
            else
                toks[#toks + 1] = {t = 'sym', v = c}
                i = i + 1
            end
        end
    end
    return toks
end

-- A name chain starting at token i: gear.Brig_STRSTP, gear['Brig'], sets.engaged.Hybrid ...
-- Returns the dotted path and the index after it.
local function read_chain(toks, i)
    local tk = toks[i]
    if not tk or tk.t ~= 'id' then return nil, i end
    local prev = toks[i - 1]
    if prev and prev.t == 'sym' and (prev.v == '.' or prev.v == ':') then return nil, i end
    local parts, j = {tk.v}, i + 1
    while toks[j] do
        local a, b, c = toks[j], toks[j + 1], toks[j + 2]
        if a.t == 'sym' and a.v == '.' and b and b.t == 'id' then
            parts[#parts + 1] = b.v
            j = j + 2
        elseif a.t == 'sym' and a.v == '[' and b and b.t == 'str' and c and c.t == 'sym' and c.v == ']' then
            parts[#parts + 1] = b.v
            j = j + 3
        else
            break
        end
    end
    return table.concat(parts, '.'), j
end

-- Variable path -> item name, from the items file. Also the set of paths that are tables.
local function parse_item_vars(text)
    local toks = lua_tokens(text)
    local map, tables = {}, {}

    local parse_table   -- forward
    local function skip_value(j)
        local depth = 0
        while toks[j] do
            local v = toks[j].t == 'sym' and toks[j].v
            if v == '{' or v == '(' or v == '[' then depth = depth + 1
            elseif v == '}' or v == ')' or v == ']' then
                if depth == 0 then return j end
                depth = depth - 1
            elseif (v == ',' or v == ';') and depth == 0 then return j end
            j = j + 1
        end
        return j
    end
    parse_table = function(prefix, j)       -- j is just after '{'
        tables[prefix] = true
        local index = 0
        while toks[j] do
            local tk = toks[j]
            if tk.t == 'sym' and tk.v == '}' then return j + 1 end
            if tk.t == 'sym' and (tk.v == ',' or tk.v == ';') then
                j = j + 1
            else
                local key
                if tk.t == 'id' and toks[j + 1] and toks[j + 1].t == 'sym' and toks[j + 1].v == '=' then
                    key, j = tk.v, j + 2
                elseif tk.t == 'sym' and tk.v == '[' and toks[j + 1] and toks[j + 1].t == 'str'
                       and toks[j + 2] and toks[j + 2].v == ']' and toks[j + 3] and toks[j + 3].v == '=' then
                    key, j = toks[j + 1].v, j + 4
                else
                    index = index + 1
                    key = tostring(index)
                end
                local v = toks[j]
                if v and v.t == 'str' then
                    if key == 'name' then map[prefix] = v.v else map[prefix .. '.' .. key] = v.v end
                    j = j + 1
                elseif v and v.t == 'sym' and v.v == '{' then
                    j = parse_table(prefix .. '.' .. key, j + 1)
                else
                    j = skip_value(j)
                end
            end
        end
        return j
    end

    local i = 1
    while toks[i] do
        local path, j = read_chain(toks, i)
        if path and toks[j] and toks[j].t == 'sym' and toks[j].v == '=' then
            local v = toks[j + 1]
            if v and v.t == 'str' then
                map[path] = v.v
                i = j + 2
            elseif v and v.t == 'sym' and v.v == '{' then
                i = parse_table(path, j + 2)
            else
                i = j + 1
            end
        else
            i = (j and j > i) and j or (i + 1)
        end
    end
    return map, tables
end

local function items_file_path()
    local v = settings.items_file or 'auto'
    if v:lower() == 'off' or v == '' then return nil end
    local name = player_name()
    if v:lower() ~= 'auto' then
        for _, p in ipairs({GS_DATA .. name .. '/' .. v, GS_DATA .. v}) do
            if windower.file_exists(p) then return p end
        end
        return nil, 'not found: ' .. v
    end
    for _, dir in ipairs({GS_DATA .. name .. '/', GS_DATA}) do
        local files = list_dir(dir)
        if files then
            table.sort(files)
            for _, f in ipairs(files) do
                local stem = f:lower():match('^(.+)%.lua$')
                if stem then
                    local rest = stem:match('^' .. name:lower() .. '[_%-](.+)$') or stem
                    if rest == 'items' or rest == 'augments' or rest == 'augs' then return dir .. f end
                end
            end
        else
            for _, f in ipairs({name .. '-items', name .. '_items', name .. '-Items', name .. '_Items',
                                name .. '-augments', name .. '_augments', 'items', 'augments'}) do
                if windower.file_exists(dir .. f .. '.lua') then return dir .. f .. '.lua' end
            end
        end
    end
end

local ITEM_VARS = {path = nil, map = {}, tables = {}}
local function item_vars()
    local p = items_file_path()
    if not p then ITEM_VARS = {path = nil, map = {}, tables = {}} return ITEM_VARS end
    local text = read_file(p)
    if not text then ITEM_VARS = {path = nil, map = {}, tables = {}} return ITEM_VARS end
    local map, tables = parse_item_vars(text)
    ITEM_VARS = {path = p, map = map, tables = tables}
    return ITEM_VARS
end

-- Strings and name chains from a job's GearSwap file (and its includes, if on).
-- The items file itself is never read as a gear list: only the variables a job file uses count.
local function gs_scan(path, strings, chains, seen, depth, skip)
    local key = path:lower()
    if seen[key] or (skip and key == skip) then return end
    seen[key] = true
    local text = read_file(path)
    if not text then return end
    lua_strings(text, strings)
    local toks = lua_tokens(text)
    local i = 1
    while toks[i] do
        local c, j = read_chain(toks, i)
        if c and c:find('.', 1, true) then chains[#chains + 1] = c end
        i = (j and j > i) and j or (i + 1)
    end
    if settings.follow_includes and depth < 3 then
        for inc in text:gmatch('include%s*%(%s*[\'"]([^\'"]+)[\'"]%s*%)') do
            local p = resolve_include(inc)
            if p then gs_scan(p, strings, chains, seen, depth + 1, skip) end
        end
    end
end

-- Item ids named in a job's GearSwap files that the job can actually wear.
-- Returns ids, and for pieces found through a variable, id -> variable name.
local function ids_from_gs(paths, jid, vars)
    vars = vars or item_vars()
    local names, strings, chains, ids, via = name_ids(), {}, {}, {}, {}
    local skip = vars.path and vars.path:lower()
    for _, path in ipairs(paths) do gs_scan(path, strings, chains, {}, 0, skip) end

    local function add(name, var)
        local t = names[trim(name):lower()]
        if not t then return end
        for id in pairs(t) do
            if can_equip(res.items[id], jid) then
                ids[id] = true
                if var and not via[id] then via[id] = var end
            end
        end
    end
    for _, s in ipairs(strings) do add(s) end
    if vars.path then
        for _, c in ipairs(chains) do
            if vars.map[c] then add(vars.map[c], c) end
            -- a whole table of items (gear.Ambu.DRG): everything under it, but never a bare root like "gear"
            if vars.tables[c] and c:find('.', 1, true) then
                local pre = c .. '.'
                for k, name in pairs(vars.map) do
                    if k:sub(1, #pre) == pre then add(name, k) end
                end
            end
        end
    end
    return ids, via
end

------------------------------------------------------------------------
-- deciding where everything goes
------------------------------------------------------------------------
------------------------------------------------------------------------
-- rules: other bags for some gear (all weapons to Wardrobe 5, ...)
------------------------------------------------------------------------
-- equipment slot ids: 0 main 1 sub 2 range 3 ammo 4 head 5 body 6 hands 7 legs 8 feet
--                     9 neck 10 waist 11-12 ears 13-14 rings 15 back
local function has_slot(it, sid)
    local s = it and it.slots
    if type(s) == 'table'  then return s[sid] == true end
    if type(s) == 'number' then return math.floor(s / 2 ^ sid) % 2 == 1 end
    return false
end
local function any_slot(it, list)
    for _, sid in ipairs(list) do if has_slot(it, sid) then return true end end
    return false
end

local GROUPS = {
    weapons     = function(it) return it.category == 'Weapon' and any_slot(it, {0, 1, 2}) end,
    main        = function(it) return has_slot(it, 0) end,
    sub         = function(it) return has_slot(it, 1) end,
    shields     = function(it) return it.category == 'Armor' and has_slot(it, 1) end,
    ranged      = function(it) return has_slot(it, 2) end,
    ammo        = function(it) return has_slot(it, 3) end,
    head        = function(it) return has_slot(it, 4) end,
    body        = function(it) return has_slot(it, 5) end,
    hands       = function(it) return has_slot(it, 6) end,
    legs        = function(it) return has_slot(it, 7) end,
    feet        = function(it) return has_slot(it, 8) end,
    neck        = function(it) return has_slot(it, 9) end,
    waist       = function(it) return has_slot(it, 10) end,
    ears        = function(it) return any_slot(it, {11, 12}) end,
    rings       = function(it) return any_slot(it, {13, 14}) end,
    back        = function(it) return has_slot(it, 15) end,
    armor       = function(it) return any_slot(it, {4, 5, 6, 7, 8}) end,
    accessories = function(it) return any_slot(it, {9, 10, 11, 12, 13, 14, 15}) end,
}
local GROUP_ALIASES = {weapon = 'weapons', shield = 'shields', range = 'ranged', ear = 'ears', earrings = 'ears',
    ring = 'rings', cape = 'back', capes = 'back', belt = 'waist', helm = 'head', hats = 'head',
    gloves = 'hands', boots = 'feet', accessory = 'accessories', jewelry = 'accessories'}
local GROUP_NAMES = 'weapons, main, sub, shields, ranged, ammo, head, body, hands, legs, feet, neck, waist, ears, rings, back, armor, accessories'

local function group_key(w)
    w = (w or ''):lower()
    w = GROUP_ALIASES[w] or w
    return GROUPS[w] and w or nil
end

-- settings.rules -> ordered list of {job = nil|'DRG'|'ALL', group = 'weapons'|nil, item = 'warp ring'|nil, bag = key}
local function parse_rules()
    local list = {}
    for _, entry in ipairs(split(settings.rules, ';')) do
        local k, v = entry:match('^(.-)=([^=]+)$')
        if k then
            k, v = trim(k), trim(v)
            local item = k:match('^[Ii][Tt][Ee][Mm]:(.+)$')
            if item then
                list[#list + 1] = {item = trim(item):lower(), bag = v}
            else
                local job, g = k:match('^(%a+):(%a+)$')
                if not job then g = k end
                list[#list + 1] = {job = job and job:upper() or nil, group = group_key(g), bag = v}
            end
        end
    end
    return list
end

local function rule_key(r)
    if r.item then return 'item:' .. r.item end
    return (r.job and (r.job .. ':') or '') .. r.group
end

local function save_rules(list)
    local parts = {}
    for _, r in ipairs(list) do parts[#parts + 1] = rule_key(r) .. '=' .. r.bag end
    settings.rules = table.concat(parts, ';')
    save_settings()
end

local function rule_label(r)
    if r.item then return 'item' end
    if r.job == 'ALL' then return 'all ' .. r.group end
    return (r.job and (r.job .. ' ') or '') .. r.group
end

local function rule_text(r)
    local b = find_bag(r.bag)
    local who
    if r.item then who = '"' .. r.item .. '"'
    elseif r.job == 'ALL' then who = 'all ' .. r.group .. ' you own, used or not'
    elseif r.job then who = r.job .. ' ' .. r.group
    else who = r.group .. ' your jobs use' end
    return who .. ' > ' .. (b and b.name or (r.bag .. ' (unknown bag)'))
end

local function focus_jobs()
    local jobs = {}
    for _, j in ipairs(split(settings.jobs, ',')) do
        if JOB_IDS[j:upper()] then jobs[#jobs + 1] = j:upper() end
    end
    return jobs
end

local function build_context(s)
    local ctx = {focus = focus_jobs(), assign = {}, sources = {}, want = {}, targets = {}, ignore = {}, parked = {}}
    local amap = parse_map(settings.assign)
    for _, job in ipairs(ctx.focus) do
        local b = find_bag(amap[job])
        if b then ctx.assign[job] = b; ctx.targets[b.id] = true end
    end
    ctx.shared = find_bag(settings.shared)
    if ctx.shared then ctx.targets[ctx.shared.id] = true end
    ctx.rules, ctx.item_rules = {}, {}
    for _, r in ipairs(parse_rules()) do
        local b = find_bag(r.bag)
        if b and (r.item or r.group) then
            local rr = {job = r.job, group = r.group, item = r.item, bag = b, label = rule_label(r)}
            if r.item then ctx.item_rules[r.item] = rr else ctx.rules[#ctx.rules + 1] = rr end
            ctx.targets[b.id] = true
        end
    end
    -- overflow: bag id -> ordered list of bags that take its extra pieces
    ctx.overflow, ctx.overflow_order = {}, {}
    do
        local spec, default = {}, nil
        for _, entry in ipairs(split(settings.overflow, ';')) do
            local k, v = entry:match('^(.-)=(.+)$')
            if k then
                local list = {}
                for _, bk in ipairs(split(v, '+')) do local b = find_bag(bk) if b then list[#list + 1] = b end end
                if trim(k):lower() == 'all' then default = list else
                    local tb = find_bag(trim(k))
                    if tb then spec[tb.id] = list end
                end
            end
        end
        local order, seen = {}, {}
        local function want(b) if b and not seen[b.id] then seen[b.id] = true order[#order + 1] = b end end
        for _, job in ipairs(ctx.focus) do want(ctx.assign[job]) end
        for _, rr in ipairs(ctx.rules) do want(rr.bag) end
        for _, ir in pairs(ctx.item_rules) do want(ir.bag) end
        want(ctx.shared)
        for _, b in ipairs(order) do
            local list = spec[b.id] or default
            if list then
                local clean = {}
                for _, ob in ipairs(list) do if ob.id ~= b.id and ob.id ~= 0 then clean[#clean + 1] = ob end end
                if #clean > 0 then
                    ctx.overflow[b.id] = clean
                    ctx.overflow_order[#ctx.overflow_order + 1] = b.id
                end
            end
        end
    end

    -- evict bags, in the order they fill; a job's own bag can't be one
    for _, name in ipairs(split(settings.evict, ',')) do
        local b = find_bag(name)
        if b and not ctx.targets[b.id] then
            local dup = false
            for _, e in ipairs(ctx.evicts or {}) do if e.id == b.id then dup = true end end
            if not dup then ctx.evicts = ctx.evicts or {} table.insert(ctx.evicts, b) end
        end
    end
    ctx.evict = ctx.evicts and ctx.evicts[1]

    local owned = {}
    for _, it in ipairs(s.items) do owned[it.id] = true end

    local ignore_names = {}
    for _, n in ipairs(split(settings.ignore, ',')) do ignore_names[n:lower()] = true end
    for id in pairs(owned) do
        local it = res.items[id]
        if it and (ignore_names[(it.en or ''):lower()] or ignore_names[(it.enl or ''):lower()]) then
            ctx.ignore[id] = true
        end
    end

    ctx.vars = item_vars()
    ctx.via = {}
    for _, job in ipairs(ctx.focus) do
        local jid, ids = JOB_IDS[job], nil
        if settings.mode ~= 'jobs' then
            local paths, err, use_list = gs_files(job)
            if use_list then
                ids = nil
            elseif #paths > 0 then
                local via
                ids, via = ids_from_gs(paths, jid, ctx.vars)
                for id, v in pairs(via) do ctx.via[id] = ctx.via[id] or v end
                ctx.sources[job] = 'GearSwap: ' .. short_names(paths)
            elseif settings.mode == 'gearswap' then
                ids = {}
                ctx.sources[job] = 'no GearSwap file' .. (err and (' (' .. err .. ')') or '') .. ', nothing picked'
            end
        end
        if not ids then
            ids = {}
            for id in pairs(owned) do
                local it = res.items[id]
                if is_gear(it) and can_equip(it, jid) and not (settings.skip_all_jobs and job_count(it) >= 22) then
                    ids[id] = true
                end
            end
            ctx.sources[job] = 'job list (gear ' .. job .. ' can wear)'
                .. (parse_map(settings.files)[job] == 'none' and ', your choice' or '')
        end
        for id in pairs(ids) do
            if owned[id] and not ctx.ignore[id] then
                ctx.want[id] = ctx.want[id] or {}
                table.insert(ctx.want[id], job)
            end
        end
    end
    return ctx
end

-- Where an item belongs. Returns bag, jobs-that-use-it, is_eviction.
local function park_key(it) return it.id .. '|' .. tostring(it.ext) end

local function destination(it, ctx)
    if ctx.ignore[it.id] then return nil end
    -- keepinv: what was already in the inventory stays, but pieces this addon brought in keep going
    if it.bag.id == 0 and settings.keep_inventory and not brought[park_key(it)] then return nil end
    -- picked up into the inventory on its way out of a job bag: keep going
    if it.bag.id == 0 and ctx.parked[park_key(it)] then
        return ctx.parked[park_key(it)], nil, true
    end
    local js = ctx.want[it.id]
    local r = res.items[it.id]
    if r then
        local ir = ctx.item_rules[(r.en or ''):lower()] or ctx.item_rules[(r.enl or ''):lower()]
        if ir then return ir.bag, js, nil, ir.label end
        if is_gear(r) then
            -- job rules before all-jobs rules, in the order they were added
            for pass = 1, 2 do
                for _, rr in ipairs(ctx.rules) do
                    local applies
                    if rr.job == 'ALL' then
                        applies = (pass == 2)
                    elseif rr.job then
                        applies = pass == 1 and js ~= nil
                        if applies then
                            applies = false
                            for _, j in ipairs(js) do if j == rr.job then applies = true end end
                        end
                    else
                        applies = pass == 2 and js ~= nil
                    end
                    if applies and GROUPS[rr.group](r) then return rr.bag, js, nil, rr.label end
                end
            end
        end
    end
    if js then
        if #js > 1 then
            if ctx.shared then return ctx.shared, js end
            -- already in the bag of one of the jobs that use it: leave it there
            for _, j in ipairs(js) do
                if ctx.assign[j] and ctx.assign[j].id == it.bag.id then return it.bag, js end
            end
        end
        for _, j in ipairs(js) do
            if ctx.assign[j] then return ctx.assign[j], js end
        end
        return nil, js
    end
    if ctx.evicts and ctx.targets[it.bag.id] then
        return ctx.evicts[1], nil, true   -- the actual evict bag is picked in pending_moves
    end
end

local function why_stuck(m, s)
    if m.item.status ~= 0 then return m.item.status == 5 and 'equipped' or 'in use (bazaar, etc.)' end
    if not s.bags[m.to.id].enabled then return m.to.name .. ' not unlocked' end
    if s.bags[m.to.id].ignored then return m.to.name .. ' is ignored' end
    if not accessible(m.item.bag, s) or not accessible(m.to, s) then return 'Mog House only' end
end

local function pending_moves(s, ctx)
    local list, evicts = {}, {}
    for _, it in ipairs(s.items) do
        local to, js, ev, rl = destination(it, ctx)
        if to and to.id ~= it.bag.id then
            local m = {item = it, to = to, jobs = js, evict = ev, rule = rl,
                       key = it.bag.id .. ':' .. it.slot .. ':' .. it.id}
            list[#list + 1] = m
            if ev and it.bag.id ~= 0 then evicts[#evicts + 1] = m end
        end
    end
    -- overflow: when a bag can't take everything meant for it, the extra pieces go to its overflow bags.
    -- Pieces already sitting in one of those bags stay there first, so nothing shuffles back and forth.
    ctx.overflowed = {}
    if ctx.overflow_order and #ctx.overflow_order > 0 then
        local function live(m) return not why_stuck(m, s) end
        local inc, out = {}, {}
        for _, m in ipairs(list) do
            if live(m) then
                inc[m.to.id] = (inc[m.to.id] or 0) + 1
                out[m.item.bag.id] = (out[m.item.bag.id] or 0) + 1
            end
        end
        local function room(id)
            local r = s.bags[id]
            if not r.enabled or r.ignored then return 0 end
            return r.free + (out[id] or 0) - (inc[id] or 0)
        end
        for _, tid in ipairs(ctx.overflow_order) do
            local olist = ctx.overflow[tid]
            local need = -room(tid)
            if need > 0 then
                local in_over = {}
                for _, ob in ipairs(olist) do in_over[ob.id] = true end
                for i = #list, 1, -1 do
                    local m = list[i]
                    if need <= 0 then break end
                    if m.to.id == tid and in_over[m.item.bag.id] and live(m) then
                        ctx.overflowed[m.key] = {at = m.item.bag, main = m.to}
                        table.remove(list, i)
                        inc[tid] = inc[tid] - 1
                        out[m.item.bag.id] = out[m.item.bag.id] - 1
                        need = need - 1
                    end
                end
                for _, m in ipairs(list) do
                    if need <= 0 then break end
                    if m.to.id == tid and not m.overflow and live(m) then
                        for _, ob in ipairs(olist) do
                            if room(ob.id) > 0 and accessible(ob, s) then
                                inc[tid] = inc[tid] - 1
                                inc[ob.id] = (inc[ob.id] or 0) + 1
                                m.overflow, m.to = m.to, ob
                                need = need - 1
                                break
                            end
                        end
                    end
                end
            end
        end
    end

    -- share evicted items out over the evict bags: fill the first, then the next...
    if #evicts > 0 and ctx.evicts then
        local room = {}
        for _, b in ipairs(ctx.evicts) do
            local r = s.bags[b.id]
            room[b.id] = (r.enabled and not r.ignored and accessible(b, s)) and r.free or 0
        end
        for _, m in ipairs(list) do   -- pieces already on their way (parked in the inventory)
            if m.evict and m.item.bag.id == 0 and room[m.to.id] then room[m.to.id] = room[m.to.id] - 1 end
        end
        for _, m in ipairs(evicts) do
            for _, b in ipairs(ctx.evicts) do
                if room[b.id] > 0 then
                    m.to = b
                    room[b.id] = room[b.id] - 1
                    break
                end
            end
            -- no room anywhere: it stays aimed at the first one, and shows as "full"
        end
    end
    return list
end

local function evict_names(ctx)
    if not ctx.evicts then return 'off' end
    local n = {}
    for _, b in ipairs(ctx.evicts) do n[#n + 1] = b.name end
    return table.concat(n, ', ')
end


-- The next single move to make, or nil when nothing more can be done.
local function choose(s, ctx, blocked)
    local live = {}
    for _, m in ipairs(pending_moves(s, ctx)) do
        if not why_stuck(m, s) and not blocked[m.key] then live[#live + 1] = m end
    end
    local inv = s.bags[0]
    local function free(id) return s.bags[id].free end

    -- 1. something in the inventory whose bag has room: put it away
    for _, m in ipairs(live) do
        if m.item.bag.id == 0 and free(m.to.id) > 0 then return 'put', m end
    end
    -- 2. something that belongs in the inventory
    for _, m in ipairs(live) do
        if m.to.id == 0 and inv.free > 0 then return 'get', m end
    end
    -- What's blocked: full bags that pending gear is waiting to get into, and the subset that a
    -- piece already sitting in the inventory is waiting for.
    local full, waiting = {}, {}
    for _, m in ipairs(live) do
        if free(m.to.id) <= 0 then
            full[m.to.id] = true
            if m.item.bag.id == 0 then waiting[m.to.id] = true end
        end
    end

    -- 3. pull into the inventory on the way to a bag with room. Evictions first (they make room),
    --    then pieces whose leaving opens a slot something else is waiting for, so that two full
    --    wardrobes trading gear fill each other's free slot instead of taking from elsewhere.
    if inv.free > 0 then
        local best, best_score
        for _, m in ipairs(live) do
            if m.item.bag.id ~= 0 and m.to.id ~= 0 and free(m.to.id) > 0 then
                local src = m.item.bag.id
                local score = (m.evict and 4) or (waiting[src] and 3) or (full[src] and 2) or 1
                if not best or score > best_score then best, best_score = m, score end
            end
        end
        if best then return 'get', best end
    end
    -- 4. stuck (two full wardrobes that need to trade): park one piece in the inventory, preferring
    --    one whose bag has a piece coming straight back the other way
    if inv.free > settings.keep_free then
        local best, best_score
        for _, m in ipairs(live) do
            if m.item.bag.id ~= 0 and full[m.item.bag.id] then
                local score = 1
                for _, o in ipairs(live) do
                    if o.item.bag.id == m.to.id and o.to.id == m.item.bag.id then score = 2 break end
                end
                if not best or score > best_score then best, best_score = m, score end
            end
        end
        if best then return 'get', best end
    end
    return nil
end

------------------------------------------------------------------------
-- plan report
------------------------------------------------------------------------
local function analyze(s, ctx)
    local a = {bags = {}, order = {}, multi = 0, stuck = {}, evict = 0, unassigned = {}}
    local function stat(b)
        if not a.bags[b.id] then
            a.bags[b.id] = {bag = b, jobs = {}, total = 0, here = 0, move = 0, incoming = 0, outgoing = 0}
            a.order[#a.order + 1] = b.id
        end
        return a.bags[b.id]
    end
    for _, job in ipairs(ctx.focus) do
        local b = ctx.assign[job]
        if b then table.insert(stat(b).jobs, job) else a.unassigned[#a.unassigned + 1] = job end
    end
    if ctx.shared then table.insert(stat(ctx.shared).jobs, 'shared') end
    for _, rr in ipairs(ctx.rules) do table.insert(stat(rr.bag).jobs, rr.label) end
    local item_rule_bags = {}
    for _, ir in pairs(ctx.item_rules) do item_rule_bags[ir.bag.id] = true end
    for id in pairs(item_rule_bags) do
        local st = a.bags[id]
        if not st then table.insert(stat(BAG_BY_ID[id]).jobs, 'items') end
    end

    a.moves = pending_moves(s, ctx)
    local moving = {}
    for _, m in ipairs(a.moves) do moving[m.key] = m end
    for _, it in ipairs(s.items) do
        local to, js, ev, rl = destination(it, ctx)
        if js and #js > 1 and not rl then a.multi = a.multi + 1 end
        if to and (js or rl) and not ev then
            local st = stat(to)
            st.total = st.total + 1
            st.over = st.over or 0
            local key = it.bag.id .. ':' .. it.slot .. ':' .. it.id
            local m = moving[key]
            if to.id == it.bag.id then st.here = st.here + 1
            elseif ctx.overflowed[key] then st.over = st.over + 1
            elseif m and m.overflow then st.over = st.over + 1 st.over_move = (st.over_move or 0) + 1
            else st.move = st.move + 1 end
        end
    end
    for _, it in ipairs(s.items) do
        local st = a.bags[it.bag.id]
        if st and not destination(it, ctx) then st.idle = (st.idle or 0) + 1 end
    end
    for _, m in ipairs(a.moves) do
        local why = why_stuck(m, s)
        if why then
            a.stuck[why] = (a.stuck[why] or 0) + 1
        else
            if a.bags[m.to.id] then a.bags[m.to.id].incoming = a.bags[m.to.id].incoming + 1 end
            if a.bags[m.item.bag.id] then a.bags[m.item.bag.id].outgoing = a.bags[m.item.bag.id].outgoing + 1 end
            if m.evict then
                a.evict = a.evict + 1
                a.evict_to = a.evict_to or {}
                a.evict_to[m.to.id] = (a.evict_to[m.to.id] or 0) + 1
            end
        end
    end

    -- what will stop gear moving, in words: {long = for chat, short = for the window}
    a.problems = {}
    local inv = s.bags[0]
    for _, id in ipairs(a.order) do
        local st, r = a.bags[id], s.bags[id]
        local short = st.incoming - (r.free + st.outgoing)
        if r.enabled and short > 0 then
            local idle = st.idle or 0
            if idle > 0 then
                a.problems[#a.problems + 1] = {
                    long = ('%s is %s short: it holds %s none of your jobs use. '
                            .. '//wsort evict satchel (or another bag) moves them out, or //wsort overflow %s <bag> sends the extras elsewhere.'):format(
                            st.bag.name, plural(short, 'slot'), plural(idle, 'item'), short_key(st.bag)),
                    short = ('%s %d short: evict, or overflow'):format(st.bag.name, short)}
            else
                a.problems[#a.problems + 1] = {
                    long = ('%s is %s short: everything in it belongs there. Send the extras to another bag: '
                            .. '//wsort overflow %s w7 (or satchel...)'):format(st.bag.name, plural(short, 'slot'), short_key(st.bag)),
                    short = ('%s %d short: //wsort overflow'):format(st.bag.name, short)}
            end
        end
    end
    if a.evict > 0 then
        local room = 0
        for _, b in ipairs(ctx.evicts) do
            local r = s.bags[b.id]
            if r.enabled and not r.ignored and accessible(b, s) then room = room + r.free end
        end
        if a.evict > room then
            a.problems[#a.problems + 1] = {
                long = ('Evict bags (%s) have room for %d of the %s to move out. Add another: //wsort evict add sack'):format(
                    evict_names(ctx), room, plural(a.evict, 'item')),
                short = ('Evict room %d of %d: //wsort evict add <bag>'):format(room, a.evict)}
        end
    end
    local swaps = false
    for _, m in ipairs(a.moves) do
        if not why_stuck(m, s) and m.item.bag.id ~= 0 and m.to.id ~= 0 and s.bags[m.to.id].free <= 0 then swaps = true end
    end
    local need = swaps and 2 or 1
    local from_bags = false
    for _, m in ipairs(a.moves) do
        if not why_stuck(m, s) and m.item.bag.id ~= 0 then from_bags = true end
    end
    if from_bags and inv.free < need then
        a.problems[#a.problems + 1] = {
            long = ('Free %d inventory slots (you have %d). Gear goes through your inventory, and full wardrobes '
                    .. 'swapping gear need 2.'):format(need, inv.free),
            short = ('Free %d inventory slots (have %d)'):format(need, inv.free)}
    end
    return a
end

-- Why one move can't happen right now.
local function blocked_reason(m, s)
    local why = why_stuck(m, s)
    if why then return why end
    local inv, to = s.bags[0], s.bags[m.to.id]
    if m.item.bag.id ~= 0 and inv.free == 0 then return 'inventory full' end
    if to.free <= 0 then
        return m.to.name .. ' full' .. (inv.free < 2 and ' (swapping needs 2 free inventory slots)' or '')
    end
    return 'waiting'
end

local function print_plan(full_filter)
    local s = snapshot()
    local ctx = build_context(s)
    if #ctx.focus == 0 then say('No jobs picked yet. Start with //wsort setup', C_WARN) return end
    local a = analyze(s, ctx)

    say('Plan for ' .. table.concat(ctx.focus, ', ') .. (s.mog and '  (in your Mog House)' or ''))
    for _, id in ipairs(a.order) do
        local st, r = a.bags[id], s.bags[id]
        local room = r.free + st.outgoing
        local short = st.incoming - room
        local txt = ('%s > %s: %s, %d there, %d to move'):format(
            table.concat(st.jobs, '/'), st.bag.name, plural(st.total, 'piece'), st.here, st.move)
        if (st.over or 0) > 0 then
            local names = {}
            for _, ob in ipairs(ctx.overflow[id] or {}) do names[#names + 1] = ob.name end
            txt = txt .. (', %d in overflow (%s)'):format(st.over, table.concat(names, ', '))
        end
        if not r.enabled then
            line(txt .. '  - ' .. st.bag.name .. ' is not unlocked', C_BAD)
        elseif r.ignored then
            line(txt .. '  - ' .. st.bag.name .. ' is ignored, so nothing moves in', C_BAD)
        elseif short > 0 then
            line(txt .. '  - ' .. plural(short, 'slot') .. ' short', C_WARN)
        else
            line(txt, st.move == 0 and C_GOOD or C_MAIN)
        end
    end
    for _, pr in ipairs(a.problems) do line(pr.long, C_BAD) end
    for _, r in ipairs(parse_rules()) do line('Rule: ' .. rule_text(r), C_DIM) end
    for _, tid in ipairs(ctx.overflow_order or {}) do
        local names = {}
        for _, ob in ipairs(ctx.overflow[tid]) do names[#names + 1] = ob.name end
        line('Overflow: ' .. BAG_BY_ID[tid].name .. ' > ' .. table.concat(names, ', '), C_DIM)
    end
    local ign = {}
    for _, b in ipairs(BAGS) do if s.bags[b.id].ignored then ign[#ign + 1] = b.name end end
    if #ign > 0 then line('Ignored bags (nothing in or out): ' .. table.concat(ign, ', '), C_DIM) end
    if settings.keep_inventory then line('keepinv is on: what\'s already in your inventory stays there.', C_DIM) end
    if ctx.vars and ctx.vars.path then
        local n, names = 0, name_ids()
        for _, nm in pairs(ctx.vars.map) do if names[nm:lower()] then n = n + 1 end end
        line('Augmented gear from ' .. (ctx.vars.path:match('([^/\\]+)$') or ctx.vars.path)
             .. ' (' .. n .. ' variables): each piece goes to the jobs whose files use it.', C_DIM)
    end
    for _, job in ipairs(ctx.focus) do
        line(job .. ' gear from ' .. (ctx.sources[job] or '?'), C_DIM)
    end
    if #a.unassigned > 0 then
        line('No bag picked for ' .. table.concat(a.unassigned, ', ') .. ': //wsort assign <job> <bag>', C_WARN)
    end
    if a.multi > 0 and not ctx.shared then
        line(plural(a.multi, 'piece') .. ' fit more than one of these jobs. Each stays in a job bag it is already in, '
             .. 'else goes to the first job listed. //wsort shared <bag> gives them their own bag. '
             .. '//wsort check <item> says why a piece stays.', C_DIM)
    end
    if a.evict > 0 then
        local parts = {}
        for _, b in ipairs(ctx.evicts) do
            if a.evict_to and a.evict_to[b.id] then parts[#parts + 1] = b.name .. ' ' .. a.evict_to[b.id] end
        end
        line(plural(a.evict, 'item') .. ' in the job bags that none of these jobs use will go to: '
             .. table.concat(parts, ', ') .. '.', C_DIM)
    end
    for why, n in pairs(a.stuck) do
        line(plural(n, 'piece') .. ' can\'t move: ' .. why
             .. (why == 'Mog House only' and ' (go to your Mog House)' or ''), C_WARN)
    end

    if full_filter then
        local shown = 0
        for _, m in ipairs(a.moves) do
            local js = (m.rule or (m.jobs and table.concat(m.jobs, '/')) or 'evict')
                       .. (m.overflow and (', overflow for ' .. m.overflow.name) or '')
            if full_filter == 'full' or (m.jobs and js:find(full_filter, 1, true)) then
                local why = why_stuck(m, s)
                line(('%s: %s > %s (%s)%s'):format(item_name(m.item.id), m.item.bag.name, m.to.name, js,
                     why and ('  - ' .. why) or ''), why and C_WARN or C_MAIN)
                shown = shown + 1
            end
        end
        if shown == 0 then line('Nothing to move.', C_GOOD) end
    else
        line('//wsort plan full lists every move.  //wsort go starts moving.', C_DIM)
    end
end

local function print_bags()
    local s = snapshot()
    say('Your bags' .. (s.mog and ' (you are in your Mog House)' or '') .. ':')
    for _, b in ipairs(BAGS) do
        local r = s.bags[b.id]
        if r.enabled then
            line(('%s: %d / %d (%d free)%s'):format(b.name, r.used, r.max, r.free,
                 b.mobile and '' or ', Mog House only'), r.free == 0 and C_WARN or C_MAIN)
        elseif b.wardrobe then
            line(b.name .. ': not unlocked', C_DIM)
        end
    end
end

------------------------------------------------------------------------
-- moving
------------------------------------------------------------------------
local run = nil

local function finish(reason)
    if not run then return end
    local placed, steps = run.placed, run.steps
    run = nil
    say(('%s %s put away (%s).'):format(reason or 'Done.', plural(placed, 'piece'), plural(steps, 'step')), C_GOOD)
    local s = snapshot()
    local ctx = build_context(s)
    local left, stuck = 0, {}
    for _, m in ipairs(pending_moves(s, ctx)) do
        left = left + 1
        local why = blocked_reason(m, s)
        stuck[why] = (stuck[why] or 0) + 1
    end
    for why, n in pairs(stuck) do line(plural(n, 'piece') .. ' left: ' .. why, C_WARN) end
    if left == 0 then line('Every piece is in its bag.', C_GOOD) end
    if left > 0 then
        for _, pr in ipairs(analyze(s, ctx).problems) do line(pr.long, C_BAD) end
    end
    ui_last = ('%s %s put away, %d left'):format(reason or 'Done.', plural(placed, 'piece'), left)
    ui_refresh()
end

local run_gen = 0

local function tick(gen)
    if not run or run.gen ~= gen then return end

    -- wait for the last move to show up before choosing the next one
    if run.expect then
        local e = run.expect
        local cur = windower.ffxi.get_items(e.bag, e.slot)
        local still = cur and cur.id == e.id
        if still and os.time() - e.t < 4 then
            coroutine.schedule(function() tick(gen) end, 0.2)
            return
        end
        if still then
            run.fails[e.key] = (run.fails[e.key] or 0) + 1
            if run.fails[e.key] >= 2 then
                run.blocked[e.key] = true
                say(item_name(e.id) .. ' would not move; skipping it.', C_WARN)
            end
        elseif e.final then
            if e.pk and e.to ~= 0 then brought[e.pk] = nil end
            run.placed = run.placed + 1
            table.insert(ui_recent, 1, e.label)
            table.insert(ui_recent_ids, 1, e.id)
            while #ui_recent > 5 do table.remove(ui_recent) end
            while #ui_recent_ids > 5 do table.remove(ui_recent_ids) end
        end
        run.expect = nil
        ui_refresh()
    end

    if run.steps >= run.limit then finish('Stopped (too many steps).') return end

    local s = snapshot()
    local kind, m = choose(s, run.ctx, run.blocked)
    if not kind then finish() return end

    local it = m.item
    run.current = item_name(it.id) .. ' > ' .. (kind == 'put' and m.to.name or 'Inventory')
    run.current_id = it.id
    if kind == 'put' then
        windower.ffxi.put_item(m.to.id, it.slot, it.count)
    else
        windower.ffxi.get_item(it.bag.id, it.slot, it.count)
        brought[park_key(it)] = true
        if m.evict and m.to.id ~= 0 then run.ctx.parked[park_key(it)] = m.to end
    end
    run.steps = run.steps + 1
    run.expect = {bag = it.bag.id, slot = it.slot, id = it.id, t = os.time(), key = m.key,
                  final = (kind == 'put') or (m.to.id == 0),
                  label = item_name(it.id) .. ' > ' .. m.to.name, pk = park_key(it), to = m.to.id}
    ui_refresh()
    coroutine.schedule(function() tick(gen) end, math.max(0.3, tonumber(settings.delay) or 0.6))
end

local function start_run()
    if run then say('Already moving. //wsort stop to stop.', C_WARN) return end
    local s = snapshot()
    local ctx = build_context(s)
    if #ctx.focus == 0 then say('No jobs picked yet. Start with //wsort setup', C_WARN) return end
    if next(ctx.assign) == nil then say('No bags picked yet. //wsort assign <job> <bag>', C_WARN) return end
    if settings.mode ~= 'jobs' then
        local fmap, unsure = parse_map(settings.files), {}
        for _, job in ipairs(ctx.focus) do
            if not fmap[job] then unsure[#unsure + 1] = job end
        end
        if #unsure > 0 then
            say('Before moving, check which GearSwap files to use for ' .. table.concat(unsure, ', ') .. '.', C_WARN)
            start_files(unsure, false)
            return
        end
    end
    local moves, n, stuck = pending_moves(s, ctx), 0, {}
    for _, m in ipairs(moves) do
        local why = why_stuck(m, s)
        if why then stuck[why] = (stuck[why] or 0) + 1 else n = n + 1 end
    end
    if n == 0 then
        say(#moves == 0 and 'Nothing to move: every piece is already in its bag.' or 'Nothing can move right now.', C_GOOD)
        for why, c in pairs(stuck) do line(plural(c, 'piece') .. ': ' .. why, C_WARN) end
        return
    end
    run_gen = run_gen + 1
    run = {gen = run_gen, ctx = ctx, blocked = {}, fails = {}, steps = 0, placed = 0, limit = n * 4 + 40, total = n}
    ui_last = nil
    ui_recent, ui_recent_ids = {}, {}
    say(('Moving %s... (//wsort stop to stop)'):format(plural(n, 'item')))
    tick(run_gen)
end

------------------------------------------------------------------------
-- setup questions
------------------------------------------------------------------------
local wizard = nil

local function suggest(picks, s)
    local used = {}
    for _, b in pairs(picks) do used[b.id] = true end
    for n = 1, 8 do
        local b = WARDROBES[n]
        if s.bags[b.id].enabled and not s.bags[b.id].ignored and not used[b.id] then return b end
    end
end

local function ask_bag()
    local job = wizard.jobs[wizard.idx]
    wizard.suggest = suggest(wizard.picks, snapshot())
    say(('Step 2/4: which bag should %s gear go into? (%d of %d)'):format(job, wizard.idx, #wizard.jobs))
    if wizard.suggest then
        line('//wsort ok = ' .. wizard.suggest.name .. ',  //wsort ok all = take the suggestion for every job left')
    end
    line('or name one: //wsort w3  (w1-w8, satchel, sack, case, inventory)', C_DIM)
end

local function finish_wizard()
    local amap = parse_map(settings.assign)
    for job, b in pairs(wizard.picks) do amap[job] = b.key end
    settings.jobs = table.concat(wizard.jobs, ',')
    settings.assign = join_map(amap, wizard.jobs)
    save_settings()
    local jobs = wizard.jobs
    wizard = nil
    if settings.mode == 'jobs' then
        say('Saved. Step 4/4: check the plan, then //wsort go', C_GOOD)
        print_plan()
    else
        start_files(jobs, true)
    end
end

local function pick(b)
    local job = wizard.jobs[wizard.idx]
    wizard.picks[job] = b
    line(job .. ' > ' .. b.name, C_GOOD)
    wizard.idx = wizard.idx + 1
end

local function start_bags(jobs)
    wizard = {stage = 'bags', jobs = jobs, idx = 1, picks = {}}
    say('Jobs: ' .. table.concat(jobs, ', '))
    ask_bag()
end

local function start_wizard()
    print_bags()
    wizard = {stage = 'jobs'}
    local cur = focus_jobs()
    say('Step 1/4: which jobs do you want to sort? e.g. //wsort DRG WAR RUN BST'
        .. (#cur > 0 and ('  (now: ' .. table.concat(cur, ' ') .. ')') or ''))
end

------------------------------------------------------------------------
-- step 3: confirm each job's GearSwap files
------------------------------------------------------------------------
local function ask_file()
    local job = wizard.jobs[wizard.idx]
    local paths = gs_files(job, true)
    wizard.paths = paths
    local step = wizard.full and 'Step 3/4: ' or ''
    if #paths == 0 then
        say(('%sno GearSwap file found for %s. (%d of %d)'):format(step, job, wizard.idx, #wizard.jobs), C_WARN)
        line('//wsort yes = use every piece ' .. job .. ' can wear instead')
        line('or name the file: //wsort Valdimar_' .. job .. '_Gear.lua  (in GearSwap/data or your character folder)', C_DIM)
        return
    end
    local s = snapshot()
    local owned = {}
    for _, it in ipairs(s.items) do owned[it.id] = true end
    local ids = ids_from_gs(paths, JOB_IDS[job])
    local named, have = 0, 0
    for id in pairs(ids) do named = named + 1 if owned[id] then have = have + 1 end end
    say(('%sis this %s\'s GearSwap gear? (%d of %d)'):format(step, job, wizard.idx, #wizard.jobs))
    for i, p in ipairs(paths) do
        local rel = p:sub(#GS_DATA + 1)
        line(('%d. %s'):format(i, rel), C_GOOD)
    end
    line(('Together they name %s %s can wear; you have %d of them.'):format(plural(named, 'piece'), job, have), C_DIM)
    line('//wsort yes = use ' .. (#paths > 1 and 'all of these' or 'it')
         .. (#paths > 1 and ',  //wsort 2 = only file 2 (or 1 2 ...)' or ''))
    line('//wsort no = no GearSwap file, use every piece ' .. job .. ' can wear,  or name the right file', C_DIM)
end

local function file_done(choice)
    local job = wizard.jobs[wizard.idx]
    local fmap = parse_map(settings.files)
    fmap[job] = choice
    local order = {}
    for k in pairs(fmap) do order[#order + 1] = k end
    table.sort(order)
    settings.files = join_map(fmap, order)
    save_settings()
    line(job .. ': ' .. (choice == 'none' and ('every piece ' .. job .. ' can wear') or choice:gsub('%+', ' + ')), C_GOOD)
    wizard.idx = wizard.idx + 1
    if wizard.idx <= #wizard.jobs then ask_file() return end
    local full = wizard.full
    wizard = nil
    say((full and 'Step 4/4: ' or 'Files saved. ') .. 'check the plan, then //wsort go', C_GOOD)
    print_plan()
end

local function file_answer(words)
    local job = wizard.jobs[wizard.idx]
    local a = (words[1] or ''):lower()
    local paths = wizard.paths or {}
    local function rel(p) return p:match('([^/\\]+)$') or p end

    if a == 'yes' or a == 'y' or a == 'ok' then
        if #paths == 0 then file_done('none') return end
        local names = {}
        for _, p in ipairs(paths) do names[#names + 1] = rel(p) end
        file_done(table.concat(names, '+'))
        return
    end
    if a == 'no' or a == 'n' or a == 'none' then file_done('none') return end

    if tonumber(a) then
        local names = {}
        for _, w in ipairs(words) do
            local n = tonumber(w)
            if not n or not paths[n] then say('There is no file ' .. w .. ' in the list.', C_WARN) return end
            names[#names + 1] = rel(paths[n])
        end
        file_done(table.concat(names, '+'))
        return
    end

    -- a file name (or several joined with +)
    local name = table.concat(words, ' ')
    local names, missing = {}, {}
    for _, f in ipairs(split(name, '+')) do
        if not f:lower():match('%.lua$') then f = f .. '.lua' end
        local ok = false
        for _, p in ipairs({GS_DATA .. player_name() .. '/' .. f, GS_DATA .. f}) do
            if windower.file_exists(p) then ok = true break end
        end
        if ok then names[#names + 1] = f else missing[#missing + 1] = f end
    end
    if #missing > 0 then
        say('Can\'t find ' .. table.concat(missing, ', ') .. ' in GearSwap/data or GearSwap/data/'
            .. player_name() .. '/. Check the name and try again.', C_WARN)
        return
    end
    file_done(table.concat(names, '+'))
end

start_files = function(jobs, full)
    wizard = {stage = 'files', jobs = jobs, idx = 1, full = full}
    ask_file()
end

local function wizard_answer(words)
    if wizard.stage == 'files' then file_answer(words) return end
    if wizard.stage == 'jobs' then
        local jobs, bad = parse_jobs(words)
        if #bad > 0 or #jobs == 0 then
            say('Not a job: ' .. table.concat(bad, ', ') .. '. Use the short names, e.g. //wsort DRG WAR', C_WARN)
            return
        end
        start_bags(jobs)
        return
    end

    local a = (words[1] or ''):lower()
    if a == 'ok' or a == 'yes' or a == 'y' then
        if not wizard.suggest then say('No unused wardrobe left to suggest; name a bag.', C_WARN) return end
        pick(wizard.suggest)
        if (words[2] or ''):lower() == 'all' then
            local s = snapshot()
            while wizard.idx <= #wizard.jobs do
                local sug = suggest(wizard.picks, s)
                if not sug then break end
                pick(sug)
            end
        end
    else
        local b = find_bag(table.concat(words, ' '))
        if not b then say('Don\'t know a bag called "' .. table.concat(words, ' ') .. '".', C_WARN) return end
        if not snapshot().bags[b.id].enabled then say(b.name .. ' is not unlocked on this character.', C_WARN) return end
        pick(b)
    end
    if wizard.idx > #wizard.jobs then finish_wizard() else ask_bag() end
end


------------------------------------------------------------------------
-- display window
------------------------------------------------------------------------
local ui = {main = nil, buttons = {}, shown = false, pressed = nil, next_refresh = 0}

local function cs(rgb, s) return ('\\cs(%d,%d,%d)%s\\cr'):format(rgb[1], rgb[2], rgb[3], s) end
local K = {
    title = {240, 200, 110}, head = {150, 160, 185}, text = {225, 225, 230}, dim = {130, 130, 145},
    good = {120, 220, 120}, warn = {240, 190, 80}, bad = {240, 105, 105}, accent = {120, 190, 240},
}

local function box_settings(x, y, draggable, bg)
    return {
        pos = {x = x, y = y},
        bg = {alpha = settings.ui.alpha, red = bg[1], green = bg[2], blue = bg[3], visible = true},
        flags = {draggable = draggable, bold = false},
        padding = 4,
        text = {font = settings.ui.font, size = settings.ui.size, red = 225, green = 225, blue = 230,
                stroke = {width = 1, alpha = 160, red = 0, green = 0, blue = 0}},
    }
end

local function pad(s, n) s = tostring(s) if #s >= n then return s:sub(1, n) end return s .. (' '):rep(n - #s) end
local function rpad(s, n) s = tostring(s) if #s >= n then return s end return (' '):rep(n - #s) .. s end

local function bar(done, total, width)
    local f = total > 0 and math.floor(done / total * width + 0.5) or 0
    return '[' .. ('#'):rep(f) .. ('-'):rep(width - f) .. ']'
end

local BUTTONS = {
    {label = 'Plan',    action = function() print_plan('full') end},
    {label = 'Go',      action = function() start_run() end,             off = function() return run ~= nil end},
    {label = 'Stop',    action = function() if run then finish('Stopped.') end end, off = function() return run == nil end},
    {label = 'Refresh', action = function() ui_refresh() end},
    {label = 'Setup',   action = function() start_wizard() end},
    {label = 'Export',  action = function() export_csv({}) end},
    {label = 'x',       action = function() settings.ui.visible = false save_settings() ui_refresh() end, close = true},
}

local function ui_destroy()
    if ui.main then ui.main:destroy() ui.main = nil end
    for _, b in ipairs(ui.buttons) do b.t:destroy() end
    ui.buttons, ui.shown = {}, false
end

local function ui_build()
    ui_destroy()
    ui.main = texts.new('', box_settings(settings.ui.x, settings.ui.y, not settings.ui.locked, {18, 20, 26}))
    for _, def in ipairs(BUTTONS) do
        local bt = texts.new('', box_settings(settings.ui.x, settings.ui.y, false, {44, 50, 66}))
        ui.buttons[#ui.buttons + 1] = {t = bt, def = def}
    end
end

-- Every bag you have and how full it is, three to a line.
local BAG_SHORT = {[0] = 'Inv', [5] = 'Satchel', [6] = 'Sack', [7] = 'Case', [8] = 'W1', [10] = 'W2', [11] = 'W3',
    [12] = 'W4', [13] = 'W5', [14] = 'W6', [15] = 'W7', [16] = 'W8', [1] = 'Safe', [9] = 'Safe2', [2] = 'Storage', [4] = 'Locker'}
local function bag_lines(s)
    local out, cells = {}, {}
    for _, b in ipairs(BAGS) do
        local r = s.bags[b.id]
        if r.enabled then
            local col
            if r.ignored then col = K.dim
            elseif r.free == 0 then col = K.bad
            elseif r.free <= 5 then col = K.warn
            elseif not accessible(b, s) then col = K.dim
            else col = K.text end
            local name = BAG_SHORT[b.id] .. (r.ignored and '*' or '')
            cells[#cells + 1] = cs(col, pad(name, 8) .. rpad(r.used .. '/' .. r.max, 6))
        end
    end
    for i = 1, #cells, 3 do
        out[#out + 1] = table.concat({cells[i], cells[i + 1] or '', cells[i + 2] or ''}, '  ')
    end
    return out
end

local function render(s, ctx)
    local L = {}
    local status
    if run then status = cs(K.accent, 'MOVING')
    elseif wizard then status = cs(K.warn, 'SETUP')
    else status = cs(K.dim, 'idle') end
    L[#L + 1] = cs(K.title, pad('WardrobeSort', 34)) .. rpad(status, 6)

    if #ctx.focus == 0 then
        if not wizard then
            L[#L + 1] = cs(K.dim, 'No jobs picked yet.')
            L[#L + 1] = cs(K.dim, 'Click Setup, or type //wsort setup')
        end
        if settings.ui.bags then
            L[#L + 1] = ''
            for _, l in ipairs(bag_lines(s)) do L[#L + 1] = l end
        end
    else
        local a = analyze(s, ctx)
        L[#L + 1] = cs(K.head, pad('For', 12) .. pad('Bag', 12) .. rpad('Gear', 5) .. rpad('Here', 6)
                    .. rpad('Move', 6) .. rpad('Over', 6) .. rpad('Used', 8))
        local total_move, short_any = 0, false
        for _, m in ipairs(a.moves) do
            if not why_stuck(m, s) then total_move = total_move + 1 end
        end
        for _, id in ipairs(a.order) do
            local st, r = a.bags[id], s.bags[id]
            local short = st.incoming - (r.free + st.outgoing)
            if r.enabled and short > 0 then short_any = true end
            local used = r.ignored and 'ignored' or (r.enabled and (r.used .. '/' .. r.max) or 'locked')
            local rowcol = (not r.enabled or r.ignored) and K.bad or (st.move == 0 and K.good or K.text)
            local row = cs(rowcol, pad(table.concat(st.jobs, '/'), 12) .. pad(st.bag.name, 12)
                        .. rpad(st.total, 5) .. rpad(st.here, 6) .. rpad(st.move, 6))
                        .. cs((st.over or 0) > 0 and K.accent or K.dim, rpad((st.over or 0) > 0 and st.over or '-', 6))
            local usecol = (r.enabled and r.free == 0) and K.warn or K.dim
            row = row .. cs(usecol, rpad(used, 8))
            if r.enabled and short > 0 then row = row .. cs(K.bad, ' -' .. short) end
            L[#L + 1] = row
        end
        for _, job in ipairs(a.unassigned) do
            L[#L + 1] = cs(K.warn, pad(job, 12) .. 'no bag: //wsort assign ' .. job .. ' w1')
        end

        local inv = s.bags[0]
        L[#L + 1] = ''
        if settings.ui.bags then
            for _, l in ipairs(bag_lines(s)) do L[#L + 1] = l end
            L[#L + 1] = cs(K.dim, 'Mode ' .. settings.mode .. (settings.keep_inventory and '  keepinv on' or ''))
        else
            L[#L + 1] = cs(inv.free <= settings.keep_free and K.warn or K.dim,
                ('Inventory %d/%d'):format(inv.used, inv.max) .. (settings.keep_inventory and ' kept' or ''))
                .. cs(K.dim, '  Mode ' .. settings.mode)
        end
        L[#L + 1] = cs(K.dim, pad('Evict ' .. evict_names(ctx), 46))
        local ign = {}
        for _, b in ipairs(BAGS) do if s.bags[b.id].ignored then ign[#ign + 1] = b.name end end
        if #ign > 0 then L[#L + 1] = cs(K.dim, pad('Ignored ' .. table.concat(ign, ', '), 46)) end
        local stuck = {}
        for why, n in pairs(a.stuck) do stuck[#stuck + 1] = n .. ' ' .. why end
        if #stuck > 0 then
            table.sort(stuck)
            L[#L + 1] = cs(K.warn, 'Can\'t move: ' .. table.concat(stuck, ', '))
        end

        for _, pr in ipairs(a.problems) do L[#L + 1] = cs(K.bad, pr.short) end

        if run then
            L[#L + 1] = cs(K.accent, ('Moving %d/%d '):format(run.placed, run.total)) .. cs(K.accent, bar(run.placed, run.total, 20))
            if run.current then L[#L + 1] = cs(K.text, 'Now: ' .. pad(run.current, 41)) end
            for i, r in ipairs(ui_recent) do L[#L + 1] = cs(i == 1 and K.good or K.dim, ' ok ' .. r) end
        elseif not wizard then
            if total_move > 0 then
                L[#L + 1] = cs(short_any and K.warn or K.text, 'Ready: ' .. plural(total_move, 'piece') .. ' to move'
                               .. (short_any and ' (a bag is short on room)' or ''))
            else
                L[#L + 1] = cs(K.good, 'Every piece is in its bag.')
            end
            if ui_last then
                L[#L + 1] = cs(K.dim, 'Last: ' .. ui_last)
                for _, r in ipairs(ui_recent) do L[#L + 1] = cs(K.dim, ' ok ' .. r) end
            end
        end
    end

    if wizard then
        if wizard.stage == 'jobs' then
            L[#L + 1] = cs(K.warn, 'Setup 1/4: which jobs?')
            L[#L + 1] = cs(K.dim, 'type //wsort DRG WAR RUN BST')
        elseif wizard.stage == 'files' then
            local job = wizard.jobs[wizard.idx]
            local paths = wizard.paths or {}
            L[#L + 1] = cs(K.warn, ('%s%s GearSwap files? (%d of %d)'):format(wizard.full and 'Setup 3/4: ' or '',
                job, wizard.idx, #wizard.jobs))
            if #paths == 0 then
                L[#L + 1] = cs(K.dim, 'none found. //wsort yes = job list,')
                L[#L + 1] = cs(K.dim, 'or //wsort <file name>')
            else
                for i, p in ipairs(paths) do L[#L + 1] = cs(K.good, ('%d. %s'):format(i, pad(p:match('([^/\\]+)$') or p, 40))) end
                L[#L + 1] = cs(K.dim, '//wsort yes / no / 2 / <file name>')
            end
        else
            local job = wizard.jobs[wizard.idx]
            L[#L + 1] = cs(K.warn, ('Setup 2/4: bag for %s? (%d of %d)'):format(job, wizard.idx, #wizard.jobs))
            if wizard.suggest then
                L[#L + 1] = cs(K.dim, '//wsort ok = ' .. wizard.suggest.name .. ', //wsort ok all')
            end
            L[#L + 1] = cs(K.dim, 'or //wsort w3, satchel, sack...')
        end
    end

    ui.main:text(table.concat(L, '\n'))
    for _, b in ipairs(ui.buttons) do
        local off = b.def.off and b.def.off()
        b.t:text(cs(off and K.dim or K.text, ' ' .. b.def.label .. ' '))
    end
end

local function texts_refresh(ctx)
    local info = windower.ffxi.get_info() or {}
    if not settings.ui.visible or not info.logged_in then
        if ui.shown then
            ui.main:hide()
            for _, b in ipairs(ui.buttons) do b.t:hide() end
            ui.shown = false
        end
        return
    end
    if not ui.main then ui_build() end
    local s = snapshot()
    render(s, ctx or (run and run.ctx) or build_context(s))
    if not ui.shown then
        ui.main:show()
        for _, b in ipairs(ui.buttons) do b.t:show() end
        ui.shown = true
    end
    ui.next_refresh = os.time() + 5
end

-- keep the buttons under the panel; refresh now and then while idle
windower.register_event('prerender', function()
    if not ui.shown then return end
    local x, y = ui.main:pos()
    local _, h = ui.main:extents()
    if h and h > 0 then
        local bx = x
        for _, b in ipairs(ui.buttons) do
            b.t:pos(bx, y + h + 2)
            local bw = b.t:extents()
            bx = bx + ((bw and bw > 0) and bw or 40) + 3
        end
    end
    if not run and os.time() >= ui.next_refresh then ui_refresh() end
end)

windower.register_event('mouse', function(kind, x, y, delta, blocked)
    if blocked or not ui.shown then return end
    if kind == 1 then           -- left button down
        for _, b in ipairs(ui.buttons) do
            if b.t:hover(x, y) then ui.pressed = b return true end
        end
    elseif kind == 2 then       -- left button up
        if ui.pressed then
            local b = ui.pressed
            ui.pressed = nil
            if b.t:hover(x, y) and not (b.def.off and b.def.off()) then b.def.action() ui_refresh() end
            return true
        end
        local px, py = ui.main:pos()
        if px ~= settings.ui.x or py ~= settings.ui.y then
            settings.ui.x, settings.ui.y = px, py
            save_settings()
        end
    end
end)


------------------------------------------------------------------------
-- NUI window: the game's own window art, fonts, item icons and gauges (github.com/jintawk/nui)
-- The plain-text window above is the fallback when the plugin can't load or start.
------------------------------------------------------------------------
local N = {mod = nil, state = 'off', msg = nil, retry_at = nil, said = false,
           x = 0, y = 0, w = 0, h = 0, buttons = {}, close = nil, hover = nil, pressed = nil, drag = nil,
           shown = false, metrics = nil, wintype = nil, next_refresh = 0}

local LAYER_MAIN, LAYER_BUTTONS = 1, 2
local nui_send
local LH, PADX, TOP, ICON = 17, 16, 36, 16

local function nui_load()
    if N.mod ~= nil then return N.mod end
    package.cpath = windower.addon_path:gsub('\\', '/') .. 'libs/?.dll;' .. package.cpath
    local ok, m = pcall(require, '_wardrobesort')
    if ok and type(m) == 'table' then
        N.mod = m
    else
        N.mod, N.state, N.msg = false, 'failed', 'the plugin did not load: ' .. tostring(m)
    end
    return N.mod
end

-- mouse events come in UI px; nui draws in window px (they differ when the launcher's UI Scale isn't 1)
local function nui_scale()
    local ws = windower.get_windower_settings() or {}
    local xr = ws.x_res or ws.ui_x_res or 1920
    return xr / (ws.ui_x_res or xr), ws
end

local function nui_try_start()
    local m = nui_load()
    if not m then return false end
    local _, ws = nui_scale()
    pcall(m.screen, ws.x_res or ws.ui_x_res or 1920, ws.y_res or ws.ui_y_res or 1080)
    local ok, msg, retry = m.start()
    if ok then
        N.state, N.msg = 'live', nil
        local okm, met = pcall(m.metrics)
        N.metrics = okm and type(met) == 'table' and met or nil
        local okw, wt = pcall(m.wtread)
        if okw and wt then pcall(m.wintype, wt) N.wintype = wt end
        return true
    elseif retry then
        N.state, N.msg = 'waiting', msg
        N.retry_at = m.us() + retry * 1000
    else
        N.state, N.msg = 'failed', tostring(msg)
    end
    return false
end

local function use_nui()
    if settings.ui.engine == 'texts' then return false end
    if N.state == 'off' then nui_try_start() end
    return N.state == 'live'
end

-- text width in the client's body font
local function tw(s)
    s = tostring(s)
    local mo = N.metrics and N.metrics.moji
    if type(mo) ~= 'table' then return #s * 7 end
    local base = (mo[0] ~= nil) and 32 or 31
    local w = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 32 or b > 127 then b = 63 end
        w = w + (tonumber(mo[b - base]) or 7)
    end
    return w
end

local function hx(rgb, a) return ('%02X%02X%02X%s'):format(rgb[1], rgb[2], rgb[3], a or 'FF') end
local function clean(s) return (tostring(s):gsub('[\t\r\n]', ' ')) end
local function px(n) return ('%d'):format(n >= 0 and math.floor(n + 0.5) or math.ceil(n - 0.5)) end

local function cmd_list()
    local c = {}
    function c.T(x, y, col, s) c[#c + 1] = table.concat({'T', px(x), px(y), hx(col), clean(s)}, '\t') end
    function c.R(x0, y0, x1, y1, col) c[#c + 1] = table.concat({'R', px(x0), px(y0), px(x1), px(y1), col}, '\t') end
    function c.G(x, y, w, h, f, col)
        f = math.max(0, math.min(1, f or 0))
        c[#c + 1] = table.concat({'G', px(x), px(y), px(w), px(h), ('%.4f'):format(f), hx(col)}, '\t')
    end
    function c.I(x, y, size, id, grey)
        if id and id > 0 and id < 65535 then
            c[#c + 1] = table.concat({'I', px(x), px(y), px(size), ('%d'):format(id), 'FFFFFFFF', grey and '2' or '0'}, '\t')
        end
    end
    function c.W(x, y, w, h, title) c[#c + 1] = table.concat({'W', px(x), px(y), px(w), px(h), clean(title or ''), '0'}, '\t') end
    return c
end

-- the window's content, laid out top to bottom; returns commands, content width, bottom y
local function nui_content(s, ctx)
    local c = cmd_list()
    local y, maxw = TOP, 0
    local function line(col, text, x)
        x = x or PADX
        c.T(x, y, col, text)
        maxw = math.max(maxw, x + tw(text))
        y = y + LH
    end
    local function gap(n) y = y + (n or 6) end
    local function item_line(col, id, text, grey)
        c.I(PADX, y - 1, ICON, id, grey)
        c.T(PADX + ICON + 6, y, col, text)
        maxw = math.max(maxw, PADX + ICON + 6 + tw(text))
        y = y + math.max(LH, ICON + 2)
    end

    -- state, top right of the content
    local state, scol = 'idle', K.dim
    if run then state, scol = 'MOVING', K.accent elseif wizard then state, scol = 'SETUP', K.warn end
    local state_w = tw(state)

    local a
    if #ctx.focus == 0 then
        if not wizard then
            line(K.dim, 'No jobs picked yet.')
            line(K.dim, 'Click Setup, or type //wsort setup')
        end
    else
        a = analyze(s, ctx)
        -- the job / rule bag table
        local head = {'For', 'Bag', 'Gear', 'Here', 'Move', 'Over', 'Used'}
        local rows = {}
        for _, id in ipairs(a.order) do
            local st, r = a.bags[id], s.bags[id]
            local short = st.incoming - (r.free + st.outgoing)
            local used = r.ignored and 'ignored' or (r.enabled and (r.used .. '/' .. r.max) or 'locked')
            rows[#rows + 1] = {
                cells = {table.concat(st.jobs, '/'), st.bag.name, st.total, st.here, st.move,
                         (st.over or 0) > 0 and st.over or '-', used},
                col = (not r.enabled or r.ignored) and K.bad or (st.move == 0 and K.good or K.text),
                overcol = (st.over or 0) > 0 and K.accent or K.dim,
                usecol = (r.enabled and r.free == 0) and K.warn or K.dim,
                short = (r.enabled and short > 0) and short or nil,
                frac = (r.enabled and r.max > 0) and (r.used / r.max) or 0,
            }
        end
        local widths = {}
        for i, h in ipairs(head) do widths[i] = tw(h) end
        for _, row in ipairs(rows) do
            for i, v in ipairs(row.cells) do widths[i] = math.max(widths[i], tw(v)) end
        end
        local xs, x = {}, PADX
        for i = 1, #head do xs[i] = x x = x + widths[i] + (i <= 2 and 18 or 14) end
        local right = {false, false, true, true, true, true, true}
        local function cell(i, col, v)
            v = tostring(v)
            c.T(right[i] and (xs[i] + widths[i] - tw(v)) or xs[i], y, col, v)
        end
        for i, h in ipairs(head) do cell(i, K.head, h) end
        y = y + LH + 2
        for _, row in ipairs(rows) do
            for i = 1, 5 do cell(i, row.col, row.cells[i]) end
            cell(6, row.overcol, row.cells[6])
            cell(7, row.usecol, row.cells[7])
            local endx = xs[7] + widths[7]
            if row.short then
                c.T(endx + 8, y, K.bad, '-' .. row.short)
                endx = endx + 8 + tw('-' .. row.short)
            end
            maxw = math.max(maxw, endx)
            y = y + LH
        end
        for _, job in ipairs(a.unassigned) do line(K.warn, job .. ': no bag. //wsort assign ' .. job .. ' w1') end
        gap()
    end

    -- every bag, three to a line, each with a fill gauge
    if settings.ui.bags then
        local cells = {}
        local name_w, num_w = 0, 0
        for _, b in ipairs(BAGS) do
            local r = s.bags[b.id]
            if r.enabled then
                local col
                if r.ignored then col = K.dim
                elseif r.free == 0 then col = K.bad
                elseif r.free <= 5 then col = K.warn
                elseif not accessible(b, s) then col = K.dim
                else col = K.good end
                local name = BAG_SHORT[b.id] .. (r.ignored and '*' or '')
                local num = r.used .. '/' .. r.max
                cells[#cells + 1] = {name = name, num = num, col = col, frac = r.max > 0 and r.used / r.max or 0,
                                     textcol = (r.ignored or not accessible(b, s)) and K.dim or K.text}
                name_w, num_w = math.max(name_w, tw(name)), math.max(num_w, tw(num))
            end
        end
        local cw = name_w + 10 + num_w
        for i, cl in ipairs(cells) do
            local col_i = (i - 1) % 3
            local cx = PADX + col_i * (cw + 18)
            c.T(cx, y, cl.textcol, cl.name)
            c.T(cx + cw - tw(cl.num), y, cl.textcol, cl.num)
            c.G(cx, y + LH, cw, 7, cl.frac, cl.col)
            maxw = math.max(maxw, cx + cw)
            if col_i == 2 or i == #cells then y = y + LH + 12 end
        end
        gap(2)
    end

    if a then
        line(K.dim, 'Mode ' .. settings.mode .. (settings.keep_inventory and '   keepinv on' or '')
             .. '   Evict ' .. evict_names(ctx))
        local ign = {}
        for _, b in ipairs(BAGS) do if s.bags[b.id].ignored then ign[#ign + 1] = b.name end end
        if #ign > 0 then line(K.dim, 'Ignored ' .. table.concat(ign, ', ')) end
        local stuck = {}
        for why, n in pairs(a.stuck) do stuck[#stuck + 1] = n .. ' ' .. why end
        if #stuck > 0 then table.sort(stuck) line(K.warn, 'Can\'t move: ' .. table.concat(stuck, ', ')) end
        for _, pr in ipairs(a.problems) do line(K.bad, pr.short) end

        local total_move, short_any = 0, false
        for _, m in ipairs(a.moves) do if not why_stuck(m, s) then total_move = total_move + 1 end end
        for _, id in ipairs(a.order) do
            local st, r = a.bags[id], s.bags[id]
            if r.enabled and st.incoming - (r.free + st.outgoing) > 0 then short_any = true end
        end

        gap(4)
        if run then
            local label = ('Moving %d / %d'):format(run.placed, run.total)
            c.T(PADX, y, K.accent, label)
            local gx = PADX + tw('Moving 000 / 000') + 12
            local gw = math.max(140, maxw - gx)
            c.G(gx, y + 5, gw, 8, run.total > 0 and run.placed / run.total or 0, K.accent)
            maxw = math.max(maxw, gx + gw)
            y = y + LH + 4
            if run.current then item_line(K.text, run.current_id, 'Now: ' .. run.current) end
            for i, r in ipairs(ui_recent) do item_line(i == 1 and K.good or K.dim, ui_recent_ids[i], r, i > 1) end
        elseif not wizard then
            if total_move > 0 then
                line(short_any and K.warn or K.text, 'Ready: ' .. plural(total_move, 'piece') .. ' to move'
                     .. (short_any and ' (a bag is short on room)' or ''))
            else
                line(K.good, 'Every piece is in its bag.')
            end
            if ui_last then
                line(K.dim, 'Last: ' .. ui_last)
                for i, r in ipairs(ui_recent) do item_line(K.dim, ui_recent_ids[i], r, true) end
            end
        end
    end

    if wizard then
        gap(2)
        if wizard.stage == 'jobs' then
            line(K.warn, 'Setup 1/4: which jobs?')
            line(K.dim, 'type //wsort DRG WAR RUN BST')
        elseif wizard.stage == 'files' then
            local job = wizard.jobs[wizard.idx]
            local paths = wizard.paths or {}
            line(K.warn, ('%s%s GearSwap files? (%d of %d)'):format(wizard.full and 'Setup 3/4: ' or '', job, wizard.idx, #wizard.jobs))
            if #paths == 0 then
                line(K.dim, 'none found. //wsort yes = job list, or //wsort <file name>')
            else
                for i, p in ipairs(paths) do line(K.good, ('%d. %s'):format(i, p:match('([^/\\]+)$') or p)) end
                line(K.dim, '//wsort yes / no / 2 / <file name>')
            end
        else
            local job = wizard.jobs[wizard.idx]
            line(K.warn, ('Setup 2/4: bag for %s? (%d of %d)'):format(job, wizard.idx, #wizard.jobs))
            if wizard.suggest then line(K.dim, '//wsort ok = ' .. wizard.suggest.name .. ', //wsort ok all') end
            line(K.dim, 'or //wsort w3, satchel, sack...')
        end
    end
    return c, maxw, y, state, scol, state_w
end

-- Send a layer to NUI. Lines NUI would reject are left out (and reported once), so one bad line can't
-- blank the window; if NUI still refuses the layer, everything sent is written to data/nui_layer_<n>.txt.
local NUI_CMDS = {W = true, T = true, H = true, M = true, R = true, Q = true, I = true, G = true, C = true, c = true}
local nui_reported = {}
local function nui_dump(id, lines, why)
    local path = windower.addon_path .. 'data/nui_layer_' .. id .. '.txt'
    local f = io.open(path, 'w')
    if not f then return nil end
    f:write('-- WardrobeSort ', _addon.version, ' layer ', id, ': ', tostring(why), '\n')
    for i, l in ipairs(lines) do f:write(('%4d  %q\n'):format(i, l)) end
    f:close()
    return 'addons/WardrobeSort/data/nui_layer_' .. id .. '.txt'
end
nui_send = function(id, z, lines)
    local good, bad = {}, {}
    for i, l in ipairs(lines) do
        l = tostring(l)
        if l == '' or NUI_CMDS[l:sub(1, 1)] then good[#good + 1] = l else bad[#bad + 1] = {i = i, l = l} end
    end
    if #bad > 0 and not nui_reported['bad' .. id] then
        nui_reported['bad' .. id] = true
        local file = nui_dump(id, lines, #bad .. ' bad line(s), left out')
        say(('Left a bad window line out (line %d: %q). Wrote %s: please send that file.'):format(
            bad[1].i, bad[1].l:sub(1, 70), tostring(file)), C_WARN)
    end
    local ok, err = N.mod.layer(id, z, table.concat(good, '\n'))
    if not ok and not nui_reported['err' .. id] then
        nui_reported['err' .. id] = true
        local file = nui_dump(id, good, err)
        if file then err = tostring(err) .. ' (wrote ' .. file .. ': please send that file)' end
    elseif not ok then
        err = nil   -- said once already
    end
    return ok or err == nil, err
end

-- the buttons, in their own layer so hovering redraws only them
local function nui_draw_buttons()
    local m = N.mod
    if not (m and N.shown) then return end
    local c = cmd_list()
    for _, b in ipairs(N.buttons) do
        local off = b.def.off and b.def.off()
        local bg = (N.pressed == b.id and not off) and '5A6888E6' or ((N.hover == b.id and not off) and '46506AE0' or '2C3242C8')
        c.R(b.x0, b.y0, b.x1, b.y1, bg)
        c.T(b.x0 + 10, b.y0 + 3, off and K.dim or K.text, b.def.label)
    end
    if N.close then
        local b = N.close
        if N.hover == 'close' then c.R(b.x0, b.y0, b.x1, b.y1, '8C3C3CC8') end
        c.T(b.x0 + 5, b.y0 + 1, N.hover == 'close' and K.text or K.dim, 'x')
    end
    nui_send(LAYER_BUTTONS, 11, c)
    m.layer_pos(LAYER_BUTTONS, N.x, N.y)
end

local function nui_hide()
    if N.mod and N.shown then
        pcall(N.mod.layer, LAYER_MAIN)
        pcall(N.mod.layer, LAYER_BUTTONS)
    end
    N.shown, N.hover, N.pressed, N.drag = false, nil, nil, nil
end

local function nui_refresh(ctx)
    local m = N.mod
    local info = windower.ffxi.get_info() or {}
    if not settings.ui.visible or not info.logged_in then nui_hide() return end
    local s = snapshot()
    local c, maxw, bottom, state, scol, state_w = nui_content(s, ctx or (run and run.ctx) or build_context(s))

    -- buttons along the bottom
    local bx, by = PADX, bottom + 8
    N.buttons = {}
    for i, def in ipairs(BUTTONS) do
        if not def.close then
            local w = tw(def.label) + 20
            N.buttons[#N.buttons + 1] = {id = i, def = def, x0 = bx, y0 = by, x1 = bx + w, y1 = by + 20}
            bx = bx + w + 6
        end
    end
    local w = math.max(maxw + PADX, bx - 6 + PADX, 320)
    local h = by + 20 + 14
    N.w, N.h = w, h
    N.close = {x0 = w - 26, y0 = 6, x1 = w - 8, y1 = 24, def = BUTTONS[#BUTTONS]}

    -- the frame goes first, so everything else draws over it
    local frame = cmd_list()
    frame.W(0, 0, w, h, 'WardrobeSort')
    frame.T(w - 34 - state_w, 9, scol, state)
    for _, line in ipairs(c) do frame[#frame + 1] = line end
    local ok, err = nui_send(LAYER_MAIN, 10, frame)
    if not ok then say('NUI could not draw the window: ' .. tostring(err), C_BAD) end

    local sc = nui_scale()
    N.x, N.y = settings.ui.x * sc, settings.ui.y * sc
    m.layer_pos(LAYER_MAIN, N.x, N.y)
    N.shown = true
    nui_draw_buttons()
    N.next_refresh = os.time() + 5
end

local function hit_button(lx, ly)
    for _, b in ipairs(N.buttons) do
        if lx >= b.x0 and lx <= b.x1 and ly >= b.y0 and ly <= b.y1 then return b end
    end
    local b = N.close
    if b and lx >= b.x0 and lx <= b.x1 and ly >= b.y0 and ly <= b.y1 then return {id = 'close', def = b.def} end
end

windower.register_event('prerender', function()
    if N.state == 'waiting' and N.mod and N.mod.us() >= (N.retry_at or 0) then
        if nui_try_start() then
            ui_destroy()          -- swap the plain-text window for the NUI one
            ui_refresh()
        elseif N.state == 'failed' and not N.said then
            N.said = true
            say('NUI could not start (' .. tostring(N.msg) .. '); using the plain text window.', C_WARN)
        end
    end
    if N.shown and not run and os.time() >= N.next_refresh then
        local okw, wt = pcall(N.mod.wtread)          -- follow the player's window style
        if okw and wt and wt ~= N.wintype then pcall(N.mod.wintype, wt) N.wintype = wt end
        ui_refresh()
    end
end)

windower.register_event('mouse', function(kind, mx, my, delta, blocked)
    if blocked or not N.shown then return end
    local sc, ws = nui_scale()
    local x, y = mx * sc, my * sc
    if N.drag then
        if kind == 0 then
            local sw, sh = ws.x_res or 1920, ws.y_res or 1080
            N.x = math.max(0, math.min(sw - 40, x - N.drag.dx))
            N.y = math.max(0, math.min(sh - 30, y - N.drag.dy))
            N.mod.layer_pos(LAYER_MAIN, N.x, N.y)
            N.mod.layer_pos(LAYER_BUTTONS, N.x, N.y)
            return true
        elseif kind == 2 then
            N.drag = nil
            settings.ui.x, settings.ui.y = math.floor(N.x / sc + 0.5), math.floor(N.y / sc + 0.5)
            save_settings()
            return true
        end
    end
    local lx, ly = x - N.x, y - N.y
    local inside = lx >= 0 and ly >= 0 and lx <= N.w and ly <= N.h
    local hit = inside and hit_button(lx, ly) or nil
    if kind == 0 then
        local hv = hit and hit.id or nil
        if hv ~= N.hover then N.hover = hv nui_draw_buttons() end
        return
    end
    if not inside and not N.pressed then return end
    if kind == 1 then
        if hit then
            N.pressed = hit.id
            nui_draw_buttons()
        elseif ly <= 30 and not settings.ui.locked then
            N.drag = {dx = lx, dy = ly}
        end
        return true
    elseif kind == 2 then
        local p = N.pressed
        N.pressed = nil
        if p and hit and hit.id == p and not (hit.def.off and hit.def.off()) then
            hit.def.action()
            ui_refresh()
        else
            nui_draw_buttons()
        end
        return true
    end
    if inside then return true end    -- other buttons and the wheel stay with the window
end)

-- one refresh for whichever window is in use
ui_refresh = function(ctx)
    if use_nui() then
        if ui.main then ui_destroy() end
        nui_refresh(ctx)
    else
        if N.shown then nui_hide() end
        texts_refresh(ctx)
    end
end

local function ui_destroy_all()
    ui_destroy()
    nui_hide()
end

------------------------------------------------------------------------
-- Nexus: Valdimar's manager for nui addons (draw order, its panel's Show / Hide / Lock buttons).
-- nexus_client.lua is Nexus's own file, carried unchanged; it does nothing unless Nexus is loaded.
------------------------------------------------------------------------
local nexus
do
    local ok, mod = pcall(require, 'nexus_client')
    if ok and type(mod) == 'table' then
        nexus = mod
    else
        nexus = {setup = function() end, tick = function() end, command = function() return false end,
                 unload = function() end, active = function() return false end, box = function() return {} end}
    end
end
nexus.setup{
    command = 'wardrobesort',                        -- the folder name: what Nexus writes back to
    nui = function() return N.state == 'live' and N.mod or nil end,   -- nil while the plain text window is up
    rects = function()
        if not N.shown then return {} end
        return {nexus.box(N.x, N.y, N.w, N.h, 1)}   -- window pixels, room added for the frame's title
    end,
    state = function() return {shown = N.shown, locked = settings.ui.locked and true or false} end,
    verbs = {show = 'show', hide = 'hide', toggle = 'toggle', lock = 'ui lock', unlock = 'ui unlock'},
}
windower.register_event('prerender', function() nexus.tick() end)

local function nui_status_lines()
    local out = {}
    local engine = settings.ui.engine == 'texts' and 'plain text (//wsort ui engine texts)'
                   or (N.state == 'live' and 'NUI (game window art)' or 'plain text, NUI ' .. N.state)
    out[#out + 1] = 'Window: ' .. engine .. (N.msg and (' - ' .. N.msg) or '')
    if N.mod and N.state == 'live' then
        local ok, st = pcall(N.mod.status)
        if ok and type(st) == 'table' then
            out[#out + 1] = 'NUI: ' .. tostring(st.describe or st.hook_state or '?')
                            .. (st.quads and ('  (' .. st.quads .. ' quads, ' .. tostring(st.batches) .. ' batches)') or '')
        end
    end
    return out
end

------------------------------------------------------------------------
-- CSV export: every item in your bags, one row each
------------------------------------------------------------------------
local SLOT_NAMES = {[0] = 'Main', [1] = 'Sub', [2] = 'Ranged', [3] = 'Ammo', [4] = 'Head', [5] = 'Body', [6] = 'Hands',
    [7] = 'Legs', [8] = 'Feet', [9] = 'Neck', [10] = 'Waist', [11] = 'Ear', [12] = 'Ear', [13] = 'Ring', [14] = 'Ring', [15] = 'Back'}
local STATUS_NAMES = {[5] = 'Equipped', [19] = 'Equipped (linkshell)', [25] = 'In bazaar'}
local JOB_SHORT = {}
for id, j in pairs(res.jobs) do if j.ens and id >= 1 and id <= 22 then JOB_SHORT[id] = j.ens end end

local function csv_field(v)
    v = tostring(v == nil and '' or v)
    if v:find('[,"\r\n]') then v = '"' .. v:gsub('"', '""') .. '"' end
    return v
end

local function slot_text(it)
    local out, seen = {}, {}
    for sid = 0, 15 do
        local n = SLOT_NAMES[sid]
        if has_slot(it, sid) and not seen[n] then seen[n] = true out[#out + 1] = n end
    end
    return table.concat(out, '/')
end

local function jobs_text(it)
    if job_count(it) >= 22 then return 'All jobs' end
    local out = {}
    for jid = 1, 22 do if can_equip(it, jid) then out[#out + 1] = JOB_SHORT[jid] or tostring(jid) end end
    return table.concat(out, ' ')
end

local extdata_lib
local function augments_text(item)
    if extdata_lib == nil then
        local ok, lib = pcall(require, 'extdata')
        extdata_lib = ok and type(lib) == 'table' and lib or false
    end
    if not extdata_lib or not item.extdata or item.extdata == '' then return '' end
    local ok, d = pcall(extdata_lib.decode, item)
    if not ok or type(d) ~= 'table' or type(d.augments) ~= 'table' then return '' end
    local out = {}
    for _, a in ipairs(d.augments) do
        if a and a ~= '' and a ~= 'none' then out[#out + 1] = tostring(a) end
    end
    return table.concat(out, '; ')
end

export_csv = function(args)
    args = args or {}
    local only
    if #args > 0 and not (#args == 1 and args[1]:lower() == 'all') then
        local bags, bad = parse_bag_words(args)
        if not bags then say('Don\'t know a bag called "' .. bad .. '". e.g. //wsort export w1 satchel', C_WARN) return end
        only = {}
        for _, b in ipairs(bags) do only[b.id] = true end
    end

    local name = player_name()
    if name == '' then say('Log in first.', C_WARN) return end
    local dir = windower.addon_path .. 'data/exports/'
    if windower.dir_exists and not windower.dir_exists(windower.addon_path .. 'data') then windower.create_dir(windower.addon_path .. 'data') end
    if windower.dir_exists and not windower.dir_exists(dir) then windower.create_dir(dir) end
    local file = name .. '_' .. os.date('%Y-%m-%d_%H%M%S') .. (only and '_some' or '') .. '.csv'

    local s = snapshot()
    local ctx = build_context(s)
    local header = {'Character', 'Bag', 'Slot', 'Item ID', 'Item', 'Full name', 'Count', 'Stack', 'Type',
                    'Equips to', 'Level', 'Jobs that can equip', 'Used by (your jobs)', 'WardrobeSort puts it in',
                    'Status', 'Augments'}
    local lines = {table.concat(header, ',')}
    local per, total, mh_out = {}, 0, false
    for _, b in ipairs(BAGS) do
        local bi = windower.ffxi.get_bag_info(b.id)
        if (not only or only[b.id]) and bi and bi.enabled and (bi.max or 0) > 0 then
            local list = windower.ffxi.get_items(b.id)
            local ignored = s.bags[b.id] and s.bags[b.id].ignored
            if not b.mobile and not s.mog then mh_out = true end
            for slot = 1, bi.max do
                local item = list and list[slot]
                if item and item.id and item.id ~= 0 and item.id ~= 65535 then
                    local r = res.items[item.id]
                    local gearish = r and is_gear(r)
                    local entry = {bag = b, slot = slot, id = item.id, count = item.count or 1,
                                   status = item.status or 0, ext = item.extdata}
                    local goes = ''
                    if ignored then
                        goes = '(ignored bag)'
                    else
                        local to = destination(entry, ctx)
                        if to then goes = to.name end
                    end
                    local uses = ctx.want[item.id]
                    lines[#lines + 1] = table.concat({
                        csv_field(name), csv_field(b.name), slot, item.id,
                        csv_field(r and r.en or ('item #' .. item.id)), csv_field(r and r.enl or ''),
                        item.count or 1, r and r.stack or '', csv_field(r and r.category or ''),
                        csv_field(gearish and slot_text(r) or ''), gearish and (r.level or '') or '',
                        csv_field(gearish and jobs_text(r) or ''), csv_field(uses and table.concat(uses, ' ') or ''),
                        csv_field(goes), csv_field(STATUS_NAMES[item.status or 0] or ''),
                        csv_field(gearish and augments_text(item) or ''),
                    }, ',')
                    per[b.id] = (per[b.id] or 0) + 1
                    total = total + 1
                end
            end
        end
    end

    local f, err = io.open(dir .. file, 'w')
    if not f then say('Could not write ' .. dir .. file .. ': ' .. tostring(err), C_BAD) return end
    f:write(table.concat(lines, '\r\n'), '\r\n')
    f:close()

    say(('Exported %s to addons/WardrobeSort/data/exports/%s'):format(plural(total, 'item'), file), C_GOOD)
    local parts = {}
    for _, b in ipairs(BAGS) do if per[b.id] then parts[#parts + 1] = b.name .. ' ' .. per[b.id] end end
    if #parts > 0 then line(table.concat(parts, ', '), C_DIM) end
    if mh_out then
        line('Mog Safe / Safe 2 / Storage / Locker list what the game last loaded; visit your Mog House first for an up-to-date copy.', C_DIM)
    end
    if extdata_lib == false then line('Augments left blank: Windower\'s extdata library didn\'t load.', C_DIM) end
end

------------------------------------------------------------------------
-- commands
------------------------------------------------------------------------
local function show_status()
    local ctx = build_context(snapshot())
    say('Settings for ' .. (player_name() ~= '' and player_name() or 'this character')
        .. (settings_for and ('  (data/' .. settings_for .. '.xml)') or '') .. ':')
    for _, job in ipairs(ctx.focus) do
        line(('%s > %s  [%s]'):format(job, ctx.assign[job] and ctx.assign[job].name or 'no bag', ctx.sources[job] or '?'))
    end
    if #ctx.focus == 0 then line('No jobs picked. //wsort setup to start.', C_WARN) end
    line('mode: ' .. settings.mode .. ',  shared: ' .. (ctx.shared and ctx.shared.name or 'off')
         .. ',  evict: ' .. evict_names(ctx)
         .. ',  includes: ' .. (settings.follow_includes and 'on' or 'off')
         .. ',  all-jobs gear: ' .. (settings.skip_all_jobs and 'left alone' or 'sorted')
         .. ',  keepinv: ' .. (settings.keep_inventory and 'on' or 'off'), C_DIM)
    for _, l in ipairs(nui_status_lines()) do line(l, C_DIM) end
    line('Nexus: ' .. (nexus.active() and 'managing this window' or 'not loaded (or not reached yet)'), C_DIM)
    local ip, ierr = items_file_path()
    line('items file: ' .. (ip and (ip:match('([^/\\]+)$') or ip) or ('none' .. (ierr and (' (' .. ierr .. ')') or '')))
         .. '  (//wsort itemsfile <file>|auto|off)', C_DIM)
    if settings.ignore ~= '' then line('ignored: ' .. settings.ignore, C_DIM) end
end

local function show_help()
    say('Commands: //wsort <command>  (or //wardrobesort)')
    local function sec(name) windower.add_to_chat(C_GOOD, ' ' .. name) end
    sec('Setup')
    line('setup  - the setup questions: jobs, a bag for each, GearSwap files')
    line('DRG WAR RUN BST  - pick jobs, then a bag for each;  assign <job> <bag>;  remove <job>')
    line('files  - check each job\'s GearSwap files again;  cancel  - leave setup')
    sec('See what will happen')
    line('bags  - every bag and how full;  plan [full|<job>]  - what would move')
    line('bag <bag>  - one bag in detail;  check <item>  - why a piece goes where it does')
    line('status  - this character\'s settings')
    sec('Move')
    line('go  - start;  stop  - stop;  delay <seconds>  - pause between moves')
    sec('Gear lists')
    line('mode auto|gearswap|jobs;  file <job> <a.lua>[+<b.lua>]|none|clear')
    line('itemsfile [<file>|auto|off];  includes on|off;  alljobs on|off')
    sec('Other bags for some gear')
    line('rule [<job>|all] <gear type> <bag>;  rule item <name> <bag>;  rule;  rule remove <n>;  rule help')
    line('shared <bag>|off;  overflow <bag> <bag>...|all <bag>|off')
    sec('Make room / leave alone')
    line('evict <bag>...|add|remove <bag>|off;  ignore <item>;  ignorebag <bag>;  keepinv on|off')
    sec('Window')
    line('show / hide / toggle;  ui engine auto|texts;  ui status;  ui bags|lock|unlock|pos|reset')
    sec('Other')
    line('export [<bag>...]  - every item in your bags (or just these) to a CSV file')
    line('reload  - reload the addon;  help  - this list')
    line('Bags: w1-w8, inventory, satchel, sack, case (safe, safe2, storage, locker in your Mog House)', C_DIM)
    if settings_for and focus_jobs and #focus_jobs() == 0 then
        windower.add_to_chat(C_WARN, ' No jobs set up on this character yet: //wsort setup')
    end
end

local function onoff(v, cur)
    v = (v or ''):lower()
    if v == 'on' or v == 'true' or v == 'yes' then return true end
    if v == 'off' or v == 'false' or v == 'no' then return false end
    return not cur
end

local handlers = {}

local function set_visible(v)
    settings.ui.visible = v
    save_settings()
    say('Window ' .. (v and 'shown' or 'hidden') .. '.')
end
handlers.show   = function() set_visible(true) end
handlers.hide   = function() set_visible(false) end
handlers.toggle = function() set_visible(not settings.ui.visible) end

handlers.ui = function(args)
    local sub = (args[1] or ''):lower()
    local n = tonumber(args[2])
    if sub == 'size' and n then settings.ui.size = math.max(6, math.min(24, n))
    elseif sub == 'alpha' and n then settings.ui.alpha = math.max(0, math.min(255, n))
    elseif sub == 'font' and args[2] then settings.ui.font = table.concat(args, ' ', 2)
    elseif sub == 'bags' then settings.ui.bags = onoff(args[2], settings.ui.bags)
    elseif sub == 'engine' and (args[2] == 'auto' or args[2] == 'texts' or args[2] == 'nui') then
        settings.ui.engine = args[2] == 'nui' and 'auto' or args[2]
        if settings.ui.engine == 'auto' and N.state == 'failed' then N.state, N.said = 'off', false end
    elseif sub == 'status' then
        for _, l in ipairs(nui_status_lines()) do say(l) end
        return
    elseif sub == 'lock' then settings.ui.locked = true
    elseif sub == 'unlock' then settings.ui.locked = false
    elseif sub == 'pos' and n and tonumber(args[3]) then settings.ui.x, settings.ui.y = n, tonumber(args[3])
    elseif sub == 'reset' then settings.ui.x, settings.ui.y = 300, 300
    elseif sub == '' then set_visible(not settings.ui.visible) return
    else
        say('//wsort ui [engine auto|texts|status|bags on|off|lock|unlock|pos <x> <y>|reset|size|alpha|font]', C_WARN)
        return
    end
    save_settings()
    ui_destroy_all()
    say('Window updated.', C_GOOD)
end

handlers.help = show_help
handlers.bags = print_bags
handlers.status = show_status
handlers.go = start_run
handlers.setup = start_wizard

handlers.stop = function()
    if run then finish('Stopped.') else say('Not moving anything.') end
end

handlers.cancel = function()
    if wizard then wizard = nil; say('Setup cancelled.') else handlers.stop() end
end

handlers.plan = function(args)
    local f = args[1] and args[1]:lower()
    if f and f ~= 'full' then f = f:upper() end
    print_plan(f)
end

handlers.rule = function(args)
    local list = parse_rules()
    local function show()
        if #list == 0 then
            say('No rules. e.g. //wsort rule weapons w5   (//wsort rule help)')
        else
            say('Rules (first match wins; a job\'s own rules before rules for all your jobs):')
            for i, r in ipairs(list) do line(i .. '. ' .. rule_text(r)) end
        end
    end
    local sub = (args[1] or ''):lower()
    if sub == '' then show() return end
    if sub == 'help' then
        say('Rules send some gear to another bag instead of its job\'s bag:')
        line('//wsort rule weapons w5  - weapons your jobs use > Wardrobe 5')
        line('//wsort rule DRG ammo satchel  - only DRG\'s ammo')
        line('//wsort rule all weapons w5  - every weapon you own, used or not')
        line('//wsort rule item Warp Ring w5  - one item, by name')
        line('//wsort rule remove 2  (or rule remove weapons),  //wsort rule clear')
        line('Gear types: ' .. GROUP_NAMES, C_DIM)
        return
    end
    if sub == 'clear' then save_rules({}) say('Rules cleared.', C_GOOD) return end
    if sub == 'remove' or sub == 'delete' then
        local n = tonumber(args[2])
        local want = table.concat(args, ' ', 2):lower()
        local kept, removed = {}, nil
        for i, r in ipairs(list) do
            local hit = (n and i == n) or (not n and (rule_key(r):lower() == want:gsub(' ', ':', 1)
                        or rule_key(r):lower() == want or rule_label(r):lower() == want
                        or (r.item and ('item ' .. r.item) == want)))
            if hit and not removed then removed = r else kept[#kept + 1] = r end
        end
        if not removed then say('No rule "' .. want .. '". //wsort rule lists them.', C_WARN) return end
        save_rules(kept)
        say('Removed: ' .. rule_text(removed), C_GOOD)
        return
    end

    -- the bag is the last word, or the last two ("wardrobe 5")
    local n = #args
    local b, used = find_bag(args[n]), 1
    if n >= 3 and not tonumber(args[n - 1]) then
        local two = find_bag(args[n - 1] .. args[n])   -- "wardrobe 5", "mog satchel"
        if two and (tonumber(args[n]) or not find_bag(args[n - 1])) then b, used = two, 2 end
    end
    if not b or n - used < 1 then
        say('Usage: //wsort rule weapons w5   (//wsort rule help)', C_WARN)
        return
    end
    local words = {}
    for i = 1, n - used do words[#words + 1] = args[i] end

    local r
    if words[1]:lower() == 'item' then
        local name = table.concat(words, ' ', 2)
        if name == '' then say('Which item? //wsort rule item Warp Ring w5', C_WARN) return end
        if not name_ids()[name:lower()] and not (function()
            for _, it in pairs(res.items) do
                if (it.en or ''):lower() == name:lower() or (it.enl or ''):lower() == name:lower() then return true end
            end
        end)() then
            say('No item called "' .. name .. '" (check the spelling).', C_WARN)
            return
        end
        r = {item = name:lower(), bag = b.key}
    else
        local job, g
        if #words == 1 then
            g = words[1]
        elseif #words == 2 then
            job, g = words[1]:upper(), words[2]
            if job ~= 'ALL' and not JOB_IDS[job] then say('Not a job: ' .. words[1], C_WARN) return end
        else
            say('Usage: //wsort rule [<job>|all] <gear type> <bag>', C_WARN)
            return
        end
        local gk = group_key(g)
        if not gk then say('Not a gear type: ' .. g .. '. Use: ' .. GROUP_NAMES, C_WARN) return end
        r = {job = job, group = gk, bag = b.key}
    end

    -- replace a rule for the same gear, else add it
    local replaced = false
    for i, old in ipairs(list) do
        if rule_key(old) == rule_key(r) then list[i] = r replaced = true end
    end
    if not replaced then list[#list + 1] = r end
    save_rules(list)

    -- an evict bag can't also be a rule bag
    local ev, kept = split(settings.evict, ','), {}
    for _, k in ipairs(ev) do
        local eb = find_bag(k)
        if eb and eb.id == b.id then say(b.name .. ' was an evict bag; taken off the evict list.', C_WARN)
        else kept[#kept + 1] = k end
    end
    if #kept ~= #ev then settings.evict = table.concat(kept, ',') save_settings() end

    local info = snapshot().bags[b.id]
    say((replaced and 'Rule changed: ' or 'Rule added: ') .. rule_text(r), C_GOOD)
    if not info.enabled then line(b.name .. ' is not unlocked on this character.', C_WARN) end
end
handlers.rules = handlers.rule

-- Everything about one bag: what stays, what leaves, what nothing uses, what's coming in.
local function wrap_names(names, per)
    local lines, cur = {}, {}
    for _, n in ipairs(names) do
        cur[#cur + 1] = n
        if #cur >= per then lines[#lines + 1] = table.concat(cur, ', ') cur = {} end
    end
    if #cur > 0 then lines[#lines + 1] = table.concat(cur, ', ') end
    return lines
end

handlers.bag = function(args)
    local b = find_bag(table.concat(args, ' '))
    if not b then say('Usage: //wsort bag w5  (any bag: w1-w8, satchel, sack, case, inventory...)', C_WARN) return end
    local s = snapshot()
    local r = s.bags[b.id]
    if not r.enabled then say(b.name .. ' is not unlocked on this character.', C_WARN) return end
    local ctx = build_context(s)
    local a = analyze(s, ctx)

    local roles = {}
    if a.bags[b.id] then roles = a.bags[b.id].jobs end
    for _, e in ipairs(ctx.evicts or {}) do if e.id == b.id then roles[#roles + 1] = 'evict' end end
    for tid, list in pairs(ctx.overflow) do
        for _, ob in ipairs(list) do if ob.id == b.id then roles[#roles + 1] = BAG_BY_ID[tid].name .. ' overflow' end end
    end
    say(('%s: %d / %d (%d free)%s'):format(b.name, r.used, r.max, r.free,
        #roles > 0 and ('  -  for ' .. table.concat(roles, ', ')) or '  -  not a job bag'))

    if r.ignored then
        line('Ignored: nothing is taken out of it or put into it. //wsort ignorebag ' .. b.key .. ' to stop ignoring it.', C_WARN)
        local names = {}
        for _, it in ipairs(s.hidden) do if it.bag.id == b.id then names[#names + 1] = item_name(it.id) end end
        table.sort(names)
        for _, l in ipairs(wrap_names(names, 6)) do line(l, C_DIM) end
        return
    end

    local leaving_key = {}
    local leaving, coming = {}, {}
    for _, m in ipairs(a.moves) do
        local who = (m.rule or (m.jobs and table.concat(m.jobs, '/')) or 'evict')
                    .. (m.overflow and (', overflow for ' .. m.overflow.name) or '')
        if m.item.bag.id == b.id then
            leaving_key[m.key] = true
            local why = why_stuck(m, s)
            leaving[#leaving + 1] = {txt = item_name(m.item.id) .. ' > ' .. m.to.name .. ' (' .. who .. ')'
                                     .. (why and ('  - ' .. why) or ''), stuck = why}
        elseif m.to.id == b.id then
            local why = why_stuck(m, s)
            coming[#coming + 1] = {txt = item_name(m.item.id) .. ' from ' .. m.item.bag.name .. ' (' .. who .. ')'
                                   .. (why and ('  - ' .. why) or ''), stuck = why}
        end
    end

    local staying, unused = {}, {}
    for _, it in ipairs(s.items) do
        if it.bag.id == b.id and not leaving_key[it.bag.id .. ':' .. it.slot .. ':' .. it.id] then
            local to, js, _, rl = destination(it, ctx)
            local ov = ctx.overflowed[it.bag.id .. ':' .. it.slot .. ':' .. it.id]
            if ov then
                staying[#staying + 1] = item_name(it.id) .. ' (' .. (rl or (js and table.concat(js, '/')) or '?')
                                        .. ', overflow for ' .. ov.main.name .. ')'
            elseif to then
                staying[#staying + 1] = item_name(it.id) .. ' (' .. (rl or (js and table.concat(js, '/')) or 'ignored') .. ')'
            elseif ctx.ignore[it.id] then
                staying[#staying + 1] = item_name(it.id) .. ' (on your ignore list)'
            elseif it.bag.id == 0 and settings.keep_inventory then
                staying[#staying + 1] = item_name(it.id) .. ' (keepinv)'
            else
                unused[#unused + 1] = item_name(it.id)
            end
        end
    end
    table.sort(staying) table.sort(unused)

    local function section(title, list, col, per)
        if #list == 0 then return end
        line(('%s (%d):'):format(title, #list), col)
        if per then
            for _, l in ipairs(wrap_names(list, per)) do line('  ' .. l, C_DIM) end
        else
            for _, e in ipairs(list) do line('  ' .. e.txt, e.stuck and C_WARN or C_DIM) end
        end
    end
    section('Staying, belongs here', staying, C_GOOD, 4)
    section('Leaving', leaving, C_MAIN)
    if #unused > 0 then
        section('Not used by any of your jobs or rules', unused, C_WARN, 6)
        if a.bags[b.id] then
            line(ctx.evicts and ('  Evict moves these to ' .. evict_names(ctx) .. '.')
                 or '  //wsort evict satchel (or another bag) would move these out.', C_DIM)
        end
    end
    section('Coming in', coming, C_MAIN)

    local out_ok, in_ok = 0, 0
    for _, e in ipairs(leaving) do if not e.stuck then out_ok = out_ok + 1 end end
    for _, e in ipairs(coming) do if not e.stuck then in_ok = in_ok + 1 end end
    local room = r.free + out_ok
    if in_ok > room then
        line(('Room: %d free + %d leaving = %d, for %d coming in: %s short.'):format(
             r.free, out_ok, room, in_ok, plural(in_ok - room, 'slot')), C_BAD)
        if #unused > 0 and not ctx.evicts then
            line('Fix: evict the unused items above, narrow a rule (//wsort rule), or point a job/rule at another bag.', C_DIM)
        else
            line('Fix: narrow a rule (//wsort rule), use a shared bag, or point a job/rule at another bag.', C_DIM)
        end
    elseif #coming + #leaving > 0 then
        line(('Room: %d free + %d leaving = %d, for %d coming in: fits.'):format(r.free, out_ok, room, in_ok), C_GOOD)
    else
        line('Nothing moving in or out.', C_GOOD)
    end
end

local function bag_list_text()
    local names = {}
    for _, k in ipairs(split(settings.ignore_bags, ',')) do local b = find_bag(k) if b then names[#names + 1] = b.name end end
    return #names > 0 and table.concat(names, ', ') or 'none'
end

handlers.ignorebag = function(args)
    if #args == 0 then say('Ignored bags: ' .. bag_list_text()) return end
    if (args[1] or ''):lower() == 'off' or (args[1] or ''):lower() == 'clear' then
        settings.ignore_bags = '' save_settings()
        say('No bags ignored.', C_GOOD)
        return
    end
    local b = find_bag(table.concat(args, ' '))
    if not b then say('Don\'t know a bag called "' .. table.concat(args, ' ') .. '".', C_WARN) return end
    if b.id == 0 then
        say('The inventory can\'t be ignored: every move goes through it. To leave what\'s already in it alone: //wsort keepinv on', C_WARN)
        return
    end
    local list, kept, removed = split(settings.ignore_bags, ','), {}, false
    for _, k in ipairs(list) do
        local kb = find_bag(k)
        if kb and kb.id == b.id then removed = true else kept[#kept + 1] = k end
    end
    if not removed then kept[#kept + 1] = b.key end
    settings.ignore_bags = table.concat(kept, ',')
    save_settings()
    if removed then
        say('No longer ignoring ' .. b.name .. '. Ignored bags: ' .. bag_list_text(), C_GOOD)
        return
    end
    say('Ignoring ' .. b.name .. ': nothing is taken out of it or put into it. Ignored bags: ' .. bag_list_text(), C_GOOD)
    -- warn when something was meant to use it
    local s = snapshot()
    local ctx = build_context(s)
    local uses = {}
    for job, jb in pairs(ctx.assign) do if jb.id == b.id then uses[#uses + 1] = job .. '\'s bag' end end
    for _, rr in ipairs(ctx.rules) do if rr.bag.id == b.id then uses[#uses + 1] = 'rule ' .. rr.label end end
    for _, ir in pairs(ctx.item_rules) do if ir.bag.id == b.id then uses[#uses + 1] = 'an item rule' end end
    if ctx.shared and ctx.shared.id == b.id then uses[#uses + 1] = 'the shared bag' end
    for _, e in ipairs(ctx.evicts or {}) do if e.id == b.id then uses[#uses + 1] = 'an evict bag' end end
    if #uses > 0 then
        line(b.name .. ' is used for: ' .. table.concat(uses, ', ') .. '. Gear meant for it will stay where it is until you point that at another bag.', C_WARN)
    end
end
handlers.ignorebags = handlers.ignorebag

handlers.export = function(args) export_csv(args) end
handlers.csv = handlers.export

handlers.check = function(args)
    local want = table.concat(args, ' '):lower()
    if want == '' then say('Usage: //wsort check Sakpata\'s Helm', C_WARN) return end
    local s = snapshot()
    local ctx = build_context(s)
    local found = false
    for _, it in ipairs(s.items) do
        local r = res.items[it.id]
        if r and ((r.en or ''):lower() == want or (r.enl or ''):lower() == want) then
            found = true
            local to, js, _, rl = destination(it, ctx)
            js = js or ctx.want[it.id]
            local wear, uses = {}, {}
            for _, job in ipairs(ctx.focus) do
                if can_equip(r, JOB_IDS[job]) then wear[#wear + 1] = job end
            end
            say(r.en .. ' (' .. it.bag.name .. ')')
            line('Your jobs that can wear it: ' .. (#wear > 0 and table.concat(wear, ', ') or 'none'))
            if ctx.via[it.id] then line('Found through the variable ' .. ctx.via[it.id], C_DIM) end
            line('Your jobs that use it: ' .. (js and table.concat(js, ', ') or 'none')
                 .. (settings.mode ~= 'jobs' and '  (from GearSwap files, where found)' or ''))
            if ctx.ignore[it.id] then
                line('On your ignore list: never moved.', C_WARN)
            elseif it.bag.id == 0 and settings.keep_inventory and not brought[park_key(it)] then
                line('Stays: it\'s in your inventory and keepinv is on (//wsort keepinv off to sort it).', C_WARN)
            elseif not to then
                if js then line('None of ' .. table.concat(js, ', ') .. ' has a bag picked.', C_WARN)
                elseif #wear > 0 and settings.mode ~= 'jobs' then
                    line('Not named in the GearSwap file of ' .. table.concat(wear, ', ')
                         .. ', so it stays. //wsort mode jobs uses everything a job can wear.', C_WARN)
                elseif #wear > 0 and settings.skip_all_jobs and job_count(r) >= 22 then
                    line('Every job can wear it, so it stays (//wsort alljobs on to sort it).', C_WARN)
                else
                    line('None of your jobs uses it, so it stays.', C_DIM)
                end
            elseif (function()
                pending_moves(s, ctx)
                local ov = ctx.overflowed[it.bag.id .. ':' .. it.slot .. ':' .. it.id]
                if ov then
                    line('Stays in ' .. it.bag.name .. ': overflow for ' .. ov.main.name .. ', which is full.', C_GOOD)
                    return true
                end
                for _, m in ipairs(pending_moves(s, ctx)) do
                    if m.item == it and m.overflow then
                        local why = blocked_reason(m, s)
                        line('Goes to ' .. m.to.name .. ': overflow, since ' .. m.overflow.name .. ' is full'
                             .. (why ~= 'waiting' and ('; right now: ' .. why) or ''), why == 'waiting' and C_MAIN or C_WARN)
                        return true
                    end
                end
            end)() then
                -- handled above
            elseif rl and to.id == it.bag.id then
                line('Already in its bag (rule: ' .. rl .. ' > ' .. to.name .. ').', C_GOOD)
            elseif rl then
                local why = blocked_reason({item = it, to = to}, s)
                line('Goes to ' .. to.name .. ' because of the rule "' .. rl .. '"'
                     .. (why ~= 'waiting' and ('; right now: ' .. why) or ''), why == 'waiting' and C_MAIN or C_WARN)
            elseif to.id == it.bag.id then
                if js and #js > 1 and not ctx.shared then
                    line('Stays: ' .. table.concat(js, ' and ') .. ' all use it, and it\'s already in the bag of one of them. '
                         .. '//wsort shared <bag> gives shared gear its own bag.', C_GOOD)
                else
                    line('Already in its bag.', C_GOOD)
                end
            else
                local m = {item = it, to = to}
                local why = blocked_reason(m, s)
                line('Goes to ' .. to.name .. (why ~= 'waiting' and ('; right now: ' .. why) or ''),
                     why == 'waiting' and C_MAIN or C_WARN)
            end
        end
    end
    if not found then say('You don\'t have "' .. table.concat(args, ' ') .. '" in any bag (check the spelling).', C_WARN) end
end

handlers.jobs = function(args)
    if #args == 0 then
        local j = focus_jobs()
        say('Jobs: ' .. (#j > 0 and table.concat(j, ', ') or 'none'))
        return
    end
    local jobs, bad = parse_jobs(args)
    if #bad > 0 or #jobs == 0 then say('Not a job: ' .. table.concat(bad, ', '), C_WARN) return end
    start_bags(jobs)
end

handlers.assign = function(args)
    local job = args[1] and args[1]:upper()
    local b = find_bag(table.concat(args, ' ', 2))
    if not job or not JOB_IDS[job] or not b then say('Usage: //wsort assign DRG w1', C_WARN) return end
    local jobs = focus_jobs()
    local have = false
    for _, j in ipairs(jobs) do if j == job then have = true end end
    if not have then jobs[#jobs + 1] = job end
    local amap = parse_map(settings.assign)
    amap[job] = b.key
    settings.jobs = table.concat(jobs, ',')
    settings.assign = join_map(amap, jobs)
    save_settings()
    say(job .. ' > ' .. b.name, C_GOOD)
end

handlers.unassign = function(args)
    local job = args[1] and args[1]:upper()
    local jobs, kept = focus_jobs(), {}
    for _, j in ipairs(jobs) do if j ~= job then kept[#kept + 1] = j end end
    local amap = parse_map(settings.assign)
    amap[job or ''] = nil
    settings.jobs = table.concat(kept, ',')
    settings.assign = join_map(amap, kept)
    save_settings()
    say('Removed ' .. tostring(job) .. '. Jobs: ' .. (#kept > 0 and table.concat(kept, ', ') or 'none'))
end
handlers.remove = handlers.unassign

handlers.mode = function(args)
    local m = (args[1] or ''):lower()
    if m ~= 'auto' and m ~= 'gearswap' and m ~= 'jobs' then say('Mode is ' .. settings.mode .. '. Use auto, gearswap or jobs.') return end
    settings.mode = m
    save_settings()
    say('Mode: ' .. m, C_GOOD)
end

local function bag_setting(field, label)
    return function(args)
        local v = table.concat(args, ' ')
        if v == '' then
            local b = find_bag(settings[field])
            say(label .. ': ' .. (b and b.name or 'off'))
            return
        end
        if v:lower() == 'off' or v:lower() == 'none' then
            settings[field] = ''
        else
            local b = find_bag(v)
            if not b then say('Don\'t know a bag called "' .. v .. '".', C_WARN) return end
            settings[field] = b.key
        end
        save_settings()
        local b = find_bag(settings[field])
        say(label .. ': ' .. (b and b.name or 'off'), C_GOOD)
    end
end
handlers.shared = bag_setting('shared', 'Shared gear bag')
handlers.evict = function(args)
    local cur = split(settings.evict, ',')
    local function show(col)
        local names = {}
        for _, k in ipairs(cur) do local b = find_bag(k) if b then names[#names + 1] = b.name end end
        say('Evict to: ' .. (#names > 0 and table.concat(names, ', ') .. (#names > 1 and '  (in that order)' or '') or 'off'), col)
    end
    local sub = (args[1] or ''):lower()
    if sub == '' then show() return end

    local function parse(list)
        -- bag names may be one word (satchel, w5) or two (wardrobe 5): join a lone number to the word before it
        local words, out = {}, {}
        for _, w in ipairs(list) do
            local prev = words[#words]
            if prev and not tonumber(prev) and find_bag(prev .. w) and (tonumber(w) or not find_bag(prev)) then
                words[#words] = words[#words] .. w
            else
                words[#words + 1] = w
            end
        end
        for _, w in ipairs(words) do
            local b = find_bag(w)
            if not b then say('Don\'t know a bag called "' .. w .. '".', C_WARN) return nil end
            out[#out + 1] = b.key
        end
        return out
    end

    if sub == 'off' or sub == 'none' or sub == 'clear' then
        cur = {}
    elseif sub == 'add' then
        local add = parse({select(2, (unpack or table.unpack)(args))})
        if not add then return end
        for _, k in ipairs(add) do
            local have = false
            for _, c in ipairs(cur) do if c == k then have = true end end
            if not have then cur[#cur + 1] = k end
        end
    elseif sub == 'remove' then
        local rem = parse({select(2, (unpack or table.unpack)(args))})
        if not rem then return end
        local kept = {}
        for _, c in ipairs(cur) do
            local drop = false
            for _, k in ipairs(rem) do if k == c then drop = true end end
            if not drop then kept[#kept + 1] = c end
        end
        cur = kept
    else
        local list = parse(args)
        if not list then return end
        cur = {}
        for _, k in ipairs(list) do
            local have = false
            for _, c in ipairs(cur) do if c == k then have = true end end
            if not have then cur[#cur + 1] = k end
        end
    end
    -- a job's own bag can't take evicted items
    local amap, jobbag = parse_map(settings.assign), {}
    for _, v in pairs(amap) do local b = find_bag(v) if b then jobbag[b.key] = true end end
    local sb = find_bag(settings.shared)
    if sb then jobbag[sb.key] = true end
    for _, r in ipairs(parse_rules()) do local b = find_bag(r.bag) if b then jobbag[b.key] = true end end
    local kept = {}
    for _, k in ipairs(cur) do
        if jobbag[k] then say(find_bag(k).name .. ' is a job bag, so it can\'t take evicted items; left it out.', C_WARN)
        else kept[#kept + 1] = k end
    end
    cur = kept
    settings.evict = table.concat(cur, ',')
    save_settings()
    show(C_GOOD)
end

handlers.files = function()
    local jobs = focus_jobs()
    if #jobs == 0 then say('No jobs picked yet. Start with //wsort setup', C_WARN) return end
    start_files(jobs, false)
end

handlers.file = function(args)
    if #args == 0 then handlers.files() return end
    local job = args[1] and args[1]:upper()
    if not job or not JOB_IDS[job] then
        say('Usage: //wsort file DRG Valdimar_DRG_Gear.lua  (several: A.lua+B.lua; clear = find them again)', C_WARN)
        return
    end
    local f = table.concat(args, ' ', 2)
    local fmap = parse_map(settings.files)
    if f:lower() == 'clear' or f == '' then
        fmap[job] = nil
    elseif f:lower() == 'none' or f:lower() == 'no' then
        fmap[job] = 'none'
    else
        fmap[job] = f
    end
    local order = {}
    for k in pairs(fmap) do order[#order + 1] = k end
    table.sort(order)
    settings.files = join_map(fmap, order)
    save_settings()
    local paths, err = gs_files(job)
    say(job .. ' GearSwap files: ' .. (#paths > 0 and short_names(paths) or 'none')
        .. (err and (' - ' .. err) or ''), #paths > 0 and C_GOOD or C_WARN)
end

handlers.ignore = function(args)
    if (args[1] or ''):lower() == 'bag' then
        handlers.ignorebag({select(2, (unpack or table.unpack)(args))})
        return
    end
    local name = table.concat(args, ' ')
    local list = split(settings.ignore, ',')
    if name == '' then
        say('Ignored: ' .. (#list > 0 and table.concat(list, ', ') or 'nothing'))
        return
    end
    local kept, removed = {}, false
    for _, n in ipairs(list) do
        if n:lower() == name:lower() then removed = true else kept[#kept + 1] = n end
    end
    if not removed then kept[#kept + 1] = name end
    settings.ignore = table.concat(kept, ',')
    save_settings()
    say((removed and 'No longer ignoring ' or 'Ignoring ') .. name, C_GOOD)
end

handlers.overflow = function(args)
    -- stored as  wardrobe=wardrobe7+wardrobe8;all=satchel
    local entries, order = {}, {}
    for _, entry in ipairs(split(settings.overflow, ';')) do
        local k, v = entry:match('^(.-)=(.+)$')
        if k then k = trim(k):lower() entries[k] = v order[#order + 1] = k end
    end
    local function save()
        local parts = {}
        for _, k in ipairs(order) do if entries[k] then parts[#parts + 1] = k .. '=' .. entries[k] end end
        settings.overflow = table.concat(parts, ';')
        save_settings()
    end
    local function names(v)
        local n = {}
        for _, k in ipairs(split(v, '+')) do local b = find_bag(k) if b then n[#n + 1] = b.name end end
        return table.concat(n, ', ')
    end
    local function show()
        local any = false
        for _, k in ipairs(order) do
            if entries[k] then
                if not any then say('Overflow (extra pieces when a bag is full, filled in order):') any = true end
                line((k == 'all' and 'every job / rule bag without its own' or find_bag(k).name) .. ' > ' .. names(entries[k]))
            end
        end
        if not any then say('No overflow bags. e.g. //wsort overflow w1 w7   (w1\'s extras go to Wardrobe 7)') end
    end

    if #args == 0 then show() return end
    if #args == 1 and (args[1]:lower() == 'off' or args[1]:lower() == 'clear') then
        settings.overflow = '' save_settings() say('Overflow cleared.', C_GOOD) return
    end

    local key, rest
    if args[1]:lower() == 'all' then
        key, rest = 'all', {select(2, (unpack or table.unpack)(args))}
    else
        -- the first bag may be one word or two
        local two = args[2] and find_bag(args[1] .. args[2])
        if two and not tonumber(args[1]) and (tonumber(args[2]) or not find_bag(args[1])) then
            key, rest = two.key, {select(3, (unpack or table.unpack)(args))}
        else
            local b = find_bag(args[1])
            if not b then say('Don\'t know a bag called "' .. args[1] .. '". Usage: //wsort overflow w1 w7', C_WARN) return end
            key, rest = b.key, {select(2, (unpack or table.unpack)(args))}
        end
    end
    if #rest == 0 then
        say((key == 'all' and 'All bags' or find_bag(key).name) .. ' overflow: '
            .. (entries[key] and names(entries[key]) or 'none'))
        return
    end
    if #rest == 1 and (rest[1]:lower() == 'off' or rest[1]:lower() == 'none') then
        entries[key] = nil save()
        say((key == 'all' and 'Default overflow' or find_bag(key).name .. ' overflow') .. ' removed.', C_GOOD)
        return
    end
    local bags, bad = parse_bag_words(rest)
    if not bags then say('Don\'t know a bag called "' .. bad .. '".', C_WARN) return end
    local keys, s = {}, snapshot()
    for _, ob in ipairs(bags) do
        if ob.id == 0 then say('The inventory can\'t be an overflow bag: every move goes through it.', C_WARN)
        elseif ob.key == key then say('A bag can\'t overflow into itself.', C_WARN)
        else
            if not s.bags[ob.id].enabled then line(ob.name .. ' is not unlocked on this character.', C_WARN) end
            if s.bags[ob.id].ignored then line(ob.name .. ' is ignored, so nothing will go into it.', C_WARN) end
            keys[#keys + 1] = ob.key
        end
    end
    if #keys == 0 then return end
    if not entries[key] then order[#order + 1] = key end
    entries[key] = table.concat(keys, '+')
    save()
    say((key == 'all' and 'Every job / rule bag' or find_bag(key).name) .. ' overflows into ' .. names(entries[key])
        .. (#keys > 1 and ' (in that order)' or ''), C_GOOD)
end

handlers.itemsfile = function(args)
    local v = table.concat(args, ' ')
    if v ~= '' then
        if v:lower() == 'off' or v:lower() == 'none' then settings.items_file = 'off'
        elseif v:lower() == 'auto' then settings.items_file = 'auto'
        else
            if not v:lower():match('%.lua$') then v = v .. '.lua' end
            settings.items_file = v
        end
        save_settings()
    end
    local p, err = items_file_path()
    if not p then
        say('Items file: ' .. (settings.items_file == 'off' and 'off' or ('none found' .. (err and (' (' .. err .. ')') or ''))), C_WARN)
        return
    end
    local vars = item_vars()
    local names = name_ids()
    local n, gear_n = 0, 0
    for _, name in pairs(vars.map) do
        n = n + 1
        if names[name:lower()] then gear_n = gear_n + 1 end
    end
    say(('Items file: %s  (%d variables naming gear)'):format(p:sub(#GS_DATA + 1), gear_n), C_GOOD)
    line('Each piece in it goes to the jobs whose GearSwap files use its variable (gear.Brig_STRSTP ...).', C_DIM)
end
handlers.items = handlers.itemsfile

handlers.keepinv = function(args)
    settings.keep_inventory = onoff(args[1], settings.keep_inventory)
    save_settings()
    say('keepinv: ' .. (settings.keep_inventory
        and 'on. What\'s already in your inventory stays there (it\'s still used as a stopover).'
        or 'off. Gear in your inventory is sorted too.'), C_GOOD)
end
handlers.keepinventory = handlers.keepinv

handlers.includes = function(args)
    settings.follow_includes = onoff(args[1], settings.follow_includes)
    save_settings()
    say('Follow GearSwap include() files: ' .. (settings.follow_includes and 'on' or 'off'), C_GOOD)
end

handlers.alljobs = function(args)
    settings.skip_all_jobs = not onoff(args[1], not settings.skip_all_jobs)
    save_settings()
    say('"All Jobs" gear in job-list mode: ' .. (settings.skip_all_jobs and 'left alone' or 'sorted'), C_GOOD)
end

handlers.delay = function(args)
    local d = tonumber(args[1])
    if not d then say('Delay is ' .. settings.delay .. ' s.') return end
    settings.delay = math.max(0.3, d)
    save_settings()
    say('Delay: ' .. settings.delay .. ' s', C_GOOD)
end

local on_command = function(cmd, ...)
    if nexus.command(cmd, ...) then return true end
    local args = {...}
    local c0 = (cmd or ''):lower()
    if c0 == 'reload' or c0 == 'r' then
        -- works logged out too; stops any move, re-reads this character's settings file and GearSwap files
        if run then finish('Stopped: reloading.') end
        say('Reloading...')
        windower.send_command('lua reload ' .. _addon.name)
        return
    end
    local p = windower.ffxi.get_player()
    if not (p and p.name and load_character_settings(p.name)) then
        say('Log in on a character first: each character has its own settings.', C_WARN)
        return
    end
    local c = (cmd or ''):lower()
    if c == '' then show_help() return end
    if handlers[c] then handlers[c](args) return end

    local words = {cmd, ...}
    if wizard then wizard_answer(words) return end

    local jobs, bad = parse_jobs(words)
    if #jobs > 0 and #bad == 0 then start_bags(jobs) return end
    say('Unknown command "' .. cmd .. '". //wsort help', C_WARN)
end

windower.register_event('addon command', function(...)
    if on_command(...) == true then return end   -- Nexus talking to us: no window refresh needed
    ui_refresh()
end)

windower.register_event('zone change', function()
    if run then finish('Stopped: zoned.') end
end)

windower.register_event('logout', function()
    run, wizard = nil, nil
    brought, ui_last, ui_recent, ui_recent_ids = {}, nil, {}, {}
    ui_destroy_all()
    settings_for = nil
end)

windower.register_event('login', function(name)
    run, wizard = nil, nil
    brought, ui_last, ui_recent, ui_recent_ids = {}, nil, {}, {}
    ui_destroy_all()
    settings_for = nil
    if name and name ~= '' then load_character_settings(name) end
    coroutine.schedule(function()
        local p = windower.ffxi.get_player()
        if p and p.name then load_character_settings(p.name) end
        ui_refresh()
    end, 3)
end)

windower.register_event('load', function()
    ui_refresh()
end)

windower.register_event('unload', function()
    nexus.unload()
    ui_destroy_all()
    if N.mod and N.state ~= 'off' then pcall(N.mod.stop) end
end)
