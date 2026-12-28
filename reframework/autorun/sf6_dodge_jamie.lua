-- ============================================================================
-- SF6 Match Filter & Opponent Card Overlay (v1.4)
-- Open-Source REFramework Lua Plugin for Street Fighter 6 (MIT License)
--
-- v1.4 Fixes:
--   - Fixed REFramework Lua ImGui overlay call (Vector2f.new instead of table,
--     removed unsupported set_next_window_bg_alpha, added error logging).
--   - Shows a 5-second startup preview card right after Reset Scripts so you
--     can immediately verify and position the Opponent Card window.
--   - Continuously refreshes Player Name (FId), LP/MR (LeaguePoint), and Ping
--     as network profile packets arrive during confirmation.
-- ============================================================================

local CONFIG_PATH = "dodge_jamie/config.json"
local LOG_PATH = "dodge_jamie/match_history.log"

local FIGHTER_NAMES = {
    [1]  = "Ryu",
    [2]  = "Luke",
    [3]  = "Jamie",
    [4]  = "Kimberly",
    [5]  = "Chun-Li",
    [6]  = "Manon",
    [7]  = "Zangief",
    [8]  = "JP",
    [9]  = "Dhalsim",
    [10] = "Cammy",
    [11] = "Ken",
    [12] = "Dee Jay",
    [13] = "Lily",
    [14] = "A.K.I.",
    [15] = "Rashid",
    [16] = "Blanka",
    [17] = "Juri",
    [18] = "Marisa",
    [19] = "Guile",
    [20] = "E. Honda",
    [21] = "Akuma",
    [22] = "Ed",
    [23] = "M. Bison",
    [24] = "Terry",
    [25] = "Mai",
    [26] = "Elena",
    [27] = "Sagat",
    [28] = "C. Viper",
    [29] = "Alex",
    [30] = "Ingrid"
}

local FIGHTER_ORDER = {
    3, 1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
    16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30
}

local PHASE = {
    IDLE            = 0,
    MATCHMAKE       = 9,
    FG_CONNECT_HOST = 11,
    FG_CONNECT_GUST = 12,
    FG_CONNECT_WAIT = 13,
    FG_CONNECT_RDY  = 14,
    FG_STANDBY      = 15,
    FG_CONFIRM      = 16,
    FG_CONFIRM_WAIT = 17,
    FG_FORCE_READY  = 18,
    FG_INTRUSION    = 19,
    ABORT           = 30,
    AR_CONFIRM      = 38
}

local PHASE_NAMES = {
    [0]  = "Idle",
    [9]  = "Searching...",
    [10] = "WaitSessionId",
    [11] = "Connecting (Host)",
    [12] = "Connecting (Guest)",
    [13] = "Connecting...",
    [14] = "Connected",
    [15] = "Standby",
    [16] = "CONFIRM POPUP",
    [17] = "Confirm Wait",
    [18] = "Ready",
    [19] = "Entering Match",
    [28] = "Transition",
    [29] = "In Battle",
    [30] = "Cancelled / Aborted",
    [38] = "AR Confirm"
}

-- Verified from SF6 EConfigInputType: NORMAL=0 (Classic), CASUAL=1 (Modern), SUPER_EASY=2 (Dynamic)
local INPUT_TYPE_LABELS = {
    [-1] = "Unspecified",
    [0]  = "Classic",
    [1]  = "Modern",
    [2]  = "Dynamic"
}
local MODERN_INPUT_VALUE = 1

-- Populated dynamically from via.network.core.InterfaceType & PlatformId
local INTERFACE_NAMES = {}
local PLATFORM_NAMES = {}
local WIFI_VALUES = {}

local config = {
    enabled = true,
    show_overlay = true,
    always_show_quick_bar = false,
    decline_modern = true,
    decline_wifi = false,
    decline_relay = false,
    log_matches = true,
    blocked_fighters = {
        [3] = true -- Jamie
    },
    blocked_players = {}
}

