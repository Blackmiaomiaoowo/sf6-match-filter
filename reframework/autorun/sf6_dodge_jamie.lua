-- ============================================================================
-- SF6 Match Filter & Custom Ban (v1.2)
-- Open-Source REFramework Lua Plugin for Street Fighter 6 (MIT License)
--
-- v1.2 Fixes:
--   - Dynamically resolves app.EConfigInputType enum values (Classic / Modern /
--     Dynamic) from the running SF6 binary instead of hardcoding Modern == 1.
--   - Falls back to scanning FGBattleSession.BattleMemberInfoList when
--     GetEnemyMemberInfo() is nil during early handshake phases.
--   - Logs startup enum values and every matchmaking confirmation event to
--     reframework/data/dodge_jamie/match_history.log for instant verification.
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
    [19] = "Intrusion",
    [28] = "Transition",
    [29] = "In Battle",
    [30] = "Cancelled / Aborted",
    [38] = "AR Confirm"
}

-- Dynamically populated from app.EConfigInputType on startup
local INPUT_TYPE_NAMES = {}
local MODERN_INPUT_VALUE = 1 -- overwritten by live enum inspection

local config = {
    enabled = true,
    show_overlay = true,
    always_show_quick_bar = false,
    decline_modern = true,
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
    last_logged_phase = -1,
    last_matching_id = "",
    declined_this_match = false,
    decline_attempt_tick = 0,
    total_declined = 0,
    last_action = "Ready (Auto-Decline Jamie + Modern ON)",
    custom_player_input = "",
    enemy = {
        valid = false,
        fighter_id = -1,
        fighter_name = "Unknown",
        player_name = "",
        user_code = "",
        input_type = -1,
        input_name = "?",
        is_relayed = false,
        logged_this_match = false
    },
    last_enemy = {
        valid = false,
        fighter_id = -1,
        fighter_name = "Unknown",
        player_name = "",
        user_code = ""
    },
    cache_resolved = false,
    f_setting_fighter_id = nil,
    f_setting_selected_id = nil,
    f_setting_input_type = nil,
    f_profile_name = nil,
    f_profile_code = nil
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

local function inspect_startup_schema()
    local enum_parts = {}
    local td_in = safe(function() return sdk.find_type_definition("app.EConfigInputType") end)
    if td_in then
        local fields = safe(function() return td_in:get_fields() end) or {}
        for i = 1, #fields do
            local f = fields[i]
            if f and safe(function() return f:is_static() end) then
                local fn = safe(function() return f:get_name() end)
                local fv = safe(function() return f:get_data(nil) end)
                if type(fn) == "string" and type(fv) == "number" then
                    local iv = math.floor(fv)
                    INPUT_TYPE_NAMES[iv] = fn
                    enum_parts[#enum_parts + 1] = string.format("%s=%d", fn, iv)
                    if string.find(string.lower(fn), "modern", 1, true) then
                        MODERN_INPUT_VALUE = iv
                    end
                end
            end
        end
    end

    local set_fields = {}
    local td_set = safe(function() return sdk.find_type_definition("app.network.FGBattleSession.FGBattleMemberSettingParam") end)
    if td_set then
        local fields = safe(function() return td_set:get_fields() end) or {}
        for i = 1, #fields do
            local fn = safe(function() return fields[i]:get_name() end) or "?"
            local ft = safe(function() local t = fields[i]:get_type(); return t and t:get_name() or "?" end) or "?"
            set_fields[#set_fields + 1] = fn .. ":" .. ft
        end
    end

    local prof_fields = {}
    local td_prof = safe(function() return sdk.find_type_definition("app.network.FGBattleSession.FGBattleMemberProfileParam") end)
    if td_prof then
        local fields = safe(function() return td_prof:get_fields() end) or {}
        for i = 1, #fields do
            local fn = safe(function() return fields[i]:get_name() end) or "?"
            local ft = safe(function() local t = fields[i]:get_type(); return t and t:get_name() or "?" end) or "?"
            prof_fields[#prof_fields + 1] = fn .. ":" .. ft
        end
    end

    append_log("=== INIT SF6 Match Filter v1.2 ===")
    append_log("EConfigInputType: " .. table.concat(enum_parts, ", ") .. " | MODERN_INPUT_VALUE=" .. tostring(MODERN_INPUT_VALUE))
    append_log("FGBattleMemberSettingParam fields: " .. table.concat(set_fields, ", "))
    append_log("FGBattleMemberProfileParam fields: " .. table.concat(prof_fields, ", "))
end

load_config()
pcall(inspect_startup_schema)

local function get_fighter_name(id)
    if type(id) ~= "number" or id <= 0 then return "Unknown (" .. tostring(id) .. ")" end
    return FIGHTER_NAMES[id] or ("Fighter #" .. tostring(id))
end

local function find_field_by_candidates(td, candidates)
    if not td then return nil end
    local fields = safe(function() return td:get_fields() end)
    if not fields then return nil end
    for c = 1, #candidates do
        local target = string.lower(candidates[c])
        for i = 1, #fields do
            local f = fields[i]
            local fn = f and safe(function() return f:get_name() end)
            if fn and string.lower(fn) == target then
                return f
            end
        end
    end
    for c = 1, #candidates do
        local target = string.lower(candidates[c])
        for i = 1, #fields do
            local f = fields[i]
            local fn = f and safe(function() return f:get_name() end)
            if fn and string.find(string.lower(fn), target, 1, true) then
                return f
            end
        end
    end
    return nil
end

local function read_string_field(field_obj, target_obj)
    if not field_obj or not target_obj then return "" end
    local v = safe(function() return field_obj:get_data(target_obj) end)
    if type(v) == "string" then
        return v
    elseif type(v) == "number" then
        return tostring(math.floor(v))
    elseif type(v) == "userdata" then
        return safe(function() return v:call("ToString()") end) or ""
    end
    return ""
end

local function resolve_member_fields_once(setting_obj, profile_obj)
    if rt.cache_resolved then return end
    if setting_obj then
        local std = safe(function() return setting_obj:get_type_definition() end)
        if std then
            rt.f_setting_fighter_id = find_field_by_candidates(std, {
                "FighterId", "_FighterId", "FighterID", "CharaId", "SelectedFighterId", "fighter_id"
            })
            rt.f_setting_selected_id = find_field_by_candidates(std, {
                "SelectedFighterId", "_SelectedFighterId"
            })
            rt.f_setting_input_type = find_field_by_candidates(std, {
                "InputType", "_InputType", "CommandType", "ControlType", "input_type"
            })
        end
    end
    if profile_obj then
        local ptd = safe(function() return profile_obj:get_type_definition() end)
        if ptd then
            rt.f_profile_name = find_field_by_candidates(ptd, {
                "FighterName", "PlayerName", "Name", "UserName", "DispName", "fighter_name"
            })
            rt.f_profile_code = find_field_by_candidates(ptd, {
                "ShortId", "UserCode", "ShortID", "AccountId", "FighterCode", "short_id"
            })
        end
    end
    if rt.f_setting_fighter_id ~= nil then
        rt.cache_resolved = true
    end
end

local function get_fg_session()
    local nm = safe(function() return sdk.get_managed_singleton("app.network.NetworkManager") end)
    if not nm then return nil end
    local sess = safe(function() return nm:call("get_Session") end)
    if not sess then return nil end
    return safe(function() return sess:call("get_FGBattle") end)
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

    -- Fallback: scan BattleMemberInfoList for member != SelfBattleMemberInfo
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
    local fg = get_fg_session()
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

    resolve_member_fields_once(setting, profile)

    local fid = -1
    if rt.f_setting_fighter_id then
        local v = safe(function() return rt.f_setting_fighter_id:get_data(setting) end)
        if type(v) == "number" then fid = math.floor(v) end
    end
    if fid <= 0 and rt.f_setting_selected_id then
        local v = safe(function() return rt.f_setting_selected_id:get_data(setting) end)
        if type(v) == "number" then fid = math.floor(v) end
    end

    local input_type = -1
    if rt.f_setting_input_type then
        local v = safe(function() return rt.f_setting_input_type:get_data(setting) end)
        if type(v) == "number" then input_type = math.floor(v) end
    end

    local pname = trim(read_string_field(rt.f_profile_name, profile))
    local ucode = trim(read_string_field(rt.f_profile_code, profile))
    local relayed = safe(function() return fg:call("IsRelayedByServer") end) == true

    rt.enemy.valid = (fid > 0)
    rt.enemy.fighter_id = fid
    rt.enemy.fighter_name = get_fighter_name(fid)
    rt.enemy.player_name = pname
    rt.enemy.user_code = ucode
    rt.enemy.input_type = input_type
    rt.enemy.input_name = INPUT_TYPE_NAMES[input_type] or ("Type#" .. tostring(input_type))
    rt.enemy.is_relayed = relayed

    if rt.enemy.valid then
        rt.last_enemy.valid = true
        rt.last_enemy.fighter_id = fid
        rt.last_enemy.fighter_name = rt.enemy.fighter_name
        rt.last_enemy.player_name = pname
        rt.last_enemy.user_code = ucode

        if not rt.enemy.logged_this_match then
            rt.enemy.logged_this_match = true
            append_log(string.format("SEEN | phase=%d | fighter=%s(id=%d) | input=%s(%d, modern_val=%d) | name=%s | code=%s | relay=%s",
                rt.phase, rt.enemy.fighter_name, fid, rt.enemy.input_name, input_type, MODERN_INPUT_VALUE,
                pname, ucode, tostring(relayed)))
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
        return true, "Modern Controls (" .. rt.enemy.input_name .. ")"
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
            used_method = "UIWidget_MatchingSelect(IsApply=false, IsDecide=true)"
        end
    end

    if used_method == "none" then
        local ok3 = pcall(function() mm:call("MatchEstablishCancel") end)
        if ok3 then
            used_method = "MatchingManager:MatchEstablishCancel()"
        end
    end

    rt.declined_this_match = true
    rt.decline_attempt_tick = rt.tick
    rt.total_declined = rt.total_declined + 1
    rt.last_action = string.format("Auto-Declined %s (%s)", rt.enemy.fighter_name, reason)
    append_log(string.format("DECLINED | enemy=%s (id=%d, name=%s, code=%s, ctrl=%s[%d], relay=%s) | reason=%s | via=%s",
        rt.enemy.fighter_name, rt.enemy.fighter_id, rt.enemy.player_name, rt.enemy.user_code,
        rt.enemy.input_name, rt.enemy.input_type, tostring(rt.enemy.is_relayed), reason, used_method))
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
        end

        if phase == PHASE.IDLE or phase == PHASE.MATCHMAKE or phase == PHASE.ABORT then
            rt.declined_this_match = false
            rt.enemy.valid = false
            rt.enemy.logged_this_match = false
            return
        end

        if phase >= PHASE.FG_CONNECT_RDY and phase <= PHASE.FG_CONFIRM_WAIT then
            local has_enemy = read_enemy_info()
            if phase ~= rt.last_logged_phase and (phase == PHASE.FG_CONFIRM or phase == PHASE.FG_STANDBY) then
                rt.last_logged_phase = phase
                if not has_enemy then
                    append_log(string.format("PHASE %d entered but enemy info not yet ready (valid=false)", phase))
                end
            end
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

-- Floating Match Preview Overlay with One-Click Ban buttons
re.on_frame(function()
    local in_confirm_window = (rt.phase >= PHASE.FG_CONNECT_RDY and rt.phase <= PHASE.FG_CONFIRM_WAIT)
    if not config.show_overlay then return end
    if not in_confirm_window and not config.always_show_quick_bar then return end

    pcall(function()
        imgui.set_next_window_pos({40, 40}, 4)
        imgui.set_next_window_bg_alpha(0.84)
        local flags = 64 + 32
        if imgui.begin_window("SF6 Match Preview", true, flags) then
            local ptext = PHASE_NAMES[rt.phase] or ("Phase " .. tostring(rt.phase))
            imgui.text("Stage: " .. ptext .. (config.enabled and "  [Filter ON]" or "  [Filter OFF]"))
            imgui.separator()

            local target = rt.enemy.valid and rt.enemy or (rt.last_enemy.valid and rt.last_enemy or nil)
            if target then
                local prefix = rt.enemy.valid and "Opponent Fighter: " or "Last Opponent: "
                local is_blocked = config.blocked_fighters[target.fighter_id] == true
                local is_modern_blocked = rt.enemy.valid and config.decline_modern and (rt.enemy.input_type == MODERN_INPUT_VALUE)
                local line = string.format("%s%s (ID: %d)", prefix, target.fighter_name, target.fighter_id)
                if is_blocked then
                    imgui.text_colored(line .. "  [BANNED]", 0xFF4444FF)
                else
                    imgui.text_colored(line, 0xFF66FF66)
                end

                if target.player_name ~= "" or target.user_code ~= "" then
                    local pdisp = target.player_name
                    if target.user_code ~= "" then
                        pdisp = (pdisp ~= "" and (pdisp .. " [" .. target.user_code .. "]") or target.user_code)
                    end
                    local pban = is_player_banned(target.player_name, target.user_code)
                    if pban then
                        imgui.text_colored("Player: " .. pdisp .. "  [PLAYER BANNED]", 0xFF4444FF)
                    else
                        imgui.text("Player: " .. pdisp)
                    end
                end

                if rt.enemy.valid then
                    local ctrl_line = "Controls: " .. rt.enemy.input_name .. "  |  Route: " .. (rt.enemy.is_relayed and "Relay" or "Direct")
                    if is_modern_blocked then
                        imgui.text_colored(ctrl_line .. "  [MODERN BLOCKED]", 0xFF4444FF)
                    else
                        imgui.text(ctrl_line)
                    end
                end

                if rt.declined_this_match then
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
                imgui.text("Waiting for opponent packet...")
            end
            imgui.end_window()
        end
    end)
end)

-- REFramework Menu UI
re.on_draw_ui(function()
    if imgui.tree_node("SF6 Match Filter & Custom Ban (v1.2)") then
        local changed = false
        local c1, v1 = imgui.checkbox("Enable Auto-Decline", config.enabled)
        if c1 then config.enabled = v1; changed = true end

        local c2, v2 = imgui.checkbox("Show Match Preview Overlay", config.show_overlay)
        if c2 then config.show_overlay = v2; changed = true end

        local c2b, v2b = imgui.checkbox("Keep Quick-Ban Overlay Always Visible", config.always_show_quick_bar)
        if c2b then config.always_show_quick_bar = v2b; changed = true end

        local c3, v3 = imgui.checkbox("Auto-Decline Modern Controls", config.decline_modern)
        if c3 then config.decline_modern = v3; changed = true end

        local c4, v4 = imgui.checkbox("Auto-Decline Relayed Connections", config.decline_relay)
        if c4 then config.decline_relay = v4; changed = true end

        imgui.separator()
        imgui.text("Phase: " .. (PHASE_NAMES[rt.phase] or tostring(rt.phase)))
        imgui.text("Modern Enum Value: " .. tostring(MODERN_INPUT_VALUE))
        imgui.text("Last Action: " .. rt.last_action)
        imgui.text("Total Auto-Declined: " .. tostring(rt.total_declined))

        if rt.last_enemy.valid then
            imgui.separator()
            imgui.text(string.format("Last Seen Opponent: %s (ID=%d) %s",
                rt.last_enemy.fighter_name, rt.last_enemy.fighter_id, rt.last_enemy.player_name))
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
