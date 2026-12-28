-- ============================================================================
-- SF6 Match Filter & Big Opponent Card Popup (v1.5)
-- Open-Source REFramework Lua Plugin for Street Fighter 6 (MIT License)
--
-- v1.5 Upgrades:
--   - Hidden completely during normal play / training; ONLY auto-pops a large
--     480x230 HUD card at top-center when a match is found (Phase 13..19).
--   - Uses REFramework native draw.filled_rect / draw.text (100% visible even
--     when the REFramework menu is closed), plus interactive ImGui buttons
--     when the menu is open.
--   - Inspects ALL members in FGBattleSession.BattleMemberInfoList and hooks
--     RecvBattleMemberSetting / RecvBattleMemberProfile so real opponent data
--     is captured as soon as the packet arrives (never stuck on default Ryu=1).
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

local INPUT_TYPE_LABELS = {
    [-1] = "Unspecified",
    [0]  = "Classic",
    [1]  = "Modern",
    [2]  = "Dynamic"
}
local MODERN_INPUT_VALUE = 1

local INTERFACE_NAMES = { [0] = "Unknown", [1] = "Wi-Fi", [2] = "Wired" }
local PLATFORM_NAMES = { [0] = "?", [1] = "PS4", [2] = "PS5", [3] = "XB1", [4] = "XBS", [5] = "Steam" }

