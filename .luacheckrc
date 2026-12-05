-- luacheck: проверка Chillzone и тестов. Запуск из корня: luacheck Chillzone tests
-- Игра — Lua 5.1; тесты гоняются в LuaJIT.
std = "lua51"
max_line_length = false
-- Аргументы обработчиков (self, event, sender…) часто не нужны — это нормально.
unused_args = false

-- Сторонние библиотеки не наши — их не проверяем.
exclude_files = {
	"Chillzone/libs/**",
	"reference/**",
}

-- Каждый файл аддона начинается с local ADDON, ns = ... — ADDON обычно не нужен.
ignore = { "211/ADDON" }

-- Что аддон пишет в глобальное окружение.
globals = {
	"ChillzoneDB",
	"SLASH_CHILLZONE1",
	"SlashCmdList",
}

-- API игры, которым аддон пользуется. Новый вызов игры — добавить сюда.
read_globals = {
	-- Lua-расширения игры
	"date",
	"time",
	"tinsert",
	"wipe",
	"issecretvalue",
	"issecurevariable",

	-- C_* и перечисления
	"C_AddOns",
	"C_CVar",
	"C_ChatInfo",
	"C_GuildInfo",
	"C_Item",
	"C_FriendList",
	"C_InputInterfaceStyle",
	"C_LFGList",
	"C_Map",
	"C_PartyInfo",
	"C_SkillInfo",
	"C_Spell",
	"C_SpellBook",
	"C_TradeSkillUI",
	"C_Timer",
	"Enum",

	-- функции
	"ChannelUnban",
	"ChatEdit_GetActiveWindow",
	"ChatFrame_AddMessageEventFilter",
	"ChatFrame_OpenChat",
	"ClearCursor",
	"CreateFrame",
	"DisplayChannelOwner",
	"FCFDock_GetSelectedWindow",
	"FCFDock_SelectWindow",
	"FCF_CanOpenNewWindow",
	"FCF_GetChatWindowInfo",
	"FCF_GetCurrentChatFrame",
	"FCF_GetNumActiveChatFrames",
	"FCF_OpenNewWindow",
	"FCF_SelectDockFrame",
	"GetAverageItemLevel",
	"GetChannelList",
	"GetChannelName",
	"GetChatWindowInfo",
	"GetCVar",
	"GetCursorInfo",
	"GetCurrentRegion",
	"GetCursorPosition",
	"GetGuildInfo",
	"GetGameMessageInfo",
	"GetGuildRosterInfo",
	"GetGuildRosterLastOnline",
	"GetInventoryItemID",
	"GetInstanceInfo",
	"GetItemInfo",
	"GetNormalizedRealmName",
	"GetNumGroupMembers",
	"GetNumGuildMembers",
	"GetNumSavedInstances",
	"GetNumWhoResults",
	"GetPlayerInfoByGUID",
	"GetWhoInfo",
	"GetMaxPlayerLevel",
	"SendWho",
	"SetWhoToUI",
	"CanGuildInvite",
	"CanGuildRemove",
	"SetGuildRosterShowOffline",
	"SetChannelPassword",
	"InviteUnit",
	"IsMouseButtonDown",
	"JoinChannelByName",
	"hooksecurefunc",
	"GetRealmName",
	"GetSavedInstanceInfo",
	"RequestRaidInfo",
	"GetBuildInfo",
	"GetServerTime",
	"GetTime",
	"GetTimePreciseSec",
	"debugprofilestop",
	"debugstack",
	"GuildRoster",
	"IsInGuild",
	"IsInGroup",
	"IsInRaid",
	"IsBuiltinChatWindow",
	"InCombatLockdown",
	"IsShiftKeyDown",
	"IsControlKeyDown",
	"IsTradeSkillLinked",
	"IsPlayerSpell",
	"IsSpellKnown",
	"LeaveChannelByName",
	"LoadAddOn",
	"SendChatMessage",
	"UnitClass",
	"UnitFactionGroup",
	"UnitFullName",
	"UnitGUID",
	"UnitIsGroupLeader",
	"UnitLevel",
	"C_PlayerInfo",
	"C_TransmogCollection",
	"ItemUtil",
	"C_ModelInfo",
	"ShowingHelm",
	"ShowingCloak",
	"UnitRace",
	"UnitSex",

	-- фреймы, шрифты и константы
	"ACTIVE_CHAT_EDIT_BOX",
	"ChatFontNormal",
	"Constants",
	"DEFAULT_CHAT_FRAME",
	"ERR_CHAT_PLAYER_NOT_FOUND_S",
	"ERR_GUILD_REMOVE_SS",
	"ERR_GUILD_LEAVE_S",
	"ERR_GUILD_JOIN_S",
	"GameTooltip",
	"GENERAL_CHAT_DOCK",
	"LAST_ACTIVE_CHAT_EDIT_BOX",
	"Minimap",
	"NUM_CHAT_WINDOWS",
	"CLASS_ICON_TCOORDS",
	"RAID_CLASS_COLORS",
	"SELECTED_CHAT_FRAME",
	"SELECTED_DOCK_FRAME",
	"UIParent",
	"UISpecialFrames",
	"WorldMapFrame",

	-- библиотеки и их глобалы
	"LibStub",
	"OpenMapAPI",
	"HBD_PINS_WORLDMAP_SHOW_CONTINENT",
}

-- Тесты: LuaJIT (setfenv, bit, jit), игра в них симулируется (tests/wow.lua).
files["tests/"] = { std = "luajit" }
