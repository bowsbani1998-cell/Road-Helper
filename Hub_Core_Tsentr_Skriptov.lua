script_name('HubCore')
script_author('Kimura')
script_version('2.6')

-- HubCore: центр скриптов в виде планшета для Arizona RP Mobile (neoMloader / MonetLoader).
-- Описание и полный список функций - в самом конце файла.
--
-- Связь со скриптами идёт через файлы в папке config:
--   HubCore.ini        - настройки хаба и флаги включения
--   HubCore.req        - запросы (открыть меню, перезагрузить)
--   HubCore.<id>.alive - «пульс» скрипта (запущен ли он)

local imgui = require 'mimgui'
local ffi = require 'ffi'

local HUB_VERSION = '2.6'
local SCRIPTS_DIR = getWorkingDirectory()
local CONFIG_DIR = SCRIPTS_DIR .. '/config'
local HUB_INI = CONFIG_DIR .. '/HubCore.ini'
local HUB_REQ = CONFIG_DIR .. '/HubCore.req'

---------------------------------------------------------------------
-- утилиты
---------------------------------------------------------------------

local function trim(s)
    return (tostring(s or ''):match('^%s*(.-)%s*$'))
end

local function clamp(v, a, b)
    if v < a then return a end
    if v > b then return b end
    return v
end

local function ensure_dir()
    if not doesDirectoryExist(CONFIG_DIR) then
        createDirectory(CONFIG_DIR)
    end
end

local function V4(r, g, b, a)
    return imgui.ImVec4(r, g, b, a or 1.0)
end

local V2 = imgui.ImVec2

local themed = nil -- преобразование цвета под тему (определяется ниже, после настроек)

local function u32(col)
    return imgui.ColorConvertFloat4ToU32(themed(col))
end

local function alive_path(id)
    return CONFIG_DIR .. '/HubCore.' .. id .. '.alive'
end