local rt = {
    tick = 0,
    phase = 0,
    preview_until_time = os.clock() + 5.0,
    overlay_err_logged = false,
    last_matching_id = "",
    declined_this_match = false,
    decline_attempt_tick = 0,
    total_declined = 0,
    last_action = "Ready (Auto-Decline Jamie + Modern ON)",
    custom_player_input = "",
    lp_schema_logged = false,
    rtt_schema_logged = false,
    enemy = {
        valid = false,
        fighter_id = -1,
        fighter_name = "Unknown",
        player_name = "",
        user_code = "",
        platform_name = "?",
        input_type = -1,
        input_name = "?",
        interface_type = -1,
        interface_name = "?",
        is_wifi = false,
        is_relayed = false,
        ping_ms = -1,
        win_count = 0,
        lp_text = "N/A",
        logged_this_match = false,
        logged_profile_this_match = false
    },
    last_enemy = {
        valid = false,
        fighter_id = -1,
        fighter_name = "Unknown",
        player_name = "",
        user_code = "",
        input_name = "?",
        interface_name = "?",
        lp_text = "N/A"
    },
    -- Cached LP & RTT field descriptors
    lp_fields_cached = false,
    lp_field_list = {},
    rtt_getter_method = nil,
    rtt_field_obj = nil
}

local function safe(fn)
    local ok, res = pcall(fn)
    if ok then return res end
    return nil
end

local function trim(s)
    if type(s) ~= "string" then return "" end
    return (s:gsub("^%s*(.-)%s*$", "%1"))
end

local function append_log(msg)
    if not config.log_matches then return end
    local f = io.open(LOG_PATH, "a")
    if f then
        f:write(string.format("[%s] %s\n", os.date("%H:%M:%S"), tostring(msg)))
        f:close()
    end
end

local function save_config()
    if json and json.dump_file then
        local out = {
            enabled = config.enabled,
            show_overlay = config.show_overlay,
            always_show_quick_bar = config.always_show_quick_bar,
            decline_modern = config.decline_modern,
            decline_wifi = config.decline_wifi,
            decline_relay = config.decline_relay,
            log_matches = config.log_matches,
            blocked_fighters = {},
            blocked_players = config.blocked_players
        }
        for id, flag in pairs(config.blocked_fighters) do
            if flag then
                out.blocked_fighters[tostring(id)] = true
            end
        end
        pcall(function() json.dump_file(CONFIG_PATH, out) end)
    end
end

local function load_config()
    if json and json.load_file then
        local ok, loaded = pcall(function() return json.load_file(CONFIG_PATH) end)
        if ok and type(loaded) == "table" then
            if type(loaded.enabled) == "boolean" then config.enabled = loaded.enabled end
            if type(loaded.show_overlay) == "boolean" then config.show_overlay = loaded.show_overlay end
            if type(loaded.always_show_quick_bar) == "boolean" then config.always_show_quick_bar = loaded.always_show_quick_bar end
            if type(loaded.decline_modern) == "boolean" then config.decline_modern = loaded.decline_modern end
            if type(loaded.decline_wifi) == "boolean" then config.decline_wifi = loaded.decline_wifi end
            if type(loaded.decline_relay) == "boolean" then config.decline_relay = loaded.decline_relay end
            if type(loaded.log_matches) == "boolean" then config.log_matches = loaded.log_matches end
            if type(loaded.blocked_fighters) == "table" then
                config.blocked_fighters = {}
                for k, v in pairs(loaded.blocked_fighters) do
                    local id = tonumber(k)
                    if id and v then
                        config.blocked_fighters[id] = true
                    end
                end
            end
            if type(loaded.blocked_players) == "table" then
                config.blocked_players = {}
                for k, v in pairs(loaded.blocked_players) do
                    if type(k) == "string" and k ~= "" and v then
                        config.blocked_players[string.lower(k)] = tostring(v)
                    end
                end
            end
        end
    end
end