local config = {
    enabled = true,
    show_overlay = true,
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
    last_matching_id = "",
    declined_this_match = false,
    decline_attempt_tick = 0,
    total_declined = 0,
    last_action = "Ready (Auto-Decline Jamie + Modern ON)",
    custom_player_input = "",
    lp_fields_cached = false,
    lp_field_list = {},
    dumped_members_this_match = false,
    enemy = {
        valid = false,
        has_profile = false,
        fighter_id = -1,
        fighter_name = "Reading...",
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
        lp_text = "N/A"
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
    }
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

load_config()
append_log("=== INIT SF6 Match Filter & Big Opponent Card v1.5 (draw=" .. tostring(draw ~= nil) .. ") ===")

local function get_fighter_name(id)
    if type(id) ~= "number" or id <= 0 then return "Unknown (" .. tostring(id) .. ")" end
    return FIGHTER_NAMES[id] or ("Fighter #" .. tostring(id))
end

local function read_managed_string(obj, field_name)
    if not obj then return "" end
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
            append_log("MsgLeaguePoint fields: " .. table.concat(log_parts, ", "))
        end
    end

    local lp_val, mr_val, rank_val = nil, nil, nil
    local fallback = {}
    for i = 1, #rt.lp_field_list do
        local item = rt.lp_field_list[i]
        local v = safe(function() return item.field:get_data(lp_obj) end)
        if type(v) == "number" then
            local iv = math.floor(v)
            local low = string.lower(item.name)
            if string.find(low, "master", 1, true) or low == "mr" or string.find(low, "rate", 1, true) then
                if iv > 0 then mr_val = iv end
            elseif string.find(low, "point", 1, true) or low == "lp" then
                lp_val = iv
            elseif string.find(low, "rank", 1, true) or string.find(low, "league", 1, true) then
                rank_val = iv
            end
            if iv > 0 and #fallback < 4 then
                fallback[#fallback + 1] = item.name .. "=" .. tostring(iv)
            end
        end
    end

    local out = {}
    if lp_val ~= nil then out[#out + 1] = string.format("%d LP", lp_val) end
    if mr_val ~= nil then out[#out + 1] = string.format("%d MR", mr_val) end
    if #out > 0 then return table.concat(out, " / ") end
    if rank_val ~= nil then return "Rank #" .. tostring(rank_val) end
    if #fallback > 0 then return table.concat(fallback, ", ") end
    return "0 LP"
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

local function read_member_summary(m)
    if not m then return nil end
    local setting = safe(function() return m:get_field("BattleSetting") end)
    local profile = safe(function() return m:get_field("BattleProfile") end)
    local idx = safe(function() return m:get_field("MemberIndex") end) or -1
    local is_join = safe(function() return m:call("get_IsJoin") end) == true

    local fid = setting and safe(function() return setting:get_field("FighterId") end) or -1
    local sfid = setting and safe(function() return setting:get_field("SelectedFighterId") end) or -1
    if (type(fid) ~= "number" or fid <= 0) and type(sfid) == "number" and sfid > 0 then fid = sfid end
    fid = (type(fid) == "number") and math.floor(fid) or -1

    local input_type = setting and safe(function() return setting:get_field("InputType") end)
    input_type = (type(input_type) == "number") and math.floor(input_type) or -1

    local pname = trim(read_managed_string(profile, "FId"))
    local sid = profile and safe(function() return profile:get_field("ShortId") end) or 0
    local ucode = (type(sid) == "number" and sid > 0) and tostring(math.floor(sid)) or ""
    local iface = profile and safe(function() return profile:get_field("InterfaceType") end) or 0
    iface = (type(iface) == "number") and math.floor(iface) or 0
    local plat = profile and safe(function() return profile:get_field("PlatformId") end) or 0
    plat = (type(plat) == "number") and math.floor(plat) or 0
    local wc = profile and safe(function() return profile:get_field("WinCount") end) or 0
    wc = (type(wc) == "number") and math.floor(wc) or 0
    local lp_obj = profile and safe(function() return profile:get_field("LeaguePoint") end) or nil
    local lp_text = lp_obj and parse_league_point(lp_obj) or "N/A"

    return {
        idx = idx,
        is_join = is_join,
        fighter_id = fid,
        input_type = input_type,
        player_name = pname,
        user_code = ucode,
        interface_type = iface,
        platform_id = plat,
        win_count = wc,
        lp_text = lp_text
    }
end

local function read_enemy_info()
    local sess_mgr, fg = get_sessions()
    if not fg then
        rt.enemy.valid = false
        return false
    end

    local self_info = safe(function() return fg:call("get_SelfBattleMemberInfo") end)
    local self_idx = self_info and safe(function() return self_info:get_field("MemberIndex") end) or -999
    local self_addr = self_info and safe(function() return self_info:get_address() end) or 0

    local enemy_obj = safe(function() return fg:call("GetEnemyMemberInfo") end)
    local enemy_data = read_member_summary(enemy_obj)

    -- Dump all members once per match at FG_Confirm to verify exact enemy slot
    if not rt.dumped_members_this_match and rt.phase == PHASE.FG_CONFIRM then
        rt.dumped_members_this_match = true
        local list = safe(function() return fg:get_field("BattleMemberInfoList") end)
        local count = list and (safe(function() return list:call("get_Count") end) or 0) or 0
        append_log(string.format("CONFIRM MEMBERS (self_idx=%s, list_count=%d):", tostring(self_idx), count))
        for i = 0, math.min(count - 1, 5) do
            local item = safe(function() return list:call("get_Item", i) end)
            local d = read_member_summary(item)
            if d then
                append_log(string.format("  [%d] idx=%s join=%s fid=%d(%s) input=%d name='%s' code='%s' net=%d lp=%s",
                    i, tostring(d.idx), tostring(d.is_join), d.fighter_id, get_fighter_name(d.fighter_id),
                    d.input_type, d.player_name, d.user_code, d.interface_type, d.lp_text))
            end
        end
    end

    -- If GetEnemyMemberInfo had empty profile, also check BattleMemberInfoList
    if (not enemy_data or (enemy_data.player_name == "" and enemy_data.user_code == "")) then
        local list = safe(function() return fg:get_field("BattleMemberInfoList") end)
        local count = list and (safe(function() return list:call("get_Count") end) or 0) or 0
        for i = 0, math.min(count - 1, 5) do
            local item = safe(function() return list:call("get_Item", i) end)
            if item then
                local addr = safe(function() return item:get_address() end) or 0
                local d = read_member_summary(item)
                if d and addr ~= self_addr and d.idx ~= self_idx and (d.is_join or d.player_name ~= "" or d.user_code ~= "") then
                    enemy_data = d
                    break
                end
            end
        end
    end

    if not enemy_data then
        rt.enemy.valid = false
        return false
    end

    local relayed = safe(function() return fg:call("IsRelayedByServer") end) == true
    local has_real_data = (enemy_data.player_name ~= "" or enemy_data.user_code ~= "" or enemy_data.lp_text ~= "N/A" or enemy_data.fighter_id > 0)

    rt.enemy.valid = has_real_data
    rt.enemy.has_profile = (enemy_data.player_name ~= "" or enemy_data.user_code ~= "")
    rt.enemy.fighter_id = enemy_data.fighter_id
    rt.enemy.fighter_name = get_fighter_name(enemy_data.fighter_id)
    rt.enemy.player_name = enemy_data.player_name
    rt.enemy.user_code = enemy_data.user_code
    rt.enemy.platform_name = PLATFORM_NAMES[enemy_data.platform_id] or ("Plat#" .. tostring(enemy_data.platform_id))
    rt.enemy.input_type = enemy_data.input_type
    rt.enemy.input_name = INPUT_TYPE_LABELS[enemy_data.input_type] or ("Input#" .. tostring(enemy_data.input_type))
    rt.enemy.interface_type = enemy_data.interface_type
    rt.enemy.interface_name = INTERFACE_NAMES[enemy_data.interface_type] or ("Net#" .. tostring(enemy_data.interface_type))
    rt.enemy.is_wifi = (enemy_data.interface_type == 1)
    rt.enemy.is_relayed = relayed
    rt.enemy.win_count = enemy_data.win_count
    rt.enemy.lp_text = enemy_data.lp_text

    if rt.enemy.valid then
        rt.last_enemy.valid = true
        rt.last_enemy.fighter_id = rt.enemy.fighter_id
        rt.last_enemy.fighter_name = rt.enemy.fighter_name
        rt.last_enemy.player_name = rt.enemy.player_name
        rt.last_enemy.user_code = rt.enemy.user_code
        rt.last_enemy.input_name = rt.enemy.input_name
        rt.last_enemy.interface_name = rt.enemy.interface_name
        rt.last_enemy.lp_text = rt.enemy.lp_text
    end

    return rt.enemy.valid
end

-- Hook RecvBattleMemberProfile / RecvBattleMemberSetting to log exact packet arrival timing
pcall(function()
    local td = sdk.find_type_definition("app.network.FGBattleSession")
    if td then
        local m_prof = td:get_method("RecvBattleMemberProfile")
        if m_prof then
            sdk.hook(m_prof, nil, function(retval)
                append_log("HOOK: RecvBattleMemberProfile fired at phase=" .. tostring(rt.phase))
                pcall(read_enemy_info)
                return retval
            end)
        end
        local m_set = td:get_method("RecvBattleMemberSetting")
        if m_set then
            sdk.hook(m_set, nil, function(retval)
                append_log("HOOK: RecvBattleMemberSetting fired at phase=" .. tostring(rt.phase))
                pcall(read_enemy_info)
                return retval
            end)
        end
    end
end)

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
        if ok1 and ok2 then used_method = "UIWidget_MatchingSelect" end
    end

    if used_method == "none" then
        local ok3 = pcall(function() mm:call("MatchEstablishCancel") end)
        if ok3 then used_method = "MatchEstablishCancel" end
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
    local key, label = "", ""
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
    if rt.tick % 4 == 0 then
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
                rt.dumped_members_this_match = false
                rt.enemy.valid = false
            end

            if phase == PHASE.IDLE or phase == PHASE.MATCHMAKE or phase == PHASE.ABORT then
                rt.declined_this_match = false
                rt.dumped_members_this_match = false
                rt.enemy.valid = false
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
                        end
                    end
                end
            end
        end)
    end

    -- BIG POPUP CARD: ONLY visible when a match is found (Phase 13..19)!
    -- Hidden completely during normal training / menus.
    if config.show_overlay and rt.phase >= PHASE.FG_CONNECT_WAIT and rt.phase <= PHASE.FG_INTRUSION then
        pcall(function()
            if draw and draw.filled_rect and draw.text then
                local x, y, w, h = 740, 120, 560, 220
                -- Dark translucent card background + bright purple/cyan border (ABGR hex)
                draw.filled_rect(x, y, w, h, 0xE6141020)
                if draw.outline_rect then
                    draw.outline_rect(x, y, w, h, 0xFFFF66CC)
                    draw.outline_rect(x + 2, y + 2, w - 4, h - 4, 0xFFFF66CC)
                end

                local ptext = PHASE_NAMES[rt.phase] or ("Phase " .. tostring(rt.phase))
                draw.text("SF6 OPPONENT FOUND  [" .. ptext .. "]", x + 20, y + 14, 0xFF66EEFF)

                if rt.enemy.valid then
                    local is_blocked = config.blocked_fighters[rt.enemy.fighter_id] == true
                    local is_modern = (rt.enemy.input_type == MODERN_INPUT_VALUE)

                    local f_col = is_blocked and 0xFF5555FF or 0xFF66FF66
                    local f_str = string.format("FIGHTER:   %s (ID %d)%s",
                        rt.enemy.fighter_name, rt.enemy.fighter_id, is_blocked and "  [BANNED]" or "")
                    draw.text(f_str, x + 20, y + 52, f_col)

                    local c_col = is_modern and 0xFF5555FF or 0xFF66FF66
                    local c_str = string.format("CONTROLS:  %s%s",
                        rt.enemy.input_name, (is_modern and config.decline_modern) and "  [AUTO-DECLINE]" or "")
                    draw.text(c_str, x + 20, y + 84, c_col)

                    local net_col = (rt.enemy.is_wifi or rt.enemy.is_relayed) and 0xFF33CCFF or 0xFF66FF66
                    local net_str = string.format("NETWORK:   %s  |  %s  |  %s",
                        rt.enemy.interface_name,
                        rt.enemy.is_relayed and "Relay" or "Direct",
                        rt.enemy.platform_name)
                    draw.text(net_str, x + 20, y + 116, net_col)

                    local lp_str = "RANK / LP: " .. rt.enemy.lp_text
                    if rt.enemy.win_count > 1 then
                        lp_str = lp_str .. string.format("  (Win Streak: %d)", rt.enemy.win_count)
                    end
                    draw.text(lp_str, x + 20, y + 148, 0xFF66EEFF)

                    local p_str = "PLAYER:    " .. (rt.enemy.player_name ~= "" and rt.enemy.player_name or "(Pending profile packet)")
                    if rt.enemy.user_code ~= "" then
                        p_str = p_str .. "  [" .. rt.enemy.user_code .. "]"
                    end
                    draw.text(p_str, x + 20, y + 180, 0xFFFFFFFF)

                    if rt.declined_this_match then
                        draw.text(">>> AUTO-DECLINING MATCH <<<", x + 310, y + 14, 0xFF44AAFF)
                    end
                else
                    draw.text("Waiting for opponent info packet...", x + 20, y + 60, 0xFFFFFFFF)
                end
            end
        end)
    end
end)

-- REFramework Menu UI (Insert -> Script Generated UI)
re.on_draw_ui(function()
    if imgui.tree_node("SF6 Match Filter & Big Opponent Card (v1.5)") then
        local changed = false
        local c1, v1 = imgui.checkbox("Enable Auto-Decline", config.enabled)
        if c1 then config.enabled = v1; changed = true end

        local c2, v2 = imgui.checkbox("Show Big Opponent Popup on Match Found", config.show_overlay)
        if c2 then config.show_overlay = v2; changed = true end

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