local function split_bar(text)
    local parts = {}
    for p in (text .. '|'):gmatch('([^|]*)|') do
        parts[#parts + 1] = p
    end
    return parts
end

---------------------------------------------------------------------
-- палитра
---------------------------------------------------------------------

local ACCENTS = {
    V4(0.435, 0.306, 0.824),
    V4(0.380, 0.210, 0.890),
    V4(0.620, 0.450, 1.000),
    V4(0.250, 0.850, 0.550),
    V4(1.000, 0.620, 0.200),
    V4(1.000, 0.350, 0.700)
}

local BG = V4(0.125, 0.128, 0.160, 0.985)
local TXT = V4(0.959, 0.952, 0.978)
local DIM = V4(0.580, 0.610, 0.680)
local GRN = V4(0.300, 0.820, 0.450)
local TAB_CYAN = V4(0.457, 0.319, 0.871)
local RED = V4(0.880, 0.280, 0.300)
local YEL = V4(1.000, 0.780, 0.250)
local CLEAR = V4(0.010, 0.000, 0.022, 0.0)

---------------------------------------------------------------------
-- настройки
---------------------------------------------------------------------

local cfg = {
    lang = 'ru',
    accent = 1,
    win_w = 50,
    win_h = 85,
    menu_scale = 1.0,
    text_scale = 1.0,
    utc_offset = 3,
    scripts_dir = '',
    theme = 'dark',
    cr = 0.20, cg = 0.80, cb = 0.95,
    profile = '',
    auto_update = true,
    font_path = '',
    font_used = 'default',
    wall = 1,
    wall_img = '',
    wall_dim = 0.30,
    web_zoom = 0.70,
    fx = true,
    fx_kind = 'auto',
    fx_density = 1.0,
    fx_auto = true,
    quick = false,
    dock_seeded = false,
    order = {}
}

-- Цвета не пересчитываются: светлая тема задаётся палитрой панелей планшета
themed = function(c)
    return c
end

local function ctext(col, text)
    imgui.TextColored(themed(col), text)
end

-- accent = 1 для тёмной и светлой тем, 2 для кастомной
local function sync_theme()
    cfg.accent = (cfg.theme == 'custom') and 2 or 1
end

local enabled = {}
local hidden = {}
local customs = {}
local favs = {}
local folders = {} -- папки: folders[fid] = { name, items = { id } }
local pages = {}   -- страницы рабочего стола: pages[i] = { id приложения или папки }
local btabs = {}   -- вкладки браузера: { url }
local over = {} -- свои имя/иконка/цвет для встроенных и системных приложений: over[id] = { name, icon, color }
local recent = {}

-- Встроенные скрипты: список оставлен пустым (свободное место под ваши скрипты).
-- Запись выглядит так:
--   { id = 'my_script', name = 'My Script', icon = 'file', color = 1, cmd = '/mycmd', ver = '1.0', builtin = true,
--     en = 'Description', ru = 'Описание' }
-- Скрипты и сайты, добавленные через приложение «Добавить», хранятся в HubCore.ini, а не здесь.
local BUILTIN = {}

local function is_enabled(id)
    return enabled[id] ~= false
end

local function save_config()
    ensure_dir()

    local f = io.open(HUB_INI, 'w')
    if f == nil then
        return
    end

    f:write('[settings]\n')
    f:write('lang=' .. cfg.lang .. '\n')
    f:write('theme=' .. cfg.theme .. '\n')
    f:write('cr=' .. tostring(cfg.cr) .. '\n')
    f:write('cg=' .. tostring(cfg.cg) .. '\n')
    f:write('cb=' .. tostring(cfg.cb) .. '\n')
    f:write('profile=' .. cfg.profile .. '\n')
    f:write('auto_update=' .. (cfg.auto_update and '1' or '0') .. '\n')
    local fl = {}
    for id in pairs(favs) do
        fl[#fl + 1] = id
    end
    table.sort(fl)
    f:write('fav=' .. table.concat(fl, ',') .. '\n')
    f:write('recent=' .. table.concat(recent, ',') .. '\n')
    f:write('win_w=' .. tostring(cfg.win_w) .. '\n')
    f:write('win_h=' .. tostring(cfg.win_h) .. '\n')
    f:write('menu_scale=' .. tostring(cfg.menu_scale) .. '\n')
    f:write('text_scale=' .. tostring(cfg.text_scale) .. '\n')
    f:write('utc_offset=' .. tostring(cfg.utc_offset) .. '\n')
    if cfg.scripts_dir ~= '' then
        f:write('scripts_dir=' .. cfg.scripts_dir .. '\n')
    end
    if cfg.font_path ~= '' then
        f:write('font=' .. cfg.font_path .. '\n')
    end
    f:write('wall=' .. tostring(cfg.wall) .. '\n')
    f:write('wall_img=' .. cfg.wall_img .. '\n')
    f:write('wall_dim=' .. tostring(cfg.wall_dim) .. '\n')
    f:write('web_zoom=' .. tostring(cfg.web_zoom) .. '\n')
    f:write('fx=' .. (cfg.fx and '1' or '0') .. '\n')
    f:write('fx_kind=' .. cfg.fx_kind .. '\n')
    f:write('fx_density=' .. tostring(cfg.fx_density) .. '\n')
    f:write('fx_auto=' .. (cfg.fx_auto and '1' or '0') .. '\n')
    f:write('quick=' .. (cfg.quick and '1' or '0') .. '\n')
    f:write('dock_seeded=' .. (cfg.dock_seeded and '1' or '0') .. '\n')
    f:write('order=' .. table.concat(cfg.order, ',') .. '\n')

    f:write('\n[enabled]\n')
    for _, b in ipairs(BUILTIN) do
        f:write('enabled.' .. b.id .. '=' .. (is_enabled(b.id) and '1' or '0') .. '\n')
    end
    for _, c in ipairs(customs) do
        f:write('enabled.' .. c.id .. '=' .. (is_enabled(c.id) and '1' or '0') .. '\n')
    end

    f:write('\n[hidden]\n')
    for _, b in ipairs(BUILTIN) do
        if hidden[b.id] then
            f:write('hidden.' .. b.id .. '=1\n')
        end
    end

    f:write('\n[custom]\n')
    for _, c in ipairs(customs) do
        f:write(string.format('custom=%s|%s|%s|%s|%s|%s|%s|%s|%s\n',
            c.id, c.name, c.cmd or '', c.path or '', c.ver or '-', table.concat(c.cmds or {}, ','),
            c.icon or '', tostring(c.color or 0), c.url or ''))
    end

    f:write('\n[layout]\n')
    for fid, fo in pairs(folders) do
        f:write(string.format('folder=%s|%s|%s\n', fid, ((fo.name or ''):gsub('|', '/')), table.concat(fo.items, ',')))
    end
    for _, pg in ipairs(pages) do
        f:write('page=' .. table.concat(pg, ',') .. '\n')
    end
    for _, t in ipairs(btabs) do
        f:write('btab=' .. t.url .. '\n')
    end

    f:write('\n[appearance]\n')
    for id, o in pairs(over) do
        f:write(string.format('over=%s|%s|%s|%s\n', id, o.name or '', o.icon or '', tostring(o.color or 0)))
    end

    f:close()
end

local function load_config()
    local f = io.open(HUB_INI, 'r')
    if f == nil then
        return false
    end

    for i = #customs, 1, -1 do
        customs[i] = nil
    end

    for k in pairs(over) do
        over[k] = nil
    end

    for k in pairs(folders) do
        folders[k] = nil
    end
    for i = #pages, 1, -1 do
        pages[i] = nil
    end
    for i = #btabs, 1, -1 do
        btabs[i] = nil
    end

    for line in f:lines() do
        line = trim(line)
        local key, value = line:match('^([%w_%.]+)=(.*)$')

        if key then
            local eid = key:match('^enabled%.([%w_]+)$')
            local hid = key:match('^hidden%.([%w_]+)$')

            if eid then
                enabled[eid] = (value ~= '0')
            elseif hid then
                hidden[hid] = (value == '1')
            elseif key == 'lang' then
                cfg.lang = (value == 'en') and 'en' or 'ru'
            elseif key == 'theme' then
                cfg.theme = (value == 'light' or value == 'custom') and value or 'dark'
            elseif key == 'cr' then
                cfg.cr = clamp(tonumber(value) or 0.2, 0.0, 1.0)
            elseif key == 'cg' then
                cfg.cg = clamp(tonumber(value) or 0.8, 0.0, 1.0)
            elseif key == 'cb' then
                cfg.cb = clamp(tonumber(value) or 0.95, 0.0, 1.0)
            elseif key == 'profile' then
                cfg.profile = value
            elseif key == 'auto_update' then
                cfg.auto_update = (value ~= '0')
            elseif key == 'fav' then
                for k in pairs(favs) do
                    favs[k] = nil
                end
                for id in value:gmatch('[^,]+') do
                    favs[id] = true
                end
            elseif key == 'recent' then
                for i = #recent, 1, -1 do
                    recent[i] = nil
                end
                for id in value:gmatch('[^,]+') do
                    recent[#recent + 1] = id
                end
            elseif key == 'win_w' then
                cfg.win_w = clamp(tonumber(value) or 50, 35, 100)
            elseif key == 'win_h' then
                cfg.win_h = clamp(tonumber(value) or 85, 40, 100)
            elseif key == 'menu_scale' then
                cfg.menu_scale = clamp(tonumber(value) or 1.0, 0.5, 1.4)
            elseif key == 'text_scale' then
                cfg.text_scale = clamp(tonumber(value) or 1.0, 0.6, 2.0)
            elseif key == 'utc_offset' then
                cfg.utc_offset = tonumber(value) or 3
            elseif key == 'scripts_dir' then
                cfg.scripts_dir = value
            elseif key == 'font' then
                cfg.font_path = value
            elseif key == 'wall' then
                cfg.wall = clamp(math.floor(tonumber(value) or 1), 1, 64)
            elseif key == 'wall_img' then
                cfg.wall_img = value
            elseif key == 'web_zoom' then
                cfg.web_zoom = clamp(tonumber(value) or 0.70, 0.3, 1.5)
            elseif key == 'wall_dim' then
                cfg.wall_dim = clamp(tonumber(value) or 0.30, 0.0, 0.75)
            elseif key == 'fx' then
                cfg.fx = (value ~= '0')
            elseif key == 'fx_kind' then
                cfg.fx_kind = (value ~= '') and value or 'auto'
            elseif key == 'fx_density' then
                cfg.fx_density = clamp(tonumber(value) or 1.0, 0.2, 2.0)
            elseif key == 'fx_auto' then
                cfg.fx_auto = (value ~= '0')
            elseif key == 'quick' then
                cfg.quick = (value == '1')
            elseif key == 'dock_seeded' then
                cfg.dock_seeded = (value == '1')
            elseif key == 'order' then
                cfg.order = {}
                for oid in value:gmatch('[^,]+') do
                    cfg.order[#cfg.order + 1] = oid
                end
            elseif key == 'folder' then
                local p = split_bar(value)
                if p[1] ~= nil and p[1] ~= '' then
                    local items = {}
                    for id in (p[3] or ''):gmatch('[^,]+') do
                        items[#items + 1] = id
                    end
                    folders[p[1]] = { name = p[2] or '', items = items }
                end
            elseif key == 'page' then
                local pg = {}
                for id in value:gmatch('[^,]+') do
                    pg[#pg + 1] = id
                end
                pages[#pages + 1] = pg
            elseif key == 'btab' then
                if value ~= '' then
                    btabs[#btabs + 1] = { url = value }
                end
            elseif key == 'over' then
                local p = split_bar(value)
                if p[1] ~= nil and p[1] ~= '' then
                    local cc = tonumber(p[4] or '')
                    over[p[1]] = {
                        name = (p[2] ~= nil and p[2] ~= '') and p[2] or nil,
                        icon = (p[3] ~= nil and p[3] ~= '') and p[3] or nil,
                        color = (cc ~= nil and cc >= 1 and cc <= 8) and math.floor(cc) or nil
                    }
                end
            elseif key == 'custom' then
                local p = split_bar(value)
                if p[1] ~= nil and p[1] ~= '' then
                    local cmds = {}
                    for c in (p[6] or ''):gmatch('[^,]+') do
                        cmds[#cmds + 1] = c
                    end

                    local cc = tonumber(p[8] or '')
                    customs[#customs + 1] = {
                        id = p[1], name = p[2] or '', cmd = p[3] or '', path = p[4] or '', ver = p[5] or '-', cmds = cmds,
                        icon = (p[7] ~= nil and p[7] ~= '') and p[7] or nil,
                        color = (cc ~= nil and cc >= 1) and cc or nil,
                        url = (p[9] ~= nil and p[9] ~= '') and p[9] or nil
                    }
                end
            end
        end
    end

    f:close()
    return true
end

-- конфиг читаем заранее: нужен при инициализации imgui
if not load_config() then
    save_config()
end

sync_theme()

local function get_entries()
    local list = {}

    for _, b in ipairs(BUILTIN) do
        if not hidden[b.id] then
            list[#list + 1] = b
        end
    end

    for _, c in ipairs(customs) do
        list[#list + 1] = {
            id = c.id, name = c.name, icon = c.icon or 'file', color = c.color, cmd = c.cmd, path = c.path, ver = c.ver,
            cmds = c.cmds, builtin = false, ref = c, url = c.url,
            en = c.url and 'Website' or 'Custom script', ru = c.url and 'Сайт' or 'Свой скрипт'
        }
    end

    if #cfg.order > 0 then
        local pos, idx = {}, {}
        for i, oid in ipairs(cfg.order) do
            pos[oid] = i
        end
        for i, e in ipairs(list) do
            idx[e] = i
        end

        table.sort(list, function(x, y)
            return (pos[x.id] or (1000 + idx[x])) < (pos[y.id] or (1000 + idx[y]))
        end)
    end

    return list
end

local function find_entry(id)
    for _, e in ipairs(get_entries()) do
        if e.id == id then
            return e
        end
    end

    return nil
end

local function is_fav(id)
    return favs[id] == true
end

local function toggle_fav(id)
    favs[id] = (not favs[id]) or nil
    save_config()
end

local function push_recent(id)
    for i = #recent, 1, -1 do
        if recent[i] == id then
            table.remove(recent, i)
        end
    end

    table.insert(recent, 1, id)
    while #recent > 8 do
        table.remove(recent)
    end

    save_config()
end

---------------------------------------------------------------------
-- файлы скриптов: список и разбор
---------------------------------------------------------------------

-- все имена в папке: несколько способов, результаты объединяются
local function all_names(dir)
    local seen, names = {}, {}

    local function add(name)
        if name ~= nil and name ~= '' and name ~= '.' and name ~= '..' and not seen[name] then
            seen[name] = true
            names[#names + 1] = name
        end
    end

    local ok_lfs, lfs = pcall(require, 'lfs')
    if ok_lfs and type(lfs) == 'table' and lfs.dir ~= nil then
        pcall(function()
            for name in lfs.dir(dir) do
                add(name)
            end
        end)
    end

    if findFirstFile ~= nil and findNextFile ~= nil then
        pcall(function()
            local handle, name = findFirstFile(dir .. '/*')
            local guard = 0

            while handle ~= nil and name ~= nil and guard < 5000 do
                add(name)
                name = findNextFile(handle)
                guard = guard + 1
            end

            if handle ~= nil and findClose ~= nil then
                findClose(handle)
            end
        end)
    end

    if io.popen ~= nil then
        local ok, p = pcall(io.popen, 'ls -1 "' .. dir .. '" 2>/dev/null')
        if ok and p ~= nil then
            for name in p:lines() do
                add(name)
            end
            p:close()
        end
    end

    table.sort(names)
    return names
end

local function is_script_name(name, with_luac)
    local l = name:lower()
    return l:match('%.lua$') ~= nil or (with_luac and l:match('%.luac$') ~= nil)
end

-- подпапки и файлы скриптов (.lua, при with_luac ещё и .luac)
local function list_dir(dir, with_luac)
    local dirs, files = {}, {}

    for _, name in ipairs(all_names(dir)) do
        if name:sub(1, 1) ~= '.' then
            if doesDirectoryExist(dir .. '/' .. name) then
                dirs[#dirs + 1] = name
            elseif is_script_name(name, with_luac) then
                files[#files + 1] = name
            end
        end
    end

    return dirs, files
end

local function inspect_script(path)
    local f = io.open(path, 'rb')
    if f == nil then
        return nil
    end

    local src = f:read('*a') or ''
    f:close()

    local info = { cmds = {} }
    info.name = src:match("script_name%s*%(?%s*['\"]([^'\"]+)['\"]")
    info.ver = src:match("script_version%s*%(?%s*['\"]([^'\"]+)['\"]")

    local seen = {}
    for c in src:gmatch("sampRegisterChatCommand%s*%(%s*['\"]([^'\"]+)['\"]") do
        c = c:gsub('^/', '')
        if not seen[c] then
            seen[c] = true
            info.cmds[#info.cmds + 1] = c
        end
    end

    return info
end

local function pick_command(cmds)
    local best = nil
    local best_score = -1

    for _, c in ipairs(cmds) do
        local l = c:lower()
        local score = 0
        if l:find('menu') then score = score + 4 end
        if l:find('main') then score = score + 3 end
        if l:find('hub') or l:find('panel') then score = score + 2 end
        if #l <= 6 then score = score + 1 end

        if score > best_score then
            best_score = score
            best = c
        end
    end

    return best
end

---------------------------------------------------------------------
-- связь со скриптами
---------------------------------------------------------------------

local function ipc_read()
    local f = io.open(HUB_REQ, 'r')
    if f == nil then
        return nil
    end

    local line = f:read('*l')
    f:close()

    return line
end

local function ipc_send(target, action)
    ensure_dir()

    local f = io.open(HUB_REQ, 'w')
    if f == nil then
        return
    end

    local id = os.time() * 1000 + math.floor((os.clock() * 1000) % 1000)
    f:write(string.format('%d|%s|%s', id, target, action))
    f:close()
end

local alive = {}
local status = {}

local function cmd_defined(cmd)
    if cmd == nil or cmd == '' or sampIsChatCommandDefined == nil then
        return false
    end

    local name = (cmd:gsub('^/', ''))

    local ok, r = pcall(sampIsChatCommandDefined, name)
    if ok and r then
        return true
    end

    ok, r = pcall(sampIsChatCommandDefined, '/' .. name)
    return (ok and r) and true or false
end

-- состояния: linked (есть связь с хабом), legacy (запущен, но старая версия),
-- running (чужой скрипт, команда найдена), off (не найден)
local function refresh_status()
    for _, b in ipairs(BUILTIN) do
        local ok = false
        local f = io.open(alive_path(b.id), 'r')

        if f ~= nil then
            local n = tonumber(f:read('*l'))
            f:close()

            if n ~= nil and math.abs(os.time() - n) <= 8 then
                ok = true
            end
        end

        alive[b.id] = ok

        if ok then
            status[b.id] = 'linked'
        elseif cmd_defined(b.cmd) then
            status[b.id] = 'legacy'
        else
            status[b.id] = 'off'
        end
    end

    for _, c in ipairs(customs) do
        status[c.id] = cmd_defined(c.cmd) and 'running' or 'off'
    end
end

---------------------------------------------------------------------
-- язык и шрифт
---------------------------------------------------------------------

local FONT_PX = 40.0
local TEXT_PX = 23.0

local font_ok = false
local font_px = 15.0
local ui_font = nil

local function T(en, ru)
    if cfg.lang == 'ru' and font_ok then
        return ru
    end

    return en
end

local FONT_CANDIDATES = {
    '/system/fonts/Roboto-Regular.ttf',
    '/system/fonts/RobotoStatic-Regular.ttf',
    '/system/fonts/NotoSans-Regular.ttf',
    '/system/fonts/DroidSans.ttf',
    '/system/fonts/GoogleSans-Regular.ttf'
}

local function file_exists(path)
    local f = io.open(path, 'rb')
    if f ~= nil then
        f:close()
        return true
    end

    return false
end

imgui.OnInitialize(function()
    local io_ = imgui.GetIO()
    local list = {}

    if cfg.font_path ~= '' then
        list[#list + 1] = cfg.font_path
    end

    for _, path in ipairs(FONT_CANDIDATES) do
        list[#list + 1] = path
    end

    for _, path in ipairs(list) do
        if file_exists(path) then
            local ok, font = pcall(function()
                return io_.Fonts:AddFontFromFileTTF(path, FONT_PX, nil, io_.Fonts:GetGlyphRangesCyrillic())
            end)

            if ok and font ~= nil then
                ui_font = font
                font_ok = true
                font_px = FONT_PX
                cfg.font_used = path
                break
            end
        end
    end

    print('[HubCore] font: ' .. tostring(cfg.font_used))
end)

---------------------------------------------------------------------
-- состояние меню
---------------------------------------------------------------------

local hub_open = imgui.new.bool(false)
local hub_frame = nil
local set_hub
local cur_fs = 1.0
local pending_cmds = {}
local pending_urls = {}
local file_cache = {}
local file_list = {}

local ui = {
    tab = 1,
    view = 'list', -- list | add | edit | confirm
    browse = false,
    rollback = false,
    sb = true,
    palette = false,
    pfocus = false,
    pq = imgui.new.char[64](),
    prof = imgui.new.char[64](),
    sz_tmp = nil,
    brpath = imgui.new.char[256](),
    edit_id = nil,
    name = imgui.new.char[64](),
    cmd = imgui.new.char[64](),
    ename = imgui.new.char[64](),
    ecmd = imgui.new.char[64](),
    utc = imgui.new.int(3),
    mw = imgui.new.int(50),
    mh = imgui.new.int(85),
    scale = imgui.new.float(1.0),
    tscale = imgui.new.float(1.0),
    toast = '',
    toast_until = 0
}

local function toast(text)
    ui.toast = text
    ui.toast_until = os.clock() + 2.8
end

local function ui_load_cfg()
    ui.utc[0] = math.floor(cfg.utc_offset)
    ffi.copy(ui.prof, (cfg.profile or ''):sub(1, 60))
    ui.mw[0] = math.floor(cfg.win_w)
    ui.mh[0] = math.floor(cfg.win_h)
    ui.scale[0] = cfg.menu_scale
    ui.tscale[0] = cfg.text_scale
end

local function acc()
    if cfg.theme == 'custom' then
        return V4(cfg.cr, cfg.cg, cfg.cb)
    end

    return ACCENTS[1]
end

-- размер текста привязан к ширине окна: 34 px при ширине 914 (как на макете)
local cur_u = 1.0

local function set_fs(mult)
    imgui.SetWindowFontScale((20.0 * cur_u / font_px) * cfg.text_scale * (mult or 1.0))
end

-- папка, из которой хаб берёт скрипты (по умолчанию - папка neoMloader)
local function cur_dir()
    local d = cfg.scripts_dir
    if d == nil or d == '' then
        return SCRIPTS_DIR
    end

    return d
end

local function norm_path(p)
    p = (trim(p):gsub('\\', '/'))
    p = (p:gsub('/+$', ''))

    if p == '' then
        return '/'
    end

    return p
end

local DISCOVER_SKIP_DIRS = { config = true, lib = true, libs = true, resource = true, resources = true }

-- файлы и папки-скрипты (папка с main.lua / init.lua / <имя>.lua) в указанной папке
local function discover_scripts(dir)
    local items = {}
    local dirs, files = list_dir(dir, true)

    for _, f in ipairs(files) do
        items[#items + 1] = { key = f, file = f, kind = 'file', path = dir .. '/' .. f, root = dir .. '/' .. f }
    end

    for _, d in ipairs(dirs) do
        if not DISCOVER_SKIP_DIRS[d:lower()] then
            local _, sub = list_dir(dir .. '/' .. d, true)
            local main = nil
            local wanted = { 'main.lua', 'init.lua', d:lower() .. '.lua', 'main.luac', 'init.luac' }

            for _, w in ipairs(wanted) do
                for _, sf in ipairs(sub) do
                    if sf:lower() == w then
                        main = sf
                        break
                    end
                end

                if main ~= nil then
                    break
                end
            end

            if main ~= nil then
                items[#items + 1] = {
                    key = d, file = d, kind = 'dir',
                    path = dir .. '/' .. d .. '/' .. main, root = dir .. '/' .. d
                }
            end
        end
    end

    return items
end

-- ключ записи по пути к файлу (для папок-скриптов это имя папки)
local function item_name_key(path)
    local base = path:match('([^/\\]+)$') or path
    local l = base:lower()

    if l == 'main.lua' or l == 'init.lua' or l == 'main.luac' or l == 'init.luac' then
        local parent = path:match('([^/\\]+)[/\\][^/\\]+$')
        return parent or base
    end

    return base
end

local function rescan_files()
    local dir = cur_dir()
    local used = {}

    for _, c in ipairs(customs) do
        used[item_name_key(c.path or '')] = true
    end

    file_list = {}
    for _, item in ipairs(discover_scripts(dir)) do
        local l = item.file:lower()
        local skip = used[item.key]
            or item.file:sub(1, 1) == '.'
            or l:find('hubcore', 1, true)

        if not skip then
            if file_cache[item.key] == nil then
                file_cache[item.key] = inspect_script(item.path) or { cmds = {} }
            end

            file_list[#file_list + 1] = item
        end
    end
end

-- браузер папок (вкладка «Настройки»)
local br = { path = '', dirs = {}, files = {} }

local function browse_to(p)
    br.path = norm_path(p)
    br.dirs, br.files = list_dir(br.path)
    ffi.copy(ui.brpath, br.path:sub(1, 250))
end

local function browse_open()
    browse_to(cur_dir())
    ui.browse = true
end

local function browse_up()
    local parent = br.path:match('^(.*)/[^/]+$')
    if parent == nil or parent == '' then
        parent = '/'
    end

    browse_to(parent)
end

local function browse_enter(name)
    browse_to((br.path == '/' and '' or br.path) .. '/' .. name)
end

local function select_dir(p)
    local np = norm_path(p)

    if np == norm_path(SCRIPTS_DIR) then
        cfg.scripts_dir = ''
    else
        cfg.scripts_dir = np
    end

    file_cache = {}
    rescan_files()
    save_config()
    ui.browse = false
    toast(T('Folder selected', 'Папка выбрана'))
end

---------------------------------------------------------------------
-- рисование: иконки и кнопки
---------------------------------------------------------------------

local function draw_icon(dl, kind, cx, cy, r, col)
    local c = u32(col)
    local th = math.max(1.6, r * 0.14)

    if kind == 'clock' then
        dl:AddCircle(V2(cx, cy), r, c, 28, th)
        dl:AddLine(V2(cx, cy), V2(cx, cy - r * 0.55), c, th)
        dl:AddLine(V2(cx, cy), V2(cx + r * 0.42, cy + r * 0.20), c, th)
    elseif kind == 'loop' then
        local y1, y2 = cy - r * 0.42, cy + r * 0.42
        dl:AddLine(V2(cx - r, y1), V2(cx + r, y1), c, th)
        dl:AddLine(V2(cx + r, y1), V2(cx + r * 0.5, y1 - r * 0.4), c, th)
        dl:AddLine(V2(cx + r, y1), V2(cx + r * 0.5, y1 + r * 0.4), c, th)
        dl:AddLine(V2(cx + r, y2), V2(cx - r, y2), c, th)
        dl:AddLine(V2(cx - r, y2), V2(cx - r * 0.5, y2 - r * 0.4), c, th)
        dl:AddLine(V2(cx - r, y2), V2(cx - r * 0.5, y2 + r * 0.4), c, th)
    elseif kind == 'gear' then
        dl:AddCircle(V2(cx, cy), r * 0.52, c, 20, th)
        for k = 0, 7 do
            local a = k * math.pi / 4
            dl:AddLine(
                V2(cx + math.cos(a) * r * 0.72, cy + math.sin(a) * r * 0.72),
                V2(cx + math.cos(a) * r, cy + math.sin(a) * r),
                c, th * 1.7
            )
        end
        dl:AddCircleFilled(V2(cx, cy), r * 0.16, c, 12)
    elseif kind == 'file' then
        dl:AddRect(V2(cx - r * 0.7, cy - r), V2(cx + r * 0.7, cy + r), c, r * 0.18, 15, th)
        dl:AddLine(V2(cx + r * 0.05, cy - r), V2(cx + r * 0.7, cy - r * 0.35), c, th)
    elseif kind == 'close' then
        dl:AddLine(V2(cx - r * 0.7, cy - r * 0.7), V2(cx + r * 0.7, cy + r * 0.7), c, th * 1.3)
        dl:AddLine(V2(cx - r * 0.7, cy + r * 0.7), V2(cx + r * 0.7, cy - r * 0.7), c, th * 1.3)
    elseif kind == 'plus' then
        dl:AddLine(V2(cx - r * 0.7, cy), V2(cx + r * 0.7, cy), c, th * 1.3)
        dl:AddLine(V2(cx, cy - r * 0.7), V2(cx, cy + r * 0.7), c, th * 1.3)
    elseif kind == 'refresh' then
        dl:AddCircle(V2(cx, cy), r * 0.8, c, 24, th)
        dl:AddLine(V2(cx + r * 0.8, cy), V2(cx + r * 1.1, cy - r * 0.5), c, th)
        dl:AddLine(V2(cx + r * 0.8, cy), V2(cx + r * 0.3, cy - r * 0.3), c, th)
    elseif kind == 'save' then
        dl:AddRect(V2(cx - r * 0.85, cy - r * 0.85), V2(cx + r * 0.85, cy + r * 0.85), c, r * 0.2, 15, th)
        dl:AddRect(V2(cx - r * 0.45, cy - r * 0.85), V2(cx + r * 0.45, cy - r * 0.2), c, 0, 15, th)
        dl:AddRect(V2(cx - r * 0.5, cy + r * 0.15), V2(cx + r * 0.5, cy + r * 0.85), c, 0, 15, th)
    elseif kind == 'trash' then
        dl:AddLine(V2(cx - r * 0.6, cy - r * 0.5), V2(cx + r * 0.6, cy - r * 0.5), c, th)
        dl:AddRect(V2(cx - r * 0.45, cy - r * 0.5), V2(cx + r * 0.45, cy + r * 0.85), c, r * 0.15, 15, th)
        dl:AddLine(V2(cx - r * 0.18, cy - r * 0.85), V2(cx + r * 0.18, cy - r * 0.85), c, th)
    elseif kind == 'play' then
        dl:AddTriangleFilled(V2(cx - r * 0.5, cy - r * 0.7), V2(cx - r * 0.5, cy + r * 0.7), V2(cx + r * 0.8, cy), c)
    elseif kind == 'palette' then
        dl:AddCircle(V2(cx, cy), r, c, 28, th)
        dl:AddCircleFilled(V2(cx - r * 0.35, cy - r * 0.35), r * 0.14, c, 10)
        dl:AddCircleFilled(V2(cx + r * 0.25, cy - r * 0.50), r * 0.14, c, 10)
        dl:AddCircleFilled(V2(cx + r * 0.55, cy + r * 0.05), r * 0.14, c, 10)
        dl:AddCircleFilled(V2(cx - r * 0.50, cy + r * 0.20), r * 0.14, c, 10)
    elseif kind == 'expand' then
        dl:AddLine(V2(cx - r * 0.8, cy + r * 0.8), V2(cx + r * 0.8, cy - r * 0.8), c, th)
        dl:AddLine(V2(cx + r * 0.8, cy - r * 0.8), V2(cx + r * 0.2, cy - r * 0.8), c, th)
        dl:AddLine(V2(cx + r * 0.8, cy - r * 0.8), V2(cx + r * 0.8, cy - r * 0.2), c, th)
        dl:AddLine(V2(cx - r * 0.8, cy + r * 0.8), V2(cx - r * 0.2, cy + r * 0.8), c, th)
        dl:AddLine(V2(cx - r * 0.8, cy + r * 0.8), V2(cx - r * 0.8, cy + r * 0.2), c, th)
    elseif kind == 'doc' then
        dl:AddRect(V2(cx - r * 0.65, cy - r * 0.9), V2(cx + r * 0.65, cy + r * 0.9), c, r * 0.15, 15, th)
        dl:AddLine(V2(cx - r * 0.3, cy - r * 0.2), V2(cx + r * 0.3, cy - r * 0.2), c, th)
        dl:AddLine(V2(cx - r * 0.3, cy + r * 0.15), V2(cx + r * 0.3, cy + r * 0.15), c, th)
        dl:AddLine(V2(cx - r * 0.3, cy + r * 0.5), V2(cx + r * 0.1, cy + r * 0.5), c, th)
    elseif kind == 'import' then
        dl:AddRect(V2(cx - r * 0.65, cy - r * 0.9), V2(cx + r * 0.65, cy + r * 0.9), c, r * 0.15, 15, th)
        dl:AddLine(V2(cx - r * 1.0, cy), V2(cx + r * 0.3, cy), c, th * 1.3)
        dl:AddLine(V2(cx + r * 0.3, cy), V2(cx - r * 0.1, cy - r * 0.4), c, th * 1.3)
        dl:AddLine(V2(cx + r * 0.3, cy), V2(cx - r * 0.1, cy + r * 0.4), c, th * 1.3)
    elseif kind == 'person' then
        dl:AddCircle(V2(cx, cy - r * 0.35), r * 0.38, c, 20, th)
        dl:AddRect(V2(cx - r * 0.8, cy + r * 0.25), V2(cx + r * 0.8, cy + r * 0.95), c, r * 0.5, 15, th)
    elseif kind == 'brush' then
        dl:AddLine(V2(cx - r * 0.7, cy + r * 0.7), V2(cx + r * 0.7, cy - r * 0.7), c, th * 2.4)
        dl:AddLine(V2(cx - r * 1.0, cy - r * 0.1), V2(cx - r * 0.55, cy - r * 0.1), c, th)
        dl:AddLine(V2(cx - r * 0.8, cy - r * 0.35), V2(cx - r * 0.8, cy + r * 0.15), c, th)
        dl:AddLine(V2(cx + r * 0.1, cy + r * 0.9), V2(cx + r * 0.55, cy + r * 0.9), c, th)
    elseif kind == 'clockcheck' then
        dl:AddCircle(V2(cx - r * 0.1, cy - r * 0.1), r * 0.85, c, 28, th)
        dl:AddLine(V2(cx - r * 0.1, cy - r * 0.1), V2(cx - r * 0.1, cy - r * 0.55), c, th)
        dl:AddLine(V2(cx - r * 0.1, cy - r * 0.1), V2(cx + r * 0.25, cy + r * 0.05), c, th)
        dl:AddCircleFilled(V2(cx + r * 0.65, cy + r * 0.65), r * 0.38, u32(GRN), 16)
    elseif kind == 'home' then
        dl:AddLine(V2(cx - r, cy - r * 0.05), V2(cx, cy - r * 0.95), c, th)
        dl:AddLine(V2(cx, cy - r * 0.95), V2(cx + r, cy - r * 0.05), c, th)
        dl:AddRect(V2(cx - r * 0.7, cy - r * 0.05), V2(cx + r * 0.7, cy + r * 0.85), c, 0, 15, th)
    elseif kind == 'star' or kind == 'star_fill' then
        local sp = {}
        for k = 0, 9 do
            local ang = -math.pi * 0.5 + k * math.pi / 5
            local rr = (k % 2 == 0) and r or r * 0.45
            sp[k + 1] = V2(cx + math.cos(ang) * rr, cy + math.sin(ang) * rr)
        end
        for k = 1, 10 do
            if kind == 'star_fill' then
                dl:AddTriangleFilled(V2(cx, cy), sp[k], sp[k % 10 + 1], c)
            else
                dl:AddLine(sp[k], sp[k % 10 + 1], c, th)
            end
        end
    elseif kind == 'search' then
        dl:AddCircle(V2(cx - r * 0.15, cy - r * 0.15), r * 0.65, c, 24, th)
        dl:AddLine(V2(cx + r * 0.35, cy + r * 0.35), V2(cx + r * 0.9, cy + r * 0.9), c, th * 1.4)
    elseif kind == 'bug' then
        dl:AddCircle(V2(cx, cy + r * 0.1), r * 0.5, c, 20, th)
        dl:AddCircle(V2(cx, cy - r * 0.6), r * 0.25, c, 12, th)
        dl:AddLine(V2(cx - r * 0.5, cy), V2(cx - r * 0.95, cy - r * 0.2), c, th)
        dl:AddLine(V2(cx + r * 0.5, cy), V2(cx + r * 0.95, cy - r * 0.2), c, th)
        dl:AddLine(V2(cx - r * 0.5, cy + r * 0.4), V2(cx - r * 0.95, cy + r * 0.6), c, th)
        dl:AddLine(V2(cx + r * 0.5, cy + r * 0.4), V2(cx + r * 0.95, cy + r * 0.6), c, th)
    elseif kind == 'sidebar' then
        dl:AddRect(V2(cx - r, cy - r * 0.75), V2(cx + r, cy + r * 0.75), c, r * 0.2, 15, th)
        dl:AddLine(V2(cx - r * 0.35, cy - r * 0.75), V2(cx - r * 0.35, cy + r * 0.75), c, th)
    elseif kind == 'grid' then
        for _, ox in ipairs({ -0.55, 0.55 }) do
            for _, oy in ipairs({ -0.55, 0.55 }) do
                dl:AddRect(V2(cx + ox * r - r * 0.4, cy + oy * r - r * 0.4), V2(cx + ox * r + r * 0.4, cy + oy * r + r * 0.4), c, r * 0.1, 15, th)
            end
        end
    elseif kind == 'folder' then
        dl:AddRect(V2(cx - r, cy - r * 0.55), V2(cx + r, cy + r * 0.75), c, r * 0.18, 15, th)
        dl:AddRect(V2(cx - r, cy - r * 0.85), V2(cx - r * 0.1, cy - r * 0.55), c, 0, 15, th)
    elseif kind == 'back' then
        dl:AddLine(V2(cx + r * 0.7, cy), V2(cx - r * 0.7, cy), c, th * 1.3)
        dl:AddLine(V2(cx - r * 0.7, cy), V2(cx - r * 0.1, cy - r * 0.6), c, th * 1.3)
        dl:AddLine(V2(cx - r * 0.7, cy), V2(cx - r * 0.1, cy + r * 0.6), c, th * 1.3)

    elseif kind == 'fwd' then
        dl:AddLine(V2(cx - r * 0.7, cy), V2(cx + r * 0.7, cy), c, th * 1.3)
        dl:AddLine(V2(cx + r * 0.7, cy), V2(cx + r * 0.1, cy - r * 0.6), c, th * 1.3)
        dl:AddLine(V2(cx + r * 0.7, cy), V2(cx + r * 0.1, cy + r * 0.6), c, th * 1.3)
    elseif kind == 'up' then
        dl:AddLine(V2(cx - r * 0.7, cy + r * 0.35), V2(cx, cy - r * 0.45), c, th * 1.4)
        dl:AddLine(V2(cx, cy - r * 0.45), V2(cx + r * 0.7, cy + r * 0.35), c, th * 1.4)
    elseif kind == 'down' then
        dl:AddLine(V2(cx - r * 0.7, cy - r * 0.35), V2(cx, cy + r * 0.45), c, th * 1.4)
        dl:AddLine(V2(cx, cy + r * 0.45), V2(cx + r * 0.7, cy - r * 0.35), c, th * 1.4)
    elseif kind == 'info' then
        dl:AddCircle(V2(cx, cy), r, c, 28, th)
        dl:AddCircleFilled(V2(cx, cy - r * 0.45), r * 0.11, c, 10)
        dl:AddLine(V2(cx, cy - r * 0.12), V2(cx, cy + r * 0.55), c, th * 1.3)
    elseif kind == 'image' then
        dl:AddRect(V2(cx - r, cy - r * 0.75), V2(cx + r, cy + r * 0.75), c, r * 0.2, 15, th)
        dl:AddCircleFilled(V2(cx - r * 0.45, cy - r * 0.2), r * 0.18, c, 12)
        dl:AddLine(V2(cx - r, cy + r * 0.55), V2(cx - r * 0.2, cy + r * 0.05), c, th)
        dl:AddLine(V2(cx - r * 0.2, cy + r * 0.05), V2(cx + r * 0.3, cy + r * 0.45), c, th)
        dl:AddLine(V2(cx + r * 0.3, cy + r * 0.45), V2(cx + r * 0.55, cy + r * 0.25), c, th)
        dl:AddLine(V2(cx + r * 0.55, cy + r * 0.25), V2(cx + r, cy + r * 0.6), c, th)
    elseif kind == 'bolt' then
        dl:AddLine(V2(cx + r * 0.25, cy - r), V2(cx - r * 0.45, cy + r * 0.1), c, th * 1.3)
        dl:AddLine(V2(cx - r * 0.45, cy + r * 0.1), V2(cx + r * 0.1, cy + r * 0.1), c, th * 1.3)
        dl:AddLine(V2(cx + r * 0.1, cy + r * 0.1), V2(cx - r * 0.25, cy + r), c, th * 1.3)
    elseif kind == 'chat' then
        dl:AddRect(V2(cx - r, cy - r * 0.7), V2(cx + r, cy + r * 0.45), c, r * 0.3, 15, th)
        dl:AddLine(V2(cx - r * 0.45, cy + r * 0.45), V2(cx - r * 0.6, cy + r * 0.95), c, th)
        dl:AddLine(V2(cx - r * 0.6, cy + r * 0.95), V2(cx - r * 0.05, cy + r * 0.45), c, th)
    elseif kind == 'bag' then
        dl:AddRect(V2(cx - r * 0.8, cy - r * 0.35), V2(cx + r * 0.8, cy + r * 0.9), c, r * 0.2, 15, th)
        dl:AddLine(V2(cx - r * 0.4, cy - r * 0.35), V2(cx - r * 0.4, cy - r * 0.75), c, th)
        dl:AddLine(V2(cx + r * 0.4, cy - r * 0.35), V2(cx + r * 0.4, cy - r * 0.75), c, th)
        dl:AddLine(V2(cx - r * 0.4, cy - r * 0.75), V2(cx + r * 0.4, cy - r * 0.75), c, th)
    elseif kind == 'bell' then
        dl:AddCircle(V2(cx, cy - r * 0.1), r * 0.62, c, 24, th)
        dl:AddLine(V2(cx - r * 0.9, cy + r * 0.55), V2(cx + r * 0.9, cy + r * 0.55), c, th * 1.3)
        dl:AddCircleFilled(V2(cx, cy + r * 0.85), r * 0.14, c, 10)
    elseif kind == 'power' then
        dl:AddCircle(V2(cx, cy + r * 0.1), r * 0.78, c, 24, th)
        dl:AddLine(V2(cx, cy - r * 0.95), V2(cx, cy - r * 0.1), c, th * 1.6)
    elseif kind == 'tri' then
        dl:AddLine(V2(cx + r * 0.7, cy - r * 0.85), V2(cx - r * 0.75, cy), c, th * 1.3)
        dl:AddLine(V2(cx - r * 0.75, cy), V2(cx + r * 0.7, cy + r * 0.85), c, th * 1.3)
        dl:AddLine(V2(cx + r * 0.7, cy + r * 0.85), V2(cx + r * 0.7, cy - r * 0.85), c, th * 1.3)
    elseif kind == 'ring' then
        dl:AddCircle(V2(cx, cy), r * 0.95, c, 28, th * 1.4)
    elseif kind == 'square' then
        dl:AddRect(V2(cx - r * 0.8, cy - r * 0.8), V2(cx + r * 0.8, cy + r * 0.8), c, r * 0.2, 15, th * 1.4)
    end
end

-- контур заданной толщины (вложенные прямоугольники по 1 px)
local function outline(dl, pmin, pmax, col, round, th)
    local c = u32(col)
    local n = math.max(1, math.floor(th + 0.5))

    for k = 0, n - 1 do
        dl:AddRect(V2(pmin.x + k, pmin.y + k), V2(pmax.x - k, pmax.y - k), c, math.max(0.0, round - k))
    end
end

-- универсальная кнопка-контур со скруглением; возвращает нажатие
local function pill(id, label, w, h, border, fill, tcol, rounding, icon, thick)
    local fs = cur_fs

    if w <= 0 then
        w = imgui.GetContentRegionAvail().x
    end

    local pos = imgui.GetCursorScreenPos()
    local pressed = imgui.InvisibleButton(id, V2(w, h))
    local hov = imgui.IsItemHovered()
    local act = imgui.IsItemActive()
    local dl = imgui.GetWindowDrawList()
    local pmax = V2(pos.x + w, pos.y + h)
    local r = rounding or (h * 0.5)

    local f = fill
    if act then
        f = V4(math.min(1.0, fill.x + 0.10), math.min(1.0, fill.y + 0.10), math.min(1.0, fill.z + 0.10), fill.w)
    elseif hov then
        f = V4(math.min(1.0, fill.x + 0.05), math.min(1.0, fill.y + 0.05), math.min(1.0, fill.z + 0.05), fill.w)
    end

    dl:AddRectFilled(pos, pmax, u32(f), r)
    outline(dl, pos, pmax, border, r, thick or 2.0)

    local ts = imgui.CalcTextSize(label)
    local content = ts.x
    local isize = h * 0.36
    if icon then
        content = content + isize * 2.0 + 12.0 * fs
    end

    local sx = pos.x + (w - content) * 0.5

    if icon then
        draw_icon(dl, icon, sx + isize, pos.y + h * 0.5, isize * 0.95, tcol)
        sx = sx + isize * 2.0 + 12.0 * fs
    end

    dl:AddTextFontPtr(imgui.GetFont(), imgui.GetFontSize(), V2(sx, pos.y + (h - ts.y) * 0.5), u32(tcol), label)

    return pressed
end

local function tint(a, k, base)
    return V4(base.x + a.x * k, base.y + a.y * k, base.z + a.z * k, 1.0)
end

local function blue_fill()
    return tint(acc(), 0.10, V4(0.062, 0.053, 0.087))
end

local DARK_FILL = V4(0.130, 0.130, 0.172)
local GRAY_EDGE = V4(0.300, 0.320, 0.380)

---------------------------------------------------------------------
-- действия
---------------------------------------------------------------------

local function loader_available()
    return type(script) == 'table' and (script.load ~= nil or script.list ~= nil)
end

local function set_custom_enabled(e, want)
    if not loader_available() or (e.path or '') == '' then
        return false
    end

    local fname = e.path:match('([^/\\]+)$') or e.path

    if want then
        if script.load == nil then
            return false
        end

        local ok, r = pcall(script.load, e.path)
        return ok and r ~= nil and r ~= false
    end

    if script.list == nil then
        return false
    end

    local ok, list = pcall(script.list)
    if not ok or type(list) ~= 'table' then
        return false
    end

    for _, s in ipairs(list) do
        local okp, spath = pcall(function() return s.path end)
        if okp and spath ~= nil and tostring(spath):find(fname, 1, true) then
            return (pcall(function() s:unload() end))
        end
    end

    return false
end

-- ссылка: добавляем https://, если схемы нет
local function normalize_url(u)
    u = trim(u)
    if u == '' then
        return ''
    end

    if not u:match('^%a[%w%+%.%-]*://') then
        u = 'https://' .. u
    end

    return u
end

-- «Форум=forum.site.com Сайт=site.com help.site.com» -> список вкладок { title, url }
local function parse_tabs(text)
    local tabs = {}

    for tok in tostring(text or ''):gmatch('%S+') do
        local title, link = tok:match('^([^/=:%.%?#&]+)=(.+)$')
        if title == nil then
            link = tok
        end

        link = normalize_url(link)

        if link ~= '' then
            if title == nil then
                local h = tostring(link):match('^%a[%w%+%.%-]*://([^/%?#]+)') or link
                h = h:gsub('^www%.', '')
                title = h:match('^([^%.]+)') or h
                if title:byte(1) ~= nil and title:byte(1) < 128 then
                    title = title:sub(1, 1):upper() .. title:sub(2)
                end
            end

            tabs[#tabs + 1] = { title = (title:gsub('_', ' ')), url = link }
        end

        if #tabs >= 8 then
            break
        end
    end

    return tabs
end

-- единый вид записи: «Название=https://ссылка»
local function canon_tabs(text)
    local parts = {}
    for _, t in ipairs(parse_tabs(text)) do
        parts[#parts + 1] = (t.title:gsub(' ', '_')) .. '=' .. t.url
    end
    return table.concat(parts, ' ')
end

local function shell_quote(str)
    return "'" .. (str:gsub("'", "'\\''")) .. "'"
end

local function url_host(u)
    local h = tostring(u or ''):match('^%a[%w%+%.%-]*://([^/%?#]+)') or tostring(u or '')
    h = h:gsub('^www%.', '')
    return h
end

-- выполняется в основном потоке (main): запуск браузера может занять доли секунды
local function run_url(url)
    -- 1) родные функции загрузчика, если они есть
    for _, name in ipairs({ 'openLink', 'openURL', 'openUrl', 'open_url' }) do
        local fn = rawget(_G, name)
        if type(fn) == 'function' and pcall(fn, url) then
            return true
        end
    end

    -- 2) Android: intent через am (сначала Chrome, затем браузер по умолчанию)
    local q = shell_quote(url)
    local cmds = {
        'am start -a android.intent.action.VIEW -d ' .. q .. ' -p com.android.chrome',
        'am start -a android.intent.action.VIEW -d ' .. q,
        '/system/bin/am start -a android.intent.action.VIEW -d ' .. q
    }

    -- YouTube: без привязки к Chrome, чтобы ролик открылся в приложении YouTube; Chrome - запасной вариант
    local yhost = url_host(url):lower()
    if yhost:find('youtube%.com$') or yhost == 'youtu.be' or yhost:find('%.youtu%.be$') then
        local chrome_cmd = table.remove(cmds, 1)
        cmds[#cmds + 1] = chrome_cmd
    end

    for _, c in ipairs(cmds) do
        local out = nil

        if io.popen ~= nil then
            local ok, p = pcall(io.popen, c .. ' 2>&1')
            if ok and p ~= nil then
                out = p:read('*a') or ''
                p:close()
            end
        elseif os.execute ~= nil then
            local ok, r = pcall(os.execute, c)
            if ok and (r == 0 or r == true) then
                out = ''
            end
        end

        if out ~= nil then
            local l = out:lower()
            if not (l:find('error', 1, true) or l:find('exception', 1, true) or l:find('not found', 1, true)
                or l:find('unable', 1, true) or l:find('permission', 1, true)) then
                return true
            end
        end
    end

    return false
end

local function copy_text(text)
    if imgui.SetClipboardText ~= nil and pcall(imgui.SetClipboardText, text) then
        return true
    end

    local fn = rawget(_G, 'setClipboardText')
    if type(fn) == 'function' and pcall(fn, text) then
        return true
    end

    return false
end

local function open_url(url)
    url = normalize_url(url)
    if url == '' then
        toast(T('Link is empty', 'Ссылка пустая'))
        return
    end

    pending_urls[#pending_urls + 1] = url
    toast(T('Opening: ', 'Открываю: ') .. url_host(url))
    set_hub(false)
end

local function open_entry(e)
    push_recent(e.id)

    if e.url ~= nil and e.url ~= '' then
        local tabs = parse_tabs(e.url)
        open_url(tabs[1] and tabs[1].url or '')
        return
    end

    local st = status[e.id] or 'off'

    if e.builtin and st == 'linked' then
        ipc_send(e.id, 'open')
        set_hub(false)
        return
    end

    if (e.cmd or '') == '' then
        toast(T('No command set. Tap the gear to set one', 'Команда не задана. Нажми шестерёнку и укажи её'))
        return
    end

    if st == 'off' then
        toast(e.builtin and T('Script is not running', 'Скрипт не запущен')
            or T('Command not found. Is the script running?', 'Команда не найдена. Скрипт запущен?'))
        return
    end

    pending_cmds[#pending_cmds + 1] = e.cmd
    set_hub(false)
end

local function toggle_entry(e)
    if e.url ~= nil and e.url ~= '' then
        return
    end

    if e.builtin then
        enabled[e.id] = not is_enabled(e.id)
        save_config()
        toast(e.name .. ': ' .. (is_enabled(e.id) and T('enabled', 'включён') or T('disabled', 'выключен')))

        if status[e.id] == 'legacy' then
            toast(T('Old script version: update the file for on/off', 'Старая версия скрипта: обнови файл, чтобы работало вкл/выкл'))
        end
        return
    end

    local want = not is_enabled(e.id)
    if set_custom_enabled(e, want) then
        enabled[e.id] = want
        save_config()
        toast(e.name .. ': ' .. (want and T('enabled', 'включён') or T('disabled', 'выключен')))
    else
        toast(T('The loader does not support this', 'Загрузчик не поддерживает включение и выключение'))
    end
end

-- определяются ниже, в разделе «версии и обновления»
local scan_updates, scan_archive, check_updates

local function reload_modules()
    load_config()
    sync_theme()
    refresh_status()
    file_cache = {}
    rescan_files()
    ui_load_cfg()
    ipc_send('*', 'reload')
    check_updates(false)
    scan_archive()
    toast(T('Modules reloaded', 'Модули перезагружены'))
end

local function reset_all()
    cfg.lang = 'ru'
    cfg.theme = 'dark'
    cfg.accent = 1
    cfg.profile = ''
    cfg.auto_update = true
    cfg.win_w = 50
    cfg.win_h = 85
    cfg.menu_scale = 1.0
    cfg.text_scale = 1.0
    cfg.utc_offset = 3

    for _, b in ipairs(BUILTIN) do
        enabled[b.id] = true
        hidden[b.id] = false
    end

    for i = #customs, 1, -1 do
        customs[i] = nil
    end

    for k in pairs(over) do
        over[k] = nil
    end
    for k in pairs(folders) do
        folders[k] = nil
    end
    for i = #pages, 1, -1 do
        pages[i] = nil
    end
    for i = #btabs, 1, -1 do
        btabs[i] = nil
    end

    save_config()
    ui_load_cfg()
    ipc_send('*', 'reload')
    toast(T('Everything was reset', 'Всё сброшено'))
end

local function copy_file(src, dst)
    local f = io.open(src, 'rb')
    if f == nil then
        return false
    end

    local data = f:read('*a')
    f:close()

    local o = io.open(dst, 'wb')
    if o == nil then
        return false
    end

    o:write(data)
    o:close()
    return true
end

local function copy_tree(src, dst)
    if not doesDirectoryExist(dst) then
        createDirectory(dst)
    end

    local ok = true

    for _, name in ipairs(all_names(src)) do
        local s_path, d_path = src .. '/' .. name, dst .. '/' .. name

        if doesDirectoryExist(s_path) then
            if not copy_tree(s_path, d_path) then
                ok = false
            end
        elseif not copy_file(s_path, d_path) then
            ok = false
        end
    end

    return ok
end

-- «Загрузить»: загрузчик (если умеет) -> иначе копия в папку neoMloader; запись попадает в список
local function load_script(item)
    local dir = cur_dir()
    local info = file_cache[item.key] or inspect_script(item.path) or { cmds = {} }

    for _, c in ipairs(customs) do
        if item_name_key(c.path or '') == item.key then
            toast(T('Already in the list', 'Уже в списке'))
            return
        end
    end

    local same = (norm_path(dir) == norm_path(SCRIPTS_DIR))
    local path = item.path
    local running = false

    for _, c in ipairs(info.cmds) do
        if cmd_defined(c) then
            running = true
        end
    end

    local note

    if running then
        note = T('Already running: added to the list', 'Уже запущен: добавлен в список')
    else
        local loaded = false

        if loader_available() and script.load ~= nil then
            local ok, r = pcall(script.load, item.root)
            loaded = ok and r ~= nil and r ~= false
        end

        if loaded then
            note = T('Script loaded', 'Скрипт загружен')
        elseif same then
            note = T('Added. It is in the neoMloader folder: restart scripts to load it',
                'Добавлен. Он в папке neoMloader: перезапусти скрипты, чтобы он загрузился')
        else
            local dst_root = SCRIPTS_DIR .. '/' .. item.file
            local main_name = item.path:match('([^/\\]+)$')
            local dst_path = (item.kind == 'dir') and (dst_root .. '/' .. main_name) or dst_root

            if file_exists(dst_root) or doesDirectoryExist(dst_root) then
                path = dst_path
                note = T('Already in the neoMloader folder: restart scripts',
                    'Уже в папке neoMloader: перезапусти скрипты')
            else
                local ok
                if item.kind == 'dir' then
                    ok = copy_tree(item.root, dst_root)
                else
                    ok = copy_file(item.path, dst_root)
                end

                if not ok then
                    toast(T('Could not copy', 'Не удалось скопировать'))
                    return
                end

                path = dst_path
                note = T('Copied to the neoMloader folder: restart scripts to load it',
                    'Скопирован в папку neoMloader: перезапусти скрипты, чтобы он загрузился')
            end
        end
    end

    local name = info.name or (item.file:gsub('%.[Ll][Uu][Aa][Cc]?$', ''))
    local cmd = pick_command(info.cmds)

    customs[#customs + 1] = {
        id = 'c' .. tostring(os.time()) .. '_' .. tostring(#customs + 1),
        name = name,
        cmd = cmd and ('/' .. cmd) or '',
        path = path,
        ver = info.ver or '-',
        cmds = info.cmds
    }

    save_config()
    refresh_status()
    rescan_files()
    ui.view = 'list'
    toast(note)
end

---------------------------------------------------------------------
-- версии, обновления и откат
---------------------------------------------------------------------
-- Правило: Script.lua - базовая версия (0), Script_0.0.4.lua - версия 0.0.4.
-- Если в папке neoMloader лежит файл с более высокой версией, старые версии
-- уходят в архив (config/HubCore.versions), остаётся только новейшая.

local VERS_DIR = CONFIG_DIR .. '/HubCore.versions'
local updates = {}
local archive = {}

local function parse_ver(str)
    local t = {}
    for n in tostring(str or ''):gmatch('%d+') do
        t[#t + 1] = tonumber(n)
    end
    return t
end

local function cmp_ver(a, b)
    local ta, tb = parse_ver(a), parse_ver(b)

    for i = 1, math.max(#ta, #tb) do
        local x, y = ta[i] or 0, tb[i] or 0
        if x > y then
            return 1
        elseif x < y then
            return -1
        end
    end

    return 0
end

local function ver_text(v)
    if v == nil or v == '0' then
        return 'base'
    end

    return v
end

-- имя файла -> ключ группы, красивое имя, версия из имени (или nil)
local function split_name(fname)
    local base = (fname:gsub('%.[Ll][Uu][Aa][Cc]?$', ''))
    local ver = nil

    local stem, v = base:match('^(.-)[_%s%-]+[vV]?(%d+%.%d+[%.%d]*)$')
    if stem ~= nil and stem ~= '' then
        base, ver = stem, v
    end

    local key = (base:lower():gsub('[%s_%-]+', ''))
    return key, base, ver
end

local function scan_groups(dir)
    local groups = {}
    local _, files = list_dir(dir, true)

    for _, f in ipairs(files) do
        if f ~= nil then
            local key, base, v = split_name(f)
            local g = groups[key]

            if g == nil then
                g = { key = key, name = (base:gsub('_', ' ')), files = {} }
                groups[key] = g
            end

            g.files[#g.files + 1] = { file = f, ver = v or '0' }
        end
    end

    for _, g in pairs(groups) do
        table.sort(g.files, function(x, y)
            local c = cmp_ver(x.ver, y.ver)
            if c ~= 0 then
                return c > 0
            end
            return x.file < y.file
        end)
    end

    return groups
end

function scan_updates()
    updates = {}

    for _, g in pairs(scan_groups(SCRIPTS_DIR)) do
        local newest = g.files[1]
        local olds = {}

        for i = 2, #g.files do
            if cmp_ver(newest.ver, g.files[i].ver) > 0 then
                olds[#olds + 1] = g.files[i]
            end
        end

        if #olds > 0 then
            updates[#updates + 1] = { key = g.key, name = g.name, newest = newest, olds = olds }
        end
    end

    table.sort(updates, function(x, y)
        return x.name < y.name
    end)

    return #updates
end

local function archive_file(fname)
    if not doesDirectoryExist(VERS_DIR) then
        createDirectory(VERS_DIR)
    end

    local src = SCRIPTS_DIR .. '/' .. fname
    local dst = VERS_DIR .. '/' .. fname .. '.bak'

    if not copy_file(src, dst) then
        return false
    end

    local ok = os.remove(src)
    return ok ~= nil and ok ~= false
end

-- записи хаба переезжают на новый файл группы
local function relink_customs(key, new_path, new_ver)
    for _, c in ipairs(customs) do
        local fname = (c.path or ''):match('([^/\\]+)$')
        if fname ~= nil and (split_name(fname)) == key then
            c.path = new_path
            if new_ver ~= nil and new_ver ~= '0' then
                c.ver = new_ver
            end
        end
    end
end

local function apply_update(u)
    local moved, failed = 0, 0

    for _, o in ipairs(u.olds) do
        if archive_file(o.file) then
            moved = moved + 1
        else
            failed = failed + 1
        end
    end

    relink_customs(u.key, SCRIPTS_DIR .. '/' .. u.newest.file, u.newest.ver)
    return moved, failed
end

local function apply_all_updates()
    local moved, failed, count = 0, 0, #updates

    for _, u in ipairs(updates) do
        local m, f = apply_update(u)
        moved = moved + m
        failed = failed + f
    end

    save_config()
    scan_updates()
    scan_archive()
    rescan_files()
    refresh_status()
    return moved, failed, count
end

function check_updates(manual)
    local n = scan_updates()

    if n == 0 then
        if manual then
            toast(T('All scripts are up to date', 'Все скрипты актуальны'))
        end
        return 0
    end

    if cfg.auto_update then
        local moved, failed = apply_all_updates()

        if moved > 0 then
            toast(string.format(T('Updated: %d. Restart scripts to apply', 'Обновлено: %d. Перезапусти скрипты'), n))
        elseif failed > 0 then
            toast(T('Update failed: cannot move old files', 'Не удалось обновить: нельзя убрать старые файлы'))
        end
    elseif manual then
        toast(string.format(T('Updates available: %d', 'Доступно обновлений: %d'), n))
    end

    return n
end

function scan_archive()
    archive = {}

    if not doesDirectoryExist(VERS_DIR) then
        return 0
    end

    for _, name in ipairs(all_names(VERS_DIR)) do
        local orig = name:match('^(.*)%.bak$')

        if orig ~= nil and is_script_name(orig, true) then
            local key, base, v = split_name(orig)
            archive[#archive + 1] = { file = orig, bak = name, key = key, name = (base:gsub('_', ' ')), ver = v or '0' }
        end
    end

    table.sort(archive, function(x, y)
        if x.name ~= y.name then
            return x.name < y.name
        end
        return cmp_ver(x.ver, y.ver) > 0
    end)

    return #archive
end

-- откат: текущие версии группы уходят в архив, выбранная возвращается в папку
local function rollback_to(item)
    local _, files = list_dir(SCRIPTS_DIR, true)

    for _, f in ipairs(files) do
        if (split_name(f)) == item.key and f ~= item.file then
            archive_file(f)
        end
    end

    local src = VERS_DIR .. '/' .. item.bak
    local dst = SCRIPTS_DIR .. '/' .. item.file

    if not copy_file(src, dst) then
        toast(T('Rollback failed', 'Не удалось откатить'))
        return false
    end

    os.remove(src)
    relink_customs(item.key, dst, item.ver)
    save_config()
    scan_updates()
    scan_archive()
    rescan_files()
    refresh_status()

    toast(string.format(T('Rolled back to %s %s: restart scripts', 'Откат на %s %s: перезапусти скрипты'),
        item.name, ver_text(item.ver)))
    return true
end

---------------------------------------------------------------------
-- настройки: экспорт, импорт, сброс
---------------------------------------------------------------------

local BACKUP_DIR = CONFIG_DIR .. '/HubCore.backup'

local function export_settings()
    if not doesDirectoryExist(BACKUP_DIR) then
        createDirectory(BACKUP_DIR)
    end

    save_config()

    local n = 0
    for _, name in ipairs(all_names(CONFIG_DIR)) do
        if name:lower():match('%.ini$') then
            if copy_file(CONFIG_DIR .. '/' .. name, BACKUP_DIR .. '/' .. name) then
                n = n + 1
            end
        end
    end

    toast(string.format(T('Exported files: %d', 'Экспортировано файлов: %d'), n))
end

local function import_settings()
    local n = 0

    if doesDirectoryExist(BACKUP_DIR) then
        for _, name in ipairs(all_names(BACKUP_DIR)) do
            if name:lower():match('%.ini$') then
                if copy_file(BACKUP_DIR .. '/' .. name, CONFIG_DIR .. '/' .. name) then
                    n = n + 1
                end
            end
        end
    end

    if n == 0 then
        toast(T('No exported settings found', 'Экспортированных настроек не найдено'))
        return
    end

    load_config()
    sync_theme()
    ui_load_cfg()
    refresh_status()
    file_cache = {}
    rescan_files()
    ipc_send('*', 'reload')
    toast(string.format(T('Imported files: %d', 'Импортировано файлов: %d'), n))
end

local function reset_settings()
    cfg.lang = 'ru'
    cfg.theme = 'dark'
    cfg.accent = 1
    cfg.menu_scale = 1.0
    cfg.text_scale = 1.0
    cfg.utc_offset = 3
    cfg.scripts_dir = ''
    cfg.profile = ''
    cfg.auto_update = true

    save_config()
    ui_load_cfg()
    file_cache = {}
    rescan_files()
    toast(T('Settings reset', 'Настройки сброшены'))
end

local function set_theme(name)
    cfg.theme = name
    sync_theme()
    save_config()
end

local function add_manual()
    local web = (ui.add_kind == 'web')
    local name = (trim(ffi.string(ui.name)):gsub('|', '/'))
    local cmd = (trim(ffi.string(ui.cmd)):gsub('|', '/'))
    local url = nil

    if web then
        url = canon_tabs((trim(ffi.string(ui.url)):gsub('|', '%%7C')))
        if url == '' then
            toast(T('Enter a link', 'Введи ссылку'))
            return
        end

        if name == '' then
            name = url_host(parse_tabs(url)[1].url)
        end

        cmd = ''
    else
        if name == '' then
            toast(T('Enter a name', 'Введи название'))
            return
        end

        if cmd ~= '' and cmd:sub(1, 1) ~= '/' then
            cmd = '/' .. cmd
        end
    end

    customs[#customs + 1] = {
        id = 'c' .. tostring(os.time()) .. '_' .. tostring(#customs + 1),
        name = name, cmd = cmd, path = '', ver = '-', cmds = {},
        icon = ui.aicon or 'file', color = ui.acolor or 1, url = url
    }

    save_config()
    refresh_status()

    ffi.copy(ui.name, '')
    ffi.copy(ui.cmd, '')
    ffi.copy(ui.url, '')
    ui.aicon = 'file'
    ui.view = 'list'
    toast(web and T('Website added', 'Сайт добавлен') or T('Script added', 'Скрипт добавлен'))
end

local function start_edit(e)
    ui.edit_id = e.id
    ui.view = 'edit'
    ffi.copy(ui.ename, (e.name or ''):sub(1, 60))
    ffi.copy(ui.ecmd, (e.cmd or ''):sub(1, 60))
    ffi.copy(ui.eurl, (e.url or ''):sub(1, 690))
end

local function save_edit(e)
    if e.builtin then
        return
    end

    local name = (trim(ffi.string(ui.ename)):gsub('|', '/'))
    local cmd = (trim(ffi.string(ui.ecmd)):gsub('|', '/'))

    if name == '' then
        toast(T('Enter a name', 'Введи название'))
        return
    end

    if cmd ~= '' and cmd:sub(1, 1) ~= '/' then
        cmd = '/' .. cmd
    end

    e.ref.name = name
    e.ref.cmd = cmd
    save_config()
    refresh_status()
    toast(T('Saved', 'Сохранено'))
end

local function delete_entry(e)
    if e.builtin then
        hidden[e.id] = true
    else
        for i = #customs, 1, -1 do
            if customs[i].id == e.id then
                table.remove(customs, i)
            end
        end
    end

    save_config()
    rescan_files()
    ui.view = 'list'
    toast(T('Removed from the list', 'Убрано из списка'))
end

---------------------------------------------------------------------
-- ПЛАНШЕТ (v2.0): оболочка, обои, эффекты, приложения
--
--  Главный экран: часы и виджеты слева, иконки приложений справа, док снизу.
--  Каждый скрипт - приложение со своей иконкой. Нажатие открывает страницу
--  приложения (или сразу меню скрипта, если включён «Быстрый запуск»).
--  Долгое нажатие на иконку - быстрое меню (док, изменить, убрать).
--  Системные приложения: Скрипты, Добавить, Обои, Обновления, Настройки, О хабе.
--  Нижняя панель: назад / домой / недавние.
---------------------------------------------------------------------

local UI = {}
local DW, DH = 1000.0, 620.0 -- размер макета планшета (единицы макета)

UI.CORNER = 30.0
UI.BEZEL = 16.0 -- толщина рамки в стиле iPad (единицы макета): 4 металл + 12 чёрная
UI.WALL_DIR = CONFIG_DIR .. '/HubCore.wall'
UI.ICON_DIR = CONFIG_DIR .. '/HubCore.icons'

-- цвета плиток приложений
UI.TILE = {
    { 0.49, 0.33, 0.88 }, { 0.93, 0.40, 0.62 }, { 0.96, 0.55, 0.20 }, { 0.25, 0.72, 0.45 },
    { 0.28, 0.52, 0.92 }, { 0.16, 0.70, 0.72 }, { 0.88, 0.30, 0.32 }, { 0.30, 0.32, 0.42 }
}

-- иконки, которые можно выбрать для своего скрипта
UI.ICONS = {
    'file', 'bolt', 'chat', 'bag', 'clock', 'loop', 'gear', 'grid', 'star',
    'bug', 'brush', 'palette', 'person', 'home', 'doc', 'folder', 'search', 'bell'
}

-- системные приложения
UI.SYS = {
    { id = 'sys_scripts', icon = 'grid', color = 1, en = 'Scripts', ru = 'Скрипты' },
    { id = 'sys_add', icon = 'plus', color = 4, en = 'Add script', ru = 'Добавить' },
    { id = 'sys_wall', icon = 'image', color = 2, en = 'Wallpapers', ru = 'Обои' },
    { id = 'sys_import', icon = 'folder', color = 3, en = 'Import images', ru = 'Импорт картинок' },
    { id = 'sys_updates', icon = 'refresh', color = 5, en = 'Updates', ru = 'Обновления' },
    { id = 'sys_settings', icon = 'gear', color = 8, en = 'Settings', ru = 'Настройки' },
    { id = 'sys_about', icon = 'info', color = 6, en = 'About', ru = 'О хабе' },
    { id = 'sys_browser', icon = 'search', color = 2, en = 'Browser', ru = 'Браузер' },
    { id = 'sys_calc', icon = 'grid', color = 7, en = 'Calculator', ru = 'Калькулятор' }
}

-- обои: три цвета сверху вниз, свечение, эффект по умолчанию
UI.WALLS = {
    { id = 'sakura', en = 'Sakura', ru = 'Сакура', fx = 'petals',
        c = { { 0.30, 0.14, 0.33 }, { 0.55, 0.27, 0.50 }, { 0.18, 0.08, 0.22 } }, glow = { 0.98, 0.60, 0.78 } },
    { id = 'space', en = 'Space', ru = 'Космос', fx = 'stars',
        c = { { 0.02, 0.03, 0.09 }, { 0.09, 0.06, 0.24 }, { 0.02, 0.02, 0.07 } }, glow = { 0.45, 0.35, 0.95 } },
    { id = 'sunset', en = 'Sunset', ru = 'Закат', fx = 'none',
        c = { { 0.17, 0.10, 0.30 }, { 0.72, 0.28, 0.36 }, { 0.97, 0.62, 0.30 } }, glow = { 1.00, 0.75, 0.40 } },
    { id = 'rain', en = 'Rain', ru = 'Дождь', fx = 'rain',
        c = { { 0.05, 0.08, 0.13 }, { 0.10, 0.16, 0.24 }, { 0.03, 0.05, 0.09 } }, glow = { 0.40, 0.60, 0.90 } },
    { id = 'winter', en = 'Winter', ru = 'Зима', fx = 'snow',
        c = { { 0.08, 0.14, 0.27 }, { 0.20, 0.34, 0.52 }, { 0.62, 0.74, 0.88 } }, glow = { 0.80, 0.90, 1.00 } },
    { id = 'halloween', en = 'Halloween', ru = 'Хэллоуин', fx = 'embers',
        c = { { 0.09, 0.04, 0.13 }, { 0.32, 0.11, 0.12 }, { 0.88, 0.40, 0.10 } }, glow = { 1.00, 0.50, 0.15 } },
    { id = 'neon', en = 'Neon', ru = 'Неон', fx = 'none',
        c = { { 0.03, 0.04, 0.11 }, { 0.16, 0.07, 0.30 }, { 0.02, 0.20, 0.26 } }, glow = { 0.20, 0.90, 0.85 } },
    { id = 'forest', en = 'Forest', ru = 'Лес', fx = 'none',
        c = { { 0.04, 0.12, 0.10 }, { 0.10, 0.28, 0.20 }, { 0.03, 0.08, 0.07 } }, glow = { 0.40, 0.90, 0.55 } }
}

UI.FX_KINDS = {
    { 'auto', 'Auto', 'Авто' }, { 'snow', 'Snow', 'Снег' }, { 'petals', 'Petals', 'Лепестки' },
    { 'rain', 'Rain', 'Дождь' }, { 'stars', 'Stars', 'Звёзды' }, { 'embers', 'Embers', 'Искры' },
    { 'none', 'None', 'Нет' }
}
UI.FXN = { snow = 70, petals = 26, rain = 90, stars = 70, embers = 40 }

UI.W = V4(0.97, 0.96, 0.99, 1.0)  -- текст прямо на обоях
UI.WD = V4(0.80, 0.82, 0.90, 1.0) -- приглушённый текст на обоях

UI.WD_RU = { 'Воскресенье', 'Понедельник', 'Вторник', 'Среда', 'Четверг', 'Пятница', 'Суббота' }
UI.WD_EN = { 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday' }
UI.WS_RU = { 'вс', 'пн', 'вт', 'ср', 'чт', 'пт', 'сб' }
UI.WS_EN = { 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat' }
UI.MO_RU = { 'января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря' }
UI.MO_EN = { 'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December' }

UI.CHANGELOG = {
    {
        'v2.6',
        { 'Видео в браузере: масштаб страницы больше не применяется на YouTube и других видеосайтах (ломал плеер)',
            'Кнопка «Плеер» для роликов YouTube, ссылки YouTube открываются в приложении YouTube',
            'Команда /hubvideo: проверка видео в WebView (кодеки, куки, отрисовка) и отчёт в config/HubCore.video.log',
            'Чистая сборка для открытого релиза: список встроенных скриптов пуст' },
        { 'Browser video: page zoom is no longer applied on YouTube and other video sites (it broke the player)',
            'Player button for YouTube videos, YouTube links open in the YouTube app',
            '/hubvideo command: WebView video check (codecs, cookies, rendering) with a report in config/HubCore.video.log',
            'Clean build for the public release: the built-in scripts list is empty' }
    },
    {
        'v2.5',
        { 'Страницы рабочего стола: следующая открывается, когда предыдущая заполнена, или перетащи иконку к правому краю', 'Перетаскивание иконок и папки (иконка на иконку)',
            'Анимации в стиле iOS: раскрытие приложений, листание, покачивание иконок', 'Браузер с вкладками и адресной строкой', 'Калькулятор' },
        { 'Home screen pages: the next one opens when the previous is full, or drag an icon to the right edge', 'Drag and drop icons and folders (icon onto icon)',
            'iOS-style animations: app open/close, page slide, wobbling icons', 'Browser with tabs and an address bar', 'Calculator' }
    },
    {
        'v2.4',
        { 'Редактирование любых приложений: встроенных и системных (название, иконка, цвет)', 'Кнопка «Сбросить» возвращает стандартный вид' },
        { 'Edit any app, built-in and system ones (name, icon, color)', 'A Reset button restores the default look' }
    },
    {
        'v2.3',
        { 'Рамка планшета в стиле iPad: чёрный ободок, металлический кант, кнопки на корпусе' },
        { 'iPad-style tablet bezel: black frame, metal edge, side buttons' }
    },
    {
        'v2.2',
        { 'Встроенный браузер: сайт открывается прямо в планшете (библиотека webviews)', 'Вкладки, назад, масштаб, обновить, кнопка Chrome' },
        { 'Built-in browser: sites open right inside the tablet (webviews library)', 'Tabs, back, zoom, reload, Chrome button' }
    },
    {
        'v2.1',
        { 'Свои картинки как иконки приложений (выбор при добавлении и изменении)', 'Приложения-сайты: открывают ссылку в Chrome прямо с планшета',
            'Импорт картинок с телефона в обои и иконки', 'Настройка затемнения обоев' },
        { 'Your images as app icons (pick when adding or editing)', 'Website apps: open a link in Chrome right from the tablet',
            'Import images from the phone for wallpapers and icons', 'Wallpaper dimming setting' }
    },
    {
        'v2.0',
        { 'Новый интерфейс: планшет с иконками, виджетами, доком и нижней панелью', 'Каждый скрипт - приложение со своей иконкой и цветом',
            'Обои (8 пресетов и свои картинки) и эффекты: снег, лепестки, дождь, звёзды, искры',
            'Недавние, быстрое меню по долгому нажатию, поиск, порядок иконок',
            'Добавление, настройки, обновления и версии хаба - отдельные приложения' },
        { 'New interface: tablet with icons, widgets, dock and a bottom bar', 'Every script is an app with its own icon and color',
            'Wallpapers (8 presets and your own images) and effects: snow, petals, rain, stars, embers',
            'Recents, long-press quick menu, search, icon order',
            'Adding, settings, updates and hub versions are separate apps' }
    },
    {
        'v1.4',
        { 'Автообновление: версия выше в папке neoMloader заменяет старую', 'Откат обновления',
            'Поиск всех скриптов: папки-скрипты и .luac', 'Темы: тёмная, светлая, кастомная', 'Экспорт и импорт настроек' },
        { 'Auto-update: a higher version in the neoMloader folder replaces the old one', 'Update rollback',
            'Finds all scripts: folder scripts and .luac', 'Themes: dark, light, custom', 'Settings export and import' }
    },
    {
        'v1.3',
        { 'Выбор папки скриптов и загрузка из неё', 'Копирование скриптов в папку neoMloader' },
        { 'Choose a scripts folder and load from it', 'Scripts are copied to the neoMloader folder' }
    }
}

UI.sl_state = {}
UI.tex = {}
UI.wfiles = {}
UI.ifiles = {}
UI.lock = false
UI.rw = 600.0
UI.apps = {}
UI.amap = {}

---------------------------------------------------------------------
-- состояние планшета (добавляется к таблице ui)
---------------------------------------------------------------------

ui.page = 'home'
ui.stack = {}
ui.add_kind = 'script'
ui.url = imgui.new.char[700]()
ui.eurl = imgui.new.char[700]()
ui.aicon = 'file'
ui.acolor = 1
ui.imp_target = 'wall'
ui.ibpath = imgui.new.char[256]()
ui.jig = false
ui.dr = nil
ui.fo = nil
ui.fo_t = 0
ui.fren = false
ui.fname = imgui.new.char[64]()
ui.slide = 0.0
ui.spg = 1
ui.icon_pos = {}
ui.nid = 0
ui.pg = 1
ui.q = imgui.new.char[64]()
ui.edit = false
ui.eicon = 'file'
ui.ecolor = 1
ui.menu = nil
ui.menu_fired = false
ui.hold_id = nil
ui.hold_t = 0
ui.moved = false
ui.press = { x = 0, y = 0 }
ui.swipe = false
ui.sc_id = nil
ui.sc_y0 = 0
ui.slider_busy = false
ui.fx_off = false
ui.fx_list = {}
ui.fx_kind_cur = nil
ui.fx_dens = nil
ui.fx_last = nil
ui.fps_sum = 0
ui.fps_n = 0

math.randomseed(os.time())

---------------------------------------------------------------------
-- цвета и текст
---------------------------------------------------------------------

function UI.c32(r, g, b, a)
    return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(r, g, b, a or 1.0))
end

-- V4 -> u32 с множителем прозрачности
function UI.cv(v, a)
    return imgui.ColorConvertFloat4ToU32(imgui.ImVec4(v.x, v.y, v.z, v.w * (a or 1.0)))
end

-- палитра панелей: в светлой теме панели светлые, текст тёмный
function UI.pal()
    local a = acc()

    if cfg.theme == 'light' then
        return {
            fill = V4(1.0, 1.0, 1.0, 0.60), fill2 = V4(1.0, 1.0, 1.0, 0.80), edge = V4(0.0, 0.0, 0.0, 0.14),
            txt = V4(0.09, 0.09, 0.15, 1.0), dim = V4(0.32, 0.34, 0.44, 1.0), acc = a
        }
    end

    return {
        fill = V4(0.05, 0.04, 0.10, 0.60), fill2 = V4(0.05, 0.04, 0.10, 0.82), edge = V4(1.0, 1.0, 1.0, 0.10),
        txt = V4(0.96, 0.95, 0.98, 1.0), dim = V4(0.66, 0.68, 0.76, 1.0), acc = a
    }
end

function UI.px(size)
    return size * cur_u * cfg.text_scale
end

function UI.tw(s, size)
    return imgui.CalcTextSize(s).x * (UI.px(size) / imgui.GetFontSize())
end

-- y - верх строки
function UI.text(dl, size, x, y, col, s, a)
    dl:AddTextFontPtr(imgui.GetFont(), UI.px(size), V2(x, y), UI.cv(col, a), s)
end

function UI.textm(dl, size, x, cy, col, s, a)
    UI.text(dl, size, x, cy - UI.px(size) * 0.5, col, s, a)
end

function UI.textc(dl, size, cx, cy, col, s, a)
    UI.textm(dl, size, cx - UI.tw(s, size) * 0.5, cy, col, s, a)
end

function UI.textr(dl, size, rx, cy, col, s, a)
    UI.textm(dl, size, rx - UI.tw(s, size), cy, col, s, a)
end

function UI.chars(s)
    local t = {}
    for c in tostring(s):gmatch('[\1-\127\194-\244][\128-\191]*') do
        t[#t + 1] = c
    end
    return t
end

-- обрезка строки по ширине (с учётом UTF-8)
function UI.fit(s, size, maxw)
    s = tostring(s or '')
    if UI.tw(s, size) <= maxw then
        return s
    end

    local ch = UI.chars(s)
    while #ch > 1 do
        ch[#ch] = nil
        local cand = table.concat(ch) .. '..'
        if UI.tw(cand, size) <= maxw then
            return cand
        end
    end

    return '..'
end

-- перенос по словам
function UI.wrap(s, size, maxw)
    local lines = {}
    local cur = ''

    for word in tostring(s or ''):gmatch('%S+') do
        local cand = (cur == '') and word or (cur .. ' ' .. word)
        if cur == '' or UI.tw(cand, size) <= maxw then
            cur = cand
        else
            lines[#lines + 1] = cur
            cur = word
        end
    end

    if cur ~= '' then
        lines[#lines + 1] = cur
    end

    return lines
end

-- нижний регистр с кириллицей
function UI.lower(s)
    s = tostring(s or ''):lower()
    s = s:gsub('\208([\144-\159])', function(c)
        return '\208' .. string.char(c:byte() + 32)
    end)
    s = s:gsub('\208([\160-\175])', function(c)
        return '\209' .. string.char(c:byte() - 32)
    end)
    return s
end

function UI.now()
    return os.date('!*t', os.time() + math.floor(cfg.utc_offset * 3600))
end

function UI.ru()
    return cfg.lang == 'ru' and font_ok
end

---------------------------------------------------------------------
-- базовые элементы
---------------------------------------------------------------------

-- кнопка-невидимка: учитывает «перетаскивание» (чтобы прокрутка не нажимала) и блокировку
function UI.btn(id, w, h, force)
    if UI.lock and not force then
        imgui.Dummy(V2(w, h))
        return false
    end

    local r = imgui.InvisibleButton(id, V2(w, h))
    if r and (ui.moved or (ui.menu_fired and not force)) then
        r = false
    end

    return r
end

function UI.pill(id, label, w, h, border, fill, tcol, rounding, icon, thick)
    if UI.lock then
        imgui.Dummy(V2(w, h))
        return false
    end

    local r = pill(id, label, w, h, border, fill, tcol, rounding, icon, thick)
    if r and ui.moved then
        r = false
    end

    return r
end

-- kind: primary | ok | danger | ghost
function UI.button(id, label, x, y, w, h, kind, icon)
    local a = UI.P.acc
    local border, fill, tcol = V4(1.0, 1.0, 1.0, 0.24), V4(0.10, 0.09, 0.16, 0.82), V4(0.96, 0.95, 0.98, 1.0)

    if kind == 'primary' then
        border = a
        fill = V4(a.x * 0.35 + 0.04, a.y * 0.35 + 0.04, a.z * 0.35 + 0.06, 0.94)
    elseif kind == 'ok' then
        border, fill, tcol = GRN, V4(0.07, 0.20, 0.12, 0.94), GRN
    elseif kind == 'danger' then
        border, fill, tcol = RED, V4(0.22, 0.08, 0.10, 0.94), RED
    end

    imgui.SetCursorScreenPos(V2(x, y))
    return UI.pill(id, label, w, h, border, fill, tcol, h * 0.5, icon, math.max(1.5, 2.0 * cur_u))
end

function UI.glass(dl, x1, y1, x2, y2, round, strong)
    local P = UI.P
    dl:AddRectFilled(V2(x1, y1), V2(x2, y2), UI.cv(strong and P.fill2 or P.fill), round)
    outline(dl, V2(x1, y1), V2(x2, y2), P.edge, round, math.max(1.0, 1.2 * cur_u))
end

function UI.chip(dl, x, y, h, label, size, tcol, a)
    local w = UI.tw(label, size) + h * 0.9
    dl:AddRectFilled(V2(x, y), V2(x + w, y + h), UI.c32(0.0, 0.0, 0.0, 0.34 * (a or 1.0)), h * 0.5)
    outline(dl, V2(x, y), V2(x + w, y + h), V4(1.0, 1.0, 1.0, 0.14 * (a or 1.0)), h * 0.5, math.max(1.0, 1.2 * cur_u))
    UI.textc(dl, size, x + w * 0.5, y + h * 0.5, tcol or UI.WD, label, a)
    return w
end

-- плитка приложения; cx, cy - центр, s - размер в пикселях
function UI.tile(dl, cx, cy, s, icon, ci, alpha, pressed, badge)
    local c = UI.TILE[ci] or UI.TILE[1]
    local k = pressed and 0.92 or 1.0
    local a = alpha or 1.0
    local hs = s * 0.5 * k
    local x1, y1, x2, y2 = cx - hs, cy - hs, cx + hs, cy + hs
    local r = s * 0.27 * k

    -- своя картинка: icon = 'img:имя_файла.png' из папки HubCore.icons
    local img = nil
    if type(icon) == 'string' and icon:sub(1, 4) == 'img:' then
        img = UI.get_tex(UI.ICON_DIR .. '/' .. icon:sub(5))
        if img == nil then
            icon = 'file'
        end
    end

    dl:AddRectFilled(V2(x1, y1 + s * 0.05), V2(x2, y2 + s * 0.05), UI.c32(0.0, 0.0, 0.0, 0.26 * a), r)
    dl:AddRectFilled(V2(x1, y1), V2(x2, y2), UI.c32(c[1], c[2], c[3], a), r)

    if img ~= nil then
        local uv0, uv1 = UI.cover(img, 1.0, 1.0)
        local col = UI.c32(1.0, 1.0, 1.0, a)
        local ok = pcall(function()
            dl:AddImageRounded(img.tex, V2(x1, y1), V2(x2, y2), uv0, uv1, col, r, 15)
        end)

        if not ok then
            pcall(function()
                dl:AddImage(img.tex, V2(x1, y1), V2(x2, y2), uv0, uv1, col)
            end)
        end

        outline(dl, V2(x1, y1), V2(x2, y2), V4(1.0, 1.0, 1.0, 0.22 * a), r, math.max(1.0, 1.3 * cur_u))
    else
        dl:AddRectFilled(V2(x1 + s * 0.05, y1 + s * 0.05), V2(x2 - s * 0.05, y1 + s * 0.46), UI.c32(1.0, 1.0, 1.0, 0.13 * a), r * 0.8)
        dl:AddRectFilled(V2(x1 + s * 0.05, y1 + s * 0.58), V2(x2 - s * 0.05, y2 - s * 0.05), UI.c32(0.0, 0.0, 0.0, 0.10 * a), r * 0.8)
        outline(dl, V2(x1, y1), V2(x2, y2), V4(1.0, 1.0, 1.0, 0.22 * a), r, math.max(1.0, 1.3 * cur_u))

        draw_icon(dl, icon or 'file', cx, cy, s * 0.26 * k, V4(1.0, 1.0, 1.0, 0.96 * a))
    end

    if badge ~= nil then
        local bx, by = x2 - s * 0.07, y1 + s * 0.07
        dl:AddCircleFilled(V2(bx, by), s * 0.14, UI.c32(0.0, 0.0, 0.0, 0.55 * a), 16)
        dl:AddCircleFilled(V2(bx, by), s * 0.095, UI.cv(badge, a), 16)
    end
end

function UI.slider(id, x, y, w, h, value, vmin, vmax)
    local dl = imgui.GetWindowDrawList()
    local P = UI.P

    imgui.SetCursorScreenPos(V2(x - h, y - h * 1.8))
    imgui.InvisibleButton(id, V2(w + 2.0 * h, h * 3.6))

    local active = imgui.IsItemActive()
    if active then
        ui.slider_busy = true
        local mp = imgui.GetMousePos()
        value = vmin + clamp((mp.x - x) / w, 0.0, 1.0) * (vmax - vmin)
    end

    local released = (UI.sl_state[id] == true) and not active
    UI.sl_state[id] = active

    local t = clamp((value - vmin) / (vmax - vmin), 0.0, 1.0)
    dl:AddRectFilled(V2(x, y - h * 0.5), V2(x + w, y + h * 0.5), UI.c32(0.5, 0.5, 0.6, 0.30), h * 0.5)
    dl:AddRectFilled(V2(x, y - h * 0.5), V2(x + w * t, y + h * 0.5), UI.cv(P.acc), h * 0.5)
    dl:AddCircleFilled(V2(x + w * t, y), h * 1.5, UI.cv(P.acc), 24)

    return value, active, released
end

function UI.switch(id, x, cy, on)
    local dl = imgui.GetWindowDrawList()
    local tw, th = 60.0 * cur_u, 32.0 * cur_u

    imgui.SetCursorScreenPos(V2(x, cy - th * 0.5))
    local clicked = UI.btn(id, tw, th)

    local bg = on and UI.c32(0.15, 0.55, 0.32, 1.0) or UI.c32(0.38, 0.38, 0.46, 1.0)
    dl:AddRectFilled(V2(x, cy - th * 0.5), V2(x + tw, cy + th * 0.5), bg, th * 0.5)
    dl:AddCircleFilled(V2(on and (x + tw - th * 0.5) or (x + th * 0.5), cy), th * 0.38, UI.c32(0.97, 0.97, 0.98, 1.0), 24)

    return clicked
end

-- переключатель из нескольких вариантов; opts = { {key, label}, ... }; возвращает выбранный ключ
function UI.seg(id, x, y, w, h, opts, cur)
    local dl = imgui.GetWindowDrawList()
    local P = UI.P
    local n = #opts
    local ow = w / n
    local pad = 3.0 * cur_u
    local chosen = nil

    UI.glass(dl, x, y, x + w, y + h, h * 0.5, false)

    for i, op in ipairs(opts) do
        local ox = x + (i - 1) * ow
        imgui.SetCursorScreenPos(V2(ox, y))

        if UI.btn(id .. i, ow, h) then
            chosen = op[1]
        end

        local on = (op[1] == cur)
        if on then
            dl:AddRectFilled(V2(ox + pad, y + pad), V2(ox + ow - pad, y + h - pad), UI.cv(P.acc), h * 0.5 - pad)
        end

        UI.textc(dl, 17, ox + ow * 0.5, y + h * 0.5, on and UI.W or P.txt, UI.fit(op[2], 17, ow - 10.0 * cur_u))
    end

    return chosen
end

-- поле ввода внутри стеклянной плашки
function UI.input(id, buf, x, y, w, h)
    local dl = imgui.GetWindowDrawList()
    local u = cur_u

    UI.glass(dl, x, y, x + w, y + h, h * 0.5, false)
    imgui.SetCursorScreenPos(V2(x + 20.0 * u, y))

    imgui.PushStyleColor(imgui.Col.FrameBg, CLEAR)
    imgui.PushStyleColor(imgui.Col.FrameBgHovered, CLEAR)
    imgui.PushStyleColor(imgui.Col.FrameBgActive, CLEAR)
    imgui.PushStyleColor(imgui.Col.Text, UI.P.txt)
    imgui.PushStyleVarVec2(imgui.StyleVar.FramePadding, V2(0.0, math.max(0.0, (h - imgui.GetFontSize()) * 0.5)))
    imgui.SetNextItemWidth(w - 40.0 * u)

    local changed = imgui.InputText(id, buf, ffi.sizeof(buf))

    imgui.PopStyleVar()
    imgui.PopStyleColor(4)

    return changed
end

function UI.advance(h)
    imgui.Dummy(V2(UI.rw, h))
end

-- подпись раздела
function UI.label(s)
    local u = cur_u
    local dl = imgui.GetWindowDrawList()
    local p = imgui.GetCursorScreenPos()
    UI.text(dl, 14, p.x + 8.0 * u, p.y + 6.0 * u, UI.W, s, 0.85)
    UI.advance(26.0 * u)
end

-- поясняющий текст без плашки
function UI.note(s, size)
    size = size or 15
    local u = cur_u
    local dl = imgui.GetWindowDrawList()
    local p = imgui.GetCursorScreenPos()
    local lines = UI.wrap(s, size, UI.rw - 20.0 * u)
    local lh = size * 1.3 * u * cfg.text_scale

    for i, l in ipairs(lines) do
        UI.text(dl, size, p.x + 8.0 * u, p.y + (i - 1) * lh + 2.0 * u, UI.WD, l)
    end

    UI.advance(math.max(lh, #lines * lh) + 6.0 * u)
end

-- строка-плашка: возвращает dl, x, y, w, h (в пикселях)
function UI.row(hd)
    local u = cur_u
    local dl = imgui.GetWindowDrawList()
    local p = imgui.GetCursorScreenPos()
    local w = UI.rw
    local h = hd * u

    UI.glass(dl, p.x, p.y, p.x + w, p.y + h, 18.0 * u, false)

    return dl, p.x, p.y, w, h
end

function UI.row_end(x, y, w, h)
    imgui.SetCursorScreenPos(V2(x, y))
    imgui.Dummy(V2(w, h))
end

-- плашка с текстом по строкам
function UI.text_card(lines_src, size, title)
    local u = cur_u
    local P = UI.P
    local dl = imgui.GetWindowDrawList()
    local p = imgui.GetCursorScreenPos()
    local lines = {}

    for _, s in ipairs(lines_src) do
        for _, l in ipairs(UI.wrap(s, size, UI.rw - 48.0 * u)) do
            lines[#lines + 1] = l
        end
    end

    local lh = size * 1.35 * u * cfg.text_scale
    local top = title and 44.0 * u or 18.0 * u
    local h = top + #lines * lh + 16.0 * u

    UI.glass(dl, p.x, p.y, p.x + UI.rw, p.y + h, 18.0 * u, false)

    if title then
        UI.textm(dl, 18, p.x + 22.0 * u, p.y + 26.0 * u, P.acc, title)
    end

    for i, l in ipairs(lines) do
        UI.text(dl, size, p.x + 22.0 * u, p.y + top + (i - 1) * lh - 4.0 * u, P.txt, l)
    end

    UI.advance(h)
end

-- чипы в потоке; items = { {key, label}, ... }; возвращает выбранный ключ
function UI.chips(prefix, items, selected, h)
    local u = cur_u
    local P = UI.P
    local dl = imgui.GetWindowDrawList()
    local p = imgui.GetCursorScreenPos()
    local x, y = p.x, p.y
    local right = p.x + UI.rw
    local gap = 8.0 * u
    local chosen = nil

    for i, it in ipairs(items) do
        local cw = UI.tw(it[2], 16) + 32.0 * u

        if x + cw > right and x > p.x then
            x = p.x
            y = y + h + gap
        end

        imgui.SetCursorScreenPos(V2(x, y))
        if UI.btn(prefix .. i, cw, h) then
            chosen = it[1]
        end

        local on = (it[1] == selected)
        dl:AddRectFilled(V2(x, y), V2(x + cw, y + h), UI.cv(on and P.acc or P.fill), h * 0.5)
        if not on then
            outline(dl, V2(x, y), V2(x + cw, y + h), P.edge, h * 0.5, math.max(1.0, 1.2 * u))
        end
        UI.textc(dl, 16, x + cw * 0.5, y + h * 0.5, on and UI.W or P.txt, it[2])

        x = x + cw + gap
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, (y - p.y) + h))

    return chosen
end

---------------------------------------------------------------------
-- обои, картинки, эффекты
---------------------------------------------------------------------

function UI.wall_def()
    return UI.WALLS[clamp(math.floor(cfg.wall), 1, #UI.WALLS)]
end

-- размер png/jpg по заголовку файла
function UI.image_size(path)
    local f = io.open(path, 'rb')
    if f == nil then
        return nil
    end

    local d = f:read(262144) or ''
    f:close()

    local ok, w, h = pcall(function()
        if #d >= 24 and d:sub(2, 4) == 'PNG' then
            local b = { d:byte(17, 24) }
            return b[1] * 16777216 + b[2] * 65536 + b[3] * 256 + b[4], b[5] * 16777216 + b[6] * 65536 + b[7] * 256 + b[8]
        end

        if d:byte(1) == 0xFF and d:byte(2) == 0xD8 then
            local i = 3
            while i < #d - 9 do
                if d:byte(i) ~= 0xFF then
                    i = i + 1
                else
                    local m = d:byte(i + 1)
                    if m == 0xFF then
                        i = i + 1
                    elseif m >= 0xC0 and m <= 0xCF and m ~= 0xC4 and m ~= 0xC8 and m ~= 0xCC then
                        return d:byte(i + 7) * 256 + d:byte(i + 8), d:byte(i + 5) * 256 + d:byte(i + 6)
                    else
                        i = i + 2 + d:byte(i + 2) * 256 + d:byte(i + 3)
                    end
                end
            end
        end

        return nil
    end)

    if ok and w ~= nil and h ~= nil and w > 0 and h > 0 then
        return w, h
    end

    return nil
end

-- текстура картинки (кэш); nil, если загрузить не удалось
function UI.get_tex(path)
    local t = UI.tex[path]

    if t == nil then
        t = false

        if imgui.CreateTextureFromFile ~= nil and file_exists(path) then
            local ok, tex = pcall(imgui.CreateTextureFromFile, path)
            if ok and tex ~= nil then
                local w, h = UI.image_size(path)
                t = { tex = tex, w = w or 16, h = h or 9 }
            end
        end

        UI.tex[path] = t
    end

    return t or nil
end

function UI.cover(t, tw, th)
    local ia = t.w / t.h
    local ta = tw / th

    if ia > ta then
        local f = ta / ia
        return V2((1.0 - f) * 0.5, 0.0), V2(1.0 - (1.0 - f) * 0.5, 1.0)
    end

    local f = ia / ta
    return V2(0.0, (1.0 - f) * 0.5), V2(1.0, 1.0 - (1.0 - f) * 0.5)
end

function UI.scan_walls()
    UI.wfiles = {}

    if not doesDirectoryExist(UI.WALL_DIR) then
        pcall(createDirectory, UI.WALL_DIR)
    end

    for _, name in ipairs(all_names(UI.WALL_DIR)) do
        local l = name:lower()
        if l:match('%.png$') or l:match('%.jpg$') or l:match('%.jpeg$') then
            UI.wfiles[#UI.wfiles + 1] = name
        end
    end
end

function UI.scan_icons()
    UI.ifiles = {}

    if not doesDirectoryExist(UI.ICON_DIR) then
        pcall(createDirectory, UI.ICON_DIR)
    end

    for _, name in ipairs(all_names(UI.ICON_DIR)) do
        local l = name:lower()
        if l:match('%.png$') or l:match('%.jpg$') or l:match('%.jpeg$') then
            UI.ifiles[#UI.ifiles + 1] = name
            UI.tex[UI.ICON_DIR .. '/' .. name] = nil
        end
    end
end

function UI.grad(c, t)
    if t < 0.5 then
        local k = t * 2.0
        return c[1][1] + (c[2][1] - c[1][1]) * k, c[1][2] + (c[2][2] - c[1][2]) * k, c[1][3] + (c[2][3] - c[1][3]) * k
    end

    local k = (t - 0.5) * 2.0
    return c[2][1] + (c[3][1] - c[2][1]) * k, c[2][2] + (c[3][2] - c[2][2]) * k, c[2][3] + (c[3][3] - c[2][3]) * k
end

-- обои в прямоугольнике: картинка (tex) или градиент; скруглённые углы без масок
function UI.draw_wall(dl, x, y, w, h, round, wall, tex, uv0, uv1)
    if tex ~= nil and uv0 ~= nil then
        local ok = pcall(function()
            dl:AddImageRounded(tex, V2(x, y), V2(x + w, y + h), uv0, uv1, 0xFFFFFFFF, round, 15)
        end)

        if not ok then
            ok = pcall(function()
                dl:AddImage(tex, V2(x, y), V2(x + w, y + h), uv0, uv1)
            end)
        end

        if ok then
            dl:AddRectFilled(V2(x, y), V2(x + w, y + h), UI.c32(0.0, 0.0, 0.0, cfg.wall_dim), round)
            return
        end
    end

    local c = wall.c
    local capt = clamp(round / h, 0.0, 0.45)

    local function col(t)
        local r, g, b = UI.grad(c, t)
        return UI.c32(r, g, b, 1.0)
    end

    dl:AddRectFilled(V2(x, y), V2(x + w, y + round * 2.0), col(capt), round)
    dl:AddRectFilled(V2(x, y + h - round * 2.0), V2(x + w, y + h), col(1.0 - capt), round)

    local n = clamp(math.floor(h / 7.0), 8, 64)
    local y0 = y + round
    local sh = (h - round * 2.0) / n

    for i = 0, n - 1 do
        local t = capt + (1.0 - 2.0 * capt) * ((i + 0.5) / n)
        dl:AddRectFilled(V2(x, y0 + i * sh), V2(x + w, y0 + (i + 1) * sh + 1.0), col(t), 0.0)
    end

    -- мягкое свечение (целиком внутри области, без жёсткого края)
    local gl = wall.glow
    local gr = math.min(w * 0.24, h * 0.36)
    for k = 0, 9 do
        dl:AddCircleFilled(V2(x + w * 0.70, y + h * 0.45), gr * (1.0 - k / 10.0), UI.c32(gl[1], gl[2], gl[3], 0.022), 36)
    end
end

-- текущие обои: определение пресета и (если выбрана) текстура картинки
function UI.cur_wall()
    local wall = UI.wall_def()

    if cfg.wall_img ~= '' then
        local t = UI.get_tex(UI.WALL_DIR .. '/' .. cfg.wall_img)
        if t ~= nil then
            return wall, t
        end
    end

    return wall, nil
end

function UI.fx_kind()
    if cfg.fx_kind ~= 'auto' then
        return cfg.fx_kind
    end

    return UI.wall_def().fx
end

function UI.fx_make(kind)
    local n = math.floor((UI.FXN[kind] or 0) * cfg.fx_density + 0.5)
    local list = {}

    for i = 1, n do
        list[i] = { x = math.random() * DW, y = math.random() * DH, s = math.random(), k = math.random(), r = math.random() * 6.28 }
    end

    return list
end

-- внутри ли точка скруглённого окна
function UI.in_round(x, y)
    local r = UI.CORNER + 2.0
    local cx = (x < r) and r or ((x > DW - r) and (DW - r) or nil)
    local cy = (y < r) and r or ((y > DH - r) and (DH - r) or nil)

    if cx ~= nil and cy ~= nil then
        local dx, dy = x - cx, y - cy
        return dx * dx + dy * dy <= r * r
    end

    return x >= 0 and x <= DW and y >= 0 and y <= DH
end

-- эффекты: обновление и отрисовка; на слабом телефоне отключаются сами
function UI.fx_run(dl, wp, u)
    if not cfg.fx or ui.fx_off then
        return
    end

    local kind = UI.fx_kind()
    if UI.FXN[kind] == nil then
        return
    end

    local now = os.clock()
    local dt = clamp(now - (ui.fx_last or now), 0.0, 0.06)
    ui.fx_last = now

    if ui.fx_kind_cur ~= kind or ui.fx_dens ~= cfg.fx_density then
        ui.fx_list = UI.fx_make(kind)
        ui.fx_kind_cur = kind
        ui.fx_dens = cfg.fx_density
    end

    ui.fps_sum = ui.fps_sum + imgui.GetIO().Framerate
    ui.fps_n = ui.fps_n + 1
    if ui.fps_n >= 150 then
        local avg = ui.fps_sum / ui.fps_n
        ui.fps_sum, ui.fps_n = 0, 0

        if cfg.fx_auto and avg < 18.0 then
            ui.fx_off = true
            toast(T('Effects off: low FPS', 'Эффекты отключены: низкий FPS'))
            return
        end
    end

    dl:PushClipRect(V2(wp.x, wp.y), V2(wp.x + DW * u, wp.y + DH * u), true)

    local list = ui.fx_list
    for i = 1, #list do
        local p = list[i]

        if kind == 'snow' then
            p.y = p.y + (14.0 + 34.0 * p.s) * dt
            p.x = p.x + math.sin(now * 0.8 + p.r) * 10.0 * dt
            if p.y > DH + 6.0 then
                p.y = -6.0
                p.x = math.random() * DW
            end
            if UI.in_round(p.x, p.y) then
                dl:AddCircleFilled(V2(wp.x + p.x * u, wp.y + p.y * u), (0.9 + 2.2 * p.s) * u, UI.c32(1.0, 1.0, 1.0, 0.35 + 0.5 * p.k), 8)
            end
        elseif kind == 'petals' then
            p.y = p.y + (20.0 + 22.0 * p.s) * dt
            p.x = p.x + (12.0 + 14.0 * p.s + math.sin(now + p.r) * 14.0) * dt
            p.r = p.r + (1.0 + p.s) * dt
            if p.y > DH + 10.0 or p.x > DW + 10.0 then
                p.y = -10.0
                p.x = math.random() * DW * 1.1 - DW * 0.1
            end
            if UI.in_round(p.x, p.y) then
                local px, py = wp.x + p.x * u, wp.y + p.y * u
                local sz = (3.5 + 4.0 * p.s) * u
                local ca, sa = math.cos(p.r), math.sin(p.r)
                dl:AddTriangleFilled(
                    V2(px + sz * sa, py - sz * ca),
                    V2(px - sz * 0.62 * ca - sz * 0.7 * sa, py - sz * 0.62 * sa + sz * 0.7 * ca),
                    V2(px + sz * 0.62 * ca - sz * 0.7 * sa, py + sz * 0.62 * sa + sz * 0.7 * ca),
                    UI.c32(1.0, 0.74, 0.84, 0.55 + 0.4 * p.k))
            end
        elseif kind == 'rain' then
            local sp = 480.0 + 260.0 * p.s
            p.y = p.y + sp * dt
            p.x = p.x - 60.0 * dt
            if p.y > DH + 20.0 or p.x < -10.0 then
                p.y = -20.0
                p.x = math.random() * DW * 1.1
            end
            if UI.in_round(p.x, p.y) then
                local len = 14.0 + 16.0 * p.k
                dl:AddLine(V2(wp.x + p.x * u, wp.y + p.y * u),
                    V2(wp.x + (p.x + 60.0 / sp * len) * u, wp.y + (p.y - len) * u),
                    UI.c32(0.65, 0.78, 1.0, 0.25 + 0.2 * p.k), math.max(1.0, 1.1 * u))
            end
        elseif kind == 'stars' then
            if UI.in_round(p.x, p.y) then
                local tw_ = 0.25 + 0.75 * (0.5 + 0.5 * math.sin(now * (0.6 + 1.6 * p.s) + p.r))
                dl:AddCircleFilled(V2(wp.x + p.x * u, wp.y + p.y * u), (0.6 + 1.5 * p.k) * u, UI.c32(0.92, 0.94, 1.0, tw_), 8)
            end
        elseif kind == 'embers' then
            p.y = p.y - (12.0 + 30.0 * p.s) * dt
            p.x = p.x + math.sin(now * 1.2 + p.r) * 14.0 * dt
            if p.y < -8.0 then
                p.y = DH + 8.0
                p.x = math.random() * DW
            end
            if UI.in_round(p.x, p.y) then
                dl:AddCircleFilled(V2(wp.x + p.x * u, wp.y + p.y * u), (1.2 + 2.2 * p.k) * u,
                    UI.c32(1.0, 0.55 + 0.25 * p.k, 0.15, clamp(p.y / DH, 0.0, 1.0) * 0.85), 8)
            end
        end
    end

    dl:PopClipRect()
end

---------------------------------------------------------------------
-- приложения
---------------------------------------------------------------------

function UI.ecolor(e)
    if type(e.color) == 'number' and e.color >= 1 and e.color <= 8 then
        return math.floor(e.color)
    end

    local h = 0
    local id = tostring(e.id)
    for i = 1, #id do
        h = (h * 31 + id:byte(i)) % 997
    end

    return (h % 8) + 1
end

-- копия встроенного/системного приложения со своими именем, иконкой и цветом (оригинал не трогаем)
local function with_over(e)
    local o = over[e.id]
    if o == nil then
        return e
    end

    local c = {}
    for k, v in pairs(e) do
        c[k] = v
    end

    c.customized = true
    if o.name then
        c.name = o.name
    end
    if o.icon then
        c.icon = o.icon
    end
    if o.color then
        c.cidx = o.color
    end

    return c
end

function UI.build_apps()
    local list, map = {}, {}

    for _, e in ipairs(get_entries()) do
        e.icon = e.icon or 'file'
        e.cidx = UI.ecolor(e)
        list[#list + 1] = e.builtin and with_over(e) or e
    end

    for _, s in ipairs(UI.SYS) do
        list[#list + 1] = with_over({ id = s.id, name = T(s.en, s.ru), icon = s.icon, cidx = s.color, sys = true, builtin = true })
    end

    for _, a in ipairs(list) do
        map[a.id] = a
    end

    for fid, fo in pairs(folders) do
        map[fid] = { id = fid, folder = true, name = (fo.name ~= nil and fo.name ~= '') and fo.name or T('Folder', 'Папка'), icon = 'folder', cidx = 3 }
    end

    UI.apps, UI.amap = list, map
end

function UI.app_on(a)
    return a.sys or is_enabled(a.id)
end

-- цвет точки-состояния на плитке
function UI.app_badge(a)
    if a.sys or a.url or not is_enabled(a.id) then
        return nil
    end

    local st = status[a.id] or 'off'
    if st == 'linked' or st == 'running' then
        return GRN
    elseif st == 'legacy' then
        return YEL
    end

    return nil
end

function UI.status(e)
    if e.url ~= nil and e.url ~= '' then
        return T('Website - tap to open', 'Сайт - нажми, чтобы открыть'), DIM
    end

    local st = status[e.id] or 'off'

    if not is_enabled(e.id) then
        return T('Disabled', 'Выключен'), RED
    end

    if st == 'linked' or st == 'running' then
        return T('Running', 'Запущен'), GRN
    elseif st == 'legacy' then
        return T('Running - no hub link (update the file)', 'Запущен - нет связи с хабом (обнови файл)'), YEL
    end

    if e.builtin then
        return T('Not running', 'Не запущен'), DIM
    end

    if (e.cmd or '') == '' then
        return T('No command set', 'Команда не задана'), YEL
    end

    return T('Command not found', 'Команда не найдена'), DIM
end

function UI.dock_list()
    local list = {}

    for _, a in ipairs(UI.apps) do
        if favs[a.id] and #list < 5 then
            list[#list + 1] = a
        end
    end

    return list
end

function UI.toggle_dock(a)
    if is_fav(a.id) then
        toggle_fav(a.id)
    else
        local n = 0
        for k in pairs(favs) do
            if UI.amap[k] ~= nil then
                n = n + 1
            end
        end

        if n >= 5 then
            toast(T('Dock is full (5)', 'Док заполнен (5)'))
        else
            toggle_fav(a.id)
        end
    end
end

function UI.move_entry(id, dir)
    local ids = {}
    for _, e in ipairs(get_entries()) do
        ids[#ids + 1] = e.id
    end

    local idx = nil
    for i, v in ipairs(ids) do
        if v == id then
            idx = i
        end
    end

    local j = idx and (idx + dir) or nil
    if idx == nil or j < 1 or j > #ids then
        return
    end

    ids[idx], ids[j] = ids[j], ids[idx]
    cfg.order = ids
    save_config()
end

---------------------------------------------------------------------
-- навигация
---------------------------------------------------------------------

function UI.on_enter(page)
    if page == 'sys_updates' then
        scan_updates()
        scan_archive()
    elseif page == 'sys_add' then
        rescan_files()
        UI.scan_icons()
    elseif page == 'sys_wall' then
        UI.scan_walls()
    elseif page == 'sys_import' then
        UI.ib_open(UI.ib.path ~= '' and UI.ib.path or nil)
    elseif page == 'sys_settings' then
        ui_load_cfg()
    end
end

function UI.reset_view()
    ui.edit = false
    ui.browse = false
    ui.rollback = false
    ui.menu = nil
    ui.nid = ui.nid + 1
end

local function close_tr(prev)
    local id = nil

    if prev:sub(1, 6) == 'entry:' then
        id = prev:sub(7)
    elseif prev:sub(1, 4) == 'web:' then
        id = prev:sub(5)
    elseif UI.amap[prev] ~= nil then
        id = prev
    end

    local a = id and UI.amap[id] or nil
    if a ~= nil then
        UI.tr_start('close', a)
    end
end

function UI.nav(page)
    if ui.page == page then
        return
    end

    ui.jig = false
    ui.dr = nil
    UI.folder_close()

    ui.stack[#ui.stack + 1] = ui.page
    if #ui.stack > 10 then
        table.remove(ui.stack, 1)
    end

    ui.page = page
    UI.reset_view()
    UI.on_enter(page)
end

function UI.go_home()
    local prev = ui.page

    ui.jig = false
    ui.dr = nil
    UI.folder_close()

    ui.page = 'home'
    ui.stack = {}
    UI.reset_view()

    if prev ~= 'home' then
        close_tr(prev)
    end
end

function UI.back()
    if ui.menu ~= nil then
        ui.menu = nil
    elseif ui.fo ~= nil then
        UI.folder_close()
    elseif ui.jig then
        ui.jig = false
        ui.dr = nil
    elseif ui.edit then
        ui.edit = false
    elseif ui.browse then
        ui.browse = false
    elseif ui.rollback then
        ui.rollback = false
    elseif #ui.stack > 0 then
        local prev = ui.page
        ui.page = table.remove(ui.stack)
        UI.reset_view()
        UI.on_enter(ui.page)

        if ui.page == 'home' then
            close_tr(prev)
        end
    elseif ui.page ~= 'home' then
        UI.go_home()
    else
        set_hub(false)
    end
end

function UI.open_app(a)
    if a.folder then
        ui.menu = nil
        ui.fo = a.id
        ui.fo_t = os.clock()
        ui.fren = false
        ffi.copy(ui.fname, (a.name or ''):sub(1, 60))
        return
    end

    push_recent(a.id)
    ui.menu = nil
    UI.folder_close()

    if a.sys then
        UI.tr_start('open', a)
        UI.nav(a.id)
    elseif a.url ~= nil and a.url ~= '' then
        UI.open_web(a)
    elseif cfg.quick then
        open_entry(a)
    else
        UI.tr_start('open', a)
        UI.nav('entry:' .. a.id)
    end
end

function UI.begin_edit(a)
    start_edit(a)
    UI.scan_icons()
    ui.edit = true
    ui.eicon = a.icon or 'file'
    ui.ecolor = a.cidx or 1
end

function UI.reset_over(a)
    over[a.id] = nil
    save_config()
    ui.edit = false
    toast(T('Reset to default', 'Сброшено к стандартному'))
end

function UI.save_edit(a)
    if a.builtin then
        local name = (trim(ffi.string(ui.ename)):gsub('|', '/'))
        over[a.id] = { name = (name ~= '' and name or nil), icon = ui.eicon, color = ui.ecolor }
        save_config()
        ui.edit = false
        toast(T('Saved', 'Сохранено'))
        return
    end

    if a.ref == nil then
        return
    end

    local web = (a.url ~= nil and a.url ~= '')
    local name = (trim(ffi.string(ui.ename)):gsub('|', '/'))
    local cmd = (trim(ffi.string(ui.ecmd)):gsub('|', '/'))

    if web then
        local url = canon_tabs((trim(ffi.string(ui.eurl)):gsub('|', '%%7C')))
        if url == '' then
            toast(T('Enter a link', 'Введи ссылку'))
            return
        end

        a.ref.url = url
        cmd = ''
        if name == '' then
            name = url_host(parse_tabs(url)[1].url)
        end
    elseif name == '' then
        toast(T('Enter a name', 'Введи название'))
        return
    elseif cmd ~= '' and cmd:sub(1, 1) ~= '/' then
        cmd = '/' .. cmd
    end

    a.ref.name = name
    a.ref.cmd = cmd
    a.ref.icon = ui.eicon
    a.ref.color = ui.ecolor

    save_config()
    refresh_status()
    ui.edit = false
    toast(T('Saved', 'Сохранено'))
end

function UI.remove_app(a)
    delete_entry(a)
    UI.go_home()
end

---------------------------------------------------------------------
-- оболочка: области, шапки страниц, прокрутка
---------------------------------------------------------------------

function UI.profile_name()
    if cfg.profile ~= nil and cfg.profile ~= '' then
        return cfg.profile
    end

    return T('Main', 'Основной')
end

-- область страниц приложения: x, y, w, h в пикселях
function UI.area(u, wp)
    return wp.x + 24.0 * u, wp.y + 54.0 * u, 952.0 * u, 516.0 * u
end

function UI.page_head(dl, x, y, icon, ci, title, sub)
    local u = cur_u

    UI.tile(dl, x + 26.0 * u, y + 28.0 * u, 48.0 * u, icon, ci, 1.0, false, nil)
    UI.textm(dl, 26, x + 62.0 * u, sub and (y + 19.0 * u) or (y + 28.0 * u), UI.W, title)

    if sub ~= nil then
        UI.textm(dl, 15, x + 62.0 * u, y + 44.0 * u, UI.WD, sub)
    end
end

-- прокручиваемое тело страницы (прокрутка пальцем)
function UI.body_begin(id, x, y, w, h)
    imgui.SetCursorScreenPos(V2(x, y))
    imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, V2(0.0, 0.0))
    imgui.BeginChild(id, V2(w, h), false)
    imgui.PopStyleVar()
    set_fs()

    UI.rw = imgui.GetContentRegionAvail().x
    UI.body_id = id

    if imgui.IsWindowHovered() and imgui.IsMouseClicked(0) then
        ui.sc_id = id
        ui.sc_y0 = imgui.GetScrollY()
    end
end

function UI.body_end()
    if ui.sc_id == UI.body_id then
        if imgui.IsMouseDown(0) then
            if ui.moved and not ui.slider_busy and imgui.SetScrollY ~= nil then
                local mp = imgui.GetMousePos()
                pcall(imgui.SetScrollY, ui.sc_y0 - (mp.y - ui.press.y))
            end
        else
            ui.sc_id = nil
        end
    end

    imgui.Dummy(V2(1.0, 16.0 * cur_u))
    imgui.EndChild()
end

---------------------------------------------------------------------
-- верхняя и нижняя панели
---------------------------------------------------------------------

-- возвращает true, если нажат крестик
function UI.status_bar(dl, u, wp, W)
    local t = UI.now()
    local ru = UI.ru()
    local wd = ru and UI.WS_RU[t.wday] or UI.WS_EN[t.wday]
    local mo = ru and UI.MO_RU[t.month] or UI.MO_EN[t.month]

    local tx = wp.x + 28.0 * u
    local tstr = string.format('%02d:%02d', t.hour, t.min)
    UI.textm(dl, 21, tx, wp.y + 24.0 * u, UI.W, tstr)
    UI.textm(dl, 16, tx + UI.tw('00:00', 21) + 16.0 * u, wp.y + 25.0 * u, UI.WD, string.format('%s, %d %s', wd, t.day, mo))

    -- крестик
    local cx, cy = wp.x + W - 34.0 * u, wp.y + 24.0 * u
    imgui.SetCursorScreenPos(V2(cx - 22.0 * u, cy - 22.0 * u))
    local closed = UI.btn('##hubclose', 44.0 * u, 44.0 * u)
    dl:AddCircleFilled(V2(cx, cy), 15.0 * u, UI.c32(0.0, 0.0, 0.0, 0.38), 24)
    draw_icon(dl, 'close', cx, cy, 7.5 * u, V4(1.0, 1.0, 1.0, 0.92))

    -- плашки: профиль и версия
    local rx = cx - 30.0 * u
    local vtxt = 'HubCore v' .. HUB_VERSION
    local vw = UI.tw(vtxt, 14) + 26.0 * u * 0.9 + 3.0 * u
    UI.chip(dl, rx - vw, wp.y + 11.0 * u, 26.0 * u, vtxt, 14, UI.WD)
    rx = rx - vw - 8.0 * u

    local pname = UI.fit(UI.profile_name(), 14, 150.0 * u)
    local pw = UI.tw(pname, 14) + 26.0 * u * 0.9 + 3.0 * u
    UI.chip(dl, rx - pw, wp.y + 11.0 * u, 26.0 * u, pname, 14, UI.W)

    return closed
end

function UI.nav_bar(dl, u, wp, W)
    local y = wp.y + 601.0 * u
    local cx = wp.x + W * 0.5

    dl:AddLine(V2(wp.x + UI.CORNER * u, wp.y + 581.0 * u), V2(wp.x + W - UI.CORNER * u, wp.y + 581.0 * u),
        UI.c32(1.0, 1.0, 1.0, 0.10), math.max(1.0, u))

    local items = { { -110.0, 'tri' }, { 0.0, 'ring' }, { 110.0, 'square' } }

    for i, it in ipairs(items) do
        local x = cx + it[1] * u

        imgui.SetCursorScreenPos(V2(x - 46.0 * u, wp.y + 583.0 * u))
        local clicked = UI.btn('##nav' .. i, 92.0 * u, 36.0 * u)

        local on = (i == 2 and ui.page == 'home') or (i == 3 and ui.page == 'recents')
        draw_icon(dl, it[2], x, y, 9.0 * u, on and UI.P.acc or UI.W)

        if clicked then
            if i == 1 then
                UI.back()
            elseif i == 2 then
                UI.go_home()
            else
                UI.nav('recents')
            end
        end
    end
end

---------------------------------------------------------------------
-- главный экран
---------------------------------------------------------------------

-- обработка нажатия и долгого нажатия по иконке
function UI.touch(a, clicked, act, mx, my)
    if act and not ui.moved then
        if ui.hold_id ~= a.id then
            ui.hold_id = a.id
            ui.hold_t = os.clock()
        end

        if not ui.menu_fired and os.clock() - ui.hold_t > 0.55 then
            ui.menu_fired = true
            ui.menu = { id = a.id, x = mx, y = my }
        end
    end

    if clicked then
        UI.open_app(a)
    end
end

function UI.page_home(u, wp, dl)
    local P = UI.P
    local ru = UI.ru()

    -- пока открыта папка, сетка и док не реагируют на касания
    local lock0 = UI.lock
    if ui.fo ~= nil then
        UI.lock = true
    end

    local function X(v)
        return wp.x + v * u
    end

    local function Y(v)
        return wp.y + v * u
    end

    -- ===== виджет: часы =====
    local t = UI.now()
    local x1, y1, x2, y2 = X(20), Y(56), X(296), Y(206)
    UI.glass(dl, x1, y1, x2, y2, 22.0 * u, false)

    local hh, mm = string.format('%02d', t.hour), string.format('%02d', t.min)
    local bx = x1 + 24.0 * u
    local wh = UI.tw(hh, 58)
    UI.text(dl, 58, bx, y1 + 12.0 * u, P.txt, hh)
    UI.text(dl, 58, bx + wh, y1 + 12.0 * u, P.txt, ':', (os.time() % 2 == 0) and 1.0 or 0.35)
    UI.text(dl, 58, bx + wh + UI.tw(':', 58), y1 + 12.0 * u, P.txt, mm)

    local wd = ru and UI.WD_RU[t.wday] or UI.WD_EN[t.wday]
    local mo = ru and UI.MO_RU[t.month] or UI.MO_EN[t.month]
    UI.textm(dl, 18, bx, y1 + 98.0 * u, P.dim, UI.fit(string.format('%s, %d %s', wd, t.day, mo), 18, x2 - bx - 14.0 * u))

    local off = math.floor(cfg.utc_offset)
    local w1 = UI.chip(dl, bx, y1 + 112.0 * u, 26.0 * u, 'UTC' .. (off >= 0 and '+' or '') .. tostring(off), 14, UI.WD)
    UI.chip(dl, bx + w1 + 8.0 * u, y1 + 112.0 * u, 26.0 * u, UI.fit(UI.profile_name(), 14, 130.0 * u), 14, UI.WD)

    -- ===== виджет: скрипты =====
    local running, total = 0, 0
    for _, a in ipairs(UI.apps) do
        if not a.sys and not a.url then
            total = total + 1
            if is_enabled(a.id) and (status[a.id] or 'off') ~= 'off' then
                running = running + 1
            end
        end
    end

    local sx1, sy1, sx2, sy2 = X(20), Y(216), X(296), Y(316)
    UI.glass(dl, sx1, sy1, sx2, sy2, 22.0 * u, false)
    UI.textm(dl, 14, sx1 + 22.0 * u, sy1 + 22.0 * u, P.acc, T('SCRIPTS', 'СКРИПТЫ'))
    UI.textr(dl, 15, sx2 - 20.0 * u, sy1 + 22.0 * u, P.acc, T('All >', 'Все >'))

    local rt = running .. '/' .. total
    UI.textm(dl, 34, sx1 + 22.0 * u, sy1 + 54.0 * u, P.txt, rt)
    UI.textm(dl, 15, sx1 + 22.0 * u + UI.tw(rt, 34) + 10.0 * u, sy1 + 58.0 * u, P.dim, T('running', 'запущено'))

    local bw = sx2 - sx1 - 44.0 * u
    dl:AddRectFilled(V2(sx1 + 22.0 * u, sy1 + 82.0 * u), V2(sx1 + 22.0 * u + bw, sy1 + 88.0 * u), UI.c32(0.5, 0.5, 0.6, 0.30), 3.0 * u)
    if total > 0 and running > 0 then
        dl:AddRectFilled(V2(sx1 + 22.0 * u, sy1 + 82.0 * u), V2(sx1 + 22.0 * u + bw * (running / total), sy1 + 88.0 * u), UI.cv(GRN), 3.0 * u)
    end

    imgui.SetCursorScreenPos(V2(sx1, sy1))
    if UI.btn('##wscripts', sx2 - sx1, sy2 - sy1) then
        UI.nav('sys_scripts')
    end

    -- ===== виджет: недавние =====
    local rx1, ry1, rx2, ry2 = X(20), Y(326), X(296), Y(570)
    UI.glass(dl, rx1, ry1, rx2, ry2, 22.0 * u, false)
    UI.textm(dl, 14, rx1 + 22.0 * u, ry1 + 24.0 * u, P.acc, T('RECENT', 'НЕДАВНИЕ'))
    UI.textr(dl, 15, rx2 - 20.0 * u, ry1 + 24.0 * u, P.acc, T('All >', 'Все >'))

    imgui.SetCursorScreenPos(V2(rx2 - 100.0 * u, ry1 + 8.0 * u))
    if UI.btn('##wrall', 90.0 * u, 34.0 * u) then
        UI.nav('recents')
    end

    local shown, pick = 0, nil
    for _, id in ipairs(recent) do
        local a = UI.amap[id]
        if a ~= nil and shown < 4 then
            local ry = ry1 + 48.0 * u + shown * 46.0 * u

            imgui.SetCursorScreenPos(V2(rx1 + 10.0 * u, ry))
            local clicked = UI.btn('##wr' .. id, 256.0 * u, 44.0 * u)
            local act = imgui.IsItemActive()

            UI.tile(dl, rx1 + 38.0 * u, ry + 22.0 * u, 34.0 * u, a.icon, a.cidx, UI.app_on(a) and 1.0 or 0.5, act, nil)
            UI.textm(dl, 17, rx1 + 66.0 * u, ry + 22.0 * u, P.txt, UI.fit(a.name, 17, 170.0 * u), UI.app_on(a) and 1.0 or 0.6)

            local b = UI.app_badge(a)
            if b ~= nil then
                dl:AddCircleFilled(V2(rx2 - 26.0 * u, ry + 22.0 * u), 5.0 * u, UI.cv(b), 12)
            end

            if clicked then
                pick = a
            end

            shown = shown + 1
        end
    end

    if shown == 0 then
        UI.textc(dl, 16, (rx1 + rx2) * 0.5, (ry1 + ry2) * 0.5 + 10.0 * u, P.dim, T('Nothing yet', 'Пока пусто'))
    end

    if pick ~= nil then
        UI.open_app(pick)
    end

    -- ===== поиск =====
    local qx, qy, qw, qh = X(316), Y(56), 664.0 * u, 42.0 * u
    UI.glass(dl, qx, qy, qx + qw, qy + qh, qh * 0.5, false)
    draw_icon(dl, 'search', qx + 28.0 * u, qy + qh * 0.5, 9.0 * u, P.dim)

    imgui.SetCursorScreenPos(V2(qx + 52.0 * u, qy))
    imgui.PushStyleColor(imgui.Col.FrameBg, CLEAR)
    imgui.PushStyleColor(imgui.Col.FrameBgHovered, CLEAR)
    imgui.PushStyleColor(imgui.Col.FrameBgActive, CLEAR)
    imgui.PushStyleColor(imgui.Col.Text, P.txt)
    imgui.PushStyleVarVec2(imgui.StyleVar.FramePadding, V2(0.0, math.max(0.0, (qh - imgui.GetFontSize()) * 0.5)))
    imgui.SetNextItemWidth(qw - 110.0 * u)
    if UI.lock or ui.jig then
        imgui.Dummy(V2(qw - 110.0 * u, qh))
    else
        imgui.InputText('##hubq', ui.q, ffi.sizeof(ui.q))
    end
    local typing = imgui.IsItemActive()
    imgui.PopStyleVar()
    imgui.PopStyleColor(4)

    local qstr = ui.jig and '' or trim(ffi.string(ui.q))
    if qstr == '' and not typing then
        UI.textm(dl, 18, qx + 52.0 * u, qy + qh * 0.5, P.dim,
            ui.jig and T('Drag icons to rearrange', 'Перетаскивай иконки') or T('App or section', 'Приложение или раздел'))
    elseif qstr ~= '' then
        imgui.SetCursorScreenPos(V2(qx + qw - 46.0 * u, qy + 3.0 * u))
        if UI.btn('##qclear', 36.0 * u, 36.0 * u) then
            ffi.copy(ui.q, '')
            ui.spg = 1
        end
        draw_icon(dl, 'close', qx + qw - 28.0 * u, qy + qh * 0.5, 7.0 * u, P.dim)
    end

    -- кнопка «Готово» в режиме перемещения
    if ui.jig and not UI.lock then
        imgui.SetCursorScreenPos(V2(qx + qw - 130.0 * u, qy + 3.0 * u))
        if UI.btn('##jigdone', 124.0 * u, 36.0 * u) then
            ui.jig = false
            ui.dr = nil
        end
        dl:AddRectFilled(V2(qx + qw - 130.0 * u, qy + 3.0 * u), V2(qx + qw - 6.0 * u, qy + 39.0 * u), UI.cv(P.acc), 18.0 * u)
        UI.textc(dl, 17, qx + qw - 68.0 * u, qy + 21.0 * u, UI.W, T('Done', 'Готово'))
    end

    -- ===== сетка иконок =====
    local ql = UI.lower(qstr)
    local gx, gy, gw = X(316), Y(112), 664.0 * u
    local cw, ch = gw / 6.0, 114.0 * u
    local tsz = 72.0 * u

    if ql ~= '' then
        UI.home_search(u, wp, dl, ql, gx, gy, gw, cw, ch, tsz)
    else
        UI.home_pages(u, wp, dl, gx, gy, gw, cw, ch, tsz)
    end

    -- ===== док =====
    local dock = UI.dock_list()
    if #dock > 0 then
        local ds, gap = 62.0 * u, 26.0 * u
        local dwid = #dock * ds + (#dock - 1) * gap + 48.0 * u
        local dxs = gx + gw * 0.5 - dwid * 0.5
        local dys = Y(482)

        UI.glass(dl, dxs, dys, dxs + dwid, dys + 84.0 * u, 28.0 * u, true)

        for i, a in ipairs(dock) do
            local tx = dxs + 24.0 * u + (i - 1) * (ds + gap)
            local on = UI.app_on(a)

            imgui.SetCursorScreenPos(V2(tx - 8.0 * u, dys + 6.0 * u))
            local clicked = UI.btn('##dock' .. a.id, ds + 16.0 * u, 72.0 * u)
            local act = imgui.IsItemActive()

            UI.tile(dl, tx + ds * 0.5, dys + 42.0 * u, ds, a.icon, a.cidx, on and 1.0 or 0.45, act, UI.app_badge(a))
            ui.icon_pos[a.id] = { (tx + ds * 0.5 - wp.x) / u, (dys + 42.0 * u - wp.y) / u, ds / u }
            UI.touch(a, clicked and not ui.jig, act and not ui.jig, tx + ds * 0.5, dys)
        end
    end

    UI.lock = lock0
    if ui.fo ~= nil then
        UI.folder_popup(u, wp, DW * u, DH * u, dl)
    end
end

-- быстрое меню по долгому нажатию
function UI.draw_menu(u, wp, W, H)
    local m = ui.menu
    if m == nil then
        return
    end

    local a = UI.amap[m.id]
    if a == nil then
        ui.menu = nil
        return
    end

    local P = UI.P
    local dl = imgui.GetWindowDrawList()
    local was = UI.lock
    UI.lock = false

    local items

    if a.folder then
        items = {
            { label = T('Open', 'Открыть'), icon = 'play', fn = function() UI.open_app(a) end },
            { label = T('Rename', 'Переименовать'), icon = 'gear', fn = function()
                UI.open_app(a)
                ui.fren = true
                ffi.copy(ui.fname, (a.name or ''):sub(1, 60))
            end },
            { label = T('Rearrange', 'Переместить'), icon = 'grid', fn = function() ui.jig = true end },
            { label = T('Disband folder', 'Распустить папку'), icon = 'trash', danger = true, fn = function() UI.dissolve(a.id) end }
        }
    else
        items = {
            { label = T('Open', 'Открыть'), icon = 'play', fn = function() UI.open_app(a) end },
            { label = is_fav(a.id) and T('Remove from dock', 'Убрать из дока') or T('Add to dock', 'В док'), icon = 'star',
                fn = function() UI.toggle_dock(a) end },
            { label = T('Rearrange', 'Переместить'), icon = 'grid', fn = function()
                UI.folder_close()
                ui.jig = true
            end }
        }

        if UI.folder_of(a.id) ~= nil then
            items[#items + 1] = { label = T('Take out of folder', 'Вынести из папки'), icon = 'back', fn = function() UI.folder_take_out(a.id) end }
        end

        items[#items + 1] = { label = T('Edit', 'Изменить'), icon = 'gear', fn = function()
            UI.folder_close()
            UI.nav('entry:' .. a.id)
            UI.begin_edit(a)
        end }

        if not a.sys then
            items[#items + 1] = { label = T('Remove from list', 'Убрать из списка'), icon = 'trash', danger = true,
                fn = function() UI.remove_app(a) end }
        end
    end

    local mw, rh = 262.0 * u, 50.0 * u
    local mh = #items * rh + 16.0 * u
    local mx = clamp(m.x - mw * 0.5, wp.x + 12.0 * u, wp.x + W - mw - 12.0 * u)
    local my = m.y + 100.0 * u

    if my + mh > wp.y + H - 50.0 * u then
        my = m.y - mh - 6.0 * u
    end
    my = clamp(my, wp.y + 50.0 * u, math.max(wp.y + 50.0 * u, wp.y + H - mh - 50.0 * u))

    dl:AddRectFilled(V2(wp.x, wp.y), V2(wp.x + W, wp.y + H), UI.c32(0.0, 0.0, 0.0, 0.40), UI.CORNER * u)
    UI.glass(dl, mx, my, mx + mw, my + mh, 22.0 * u, true)

    local run = nil
    for i, it in ipairs(items) do
        local iy = my + 8.0 * u + (i - 1) * rh
        local col = it.danger and RED or P.txt

        imgui.SetCursorScreenPos(V2(mx + 6.0 * u, iy))
        local clicked = UI.btn('##mi' .. i, mw - 12.0 * u, rh, true)

        if imgui.IsItemActive() then
            dl:AddRectFilled(V2(mx + 6.0 * u, iy), V2(mx + mw - 6.0 * u, iy + rh), UI.cv(P.acc, 0.35), 16.0 * u)
        end

        draw_icon(dl, it.icon, mx + 34.0 * u, iy + rh * 0.5, 11.0 * u, col)
        UI.textm(dl, 18, mx + 62.0 * u, iy + rh * 0.5, col, it.label)

        if clicked then
            run = it.fn
        end
    end

    imgui.SetCursorScreenPos(V2(wp.x, wp.y))
    local bg = UI.btn('##menubg', W, H, true)

    UI.lock = was

    if run ~= nil then
        ui.menu = nil
        run()
    elseif bg then
        ui.menu = nil
    end
end

---------------------------------------------------------------------
-- страница «Недавние»
---------------------------------------------------------------------

function UI.page_recents(u, wp)
    local dl = imgui.GetWindowDrawList()
    local P = UI.P

    UI.textm(dl, 26, wp.x + 40.0 * u, wp.y + 82.0 * u, UI.W, T('Recent', 'Недавние'))

    local list = {}
    for _, id in ipairs(recent) do
        local a = UI.amap[id]
        if a ~= nil then
            list[#list + 1] = a
        end
    end

    if #list == 0 then
        UI.textc(dl, 20, wp.x + DW * u * 0.5, wp.y + 300.0 * u, UI.WD, T('No recent apps', 'Нет недавних приложений'))
        return
    end

    local n = math.min(#list, 4)
    local cw, chh, gap = 210.0 * u, 340.0 * u, 24.0 * u
    local total = n * cw + (n - 1) * gap
    local x0 = wp.x + (DW * u - total) * 0.5
    local y0 = wp.y + 112.0 * u
    local pick, drop = nil, nil

    for i = 1, n do
        local a = list[i]
        local cx = x0 + (i - 1) * (cw + gap)

        UI.glass(dl, cx, y0, cx + cw, y0 + chh, 22.0 * u, true)

        imgui.SetCursorScreenPos(V2(cx + cw - 46.0 * u, y0 + 10.0 * u))
        if UI.btn('##rx' .. i, 36.0 * u, 36.0 * u) then
            drop = a.id
        end

        imgui.SetCursorScreenPos(V2(cx, y0))
        local clicked = UI.btn('##rc' .. i, cw, chh)

        UI.tile(dl, cx + 34.0 * u, y0 + 32.0 * u, 40.0 * u, a.icon, a.cidx, 1.0, false, nil)
        UI.textm(dl, 18, cx + 62.0 * u, y0 + 32.0 * u, P.txt, UI.fit(a.name, 18, cw - 62.0 * u - 50.0 * u))
        draw_icon(dl, 'close', cx + cw - 28.0 * u, y0 + 28.0 * u, 7.0 * u, P.dim)

        UI.tile(dl, cx + cw * 0.5, y0 + chh * 0.46, 110.0 * u, a.icon, a.cidx, UI.app_on(a) and 1.0 or 0.5, false, UI.app_badge(a))

        local st = a.sys and T('System app', 'Системное приложение') or (UI.status(a))
        UI.textc(dl, 15, cx + cw * 0.5, y0 + chh * 0.46 + 84.0 * u, P.dim, UI.fit(st, 15, cw - 20.0 * u))

        if clicked then
            pick = a
        end
    end

    if drop ~= nil then
        for i = #recent, 1, -1 do
            if recent[i] == drop then
                table.remove(recent, i)
            end
        end
        save_config()
    end

    local pbw = 240.0 * u
    imgui.SetCursorScreenPos(V2(wp.x + (DW * u - pbw) * 0.5, wp.y + 482.0 * u))
    if UI.pill('##rcall', T('Close all', 'Закрыть все'), pbw, 52.0 * u, V4(1.0, 1.0, 1.0, 0.30), V4(0.0, 0.0, 0.0, 0.40),
        UI.W, 26.0 * u, nil, math.max(1.5, 2.0 * u)) then
        for i = #recent, 1, -1 do
            recent[i] = nil
        end
        save_config()
    end

    if pick ~= nil then
        UI.open_app(pick)
    end
end

---------------------------------------------------------------------
-- страница приложения-скрипта
---------------------------------------------------------------------

function UI.entry_view(a)
    local u = cur_u
    local P = UI.P

    local dl, x, y, w, h = UI.row(104)
    UI.tile(dl, x + 62.0 * u, y + h * 0.5, 76.0 * u, a.icon, a.cidx, 1.0, false, UI.app_badge(a))
    UI.textm(dl, 26, x + 122.0 * u, y + 36.0 * u, P.txt, UI.fit(a.name, 26, w - 146.0 * u))

    local st_text, st_col = UI.status(a)
    dl:AddCircleFilled(V2(x + 128.0 * u, y + 72.0 * u), 5.0 * u, UI.cv(st_col), 14)
    UI.textm(dl, 16, x + 142.0 * u, y + 72.0 * u, st_col, UI.fit(st_text, 16, w - 166.0 * u))
    UI.row_end(x, y, w, h)

    local bw, bh = (UI.rw - 12.0 * u) * 0.5, 54.0 * u
    local p = imgui.GetCursorScreenPos()
    local on = is_enabled(a.id)

    local web = (a.url ~= nil and a.url ~= '')

    if UI.button('##eopen', web and T('Open site', 'Открыть сайт') or T('Open menu', 'Открыть меню'), p.x, p.y, bw, bh, 'primary', 'play') then
        if web then
            UI.open_web(a)
        else
            open_entry(a)
        end
    end

    if web then
        if UI.button('##ecopy', T('Open in Chrome', 'Открыть в Chrome'), p.x + bw + 12.0 * u, p.y, bw, bh, 'ghost', 'fwd') then
            open_entry(a)
        end
    elseif UI.button('##etog', on and T('Disable', 'Выключить') or T('Enable', 'Включить'), p.x + bw + 12.0 * u, p.y, bw, bh,
        on and 'ghost' or 'ok', 'power') then
        toggle_entry(a)
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, bh))

    p = imgui.GetCursorScreenPos()
    if UI.button('##edock', is_fav(a.id) and T('Remove from dock', 'Убрать из дока') or T('Add to dock', 'В док'),
        p.x, p.y, bw, bh, 'ghost', 'star') then
        UI.toggle_dock(a)
    end

    local removed = false
    if UI.button('##eedit', T('Edit', 'Изменить'), p.x + bw + 12.0 * u, p.y, bw, bh, 'ghost', 'gear') then
        UI.begin_edit(a)
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, bh))

    if a.builtin then
        p = imgui.GetCursorScreenPos()
        if UI.button('##edel', T('Remove from list', 'Убрать из списка'), p.x, p.y, bw, bh, 'danger', 'trash') then
            removed = true
        end
        imgui.SetCursorScreenPos(p)
        imgui.Dummy(V2(UI.rw, bh))
    end

    if removed then
        UI.remove_app(a)
        return
    end

    local function info(label, value, small)
        local d2, x2, y2, w2, h2 = UI.row(54)
        local sz = small and 14 or 17
        UI.textm(d2, 16, x2 + 22.0 * u, y2 + h2 * 0.5, P.dim, label)
        UI.textr(d2, sz, x2 + w2 - 22.0 * u, y2 + h2 * 0.5, P.txt, UI.fit(value, sz, w2 - 66.0 * u - UI.tw(label, 16)))
        UI.row_end(x2, y2, w2, h2)
    end

    if web then
        local shown = a.url
        if #shown > 48 then
            shown = shown:sub(1, 45) .. '...'
        end
        info(T('Link', 'Ссылка'), shown, true)
        info(T('Tabs', 'Вкладки'), tostring(#parse_tabs(a.url)))
        return
    end

    info(T('Command', 'Команда'), (a.cmd ~= nil and a.cmd ~= '') and a.cmd or '-')
    info(T('Version', 'Версия'), tostring(a.ver or '-'))

    local path = tostring(a.path or '')
    if path ~= '' then
        if #path > 44 then
            path = '...' .. path:sub(-41)
        end
        info(T('File', 'Файл'), path, true)
    end

    info(T('About', 'О скрипте'), T(a.en or '', a.ru or ''))

    if a.cmds ~= nil and #a.cmds > 0 then
        local shown = {}
        for i = 1, math.min(5, #a.cmds) do
            shown[#shown + 1] = '/' .. a.cmds[i]
        end
        UI.note(T('Commands found in the file: ', 'Команды в файле скрипта: ') .. table.concat(shown, '  '))
    end
end

-- выбор иконки: встроенные значки + свои картинки; возвращает выбранное значение или nil
function UI.icon_picker(prefix, cur, ci)
    local u = cur_u
    local P = UI.P
    local dl = imgui.GetWindowDrawList()
    local picked = nil
    local per = 9
    local cell = UI.rw / per

    local function grid(list, pre)
        local gp = imgui.GetCursorScreenPos()

        for i, val in ipairs(list) do
            local col, row = (i - 1) % per, math.floor((i - 1) / per)
            local cx, cy = gp.x + (col + 0.5) * cell, gp.y + (row + 0.5) * cell

            imgui.SetCursorScreenPos(V2(cx - cell * 0.5, cy - cell * 0.5))
            if UI.btn(prefix .. pre .. i, cell, cell) then
                picked = val
            end

            if cur == val then
                outline(dl, V2(cx - cell * 0.47, cy - cell * 0.47), V2(cx + cell * 0.47, cy + cell * 0.47), P.acc, 16.0 * u, 3.0 * u)
            end

            UI.tile(dl, cx, cy, cell * 0.70, val, ci, 1.0, false, nil)
        end

        imgui.SetCursorScreenPos(gp)
        imgui.Dummy(V2(UI.rw, math.max(1, math.ceil(#list / per)) * cell))
    end

    UI.label(T('ICON', 'ИКОНКА'))
    grid(UI.ICONS, 'g')

    UI.label(T('YOUR IMAGES AS ICONS', 'СВОИ КАРТИНКИ КАК ИКОНКИ'))

    local imgs = {}
    for i, name in ipairs(UI.ifiles) do
        if i > 36 then
            break
        end
        imgs[#imgs + 1] = 'img:' .. name
    end

    if #imgs == 0 then
        UI.note(T('No images yet. Tap \"Import from phone\" or put .png/.jpg files into: ',
            'Картинок пока нет. Нажми «Импорт с телефона» или положи .png/.jpg в папку: ') .. UI.ICON_DIR, 14)
    else
        grid(imgs, 'i')

        if #UI.ifiles > 36 then
            UI.note(string.format(T('Showing 36 of %d images.', 'Показано 36 из %d картинок.'), #UI.ifiles), 14)
        end
    end

    local hw = (UI.rw - 12.0 * u) * 0.5
    local p = imgui.GetCursorScreenPos()
    local imp = false

    if UI.button(prefix .. 'imp', T('Import from phone', 'Импорт с телефона'), p.x, p.y, hw, 50.0 * u, 'primary', 'folder') then
        imp = true
    end

    if UI.button(prefix .. 'rf', T('Refresh list', 'Обновить список'), p.x + hw + 12.0 * u, p.y, hw, 50.0 * u, 'ghost', 'refresh') then
        UI.scan_icons()
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 50.0 * u))

    UI.note(T('Tip: square images 256-512 px work best.', 'Совет: лучше всего квадратные картинки 256-512 px.'), 14)

    if imp then
        ui.imp_target = 'icon'
        UI.nav('sys_import')
    end

    return picked
end

-- выбор цвета плитки (1..8); возвращает номер или nil
function UI.color_picker(prefix, cur)
    local u = cur_u
    local dl = imgui.GetWindowDrawList()
    local chosen = nil

    UI.label(T('COLOR', 'ЦВЕТ'))
    local sp = imgui.GetCursorScreenPos()
    local cs = UI.rw / 8.0

    for i = 1, 8 do
        local cx, cy = sp.x + (i - 0.5) * cs, sp.y + 24.0 * u
        local c = UI.TILE[i]

        imgui.SetCursorScreenPos(V2(cx - cs * 0.5, sp.y))
        if UI.btn(prefix .. i, cs, 48.0 * u) then
            chosen = i
        end

        dl:AddCircleFilled(V2(cx, cy), 17.0 * u, UI.c32(c[1], c[2], c[3], 1.0), 24)
        if cur == i then
            dl:AddCircle(V2(cx, cy), 22.0 * u, UI.cv(UI.W), 28, 3.0 * u)
        end
    end

    imgui.SetCursorScreenPos(sp)
    imgui.Dummy(V2(UI.rw, 48.0 * u))

    return chosen
end

function UI.entry_edit(a)
    local u = cur_u
    local P = UI.P

    local rh = 46.0 * u
    local p

    UI.label(T('NAME', 'НАЗВАНИЕ'))
    p = imgui.GetCursorScreenPos()
    UI.input('##ename', ui.ename, p.x, p.y, UI.rw, rh)

    if a.builtin then
        UI.note(T('Built-in app: you can change the name, icon and color. "Reset" restores the defaults.',
            'Встроенное приложение: можно менять название, иконку и цвет. «Сбросить» вернёт стандартный вид.'), 14)
    elseif a.url ~= nil and a.url ~= '' then
        UI.label(T('LINKS (TABS)', 'ССЫЛКИ (ВКЛАДКИ)'))
        p = imgui.GetCursorScreenPos()
        UI.input('##eurl', ui.eurl, p.x, p.y, UI.rw, rh)
    else
        UI.label(T('COMMAND', 'КОМАНДА'))
        p = imgui.GetCursorScreenPos()
        UI.input('##ecmd', ui.ecmd, p.x, p.y, UI.rw, rh)

        if a.cmds ~= nil and #a.cmds > 0 then
            UI.label(T('FOUND IN THE FILE (TAP TO USE)', 'НАЙДЕНО В ФАЙЛЕ (НАЖМИ, ЧТОБЫ ВЫБРАТЬ)'))

            local items = {}
            for _, c in ipairs(a.cmds) do
                items[#items + 1] = { c, '/' .. c }
            end

            local pk = UI.chips('##ecc', items, nil, 38.0 * u)
            if pk ~= nil then
                ffi.copy(ui.ecmd, ('/' .. pk):sub(1, 60))
            end
        end
    end

    local dl = imgui.GetWindowDrawList()

    local pk_icon = UI.icon_picker('##ei', ui.eicon, ui.ecolor)
    if pk_icon ~= nil then
        ui.eicon = pk_icon
    end

    local pk_col = UI.color_picker('##ecl', ui.ecolor)
    if pk_col ~= nil then
        ui.ecolor = pk_col
    end

    -- действия
    local tw3 = (UI.rw - 24.0 * u) / 3.0
    p = imgui.GetCursorScreenPos()
    local del = false

    if UI.button('##esave', T('Save', 'Сохранить'), p.x, p.y, tw3, 54.0 * u, 'primary', 'save') then
        UI.save_edit(a)
    end

    if UI.button('##ecancel', T('Cancel', 'Отмена'), p.x + tw3 + 12.0 * u, p.y, tw3, 54.0 * u, 'ghost', nil) then
        ui.edit = false
    end

    if UI.button('##edelete', a.builtin and T('Reset', 'Сбросить') or T('Delete', 'Удалить'), p.x + (tw3 + 12.0 * u) * 2.0, p.y, tw3, 54.0 * u,
        a.builtin and 'ghost' or 'danger', a.builtin and 'refresh' or 'trash') then
        del = true
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 54.0 * u))

    if del then
        if a.builtin then
            UI.reset_over(a)
        else
            UI.remove_app(a)
        end
    end
end

function UI.page_entry(u, wp, id)
    local a = UI.amap[id]
    if a == nil or (a.sys and not ui.edit) then
        UI.go_home()
        return
    end

    local dl = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local top = 0.0

    -- в режиме просмотра шапку заменяет большая карточка скрипта
    if ui.edit then
        UI.page_head(dl, ax, ay, a.icon, a.cidx, a.name, T('Editing', 'Редактирование'))
        top = 64.0 * u
    end

    UI.body_begin('##b_entry' .. ui.nid, ax, ay + top + (ui.edit and 0.0 or 8.0 * u), aw, ah - top - (ui.edit and 0.0 or 8.0 * u))
    if ui.edit then
        UI.entry_edit(a)
    else
        UI.entry_view(a)
    end
    UI.body_end()
end

---------------------------------------------------------------------
-- системное приложение «Скрипты»
---------------------------------------------------------------------

function UI.page_scripts(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local P = UI.P

    local entries = {}
    for _, a in ipairs(UI.apps) do
        if not a.sys then
            entries[#entries + 1] = a
        end
    end

    UI.page_head(dl0, ax, ay, 'grid', 1, T('Scripts', 'Скрипты'), string.format(T('%d in the list', '%d в списке'), #entries))
    UI.body_begin('##b_scripts' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    if #entries == 0 then
        UI.note(T('The list is empty. Open the "Add script" app.', 'Список пуст. Открой приложение «Добавить».'), 17)
    end

    local open_a, move_id, move_dir, toggle_a = nil, nil, 0, nil

    for i, a in ipairs(entries) do
        local dl, x, y, w, h = UI.row(72)
        local cy = y + h * 0.5
        local on = is_enabled(a.id)

        local xs = x + w - 20.0 * u - 60.0 * u
        if a.url == nil and UI.switch('##sw' .. a.id, xs, cy, on) then
            toggle_a = a
        end

        local bx = xs - 14.0 * u - 38.0 * u
        for k = 1, 2 do
            local kx = bx - (k - 1) * 44.0 * u
            local up = (k == 2)
            imgui.SetCursorScreenPos(V2(kx, cy - 19.0 * u))
            if UI.btn('##mv' .. k .. a.id, 38.0 * u, 38.0 * u) then
                move_id = a.id
                move_dir = up and -1 or 1
            end
            dl:AddCircleFilled(V2(kx + 19.0 * u, cy), 17.0 * u, UI.c32(0.5, 0.5, 0.6, 0.22), 20)
            draw_icon(dl, up and 'up' or 'down', kx + 19.0 * u, cy, 8.0 * u, P.txt)
        end

        imgui.SetCursorScreenPos(V2(x, y))
        if UI.btn('##srow' .. a.id, bx - 52.0 * u - x, h) then
            open_a = a
        end

        UI.tile(dl, x + 44.0 * u, cy, 46.0 * u, a.icon, a.cidx, on and 1.0 or 0.5, false, UI.app_badge(a))

        local st_text, st_col = UI.status(a)
        UI.textm(dl, 19, x + 80.0 * u, cy - 11.0 * u, P.txt, UI.fit(a.name, 19, bx - x - 140.0 * u))
        UI.textm(dl, 14, x + 80.0 * u, cy + 14.0 * u, st_col, UI.fit(st_text, 14, bx - x - 140.0 * u))

        UI.row_end(x, y, w, h)
    end

    if toggle_a ~= nil then
        toggle_entry(toggle_a)
    end

    if move_id ~= nil then
        UI.move_entry(move_id, move_dir)
    end

    UI.note(T('Tap a script to open its page. Arrows change the order of icons.', 'Нажми на скрипт, чтобы открыть его страницу. Стрелки меняют порядок иконок.'))

    local bw = (UI.rw - 12.0 * u) * 0.5
    local p = imgui.GetCursorScreenPos()

    if UI.button('##sreload', T('Reload modules', 'Перезагрузить модули'), p.x, p.y, bw, 54.0 * u, 'ghost', 'refresh') then
        reload_modules()
    end

    if UI.button('##sreset', T('Reset all', 'Сбросить всё'), p.x + bw + 12.0 * u, p.y, bw, 54.0 * u, 'danger', 'trash') then
        UI.nav('sys_reset')
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 54.0 * u))

    UI.body_end()

    if open_a ~= nil then
        UI.open_app(open_a)
    end
end

function UI.page_reset(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)

    UI.page_head(dl0, ax, ay, 'trash', 7, T('Reset everything?', 'Сбросить всё?'), nil)
    UI.body_begin('##b_reset' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    UI.text_card({
        T('Hub settings, theme, size, on/off switches and your list of scripts will return to defaults. The scripts keep their own settings.',
            'Настройки хаба, тема, размеры, переключатели и список своих скриптов вернутся к стандартным. Настройки самих скриптов не изменятся.')
    }, 18, T('WARNING', 'ВНИМАНИЕ'))

    local bw = (UI.rw - 12.0 * u) * 0.5
    local p = imgui.GetCursorScreenPos()
    local yes = false

    if UI.button('##ryes', T('Yes, reset', 'Да, сбросить'), p.x, p.y, bw, 56.0 * u, 'danger', 'trash') then
        yes = true
    end

    if UI.button('##rno', T('Cancel', 'Отмена'), p.x + bw + 12.0 * u, p.y, bw, 56.0 * u, 'ghost', nil) then
        UI.back()
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 56.0 * u))
    UI.body_end()

    if yes then
        reset_all()
        UI.go_home()
    end
end

---------------------------------------------------------------------
-- системное приложение «Добавить»
---------------------------------------------------------------------

function UI.page_add(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local P = UI.P

    UI.page_head(dl0, ax, ay, 'plus', 4, T('Add script', 'Добавить скрипт'), nil)
    UI.body_begin('##b_add' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    do
        local sp = imgui.GetCursorScreenPos()
        local kk = UI.seg('##addkind', sp.x, sp.y, UI.rw, 48.0 * u,
            { { 'script', T('Script', 'Скрипт') }, { 'web', T('Website', 'Сайт') } }, ui.add_kind)
        if kk ~= nil then
            ui.add_kind = kk
        end
        imgui.SetCursorScreenPos(sp)
        imgui.Dummy(V2(UI.rw, 48.0 * u))
    end

    local is_web = (ui.add_kind == 'web')

    if not is_web then
    UI.label(T('FOUND IN THE FOLDER', 'НАЙДЕНО В ПАПКЕ'))

    local dl, x, y, w, h = UI.row(78)
    draw_icon(dl, 'folder', x + 36.0 * u, y + h * 0.5, 15.0 * u, P.txt)
    UI.textm(dl, 18, x + 66.0 * u, y + 26.0 * u, P.txt, T('Scripts folder', 'Папка скриптов'))

    local dir_txt = cur_dir()
    if #dir_txt > 40 then
        dir_txt = '...' .. dir_txt:sub(-37)
    end
    UI.textm(dl, 14, x + 66.0 * u, y + 54.0 * u, P.dim, dir_txt)

    local chg = false
    if UI.button('##addchg', T('Change', 'Сменить'), x + w - 190.0 * u, y + 15.0 * u, 172.0 * u, 48.0 * u, 'ghost', 'folder') then
        chg = true
    end
    UI.row_end(x, y, w, h)

    if chg then
        UI.nav('sys_settings')
        browse_open()
    end

    if #file_list == 0 then
        UI.note(T('No new scripts in this folder (or it cannot be read). Change the folder or add one manually below.',
            'В этой папке нет новых скриптов (или её не удалось прочитать). Смени папку или добавь вручную ниже.'), 16)
    else
        UI.note(string.format(T('Found: %d. Tap LOAD to add a script.', 'Найдено: %d. Нажми «Загрузить», чтобы добавить скрипт.'), #file_list), 16)

        if norm_path(cur_dir()) ~= norm_path(SCRIPTS_DIR) then
            UI.note(T('Scripts from another folder are copied to the neoMloader folder.',
                'Скрипты из другой папки копируются в папку neoMloader.'), 15)
        end
    end

    local load_item = nil
    for _, item in ipairs(file_list) do
        local d2, x2, y2, w2, h2 = UI.row(72)
        local cy = y2 + h2 * 0.5
        local info = file_cache[item.key] or { cmds = {} }
        local title = info.name or (item.file:gsub('%.[Ll][Uu][Aa][Cc]?$', ''))

        if UI.button('##ld' .. item.key, T('Load', 'Загрузить'), x2 + w2 - 192.0 * u, cy - 24.0 * u, 174.0 * u, 48.0 * u, 'ok', 'plus') then
            load_item = item
        end

        UI.tile(d2, x2 + 44.0 * u, cy, 46.0 * u, item.kind == 'dir' and 'folder' or 'file', 5, 1.0, false, nil)
        UI.textm(d2, 19, x2 + 80.0 * u, cy - 11.0 * u, P.txt, UI.fit(title, 19, w2 - 300.0 * u))

        local sub = item.file .. (item.kind == 'dir' and '/' or '')
        if #info.cmds > 0 then
            local shown = {}
            for i = 1, math.min(3, #info.cmds) do
                shown[#shown + 1] = '/' .. info.cmds[i]
            end
            sub = sub .. '   ' .. table.concat(shown, ' ')
        end
        UI.textm(d2, 14, x2 + 80.0 * u, cy + 14.0 * u, P.dim, UI.fit(sub, 14, w2 - 300.0 * u))

        UI.row_end(x2, y2, w2, h2)
    end

    if load_item ~= nil then
        load_script(load_item)
    end
    end -- not is_web

    UI.label(is_web and T('NEW WEBSITE APP', 'НОВОЕ ПРИЛОЖЕНИЕ-САЙТ') or T('ADD MANUALLY', 'ДОБАВИТЬ ВРУЧНУЮ'))

    local p = imgui.GetCursorScreenPos()
    UI.input('##addname', ui.name, p.x, p.y, UI.rw, 46.0 * u)
    if trim(ffi.string(ui.name)) == '' then
        UI.textm(imgui.GetWindowDrawList(), 17, p.x + 20.0 * u, p.y + 23.0 * u, P.dim, T('Name', 'Название'))
    end

    if is_web then
        p = imgui.GetCursorScreenPos()
        UI.input('##addurl', ui.url, p.x, p.y, UI.rw, 46.0 * u)
        if trim(ffi.string(ui.url)) == '' then
            UI.textm(imgui.GetWindowDrawList(), 17, p.x + 20.0 * u, p.y + 23.0 * u, P.dim, T('Links: Forum=forum.example.com Site=example.com', 'Ссылки: Форум=forum.example.com Сайт=example.com'))
        end
        UI.note(T('Opens inside the tablet (webviews library). Several links separated by spaces become tabs; name a tab like Name=link.',
            'Открывается прямо в планшете (библиотека webviews). Несколько ссылок через пробел станут вкладками; название вкладки: Название=ссылка.'), 14)
    else
        p = imgui.GetCursorScreenPos()
        UI.input('##addcmd', ui.cmd, p.x, p.y, UI.rw, 46.0 * u)
        if trim(ffi.string(ui.cmd)) == '' then
            UI.textm(imgui.GetWindowDrawList(), 17, p.x + 20.0 * u, p.y + 23.0 * u, P.dim, T('Menu command (e.g. /myscript)', 'Команда меню (например /myscript)'))
        end
    end

    local pk_icon = UI.icon_picker('##ai', ui.aicon, ui.acolor)
    if pk_icon ~= nil then
        ui.aicon = pk_icon
    end

    local pk_col = UI.color_picker('##acl', ui.acolor)
    if pk_col ~= nil then
        ui.acolor = pk_col
    end

    p = imgui.GetCursorScreenPos()
    if UI.button('##addok', T('Add', 'Добавить'), p.x, p.y, UI.rw, 54.0 * u, 'primary', 'plus') then
        add_manual()
    end
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 54.0 * u))

    local hid = {}
    for _, b in ipairs(BUILTIN) do
        if hidden[b.id] then
            hid[#hid + 1] = b
        end
    end

    if #hid > 0 then
        UI.label(T('REMOVED BUILT-IN SCRIPTS', 'УБРАННЫЕ ВСТРОЕННЫЕ СКРИПТЫ'))
        for _, b in ipairs(hid) do
            p = imgui.GetCursorScreenPos()
            if UI.button('##rs' .. b.id, T('Restore ', 'Вернуть ') .. b.name, p.x, p.y, UI.rw, 50.0 * u, 'ghost', 'refresh') then
                hidden[b.id] = false
                save_config()
                refresh_status()
                toast(T('Restored', 'Возвращено'))
            end
            imgui.SetCursorScreenPos(p)
            imgui.Dummy(V2(UI.rw, 50.0 * u))
        end
    end

    UI.body_end()
end

---------------------------------------------------------------------
-- системное приложение «Настройки»
---------------------------------------------------------------------

function UI.settings_browse()
    local u = cur_u
    local P = UI.P

    UI.label(T('CHOOSE A FOLDER', 'ВЫБОР ПАПКИ'))

    local p = imgui.GetCursorScreenPos()
    UI.input('##brpath', ui.brpath, p.x, p.y, UI.rw, 46.0 * u)

    local hw = (UI.rw - 12.0 * u) * 0.5

    p = imgui.GetCursorScreenPos()
    if UI.button('##brgo', T('Go to path', 'Перейти по пути'), p.x, p.y, hw, 50.0 * u, 'primary', 'play') then
        browse_to(ffi.string(ui.brpath))
    end
    if UI.button('##brup', T('Up', 'Вверх'), p.x + hw + 12.0 * u, p.y, hw, 50.0 * u, 'ghost', 'back') then
        browse_up()
    end
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 50.0 * u))

    p = imgui.GetCursorScreenPos()
    if UI.button('##brhome', 'neoMloader', p.x, p.y, hw, 50.0 * u, 'ghost', 'folder') then
        browse_to(SCRIPTS_DIR)
    end
    if UI.button('##brsd', T('Phone storage', 'Память телефона'), p.x + hw + 12.0 * u, p.y, hw, 50.0 * u, 'ghost', 'folder') then
        browse_to('/storage/emulated/0')
    end
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 50.0 * u))

    UI.note(T('Current folder: ', 'Текущая папка: ') .. br.path, 15)
    UI.note(string.format(T('Subfolders: %d   .lua files: %d', 'Папок: %d   файлов .lua: %d'), #br.dirs, #br.files), 15)

    p = imgui.GetCursorScreenPos()
    local sel = UI.button('##brsel', T('Select this folder', 'Выбрать эту папку'), p.x, p.y, UI.rw, 56.0 * u, 'ok', 'save')
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 56.0 * u))

    if sel then
        select_dir(br.path)
        return
    end

    UI.label(T('SUBFOLDERS', 'ПОДПАПКИ'))

    if #br.dirs == 0 then
        UI.note(T('No subfolders (or access is denied).', 'Подпапок нет (или нет доступа).'), 15)
    end

    local enter = nil
    for i, name in ipairs(br.dirs) do
        local dl, x, y, w, h = UI.row(52)
        imgui.SetCursorScreenPos(V2(x, y))
        if UI.btn('##brd' .. i, w, h) then
            enter = name
        end
        draw_icon(dl, 'folder', x + 34.0 * u, y + h * 0.5, 13.0 * u, P.txt)
        UI.textm(dl, 18, x + 62.0 * u, y + h * 0.5, P.txt, UI.fit(name, 18, w - 90.0 * u))
        UI.row_end(x, y, w, h)
    end

    if enter ~= nil then
        browse_enter(enter)
    end

    if #br.files > 0 then
        UI.label(T('.LUA FILES HERE', 'ФАЙЛЫ .LUA В ПАПКЕ'))
        UI.text_card(br.files, 15, nil)
    end
end

function UI.settings_main()
    local u = cur_u
    local P = UI.P

    -- строка с иконкой и подписью; возвращает dl, x, y, w, h
    local function head(hd, icon, label)
        local dl, x, y, w, h = UI.row(hd)
        draw_icon(dl, icon, x + 38.0 * u, y + 33.0 * u, 14.0 * u, P.txt)
        UI.textm(dl, 19, x + 68.0 * u, y + 33.0 * u, P.txt, label)
        return dl, x, y, w, h
    end

    -- тема
    do
        local dl, x, y, w, h = head(66, 'palette', T('Theme', 'Тема'))
        local ch = UI.seg('##sthm', x + w - 398.0 * u, y + 11.0 * u, 380.0 * u, 44.0 * u, {
            { 'dark', T('Dark', 'Тёмная') }, { 'light', T('Light', 'Светлая') }, { 'custom', T('Custom', 'Кастом') }
        }, cfg.theme)
        UI.row_end(x, y, w, h)
        if ch ~= nil then
            set_theme(ch)
        end
    end

    if cfg.theme == 'custom' then
        local dl, x, y, w, h = head(166, 'palette', T('Accent color', 'Цвет акцента'))
        dl:AddRectFilled(V2(x + w - 94.0 * u, y + 13.0 * u), V2(x + w - 22.0 * u, y + 53.0 * u),
            UI.c32(cfg.cr, cfg.cg, cfg.cb, 1.0), 12.0 * u)

        for i, ch in ipairs({ { 'R', 'cr' }, { 'G', 'cg' }, { 'B', 'cb' } }) do
            local yy = y + 76.0 * u + (i - 1) * 30.0 * u
            UI.textm(dl, 15, x + 36.0 * u, yy, P.dim, ch[1])
            local v, _, rel = UI.slider('##acc' .. ch[1], x + 70.0 * u, yy, w - 110.0 * u, 9.0 * u, cfg[ch[2]], 0.0, 1.0)
            cfg[ch[2]] = v
            if rel then
                save_config()
            end
        end
        UI.row_end(x, y, w, h)
    end

    -- размер интерфейса
    do
        local dl, x, y, w, h = head(66, 'expand', '')
        local shown = ui.sz_tmp or cfg.menu_scale
        UI.textm(dl, 19, x + 68.0 * u, y + 33.0 * u, P.txt,
            T('Interface size ', 'Размер интерфейса ') .. math.floor(shown * 100.0 + 0.5) .. '%')
        local sv, sact, srel = UI.slider('##uisz', x + w - 310.0 * u, y + 33.0 * u, 270.0 * u, 9.0 * u, shown, 0.5, 1.4)
        UI.row_end(x, y, w, h)

        if sact then
            ui.sz_tmp = sv
        end
        if srel then
            cfg.menu_scale = math.floor((ui.sz_tmp or sv) * 100.0 + 0.5) / 100.0
            ui.sz_tmp = nil
            save_config()
        end
    end

    -- размер текста
    do
        local dl, x, y, w, h = head(66, 'expand', '')
        UI.textm(dl, 19, x + 68.0 * u, y + 33.0 * u, P.txt,
            T('Text size ', 'Размер текста ') .. math.floor(cfg.text_scale * 100.0 + 0.5) .. '%')
        local tv, _, trel = UI.slider('##txsz', x + w - 310.0 * u, y + 33.0 * u, 270.0 * u, 9.0 * u, cfg.text_scale, 0.6, 1.6)
        cfg.text_scale = math.floor(tv * 100.0 + 0.5) / 100.0
        UI.row_end(x, y, w, h)
        if trel then
            save_config()
        end
    end

    -- язык
    do
        local dl, x, y, w, h = head(66, 'file', T('Language', 'Язык'))
        local ch = UI.seg('##slang', x + w - 218.0 * u, y + 11.0 * u, 200.0 * u, 44.0 * u,
            { { 'ru', 'RU' }, { 'en', 'EN' } }, cfg.lang)
        UI.row_end(x, y, w, h)
        if ch ~= nil then
            cfg.lang = ch
            save_config()
        end
    end

    -- профиль
    do
        local dl, x, y, w, h = head(66, 'person', T('Profile name', 'Имя профиля'))
        if UI.input('##sprof', ui.prof, x + 300.0 * u, y + 11.0 * u, w - 318.0 * u, 44.0 * u) then
            cfg.profile = ffi.string(ui.prof)
        end
        UI.row_end(x, y, w, h)
    end

    -- часовой пояс
    do
        local dl, x, y, w, h = head(66, 'clock', T('Time zone (UTC)', 'Часовой пояс (UTC)'))
        local off = math.floor(cfg.utc_offset)
        local step = nil

        for k = 1, 2 do
            local bx = (k == 1) and (x + w - 212.0 * u) or (x + w - 62.0 * u)
            imgui.SetCursorScreenPos(V2(bx, y + 11.0 * u))
            if UI.btn('##utc' .. k, 44.0 * u, 44.0 * u) then
                step = (k == 1) and -1 or 1
            end
            dl:AddCircleFilled(V2(bx + 22.0 * u, y + 33.0 * u), 20.0 * u, UI.c32(0.5, 0.5, 0.6, 0.24), 22)
            dl:AddLine(V2(bx + 12.0 * u, y + 33.0 * u), V2(bx + 32.0 * u, y + 33.0 * u), UI.cv(P.txt), math.max(2.0, 2.4 * u))
            if k == 2 then
                dl:AddLine(V2(bx + 22.0 * u, y + 23.0 * u), V2(bx + 22.0 * u, y + 43.0 * u), UI.cv(P.txt), math.max(2.0, 2.4 * u))
            end
        end

        UI.textc(dl, 19, x + w - 137.0 * u, y + 33.0 * u, P.txt, (off >= 0 and '+' or '') .. tostring(off))
        UI.row_end(x, y, w, h)

        if step ~= nil then
            cfg.utc_offset = clamp(off + step, -12, 14)
            save_config()
        end
    end

    -- переключатели
    local function toggle_row(icon, label, desc, value, id)
        local dl, x, y, w, h = head(desc and 78 or 66, icon, label)
        if desc ~= nil then
            UI.textm(dl, 14, x + 68.0 * u, y + 58.0 * u, P.dim, UI.fit(desc, 14, w - 190.0 * u))
        end
        local clicked = UI.switch(id, x + w - 82.0 * u, y + 33.0 * u, value)
        UI.row_end(x, y, w, h)
        return clicked
    end

    if toggle_row('refresh', T('Auto-update', 'Автообновление'),
        T('A higher version in the folder replaces the old one', 'Версия выше в папке заменяет старую'), cfg.auto_update, '##sau') then
        cfg.auto_update = not cfg.auto_update
        save_config()
    end

    if toggle_row('play', T('Quick launch', 'Быстрый запуск'),
        T('Tap on an icon opens the script menu at once', 'Нажатие на иконку сразу открывает меню скрипта'), cfg.quick, '##sql') then
        cfg.quick = not cfg.quick
        save_config()
    end

    -- папка скриптов
    do
        local dl, x, y, w, h = UI.row(82)
        local open_b = false

        imgui.SetCursorScreenPos(V2(x, y))
        if UI.btn('##sfolder', w, h) then
            open_b = true
        end

        draw_icon(dl, 'folder', x + 38.0 * u, y + 28.0 * u, 14.0 * u, P.txt)
        UI.textm(dl, 19, x + 68.0 * u, y + 28.0 * u, P.txt, T('Scripts folder', 'Папка скриптов'))
        UI.textr(dl, 16, x + w - 24.0 * u, y + 28.0 * u, P.acc, tostring(#file_list))

        local dir_txt = cur_dir()
        if #dir_txt > 52 then
            dir_txt = '...' .. dir_txt:sub(-49)
        end
        UI.textm(dl, 14, x + 68.0 * u, y + 58.0 * u, P.dim, dir_txt)
        UI.row_end(x, y, w, h)

        if open_b then
            browse_open()
        end
    end

    -- конфигурация
    do
        local dl, x, y, w, h = head(138, 'gear', T('Configuration', 'Конфигурация'))
        local hw = (w - 56.0 * u) * 0.5

        if UI.button('##sexp', T('Export settings', 'Экспорт настроек'), x + 18.0 * u, y + 66.0 * u, hw, 56.0 * u, 'ghost', 'doc') then
            export_settings()
        end
        if UI.button('##simp', T('Import settings', 'Импорт настроек'), x + 38.0 * u + hw, y + 66.0 * u, hw, 56.0 * u, 'ghost', 'import') then
            import_settings()
        end
        UI.row_end(x, y, w, h)
    end

    local hw = (UI.rw - 12.0 * u) * 0.5
    local p = imgui.GetCursorScreenPos()

    if UI.button('##sdef', T('neoMloader folder', 'Папка neoMloader'), p.x, p.y, hw, 54.0 * u, 'ghost', 'folder') then
        select_dir(SCRIPTS_DIR)
    end
    if UI.button('##srst', T('Reset settings', 'Сбросить настройки'), p.x + hw + 12.0 * u, p.y, hw, 54.0 * u, 'danger', 'trash') then
        reset_settings()
    end
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 54.0 * u))

    UI.note(T('Font: ', 'Шрифт: ') .. tostring(cfg.font_used), 14)
end

function UI.page_settings(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)

    UI.page_head(dl0, ax, ay, 'gear', 8, T('Settings', 'Настройки'), nil)
    UI.body_begin('##b_set' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    if ui.browse then
        UI.settings_browse()
    else
        UI.settings_main()
    end

    UI.body_end()
end

---------------------------------------------------------------------
-- системное приложение «Обои»
---------------------------------------------------------------------

function UI.thumbs(prefix, n, cols, ratio, cell_fn)
    local u = cur_u
    local gap = 12.0 * u
    local tw = (UI.rw - gap * (cols - 1)) / cols
    local th = tw * ratio
    local ch = th + 30.0 * u
    local p = imgui.GetCursorScreenPos()
    local pick = nil

    for i = 1, n do
        local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
        local x, y = p.x + col * (tw + gap), p.y + row * (ch + gap)

        imgui.SetCursorScreenPos(V2(x, y))
        if UI.btn(prefix .. i, tw, ch) then
            pick = i
        end

        cell_fn(i, x, y, tw, th)
    end

    local rows = math.ceil(n / cols)
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, math.max(1.0, rows * (ch + gap) - gap)))

    return pick
end

function UI.fx_label(kind)
    for _, k in ipairs(UI.FX_KINDS) do
        if k[1] == kind then
            return T(k[2], k[3])
        end
    end

    return kind
end

function UI.page_wall(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local P = UI.P

    UI.page_head(dl0, ax, ay, 'image', 2, T('Wallpapers', 'Обои'), nil)
    UI.body_begin('##b_wall' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    -- текущие обои
    do
        local dl, x, y, w, h = UI.row(204)
        local wall, tex = UI.cur_wall()
        local pw, ph = 290.0 * u, 174.0 * u
        local uv0, uv1 = nil, nil

        if tex ~= nil then
            uv0, uv1 = UI.cover(tex, pw, ph)
        end

        UI.draw_wall(dl, x + 16.0 * u, y + 15.0 * u, pw, ph, 18.0 * u, wall, tex and tex.tex or nil, uv0, uv1)
        outline(dl, V2(x + 16.0 * u, y + 15.0 * u), V2(x + 16.0 * u + pw, y + 15.0 * u + ph), V4(1.0, 1.0, 1.0, 0.28), 18.0 * u, math.max(1.5, 2.0 * u))

        local tx = x + pw + 44.0 * u
        local nm = (cfg.wall_img ~= '' and tex ~= nil) and cfg.wall_img or T(wall.en, wall.ru)
        UI.textm(dl, 24, tx, y + 38.0 * u, P.txt, UI.fit(nm, 24, w - pw - 70.0 * u))
        UI.textm(dl, 16, tx, y + 70.0 * u, P.dim, T('Effect: ', 'Эффект: ') .. (cfg.fx and UI.fx_label(UI.fx_kind()) or T('off', 'выкл')))

        local el = T('Effects', 'Эффекты')
        UI.textm(dl, 19, tx, y + 118.0 * u, P.txt, el)

        local flip = UI.switch('##fxsw', tx + UI.tw(el, 19) + 22.0 * u, y + 118.0 * u, cfg.fx)

        if ui.fx_off and cfg.fx then
            UI.textm(dl, 14, tx, y + 154.0 * u, YEL, UI.fit(T('Turned off automatically: low FPS', 'Отключены автоматически: низкий FPS'), 14, w - pw - 70.0 * u))
        end

        UI.row_end(x, y, w, h)

        if flip then
            cfg.fx = not cfg.fx
            ui.fx_off = false
            save_config()
        end
    end

    -- пресеты
    UI.label(T('PRESETS', 'ПРЕСЕТЫ'))

    local pick = UI.thumbs('##wp', #UI.WALLS, 4, 0.5, function(i, x, y, tw, th)
        local dl = imgui.GetWindowDrawList()
        local w = UI.WALLS[i]

        UI.draw_wall(dl, x, y, tw, th, 14.0 * u, w, nil, nil, nil)

        if cfg.wall_img == '' and clamp(math.floor(cfg.wall), 1, #UI.WALLS) == i then
            outline(dl, V2(x, y), V2(x + tw, y + th), P.acc, 14.0 * u, math.max(2.5, 3.5 * u))
        else
            outline(dl, V2(x, y), V2(x + tw, y + th), V4(1.0, 1.0, 1.0, 0.18), 14.0 * u, math.max(1.0, 1.4 * u))
        end

        UI.textc(dl, 15, x + tw * 0.5, y + th + 16.0 * u, UI.W, T(w.en, w.ru))
    end)

    if pick ~= nil then
        cfg.wall = pick
        cfg.wall_img = ''
        ui.fx_off = false
        save_config()
    end

    -- свои картинки
    UI.label(T('YOUR IMAGES', 'СВОИ КАРТИНКИ'))
    UI.note(T('Put .png or .jpg files into the folder below and tap Refresh: ', 'Положи .png или .jpg в папку ниже и нажми «Обновить»: ') .. UI.WALL_DIR, 14)

    local pick2 = UI.thumbs('##wi', #UI.wfiles, 4, 0.5, function(i, x, y, tw, th)
        local dl = imgui.GetWindowDrawList()
        local name = UI.wfiles[i]
        local t = UI.get_tex(UI.WALL_DIR .. '/' .. name)

        if t ~= nil then
            local uv0, uv1 = UI.cover(t, tw, th)
            UI.draw_wall(dl, x, y, tw, th, 14.0 * u, UI.WALLS[1], t.tex, uv0, uv1)
        else
            UI.glass(dl, x, y, x + tw, y + th, 14.0 * u, false)
            draw_icon(dl, 'image', x + tw * 0.5, y + th * 0.5, 16.0 * u, P.dim)
        end

        if cfg.wall_img == name then
            outline(dl, V2(x, y), V2(x + tw, y + th), P.acc, 14.0 * u, math.max(2.5, 3.5 * u))
        else
            outline(dl, V2(x, y), V2(x + tw, y + th), V4(1.0, 1.0, 1.0, 0.18), 14.0 * u, math.max(1.0, 1.4 * u))
        end

        UI.textc(dl, 14, x + tw * 0.5, y + th + 16.0 * u, UI.W, UI.fit(name, 14, tw - 6.0 * u))
    end)

    if pick2 ~= nil then
        if UI.get_tex(UI.WALL_DIR .. '/' .. UI.wfiles[pick2]) ~= nil then
            cfg.wall_img = UI.wfiles[pick2]
            save_config()
        else
            toast(T('Could not load the image', 'Не удалось загрузить картинку'))
        end
    end

    local p = imgui.GetCursorScreenPos()
    local hw = (UI.rw - 12.0 * u) * 0.5

    if UI.button('##wref', T('Refresh list', 'Обновить список'), p.x, p.y, hw, 50.0 * u, 'ghost', 'refresh') then
        UI.scan_walls()
    end

    if cfg.wall_img ~= '' and UI.button('##wnoimg', T('Use preset', 'Вернуть пресет'), p.x + hw + 12.0 * u, p.y, hw, 50.0 * u, 'ghost', 'back') then
        cfg.wall_img = ''
        save_config()
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 50.0 * u))

    p = imgui.GetCursorScreenPos()
    if UI.button('##wimp', T('Import image from phone', 'Импорт картинки с телефона'), p.x, p.y, UI.rw, 54.0 * u, 'primary', 'folder') then
        ui.imp_target = 'wall'
        UI.nav('sys_import')
    end
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 54.0 * u))

    do
        local dl, x, y, w, h = UI.row(66)
        UI.textm(dl, 19, x + 24.0 * u, y + 33.0 * u, P.txt, T('Dimming ', 'Затемнение ') .. math.floor(cfg.wall_dim * 100.0 + 0.5) .. '%')
        local dv, _, drel = UI.slider('##walldim', x + w - 310.0 * u, y + 33.0 * u, 270.0 * u, 9.0 * u, cfg.wall_dim, 0.0, 0.75)
        UI.row_end(x, y, w, h)

        cfg.wall_dim = math.floor(dv * 20.0 + 0.5) / 20.0
        if drel then
            save_config()
        end
    end

    -- эффекты
    UI.label(T('EFFECTS', 'ЭФФЕКТЫ'))

    local items = {}
    for _, k in ipairs(UI.FX_KINDS) do
        items[#items + 1] = { k[1], T(k[2], k[3]) }
    end

    local fk = UI.chips('##fxk', items, cfg.fx_kind, 42.0 * u)
    if fk ~= nil then
        cfg.fx_kind = fk
        ui.fx_off = false
        save_config()
    end

    do
        local dl, x, y, w, h = UI.row(66)
        UI.textm(dl, 19, x + 24.0 * u, y + 33.0 * u, P.txt, T('Amount ', 'Количество ') .. math.floor(cfg.fx_density * 100.0 + 0.5) .. '%')
        local dv, _, drel = UI.slider('##fxden', x + w - 310.0 * u, y + 33.0 * u, 270.0 * u, 9.0 * u, cfg.fx_density, 0.3, 1.8)
        UI.row_end(x, y, w, h)

        cfg.fx_density = math.floor(dv * 20.0 + 0.5) / 20.0
        if drel then
            save_config()
        end
    end

    do
        local dl, x, y, w, h = UI.row(78)
        UI.textm(dl, 19, x + 24.0 * u, y + 28.0 * u, P.txt, T('Auto-off on low FPS', 'Автоотключение при низком FPS'))
        UI.textm(dl, 14, x + 24.0 * u, y + 56.0 * u, P.dim, UI.fit(T('Effects turn off by themselves on a weak phone', 'Эффекты сами выключатся на слабом телефоне'), 14, w - 150.0 * u))
        local clicked = UI.switch('##fxauto', x + w - 82.0 * u, y + h * 0.5, cfg.fx_auto)
        UI.row_end(x, y, w, h)

        if clicked then
            cfg.fx_auto = not cfg.fx_auto
            save_config()
        end
    end

    UI.body_end()
end

---------------------------------------------------------------------
-- системное приложение «Обновления»
---------------------------------------------------------------------

function UI.page_updates(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local P = UI.P

    UI.page_head(dl0, ax, ay, 'refresh', 5, T('Updates', 'Обновления'),
        (#updates > 0) and string.format(T('Available: %d', 'Доступно: %d'), #updates) or T('All scripts are up to date', 'Все скрипты актуальны'))
    UI.body_begin('##b_upd' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    if ui.rollback then
        UI.label(T('ROLLBACK', 'ОТКАТ ВЕРСИЙ'))
        UI.note(T('Old versions moved aside by updates. Rolling back swaps the current version for the chosen one.',
            'Старые версии, убранные при обновлениях. Откат заменяет текущую версию выбранной.'), 15)

        if #archive == 0 then
            UI.note(T('The archive is empty: nothing to roll back.', 'Архив пуст: откатывать пока нечего.'), 16)
        end

        local roll = nil
        for i, it in ipairs(archive) do
            local dl, x, y, w, h = UI.row(70)
            local cy = y + h * 0.5

            if UI.button('##rb' .. i, T('Roll back', 'Откатить'), x + w - 200.0 * u, cy - 24.0 * u, 182.0 * u, 48.0 * u, 'primary', nil) then
                roll = it
            end

            UI.textm(dl, 19, x + 24.0 * u, cy - 10.0 * u, P.txt, UI.fit(it.name, 19, w - 260.0 * u))
            UI.textm(dl, 14, x + 24.0 * u, cy + 15.0 * u, P.dim, (it.ver == '0') and T('base', 'базовая') or ('v' .. it.ver))
            UI.row_end(x, y, w, h)
        end

        if roll ~= nil then
            rollback_to(roll)
        end

        local p = imgui.GetCursorScreenPos()
        if UI.button('##rbback', T('Back to updates', 'Назад к обновлениям'), p.x, p.y, UI.rw, 54.0 * u, 'ghost', 'back') then
            ui.rollback = false
        end
        imgui.SetCursorScreenPos(p)
        imgui.Dummy(V2(UI.rw, 54.0 * u))
    else
        -- версия хаба
        do
            local dl, x, y, w, h = UI.row(78)
            UI.textm(dl, 20, x + 24.0 * u, y + 28.0 * u, P.txt, T('Current version: v', 'Текущая версия: v') .. HUB_VERSION)
            UI.textm(dl, 14, x + 24.0 * u, y + 56.0 * u, P.dim, T('Scripts are checked in the neoMloader folder', 'Скрипты проверяются в папке neoMloader'))

            local chk = UI.button('##updchk', T('Check', 'Проверить'), x + w - 212.0 * u, y + 15.0 * u, 194.0 * u, 48.0 * u, 'primary', 'refresh')
            UI.row_end(x, y, w, h)

            if chk then
                check_updates(true)
                scan_archive()
            end
        end

        UI.label(T('AVAILABLE UPDATES', 'ДОСТУПНЫЕ ОБНОВЛЕНИЯ'))

        if #updates == 0 then
            local dl, x, y, w, h = UI.row(56)
            draw_icon(dl, 'refresh', x + 36.0 * u, y + h * 0.5, 12.0 * u, GRN)
            UI.textm(dl, 18, x + 62.0 * u, y + h * 0.5, GRN, T('All scripts are up to date', 'Все скрипты актуальны'))
            UI.row_end(x, y, w, h)
        end

        local to_apply = nil
        for i, up in ipairs(updates) do
            local dl, x, y, w, h = UI.row(70)
            local cy = y + h * 0.5

            if UI.button('##up' .. i, T('Update', 'Обновить'), x + w - 200.0 * u, cy - 24.0 * u, 182.0 * u, 48.0 * u, 'ok', nil) then
                to_apply = up
            end

            UI.textm(dl, 19, x + 24.0 * u, cy - 10.0 * u, P.txt, UI.fit(up.name, 19, w - 260.0 * u))
            UI.textm(dl, 14, x + 24.0 * u, cy + 15.0 * u, P.dim, ver_text(up.olds[1].ver) .. ' -> ' .. ver_text(up.newest.ver))
            UI.row_end(x, y, w, h)
        end

        if to_apply ~= nil then
            local moved = apply_update(to_apply)
            save_config()
            scan_updates()
            scan_archive()
            rescan_files()
            refresh_status()
            toast(string.format(T('Updated files: %d. Restart scripts', 'Обновлено файлов: %d. Перезапусти скрипты'), moved))
        end

        local hw = (UI.rw - 12.0 * u) * 0.5
        local p = imgui.GetCursorScreenPos()

        if UI.button('##updall', T('Update all', 'Обновить всё'), p.x, p.y, hw, 54.0 * u, 'ok', 'refresh') then
            if #updates == 0 then
                toast(T('Nothing to update', 'Обновлять нечего'))
            else
                local _, _, count = apply_all_updates()
                toast(string.format(T('Updated: %d. Restart scripts', 'Обновлено: %d. Перезапусти скрипты'), count))
            end
        end

        if UI.button('##updrb', T('Roll back an update', 'Откатить обновление'), p.x + hw + 12.0 * u, p.y, hw, 54.0 * u, 'ghost', 'back') then
            ui.rollback = true
            scan_archive()
        end

        imgui.SetCursorScreenPos(p)
        imgui.Dummy(V2(UI.rw, 54.0 * u))

        do
            local dl, x, y, w, h = UI.row(66)
            UI.textm(dl, 19, x + 24.0 * u, y + 33.0 * u, P.txt, T('Auto-update', 'Автообновление'))
            local clicked = UI.switch('##updau', x + w - 82.0 * u, y + 33.0 * u, cfg.auto_update)
            UI.row_end(x, y, w, h)

            if clicked then
                cfg.auto_update = not cfg.auto_update
                save_config()
            end
        end

        UI.label(T('CHANGE LOG', 'ИСТОРИЯ ИЗМЕНЕНИЙ'))

        for _, rel in ipairs(UI.CHANGELOG) do
            local lines = UI.ru() and rel[2] or rel[3]
            local bul = {}
            for _, l in ipairs(lines) do
                bul[#bul + 1] = '- ' .. l
            end
            UI.text_card(bul, 16, rel[1])
        end
    end

    UI.body_end()
end

---------------------------------------------------------------------
-- системное приложение «О хабе»
---------------------------------------------------------------------

function UI.show_diag()
    local function yn(v)
        return v and 'yes' or 'no'
    end

    local has_script = (type(script) == 'table')
    local ok_lfs = pcall(require, 'lfs')
    local dirs, files = list_dir(cur_dir())

    print('[HubCore] folder entries: ' .. table.concat(all_names(cur_dir()), ', '))

    local lines = {
        '[HubCore] script API: ' .. yn(has_script) .. '  load: ' .. yn(has_script and script.load ~= nil) .. '  list: ' .. yn(has_script and script.list ~= nil),
        '[HubCore] lfs: ' .. yn(ok_lfs) .. '  popen: ' .. yn(io.popen ~= nil),
        '[HubCore] folder: ' .. cur_dir() .. '  dirs: ' .. #dirs .. '  .lua: ' .. #files
    }

    for _, l in ipairs(lines) do
        print(l)
        if sampAddChatMessage ~= nil then
            sampAddChatMessage('{66AAFF}' .. l, -1)
        end
    end
end

function UI.page_about(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local P = UI.P

    UI.page_head(dl0, ax, ay, 'info', 6, T('About', 'О хабе'), nil)
    UI.body_begin('##b_about' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    do
        local dl, x, y, w, h = UI.row(110)
        UI.tile(dl, x + 66.0 * u, y + h * 0.5, 80.0 * u, 'grid', 1, 1.0, false, nil)
        UI.textm(dl, 28, x + 126.0 * u, y + 40.0 * u, P.txt, 'HubCore')
        UI.textm(dl, 17, x + 126.0 * u, y + 72.0 * u, P.dim, 'v' .. HUB_VERSION .. '   ' .. T('by Kimura', 'автор Kimura'))
        UI.row_end(x, y, w, h)
    end

    local function info(label, value)
        local dl, x, y, w, h = UI.row(54)
        UI.textm(dl, 16, x + 22.0 * u, y + h * 0.5, P.dim, label)
        UI.textr(dl, 16, x + w - 22.0 * u, y + h * 0.5, P.txt, UI.fit(value, 16, w - 66.0 * u - UI.tw(label, 16)))
        UI.row_end(x, y, w, h)
    end

    local has_script = (type(script) == 'table')
    local total = 0
    for _, a in ipairs(UI.apps) do
        if not a.sys then
            total = total + 1
        end
    end

    info(T('Scripts in the list', 'Скриптов в списке'), tostring(total))
    info(T('Loader API', 'API загрузчика'), (has_script and loader_available()) and T('available', 'доступен') or T('not available', 'недоступен'))
    info(T('Scripts folder', 'Папка скриптов'), (function()
        local d = cur_dir()
        return #d > 40 and ('...' .. d:sub(-37)) or d
    end)())
    info(T('Config folder', 'Папка настроек'), (function()
        return #CONFIG_DIR > 40 and ('...' .. CONFIG_DIR:sub(-37)) or CONFIG_DIR
    end)())
    info(T('Font', 'Шрифт'), tostring(cfg.font_used))

    local hw = (UI.rw - 12.0 * u) * 0.5
    local p = imgui.GetCursorScreenPos()

    if UI.button('##abdiag', T('Diagnostics', 'Диагностика'), p.x, p.y, hw, 54.0 * u, 'ghost', 'bug') then
        UI.show_diag()
        toast(T('Diagnostics sent to chat and log', 'Диагностика отправлена в чат и лог'))
    end

    if UI.button('##abupd', T('Updates', 'Обновления'), p.x + hw + 12.0 * u, p.y, hw, 54.0 * u, 'primary', 'refresh') then
        UI.nav('sys_updates')
    end

    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 54.0 * u))

    UI.body_end()
end

---------------------------------------------------------------------
-- системное приложение «Импорт картинок»
---------------------------------------------------------------------

UI.ib = { path = '', dirs = {}, files = {}, info = {} }

function UI.ib_open(p)
    local ib = UI.ib

    if p == nil or p == '' or not doesDirectoryExist(p) then
        p = '/storage/emulated/0/Download'
        if not doesDirectoryExist(p) then
            p = '/storage/emulated/0'
        end
    end

    ib.path = norm_path(p)
    ib.dirs, ib.files, ib.info = {}, {}, {}
    ffi.copy(ui.ibpath, ib.path:sub(1, 250))

    for _, name in ipairs(all_names(ib.path)) do
        if name:sub(1, 1) ~= '.' then
            local full = ib.path .. '/' .. name
            local l = name:lower()

            if doesDirectoryExist(full) then
                ib.dirs[#ib.dirs + 1] = name
            elseif (l:match('%.png$') or l:match('%.jpg$') or l:match('%.jpeg$')) and #ib.files < 300 then
                ib.files[#ib.files + 1] = name
            end
        end
    end
end

-- размер файла и разрешение (лениво, по несколько штук за кадр)
function UI.ib_info(name)
    local ib = UI.ib
    local inf = ib.info[name]

    if inf == nil and (ib.budget or 0) > 0 then
        ib.budget = ib.budget - 1
        inf = { size = 0, w = nil, h = nil }
        local full = ib.path .. '/' .. name

        local f = io.open(full, 'rb')
        if f ~= nil then
            inf.size = f:seek('end') or 0
            f:close()
        end

        inf.w, inf.h = UI.image_size(full)
        ib.info[name] = inf
    end

    return inf
end

function UI.ib_import(name)
    local ib = UI.ib
    local src = ib.path .. '/' .. name
    local inf = UI.ib_info(name) or ib.info[name]
    local target = ui.imp_target

    if inf ~= nil and inf.w ~= nil and (inf.w > 4096 or inf.h > 4096) then
        toast(T('Image is too big (max 4096 px)', 'Картинка слишком большая (максимум 4096 px)'))
        return
    end

    local dir = (target == 'icon') and UI.ICON_DIR or UI.WALL_DIR
    if not doesDirectoryExist(dir) then
        pcall(createDirectory, dir)
    end

    local clean = name:gsub('[^%w%._%-]', '_')
    if not clean:match('%w') then
        clean = 'img_' .. tostring(os.time()) .. (name:match('%.%w+$') or '.png')
    end

    local dst = dir .. '/' .. clean

    if not copy_file(src, dst) then
        toast(T('Could not copy the file', 'Не удалось скопировать файл'))
        return
    end

    UI.tex[dst] = nil

    if UI.get_tex(dst) == nil then
        os.remove(dst)
        toast(T('Could not load the image (png/jpg only)', 'Не удалось загрузить картинку (только png/jpg)'))
        return
    end

    if target == 'icon' then
        UI.scan_icons()
        toast(T('Icon added. Pick it in Add / Edit', 'Иконка добавлена. Выбери её при добавлении или изменении'))
    else
        UI.scan_walls()
        cfg.wall_img = clean
        save_config()
        toast(T('Wallpaper set', 'Обои установлены'))
    end
end

function UI.page_import(u, wp)
    local dl0 = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local P = UI.P
    local ib = UI.ib

    UI.page_head(dl0, ax, ay, 'folder', 3, T('Import images', 'Импорт картинок'), nil)
    UI.body_begin('##b_imp' .. ui.nid, ax, ay + 64.0 * u, aw, ah - 64.0 * u)

    ib.budget = 3

    UI.label(T('WHERE TO USE THE IMAGE', 'КУДА ИСПОЛЬЗОВАТЬ КАРТИНКУ'))
    local sp = imgui.GetCursorScreenPos()
    local tk = UI.seg('##imptarget', sp.x, sp.y, UI.rw, 48.0 * u,
        { { 'wall', T('Wallpaper', 'Обои') }, { 'icon', T('App icon', 'Иконка приложения') } }, ui.imp_target)
    if tk ~= nil then
        ui.imp_target = tk
    end
    imgui.SetCursorScreenPos(sp)
    imgui.Dummy(V2(UI.rw, 48.0 * u))

    UI.label(T('FOLDER', 'ПАПКА'))
    local p = imgui.GetCursorScreenPos()
    UI.input('##imppath', ui.ibpath, p.x, p.y, UI.rw, 46.0 * u)

    local hw = (UI.rw - 12.0 * u) * 0.5
    local go, up, open = false, false, nil

    p = imgui.GetCursorScreenPos()
    if UI.button('##impgo', T('Go to path', 'Перейти по пути'), p.x, p.y, hw, 50.0 * u, 'primary', 'play') then
        go = true
    end
    if UI.button('##impup', T('Up', 'Вверх'), p.x + hw + 12.0 * u, p.y, hw, 50.0 * u, 'ghost', 'back') then
        up = true
    end
    imgui.SetCursorScreenPos(p)
    imgui.Dummy(V2(UI.rw, 50.0 * u))

    local roots = {
        { 'Download', '/storage/emulated/0/Download' },
        { 'Pictures', '/storage/emulated/0/Pictures' },
        { 'DCIM', '/storage/emulated/0/DCIM' },
        { T('Phone storage', 'Память телефона'), '/storage/emulated/0' }
    }

    for i = 1, 4, 2 do
        p = imgui.GetCursorScreenPos()
        for k = 0, 1 do
            local r = roots[i + k]
            if UI.button('##imr' .. (i + k), r[1], p.x + k * (hw + 12.0 * u), p.y, hw, 50.0 * u, 'ghost', 'folder') then
                open = r[2]
            end
        end
        imgui.SetCursorScreenPos(p)
        imgui.Dummy(V2(UI.rw, 50.0 * u))
    end

    UI.note(T('Current folder: ', 'Текущая папка: ') .. ib.path, 15)
    UI.note(T('Supported: .png and .jpg (up to 4096 px). Large photos use a lot of memory - 1080p is enough.',
        'Поддерживаются .png и .jpg (до 4096 px). Большие фото занимают много памяти - хватит 1080p.'), 14)

    if #ib.dirs > 0 then
        UI.label(T('SUBFOLDERS', 'ПОДПАПКИ'))
    end

    for i, name in ipairs(ib.dirs) do
        local dl, x, y, w, h = UI.row(52)
        imgui.SetCursorScreenPos(V2(x, y))
        if UI.btn('##imd' .. i, w, h) then
            open = ib.path .. (ib.path == '/' and '' or '/') .. name
        end
        draw_icon(dl, 'folder', x + 34.0 * u, y + h * 0.5, 13.0 * u, P.txt)
        UI.textm(dl, 18, x + 62.0 * u, y + h * 0.5, P.txt, UI.fit(name, 18, w - 90.0 * u))
        UI.row_end(x, y, w, h)
    end

    UI.label(string.format(T('IMAGES: %d', 'КАРТИНКИ: %d'), #ib.files))

    if #ib.files == 0 then
        UI.note(T('No .png / .jpg files in this folder.', 'В этой папке нет файлов .png / .jpg.'), 15)
    end

    local do_import = nil

    for i, name in ipairs(ib.files) do
        local dl, x, y, w, h = UI.row(72)
        local cy = y + h * 0.5
        local inf = UI.ib_info(name)

        draw_icon(dl, 'image', x + 40.0 * u, cy, 15.0 * u, P.txt)
        UI.textm(dl, 18, x + 70.0 * u, cy - 12.0 * u, P.txt, UI.fit(name, 18, w - 290.0 * u))

        local sub = '...'
        if inf ~= nil then
            local kb = math.floor(inf.size / 1024 + 0.5)
            sub = (inf.w ~= nil and (inf.w .. 'x' .. inf.h .. '   ') or '') ..
                (kb >= 1024 and string.format('%.1f MB', kb / 1024) or (kb .. ' KB'))
        end
        UI.textm(dl, 14, x + 70.0 * u, cy + 14.0 * u, P.dim, sub)

        if UI.button('##imi' .. i, T('Import', 'Импорт'), x + w - 190.0 * u, cy - 24.0 * u, 172.0 * u, 48.0 * u, 'ok', 'plus') then
            do_import = name
        end

        UI.row_end(x, y, w, h)
    end

    UI.body_end()

    if go then
        UI.ib_open(ffi.string(ui.ibpath))
    elseif up then
        local parent = ib.path:match('^(.*)/[^/]+$')
        UI.ib_open((parent == nil or parent == '') and '/' or parent)
    elseif open ~= nil then
        UI.ib_open(open)
    elseif do_import ~= nil then
        UI.ib_import(do_import)
    end
end

---------------------------------------------------------------------
-- встроенный браузер (библиотека webviews)
--  Android WebView лежит поверх игры и ставится точно под область страницы.
--  Вкладки, назад, масштаб, обновить. Нет библиотеки - открывается Chrome.
---------------------------------------------------------------------

UI.WEB_BID = 9301

-- Сайты с видео не масштабируем через CSS zoom: на <html> он сбивает размеры плеера
-- (чёрный кадр, съехавшие кнопки). На остальных сайтах масштаб работает как раньше.
UI.VIDEO_HOSTS = 'youtube\\.com|youtu\\.be|youtube-nocookie\\.com|vimeo\\.com|twitch\\.tv|rutube\\.ru|vk\\.com|vkvideo\\.ru|'
    .. 'dailymotion\\.com|ok\\.ru|tiktok\\.com|kick\\.com|netflix\\.com|kinopoisk\\.ru'

function UI.web_zoom_js()
    return "(function(){try{var d=document.documentElement;"
        .. "if(/(^|\\.)(" .. UI.VIDEO_HOSTS .. ")$/.test(location.hostname)){d.style.zoom='';}"
        .. "else{d.style.zoom='" .. tostring(cfg.web_zoom) .. "';}}catch(e){}})();"
end
UI.web = {
    lib = nil, created = false, loaded = false, crashed = false, progress = 0, vis = false,
    pos = { x = -99999, y = -99999, w = 0, h = 0 }, app = nil, tab = 1, cur = nil,
    t0 = 0, zoomed = false, drawn = false, prev = nil, warned = false
}

-- id ролика из ссылки YouTube (watch?v=, youtu.be/, shorts/, live/); nil, если это не ролик
function UI.yt_id(url)
    url = tostring(url or '')
    local host = (url:match('^%a[%w%+%.%-]*://([^/%?#]+)') or ''):lower()
    host = host:gsub('^www%.', ''):gsub('^m%.', ''):gsub('^music%.', '')
    local id = nil

    if host == 'youtu.be' then
        id = url:match('^%a[%w%+%.%-]*://[^/]+/([%w_%-]+)')
    elseif host == 'youtube.com' and not url:find('/embed/', 1, true) then
        id = url:match('[%?&]v=([%w_%-]+)') or url:match('/shorts/([%w_%-]+)') or url:match('/live/([%w_%-]+)')
    end

    if id ~= nil and #id == 11 then
        return id
    end

    return nil
end

-- встроенный плеер: не требует полноценной страницы YouTube и плеера-обёртки, надёжнее работает в WebView
function UI.yt_embed(id)
    return 'https://www.youtube.com/embed/' .. id .. '?autoplay=1&playsinline=1&rel=0&modestbranding=1&fs=0'
end

function UI.web_zoom_apply()
    local w = UI.web
    if not (w.lib and w.created) then
        return
    end

    pcall(function()
        w.lib.executeJS(UI.WEB_BID, UI.web_zoom_js())
    end)
    w.zoomed = true
end

function UI.web_event(st, data, lib)
    local t = data.type

    if t == 'WV_STARTED' then
        st.crashed = false
        st.loaded = false
    elseif t == 'WV_LOADED' then
        st.loaded = true
        st.progress = 100
        if st.on_loaded ~= nil then
            st.on_loaded(st)
        end
    elseif t == 'WV_PROGRESS' then
        local p = tonumber(data.msg)
        if p ~= nil and p > st.progress then
            st.progress = p
        end
    elseif t == 'WV_DIE' then
        st.crashed = true
        st.created = false
        st.vis = false
        if lib then
            pcall(lib.deleteBrowser, st.bid)
        end
    elseif t == 'WV_ANSWER' then
        -- страница сообщает адрес и заголовок: console.log('HC_URL:адрес<TAB>заголовок')
        local m = tostring(data.msg or '')

        local di = m:find('HC_DIAG:', 1, true)
        if di ~= nil then
            UI.video_report(m:sub(di + 8))
            return
        end
        local i = m:find('HC_URL:', 1, true)
        if i ~= nil then
            local url, title = m:sub(i + 7):match('^([^\t\r\n]*)\t?([^\r\n]*)')
            if url ~= nil and url ~= '' then
                st.page_url = url
            end
            if title ~= nil and title ~= '' then
                st.title = title
            end
        end
    end
end

UI.web.handler = function(data)
    local w = UI.web

    if data ~= nil then
        local id = data.browserid

        if id == UI.WEB_BID then
            UI.web_event(w, data, w.lib)
            return
        end

        local bt = UI.br_find and UI.br_find(id) or nil
        if bt ~= nil then
            UI.web_event(bt, data, w.lib)
            return
        end
    end

    if w.prev ~= nil then
        return w.prev(data)
    end
end

UI.web.bid = UI.WEB_BID
UI.web.on_loaded = function()
    UI.web_zoom_apply()
end

-- onAction у библиотеки один: встаём в цепочку и перехватываем заново, если её перезаписал другой скрипт
function UI.web_lib()
    local w = UI.web

    if w.lib == nil then
        local ok, lib = pcall(require, 'webviews')
        w.lib = (ok and type(lib) == 'table') and lib or false
    end

    if not w.lib then
        return nil
    end

    if w.lib.onAction ~= w.handler then
        w.prev = w.lib.onAction
        w.lib.onAction = w.handler
    end

    return w.lib
end

-- спрятать окно браузера (destroy - удалить совсем)
function UI.web_hide(destroy)
    local w = UI.web

    if not (w.lib and w.created) then
        return
    end

    if w.vis or destroy then
        pcall(function()
            w.lib.setClickable(UI.WEB_BID, false)
            w.lib.setVisible(UI.WEB_BID, false)
        end)
        w.vis = false
    end

    if destroy then
        pcall(w.lib.deleteBrowser, UI.WEB_BID)
        w.created, w.loaded, w.progress, w.cur, w.app = false, false, 0, nil, nil
        w.pos = { x = -99999, y = -99999, w = 0, h = 0 }
    end
end

function UI.open_web(a)
    push_recent(a.id)

    if UI.web_lib() ~= nil then
        UI.tr_start('open', a)
        UI.nav('web:' .. a.id)
        return
    end

    toast(T('webviews library not found - opening Chrome', 'Библиотека webviews не найдена - открываю Chrome'))
    open_entry(a)
end

function UI.page_web(u, wp, id)
    local a = UI.amap[id]
    local lib = UI.web_lib()

    if a == nil or a.url == nil or a.url == '' or lib == nil then
        UI.go_home()
        return
    end

    local w = UI.web
    local P = UI.P
    local dl = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)
    local tabs = parse_tabs(a.url)

    if #tabs == 0 then
        UI.go_home()
        return
    end

    if w.app ~= a.id then
        w.app = a.id
        w.tab = 1
        w.cur = nil
    end

    if w.tab > #tabs then
        w.tab = 1
        w.cur = nil
    end

    w.drawn = true
    local want = tabs[w.tab].url
    local B = UI.WEB_BID

    -- создание / переход
    if not w.created then
        if pcall(lib.createBrowser, B, want) then
            w.created, w.loaded, w.crashed, w.progress, w.vis = true, false, false, 0, false
            w.cur, w.t0, w.zoomed = want, os.clock(), false
            w.pos = { x = -99999, y = -99999, w = 0, h = 0 }
        end
    elseif w.cur ~= want then
        pcall(lib.changeUrl, B, want)
        w.cur, w.loaded, w.progress, w.t0, w.zoomed = want, false, 0, os.clock(), false
    end

    if w.created and not w.vis and not UI.tr_busy() then
        pcall(function()
            lib.setClickable(B, true)
            lib.setVisible(B, true)
        end)
        w.vis = true
    end

    if w.created and not w.zoomed and os.clock() - w.t0 > 3.0 then
        UI.web_zoom_apply()
    end

    -- панель: вкладки слева, управление справа
    local th = 46.0 * u
    local gap = 8.0 * u
    local bs = 44.0 * u
    local right = ax + aw
    local acts = {}

    local function round_btn(idn, cx, label, kind)
        imgui.SetCursorScreenPos(V2(cx, ay))
        local clicked = UI.btn(idn, bs, th)
        local act = imgui.IsItemActive()

        UI.glass(dl, cx, ay + 1.0 * u, cx + bs, ay + th - 1.0 * u, th * 0.5, act)
        if kind == 'icon' then
            draw_icon(dl, label, cx + bs * 0.5, ay + th * 0.5, 9.0 * u, P.txt)
        else
            UI.textc(dl, 22, cx + bs * 0.5, ay + th * 0.5, P.txt, label)
        end

        return clicked
    end

    local x = right - bs
    if round_btn('##wreload', x, 'refresh', 'icon') then
        w.loaded, w.progress, w.t0 = false, 0, os.clock()
        pcall(lib.executeJS, B, 'location.reload();')
    end

    x = x - gap - bs
    if round_btn('##wzin', x, '+', 'text') then
        cfg.web_zoom = clamp(math.floor(cfg.web_zoom * 10.0 + 0.5) / 10.0 + 0.1, 0.3, 1.5)
        save_config()
        UI.web_zoom_apply()
    end

    local pct = math.floor(cfg.web_zoom * 100.0 + 0.5) .. '%'
    local pw = 62.0 * u
    x = x - gap - pw
    UI.textc(dl, 17, x + pw * 0.5, ay + th * 0.5, P.txt, pct)

    x = x - gap - bs
    if round_btn('##wzout', x, '-', 'text') then
        cfg.web_zoom = clamp(math.floor(cfg.web_zoom * 10.0 + 0.5) / 10.0 - 0.1, 0.3, 1.5)
        save_config()
        UI.web_zoom_apply()
    end

    x = x - gap - bs
    if round_btn('##wback', x, 'back', 'icon') then
        pcall(lib.executeJS, B, 'history.back();')
    end

    -- Chrome
    local cl = 'Chrome'
    local cw = UI.tw(cl, 16) + 30.0 * u
    x = x - gap - cw
    imgui.SetCursorScreenPos(V2(x, ay))
    local chrome = UI.btn('##wchrome', cw, th)
    UI.glass(dl, x, ay + 1.0 * u, x + cw, ay + th - 1.0 * u, th * 0.5, imgui.IsItemActive())
    UI.textc(dl, 16, x + cw * 0.5, ay + th * 0.5, P.txt, cl)

    -- вкладки
    local avail = x - gap - ax
    local n = #tabs
    local tx = ax
    local maxw = (avail - (n - 1) * gap) / n

    for i, t in ipairs(tabs) do
        local tw = math.min(UI.tw(t.title, 17) + 30.0 * u, maxw)
        local on = (w.tab == i)

        imgui.SetCursorScreenPos(V2(tx, ay))
        if UI.btn('##wtab' .. i, tw, th) then
            w.tab = i
            w.cur = nil
        end

        dl:AddRectFilled(V2(tx, ay + 1.0 * u), V2(tx + tw, ay + th - 1.0 * u), UI.cv(on and P.acc or P.fill), th * 0.5)
        if not on then
            outline(dl, V2(tx, ay + 1.0 * u), V2(tx + tw, ay + th - 1.0 * u), P.edge, th * 0.5, math.max(1.0, 1.2 * u))
        end
        UI.textc(dl, 17, tx + tw * 0.5, ay + th * 0.5, on and UI.W or P.txt, UI.fit(t.title, 17, tw - 16.0 * u))

        tx = tx + tw + gap
    end

    -- полоса загрузки
    local by = ay + th + 3.0 * u
    if w.created and not w.loaded and w.progress > 0 and w.progress < 100 then
        dl:AddRectFilled(V2(ax, by), V2(ax + aw, by + 3.0 * u), UI.c32(1.0, 1.0, 1.0, 0.15), 2.0 * u)
        dl:AddRectFilled(V2(ax, by), V2(ax + aw * w.progress / 100.0, by + 3.0 * u), UI.cv(P.acc), 2.0 * u)
    end

    -- область страницы
    local py = ay + th + 10.0 * u
    local pxw, pxh = aw, ay + ah - py

    dl:AddRectFilled(V2(ax, py), V2(ax + pxw, py + pxh), UI.c32(0.06, 0.06, 0.09, 0.96), 14.0 * u)

    if w.created then
        if w.pos.x ~= ax or w.pos.y ~= py then
            pcall(lib.setPos, B, ax, py)
        end
        if w.pos.w ~= pxw or w.pos.h ~= pxh then
            pcall(lib.setSize, B, pxw, pxh)
        end
        w.pos = { x = ax, y = py, w = pxw, h = pxh }
    end

    if w.crashed then
        UI.textc(dl, 19, ax + pxw * 0.5, py + pxh * 0.5 - 30.0 * u, P.txt, T('The page crashed', 'Страница аварийно закрылась'))
        imgui.SetCursorScreenPos(V2(ax + pxw * 0.5 - 100.0 * u, py + pxh * 0.5))
        if UI.button('##wretry', T('Retry', 'Повторить'), ax + pxw * 0.5 - 100.0 * u, py + pxh * 0.5, 200.0 * u, 50.0 * u, 'primary', 'refresh') then
            w.created = false
            w.crashed = false
        end
    end

    imgui.SetCursorScreenPos(V2(ax, py))
    imgui.Dummy(V2(pxw, pxh))

    if chrome then
        open_url(want)
    end
end

---------------------------------------------------------------------
-- рабочий стол: страницы, папки, перетаскивание, анимации (как в iOS)
---------------------------------------------------------------------

UI.PER_PAGE = 18
UI.apos = {}
UI.dt = 0.016
UI.frame = 0
UI.tr = nil

local function lay_remove(id)
    for _, pg in ipairs(pages) do
        for i = #pg, 1, -1 do
            if pg[i] == id then
                table.remove(pg, i)
            end
        end
    end
end

-- переполненные страницы переливаются вперёд, пустые страницы убираются; true, если что-то изменилось
function UI.layout_reflow(keep_empty)
    local changed = false
    local i = 1

    while i <= #pages do
        local pg = pages[i]
        while #pg > UI.PER_PAGE do
            local last = table.remove(pg)
            if pages[i + 1] == nil then
                pages[i + 1] = {}
            end
            table.insert(pages[i + 1], 1, last)
            changed = true
        end
        i = i + 1
    end

    if not keep_empty then
        for j = #pages, 1, -1 do
            if #pages[j] == 0 then
                table.remove(pages, j)
                changed = true
            end
        end
    end

    if #pages == 0 then
        pages[1] = {}
    end

    return changed
end

-- приводит расположение в порядок: убирает удалённое, добавляет новое (новая страница - когда предыдущая заполнена)
function UI.layout_sync()
    local changed = false
    local valid = {}

    for _, a in ipairs(UI.apps) do
        valid[a.id] = true
    end

    local infolder = {}
    for fid, fo in pairs(folders) do
        local keep = {}
        for _, id in ipairs(fo.items) do
            if valid[id] and folders[id] == nil and infolder[id] == nil then
                keep[#keep + 1] = id
                infolder[id] = fid
            end
        end

        if #keep ~= #fo.items then
            changed = true
        end

        fo.items = keep
        if #keep == 0 then
            folders[fid] = nil
            changed = true
        end
    end

    local seen = {}
    for pi, pg in ipairs(pages) do
        local keep = {}
        for _, id in ipairs(pg) do
            local ok = (valid[id] and infolder[id] == nil) or folders[id] ~= nil
            if ok and not seen[id] then
                keep[#keep + 1] = id
                seen[id] = true
            else
                changed = true
            end
        end
        pages[pi] = keep
    end

    local function place(id)
        local last = pages[#pages]
        if last == nil or #last >= UI.PER_PAGE then
            last = {}
            pages[#pages + 1] = last
        end
        last[#last + 1] = id
        seen[id] = true
        changed = true
    end

    for _, a in ipairs(UI.apps) do
        if not seen[a.id] and infolder[a.id] == nil then
            place(a.id)
        end
    end

    for fid in pairs(folders) do
        if not seen[fid] then
            place(fid)
        end
    end

    if UI.layout_reflow(ui.dr ~= nil) then
        changed = true
    end

    return changed
end

function UI.folder_of(id)
    for fid, fo in pairs(folders) do
        for _, v in ipairs(fo.items) do
            if v == id then
                return fid
            end
        end
    end

    return nil
end

-- перетащили drag_id на target_id: создаём папку или добавляем в существующую
function UI.merge_into(drag_id, target_id)
    if folders[drag_id] ~= nil then
        return false
    end

    local fo = folders[target_id]
    if fo ~= nil then
        if #fo.items >= 16 then
            toast(T('The folder is full (16)', 'Папка заполнена (16)'))
            return false
        end

        lay_remove(drag_id)
        fo.items[#fo.items + 1] = drag_id
        return true
    end

    UI.fcount = (UI.fcount or 0) + 1
    local fid = 'fld_' .. tostring(os.time()) .. '_' .. tostring(UI.fcount)
    folders[fid] = { name = T('Folder', 'Папка'), items = { target_id, drag_id } }

    for _, pg in ipairs(pages) do
        for i, id in ipairs(pg) do
            if id == target_id then
                pg[i] = fid
            end
        end
    end

    lay_remove(drag_id)
    return true
end

function UI.drop_to(id, pg_index, slot)
    lay_remove(id)

    local pg = pages[pg_index]
    if pg == nil then
        pg = {}
        pages[pg_index] = pg
    end

    slot = clamp(slot or (#pg + 1), 1, #pg + 1)
    table.insert(pg, slot, id)
    UI.layout_reflow(false)
end

function UI.folder_take_out(id)
    local fid = UI.folder_of(id)
    if fid == nil then
        return
    end

    local fo = folders[fid]
    for i = #fo.items, 1, -1 do
        if fo.items[i] == id then
            table.remove(fo.items, i)
        end
    end

    local done = false
    for _, pg in ipairs(pages) do
        if not done then
            for i, pid in ipairs(pg) do
                if pid == fid then
                    table.insert(pg, i + 1, id)
                    done = true
                    break
                end
            end
        end
    end

    UI.layout_reflow(false)
    save_config()
    toast(T('Moved out of the folder', 'Вынесено из папки'))
end

function UI.dissolve(fid)
    local fo = folders[fid]
    if fo == nil then
        return
    end

    for _, pg in ipairs(pages) do
        for i, id in ipairs(pg) do
            if id == fid then
                table.remove(pg, i)
                for k = #fo.items, 1, -1 do
                    table.insert(pg, i, fo.items[k])
                end
                break
            end
        end
    end

    folders[fid] = nil
    if ui.fo == fid then
        ui.fo = nil
    end

    UI.layout_reflow(false)
    save_config()
end

function UI.folder_close()
    if ui.fo == nil then
        return
    end

    local fo = folders[ui.fo]
    if fo ~= nil then
        local nm = trim(fo.name or '')
        fo.name = (nm ~= '') and nm or T('Folder', 'Папка')
    end

    ui.fo = nil
    ui.fren = false
    save_config()
end

-- плавное перемещение иконки: координаты в единицах макета относительно окна
function UI.glide(id, tx, ty)
    local p = UI.apos[id]

    if p == nil then
        p = { x = tx, y = ty }
        UI.apos[id] = p
    else
        local k = 1.0 - math.exp(-(UI.dt or 0.016) * 16.0)
        p.x = p.x + (tx - p.x) * k
        p.y = p.y + (ty - p.y) * k
    end

    return p.x, p.y
end

---------------------------------------------------------------------
-- анимация открытия и закрытия приложений (плитка раскрывается на весь экран)
---------------------------------------------------------------------

function UI.tr_start(kind, a)
    UI.tr = { kind = kind, t0 = os.clock(), icon = a.icon, ci = a.cidx or 1, ip = ui.icon_pos[a.id] }
end

function UI.tr_busy()
    return UI.tr ~= nil and (os.clock() - UI.tr.t0) < 0.34
end

function UI.tr_draw(dl, u, wp, W, H)
    local tr = UI.tr
    if tr == nil then
        return
    end

    local t = (os.clock() - tr.t0) / 0.34
    if t >= 1.0 then
        UI.tr = nil
        return
    end

    local e = 1.0 - (1.0 - t) ^ 3
    local ip = tr.ip or { W / u * 0.5, H / u * 0.5, 44.0 }
    local ix, iy, is = wp.x + ip[1] * u, wp.y + ip[2] * u, ip[3] * u
    local k = (tr.kind == 'open') and e or (1.0 - e)
    local c = UI.TILE[tr.ci] or UI.TILE[1]

    local function lerp(a, b)
        return a + (b - a) * k
    end

    local x1, y1 = lerp(ix - is * 0.5, wp.x), lerp(iy - is * 0.5, wp.y)
    local x2, y2 = lerp(ix + is * 0.5, wp.x + W), lerp(iy + is * 0.5, wp.y + H)
    local round = lerp(is * 0.27, UI.CORNER * u)

    local a
    if tr.kind == 'open' then
        a = (t < 0.45) and 1.0 or math.max(0.0, 1.0 - (t - 0.45) / 0.55)
    else
        a = (t < 0.8) and math.min(1.0, t / 0.3) or math.max(0.0, 1.0 - (t - 0.8) / 0.2)
    end

    dl:AddRectFilled(V2(x1, y1), V2(x2, y2), UI.c32(c[1], c[2], c[3], a), round)

    if type(tr.icon) == 'string' and tr.icon:sub(1, 4) ~= 'img:' then
        local ga = a * (1.0 - math.min(1.0, k * 1.5))
        if ga > 0.01 then
            draw_icon(dl, tr.icon, (x1 + x2) * 0.5, (y1 + y2) * 0.5, is * 0.26, V4(1.0, 1.0, 1.0, 0.96 * ga))
        end
    end
end

---------------------------------------------------------------------
-- папки
---------------------------------------------------------------------

function UI.folder_tile(dl, cx, cy, s, fo, alpha, pressed)
    if fo == nil then
        return
    end

    local k = pressed and 0.92 or 1.0
    local hs = s * 0.5 * k
    local r = s * 0.27 * k

    dl:AddRectFilled(V2(cx - hs, cy - hs), V2(cx + hs, cy + hs), UI.c32(0.14, 0.14, 0.20, 0.62 * alpha), r)
    outline(dl, V2(cx - hs, cy - hs), V2(cx + hs, cy + hs), V4(1.0, 1.0, 1.0, 0.24 * alpha), r, math.max(1.0, 1.3 * cur_u))

    local mini = s * 0.26
    local gap = s * 0.045
    local x0 = cx - mini * 1.5 - gap
    local y0 = cy - mini * 1.5 - gap

    for n = 1, math.min(9, #fo.items) do
        local a = UI.amap[fo.items[n]]
        if a ~= nil then
            local col, row = (n - 1) % 3, math.floor((n - 1) / 3)
            UI.tile(dl, x0 + col * (mini + gap) + mini * 0.5, y0 + row * (mini + gap) + mini * 0.5, mini, a.icon, a.cidx, alpha, false, nil)
        end
    end
end

function UI.folder_popup(u, wp, W, H, dl)
    local fid = ui.fo
    local fo = fid and folders[fid] or nil
    if fo == nil then
        ui.fo = nil
        return
    end

    local P = UI.P
    local t = math.min(1.0, (os.clock() - ui.fo_t) / 0.24)
    local e = 1.0 - (1.0 - t) ^ 3
    local done = (t >= 1.0)

    local n = #fo.items
    local cols = 4
    local rows = math.max(1, math.ceil(n / cols))
    local cwid, chei = 124.0, 112.0
    local pw, ph = (cols * cwid + 48.0) * u, (84.0 + rows * chei + 20.0) * u
    local cx, cy = wp.x + W * 0.5, wp.y + 312.0 * u
    local s = 0.5 + 0.5 * e
    local x1, y1, x2, y2 = cx - pw * 0.5 * s, cy - ph * 0.5 * s, cx + pw * 0.5 * s, cy + ph * 0.5 * s

    dl:AddRectFilled(V2(wp.x, wp.y), V2(wp.x + W, wp.y + H), UI.c32(0.0, 0.0, 0.0, 0.5 * e), UI.CORNER * u)
    UI.glass(dl, x1, y1, x2, y2, 32.0 * u * s, true)

    -- название (нажми, чтобы переименовать)
    local name = (fo.name ~= nil and fo.name ~= '') and fo.name or T('Folder', 'Папка')
    if ui.fren and done then
        UI.input('##fname', ui.fname, cx - 190.0 * u, y1 + 12.0 * u, 380.0 * u, 46.0 * u)
        fo.name = (trim(ffi.string(ui.fname)):gsub('|', '/'))
    else
        UI.textc(dl, 24, cx, y1 + 38.0 * u * s, P.txt, UI.fit(name, 24, pw * 0.8), e)
        if done then
            imgui.SetCursorScreenPos(V2(cx - 160.0 * u, y1 + 12.0 * u))
            if UI.btn('##fren', 320.0 * u, 52.0 * u) then
                ui.fren = true
                ffi.copy(ui.fname, name:sub(1, 60))
            end
        end
    end

    for i, id in ipairs(fo.items) do
        local a = UI.amap[id]
        if a ~= nil then
            local col, row = (i - 1) % cols, math.floor((i - 1) / cols)
            local ix = x1 + (24.0 + (col + 0.5) * cwid) * u * s
            local iy = y1 + (84.0 + row * chei + 40.0) * u * s
            local ts = 72.0 * u * s
            local on = UI.app_on(a)
            local act, clicked = false, false

            if done then
                imgui.SetCursorScreenPos(V2(ix - cwid * 0.5 * u, iy - 44.0 * u))
                clicked = UI.btn('##fi' .. id, cwid * u, chei * u)
                act = imgui.IsItemActive()
            end

            UI.tile(dl, ix, iy, ts, a.icon, a.cidx, (on and 1.0 or 0.45) * e, act, UI.app_badge(a))
            UI.textc(dl, 15, ix, iy + ts * 0.5 + 15.0 * u * s, P.txt, UI.fit(a.name, 15, cwid * u - 10.0 * u), (on and 1.0 or 0.6) * e)
            ui.icon_pos[id] = { (ix - wp.x) / u, (iy - wp.y) / u, 72.0 }

            if done then
                UI.touch(a, clicked, act, ix, iy - 40.0 * u)
            end
        end
    end

    if done and ui.fo ~= nil then
        imgui.SetCursorScreenPos(V2(x1, y1))
        UI.btn('##fopanel', pw, ph)
        imgui.SetCursorScreenPos(V2(wp.x, wp.y))
        if UI.btn('##fobg', W, H) then
            UI.folder_close()
        end
    end
end

---------------------------------------------------------------------
-- рабочий стол: страницы с перетаскиванием
---------------------------------------------------------------------

-- результаты поиска: плоская сетка без перетаскивания
function UI.home_search(u, wp, dl, ql, gx, gy, gw, cw, ch, tsz)
    local P = UI.P
    local items = {}

    for _, a in ipairs(UI.apps) do
        if UI.lower(a.name):find(ql, 1, true) then
            items[#items + 1] = a
        end
    end

    local per = 18
    local npg = math.max(1, math.ceil(#items / per))
    ui.spg = clamp(ui.spg, 1, npg)
    local first = (ui.spg - 1) * per

    if imgui.IsMouseClicked(0) then
        local mp = imgui.GetMousePos()
        ui.swipe = (mp.x >= gx and mp.x <= gx + gw and mp.y >= gy and mp.y <= gy + ch * 3.0)
    end

    if #items == 0 then
        UI.textc(dl, 18, gx + gw * 0.5, gy + 120.0 * u, P.dim, T('Nothing found', 'Ничего не найдено'))
    end

    for i = 0, per - 1 do
        local a = items[first + i + 1]
        if a == nil then
            break
        end

        local col, row = i % 6, math.floor(i / 6)
        local x0, y0 = gx + col * cw, gy + row * ch
        local on = UI.app_on(a)

        imgui.SetCursorScreenPos(V2(x0, y0))
        local clicked = UI.btn('##app' .. a.id, cw, ch)
        local act = imgui.IsItemActive()

        UI.tile(dl, x0 + cw * 0.5, y0 + 8.0 * u + tsz * 0.5, tsz, a.icon, a.cidx, on and 1.0 or 0.45, act, UI.app_badge(a))
        UI.textc(dl, 16, x0 + cw * 0.5, y0 + 8.0 * u + tsz + 16.0 * u, P.txt, UI.fit(a.name, 16, cw - 8.0 * u), on and 1.0 or 0.6)
        ui.icon_pos[a.id] = { (x0 + cw * 0.5 - wp.x) / u, (y0 + 8.0 * u + tsz * 0.5 - wp.y) / u, tsz / u }

        UI.touch(a, clicked, act, x0 + cw * 0.5, y0)
    end

    if imgui.IsMouseReleased(0) and ui.moved and ui.swipe and ui.menu == nil then
        local mp = imgui.GetMousePos()
        local dx, dy = mp.x - ui.press.x, mp.y - ui.press.y

        if math.abs(dx) > 60.0 * u and math.abs(dx) > math.abs(dy) * 1.3 then
            ui.spg = (dx < 0) and math.min(npg, ui.spg + 1) or math.max(1, ui.spg - 1)
        end
    end

    if npg > 1 then
        local dyc = wp.y + 466.0 * u
        local step = 20.0 * u
        local dxc = gx + gw * 0.5 - (npg - 1) * step * 0.5

        for i = 1, npg do
            local cx = dxc + (i - 1) * step
            imgui.SetCursorScreenPos(V2(cx - step * 0.5, dyc - 12.0 * u))
            if UI.btn('##sdot' .. i, step, 24.0 * u) then
                ui.spg = i
            end

            dl:AddCircleFilled(V2(cx, dyc), (i == ui.spg) and 4.8 * u or 3.4 * u, (i == ui.spg) and UI.cv(P.acc) or UI.c32(1.0, 1.0, 1.0, 0.45), 16)
        end
    end
end

function UI.home_pages(u, wp, dl, gx, gy, gw, cw, ch, tsz)
    local P = UI.P
    local mp = imgui.GetMousePos()
    local now = os.clock()

    ui.pg = clamp(ui.pg, 1, math.max(1, #pages))

    -- листание: новая страница въезжает сбоку
    if UI.last_pg ~= ui.pg then
        if UI.last_pg ~= nil then
            ui.slide = (ui.pg > UI.last_pg) and 130.0 or -130.0
        end
        UI.last_pg = ui.pg
    end

    ui.slide = ui.slide * (1.0 - math.min(1.0, (UI.dt or 0.016) * 11.0))
    if math.abs(ui.slide) < 0.5 then
        ui.slide = 0.0
    end

    local sl = ui.slide * u
    local fade = 1.0 - math.min(1.0, math.abs(ui.slide) / 130.0) * 0.85

    if ui.dr ~= nil and not imgui.IsMouseDown(0) and not imgui.IsMouseReleased(0) then
        ui.dr = nil
    end

    local dr = ui.dr
    local page = pages[ui.pg] or {}
    local list = {}

    for _, id in ipairs(page) do
        if dr == nil or dr.id ~= id then
            list[#list + 1] = id
        end
    end

    local function cell(i)
        local col, row = (i - 1) % 6, math.floor((i - 1) / 6)
        return gx + col * cw + cw * 0.5, gy + row * ch + 8.0 * u + tsz * 0.5
    end

    if imgui.IsMouseClicked(0) then
        ui.swipe = (mp.x >= gx and mp.x <= gx + gw and mp.y >= gy and mp.y <= gy + ch * 3.0)
    end

    -- перетаскивание: куда указывает палец
    local merge = nil
    if dr ~= nil then
        local col = math.floor((mp.x - gx) / cw)
        local row = math.floor((mp.y - gy) / ch)
        local want = nil

        if col >= 0 and col <= 5 and row >= 0 and row <= 2 then
            local idx = math.min(row * 6 + col + 1, #list + 1)
            local tid = list[idx]

            if tid ~= nil and folders[dr.id] == nil then
                local tx, ty = cell(idx)
                if math.abs(mp.x - tx) < tsz * 0.36 and math.abs(mp.y - ty) < tsz * 0.36 then
                    if dr.cand ~= tid then
                        dr.cand = tid
                        dr.cand_t = now
                    end
                    merge = tid
                end
            end

            if merge == nil then
                dr.cand = nil
                want = idx
            end
        else
            dr.cand = nil
        end

        if want ~= nil then
            if dr.pend ~= want then
                dr.pend = want
                dr.pend_t = now
            end

            if dr.slot == nil or now - dr.pend_t > 0.10 then
                dr.slot = want
            end
        end

        -- у правого/левого края: листаем страницы, у последней создаём новую
        local edge = 0
        if mp.y >= gy - 20.0 * u and mp.y <= gy + ch * 3.0 + 20.0 * u then
            if mp.x > gx + gw - 40.0 * u then
                edge = 1
            elseif mp.x < gx + 40.0 * u then
                edge = -1
            end
        end

        if edge ~= 0 then
            if dr.edge_dir ~= edge then
                dr.edge_dir = edge
                dr.edge_t = now
            end

            if now - dr.edge_t > 0.6 then
                dr.edge_t = now

                if edge > 0 then
                    if ui.pg < #pages then
                        ui.pg = ui.pg + 1
                        dr.slot = nil
                    elseif #list >= 1 then
                        pages[#pages + 1] = {}
                        ui.pg = #pages
                        dr.slot = nil
                    end
                elseif ui.pg > 1 then
                    ui.pg = ui.pg - 1
                    dr.slot = nil
                end
            end
        else
            dr.edge_dir = nil
        end
    end

    -- палец отпущен
    if dr ~= nil and imgui.IsMouseReleased(0) then
        ui.dr = nil

        if merge ~= nil and dr.cand == merge and now - dr.cand_t > 0.35 and UI.merge_into(dr.id, merge) then
            UI.layout_reflow(false)
        else
            UI.drop_to(dr.id, ui.pg, dr.slot)
        end

        save_config()
        dr = nil
    end

    -- что показывать на странице (с местом под перетаскиваемую иконку)
    local shown = {}
    for i, id in ipairs(list) do
        shown[i] = id
    end

    if dr ~= nil and merge == nil and dr.slot ~= nil then
        table.insert(shown, clamp(dr.slot, 1, #shown + 1), false)
    end

    local function begin_drag(id, i)
        ui.dr = { id = id, slot = i }
        ui.jig = true
        ui.menu = nil
    end

    if #shown == 0 and dr == nil then
        UI.textc(dl, 18, gx + gw * 0.5, gy + 120.0 * u, P.dim, T('The page is empty', 'Страница пуста'))
    end

    for i, id in ipairs(shown) do
        local a = (id ~= false) and UI.amap[id] or nil

        if a ~= nil then
            local tcx, tcy = cell(i)
            local rx, ry = UI.glide(id, (tcx - wp.x) / u, (tcy - wp.y) / u)
            local cx, cy = wp.x + rx * u + sl, wp.y + ry * u
            local jx, jy = 0.0, 0.0

            if ui.jig then
                jx = math.sin(now * 19.0 + i * 1.7) * 1.7 * u
                jy = math.cos(now * 23.0 + i * 1.1) * 1.3 * u
            end

            imgui.SetCursorScreenPos(V2(tcx - cw * 0.5, tcy - 8.0 * u - tsz * 0.5))
            local clicked = UI.btn('##app' .. id, cw, ch)
            local act = imgui.IsItemActive()

            local ready = (merge == id) and dr ~= nil and dr.cand == id and now - dr.cand_t > 0.35
            local sc = (merge == id) and 1.10 or 1.0
            local on = a.folder and true or UI.app_on(a)

            if a.folder then
                UI.folder_tile(dl, cx + jx, cy + jy, tsz * sc, folders[id], fade, act and not ui.jig)
            else
                UI.tile(dl, cx + jx, cy + jy, tsz * sc, a.icon, a.cidx, (on and 1.0 or 0.45) * fade, act and not ui.jig, UI.app_badge(a))
            end

            if merge == id then
                outline(dl, V2(cx - tsz * 0.6, cy - tsz * 0.6), V2(cx + tsz * 0.6, cy + tsz * 0.6),
                    ready and P.acc or V4(1.0, 1.0, 1.0, 0.35), tsz * 0.3, math.max(1.5, 2.5 * u))
            end

            UI.textc(dl, 16, cx, cy + tsz * 0.5 + 16.0 * u, P.txt, UI.fit(a.name, 16, cw - 8.0 * u), (on and 1.0 or 0.6) * fade)
            ui.icon_pos[id] = { (tcx - wp.x) / u, (tcy - wp.y) / u, tsz / u }

            if ui.dr == nil then
                if ui.jig then
                    if act and ui.moved then
                        begin_drag(id, i)
                    end
                else
                    UI.touch(a, clicked, act, tcx, tcy - tsz * 0.5 - 8.0 * u)

                    -- долго держали и повели палец: режим перемещения
                    if ui.menu ~= nil and ui.menu.id == id and ui.menu_fired and imgui.IsMouseDown(0) and ui.moved then
                        begin_drag(id, i)
                    end
                end
            end
        end
    end

    -- перетаскиваемая иконка следует за пальцем
    if ui.dr ~= nil then
        local a = UI.amap[ui.dr.id]
        if a ~= nil then
            local cx, cy = mp.x, mp.y - 20.0 * u
            dl:AddCircleFilled(V2(cx, cy + tsz * 0.55), tsz * 0.5, UI.c32(0.0, 0.0, 0.0, 0.25), 20)

            if a.folder then
                UI.folder_tile(dl, cx, cy, tsz * 1.12, folders[a.id], 0.95, false)
            else
                UI.tile(dl, cx, cy, tsz * 1.12, a.icon, a.cidx, 0.95, false, nil)
            end
        end
    end

    -- свайп по сетке: листание страниц
    if not ui.jig and imgui.IsMouseReleased(0) and ui.moved and ui.swipe and ui.menu == nil then
        local dx, dy = mp.x - ui.press.x, mp.y - ui.press.y

        if math.abs(dx) > 60.0 * u and math.abs(dx) > math.abs(dy) * 1.3 then
            if dx < 0 then
                ui.pg = math.min(#pages, ui.pg + 1)
            else
                ui.pg = math.max(1, ui.pg - 1)
            end
        end
    end

    -- точки страниц
    if #pages > 1 then
        local dyc = wp.y + 466.0 * u
        local step = 20.0 * u
        local dxc = gx + gw * 0.5 - (#pages - 1) * step * 0.5

        for i = 1, #pages do
            local cx = dxc + (i - 1) * step
            imgui.SetCursorScreenPos(V2(cx - step * 0.5, dyc - 12.0 * u))
            if UI.btn('##dot' .. i, step, 24.0 * u) then
                ui.pg = i
            end

            if i == ui.pg then
                dl:AddCircleFilled(V2(cx, dyc), 4.8 * u, UI.cv(P.acc), 16)
            else
                dl:AddCircleFilled(V2(cx, dyc), 3.4 * u, UI.c32(1.0, 1.0, 1.0, 0.45), 16)
            end
        end
    end
end

---------------------------------------------------------------------
-- калькулятор
---------------------------------------------------------------------

UI.calc = { disp = '0', acc = nil, op = nil, fresh = true, expr = '', err = false }

local function calc_str(v)
    if v ~= v or v == math.huge or v == -math.huge then
        return nil
    end

    if math.abs(v) >= 1e12 or (v ~= 0 and math.abs(v) < 1e-9) then
        return string.format('%.6g', v)
    end

    local s = string.format('%.10f', v)
    s = s:gsub('0+$', '')
    s = s:gsub('%.$', '')

    if s == '-0' or s == '' then
        s = '0'
    end

    return s
end

local function calc_apply(a, op, b)
    if op == '+' then
        return a + b
    elseif op == '-' then
        return a - b
    elseif op == '×' then
        return a * b
    elseif op == '÷' then
        if b == 0 then
            return nil
        end
        return a / b
    end

    return b
end

function UI.calc_press(k)
    local c = UI.calc

    if c.err then
        c.err, c.disp, c.acc, c.op, c.fresh, c.expr = false, '0', nil, nil, true, ''
    end

    if k == 'AC' then
        c.disp, c.acc, c.op, c.fresh, c.expr = '0', nil, nil, true, ''
    elseif k:match('^%d$') then
        if c.fresh then
            c.disp = k
            c.fresh = false
        elseif #c.disp < 12 then
            c.disp = (c.disp == '0') and k or (c.disp .. k)
        end
    elseif k == '.' then
        if c.fresh then
            c.disp = '0.'
            c.fresh = false
        elseif not c.disp:find('.', 1, true) then
            c.disp = c.disp .. '.'
        end
    elseif k == '+/-' then
        if c.disp ~= '0' then
            c.disp = (c.disp:sub(1, 1) == '-') and c.disp:sub(2) or ('-' .. c.disp)
        end
    elseif k == '%' then
        local v = tonumber(c.disp)
        if v ~= nil then
            c.disp = calc_str(v / 100) or '0'
        end
        c.fresh = true
    else
        local cur = tonumber(c.disp) or 0

        if c.op ~= nil and not c.fresh then
            local r = calc_apply(c.acc, c.op, cur)
            if r == nil then
                c.err, c.disp, c.acc, c.op, c.fresh, c.expr = true, T('Error', 'Ошибка'), nil, nil, true, ''
                return
            end
            c.acc = r
            c.disp = calc_str(r) or '0'
        elseif c.op == nil then
            c.acc = cur
        end

        if k == '=' then
            c.op = nil
            c.expr = ''
        else
            c.op = k
            c.expr = (calc_str(c.acc or 0) or '') .. ' ' .. k
        end

        c.fresh = true
    end
end

function UI.page_calc(u, wp)
    local dl = imgui.GetWindowDrawList()
    local P = UI.P
    local ax, ay, aw, ah = UI.area(u, wp)
    local c = UI.calc

    local d, gap = 74.0 * u, 12.0 * u
    local bw = 4.0 * d + 3.0 * gap
    local x0 = ax + (aw - bw) * 0.5
    local y0 = ay + 2.0 * u
    local dh = 88.0 * u

    UI.glass(dl, x0, y0, x0 + bw, y0 + dh, 26.0 * u, false)
    UI.textr(dl, 15, x0 + bw - 24.0 * u, y0 + 20.0 * u, P.dim, c.expr or '')
    UI.textr(dl, 46, x0 + bw - 24.0 * u, y0 + dh * 0.62, P.txt, UI.fit(c.disp, 46, bw - 48.0 * u))

    local rows = {
        { 'AC', '+/-', '%', '÷' },
        { '7', '8', '9', '×' },
        { '4', '5', '6', '-' },
        { '1', '2', '3', '+' },
        { '0', '.', '=' }
    }

    local ops = { ['÷'] = true, ['×'] = true, ['-'] = true, ['+'] = true, ['='] = true }
    local funcs = { ['AC'] = true, ['+/-'] = true, ['%'] = true }
    local pressed = nil

    for r, row in ipairs(rows) do
        local y = y0 + dh + gap + (r - 1) * (d + gap)
        local col = 0

        for _, k in ipairs(row) do
            local w = (k == '0') and (2.0 * d + gap) or d
            local x = x0 + col * (d + gap)

            imgui.SetCursorScreenPos(V2(x, y))
            local clicked = UI.btn('##ck' .. k, w, d)
            local act = imgui.IsItemActive()

            local fill, tcol
            if ops[k] then
                if c.op == k and c.fresh and k ~= '=' then
                    fill, tcol = UI.c32(1.0, 1.0, 1.0, 1.0), V4(1.0, 0.55, 0.02, 1.0)
                else
                    fill, tcol = UI.c32(1.0, 0.60, 0.04, act and 0.8 or 1.0), V4(1.0, 1.0, 1.0, 1.0)
                end
            elseif funcs[k] then
                fill, tcol = UI.c32(0.64, 0.65, 0.72, act and 0.75 or 1.0), V4(0.06, 0.06, 0.09, 1.0)
            else
                fill, tcol = UI.c32(0.22, 0.22, 0.28, act and 0.75 or 1.0), P.txt
            end

            dl:AddRectFilled(V2(x, y), V2(x + w, y + d), fill, d * 0.5)

            if k == '0' then
                UI.textm(dl, 30, x + 30.0 * u, y + d * 0.5, tcol, k)
            else
                UI.textc(dl, 30, x + w * 0.5, y + d * 0.5, tcol, k)
            end

            if clicked then
                pressed = k
            end

            col = col + ((k == '0') and 2 or 1)
        end
    end

    if pressed ~= nil then
        UI.calc_press(pressed)
    end
end

---------------------------------------------------------------------
-- браузер с вкладками (библиотека webviews: на каждую вкладку свой WebView)
---------------------------------------------------------------------

UI.BR_BASE = 9320
UI.br = { tabs = {}, cur = 1, n = 0, init = false, shown = nil, typing = false, addr = imgui.new.char[512]() }

function UI.br_save()
    for i = #btabs, 1, -1 do
        btabs[i] = nil
    end

    for _, t in ipairs(UI.br.tabs) do
        btabs[#btabs + 1] = { url = t.page_url or t.url }
    end

    save_config()
end

function UI.br_report(t)
    local lib = UI.web.lib
    if lib and t.created then
        pcall(lib.executeJS, t.bid, "console.log('HC_URL:'+location.href+'\\t'+document.title);")
    end
end

function UI.br_on_loaded(t)
    local lib = UI.web.lib
    if not lib then
        return
    end

    pcall(lib.executeJS, t.bid, UI.web_zoom_js())
    t.zoomed = true
    UI.br_report(t)
end

function UI.br_find(bid)
    for _, t in ipairs(UI.br.tabs) do
        if t.bid == bid then
            return t
        end
    end

    return nil
end

function UI.br_new_tab(url)
    local br = UI.br
    if #br.tabs >= 8 then
        toast(T('Tab limit: 8', 'Максимум 8 вкладок'))
        return
    end

    br.n = br.n + 1
    br.tabs[#br.tabs + 1] = {
        bid = UI.BR_BASE + br.n, url = url or 'https://www.google.com', created = false, loaded = false, crashed = false,
        progress = 0, vis = false, pos = { x = -99999, y = -99999, w = 0, h = 0 }, zoomed = false, t0 = 0, title = '',
        on_loaded = UI.br_on_loaded
    }
    br.cur = #br.tabs
    br.shown = nil
end

function UI.br_destroy(t)
    local lib = UI.web.lib
    if lib and t.created then
        pcall(function()
            lib.setClickable(t.bid, false)
            lib.setVisible(t.bid, false)
            lib.deleteBrowser(t.bid)
        end)
    end

    t.created, t.vis, t.loaded = false, false, false
end

function UI.br_close_tab(i)
    local br = UI.br
    local t = br.tabs[i]
    if t == nil then
        return
    end

    UI.br_destroy(t)
    table.remove(br.tabs, i)

    if #br.tabs == 0 then
        UI.br_new_tab('https://www.google.com')
    end

    br.cur = clamp(br.cur, 1, #br.tabs)
    br.shown = nil
    UI.br_save()
end

function UI.br_hide_all(destroy)
    local lib = UI.web.lib
    if not lib then
        return
    end

    for _, t in ipairs(UI.br.tabs) do
        if t.created and (t.vis or destroy) then
            pcall(function()
                lib.setClickable(t.bid, false)
                lib.setVisible(t.bid, false)
            end)
            t.vis = false

            if destroy then
                pcall(lib.deleteBrowser, t.bid)
                t.created = false
            end
        end
    end
end

-- то, что ввёл человек: ссылка, адрес без схемы или поисковый запрос
function UI.br_resolve(text)
    text = trim(text or '')
    if text == '' then
        return nil
    end

    if text:match('^%a[%w%+%.%-]*://') then
        return text
    end

    if text:find('%s') or not text:find('%.') then
        return 'https://www.google.com/search?q=' .. text:gsub('[^%w%-_%.~]', function(ch)
            return string.format('%%%02X', ch:byte())
        end)
    end

    return 'https://' .. text
end

function UI.page_browser(u, wp)
    local lib = UI.web_lib()
    local br = UI.br
    local P = UI.P
    local dl = imgui.GetWindowDrawList()
    local ax, ay, aw, ah = UI.area(u, wp)

    if not br.init then
        br.init = true
        for _, t in ipairs(btabs) do
            UI.br_new_tab(t.url)
        end
        if #br.tabs == 0 then
            UI.br_new_tab('https://www.google.com')
        end
        br.cur = 1
    end

    br.cur = clamp(br.cur, 1, #br.tabs)
    local tab = br.tabs[br.cur]

    if lib == nil then
        UI.textc(dl, 20, ax + aw * 0.5, ay + 150.0 * u, P.txt, T('The webviews library was not found', 'Библиотека webviews не найдена'))
        UI.textc(dl, 16, ax + aw * 0.5, ay + 190.0 * u, P.dim, T('Put webviews into the lib folder. Meanwhile you can open the site in Chrome.',
            'Положи webviews в папку lib. А пока можно открыть сайт в Chrome.'))
        if UI.button('##brchrome0', T('Open in Chrome', 'Открыть в Chrome'), ax + aw * 0.5 - 150.0 * u, ay + 230.0 * u, 300.0 * u, 54.0 * u, 'primary', 'fwd') then
            open_url(tab.url)
        end
        return
    end

    UI.web.br_drawn = true
    local B = tab.bid
    local th, gap = 44.0 * u, 8.0 * u

    -- ===== вкладки =====
    local ntabs = #br.tabs
    local plus_w = 44.0 * u
    local tw = math.min(190.0 * u, (aw - plus_w - gap * ntabs) / ntabs)
    local x = ax
    local sel_i, close_i = nil, nil

    for i, t in ipairs(br.tabs) do
        local on = (i == br.cur)

        imgui.SetCursorScreenPos(V2(x, ay))
        if UI.btn('##brt' .. i, tw - 32.0 * u, th) then
            sel_i = i
        end

        dl:AddRectFilled(V2(x, ay), V2(x + tw, ay + th), UI.cv(on and P.acc or P.fill), th * 0.5)
        if not on then
            outline(dl, V2(x, ay), V2(x + tw, ay + th), P.edge, th * 0.5, math.max(1.0, 1.2 * u))
        end

        local title = (t.title ~= nil and t.title ~= '') and t.title or url_host(t.page_url or t.url)
        UI.textm(dl, 16, x + 18.0 * u, ay + th * 0.5, on and UI.W or P.txt, UI.fit(title, 16, tw - 58.0 * u))

        imgui.SetCursorScreenPos(V2(x + tw - 34.0 * u, ay))
        if UI.btn('##brx' .. i, 34.0 * u, th) then
            close_i = i
        end
        draw_icon(dl, 'close', x + tw - 18.0 * u, ay + th * 0.5, 5.5 * u, on and UI.W or P.dim)

        x = x + tw + gap
    end

    imgui.SetCursorScreenPos(V2(x, ay))
    local plus = UI.btn('##brplus', plus_w, th)
    UI.glass(dl, x, ay, x + plus_w, ay + th, th * 0.5, false)
    draw_icon(dl, 'plus', x + plus_w * 0.5, ay + th * 0.5, 8.0 * u, P.txt)

    if close_i ~= nil then
        UI.br_close_tab(close_i)
        return
    elseif plus then
        UI.br_new_tab('https://www.google.com')
        UI.br_save()
        return
    elseif sel_i ~= nil and sel_i ~= br.cur then
        br.cur = sel_i
        br.shown = nil
        return
    end

    -- ===== панель: назад, вперёд, обновить, адрес, масштаб =====
    local y2 = ay + th + gap
    local bs = 44.0 * u

    local function rb(idn, bx, label, kind)
        imgui.SetCursorScreenPos(V2(bx, y2))
        local clicked = UI.btn(idn, bs, th)
        UI.glass(dl, bx, y2, bx + bs, y2 + th, th * 0.5, imgui.IsItemActive())
        if kind == 'icon' then
            draw_icon(dl, label, bx + bs * 0.5, y2 + th * 0.5, 9.0 * u, P.txt)
        else
            UI.textc(dl, 22, bx + bs * 0.5, y2 + th * 0.5, P.txt, label)
        end
        return clicked
    end

    local lx = ax
    if rb('##brback', lx, 'back', 'icon') then
        pcall(lib.executeJS, B, 'history.back();')
    end
    lx = lx + bs + gap
    if rb('##brfwd', lx, 'fwd', 'icon') then
        pcall(lib.executeJS, B, 'history.forward();')
    end
    lx = lx + bs + gap
    if rb('##brreload', lx, 'refresh', 'icon') then
        tab.loaded, tab.progress, tab.t0 = false, 0, os.clock()
        pcall(lib.executeJS, B, 'location.reload();')
    end
    lx = lx + bs + gap

    -- правая часть
    local rx = ax + aw - bs
    local function zoom_all()
        save_config()
        for _, t in ipairs(br.tabs) do
            if t.created then
                pcall(lib.executeJS, t.bid, UI.web_zoom_js())
            end
        end
    end

    local cl = 'Chrome'
    local cw = UI.tw(cl, 16) + 30.0 * u
    rx = ax + aw - cw
    imgui.SetCursorScreenPos(V2(rx, y2))
    local chrome = UI.btn('##brchrome', cw, th)
    UI.glass(dl, rx, y2, rx + cw, y2 + th, th * 0.5, imgui.IsItemActive())
    UI.textc(dl, 16, rx + cw * 0.5, y2 + th * 0.5, P.txt, cl)

    -- YouTube: «Плеер» открывает ролик во встроенном плеере (надёжнее обычной страницы в WebView)
    local yt = UI.yt_id(tab.page_url or tab.url)
    if yt ~= nil then
        local plabel = T('Player', 'Плеер')
        local plw = UI.tw(plabel, 16) + 30.0 * u
        rx = rx - gap - plw
        imgui.SetCursorScreenPos(V2(rx, y2))
        local pclick = UI.btn('##brplayer', plw, th)
        UI.glass(dl, rx, y2, rx + plw, y2 + th, th * 0.5, imgui.IsItemActive())
        UI.textc(dl, 16, rx + plw * 0.5, y2 + th * 0.5, P.acc, plabel)

        if pclick then
            tab.url = UI.yt_embed(yt)
            tab.page_url = nil
            tab.title = ''
            br.shown = nil
            br.typing = false
            UI.br_save()
        end
    end

    rx = rx - gap - bs
    if rb('##brzin', rx, '+', 'text') then
        cfg.web_zoom = clamp(math.floor(cfg.web_zoom * 10.0 + 0.5) / 10.0 + 0.1, 0.3, 1.5)
        zoom_all()
    end

    local pw = 58.0 * u
    rx = rx - gap - pw
    UI.textc(dl, 16, rx + pw * 0.5, y2 + th * 0.5, P.txt, math.floor(cfg.web_zoom * 100.0 + 0.5) .. '%')

    rx = rx - gap - bs
    if rb('##brzout', rx, '-', 'text') then
        cfg.web_zoom = clamp(math.floor(cfg.web_zoom * 10.0 + 0.5) / 10.0 - 0.1, 0.3, 1.5)
        zoom_all()
    end

    rx = rx - gap - bs
    local go = rb('##brgo', rx, 'fwd', 'icon')

    -- адресная строка
    local want = tab.page_url or tab.url
    if br.shown ~= want and not br.typing then
        ffi.copy(br.addr, want:sub(1, 500))
        br.shown = want
    end

    UI.input('##braddr', br.addr, lx, y2, rx - gap - lx, th)
    br.typing = imgui.IsItemActive()

    if go then
        local url = UI.br_resolve(ffi.string(br.addr))
        if url ~= nil then
            tab.url = url
            tab.page_url = nil
            tab.title = ''
            br.shown = nil
            br.typing = false
            UI.br_save()
        end
    end

    -- ===== создание / переход / показ =====
    if not tab.created then
        if pcall(lib.createBrowser, B, tab.url) then
            tab.created, tab.loaded, tab.crashed, tab.progress, tab.vis = true, false, false, 0, false
            tab.req, tab.t0, tab.zoomed = tab.url, os.clock(), false
            tab.pos = { x = -99999, y = -99999, w = 0, h = 0 }
        end
    elseif tab.req ~= tab.url then
        pcall(lib.changeUrl, B, tab.url)
        tab.req, tab.loaded, tab.progress, tab.t0, tab.zoomed = tab.url, false, 0, os.clock(), false
    end

    for _, t in ipairs(br.tabs) do
        if t ~= tab and t.vis and t.created then
            pcall(function()
                lib.setClickable(t.bid, false)
                lib.setVisible(t.bid, false)
            end)
            t.vis = false
        end
    end

    if tab.created and not tab.vis and not UI.tr_busy() then
        pcall(function()
            lib.setClickable(B, true)
            lib.setVisible(B, true)
        end)
        tab.vis = true
    end

    if tab.created and not tab.zoomed and os.clock() - tab.t0 > 3.0 then
        UI.br_on_loaded(tab)
    end

    if tab.created and tab.loaded and os.clock() - (tab.last_rep or 0) > 1.5 then
        tab.last_rep = os.clock()
        UI.br_report(tab)
    end

    -- полоса загрузки и область страницы
    local by = y2 + th + 3.0 * u
    if tab.created and not tab.loaded and tab.progress > 0 and tab.progress < 100 then
        dl:AddRectFilled(V2(ax, by), V2(ax + aw, by + 3.0 * u), UI.c32(1.0, 1.0, 1.0, 0.15), 2.0 * u)
        dl:AddRectFilled(V2(ax, by), V2(ax + aw * tab.progress / 100.0, by + 3.0 * u), UI.cv(P.acc), 2.0 * u)
    end

    local py = y2 + th + 10.0 * u
    local pxw, pxh = aw, ay + ah - py

    dl:AddRectFilled(V2(ax, py), V2(ax + pxw, py + pxh), UI.c32(0.06, 0.06, 0.09, 0.96), 14.0 * u)

    if tab.created then
        if tab.pos.x ~= ax or tab.pos.y ~= py then
            pcall(lib.setPos, B, ax, py)
        end
        if tab.pos.w ~= pxw or tab.pos.h ~= pxh then
            pcall(lib.setSize, B, pxw, pxh)
        end
        tab.pos = { x = ax, y = py, w = pxw, h = pxh }
    end

    if tab.crashed then
        UI.textc(dl, 19, ax + pxw * 0.5, py + pxh * 0.5 - 30.0 * u, P.txt, T('The page crashed', 'Страница аварийно закрылась'))
        if UI.button('##brretry', T('Retry', 'Повторить'), ax + pxw * 0.5 - 100.0 * u, py + pxh * 0.5, 200.0 * u, 50.0 * u, 'primary', 'refresh') then
            tab.created = false
            tab.crashed = false
        end
    end

    imgui.SetCursorScreenPos(V2(ax, py))
    imgui.Dummy(V2(pxw, pxh))

    if chrome then
        open_url(tab.page_url or tab.url)
    end
end

UI.PAGES = {

    recents = UI.page_recents,
    sys_scripts = UI.page_scripts,
    sys_add = UI.page_add,
    sys_wall = UI.page_wall,
    sys_browser = UI.page_browser,
    sys_calc = UI.page_calc,
    sys_import = UI.page_import,
    sys_updates = UI.page_updates,
    sys_settings = UI.page_settings,
    sys_about = UI.page_about,
    sys_reset = UI.page_reset
}

---------------------------------------------------------------------
-- окно
---------------------------------------------------------------------

function UI.frame_begin(u)
    if imgui.IsMouseClicked(0) then
        local mp = imgui.GetMousePos()
        ui.press = { x = mp.x, y = mp.y }
        ui.moved = false
        ui.menu_fired = false
        ui.hold_id = nil
    end

    if imgui.IsMouseDown(0) then
        local mp = imgui.GetMousePos()
        if math.abs(mp.x - ui.press.x) + math.abs(mp.y - ui.press.y) > 14.0 * u then
            ui.moved = true
        end
    end
end

function UI.push_style(u)
    local a = UI.P.acc

    local cols = {
        { imgui.Col.WindowBg, CLEAR },
        { imgui.Col.ChildBg, CLEAR },
        { imgui.Col.Border, CLEAR },
        { imgui.Col.Text, TXT },
        { imgui.Col.FrameBg, V4(0.15, 0.15, 0.20, 0.90) },
        { imgui.Col.FrameBgHovered, V4(0.19, 0.19, 0.25, 0.90) },
        { imgui.Col.FrameBgActive, V4(0.23, 0.23, 0.30, 0.90) },
        { imgui.Col.ScrollbarBg, CLEAR },
        { imgui.Col.ScrollbarGrab, V4(a.x, a.y, a.z, 0.55) },
        { imgui.Col.ScrollbarGrabHovered, V4(a.x, a.y, a.z, 0.75) },
        { imgui.Col.ScrollbarGrabActive, V4(a.x, a.y, a.z, 0.95) }
    }

    for _, c in ipairs(cols) do
        imgui.PushStyleColor(c[1], c[2])
    end

    imgui.PushStyleVarFloat(imgui.StyleVar.WindowRounding, 0.0)
    imgui.PushStyleVarFloat(imgui.StyleVar.ChildRounding, 0.0)
    imgui.PushStyleVarFloat(imgui.StyleVar.FrameRounding, 14.0 * u)
    imgui.PushStyleVarFloat(imgui.StyleVar.WindowBorderSize, 0.0)
    imgui.PushStyleVarFloat(imgui.StyleVar.ChildBorderSize, 0.0)
    imgui.PushStyleVarFloat(imgui.StyleVar.ScrollbarSize, 10.0 * u)
    imgui.PushStyleVarVec2(imgui.StyleVar.WindowPadding, V2(0.0, 0.0))
    imgui.PushStyleVarVec2(imgui.StyleVar.ItemSpacing, V2(10.0 * u, 10.0 * u))

    return #cols
end

function UI.pop_style(ncol)
    imgui.PopStyleVar(8)
    imgui.PopStyleColor(ncol)
end

-- рамка планшета в стиле iPad: боковые кнопки, металлический кант, чёрная рамка вокруг экрана
function UI.draw_bezel(wp, W, H, u)
    local fdl = imgui.GetForegroundDrawList()
    local x1, y1, x2, y2 = wp.x, wp.y, wp.x + W, wp.y + H
    local r = UI.CORNER * u
    local black, metal = 12.0 * u, 4.0 * u

    -- кнопки на корпусе (за металлическим кантом)
    local out = black + metal
    local btn = UI.c32(0.46, 0.47, 0.51, 1.0)
    local bw = 3.5 * u

    fdl:AddRectFilled(V2(x2 - 130.0 * u, y1 - out - bw), V2(x2 - 80.0 * u, y1 - out + 1.0 * u), btn, 2.0 * u)
    fdl:AddRectFilled(V2(x2 + out - 1.0 * u, y1 + 90.0 * u), V2(x2 + out + bw, y1 + 140.0 * u), btn, 2.0 * u)
    fdl:AddRectFilled(V2(x2 + out - 1.0 * u, y1 + 152.0 * u), V2(x2 + out + bw, y1 + 202.0 * u), btn, 2.0 * u)

    -- металлический кант
    outline(fdl, V2(x1 - out, y1 - out), V2(x2 + out, y2 + out), V4(0.66, 0.67, 0.71, 1.0), r + out, metal)

    -- тёмный ободок под кантом и чёрная рамка
    outline(fdl, V2(x1 - black, y1 - black), V2(x2 + black, y2 + black), V4(0.015, 0.015, 0.02, 1.0), r + black, black)

    -- тонкая светлая кромка стекла по внутреннему краю
    outline(fdl, V2(x1, y1), V2(x2, y2), V4(1.0, 1.0, 1.0, 0.10), r, math.max(1.0, u))
end

function UI.draw()
    local sx, sy = getScreenResolution()
    local H = sy * 0.88 * cfg.menu_scale
    local u = H / DH
    local W = DW * u

    local BZ = UI.BEZEL * 2.0

    if W + BZ * u > sx * 0.98 then
        u = sx * 0.98 / (DW + BZ)
        H = DH * u
        W = DW * u
    end
    if H + BZ * u > sy * 0.98 then
        u = sy * 0.98 / (DH + BZ)
        H = DH * u
        W = DW * u
    end

    cur_u = u
    cur_fs = u

    UI.P = UI.pal()
    local tnow = os.clock()
    UI.dt = math.min(0.1, tnow - (UI.tlast or tnow))
    UI.tlast = tnow
    UI.frame = UI.frame + 1

    UI.build_apps()
    if UI.layout_sync() then
        save_config()
    end

    UI.lock = (ui.menu ~= nil)
    ui.slider_busy = false

    if ui_font ~= nil then
        imgui.PushFont(ui_font)
    end

    local ncol = UI.push_style(u)

    imgui.SetNextWindowPos(V2(sx * 0.5, sy * 0.5), imgui.Cond.Always, V2(0.5, 0.5))
    imgui.SetNextWindowSize(V2(W, H), imgui.Cond.Always)

    local flags = bit.bor(
        imgui.WindowFlags.NoTitleBar,
        imgui.WindowFlags.NoResize,
        imgui.WindowFlags.NoMove,
        imgui.WindowFlags.NoCollapse,
        imgui.WindowFlags.NoScrollbar,
        imgui.WindowFlags.NoScrollWithMouse,
        imgui.WindowFlags.NoSavedSettings,
        imgui.WindowFlags.NoBackground
    )

    local close_requested = false

    if imgui.Begin('##hubcore', nil, flags) then
        set_fs()

        local wp = imgui.GetWindowPos()
        local dl = imgui.GetWindowDrawList()

        UI.frame_begin(u)

        -- обои, рамка, эффекты
        local wall, tex = UI.cur_wall()
        local uv0, uv1 = nil, nil
        if tex ~= nil then
            uv0, uv1 = UI.cover(tex, W, H)
        end

        UI.draw_wall(dl, wp.x, wp.y, W, H, UI.CORNER * u, wall, tex and tex.tex or nil, uv0, uv1)
        outline(dl, V2(wp.x, wp.y), V2(wp.x + W, wp.y + H), V4(1.0, 1.0, 1.0, 0.20), UI.CORNER * u, math.max(1.5, 2.0 * u))
        UI.fx_run(dl, wp, u)

        if UI.status_bar(dl, u, wp, W) then
            close_requested = true
        end

        UI.web.drawn = false
        UI.web.br_drawn = false

        local pg = ui.page
        if pg == 'home' then
            UI.page_home(u, wp, dl)
        elseif pg:sub(1, 6) == 'entry:' then
            UI.page_entry(u, wp, pg:sub(7))
        elseif pg:sub(1, 4) == 'web:' then
            UI.page_web(u, wp, pg:sub(5))
        elseif UI.PAGES[pg] ~= nil then
            UI.PAGES[pg](u, wp)
        else
            UI.go_home()
        end

        if not UI.web.drawn then
            UI.web_hide(false)
        end

        if not UI.web.br_drawn then
            UI.br_hide_all(false)
        end

        UI.tr_draw(dl, u, wp, W, H)
        UI.nav_bar(dl, u, wp, W)
        UI.draw_menu(u, wp, W, H)

        UI.draw_bezel(wp, W, H, u)

        -- уведомление
        if os.clock() < ui.toast_until then
            local fdl = imgui.GetForegroundDrawList()
            local px = UI.px(19)
            local tw = UI.tw(ui.toast, 19)
            local pw = tw + 56.0 * u
            local ph = px * 2.1
            local bx = wp.x + (W - pw) * 0.5
            local by = wp.y + 578.0 * u - ph

            fdl:AddRectFilled(V2(bx, by), V2(bx + pw, by + ph), UI.c32(0.10, 0.10, 0.15, 0.97), ph * 0.5)
            outline(fdl, V2(bx, by), V2(bx + pw, by + ph), UI.P.acc, ph * 0.5, 2.0)
            fdl:AddTextFontPtr(imgui.GetFont(), px, V2(bx + 28.0 * u, by + (ph - px) * 0.5), UI.c32(0.96, 0.95, 0.98, 1.0), ui.toast)
        end
    end
    imgui.End()

    UI.pop_style(ncol)

    if ui_font ~= nil then
        imgui.PopFont()
    end

    if close_requested then
        set_hub(false)
    end
end

---------------------------------------------------------------------
-- диагностика видео в браузере: команда /hubvideo
--  Запускает в открытой странице проверку: какие кодеки и режимы поддерживает WebView,
--  доступны ли куки и хранилище, не стоит ли CSS zoom, и что делает первый <video> на странице.
--  Итог пишется в чат, в лог и в файл config/HubCore.video.log.
---------------------------------------------------------------------

UI.VIDEO_PROBE_JS = [==[(function(){var r=[];function a(k,v){r.push(k+'='+v);}
try{a('ua',navigator.userAgent);}catch(e){}
try{var v=document.createElement('video');
a('mp4_h264',v.canPlayType('video/mp4; codecs="avc1.42E01E"')||'no');
a('webm_vp9',v.canPlayType('video/webm; codecs="vp9"')||'no');
a('av1',v.canPlayType('video/mp4; codecs="av01.0.05M.08"')||'no');
a('hls',v.canPlayType('application/vnd.apple.mpegurl')||'no');}catch(e){a('video','error');}
try{var ms=(typeof MediaSource!=='undefined');a('mse',ms?'yes':'no');
if(ms){a('mse_h264',MediaSource.isTypeSupported('video/mp4; codecs="avc1.4d401f"'));
a('mse_vp9',MediaSource.isTypeSupported('video/webm; codecs="vp9"'));
a('mse_av1',MediaSource.isTypeSupported('video/mp4; codecs="av01.0.05M.08"'));}}catch(e){a('mse','error');}
a('fullscreen',!!(document.fullscreenEnabled||document.webkitFullscreenEnabled));
a('cookies',navigator.cookieEnabled);
try{localStorage.setItem('hc_t','1');localStorage.removeItem('hc_t');a('storage','ok');}catch(e){a('storage','blocked');}
a('zoom',document.documentElement.style.zoom||'none');
a('dpr',window.devicePixelRatio);
a('size',innerWidth+'x'+innerHeight);
try{var c=document.createElement('canvas');a('webgl',(c.getContext('webgl')||c.getContext('experimental-webgl'))?'yes':'no');}catch(e){a('webgl','error');}
a('host',location.hostname);
var vs=document.getElementsByTagName('video');a('videos',vs.length);
if(vs.length){var x=vs[0];a('v_state','ready'+x.readyState+' net'+x.networkState+' paused'+x.paused+' err'+(x.error?x.error.code:'none')+' size'+x.videoWidth+'x'+x.videoHeight+' t'+x.currentTime.toFixed(1));}
console.log('HC_DIAG:'+r.join(' | '));})();]==]

local function hub_say(text)
    print('[HubCore] ' .. text)
    if sampAddChatMessage ~= nil then
        sampAddChatMessage('{66AAFF}[HubCore]{FFFFFF} ' .. text, -1)
    end
end

-- разбор ответа страницы и вывод вердикта
function UI.video_report(raw)
    local f = {}
    for k, v in raw:gmatch('([%w_]+)=([^|]*)') do
        f[k] = trim(v)
    end

    local verdict = {}
    local function add(ru, en)
        verdict[#verdict + 1] = T(en, ru)
    end

    if f.mse == 'no' or f.mse == 'error' then
        add('У WebView нет MediaSource: плеер YouTube не запустится. Обнови Android System WebView в Google Play.',
            'WebView has no MediaSource: the YouTube player cannot start. Update Android System WebView in Google Play.')
    elseif f.mse_h264 ~= 'true' and f.mse_vp9 ~= 'true' and f.mse ~= nil then
        add('Нет кодеков H.264 и VP9 для потокового видео: ролики не декодируются. Смотри видео через кнопку Chrome.',
            'No H.264/VP9 for streaming video: videos cannot be decoded. Use the Chrome button.')
    end

    if f.storage == 'blocked' or f.cookies == 'false' then
        add('Куки или хранилище страницы заблокированы: YouTube может не запускать плеер.',
            'Cookies or page storage are blocked: YouTube may refuse to start the player.')
    end

    if f.zoom ~= nil and f.zoom ~= 'none' and f.zoom ~= '' and f.host ~= nil
        and (f.host:find('youtube', 1, true) or f.host:find('youtu.be', 1, true)) then
        add('На странице YouTube включён CSS zoom. Перезагрузи страницу (кнопка обновления): в этой версии хаба он на видеосайтах не применяется.',
            'CSS zoom is set on a YouTube page. Reload the page: this hub version no longer applies it on video sites.')
    end

    if f.v_state ~= nil then
        local ready = tonumber(f.v_state:match('ready(%d+)')) or 0
        local err = f.v_state:match('err(%w+)') or 'none'
        local vw, vh = f.v_state:match('size(%d+)x(%d+)')
        vw, vh = tonumber(vw) or 0, tonumber(vh) or 0

        if err ~= 'none' then
            local names = { ['1'] = 'прервано', ['2'] = 'сетевая ошибка', ['3'] = 'ошибка декодирования', ['4'] = 'формат не поддерживается' }
            local namesen = { ['1'] = 'aborted', ['2'] = 'network error', ['3'] = 'decode error', ['4'] = 'format not supported' }
            add('Видео вернуло ошибку ' .. err .. ': ' .. (names[err] or '?'), 'Video error ' .. err .. ': ' .. (namesen[err] or '?'))
        elseif ready >= 2 and (vw == 0 or vh == 0) then
            add('Поток идёт, а картинки нет: проблема отрисовки видеослоя (WebView поверх игры). Настраивается в библиотеке webviews, не в хабе. Смотри через Chrome.',
                'Stream plays but there is no picture: video layer rendering problem (WebView over the game). It is set in the webviews library, not in the hub. Use Chrome.')
        elseif ready == 0 then
            add('Плеер не стартовал: нажми кнопку Play на видео. Автозапуск без касания WebView запрещает.',
                'The player has not started: tap Play on the video. WebView blocks autoplay without a tap.')
        end
    elseif f.videos == '0' and f.host ~= nil and f.host:find('youtube', 1, true) then
        add('На странице нет элемента видео: открой ролик (watch?v=...) или нажми «Плеер».',
            'There is no video element on the page: open a video (watch?v=...) or tap Player.')
    end

    if #verdict == 0 then
        add('Явных проблем на стороне WebView не найдено. Если видео всё равно не идёт, отправь файл config/HubCore.video.log.',
            'No obvious WebView problems found. If the video still fails, send config/HubCore.video.log.')
    end

    -- в файл: сырой ответ и вердикт
    pcall(function()
        ensure_dir()
        local fh = io.open(CONFIG_DIR .. '/HubCore.video.log', 'w')
        if fh ~= nil then
            fh:write('HubCore ' .. HUB_VERSION .. ' video probe\n' .. os.date('%Y-%m-%d %H:%M:%S') .. '\n\n')
            fh:write((raw:gsub(' | ', '\n')) .. '\n\n== verdict ==\n' .. table.concat(verdict, '\n') .. '\n')
            fh:close()
        end
    end)

    -- в чат и лог: коротко
    hub_say('video: mse=' .. tostring(f.mse) .. ' h264=' .. tostring(f.mse_h264) .. ' vp9=' .. tostring(f.mse_vp9)
        .. ' av1=' .. tostring(f.mse_av1) .. ' fs=' .. tostring(f.fullscreen) .. ' zoom=' .. tostring(f.zoom))
    for _, line in ipairs(verdict) do
        hub_say(line)
    end
    hub_say(T('Full report: config/HubCore.video.log', 'Полный отчёт: config/HubCore.video.log'))
    toast(T('Video check finished: see the chat', 'Проверка видео завершена: смотри чат'))
end

function UI.video_probe()
    local lib = UI.web_lib()

    if lib == nil then
        hub_say(T('webviews library not found', 'Библиотека webviews не найдена'))
        return
    end

    local target = nil
    local tab = UI.br.tabs[UI.br.cur]

    if tab ~= nil and tab.created then
        target = tab.bid
    elseif UI.web.created then
        target = UI.WEB_BID
    end

    if target == nil then
        hub_say(T('Open the Browser app, load a page (best of all a YouTube video) and run /hubvideo again',
            'Открой приложение «Браузер», загрузи страницу (лучше видео на YouTube) и повтори /hubvideo'))
        return
    end

    pcall(lib.executeJS, target, UI.VIDEO_PROBE_JS)
    hub_say(T('Probe sent, wait 2 seconds...', 'Проверка запущена, подожди 2 секунды...'))
end

-- диагностика: ищет в загрузчике функции встроенного браузера / webview (команда /hubweb)
function UI.web_probe()
    local out = {}
    local function add(t)
        out[#out + 1] = t
    end

    local pats = { 'web', 'browser', 'cef', 'html', 'url', 'view', 'neo', 'chrome', 'http', 'link', 'window', 'gui', 'overlay', 'android', 'jni' }
    local function hit(name)
        local l = tostring(name):lower()
        for _, p in ipairs(pats) do
            if l:find(p, 1, true) then
                return true
            end
        end
        return false
    end

    local function keys_of(t, limit)
        local list = {}
        pcall(function()
            for k, v in pairs(t) do
                list[#list + 1] = tostring(k) .. ' : ' .. type(v)
            end
        end)
        table.sort(list)
        local res = {}
        for i = 1, math.min(#list, limit) do
            res[i] = list[i]
        end
        return res, #list
    end

    add('HubCore web probe, v' .. HUB_VERSION)
    add('')
    add('== globals matching web/browser/cef/... ==')
    local g = {}
    pcall(function()
        for k, v in pairs(_G) do
            if hit(k) then
                g[#g + 1] = tostring(k) .. ' : ' .. type(v)
            end
        end
    end)
    table.sort(g)
    for _, l in ipairs(g) do
        add('  ' .. l)
    end

    add('')
    add('== ALL global names ==')
    local all = {}
    pcall(function()
        for k, v in pairs(_G) do
            all[#all + 1] = tostring(k) .. ':' .. type(v):sub(1, 1)
        end
    end)
    table.sort(all)
    add('  ' .. table.concat(all, ' '))

    add('')
    add('== package.loaded (all modules) ==')
    local mods = {}
    pcall(function()
        for k, v in pairs(package.loaded) do
            mods[#mods + 1] = tostring(k)
        end
    end)
    table.sort(mods)
    add('  ' .. table.concat(mods, ' '))

    add('')
    add('== contents of suspicious modules ==')
    for _, m in ipairs(mods) do
        local v = package.loaded[m]
        if hit(m) and type(v) == 'table' then
            local list, n = keys_of(v, 120)
            add('[' .. m .. '] (' .. n .. ' keys)')
            for _, l in ipairs(list) do
                add('    ' .. l)
            end
        end
    end

    add('')
    add('== package.preload ==')
    local pre = {}
    pcall(function()
        for k in pairs(package.preload) do
            pre[#pre + 1] = tostring(k)
        end
    end)
    table.sort(pre)
    add('  ' .. table.concat(pre, ' '))

    add('')
    add('== script table ==')
    if type(script) == 'table' then
        local list = keys_of(script, 80)
        for _, l in ipairs(list) do
            add('    ' .. l)
        end
    end

    add('')
    add('== files: ' .. SCRIPTS_DIR .. ' ==')
    add('  ' .. table.concat(all_names(SCRIPTS_DIR), ' | '))
    add('== files: ' .. SCRIPTS_DIR .. '/lib ==')
    add('  ' .. table.concat(all_names(SCRIPTS_DIR .. '/lib'), ' | '))
    add('== files: ' .. SCRIPTS_DIR .. '/resource ==')
    add('  ' .. table.concat(all_names(SCRIPTS_DIR .. '/resource'), ' | '))

    ensure_dir()
    local path = CONFIG_DIR .. '/HubCore.webprobe.txt'
    local f = io.open(path, 'w')
    if f ~= nil then
        f:write(table.concat(out, '\n'))
        f:close()
        toast(T('Saved: ', 'Сохранено: ') .. path)
        if sampAddChatMessage ~= nil then
            sampAddChatMessage('{66AAFF}[HubCore]{FFFFFF} probe: ' .. path, -1)
        end
    else
        toast(T('Could not write the probe file', 'Не удалось записать файл'))
    end
end

function set_hub(state)
    if state == nil then
        state = not hub_open[0]
    end

    if state then
        ui_load_cfg()
        refresh_status()
        scan_updates()
        UI.go_home()
        ui.pg = 1
        ui.fx_off = false
        ui.fps_sum, ui.fps_n = 0, 0
        ffi.copy(ui.q, '')
    end

    hub_open[0] = state

    if not state then
        UI.web_hide(false)
        UI.br_hide_all(false)
        ui.dr = nil
        ui.jig = false
        UI.folder_close()
    end

    if hub_frame ~= nil then
        hub_frame.HideCursor = not state
        hub_frame.LockPlayer = state
    end

    if not state then
        save_config()
    end
end

function onScriptTerminate(scr, quit)
    if scr == thisScript() then
        pcall(UI.web_hide, true)
        pcall(UI.br_hide_all, true)
    end
end

hub_frame = imgui.OnFrame(function()
    return hub_open[0]
end, function()
    UI.draw()
end)

hub_frame.HideCursor = true

---------------------------------------------------------------------
-- main
---------------------------------------------------------------------

function main()
    if isSampAvailable ~= nil then
        repeat
            wait(100)
        until isSampAvailable()
    else
        wait(3000)
    end

    if sampRegisterChatCommand ~= nil then
        sampRegisterChatCommand('hub', function()
            set_hub(nil)
        end)
        sampRegisterChatCommand('hc', function()
            set_hub(nil)
        end)
        sampRegisterChatCommand('hubdiag', UI.show_diag)
        sampRegisterChatCommand('hubweb', UI.web_probe)
        sampRegisterChatCommand('hubvideo', UI.video_probe)
    end

    -- первый запуск: док с системными приложениями
    if not cfg.dock_seeded then
        if next(favs) == nil then
            favs.sys_scripts = true
            favs.sys_add = true
            favs.sys_wall = true
            favs.sys_settings = true
        end
        cfg.dock_seeded = true
        save_config()
    end

    print('[HubCore] loaded')
    if sampAddChatMessage ~= nil then
        sampAddChatMessage('{66AAFF}[HubCore]{FFFFFF} Type /hub to open the script hub', -1)
    end

    refresh_status()
    rescan_files()
    UI.scan_walls()
    UI.scan_icons()

    local last_req = ipc_read()
    local tick = 0

    while true do
        wait(250)
        tick = tick + 1

        -- запросы: другие скрипты просят открыть хаб
        local line = ipc_read()
        if line ~= nil and line ~= last_req then
            local id, target, action = line:match('^(%d+)|([%w_%*]+)|([%w_]+)$')
            if id then
                last_req = line
                if target == 'hub' and action == 'open' then
                    set_hub(true)
                end
            end
        end

        if tick % 4 == 0 then
            refresh_status()
        end

        -- автообновление: первая проверка через ~3 секунды, дальше раз в минуту
        if tick == 12 or tick % 240 == 0 then
            check_updates(false)
            scan_archive()
        end

        -- сайты, которые просили открыть из планшета
        while #pending_urls > 0 do
            local url = table.remove(pending_urls, 1)
            wait(200)

            if not run_url(url) then
                local copied = copy_text(url)
                toast(copied and T('Could not open the browser. Link copied', 'Не удалось открыть браузер. Ссылка скопирована')
                    or T('Could not open the browser', 'Не удалось открыть браузер'))
                if sampAddChatMessage ~= nil then
                    sampAddChatMessage('{66AAFF}[HubCore]{FFFFFF} ' .. url, -1)
                end
            end
        end

        -- команды, которые просили выполнить из меню
        while #pending_cmds > 0 do
            local cmd = table.remove(pending_cmds, 1)
            wait(300)

            local done = false
            if sampProcessChatInput ~= nil then
                done = pcall(sampProcessChatInput, cmd)
            end
            if not done and sampSendChat ~= nil then
                sampSendChat(cmd)
            end
        end
    end
end


---------------------------------------------------------------------
-- ОПИСАНИЕ СКРИПТА
---------------------------------------------------------------------
--
-- HubCore - центр скриптов в виде планшета для Arizona RP Mobile.
-- Один экран, с которого запускаются, настраиваются и обновляются все ваши Lua-скрипты.
-- Каждый скрипт - приложение со своей иконкой; рядом системные приложения, браузер и калькулятор.
--
-- ТРЕБОВАНИЯ
--   Android, загрузчик neoMloader (или MonetLoader), библиотека mimgui.
--   Для встроенного браузера нужна библиотека webviews (положить в папку lib). Без неё сайты
--   открываются во внешнем браузере, остальное работает полностью.
--
-- УСТАНОВКА
--   Положить файл в папку скриптов neoMloader. Команда /hub (или /hc) открывает планшет.
--   При первом запуске создаётся config/HubCore.ini - все ваши настройки, скрипты, папки,
--   ссылки и раскладка хранятся только в нём. Файл скрипта личных данных не содержит.
--
-- КОМАНДЫ
--   /hub, /hc  - открыть и закрыть планшет
--   /hubdiag   - диагностика: какие функции загрузчика доступны
--   /hubweb    - диагностика встроенного браузера: что есть в загрузчике (библиотеки, функции)
--   /hubvideo  - проверка видео в браузере: кодеки, куки, отрисовка; отчёт в config/HubCore.video.log
--
-- РАБОЧИЙ СТОЛ
--   * Страницы по 18 иконок, свайп листает страницы, новая страница создаётся автоматически.
--   * Папки: перетащить иконку на иконку. Перетаскивание и порядок иконок как в iOS,
--     покачивание иконок при редактировании.
--   * Док до 5 приложений. Недавние. Поиск по приложениям.
--   * Виджеты: часы и дата (с часовым поясом), счётчик запущенных скриптов, недавние.
--   * Долгое нажатие на иконку - быстрое меню (в док, изменить, убрать).
--   * Нижняя панель как в Android: назад, домой, недавние.
--   * Анимации открытия и закрытия приложений, листания страниц.
--
-- ПРИЛОЖЕНИЯ
--   Скрипты         - список добавленных скриптов, включение и выключение, порядок.
--   Добавить        - найти .lua в папке скриптов или в выбранной папке и загрузить, добавить вручную
--                     (название + команда меню) или добавить сайт как приложение.
--   Обои            - 8 готовых обоев и свои картинки, затемнение, эффекты (снег, лепестки, дождь,
--                     звёзды, искры). На слабом телефоне эффекты отключаются сами при низком FPS.
--   Импорт картинок - копирование картинок из Download, Pictures, DCIM или памяти телефона
--                     для обоев и иконок.
--   Обновления      - автообновление по версии в имени файла (Script.lua - базовая, Script_0.0.4.lua -
--                     версия 0.0.4), откат обновления, список изменений.
--   Настройки       - тема (тёмная, светлая, своя с цветом акцента), язык RU/EN, имя профиля
--                     (подпись в шапке), часовой пояс, автообновление, быстрый запуск,
--                     размер интерфейса и текста, экспорт и импорт настроек, сброс.
--   О хабе          - версия, пути, диагностика.
--   Браузер         - вкладки (до 8), адресная строка и поиск Google, назад, вперёд, обновить,
--                     масштаб, кнопка Chrome. Для YouTube - кнопка «Плеер» (встроенный плеер).
--   Калькулятор.
--
-- СВОИ СКРИПТЫ И САЙТЫ
--   * Любое приложение можно изменить: название, иконка (встроенный набор или своя картинка), цвет.
--   * Хаб сам находит команды скрипта по sampRegisterChatCommand и запускает его меню.
--   * Скрипт может подключиться к хабу через файлы в папке config:
--       HubCore.<id>.alive - «пульс» скрипта: каждые 3 секунды записывать в файл os.time()
--       HubCore.req        - запросы вида «номер|id|действие» (open, reload)
--       HubCore.ini        - флаг enabled.<id>=0/1: включён ли скрипт в хабе
--     Подключённый скрипт отмечается зелёной точкой, нажатие на иконку открывает его окно.
--   * Встроенные скрипты можно прописать в таблице BUILTIN в начале файла (по умолчанию пуста).
--
-- ВИДЕО В БРАУЗЕРЕ
--   Окно браузера - это Android WebView из библиотеки webviews, воспроизведением управляет она,
--   а не хаб (хабу доступны только создание окна, адрес, позиция, показ и JS на странице).
--   Что делает хаб: не применяет масштаб страницы на видеосайтах, даёт кнопку «Плеер» для YouTube,
--   открывает ссылки YouTube в приложении YouTube и проверяет WebView командой /hubvideo.
--   Если проверка показывает, что в WebView нет нужных кодеков или не отрисовывается видеослой,
--   смотрите видео кнопкой Chrome.
--
-- ENGLISH SUMMARY
--   HubCore is a tablet-style script hub for Arizona RP Mobile (neoMloader / MonetLoader, mimgui).
--   Home screen with pages, folders, dock, widgets and drag and drop; every script is an app.
--   System apps: Scripts, Add, Wallpapers (8 presets and own images, effects), Import images,
--   Updates (auto-update and rollback), Settings (themes, language, scale, export/import),
--   About, Browser (tabs, needs the webviews library) and Calculator.
--   Commands: /hub, /hc, /hubdiag, /hubweb, /hubvideo.
--   All user data lives in config/HubCore.ini; this file contains no personal data.
--   Author: Kimura.