local function read_enum_table(type_name)
    local map = {}
    local parts = {}
    local td = safe(function() return sdk.find_type_definition(type_name) end)
    if not td then return map, "" end
    local fields = safe(function() return td:get_fields() end) or {}
    for i = 1, #fields do
        local f = fields[i]
        if f and safe(function() return f:is_static() end) then
            local fn = safe(function() return f:get_name() end)
            local fv = safe(function() return f:get_data(nil) end)
            if type(fn) == "string" and type(fv) == "number" then
                local iv = math.floor(fv)
                map[iv] = fn
                parts[#parts + 1] = string.format("%s=%d", fn, iv)
            end
        end
    end
    return map, table.concat(parts, ", ")
end

local function inspect_startup_enums()
    local if_map, if_str = read_enum_table("via.network.core.InterfaceType")
    INTERFACE_NAMES = if_map
    for iv, name in pairs(INTERFACE_NAMES) do
        local low = string.lower(name)
        if string.find(low, "wifi", 1, true) or string.find(low, "wireless", 1, true) or string.find(low, "wlan", 1, true) then
            WIFI_VALUES[iv] = true
        end
    end

    local pl_map, pl_str = read_enum_table("app.network.api.Enum.PlatformId")
    PLATFORM_NAMES = pl_map

    append_log("=== INIT SF6 Match Filter & Opponent Card v1.4 ===")
    append_log("InterfaceType: " .. if_str)
    append_log("PlatformId: " .. pl_str)
end

load_config()
pcall(inspect_startup_enums)

local function get_fighter_name(id)
    if type(id) ~= "number" or id <= 0 then return "Unknown (" .. tostring(id) .. ")" end
    return FIGHTER_NAMES[id] or ("Fighter #" .. tostring(id))
end

local function format_interface_name(iv)
    if type(iv) ~= "number" then return "?" end
    local raw = INTERFACE_NAMES[iv]
    if not raw then return "Net#" .. tostring(iv) end
    local low = string.lower(raw)
    if string.find(low, "wifi", 1, true) or string.find(low, "wireless", 1, true) or string.find(low, "wlan", 1, true) then
        return "Wi-Fi"
    elseif string.find(low, "ether", 1, true) or string.find(low, "wire", 1, true) or string.find(low, "lan", 1, true) then
        return "Wired"
    end
    return raw
end

local function read_managed_string(obj, field_name)
    local v = safe(function() return obj:get_field(field_name) end)
    if type(v) == "string" then
        return v
    elseif type(v) == "number" then
        return tostring(math.floor(v))
    elseif type(v) == "userdata" then
        return safe(function() return v:call("ToString()") end) or ""
    end
    return ""
end

local function parse_league_point(lp_obj)
    if not lp_obj then return "N/A" end
    if not rt.lp_fields_cached then
        local td = safe(function() return lp_obj:get_type_definition() end)
        if td then
            local fields = safe(function() return td:get_fields() end) or {}
            local log_parts = {}
            rt.lp_field_list = {}
            for i = 1, #fields do
                local f = fields[i]
                if f and not safe(function() return f:is_static() end) then
                    local fn = safe(function() return f:get_name() end) or "?"
                    local ft = safe(function() local t = f:get_type(); return t and t:get_name() or "?" end) or "?"
                    rt.lp_field_list[#rt.lp_field_list + 1] = { name = fn, field = f }
                    log_parts[#log_parts + 1] = fn .. ":" .. ft
                end
            end
            rt.lp_fields_cached = true
            if not rt.lp_schema_logged then
                rt.lp_schema_logged = true
                append_log("MsgLeaguePoint fields: " .. table.concat(log_parts, ", "))
            end
        end
    end

    local lp_val = nil
    local mr_val = nil
    local rank_val = nil
    local fallback_parts = {}

    for i = 1, #rt.lp_field_list do
        local item = rt.lp_field_list[i]
        local v = safe(function() return item.field:get_data(lp_obj) end)
        if type(v) == "number" then
            local iv = math.floor(v)
            local low = string.lower(item.name)
            if string.find(low, "master", 1, true) or low == "mr" or string.find(low, "rating", 1, true) or string.find(low, "rate", 1, true) then
                if iv > 0 then mr_val = iv end
            elseif string.find(low, "point", 1, true) or low == "lp" or string.find(low, "leaguepoint", 1, true) then
                lp_val = iv
            elseif string.find(low, "rank", 1, true) or string.find(low, "league", 1, true) then
                rank_val = iv
            end
            if iv > 0 and #fallback_parts < 4 then
                fallback_parts[#fallback_parts + 1] = string.format("%s=%d", item.name, iv)
            end
        end
    end

    local out = {}
    if lp_val ~= nil then out[#out + 1] = string.format("%d LP", lp_val) end
    if mr_val ~= nil then out[#out + 1] = string.format("%d MR", mr_val) end
    if #out > 0 then
        return table.concat(out, " / ")
    end
    if rank_val ~= nil then
        return "Rank #" .. tostring(rank_val)
    end
    if #fallback_parts > 0 then
        return table.concat(fallback_parts, ", ")
    end
    return "Unranked / 0 LP"
end

local function read_active_ping_ms(sess_mgr)
    if not sess_mgr then return -1 end
    local rtt = safe(function() return sess_mgr:call("GetActiveSessionRtt") end)
    if not rtt then return -1 end

    if not rt.rtt_schema_logged then
        rt.rtt_schema_logged = true
        local td = safe(function() return rtt:get_type_definition() end)
        if td then
            local mlist = safe(function() return td:get_methods() end) or {}
            local flist = safe(function() return td:get_fields() end) or {}
            local mp, fp = {}, {}
            for i = 1, math.min(#mlist, 40) do
                local mn = safe(function() return mlist[i]:get_name() end) or ""
                mp[#mp + 1] = mn
                local low = string.lower(mn)
                if not rt.rtt_getter_method and (low == "get_rtt" or low == "getrtt" or low == "get_averagertt" or low == "get_ping" or string.find(low, "rtt", 1, true)) then
                    local pc = safe(function() return mlist[i]:get_num_params() end) or 99
                    if pc == 0 then rt.rtt_getter_method = mn end
                end
            end
            for i = 1, math.min(#flist, 30) do
                local fn = safe(function() return flist[i]:get_name() end) or ""
                fp[#fp + 1] = fn
                local low = string.lower(fn)
                if not rt.rtt_field_obj and (string.find(low, "rtt", 1, true) or string.find(low, "ping", 1, true)) then
                    rt.rtt_field_obj = flist[i]
                end
            end
            append_log("RttChecker methods: " .. table.concat(mp, ", "))
            append_log("RttChecker fields: " .. table.concat(fp, ", "))
        end
    end

    if rt.rtt_getter_method then
        local v = safe(function() return rtt:call(rt.rtt_getter_method) end)
        if type(v) == "number" and v >= 0 then return math.floor(v) end
    end
    if rt.rtt_field_obj then
        local v = safe(function() return rt.rtt_field_obj:get_data(rtt) end)
        if type(v) == "number" and v >= 0 then return math.floor(v) end
    end
    return -1
end

local function get_sessions()
    local nm = safe(function() return sdk.get_managed_singleton("app.network.NetworkManager") end)
    if not nm then return nil, nil end
    local sess_mgr = safe(function() return nm:call("get_Session") end)
    if not sess_mgr then return nil, nil end
    local fg = safe(function() return sess_mgr:call("get_FGBattle") end)
    return sess_mgr, fg
end

local function is_player_banned(player_name, user_code)
    if user_code and user_code ~= "" and config.blocked_players[string.lower(user_code)] then
        return true, "Banned UserCode: " .. user_code
    end
    if player_name and player_name ~= "" and config.blocked_players[string.lower(player_name)] then
        return true, "Banned Player: " .. player_name
    end
    return false, nil
end

local function find_enemy_member_info(fg)
    local enemy = safe(function() return fg:call("GetEnemyMemberInfo") end)
    if enemy then return enemy end

    local self_info = safe(function() return fg:call("get_SelfBattleMemberInfo") end)
    local self_addr = self_info and safe(function() return self_info:get_address() end) or 0
    local list = safe(function() return fg:get_field("BattleMemberInfoList") end)
    if list then
        local count = safe(function() return list:call("get_Count") end) or 0
        for i = 0, math.min(count - 1, 7) do
            local item = safe(function() return list:call("get_Item", i) end)
            if item then
                local addr = safe(function() return item:get_address() end) or 0
                local is_join = safe(function() return item:call("get_IsJoin") end)
                if addr ~= 0 and addr ~= self_addr and is_join then
                    return item
                end
            end
        end
    end
    return nil
end

local function read_enemy_info()
    local sess_mgr, fg = get_sessions()
    if not fg then
        rt.enemy.valid = false
        return false
    end

    local enemy_info = find_enemy_member_info(fg)
    if not enemy_info then
        rt.enemy.valid = false
        return false
    end

    local setting = safe(function() return enemy_info:get_field("BattleSetting") end)
    local profile = safe(function() return enemy_info:get_field("BattleProfile") end)
    if not setting then
        rt.enemy.valid = false
        return false
    end

    -- Exact verified fields on FGBattleMemberSettingParam
    local fid = safe(function() return setting:get_field("FighterId") end) or -1
    if type(fid) ~= "number" or fid <= 0 then
        local sfid = safe(function() return setting:get_field("SelectedFighterId") end)
        if type(sfid) == "number" and sfid > 0 then fid = sfid end
    end
    fid = (type(fid) == "number") and math.floor(fid) or -1

    local input_type = safe(function() return setting:get_field("InputType") end)
    input_type = (type(input_type) == "number") and math.floor(input_type) or -1

    -- Exact verified fields on FGBattleMemberProfileParam
    local pname = ""
    local ucode = ""
    local iface = -1
    local plat = -1
    local wincount = 0
    local lp_text = "N/A"
    if profile then
        pname = trim(read_managed_string(profile, "FId"))
        local sid = safe(function() return profile:get_field("ShortId") end)
        if type(sid) == "number" and sid > 0 then
            ucode = tostring(math.floor(sid))
        end
        local iv = safe(function() return profile:get_field("InterfaceType") end)
        if type(iv) == "number" then iface = math.floor(iv) end
        local pv = safe(function() return profile:get_field("PlatformId") end)
        if type(pv) == "number" then plat = math.floor(pv) end
        local wc = safe(function() return profile:get_field("WinCount") end)
        if type(wc) == "number" then wincount = math.floor(wc) end
        local lp_obj = safe(function() return profile:get_field("LeaguePoint") end)
        if lp_obj then
            lp_text = parse_league_point(lp_obj)
        end
    end

    local relayed = safe(function() return fg:call("IsRelayedByServer") end) == true
    local ping_ms = read_active_ping_ms(sess_mgr)

    rt.enemy.valid = (fid > 0)
    rt.enemy.fighter_id = fid
    rt.enemy.fighter_name = get_fighter_name(fid)
    rt.enemy.player_name = pname
    rt.enemy.user_code = ucode
    rt.enemy.platform_name = PLATFORM_NAMES[plat] or ("Plat#" .. tostring(plat))
    rt.enemy.input_type = input_type
    rt.enemy.input_name = INPUT_TYPE_LABELS[input_type] or ("Input#" .. tostring(input_type))
    rt.enemy.interface_type = iface
    rt.enemy.interface_name = format_interface_name(iface)
    rt.enemy.is_wifi = (WIFI_VALUES[iface] == true)
    rt.enemy.is_relayed = relayed
    rt.enemy.ping_ms = ping_ms
    rt.enemy.win_count = wincount
    rt.enemy.lp_text = lp_text

    if rt.enemy.valid then
        rt.last_enemy.valid = true
        rt.last_enemy.fighter_id = fid
        rt.last_enemy.fighter_name = rt.enemy.fighter_name
        rt.last_enemy.player_name = pname
        rt.last_enemy.user_code = ucode
        rt.last_enemy.input_name = rt.enemy.input_name
        rt.last_enemy.interface_name = rt.enemy.interface_name
        rt.last_enemy.lp_text = lp_text

        if not rt.enemy.logged_this_match then
            rt.enemy.logged_this_match = true
            append_log(string.format("MATCH FOUND | fighter=%s(%d) | ctrl=%s(%d) | net=%s/%s/%dms | lp=%s | player=%s(%s)",
                rt.enemy.fighter_name, fid, rt.enemy.input_name, input_type,
                rt.enemy.interface_name, relayed and "Relay" or "Direct", ping_ms,
                lp_text, pname, ucode))
        elseif not rt.enemy.logged_profile_this_match and (pname ~= "" or lp_text ~= "N/A") then
            rt.enemy.logged_profile_this_match = true
            append_log(string.format("PROFILE ARRIVED | player=%s(%s) | lp=%s | net=%s/%dms",
                pname, ucode, lp_text, rt.enemy.interface_name, ping_ms))
        end
    end

    return rt.enemy.valid
end

local function should_decline_enemy()
    if not config.enabled or not rt.enemy.valid then
        return false, nil
    end
    if config.blocked_fighters[rt.enemy.fighter_id] then
        return true, "Blocked Fighter: " .. rt.enemy.fighter_name
    end
    local pb, pb_reason = is_player_banned(rt.enemy.player_name, rt.enemy.user_code)
    if pb then
        return true, pb_reason
    end
    if config.decline_modern and rt.enemy.input_type == MODERN_INPUT_VALUE then
        return true, "Modern Controls"
    end
    if config.decline_wifi and rt.enemy.is_wifi then
        return true, "Wi-Fi Connection"
    end
    if config.decline_relay and rt.enemy.is_relayed then
        return true, "Relayed Connection"
    end
    return false, nil
end

local function execute_native_decline(mm, reason)
    if not mm then
        mm = safe(function() return sdk.get_managed_singleton("app.MatchingManager") end)
    end
    if not mm then return end

    local ui_ctrl = safe(function() return mm:get_field("UIMatchingCtrl") end)
    local select_w = ui_ctrl and safe(function() return ui_ctrl:call("get_MatchingSelect") end) or nil
    local used_method = "none"

    if select_w then
        local ok1 = pcall(function() select_w:call("set_IsApply", false) end)
        local ok2 = pcall(function() select_w:call("set_IsDecide", true) end)
        if ok1 and ok2 then
            used_method = "UIWidget_MatchingSelect"
        end
    end

    if used_method == "none" then
        local ok3 = pcall(function() mm:call("MatchEstablishCancel") end)
        if ok3 then
            used_method = "MatchEstablishCancel"
        end
    end

    rt.declined_this_match = true
    rt.decline_attempt_tick = rt.tick
    rt.total_declined = rt.total_declined + 1
    rt.last_action = string.format("Auto-Declined %s (%s)", rt.enemy.fighter_name, reason)
    append_log(string.format("AUTO-DECLINED | %s (%s) | reason=%s | via=%s",
        rt.enemy.fighter_name, rt.enemy.input_name, reason, used_method))
end

local function one_click_ban_fighter(fighter_id)
    if type(fighter_id) ~= "number" or fighter_id <= 0 then return end
    config.blocked_fighters[fighter_id] = true
    save_config()
    local fname = get_fighter_name(fighter_id)
    rt.last_action = "One-Click Banned Fighter: " .. fname
    append_log("ONE-CLICK BAN FIGHTER: " .. fname .. " (ID=" .. tostring(fighter_id) .. ")")
    if (rt.phase == PHASE.FG_CONFIRM or rt.phase == PHASE.AR_CONFIRM) and rt.enemy.valid and rt.enemy.fighter_id == fighter_id and not rt.declined_this_match then
        execute_native_decline(nil, "One-Click Ban: " .. fname)
    end
end

local function one_click_ban_player(player_name, user_code)
    local key = ""
    local label = ""
    if user_code and user_code ~= "" then
        key = string.lower(user_code)
        label = (player_name ~= "" and (player_name .. " (" .. user_code .. ")") or user_code)
    elseif player_name and player_name ~= "" then
        key = string.lower(player_name)
        label = player_name
    else
        return
    end
    config.blocked_players[key] = label
    save_config()
    rt.last_action = "One-Click Banned Player: " .. label
    append_log("ONE-CLICK BAN PLAYER: " .. label)
    if (rt.phase == PHASE.FG_CONFIRM or rt.phase == PHASE.AR_CONFIRM) and rt.enemy.valid and not rt.declined_this_match then
        execute_native_decline(nil, "One-Click Ban Player: " .. label)
    end
end

re.on_frame(function()
    rt.tick = rt.tick + 1
    if rt.tick % 4 ~= 0 then return end

    pcall(function()
        local mm = sdk.get_managed_singleton("app.MatchingManager")
        if not mm then return end

        local phase = mm:get_field("Phase") or 0
        rt.phase = phase

        local mid = safe(function() return mm:call("get_MatchingId") end) or ""
        if mid ~= rt.last_matching_id then
            rt.last_matching_id = mid
            rt.declined_this_match = false
            rt.decline_attempt_tick = 0
            rt.enemy.valid = false
            rt.enemy.logged_this_match = false
            rt.enemy.logged_profile_this_match = false
        end

        if phase == PHASE.IDLE or phase == PHASE.MATCHMAKE or phase == PHASE.ABORT then
            rt.declined_this_match = false
            rt.enemy.valid = false
            rt.enemy.logged_this_match = false
            rt.enemy.logged_profile_this_match = false
            return
        end

        if phase >= PHASE.FG_CONNECT_WAIT and phase <= PHASE.FG_INTRUSION then
            local has_enemy = read_enemy_info()
            if has_enemy and (phase == PHASE.FG_CONFIRM or phase == PHASE.AR_CONFIRM) then
                local decline, reason = should_decline_enemy()
                if decline then
                    if not rt.declined_this_match then
                        execute_native_decline(mm, reason)
                    elseif (rt.tick - rt.decline_attempt_tick) == 30 then
                        pcall(function() mm:call("MatchEstablishCancel") end)
                        append_log("Fallback MatchEstablishCancel invoked")
                    end
                end
            end
        end
    end)
end)

-- Auto-popup Opponent Card Window whenever a match is found (Phase 13..19)
re.on_frame(function()
    local match_active = (rt.phase >= PHASE.FG_CONNECT_WAIT and rt.phase <= PHASE.FG_INTRUSION)
    local in_startup_preview = (os.clock() < rt.preview_until_time)
    if not config.show_overlay then return end
    if not match_active and not config.always_show_quick_bar and not in_startup_preview then return end

    local ok, err = pcall(function()
        if Vector2f and Vector2f.new then
            imgui.set_next_window_pos(Vector2f.new(40, 40), 4)
        end
        local flags = 64 + 32 -- AlwaysAutoResize | NoCollapse
        if imgui.begin_window("SF6 Opponent Card", true, flags) then
            local ptext = PHASE_NAMES[rt.phase] or ("Phase " .. tostring(rt.phase))
            if in_startup_preview and not match_active then
                imgui.text_colored("SF6 Opponent Card v1.4 - ACTIVE (5s Preview)", 0xFF66FF66)
                imgui.text("Auto-Decline: Jamie + Modern ON | Drag window to reposition")
                imgui.separator()
            end
            imgui.text("Status: " .. ptext .. (config.enabled and "  [Auto-Decline ON]" or "  [Auto-Decline OFF]"))
            imgui.separator()

            local target = rt.enemy.valid and rt.enemy or (rt.last_enemy.valid and rt.last_enemy or nil)
            if target then
                local is_blocked = config.blocked_fighters[target.fighter_id] == true
                local is_modern = (rt.enemy.valid and rt.enemy.input_type == MODERN_INPUT_VALUE) or (not rt.enemy.valid and target.input_name == "Modern")

                -- 1. Fighter
                local f_line = string.format("Fighter:  %s (ID %d)", target.fighter_name, target.fighter_id)
                if is_blocked then
                    imgui.text_colored(f_line .. "  [BANNED]", 0xFF4444FF)
                else
                    imgui.text_colored(f_line, 0xFF66FF66)
                end

                -- 2. Controls (Classic / Modern)
                local c_line = "Controls: " .. (rt.enemy.valid and rt.enemy.input_name or target.input_name)
                if is_modern then
                    imgui.text_colored(c_line .. (config.decline_modern and "  [AUTO-DECLINE]" or "  [MODERN]"), 0xFF4444FF)
                else
                    imgui.text_colored(c_line, 0xFF66FF66)
                end

                -- 3. Network (Wired/Wi-Fi | Ping | Direct/Relay)
                if rt.enemy.valid then
                    local ping_str = (rt.enemy.ping_ms >= 0) and (tostring(rt.enemy.ping_ms) .. " ms") or "N/A"
                    local route_str = rt.enemy.is_relayed and "Relay" or "Direct"
                    local net_line = string.format("Network:  %s  |  Ping: %s  |  %s", rt.enemy.interface_name, ping_str, route_str)
                    if rt.enemy.is_wifi or rt.enemy.is_relayed then
                        imgui.text_colored(net_line, 0xFF00CCFF)
                    else
                        imgui.text_colored(net_line, 0xFF66FF66)
                    end
                else
                    imgui.text("Network:  " .. tostring(target.interface_name))
                end

                -- 4. Rank / LP / MR
                local lp_line = "Rank/LP:  " .. (rt.enemy.valid and rt.enemy.lp_text or target.lp_text)
                if rt.enemy.valid and rt.enemy.win_count > 1 then
                    lp_line = lp_line .. string.format("  (Win Streak: %d)", rt.enemy.win_count)
                end
                imgui.text_colored(lp_line, 0xFF66EEFF)

                -- 5. Player Name & User Code
                if target.player_name ~= "" or target.user_code ~= "" then
                    local pdisp = target.player_name
                    if target.user_code ~= "" then
                        pdisp = (pdisp ~= "" and (pdisp .. " [" .. target.user_code .. "]") or target.user_code)
                    end
                    local pban = is_player_banned(target.player_name, target.user_code)
                    if pban then
                        imgui.text_colored("Player:   " .. pdisp .. "  [PLAYER BANNED]", 0xFF4444FF)
                    else
                        imgui.text("Player:   " .. pdisp)
                    end
                end

                if rt.declined_this_match then
                    imgui.separator()
                    imgui.text_colored(">>> AUTO-DECLINING MATCH <<<", 0xFF00AAFF)
                end

                imgui.separator()
                if not is_blocked then
                    if imgui.button("One-Click Ban " .. target.fighter_name) then
                        one_click_ban_fighter(target.fighter_id)
                    end
                else
                    if imgui.button("Unban " .. target.fighter_name) then
                        config.blocked_fighters[target.fighter_id] = nil
                        save_config()
                        rt.last_action = "Unbanned Fighter: " .. target.fighter_name
                    end
                end

                if target.player_name ~= "" or target.user_code ~= "" then
                    imgui.same_line()
                    if imgui.button("One-Click Ban Player") then
                        one_click_ban_player(target.player_name, target.user_code)
                    end
                end
            else
                imgui.text("Match found! Reading opponent profile & network...")
            end
            imgui.end_window()
        end
    end)
    if not ok and not rt.overlay_err_logged then
        rt.overlay_err_logged = true
        append_log("OVERLAY ERROR: " .. tostring(err))
    end
end)

-- REFramework Menu UI
re.on_draw_ui(function()
    if imgui.tree_node("SF6 Match Filter & Opponent Card (v1.4)") then
        local changed = false
        local c1, v1 = imgui.checkbox("Enable Auto-Decline", config.enabled)
        if c1 then config.enabled = v1; changed = true end

        local c2, v2 = imgui.checkbox("Auto-Popup Opponent Card on Match", config.show_overlay)
        if c2 then config.show_overlay = v2; changed = true end

        local c2b, v2b = imgui.checkbox("Keep Opponent Card Always Visible", config.always_show_quick_bar)
        if c2b then config.always_show_quick_bar = v2b; changed = true end

        local c3, v3 = imgui.checkbox("Auto-Decline Modern Controls", config.decline_modern)
        if c3 then config.decline_modern = v3; changed = true end

        local c3b, v3b = imgui.checkbox("Auto-Decline Wi-Fi", config.decline_wifi)
        if c3b then config.decline_wifi = v3b; changed = true end

        local c4, v4 = imgui.checkbox("Auto-Decline Relayed Connections", config.decline_relay)
        if c4 then config.decline_relay = v4; changed = true end

        imgui.separator()
        imgui.text("Phase: " .. (PHASE_NAMES[rt.phase] or tostring(rt.phase)))
        imgui.text("Last Action: " .. rt.last_action)
        imgui.text("Total Auto-Declined: " .. tostring(rt.total_declined))

        if rt.last_enemy.valid then
            imgui.separator()
            imgui.text(string.format("Last Opponent: %s (%s) | %s | %s",
                rt.last_enemy.fighter_name, rt.last_enemy.input_name,
                rt.last_enemy.lp_text, rt.last_enemy.player_name))
            if imgui.button("One-Click Ban Last Fighter (" .. rt.last_enemy.fighter_name .. ")") then
                one_click_ban_fighter(rt.last_enemy.fighter_id)
            end
            if rt.last_enemy.player_name ~= "" or rt.last_enemy.user_code ~= "" then
                imgui.same_line()
                if imgui.button("One-Click Ban Last Player") then
                    one_click_ban_player(rt.last_enemy.player_name, rt.last_enemy.user_code)
                end
            end
        end

        imgui.separator()
        if imgui.tree_node("Character Ban List (Checked = Auto-Decline)") then
            if imgui.button("Preset: Jamie Only") then
                config.blocked_fighters = { [3] = true }
                changed = true
                rt.last_action = "Preset applied: Jamie Only"
            end
            imgui.same_line()
            if imgui.button("Clear All Character Bans") then
                config.blocked_fighters = {}
                changed = true
                rt.last_action = "Cleared all character bans"
            end

            imgui.separator()
            for i = 1, #FIGHTER_ORDER do
                local id = FIGHTER_ORDER[i]
                local name = FIGHTER_NAMES[id] or ("ID " .. tostring(id))
                local cur = config.blocked_fighters[id] == true
                local cf, vf = imgui.checkbox(string.format("%s (ID %d)", name, id), cur)
                if cf then
                    config.blocked_fighters[id] = vf and true or nil
                    changed = true
                end
                if i % 3 ~= 0 then
                    imgui.same_line()
                end
            end
            imgui.tree_pop()
        end

        if imgui.tree_node("Custom Player Ban List (Name / UserCode)") then
            local c_in, new_txt = imgui.input_text("Player Name or UserCode", rt.custom_player_input)
            if c_in then rt.custom_player_input = new_txt end
            imgui.same_line()
            if imgui.button("Add Player Ban") then
                local cleaned = trim(rt.custom_player_input)
                if cleaned ~= "" then
                    config.blocked_players[string.lower(cleaned)] = cleaned
                    rt.custom_player_input = ""
                    changed = true
                    rt.last_action = "Added Player Ban: " .. cleaned
                end
            end

            local to_remove = nil
            local count = 0
            for k, label in pairs(config.blocked_players) do
                count = count + 1
                imgui.text("  - " .. tostring(label))
                imgui.same_line()
                if imgui.button("Remove##" .. k) then
                    to_remove = k
                end
            end
            if count == 0 then
                imgui.text("  (No custom players banned)")
            end
            if to_remove then
                config.blocked_players[to_remove] = nil
                changed = true
            end
            imgui.tree_pop()
        end

        if changed then
            save_config()
        end
        imgui.tree_pop()
    end
end)
