-- Chillzone: содержимое вкладок окна — список гильдий и карточка гильдии «Переписи», шапка окна,
-- строки и люди чата, подсказки.
local ADDON, ns = ...

local U = ns.Util
local C = ns.Config
local Codec = ns.Codec
local L = ns.L

local Views = {}
ns.Views = Views

local ICON_ON = "|TInterface\\FriendsFrame\\StatusIcon-Online:12|t"
local ICON_OFF = "|TInterface\\FriendsFrame\\StatusIcon-Offline:12|t"
local ICON_AWAY = "|TInterface\\FriendsFrame\\StatusIcon-Away:12|t"
local ICON_KING = "|TInterface\\GroupFrame\\UI-Group-LeaderIcon:14|t"
local ICON_OFFICER = "|TInterface\\GroupFrame\\UI-Group-AssistantIcon:12|t"
local GOLD, GREY, RED, WHITE = "|cffffd100", "|cff999999", "|cffff4040", "|cffffffff"
local GREEN = "|cff40ff40"
local ORANGE = "|cffff9933"

function Views.Ago(seconds)
	seconds = math.max(0, math.floor(seconds or 0))
	if seconds < 60 then return L.AGO_NOW end
	if seconds < 3600 then return L.AGO_MIN:format(math.floor(seconds / 60)) end
	if seconds < 86400 then return L.AGO_HOUR:format(math.floor(seconds / 3600)) end
	return L.AGO_DAY:format(math.floor(seconds / 86400))
end

-- Имя цветом класса (имена из чужих отчётов — только простой текст).
function Views.Name(name, class)
	name = Codec.Plain(name or "?")
	local color = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if color and color.colorStr then return "|c" .. color.colorStr .. name .. "|r" end
	return name
end

local function Dot(online)
	return online and ICON_ON or ICON_OFF
end

local function GuildLabel(s)
	local name = Codec.Plain(s.guild)
	if s.main then name = GOLD .. name .. "|r" end
	if s.mine then name = name .. " " .. GREY .. L.MINE_MARK .. "|r" end
	if s.conflict then name = name .. " " .. RED .. "!|r" end
	return name
end

---------------------------------------------------------------------------
-- Аддон у людей из списков: чат, «Руководство» и «кто в игре» на «Переписи»
---------------------------------------------------------------------------
-- Аддон у согильдийца по приветам H1 (Census.Addon). «Нет» — только про того, кто в игре:
-- от вышедшего привета и не должно быть.
local function GuildAddon(key, online)
	local has, version = ns.Census.Addon(key)
	if has == false and not online then has = nil end
	return has, version
end

-- Кто из других гильдий точно с аддоном: писал в общие каналы подписанной строкой или прислал
-- отчёт переписи. Строку из канала игры (e.ch) может написать и игрок без аддона.
-- Остальных не знаем: приветы H1 ходят только внутри гильдии. Значение — версия аддона или
-- true, если версии не знаем: строка чата её не несёт, а отчёт R1 называет версию своего автора.
local function AddonKnown(summary)
	local known = {}
	for tier in pairs(ns.Chat.TIER_LEVEL) do
		for _, e in ipairs(ns.Chat.History(tier)) do
			local k = not e.ch and U.Key(e.s)
			if k then known[k] = true end
		end
	end
	for _, s in ipairs(summary) do
		local k = U.Key(s.origin)
		if k then known[k] = s.r and s.r.version or known[k] or true end
	end
	return known
end

-- Аддон у человека с ключом k: согильдиец (own) — по приветам H1, остальные и согильдиец,
-- о котором приветы пока молчат, — по known (AddonKnown). true и версия, если знаем, — есть;
-- false — нет; nil — неизвестно.
local function PersonAddon(k, own, inGame, known)
	if own then
		local has, version = GuildAddon(k, inGame)
		if has ~= nil then return has, version end
	end
	local v = k and known[k]
	if not v then return nil end
	return true, v ~= true and v or nil
end

---------------------------------------------------------------------------
-- Карточка гильдии на «Переписи» (CensusPane.lua рисует её справа от списка)
---------------------------------------------------------------------------
local function SortedMap(map)
	local list = {}
	for k, v in pairs(map or {}) do list[#list + 1] = { k = k, v = v } end
	table.sort(list, function(a, b)
		if a.v ~= b.v then return a.v > b.v end
		return tostring(a.k) < tostring(b.k)
	end)
	return list
end

-- «в игре», «не в игре меньше дня», «не в игре 3 дн.»
function Views.State(online, days)
	if online then return L.ONLINE end
	days = math.floor(days or 0)
	if days < 1 then return L.OFFLINE_TODAY end
	return L.OFFLINE_DAYS:format(days)
end

-- 13.5 → «13,5»: в русском дробная часть — через запятую.
function Views.Decimal(x)
	return (("%.1f"):format(tonumber(x) or 0):gsub("%.", ","))
end

local LEVEL_LABELS = { "1-9", "10-19", "20-29", "30-39", "40-49", "50-59", "60" }
local ZONES_SHOWN = 8

-- Всё, что знаем о гильдии s (строка Data.Summary), разложенное для карточки:
-- { guild, marks, updated, conflict, stats = { {value, label, green} x4 }, extra, people,
--   classes = { {class, name, count} }, classTotal, levels = { {label, count} x7 }, levelMax,
--   zones = { {name, count} }, zoneMax, zonesNote, staleNote }.
-- Классы, уровни и зоны — только из свежего отчёта (кто в игре сейчас).
function Views.GuildCard(s)
	local r = s.r
	local card = { guild = Codec.Plain(s.guild), main = s.main, mine = s.mine, conflict = s.conflict }
	local marks = {}
	if s.main then marks[#marks + 1] = L.CARD_MAIN end
	if s.mine then marks[#marks + 1] = L.CARD_MINE end
	card.marks = table.concat(marks, ", ")
	card.updated = s.mine and L.TIP_FROM_ROSTER or L.TIP_UPDATED:format(Views.Ago(s.age))
	local officers = #(r.officers or {})
	card.stats = {
		{ value = s.total and U.Num(s.total) or "?", label = U.Plural(s.total or 0, L.HEAD_MEMBER_1, L.HEAD_MEMBER_2, L.HEAD_MEMBER_5) },
		{ value = s.online and U.Num(s.online) or "?", label = L.CARD_ONLINE, green = s.online ~= nil },
		{ value = U.Num(officers), label = U.Plural(officers, L.CARD_OFFICER_1, L.CARD_OFFICER_2, L.CARD_OFFICER_5) },
		{ value = Views.Decimal(r.avgLevel), label = L.CARD_AVG },
	}
	card.extra = L.CARD_EXTRA:format(r.users or 0, r.inactive7 or 0, r.inactive30 or 0)
	card.people = {}
	local known = AddonKnown(ns.Data.Summary())
	local function person(p, role)
		local on = (s.fresh and p.online) and true or false
		local has, version = PersonAddon(U.Key(p.name), s.mine, on, known)
		card.people[#card.people + 1] = {
			name = p.name, class = p.class, level = p.level, days = p.days, role = role,
			online = on, guild = s.guild, main = s.main, addon = has, version = version,
		}
	end
	if r.leader then
		person({ name = r.leader, class = r.leaderClass, level = r.leaderLevel, online = r.leaderOnline, days = r.leaderDays }, "leader")
	end
	for _, o in ipairs(r.officers or {}) do person(o, "officer") end
	if s.fresh then
		card.classes, card.classTotal = {}, 0
		for _, e in ipairs(SortedMap(r.classes)) do
			card.classes[#card.classes + 1] = { class = e.k, name = L.CLASS[e.k] or tostring(e.k), count = e.v }
			card.classTotal = card.classTotal + e.v
		end
		card.levels, card.levelMax = {}, 0
		for i, label in ipairs(LEVEL_LABELS) do
			local n = (r.levels or {})[i] or 0
			card.levels[i] = { label = label, count = n }
			if n > card.levelMax then card.levelMax = n end
		end
		card.zones, card.zoneMax = {}, 0
		for i, e in ipairs(SortedMap(r.zones)) do
			if i > ZONES_SHOWN then break end
			card.zones[i] = { name = ns.Zones.NameForKey(e.k), count = e.v }
			if e.v > card.zoneMax then card.zoneMax = e.v end
		end
		if #card.zones == 0 then card.zonesNote = s.mine and L.CARD_NO_ZONES or L.TIP_NO_ZONES end
	else
		card.staleNote = L.CARD_STALE
	end
	card.onlineGroup = Views.OnlineGroup(s, L.ONLINE_HEAD, known)
	return card
end

-- Заголовок окна: «Chillzone», а если вышла версия новее (Update.Available) — с просьбой обновиться.
function Views.Title()
	local v = ns.Update.Available()
	if not v then return "Chillzone" end
	return "Chillzone " .. ORANGE .. "(" .. L.UPDATE_TITLE:format(v) .. ")|r"
end

---------------------------------------------------------------------------
-- Вкладка «Перепись»
---------------------------------------------------------------------------
-- Шапка окна, как у Olympus: крупно — сколько всего участников во всех гильдиях «Чиллзон»,
-- мелко — сколько в игре, сколько гильдий и когда пришёл самый свежий отчёт.
-- { big, small, guilds, total, online, newest (возраст в секундах) }.
function Views.Status(now)
	now = now or ns.ServerTime()
	local st = { guilds = 0, total = 0, online = 0 }
	for _, s in ipairs(ns.Data.Summary(now)) do
		if s.recent then
			st.guilds = st.guilds + 1
			st.total = st.total + (s.total or 0)
			st.online = st.online + (s.online or 0)
			if not st.newest or s.age < st.newest then st.newest = s.age end
		end
	end
	if st.guilds == 0 then
		st.big, st.small = L.HEAD_WAIT, L.HEAD_WAIT_SUB
		return st
	end
	st.big = U.Num(st.total) .. " " .. U.Plural(st.total, L.HEAD_MEMBER_1, L.HEAD_MEMBER_2, L.HEAD_MEMBER_5)
	st.small = L.HEAD_SUB:format(
		GREEN .. U.Num(st.online) .. "|r",
		WHITE .. st.guilds .. "|r " .. U.Plural(st.guilds, L.HEAD_GUILD_1, L.HEAD_GUILD_2, L.HEAD_GUILD_5),
		Views.Ago(st.newest))
	return st
end

-- Подсказка шапки: по гильдиям, сколько в игре из скольких.
function Views.StatusTip(tt, now)
	now = now or ns.ServerTime()
	local st = Views.Status(now)
	tt:AddLine(st.big, 1, 0.82, 0)
	tt:AddLine(st.small, 0.7, 0.7, 0.7)
	local list = ns.Data.Summary(now)
	if #list > 0 then tt:AddLine(" ") end
	for _, s in ipairs(list) do
		if s.recent then
			local name = Codec.Plain(s.guild) .. (s.mine and (" " .. L.MINE_MARK) or "")
			local online = s.online and (GREEN .. U.Num(s.online) .. "|r") or (GREY .. "?|r")
			local r, g, b = 1, 1, 1
			if s.main then r, g, b = 1, 0.82, 0 end
			tt:AddDoubleLine(name, online .. GREY .. " / |r" .. U.Num(s.total or 0), r, g, b, 1, 1, 1)
		end
	end
	tt:AddLine(" ")
	tt:AddLine(L.HEAD_TIP_MORE, 0.6, 0.6, 0.6)
end

---------------------------------------------------------------------------
-- Что идёт сейчас: строка внизу окна и подсказки к ней и к кнопке обновления.
---------------------------------------------------------------------------
local HOLD_LAST = 1 -- столько держим последнюю строку, чтобы короткие очереди не мигали
local lastActivity

-- { text, kind } или nil, если показывать нечего. kind: block, wait, work, done, fail.
function Views.Activity(now)
	now = now or ns.Now()
	local list = ns.Activity.List()
	local top = list[1]
	if top then
		local text = top.text
		if #list > 1 then text = L.ACT_MORE:format(text, #list - 1) end
		lastActivity = { text = text, kind = top.kind, at = now }
		return lastActivity
	end
	local note = ns.Activity.LastNote()
	if note then
		lastActivity = nil
		return note
	end
	if lastActivity and now - lastActivity.at < HOLD_LAST then return lastActivity end
	lastActivity = nil
	return nil
end

-- Насколько свежи данные: общий хвост обеих подсказок.
local function Freshness(tt, now)
	local scanned = ns.Roster.scannedAt
	tt:AddLine(L.ACT_TIP_ROSTER:format(scanned and Views.Ago(now - scanned) or L.ACT_TIP_NEVER), 0.7, 0.7, 0.7)
	if not ns.IsMember() then return end
	local newest = Views.Status().newest
	tt:AddLine(L.ACT_TIP_CENSUS:format(newest and Views.Ago(newest) or L.ACT_TIP_NEVER), 0.7, 0.7, 0.7)
	local ok, list = 0, ns.Relay.Candidates()
	for _, e in ipairs(list) do
		local _, code = ns.Relay.StateOf(e, now)
		if code == "ok" then ok = ok + 1 end
	end
	tt:AddLine(L.ACT_TIP_RELAYS:format(ok, #list), 0.7, 0.7, 0.7)
end

local ACTIVITY_COLOR = { block = { 1, 0.35, 0.35 }, wait = { 1, 0.82, 0 }, work = { 1, 0.82, 0 } }

function Views.ActivityTip(tt, now)
	now = now or ns.Now()
	local list = ns.Activity.List()
	if #list == 0 then tt:AddLine(L.ACT_TIP_IDLE, 1, 1, 1) end
	for _, row in ipairs(list) do
		local c = ACTIVITY_COLOR[row.kind] or ACTIVITY_COLOR.wait
		tt:AddLine(row.text, c[1], c[2], c[3])
		if row.detail then tt:AddLine(row.detail, 0.8, 0.8, 0.8, true) end
	end
	tt:AddLine(" ")
	Freshness(tt, now)
end

function Views.RefreshTip(tt, now)
	now = now or ns.Now()
	tt:AddLine(L.REFRESH, 1, 1, 1)
	tt:AddLine(L.REFRESH_TIP, 0.8, 0.8, 0.8, true)
	local wait = ns.Refresh.Wait()
	if wait > 0 then tt:AddLine(L.REFRESH_TIP_WAIT:format(math.ceil(wait)), 1, 0.82, 0) end
	local reports = ns.IsMember() and ns.Census.RefreshWait() or 0
	if reports > 0 then tt:AddLine(L.REFRESH_TIP_REPORTS:format(math.ceil(reports)), 1, 0.82, 0) end
	tt:AddLine(" ")
	Freshness(tt, now)
end

-- Список гильдий слева на «Переписи»: { key, s, text, right, sub }. Подробности — Views.GuildCard.
function Views.CensusRows(now)
	local out = {}
	for _, s in ipairs(ns.Data.Summary(now)) do
		local right
		if s.recent then
			right = (s.online and (GREEN .. U.Num(s.online) .. "|r") or (GREY .. "?|r")) .. GREY .. " / |r" .. U.Num(s.total or 0)
		else
			right = GREY .. L.CENSUS_OLD:format(Views.Ago(s.age)) .. "|r"
		end
		local leader = s.r.leader and (Dot(s.fresh and s.r.leaderOnline) .. Views.Name(s.r.leader, s.r.leaderClass)) or GREY .. "—|r"
		out[#out + 1] = {
			key = U.GuildKey(s.guild), s = s, text = GuildLabel(s), right = right,
			sub = GREY .. L.CENSUS_LEADER .. "|r " .. leader,
		}
	end
	return out
end

---------------------------------------------------------------------------
-- Окно чата: строки сообщений и список людей справа
---------------------------------------------------------------------------
local ACTIVE_WINDOW = 3600 -- «писал за последний час»
local ROLE_ORDER = { leader = 0, officer = 1, member = 2, active = 3 }

-- Строка канала для окна: [время] [Имя] <Гильдия>: текст. Имя — ссылка player, текст
-- «[Профессия: Имя Фамилия]» знакомого мастера — ссылка на него (ChatLinks.Crafts).
-- Гильдия автора строки из канала игры может быть не подтверждена (e.g пусто): серое <?>.
function Views.ChatLine(e, channel, showTime)
	local link = "|Hplayer:" .. (U.TellName(e.s) or "?") .. "|h[" .. Views.Name(e.s, e.c) .. "]|h"
	local guild = ""
	if not ns.Chat.GUILD_CHANNELS[channel] then guild = " " .. GREY .. "<" .. (e.g and ns.Chat.GuildTag(e.g) or "?") .. ">|r" end
	local stamp = showTime and ns.Chat.Stamp(e.t) or ""
	return stamp .. link .. guild .. ": " .. ns.ChatLinks.Crafts(Codec.SanitizeChat(e.x))
end

local function ByRole(a, b)
	if ROLE_ORDER[a.role] ~= ROLE_ORDER[b.role] then return ROLE_ORDER[a.role] < ROLE_ORDER[b.role] end
	if a.role == "active" then return (a.wrote or 0) > (b.wrote or 0) end
	if (a.online and 1 or 0) ~= (b.online and 1 or 0) then return a.online and true or false end
	if (a.rank or 9) ~= (b.rank or 9) then return (a.rank or 9) < (b.rank or 9) end
	return a.name < b.name
end

-- Своя гильдия по ростеру: в G — кто в игре, в O — офицеры (в игре первыми).
local function GuildPeople(channel)
	local list = {}
	for _, m in ipairs(ns.Roster.members or {}) do
		local rank = m.rank or 9
		local officer = ns.Roster.IsOfficerRank(rank)
		if (channel == "G" and m.online) or (channel == "O" and officer) then
			local addon, version = GuildAddon(m.key, m.online)
			list[#list + 1] = {
				name = U.Display(m.name), class = m.class, level = m.level, online = m.online, days = m.days,
				rank = rank, rankName = m.rankName, zone = m.zone, guild = ns.Roster.guild,
				role = rank == 0 and "leader" or (officer and "officer" or "member"),
				addon = addon, version = version,
			}
		end
	end
	table.sort(list, function(a, b)
		if (a.online and 1 or 0) ~= (b.online and 1 or 0) then return a.online and true or false end
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.name < b.name
	end)
	return list
end

-- Люди канала для правой панели: { header = true, guild, main, count } и строки людей
-- { name, class, level, online, days, role, guild, wrote, addon, version }. Второе значение —
-- сколько в сети. addon: true — аддон есть, false — нет, nil — неизвестно.
-- Уровни «Чиллзон»: главы и офицеры гильдий из переписи (в «Главах» — только главы и офицеры
-- главной гильдии) плюс те, кто писал в канал за последний час. Авторы строк из канала игры,
-- чья гильдия не подтверждена, — последней группой { unconfirmed = true }.
function Views.People(channel, now)
	now = now or ns.ServerTime()
	local out, online = {}, 0
	local function add(p)
		out[#out + 1] = p
		if p.online then online = online + 1 end
	end
	if ns.Chat.GUILD_CHANNELS[channel] then
		for _, p in ipairs(GuildPeople(channel)) do add(p) end
		return out, online
	end
	local level = ns.Chat.TIER_LEVEL[channel] or 1
	local active, seen = {}, {}
	for _, e in ipairs(ns.Chat.History(channel)) do
		local k = U.Key(e.s)
		if k and now - (e.t or 0) <= ACTIVE_WINDOW then active[k] = e end
	end
	local groups, order = {}, {}
	local function group(guild, main)
		local gk = U.GuildKey(guild) or "?"
		if not groups[gk] then
			groups[gk] = { guild = guild, main = main, people = {} }
			order[#order + 1] = gk
		end
		return groups[gk]
	end
	local unconfirmed = { unconfirmed = true, people = {} }
	local summary = ns.Data.Summary(now)
	local known, mine = AddonKnown(summary), U.GuildKey(ns.MyGuild())
	local function addon(k, guild, inGame)
		return PersonAddon(k, mine ~= nil and U.GuildKey(guild) == mine, inGame, known)
	end
	for _, s in ipairs(summary) do
		if s.recent then
			local g = group(s.guild, s.main)
			local r = s.r
			local function person(p, role)
				local k = U.Key(p.name)
				if not k or seen[k] then return end
				seen[k] = true
				local on = (s.fresh and p.online) and true or false
				local has, version = addon(k, s.guild, on)
				g.people[#g.people + 1] = {
					name = p.name, class = p.class, level = p.level, online = on,
					days = p.days, role = role, rank = p.rank, guild = s.guild, main = s.main, wrote = active[k] and active[k].t,
					addon = has, version = version,
				}
			end
			if r.leader then person({ name = r.leader, class = r.leaderClass, level = r.leaderLevel, online = r.leaderOnline, days = r.leaderDays, rank = 0 }, "leader") end
			if level < 3 or s.main then
				for _, o in ipairs(r.officers or {}) do person(o, "officer") end
			end
		end
	end
	for k, e in pairs(active) do
		if not seen[k] then
			seen[k] = true
			local g = e.g and group(e.g, U.IsMainGuild(e.g)) or unconfirmed
			local on = now - (e.t or 0) <= C.FRESH
			local has, version = addon(k, e.g, on)
			g.people[#g.people + 1] = { name = e.s, class = e.c, online = on, role = "active", guild = e.g, wrote = e.t, addon = has, version = version }
		end
	end
	order[#order + 1] = "?unconfirmed"
	groups["?unconfirmed"] = unconfirmed
	for _, gk in ipairs(order) do
		local g = groups[gk]
		if #g.people > 0 then
			table.sort(g.people, ByRole)
			out[#out + 1] = { header = true, guild = g.guild, main = g.main, unconfirmed = g.unconfirmed, count = #g.people }
			for _, p in ipairs(g.people) do add(p) end
		end
	end
	return out, online
end

---------------------------------------------------------------------------
-- Поимённый онлайн на «Переписи»: своя гильдия — из ростера, чужие — запросом (Online.lua)
---------------------------------------------------------------------------
local function OnlineNote(state)
	if state.at then return L.TIP_UPDATED:format(Views.Ago(ns.Now() - state.at)) end
	if state.loading then
		return state.n and L.ONLINE_PROGRESS:format(state.got, state.n) or L.ONLINE_LOADING
	end
	return state.failed and L.ONLINE_NO_ANSWER or L.ONLINE_UNAVAILABLE
end

-- Кто в игре в гильдии s (строка Data.Summary): { title, people, mine, loading, missing };
-- label — начало заголовка. loading — список ещё идёт, missing — его нет и никто его не несёт.
-- known — результат AddonKnown: общему виду незачем собирать его заново для каждой гильдии.
function Views.OnlineGroup(s, label, known)
	local people, note, loading, missing
	if s.mine then
		people, note = GuildPeople("G"), L.TIP_FROM_ROSTER
	else
		local state = ns.Online.Get(s.guild)
		people, note = {}, OnlineNote(state)
		loading, missing = state.loading, not state.at and not state.loading
		local roles = {}
		local r = s.r or {}
		if r.leader then roles[U.Key(r.leader)] = "leader" end
		for _, o in ipairs(r.officers or {}) do roles[U.Key(o.name)] = "officer" end
		known = known or AddonKnown(ns.Data.Summary())
		for _, p in ipairs(state.people) do
			local k = U.Key(p.name)
			local has, version = PersonAddon(k, false, true, known)
			people[#people + 1] = {
				name = p.name, class = p.class, level = p.level, online = true, days = 0,
				role = roles[k] or "member", guild = s.guild, main = s.main,
				addon = (p.addon or has) and true or nil, version = version,
			}
		end
	end
	local count = #people > 0 and (" " .. GREY .. "(" .. U.Num(#people) .. ")|r") or ""
	return {
		people = people, title = label .. count .. "  " .. GREY .. note .. "|r",
		mine = s.mine, loading = loading, missing = missing,
	}
end

-- Все гильдии со свежим отчётом в одной таблице: { people, known — сколько в списке,
-- online — по отчётам, status — чьих списков пока нет, "" если все пришли }.
function Views.AllOnline(now)
	local out = { people = {}, known = 0, online = 0 }
	local loading, missing = {}, {}
	local summary = ns.Data.Summary(now)
	local known = AddonKnown(summary)
	for _, s in ipairs(summary) do
		if s.fresh then
			local group = Views.OnlineGroup(s, "", known)
			for _, p in ipairs(group.people) do out.people[#out.people + 1] = p end
			out.online = out.online + (s.online or 0)
			local absent = group.loading and loading or (group.missing and missing)
			if absent then absent[#absent + 1] = Codec.Plain(s.guild) end
		end
	end
	out.known = #out.people
	local parts = {}
	if #loading > 0 then parts[#parts + 1] = L.ONLINE_ALL_LOADING:format(table.concat(loading, ", ")) end
	if #missing > 0 then parts[#parts + 1] = L.ONLINE_ALL_MISSING:format(table.concat(missing, ", ")) end
	out.status = table.concat(parts, ". ")
	return out
end

-- Чем сравнивать людей в таблице «кто в игре», по ключам колонок.
local ONLINE_SORT = {
	level = function(p) return p.level or 0 end,
	class = function(p) return p.class and L.CLASS[p.class] or "" end,
	name = function(p) return U.Key(p.name) or "" end,
	guild = function(p) return U.GuildKey(p.guild) or "" end,
	zone = function(p) return p.zone and U.Fold(p.zone) or "" end,
	rank = function(p) return (ROLE_ORDER[p.role] or 9) * 100 + (p.rank or 99) end,
	addon = function(p) return p.addon == true and 1 or 0 end,
}

-- Сортирует people на месте. При равенстве — по имени и всегда по возрастанию.
-- Значения считаются один раз: свёртка регистра кириллицы в сравнении обошлась бы дорого.
function Views.SortOnline(people, key, desc)
	local value = ONLINE_SORT[key] or ONLINE_SORT.level
	for _, p in ipairs(people) do
		p.sortValue, p.sortName = value(p), U.Key(p.name) or ""
	end
	table.sort(people, function(a, b)
		if a.sortValue ~= b.sortValue then
			if desc then return a.sortValue > b.sortValue end
			return a.sortValue < b.sortValue
		end
		return a.sortName < b.sortName
	end)
end

-- Подписи ячеек таблицы по ключам колонок. Класс таблица рисует значком.
function Views.OnlineCells(p)
	local crown = p.role == "leader" and (" " .. ICON_KING) or (p.role == "officer" and (" " .. ICON_OFFICER) or "")
	return {
		level = (p.level and p.level > 0) and tostring(p.level) or "",
		name = Views.Name(p.name, p.class) .. crown,
		guild = Codec.Plain(p.guild or "?"),
		zone = p.zone and Codec.Plain(p.zone) or "",
		rank = Views.Role(p),
	}
end

-- Строка «Все гильдии» над списком на «Переписи»: { text, right }.
function Views.AllOnlineRow(now)
	return { text = L.ONLINE_ALL, right = GREEN .. U.Num(Views.Status(now).online) .. "|r" }
end

-- Подпись роли человека в списке справа.
function Views.Role(p)
	if p.role == "active" then return L.ROLE_ACTIVE end
	if p.rankName then return Codec.Plain(p.rankName) end -- своя гильдия: ранг из ростера
	if p.role == "leader" then return p.main and L.ROLE_KING or L.ROLE_LORD end
	if p.role == "officer" then return L.ROLE_CAPTAIN end
	return ""
end

function Views.PersonTip(tt, p)
	tt:AddLine(Views.Name(p.name, p.class))
	local role = Views.Role(p)
	local guild = p.guild and Codec.Plain(p.guild) or L.CHAT_UNCONFIRMED_GROUP
	tt:AddLine((role ~= "" and (role .. ", ") or "") .. guild, 0.8, 0.8, 0.8)
	if p.level and p.level > 0 then
		tt:AddLine(L.TIP_LEVEL:format(p.level) .. (p.class and L.CLASS[p.class] and (", " .. L.CLASS[p.class]) or ""), 0.8, 0.8, 0.8)
	end
	if p.zone and p.online then tt:AddLine(Codec.Plain(p.zone), 0.8, 0.8, 0.8) end
	if p.role ~= "active" then tt:AddLine(Views.State(p.online, p.days), 0.6, 0.6, 0.6) end
	if p.wrote then tt:AddLine(L.TIP_WROTE:format(Views.Ago(ns.ServerTime() - p.wrote)), 0.6, 0.6, 0.6) end
	if p.addon then
		tt:AddLine(Views.AddonText(p), 0.25, 1, 0.25)
	else
		tt:AddLine(Views.AddonText(p), 0.6, 0.6, 0.6)
	end
	tt:AddLine(L.TIP_MENU, 0.5, 0.83, 0.76)
end

-- Приглашать в группу можно того, кто сейчас в игре, и не себя.
function Views.CanInvite(p)
	return p.online == true and not ns.IsMe(p.name)
end

-- Строка подсказки про аддон у человека из списка: есть (с версией, если знаем), нет, неизвестно.
function Views.AddonText(p)
	if p.addon then
		local version = Codec.Plain(p.version)
		if version ~= "" then return L.TIP_ADDON_VERSION:format(version) end
		return L.TIP_ADDON_YES
	end
	if p.addon == false then return L.TIP_ADDON_NO end
	return L.TIP_ADDON_UNKNOWN
end

---------------------------------------------------------------------------
-- Кнопка у миникарты: подсказка
---------------------------------------------------------------------------
function Views.MinimapTip(tt)
	local status = Views.Status()
	tt:AddLine("Chillzone", 0.5, 0.83, 0.76)
	tt:AddLine(status.big, 1, 0.82, 0)
	tt:AddLine(status.small, 0.7, 0.7, 0.7)
	-- Заявки к своему объявлению: щелчок по кнопке тогда открывает сразу «Группы».
	local waiting = ns.Groups.Waiting()
	if waiting > 0 then tt:AddLine(L.GROUPS_WAITING:format(waiting), 1, 0.5, 0.25) end
	local raids = ns.Raids.Waiting()
	if raids > 0 then tt:AddLine(L.RAIDS_WAITING:format(raids), 1, 0.5, 0.25) end
	-- Король — глава главной гильдии по её отчёту.
	for _, s in ipairs(ns.Data.Summary()) do
		if s.main and s.recent and s.r.leader then
			tt:AddLine(L.ROLE_KING .. ": " .. Views.Name(s.r.leader, s.r.leaderClass), 1, 0.82, 0)
			break
		end
	end
	tt:AddLine(" ")
	tt:AddLine(waiting > 0 and L.MINIMAP_LEFT_GROUPS or L.MINIMAP_LEFT, 0.6, 0.6, 0.6)
	tt:AddLine(L.MINIMAP_RIGHT, 0.6, 0.6, 0.6)
	tt:AddLine(L.MINIMAP_DRAG, 0.6, 0.6, 0.6)
end

---------------------------------------------------------------------------
-- Вкладка «Группы»: строки доски, подсказки, причины отказа
---------------------------------------------------------------------------
-- Значки ролей — обычные значки умений из самой первой версии игры: они есть в любом клиенте.
Views.ROLE_ICON = {
	t = "Interface\\Icons\\Ability_Defend",
	h = "Interface\\Icons\\Spell_Holy_Heal",
	d = "Interface\\Icons\\Ability_DualWield",
}

function Views.RoleIcon(role, size)
	size = size or 14
	return ("|T%s:%d:%d:0:0:64:64:5:59:5:59|t"):format(Views.ROLE_ICON[role] or Views.ROLE_ICON.d, size, size)
end

-- Роли значками: counts — с числами (кого ищет группа), иначе только значки (кем может идти игрок).
function Views.GroupRoles(roles, counts)
	local out = {}
	for _, k in ipairs(ns.Groups.ROLES) do
		local n = type(roles) == "table" and roles[k] or 0
		if n > 0 then out[#out + 1] = Views.RoleIcon(k) .. (counts and (WHITE .. n .. "|r") or "") end
	end
	return table.concat(out, " ")
end

-- Значок класса строкой |T|t: из того же атласа, что в «Переписи»; неизвестный — знак вопроса.
local CLASS_ATLAS = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"
local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"

function Views.ClassIcon(class, size)
	size = size or 12
	local c = class and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
	if type(c) ~= "table" then return ("|T%s:%d:%d:0:0:64:64:5:59:5:59|t"):format(UNKNOWN_ICON, size, size) end
	local px = {}
	for i = 1, 4 do px[i] = math.floor((tonumber(c[i]) or 0) * 256 + 0.5) end
	return ("|T%s:%d:%d:0:0:256:256:%d:%d:%d:%d|t"):format(CLASS_ATLAS, size, size, px[1], px[2], px[3], px[4])
end

-- Состав группы значками классов в одну строку, по ролям: танки, лекари, бойцы, без роли.
function Views.GroupClassIcons(comp)
	local out = {}
	for _, e in ipairs(type(comp) == "table" and comp or {}) do
		for _ = 1, e.count or 1 do out[#out + 1] = Views.ClassIcon(e.class) end
	end
	return table.concat(out)
end

-- Состав группы для подсказки: строка на роль — значок роли и классы цветом класса, повторы
-- числом в скобках; кто без роли — отдельной строкой в конце.
function Views.GroupComp(comp)
	local by, order = {}, {}
	for _, e in ipairs(type(comp) == "table" and comp or {}) do
		local role = e.role or "-"
		if not by[role] then
			by[role] = {}
			order[#order + 1] = role
		end
		local name = e.class and L.CLASS[e.class] and Views.Name(L.CLASS[e.class], e.class) or L.GROUPS_COMP_UNKNOWN
		by[role][#by[role] + 1] = (e.count or 1) > 1 and L.GROUPS_COMP_COUNT:format(name, e.count) or name
	end
	local lines = {}
	for _, role in ipairs(order) do
		local names = table.concat(by[role], ", ")
		lines[#lines + 1] = role == "-" and L.GROUPS_COMP_NO_ROLE:format(names) or (Views.RoleIcon(role) .. " " .. names)
	end
	return lines
end

-- Почему не получилось разместить объявление или подать заявку.
function Views.GroupWhy(why, arg)
	if why == "nocert" then return ns.Security.NotReadyReason() end
	if why == "wait" then
		-- С числом — лимит размещений (секунды), без числа — пауза между заявками одному автору.
		if not arg then return L.GROUPS_WHY_SOON end
		if arg >= 90 then return L.GROUPS_WHY_WAIT_MIN:format(math.ceil(arg / 60)) end
		return L.GROUPS_WHY_WAIT:format(arg)
	end
	if why == "repeat" then
		arg = arg or 0
		if arg >= 90 then return L.GROUPS_WHY_REPEAT_MIN:format(math.ceil(arg / 60)) end
		return L.GROUPS_WHY_REPEAT:format(arg)
	end
	return rawget(L, "GROUPS_WHY_" .. tostring(why):upper()) or L.GROUPS_WHY_FAILED
end

-- Сколько минут объявлению осталось до снятия.
function Views.GroupLeft(l)
	return math.max(1, math.ceil((l.id + C.GROUPS_LIFE - ns.ServerTime()) / 60))
end

local function GroupTip(e, own)
	return function(tt)
		tt:AddLine(Views.Name(e.name, e.class))
		local who = Codec.Plain(e.guild)
		if e.level and e.level > 0 then who = who .. ", " .. L.TIP_LEVEL:format(e.level) end
		if e.class and L.CLASS[e.class] then who = who .. ", " .. L.CLASS[e.class] end
		tt:AddLine(who, 0.8, 0.8, 0.8)
		if (e.ilvl or 0) > 0 then tt:AddLine(L.GROUPS_TIP_ILVL:format(e.ilvl), 0.8, 0.8, 0.8) end
		tt:AddLine(" ")
		if e.mode == "G" then
			tt:AddLine(e.title, 1, 1, 1, true)
			local need = ns.Groups.RoleText(e.roles, true)
			tt:AddLine(need ~= "" and L.GROUPS_TIP_NEED:format(need) or L.GROUPS_TIP_NEED_ANY, 1, 0.82, 0, true)
			tt:AddLine(L.GROUPS_TIP_SIZE:format(e.size, e.cap), 0.8, 0.8, 0.8)
			-- Состав: классы и роли без имён. Автор прежней версии его не присылает.
			for _, line in ipairs(Views.GroupComp(e.comp)) do tt:AddLine(line, 1, 1, 1, true) end
			if e.min > 0 then tt:AddLine(L.GROUPS_TIP_MIN:format(e.min), 0.8, 0.8, 0.8) end
			if (e.minIlvl or 0) > 0 then tt:AddLine(L.GROUPS_TIP_MIN_ILVL:format(e.minIlvl), 0.8, 0.8, 0.8) end
		else
			tt:AddLine(e.title ~= "" and e.title or L.GROUPS_ANYWHERE, 1, 1, 1, true)
			tt:AddLine(L.GROUPS_TIP_ROLES:format(ns.Groups.RoleText(e.roles)), 1, 0.82, 0, true)
		end
		if e.note ~= "" then tt:AddLine(e.note, 0.8, 0.8, 0.8, true) end
		tt:AddLine(L.GROUPS_TIP_KIND:format(L["GROUPS_KIND_" .. e.kind]), 0.6, 0.6, 0.6)
		if not own then tt:AddLine(L.GROUPS_TIP_AGE:format(Views.Ago(ns.ServerTime() - e.raised)), 0.6, 0.6, 0.6) end
		tt:AddLine(L.GROUPS_TIP_INSPECT, 0.5, 0.83, 0.76)
		if not own then tt:AddLine(L.GROUPS_TIP_WHISPER, 0.5, 0.83, 0.76) end
	end
end

local ROW_ICONS_CAP = 5 -- значки состава в строке доски — у групп не больше этого числа мест

-- Одна запись доски. action: "apply", "withdraw", "invite" или nil; status — что написать
-- вместо кнопки или под ней.
local function GroupRow(e, own)
	local level = (e.level and e.level > 0) and (", " .. e.level) or ""
	if (e.ilvl or 0) > 0 then level = level .. ", " .. L.GROUPS_ILVL:format(e.ilvl) end
	local row = {
		key = e.key, e = e, own = own,
		name = Views.Name(e.name, e.class) .. "  " .. GREY .. Codec.Plain(e.guild) .. level .. "|r",
		tip = GroupTip(e, own),
	}
	local note = e.note ~= "" and (GREY .. " — " .. e.note .. "|r") or ""
	-- Уровни — в скобках после названия: «Уровень от» автора, рекомендация игры для места и
	-- нужный уровень предметов.
	local levels = ns.Groups.Needs(e.title, e.mode == "G" and e.min or 0, e.mode == "G" and e.minIlvl or 0)
	levels = levels ~= "" and (GREY .. " (" .. levels .. ")|r") or ""
	if e.mode == "G" then
		local need = Views.GroupRoles(e.roles, true)
		row.sub = WHITE .. e.title .. "|r" .. levels .. note
		row.right = need ~= "" and need or (GREY .. L.GROUPS_NEED_ANY .. "|r")
		-- У пятёрки рядом с местами — значки состава. В рейде их было бы слишком много: его
		-- состав — только в подсказке.
		local icons = e.cap <= ROW_ICONS_CAP and Views.GroupClassIcons(e.comp) or ""
		row.detail = (icons ~= "" and (icons .. " ") or "") .. e.size .. "/" .. e.cap
	else
		row.sub = WHITE .. (e.title ~= "" and e.title or L.GROUPS_ANYWHERE) .. "|r" .. levels .. note
		row.right = Views.GroupRoles(e.roles)
		row.detail = e.class and L.CLASS[e.class] or ""
	end
	if own then
		row.status = GOLD .. L.GROUPS_YOURS .. "|r"
	elseif e.mode == "P" then
		row.action, row.actionText = "invite", L.GROUPS_INVITE
	elseif e.applied == "sent" then
		row.action, row.actionText = "withdraw", L.GROUPS_WITHDRAW
		-- Пока заявка ждёт в очереди отправки, «отправлена» было бы неправдой.
		row.status = e.sending and (GREY .. L.GROUPS_APPLYING .. "|r") or (GREEN .. L.GROUPS_APPLIED .. "|r")
	elseif e.applied == "signed" or e.applied == "invited" then
		-- Записанный ждёт сбора где угодно; передумал — выписывается, и место освобождается.
		row.action, row.actionText = "withdraw", L.GROUPS_LEAVE
		row.status = GREEN .. (e.applied == "invited" and L.GROUPS_YOU_INVITED or L.GROUPS_YOU_SIGNED) .. "|r"
	elseif e.applied == "declined" then
		row.status = GREY .. L.GROUPS_YOU_DECLINED .. "|r"
	elseif e.short then
		row.status = ORANGE .. L.GROUPS_NEED_LEVEL:format(e.min) .. "|r"
	elseif e.lowIlvl then
		row.status = ORANGE .. L.GROUPS_FROM_ILVL:format(e.minIlvl) .. "|r"
	elseif e.size >= e.cap then
		row.status = GREY .. L.GROUPS_NO_ROOM_ROW .. "|r"
	else
		row.action, row.actionText = "apply", L.GROUPS_APPLY
	end
	return row
end

-- Моё объявление в том же виде, в каком его видят остальные.
local function OwnEntry()
	local mine = ns.Groups.Mine()
	if not mine then return nil end
	local _, class = UnitClass("player")
	local size = mine.mode == "G" and ns.Groups.Size() or 1
	return {
		key = ns.myKey, name = U.Display(ns.me), guild = ns.MyGuild() or "", class = class, level = UnitLevel("player") or 0,
		mode = mine.mode, id = mine.id, raised = mine.id, kind = mine.kind, title = mine.title, note = mine.note,
		roles = mine.roles, size = size, cap = mine.cap, min = mine.min, minIlvl = mine.minIlvl,
		ilvl = ns.Groups.MyIlvl(),
		comp = mine.mode == "G" and ns.Groups.Composition() or nil,
	}
end

-- Расписание рейдов (Raids.lua). Время сбора — серверное, показывается по часам игрока.
-- Номер дня по местному календарю: разница двух — сколько суток между датами.
local function DayNumber(t)
	return math.floor(time({ year = t.year, month = t.month, day = t.day, hour = 12 }) / 86400)
end

-- Сколько суток от сегодня до дня, в который приходится start (по часам игрока).
function Views.RaidDay(start)
	return DayNumber(date("*t", start)) - DayNumber(date("*t", ns.ServerTime()))
end

-- Когда сбор: «Сегодня, 20:00», «Завтра, 20:00», «Сб 14.12, 20:00».
function Views.RaidWhen(start)
	local t, diff = date("*t", start), Views.RaidDay(start)
	local day
	if diff == 0 then
		day = L.RAIDS_TODAY
	elseif diff == 1 then
		day = L.RAIDS_TOMORROW
	elseif diff == -1 then
		day = L.RAIDS_YESTERDAY
	else
		day = L.RAIDS_DATE:format(L.RAIDS_WEEKDAY[t.wday], t.day, t.month)
	end
	return L.RAIDS_WHEN:format(day, t.hour, t.min)
end

-- Часы сервера относительно UTC в секундах; nil — игра их не назвала. Она говорит только час и минуту на
-- них (GetGameTime), и минута меняется не вместе с нашей, поэтому разница округлена до 15 минут. Сдвиг —
-- сегодняшний: если до сбора сервер переведёт часы на летнее или зимнее время, выйдет на час мимо.
local function RealmOffset()
	if not GetGameTime then return nil end
	local hour, minute = GetGameTime()
	if type(hour) ~= "number" or type(minute) ~= "number" then return nil end
	local diff = (hour * 60 + minute - math.floor(ns.ServerTime() / 60)) % 1440
	if diff > 720 then diff = diff - 1440 end
	return math.floor(diff / 15 + 0.5) * 900
end

-- То же время по часам сервера: «18:00», а если там другой день — «Сб 23:00». nil — его не узнать.
function Views.RaidServer(start)
	local offset = RealmOffset()
	if not offset then return nil end
	local t = date("!*t", start + offset)
	local clock = L.RAIDS_CLOCK:format(t.hour, t.min)
	if t.day == date("*t", start).day then return clock end
	return L.RAIDS_WEEKDAY[t.wday] .. " " .. clock
end

-- Когда сбор по часам игрока и рядом по часам сервера: «Завтра, 20:00 (сервер 18:00)».
function Views.RaidTimes(start)
	local server = Views.RaidServer(start)
	return GOLD .. Views.RaidWhen(start) .. "|r"
		.. (server and (GREY .. " (" .. L.RAIDS_SERVER:format(server) .. ")|r") or "")
end

-- Сколько до сбора: «через 40 мин», «через 3 ч», «через 2 дн.»; сбор прошёл — «идёт».
function Views.RaidIn(start)
	local left = start - ns.ServerTime()
	if left <= 0 then return L.RAIDS_STARTED end
	if left < 3600 then return L.RAIDS_IN_MIN:format(math.max(1, math.ceil(left / 60))) end
	if left < 86400 then return L.RAIDS_IN_HOUR:format(math.floor(left / 3600)) end
	return L.RAIDS_IN_DAY:format(math.floor(left / 86400))
end

-- Почему не получилось запланировать рейд или записаться.
function Views.RaidWhy(why, arg)
	if why == "nocert" then return ns.Security.NotReadyReason() end
	local key = tostring(why):upper()
	local text = rawget(L, "RAIDS_WHY_" .. key) or rawget(L, "GROUPS_WHY_" .. key) or L.GROUPS_WHY_FAILED
	if why == "wait" or why == "limit" or why == "cap" or why == "toomany" then return text:format(arg or 0) end
	return text
end

-- Вкладка своего рейда в панели: «Сб 14, 20:00», на узкой вкладке (short) — «Сб 14»; ждущие решения — числом.
function Views.RaidTab(raid, short)
	local t = date("*t", raid.start)
	local text = short and L.RAIDS_TAB_SHORT:format(L.RAIDS_WEEKDAY[t.wday], t.day)
		or L.RAIDS_TAB:format(L.RAIDS_WEEKDAY[t.wday], t.day, t.hour, t.min)
	local waiting = #ns.Raids.Signups(raid.id, "pending")
	if waiting > 0 then text = text .. " " .. ORANGE .. "(" .. waiting .. ")|r" end
	return text
end

-- Моя запись в рейд e одной строкой для подсказки и строки доски.
local SIGNUP_TEXT = {
	signed = L.RAIDS_YOU_IN, pending = L.RAIDS_YOU_PENDING, sent = L.RAIDS_YOU_SENT, queued = L.RAIDS_YOU_QUEUED,
	declined = L.RAIDS_YOU_DECLINED, banned = L.RAIDS_YOU_BANNED, full = L.GROUPS_NO_ROOM_ROW,
}

-- Когда автор последний раз ответил на мою запись s: пока он решает и пока место за мной. nil — не
-- отвечал или это уже не важно.
local function SignupHeard(s)
	if not s.heardAt or (s.state ~= "pending" and s.state ~= "signed") then return nil end
	return L.RAIDS_TIP_HEARD:format(Views.Ago(ns.ServerTime() - s.heardAt))
end

-- Кто планирует рейд e: звание руководства для отметки на доске (nil — участник или неизвестно) и
-- строка подсказки (nil — неизвестно: рейд сохранён версией, где планировало только руководство).
function Views.RaidLead(e)
	local lead = ns.Raids.Lead(e)
	local role = lead and e.role and L.RAIDS_ROLE[e.role] or nil
	return role, role and L.RAIDS_TIP_LEAD:format(role) or (not lead and L.RAIDS_TIP_MEMBER) or nil
end

local function RaidTip(e, own)
	return function(tt)
		tt:AddLine(Views.Name(e.name, e.class))
		local who = Codec.Plain(e.guild)
		if e.level and e.level > 0 then who = who .. ", " .. L.TIP_LEVEL:format(e.level) end
		if e.class and L.CLASS[e.class] then who = who .. ", " .. L.CLASS[e.class] end
		tt:AddLine(who, 0.8, 0.8, 0.8)
		local _, lead = Views.RaidLead(e)
		if lead then tt:AddLine(lead, 0.8, 0.8, 0.8, true) end
		tt:AddLine(" ")
		tt:AddLine(e.title, 1, 1, 1, true)
		tt:AddLine(L.RAIDS_TIP_WHEN:format(Views.RaidWhen(e.start), Views.RaidIn(e.start)), 1, 0.82, 0)
		local server = Views.RaidServer(e.start)
		if server then tt:AddLine(L.RAIDS_TIP_SERVER:format(server), 0.8, 0.8, 0.8) end
		local need = ns.Groups.RoleText(e.roles, true)
		tt:AddLine(need ~= "" and L.GROUPS_TIP_NEED:format(need) or L.GROUPS_TIP_NEED_ANY, 1, 0.82, 0, true)
		tt:AddLine(L.RAIDS_TIP_SIZE:format(e.size, e.cap), 0.8, 0.8, 0.8)
		if e.min > 0 then tt:AddLine(L.GROUPS_TIP_MIN:format(e.min), 0.8, 0.8, 0.8) end
		if (e.minIlvl or 0) > 0 then tt:AddLine(L.GROUPS_TIP_MIN_ILVL:format(e.minIlvl), 0.8, 0.8, 0.8) end
		if e.note ~= "" then tt:AddLine(e.note, 0.8, 0.8, 0.8, true) end
		if e.open then tt:AddLine(L.RAIDS_LIST_NOTE, 0.6, 0.6, 0.6, true) end
		local save = not own and ns.Raids.SaveState(e)
		if save then tt:AddLine(L["RAIDS_SAVE_" .. save:upper() .. "_TIP"], 1, 0.6, 0.2, true) end
		local mine = not own and ns.Raids.MySignup(e)
		if mine then
			local text = SIGNUP_TEXT[mine.state]
			if mine.state == "signed" and mine.as then
				text = text .. " (" .. ns.Groups.RoleText({ [mine.as] = 1 }) .. ")"
			end
			if text then tt:AddLine(L.RAIDS_TIP_SIGNUP:format(text), 1, 0.82, 0, true) end
			local why = rawget(L, "RAIDS_TIP_" .. mine.state:upper())
			if why then tt:AddLine(why, 0.8, 0.8, 0.8, true) end
			local heard = SignupHeard(mine)
			if heard then tt:AddLine(heard, 0.6, 0.6, 0.6, true) end
		end
		if own then
			tt:AddLine(L.RAIDS_TIP_OPEN, 0.5, 0.83, 0.76)
		else
			tt:AddLine(L.RAIDS_TIP_CARD, 0.5, 0.83, 0.76)
			tt:AddLine(L.GROUPS_TIP_WHISPER, 0.5, 0.83, 0.76)
		end
	end
end

-- Рейд на доске: когда сбор, куда, кого ищем, у рейда руководства — звание автора; справа — запись,
-- сохранение или сколько до сбора. action: "signup" или "leave".
local function RaidRow(e, own)
	local level = (e.level and e.level > 0) and (", " .. e.level) or ""
	local lead = Views.RaidLead(e)
	local row = {
		key = e.key, e = e, own = own, raid = true,
		name = Views.Name(e.name, e.class) .. "  " .. GREY .. Codec.Plain(e.guild) .. level .. "|r"
			.. (lead and ("  " .. GOLD .. lead .. "|r") or ""),
		tip = RaidTip(e, own),
	}
	local levels = ns.Groups.Needs(e.title, e.min, e.minIlvl)
	levels = levels ~= "" and (GREY .. " (" .. levels .. ")|r") or ""
	local note = e.note ~= "" and (GREY .. " — " .. e.note .. "|r") or ""
	row.sub = Views.RaidTimes(e.start) .. "  " .. WHITE .. e.title .. "|r" .. levels .. note
	local need = Views.GroupRoles(e.roles, true)
	row.right = need ~= "" and need or (GREY .. L.GROUPS_NEED_ANY .. "|r")
	row.detail = e.size .. "/" .. e.cap
	local short, low = ns.Raids.Fits(e)
	local save = not own and ns.Raids.SaveState(e)
	local saveText = save == "in" and (GREEN .. L.RAIDS_SAVE_IN .. "|r")
		or save == "other" and (ORANGE .. L.RAIDS_SAVE_OTHER .. "|r") or nil
	local s = not own and ns.Raids.MySignup(e)
	-- Мест не было — когда место освободится, можно записаться снова.
	if s and s.state == "full" and e.size < e.cap then s = nil end
	local room = e.size < e.cap
	if own then
		local waiting = #ns.Raids.Signups(e.id, "pending")
		row.status = waiting > 0 and (ORANGE .. L.RAIDS_OWN_WAITING:format(waiting) .. "|r") or (GOLD .. L.RAIDS_YOURS .. "|r")
	elseif s and (s.state == "banned" or s.state == "full") then
		row.status = GREY .. SIGNUP_TEXT[s.state] .. "|r"
	elseif s and s.state == "declined" then
		-- Отклонённый может записаться снова, если его ещё пускают.
		row.status = ORANGE .. L.RAIDS_YOU_DECLINED .. "|r"
		if room and not short and not low then row.action, row.actionText = "signup", L.GROUPS_APPLY end
	elseif s then
		row.action, row.actionText = "leave", L.GROUPS_LEAVE
		local color = (s.state == "signed" or s.state == "sent") and GREEN or s.state == "pending" and GOLD or GREY
		row.status = color .. SIGNUP_TEXT[s.state] .. "|r"
	elseif short then
		row.status = ORANGE .. L.GROUPS_NEED_LEVEL:format(e.min) .. "|r"
	elseif low then
		row.status = ORANGE .. L.GROUPS_FROM_ILVL:format(e.minIlvl) .. "|r"
	elseif not room then
		row.status = GREY .. L.GROUPS_NO_ROOM_ROW .. "|r"
	else
		row.action, row.actionText = "signup", L.GROUPS_APPLY
		row.status = saveText or (GREY .. Views.RaidIn(e.start) .. "|r")
	end
	return row
end

-- Состав чужого рейда e, если автор открыл его и я принят, иначе nil: { header, status, people }. people —
-- { who, class, name, as, tip }, первым — сам автор (as у него нет); status — ждём, автора нет или когда
-- состав получен.
function Views.RaidList(e)
	local list = ns.Raids.Roster(e.key)
	if not list then return nil end
	local out = {}
	local function Add(name, class, as, mark)
		out[#out + 1] = {
			who = name, class = class, as = as,
			name = Views.Name(name, class) .. (mark and ("  " .. GREY .. mark .. "|r") or ""),
			tip = function(tt)
				tt:AddLine(Views.Name(name, class))
				if class and L.CLASS[class] then tt:AddLine(L.CLASS[class], 0.8, 0.8, 0.8) end
				if as then tt:AddLine(L.RAIDS_TIP_AS:format(ns.Groups.RoleText({ [as] = 1 })), 0.25, 1, 0.25, true) end
				tt:AddLine(L.GROUPS_TIP_INSPECT, 0.5, 0.83, 0.76)
				tt:AddLine(L.GROUPS_TIP_WHISPER, 0.5, 0.83, 0.76)
			end,
		}
	end
	if list.people then
		Add(e.name, e.class, nil, L.RAIDS_LIST_LEADER)
		for _, p in ipairs(list.people) do
			Add(p.name, p.class, p.as, U.Key(p.name) == ns.myKey and L.RAIDS_LIST_YOU or nil)
		end
	end
	local at = list.at and L.RAIDS_LIST_AT:format(Views.Ago(ns.ServerTime() - list.at)) or nil
	local status = at
	-- Прежний состав на экране: новый спрашивается фоном.
	if list.why == "offline" then
		status = L.RAIDS_LIST_OFFLINE .. (at and (" " .. at) or "")
	elseif not at then
		status = list.why == "silent" and L.RAIDS_LIST_SILENT or L.RAIDS_LIST_WAIT
	end
	return { header = L.RAIDS_ROSTER_HEADER:format(list.people and #out or e.size, e.cap), status = status, people = out }
end

-- Чужой рейд key в панели подробностей (RaidsPane) или nil — его нет. { e, title, when, author, size,
-- need, req, save, note, open, signup, why, heard, list, action, actionText, status }: author — имя цветом класса,
-- гильдия и уровень; req — требования уровня (оранжевым — до чего не дотягиваю); signup, why и heard — моя
-- запись, что она значит и когда автор отвечал; open — предупреждение, что состав видят принятые, list —
-- сам состав, если он виден мне (Views.RaidList); action и actionText — как у строки доски (Pane.Act),
-- status — почему записаться нельзя.
function Views.RaidCard(key)
	local e = ns.Raids.Get(key)
	if not e then return nil end
	local row = RaidRow(e, false)
	local card = { e = e, title = e.title, action = row.action, actionText = row.actionText }
	card.when = Views.RaidTimes(e.start) .. GREY .. ", " .. Views.RaidIn(e.start) .. "|r"
	local who = Codec.Plain(e.guild)
	if e.level and e.level > 0 then who = who .. ", " .. L.TIP_LEVEL:format(e.level) end
	card.author = L.RAIDS_CARD_AUTHOR:format(Views.Name(e.name, e.class)) .. "  " .. GREY .. who .. "|r"
	card.size = L.RAIDS_TIP_SIZE:format(e.size, e.cap)
	local need = Views.GroupRoles(e.roles, true)
	card.need = need ~= "" and (L.RAIDS_CARD_NEED .. " " .. need) or (GREY .. L.GROUPS_TIP_NEED_ANY .. "|r")
	local short, low = ns.Raids.Fits(e)
	local req = {}
	if e.min > 0 then req[#req + 1] = (short and ORANGE or "") .. L.GROUPS_TIP_MIN:format(e.min) .. (short and "|r" or "") end
	if (e.minIlvl or 0) > 0 then
		req[#req + 1] = (low and ORANGE or "") .. L.GROUPS_TIP_MIN_ILVL:format(e.minIlvl) .. (low and "|r" or "")
	end
	card.req = #req > 0 and table.concat(req, ", ") or (GREY .. L.RAIDS_CARD_ANY_LEVEL .. "|r")
	local save = ns.Raids.SaveState(e)
	if save then card.save = (save == "in" and GREEN or ORANGE) .. L["RAIDS_SAVE_" .. save:upper() .. "_TIP"] .. "|r" end
	card.note = e.note
	local mine = ns.Raids.MySignup(e)
	if mine and SIGNUP_TEXT[mine.state] then
		local text = SIGNUP_TEXT[mine.state]
		if mine.state == "signed" and mine.as then text = text .. " (" .. ns.Groups.RoleText({ [mine.as] = 1 }) .. ")" end
		card.signup = L.RAIDS_TIP_SIGNUP:format(text)
		card.why = rawget(L, "RAIDS_TIP_" .. mine.state:upper())
		card.heard = SignupHeard(mine)
	end
	card.list = Views.RaidList(e)
	-- Записываясь, игрок знает, кто увидит его имя.
	if e.open and not card.list then card.open = L.RAIDS_LIST_NOTE end
	-- Почему записаться нельзя — если своей записи нет: иначе о ней уже сказано.
	if not row.action and not card.signup then card.status = row.status end
	return card
end

-- Мой рейд id в панели (RaidsPane): ждущие решения, состав, кому закрыта запись и прошлый состав
-- подряд. Записи: { header, call, any, tip } — заголовок раздела, call — "signups" или "past" (кнопка
-- «Позвать»), any — есть кого звать; { none = текст } — раздел пуст; игрок — { key, who, class, guild,
-- level, kind, roles, as, party, presence, name, info, tip }: who — имя для шёпота, kind — "pending"
-- (кнопки «принять ролью» по roles, «отклонить», «закрыть запись»), "accepted" («сменить роль» со
-- значком роли as, «убрать», «закрыть запись»), "banned" («вернуть запись») или "past"; roles — роли,
-- которые отметил сам игрок, as — роль в составе; party и presence — в группе ли и в игре ли (для
-- «Пригласить в группу» в меню правого щелчка); info — вторая строка (гильдия, ilvl, в игре ли).
function Views.RaidViewRows(id)
	local out = {}
	local raid = ns.Raids.MyRaid(id)
	if not raid then return out end
	local function Mark(m)
		if m.party then return GREEN .. L.RAIDS_PAST_PARTY .. "|r" end
		if m.presence == "online" then return L.RAIDS_PAST_ONLINE end
		if m.presence == "offline" then return GREY .. L.RAIDS_PAST_OFFLINE .. "|r" end
		return ""
	end
	local function Any(list)
		for _, m in ipairs(list) do
			if not m.party and m.presence ~= "offline" then return true end
		end
		return false
	end
	local function Tip(m)
		return function(tt)
			tt:AddLine(Views.Name(m.name, m.class))
			local line = Codec.Plain(m.guild or "")
			if m.level and m.level > 0 then line = (line ~= "" and (line .. ", ") or "") .. L.TIP_LEVEL:format(m.level) end
			if m.class and L.CLASS[m.class] then line = (line ~= "" and (line .. ", ") or "") .. L.CLASS[m.class] end
			if line ~= "" then tt:AddLine(line, 0.8, 0.8, 0.8) end
			if (m.ilvl or 0) > 0 then tt:AddLine(L.GROUPS_TIP_ILVL:format(m.ilvl), 0.8, 0.8, 0.8) end
			if m.roles then tt:AddLine(L.GROUPS_TIP_ROLES:format(ns.Groups.RoleText(m.roles)), 1, 0.82, 0, true) end
			if m.as then tt:AddLine(L.RAIDS_TIP_AS:format(ns.Groups.RoleText({ [m.as] = 1 })), 0.25, 1, 0.25, true) end
			tt:AddLine(L.GROUPS_TIP_INSPECT, 0.5, 0.83, 0.76)
			tt:AddLine(L.GROUPS_TIP_WHISPER, 0.5, 0.83, 0.76)
			tt:AddLine(L.GROUPS_TIP_MENU, 0.5, 0.83, 0.76)
		end
	end
	local function Player(s, kind)
		local info = {}
		local mark = Mark(s)
		if mark ~= "" then info[#info + 1] = mark end
		if s.guild and s.guild ~= "" then info[#info + 1] = GREY .. Codec.Plain(s.guild) .. "|r" end
		if s.level and s.level > 0 then info[#info + 1] = GREY .. L.TIP_LEVEL:format(s.level) .. "|r" end
		if (s.ilvl or 0) > 0 then info[#info + 1] = GREY .. L.GROUPS_ILVL:format(s.ilvl) .. "|r" end
		local roles = {}
		for _, r in ipairs(ns.Groups.ROLES) do
			if (s.roles[r] or 0) > 0 then roles[#roles + 1] = r end
		end
		-- Роль принятого — на кнопке «Сменить роль» справа.
		local icons = kind == "accepted" and "" or Views.GroupRoles(s.roles)
		return {
			key = s.key, who = s.name, class = s.class, guild = s.guild, level = s.level, kind = kind, roles = roles,
			as = s.as, party = s.party, presence = s.presence,
			name = Views.Name(s.name, s.class) .. (icons ~= "" and (" " .. icons) or ""),
			info = table.concat(info, GREY .. ", |r"), tip = Tip(s),
		}
	end
	local pending = ns.Raids.Signups(id, "pending")
	out[#out + 1] = { header = L.RAIDS_PENDING_HEADER:format(#pending), tip = L.RAIDS_PENDING_TIP }
	if #pending == 0 then out[#out + 1] = { none = L.RAIDS_PENDING_NONE } end
	for _, s in ipairs(pending) do out[#out + 1] = Player(s, "pending") end
	local accepted = ns.Raids.Signups(id, "accepted")
	out[#out + 1] = {
		header = L.RAIDS_ROSTER_HEADER:format(ns.Raids.Size(id), raid.cap), call = #accepted > 0 and "signups" or nil,
		any = Any(accepted), tip = raid.open and L.RAIDS_ROSTER_TIP_OPEN or L.RAIDS_ROSTER_TIP_CLOSED,
	}
	if #accepted == 0 then out[#out + 1] = { none = L.RAIDS_ROSTER_NONE } end
	for _, s in ipairs(accepted) do out[#out + 1] = Player(s, "accepted") end
	local banned = ns.Raids.Banned(id)
	if #banned > 0 then
		out[#out + 1] = { header = L.RAIDS_BANNED_HEADER:format(#banned) }
		for _, b in ipairs(banned) do
			out[#out + 1] = { key = b.key, who = b.name, class = b.class, kind = "banned", name = Views.Name(b.name, b.class), tip = Tip(b) }
		end
	end
	local past, place = ns.Raids.PastRoster(id)
	out[#out + 1] = {
		header = L.RAIDS_PAST:format(place or raid.title) .. (#past > 0 and (" (" .. #past .. ")") or ""),
		call = #past > 0 and "past" or nil, any = Any(past), tip = L.RAIDS_PAST_TIP,
	}
	if #past == 0 then out[#out + 1] = { none = L.RAIDS_PAST_NONE } end
	for _, m in ipairs(past) do
		out[#out + 1] = {
			key = m.key, who = m.name, class = m.class, kind = "past", party = m.party, presence = m.presence,
			name = Views.Name(m.name, m.class), info = Mark(m), tip = Tip(m),
		}
	end
	return out
end

-- Мои рейды в том же виде, в каком их видят остальные.
local function OwnRaids()
	local _, class = UnitClass("player")
	local out = {}
	for _, raid in ipairs(ns.Raids.Mine()) do
		out[#out + 1] = {
			key = ns.Raids.Key(ns.myKey, raid.id), author = ns.myKey, name = U.Display(ns.me),
			guild = raid.guild or ns.MyGuild() or "", class = class, level = UnitLevel("player") or 0, id = raid.id,
			start = raid.start, title = raid.title, note = raid.note, roles = ns.Raids.Left(raid.id),
			size = ns.Raids.Size(raid.id), cap = raid.cap, min = raid.min, minIlvl = raid.minIlvl, lock = raid.lock,
			open = raid.open, role = ns.MyTrust() or "member",
		}
	end
	return out
end

-- Строки доски: { header = текст } перед разделом и записи GroupRow и RaidRow. kind — только этот
-- вид мест (nil — все; расписание рейдов — при nil и «Рейды»), only — фильтры групп (Groups.Only).
-- Второе значение — сколько объявлений и рейдов всего, без учёта фильтров.
function Views.GroupRows(kind, only)
	local groups, players = ns.Groups.List(kind, only)
	local own = OwnEntry()
	local rows = {}
	local function Section(list, mode, title)
		local mine = own and own.mode == mode and (not kind or own.kind == kind) and own or nil
		local n = #list + (mine and 1 or 0)
		if n == 0 then return end
		rows[#rows + 1] = { header = title:format(n) }
		if mine then rows[#rows + 1] = GroupRow(mine, true) end
		for _, e in ipairs(list) do rows[#rows + 1] = GroupRow(e, false) end
	end
	Section(groups, "G", L.GROUPS_SECTION_GROUPS)
	Section(players, "P", L.GROUPS_SECTION_PLAYERS)
	-- Расписание — после тех, кто собирается сейчас: оно на дни вперёд.
	if not kind or kind == "R" then
		local raids, mine = ns.Raids.List(only), OwnRaids()
		local n = #raids + #mine
		if n > 0 then
			rows[#rows + 1] = { header = L.RAIDS_SECTION:format(n) }
			for _, e in ipairs(mine) do rows[#rows + 1] = RaidRow(e, true) end
			for _, e in ipairs(raids) do rows[#rows + 1] = RaidRow(e, false) end
		end
	end
	return rows, ns.Groups.Count() + ns.Raids.Count()
end

-- Заявки ко мне по разделам Views.APPLICANT_SECTIONS: сначала новые (их число горит кружком у
-- миникарты), затем записанные, которых можно звать, затем позванные и уже вошедшие в группу; в
-- разделе — как пришли. Запись: { key, who, name, sub, tip, state, section }; who — имя для шёпота,
-- name — с цветом класса, state — "new" (заявка), "signed" (записан, можно звать), "invited"
-- (позван) или "party" (уже в группе), section — "new", "signed" или "called". Второе значение —
-- { [раздел] = сколько в нём строк }.
Views.APPLICANT_SECTIONS = { "new", "signed", "called" }

function Views.GroupApplicants()
	local out, counts, by = {}, {}, {}
	for _, section in ipairs(Views.APPLICANT_SECTIONS) do by[section] = {} end
	local function Add(a)
		local who = Codec.Plain(a.guild or "")
		if a.level and a.level > 0 then who = who .. ", " .. a.level end
		if (a.ilvl or 0) > 0 then who = who .. ", " .. L.GROUPS_ILVL:format(a.ilvl) end
		local roles = Views.GroupRoles(a.roles)
		local state = a.state
		if state ~= "new" and a.party then state = "party" end
		local section = (state == "new" or state == "signed") and state or "called"
		local into = by[section]
		into[#into + 1] = {
			key = a.key, who = a.name, a = a, name = Views.Name(a.name, a.class), state = state, section = section,
			sub = (roles ~= "" and (roles .. " ") or "") .. GREY .. who .. "|r",
			tip = function(tt)
				tt:AddLine(Views.Name(a.name, a.class))
				local line = Codec.Plain(a.guild or "")
				if a.level and a.level > 0 then line = line .. ", " .. L.TIP_LEVEL:format(a.level) end
				if a.class and L.CLASS[a.class] then line = line .. ", " .. L.CLASS[a.class] end
				tt:AddLine(line, 0.8, 0.8, 0.8)
				if (a.ilvl or 0) > 0 then tt:AddLine(L.GROUPS_TIP_ILVL:format(a.ilvl), 0.8, 0.8, 0.8) end
				tt:AddLine(L.GROUPS_TIP_ROLES:format(ns.Groups.RoleText(a.roles)), 1, 0.82, 0, true)
				if a.note and a.note ~= "" then tt:AddLine(a.note, 0.8, 0.8, 0.8, true) end
				tt:AddLine(L.GROUPS_TIP_CLAIM, 0.6, 0.6, 0.6, true)
				tt:AddLine(L.GROUPS_TIP_INSPECT, 0.5, 0.83, 0.76)
				tt:AddLine(L.GROUPS_TIP_WHISPER, 0.5, 0.83, 0.76)
				tt:AddLine(L.GROUPS_TIP_MENU, 0.5, 0.83, 0.76)
			end,
		}
	end
	for _, a in ipairs(ns.Groups.Applicants()) do Add(a) end
	for _, section in ipairs(Views.APPLICANT_SECTIONS) do
		counts[section] = #by[section]
		for _, it in ipairs(by[section]) do out[#out + 1] = it end
	end
	return out, counts
end

-- Осмотр снаряжения (InspectPane): строка под именем — гильдия, уровень и класс.
function Views.InspectInfo(guild, level, class)
	local parts = {}
	if guild and guild ~= "" then parts[#parts + 1] = Codec.Plain(guild) end
	if level and level > 0 then parts[#parts + 1] = L.TIP_LEVEL:format(level) end
	if class and L.CLASS[class] then parts[#parts + 1] = L.CLASS[class] end
	return table.concat(parts, ", ")
end

-- Что сказать под уровнем предметов: состояние просьбы (Inspect.Get).
function Views.InspectStatus(st)
	local state = st.state
	if state == "self" then return L.INSPECT_SELF end
	if state == "wait" then return L.INSPECT_WAIT end
	if state == "ok" then return L.INSPECT_GOT:format(Views.Ago(ns.Now() - (st.at or ns.Now()))) end
	local why
	if state == "nocert" then
		why = ns.Security.NotReadyReason()
	elseif state then
		why = rawget(L, "INSPECT_" .. state:upper()) or L.INSPECT_SILENT
	end
	if why and st.gear and st.at then why = why .. " " .. L.INSPECT_OLD:format(Views.Ago(ns.Now() - st.at)) end
	return why or ""
end

-- «Кого ещё ищем» одной строкой: значок и число каждой роли, нули тоже — как было в счётчиках.
function Views.GroupNeed(roles)
	local out = {}
	for _, k in ipairs(ns.Groups.ROLES) do
		out[#out + 1] = Views.RoleIcon(k) .. " " .. WHITE .. (type(roles) == "table" and roles[k] or 0) .. "|r"
	end
	return L.GROUPS_NEED_LINE:format(table.concat(out, "   "))
end

-- Ключ для поиска по названию: нижний регистр с кириллицей, «ё» как «е» (в названиях игры
-- пишут «Черной горы», игрок может набрать «чёрной») и без пробелов и знаков ASCII — остаются
-- латинские буквы, цифры и все старшие байты (кириллица в UTF-8). «Зул'Фаррак» → «зулфаррак».
local function SearchKey(s)
	s = U.Fold(s):gsub("\209\145", "\208\181")
	return (s:gsub("[^%w\128-\255]", ""))
end

-- Список занятий игры для «Из списка»: { header = текст } перед разделом и { activity, name,
-- right } — занятия, у которых каждое слово запроса — подстрока ключа названия (SearchKey,
-- без шаблонов). Слова делятся по пробелам и приводятся к тому же ключу, порядок слов не
-- важен, так что «глубинычернойгоры» и «горы глубины» находят «Глубины Черной горы». Слова из
-- одних знаков отбрасываются; без слов — весь список. Второе значение — сколько занятий в
-- списке без учёта запроса (0 — игра списка не даёт).
function Views.GroupPicks(query)
	local catalog = ns.Groups.Catalog()
	if not catalog then return {}, 0 end
	local words = {}
	for word in tostring(query or ""):gmatch("%S+") do
		word = SearchKey(word)
		if word ~= "" then words[#words + 1] = word end
	end
	local out, kind = {}, nil
	for _, a in ipairs(catalog) do
		local fit = true
		if #words > 0 then
			local name = SearchKey(a.name)
			for _, word in ipairs(words) do
				if not name:find(word, 1, true) then
					fit = false
					break
				end
			end
		end
		if fit then
			if a.kind ~= kind then
				kind = a.kind
				out[#out + 1] = { header = GOLD .. L["GROUPS_KIND_" .. kind] .. "|r" }
			end
			local parts = {}
			local levels = ns.Groups.LevelRange(a.lo, a.hi)
			if levels ~= "" then parts[#parts + 1] = levels end
			if a.cap > 1 then parts[#parts + 1] = L.GROUPS_PICK_CAP:format(a.cap) end
			out[#out + 1] = { activity = a, name = a.name, right = table.concat(parts, ", ") }
		end
	end
	return out, #catalog
end

---------------------------------------------------------------------------
-- Мастера (CraftersPane.lua): строки каталога, поиск, карточка мастера и своё ремесло
---------------------------------------------------------------------------
local CRAFT_RANK = { own = 0, online = 1, recent = 2, offline = 3, away = 3 }
-- Значок перед именем мастера: в игре, был недавно, не в игре (или неизвестно).
local CRAFT_DOT = { own = ICON_ON, online = ICON_ON, recent = ICON_AWAY }
local CRAFT_TIP = {
	online = { "CRAFT_TIP_ONLINE", 0.25, 1, 0.25 }, recent = { "CRAFT_TIP_RECENT", 1, 0.82, 0 },
	offline = { "CRAFT_TIP_OFFLINE", 0.6, 0.6, 0.6 }, away = { "CRAFT_TIP_AWAY", 0.6, 0.6, 0.6 },
}

function Views.CraftDot(presence)
	return CRAFT_DOT[presence] or ICON_OFF
end
local recipeKeys = {} -- [номер рецепта] = SearchKey(название) на сессию

function Views.CraftIcon(id, size)
	local icon = ns.Crafters.ICONS[id] or "Interface\\Icons\\INV_Misc_QuestionMark"
	return ("|T%s:%d|t"):format(icon, size or 14)
end

-- Почему не получилось разместить карточку или запросить список.
function Views.CraftWhy(why, arg)
	if why == "nocert" then return ns.Security.NotReadyReason() end
	if why == "wait" and arg then return L.CRAFT_WHY_WAIT:format(arg) end
	return rawget(L, "CRAFT_WHY_" .. tostring(why):upper()) or L.CRAFT_WHY_FAILED
end

-- Слова запроса (SearchKey). nil — во всём запросе меньше трёх знаков: такой поиск не идёт.
function Views.CraftWords(query)
	local words, size = {}, 0
	for word in tostring(query or ""):gmatch("%S+") do
		word = SearchKey(word)
		if word ~= "" then
			words[#words + 1] = word
			size = size + select(2, word:gsub("[^\128-\191]", ""))
		end
	end
	if size < 3 then return nil end
	return words
end

local function Fits(text, words)
	for _, word in ipairs(words) do
		if not text:find(word, 1, true) then return false end
	end
	return true
end

-- Ключ названия рецепта для поиска или nil: игра ещё не назвала рецепт.
local function RecipeKey(id)
	local k = recipeKeys[id]
	if k then return k end
	local name = ns.Crafters.RecipeName(id)
	if not name then return nil end
	k = SearchKey(name)
	recipeKeys[id] = k
	return k
end

function Views.RecipeName(id)
	return ns.Crafters.RecipeName(id) or L.CRAFT_RECIPE_UNKNOWN:format(id)
end

local function CraftProf(card, prof)
	for _, p in ipairs(card.profs) do
		if p.id == prof then return p end
	end
end

-- Диапазон требуемого уровня предмета из полей «от» и «до», как на аукционе: { min, max }
-- (одна граница может быть nil) или nil — оба поля пустые. Перепутанные границы меняются местами.
function Views.CraftLevels(lo, hi)
	lo, hi = tonumber(lo), tonumber(hi)
	lo, hi = lo and math.floor(lo), hi and math.floor(hi)
	if not lo and not hi then return nil end
	if lo and hi and lo > hi then lo, hi = hi, lo end
	return { min = lo, max = hi }
end

-- Пометка над списком рецептов карточки, пока действует фильтр уровня: «Только предметы уровня
-- 8—10» («от 8», «до 10», «8»). nil — фильтра нет.
function Views.CraftLevelNote(levels)
	if not levels then return nil end
	local lo, hi = levels.min, levels.max
	local range
	if lo and hi then
		range = lo == hi and tostring(lo) or (lo .. "—" .. hi)
	elseif lo then
		range = L.CRAFT_LEVEL_FROM .. " " .. lo
	else
		range = L.CRAFT_LEVEL_TO .. " " .. hi
	end
	return GOLD .. L.CRAFT_LEVEL_NOTE:format(range) .. "|r"
end

-- Предмет рецепта в диапазоне уровней. Рецепт без предмета (зачарование) и предмет, который
-- игра ещё догружает, в диапазон не попадают.
local function InLevels(id, levels)
	if not levels then return true end
	local level = ns.Crafters.RecipeLevel(id)
	if type(level) ~= "number" then return false end
	return (not levels.min or level >= levels.min) and (not levels.max or level <= levels.max)
end

-- Витрина мастера: { id, prof } по порядку профессий карточки, только профессия prof (nil — все).
function Views.CraftShowcase(card, prof)
	local out = {}
	for _, p in ipairs(card.profs) do
		if not prof or p.id == prof then
			for _, id in ipairs(p.show or {}) do out[#out + 1] = { id = id, prof = p.id } end
		end
	end
	return out
end

-- Рецепт подходит под запрос words (nil — любое название) и диапазон уровней levels. Персональные
-- скрыты, пока не включён Crafters.ShowBound; рецепт с витрины (pinned) мастер выставил сам.
local function CraftHit(id, words, levels, all, pinned)
	local key = words and RecipeKey(id)
	return (not words or key ~= nil and Fits(key, words)) and InLevels(id, levels)
		and (all or pinned or not ns.Crafters.RecipeBound(id))
end

-- Рецепты мастера, подходящие под запрос и уровни (CraftHit): до трёх названий и сколько всего.
-- Витрина — первой, её рецепты ищутся и без загруженного списка.
local function CraftHits(card, prof, words, levels)
	local found, n = {}, 0
	local all = ns.Crafters.ShowBound()
	for _, p in ipairs(card.profs) do
		if not prof or p.id == prof then
			local pinned = {}
			for _, id in ipairs(p.show or {}) do
				pinned[id] = true
				if CraftHit(id, words, levels, all, true) then
					n = n + 1
					if #found < 3 then found[#found + 1] = Codec.Plain(Views.RecipeName(id)) end
				end
			end
			for _, id in ipairs(ns.Crafters.Recipes(card.key, p.id) or {}) do
				if not pinned[id] and CraftHit(id, words, levels, all) then
					n = n + 1
					if #found < 3 then found[#found + 1] = Codec.Plain(Views.RecipeName(id)) end
				end
			end
		end
	end
	return found, n
end

local function CraftTip(card, presence)
	return function(tt)
		tt:AddLine(Views.Name(card.name, card.class))
		local state = not card.own and CRAFT_TIP[presence]
		if state then tt:AddLine(L[state[1]], state[2], state[3], state[4]) end
		local who = Codec.Plain(card.guild)
		if card.level and card.level > 0 then who = who .. ", " .. L.TIP_LEVEL:format(card.level) end
		if card.class and L.CLASS[card.class] then who = who .. ", " .. L.CLASS[card.class] end
		tt:AddLine(who, 0.8, 0.8, 0.8)
		tt:AddLine(" ")
		for _, p in ipairs(card.profs) do Views.CraftProfTip(tt, p, true) end
		local show = {}
		for i, s in ipairs(Views.CraftShowcase(card)) do show[i] = Codec.Plain(Views.RecipeName(s.id)) end
		if #show > 0 then tt:AddLine(L.CRAFT_SHOW_LINE:format(table.concat(show, ", ")), 1, 0.82, 0, true) end
		if card.note ~= "" then tt:AddLine(Codec.Plain(card.note), 0.8, 0.8, 0.8, true) end
		if not card.own then tt:AddLine(L.CRAFT_TIP_AGE:format(Views.Ago(ns.ServerTime() - card.at)), 0.6, 0.6, 0.6) end
		tt:AddLine(card.own and L.CRAFT_TIP_OPEN_OWN or L.CRAFT_TIP_OPEN, 0.5, 0.83, 0.76, true)
		tt:AddLine(L.CRAFT_TIP_LINK, 0.5, 0.83, 0.76, true)
		if not card.own then tt:AddLine(L.TIP_MENU, 0.5, 0.83, 0.76) end
	end
end

-- Профессия p в строке каталога и на её кнопке в карточке: самая узкая специализация («Мастер
-- клинков», значок рядом — профессии), без неё — название профессии.
function Views.CraftTitle(p)
	local top = ns.Crafters.SpecTop(p)
	return top and ns.Crafters.SpecName(top) or ns.Crafters.ProfName(p.id)
end

-- Все специализации профессии p через запятую («Оружейник, Мастер клинков») или nil.
function Views.CraftSpecs(p)
	if not p.specs then return nil end
	local names = {}
	for i, id in ipairs(p.specs) do names[i] = ns.Crafters.SpecName(id) end
	return table.concat(names, ", ")
end

-- Строки подсказки о профессии p: навык и рецепты, под ними — специализации.
function Views.CraftProfTip(tt, p, icon)
	tt:AddLine((icon and (Views.CraftIcon(p.id) .. " ") or "") .. L.CRAFT_TIP_PROF:format(ns.Crafters.ProfName(p.id), p.skill, p.max, p.n), 1, 1, 1)
	local specs = Views.CraftSpecs(p)
	if specs then tt:AddLine(L.CRAFT_TIP_SPEC:format(specs), 1, 0.82, 0, true) end
end

-- Навык профессии «1/75»; предела может не быть.
function Views.CraftSkill(p)
	if p.max and p.max > 0 then return L.CRAFT_SKILL:format(p.skill, p.max) end
	return tostring(p.skill)
end

-- «3 рецепта».
function Views.CraftCount(n)
	return n .. " " .. U.Plural(n, L.CRAFT_RECIPES_1, L.CRAFT_RECIPES_2, L.CRAFT_RECIPES_5)
end

-- Одна строка каталога. action "whisper" — мастер в игре или был недавно; иначе status — давность.
-- show — его витрина (Views.CraftShowcase): ряд значков под строкой профессий.
-- Профессии названы словами: «Алхимия 1/75, 3 рецепта», со специализацией — она вместо названия
-- («Мастер клинков 300/300», значок — кузнечного дела). Число рецептов — только когда профессия
-- одна (или выбран фильтр): с несколькими строка не уместилась бы, оно есть в подсказке.
local function CraftRow(card, prof, presence, found, more)
	local level = (card.level and card.level > 0) and (", " .. card.level) or ""
	local row = {
		key = card.key, card = card, own = card.own, presence = presence, rank = CRAFT_RANK[presence] or 3,
		name = Views.CraftDot(presence) .. " " .. Views.Name(card.name, card.class) .. "  " .. GREY .. Codec.Plain(card.guild) .. level .. "|r",
		tip = CraftTip(card, presence), skill = 0, show = Views.CraftShowcase(card, prof),
		-- Для меню правого щелчка (ChatPane.OpenPersonMenu); в группу — только тех, кто в игре.
		person = not card.own and { name = card.name, class = card.class, guild = card.guild, online = presence == "online" } or nil,
	}
	local shown = {}
	for _, p in ipairs(card.profs) do
		if not prof or p.id == prof then
			shown[#shown + 1] = p
			row.skill = math.max(row.skill, p.skill)
		end
	end
	local skills = {}
	for _, p in ipairs(shown) do
		local text = Views.CraftIcon(p.id) .. " " .. WHITE .. Views.CraftTitle(p) .. " " .. Views.CraftSkill(p) .. "|r"
		if #shown == 1 then text = text .. GREY .. ", " .. Views.CraftCount(p.n) .. "|r" end
		skills[#skills + 1] = text
	end
	if found and #found > 0 then
		local names = table.concat(found, ", ")
		if more > #found then names = names .. " " .. L.CRAFT_MORE:format(more - #found) end
		row.sub = GOLD .. names .. "|r"
	else
		row.sub = table.concat(skills, "  ") .. (card.note ~= "" and (GREY .. " — " .. Codec.Plain(card.note) .. "|r") or "")
	end
	if card.own then
		row.status = GOLD .. L.CRAFT_YOU .. "|r"
	elseif presence == "online" or presence == "recent" then
		row.action, row.actionText = "whisper", L.CRAFT_WHISPER
	else
		row.status = GREY .. Views.Ago(ns.ServerTime() - card.at) .. "|r"
	end
	return row
end

-- Строки каталога: prof — только эта профессия (nil — все), query — поиск, levels — диапазон
-- уровней предметов (Views.CraftLevels). Второе значение — сколько мастеров всего, третье при
-- поиске или уровнях — { loaded, of }: у скольких из подходящих по профессии загружены списки
-- рецептов.
function Views.CraftRows(prof, query, levels)
	local Crafters = ns.Crafters
	local words = Views.CraftWords(query)
	local searching = words ~= nil or levels ~= nil
	local cards = Crafters.Cards()
	local own = Crafters.Own()
	if own then table.insert(cards, 1, own) end
	local sets = {} -- [ключ гильдии] = { [ключ игрока] = true } по списку Online или false — списка нет
	local function Listed(card)
		local gk = U.GuildKey(card.guild)
		if sets[gk] == nil then
			local list = ns.Online.Get(card.guild)
			sets[gk] = false
			if list and list.at then
				local set = {}
				for _, p in ipairs(list.people or {}) do
					local k = U.Key(p.name)
					if k then set[k] = true end
				end
				sets[gk] = set
			end
		end
		if not sets[gk] then return nil end
		return sets[gk][card.key] == true
	end
	local out, loaded, of = {}, 0, 0
	for _, card in ipairs(cards) do
		if not prof or CraftProf(card, prof) then
			local fit, found, more = true, nil, 0
			if searching then
				of = of + 1
				if card.own or Crafters.HasList(card.key, prof) then loaded = loaded + 1 end
				local named = true -- имя, гильдия, профессии, специализации или примечание подходят под слова
				if words then
					local names = {}
					for _, p in ipairs(card.profs) do
						names[#names + 1] = Crafters.ProfName(p.id)
						for _, id in ipairs(p.specs or {}) do names[#names + 1] = Crafters.SpecName(id) end
					end
					named = Fits(SearchKey(card.name .. card.guild .. card.note .. table.concat(names)), words)
				end
				-- Уровень — только по рецептам: нужен хотя бы один рецепт в диапазоне, а если мастер
				-- не подошёл под слова, его название должно подходить под них.
				if levels or not named then
					found, more = CraftHits(card, prof, not named and words or nil, levels)
					fit = more > 0
				end
			end
			if fit then
				local presence = card.own and "own" or Crafters.Presence(card, Listed(card))
				out[#out + 1] = CraftRow(card, prof, presence, found, more)
			end
		end
	end
	table.sort(out, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.skill ~= b.skill then return a.skill > b.skill end
		return a.card.name < b.card.name
	end)
	return out, #cards, searching and { loaded = loaded, of = of } or nil
end

-- Профессии для фильтра по порядку Crafters.PROFS: все, что есть в игре, и те, что пришли
-- в карточках из других клиентов. Второе значение — { [номер] = true } у тех, где мастера есть
-- (в каталоге или своя размещённая карточка).
function Views.CraftProfs()
	local seen, has, out = {}, {}, {}
	for _, id in ipairs(ns.Crafters.GameProfs()) do
		seen[id] = true
		out[#out + 1] = id
	end
	local cards = ns.Crafters.Cards()
	local own = ns.Crafters.Own()
	if own then cards[#cards + 1] = own end
	for _, card in ipairs(cards) do
		for _, p in ipairs(card.profs) do
			has[p.id] = true
			if not seen[p.id] then
				seen[p.id] = true
				out[#out + 1] = p.id
			end
		end
	end
	table.sort(out, function(a, b) return ns.Crafters.ProfOrder(a) < ns.Crafters.ProfOrder(b) end)
	return out, has
end

-- Карточка мастера для правой панели или nil: { name, line, note, profs, whisper, own, posted }.
-- Своя — карточка, как её видят остальные, и до размещения (черновик, posted = false); шептать
-- себе и спрашивать свой список незачем.
function Views.CraftCard(key)
	local own = key ~= nil and key == ns.myKey
	local card
	if own then card = ns.Crafters.Own(true) else card = ns.Crafters.Get(key) end
	if not card or not own and not U.IsMemberGuild(card.guild) then return nil end
	local presence = not own and ns.Crafters.Presence(card)
	local line = Codec.Plain(card.guild)
	if card.level and card.level > 0 then line = line .. ", " .. card.level end
	if own then
		line = line .. ", " .. (card.posted and (GOLD .. L.CRAFT_YOU) or (ORANGE .. L.CRAFT_DRAFT)) .. "|r"
	elseif presence == "online" then
		line = line .. ", " .. GREEN .. L.CRAFT_ONLINE .. "|r"
	elseif presence == "recent" then
		line = line .. ", " .. GOLD .. L.CRAFT_RECENT .. "|r"
	else
		line = line .. ", " .. Views.Ago(ns.ServerTime() - card.at)
	end
	return {
		key = key, who = card.name, name = Views.CraftDot(own and "own" or presence) .. " " .. Views.Name(card.name, card.class), line = line,
		note = card.note ~= "" and Codec.Plain(card.note) or nil, profs = card.profs,
		whisper = presence == "online" or presence == "recent", own = own, card = card,
		posted = not own or card.posted,
	}
end

-- Слова поиска в списке рецептов карточки: с первого знака (общий поиск — от трёх), без учёта
-- регистра, «ё», пробелов и знаков. nil — поля нет или оно пустое.
local function RecipeFilter(text)
	local words = {}
	for word in tostring(text or ""):gmatch("%S+") do
		word = SearchKey(word)
		if word ~= "" then words[#words + 1] = word end
	end
	return #words > 0 and words or nil
end

-- Список рецептов одной профессии: { id, name, hit, known, show }. Витрина мастера (show — её
-- порядок) — первой, затем подходящие под общий поиск query, без названия — в конце. Пока списка
-- нет, видна одна витрина. only — поиск в самой карточке: остаются только рецепты, чьё название
-- подходит (ещё не названные игрой не подходят). levels — только предметы этих уровней
-- (Views.CraftLevels). Рецепты персональных при поднятии предметов скрыты, пока не включён
-- Crafters.ShowBound; с витрины — нет: их мастер выставил сам. Второе значение — сколько рецептов в
-- списке мастера без учёта only, уровней и скрытых, третье — сколько скрываемых персональных среди
-- подходящих по уровню.
function Views.CraftRecipes(key, prof, query, only, levels)
	local card
	if key == ns.myKey then card = ns.Crafters.Own(true) else card = ns.Crafters.Get(key) end
	local p = card and CraftProf(card, prof)
	local ids = ns.Crafters.Recipes(key, prof)
	local total = ids and #ids or 0
	local order, pinned = {}, {}
	for i, id in ipairs(p and p.show or {}) do
		pinned[id] = i
		order[#order + 1] = id
	end
	for _, id in ipairs(ids or {}) do
		if not pinned[id] then order[#order + 1] = id end
	end
	local words, keep = Views.CraftWords(query), RecipeFilter(only)
	local all = ns.Crafters.ShowBound()
	local items, bound = {}, 0
	for _, id in ipairs(order) do
		local name = ns.Crafters.RecipeName(id)
		local k = name and RecipeKey(id)
		local show = pinned[id]
		local personal = not show and ns.Crafters.RecipeBound(id) == true
		local inLevels = InLevels(id, levels)
		if personal and inLevels then bound = bound + 1 end
		if inLevels and (all or not personal) and (not keep or k and Fits(k, keep)) then
			items[#items + 1] = {
				id = id, name = name and Codec.Plain(name) or L.CRAFT_RECIPE_UNKNOWN:format(id), sort = k or "",
				hit = words ~= nil and k ~= nil and Fits(k, words), known = name ~= nil, show = show,
			}
		end
	end
	table.sort(items, function(a, b)
		if (a.show or 99) ~= (b.show or 99) then return (a.show or 99) < (b.show or 99) end
		if a.hit ~= b.hit then return a.hit end
		if a.known ~= b.known then return a.known end
		if a.sort ~= b.sort then return a.sort < b.sort end
		return a.id < b.id
	end)
	return items, total, bound
end

-- Название рецепта в строке списка: подходящее под поиск — золотом, без названия — серым.
function Views.CraftRecipeName(it)
	return it.hit and (GOLD .. it.name .. "|r") or it.known and it.name or (GREY .. it.name .. "|r")
end

local ITEM_ICON = "|T%s:%d|t"

-- Реагенты рецепта по строке на реагент: «значок число название». Пока игра догружает название,
-- вместо него — пометка. Пустой список — игра реагентов не знает.
function Views.CraftReagents(d, size)
	local lines = {}
	for i, r in ipairs(d and d.reagents or {}) do
		local icon = ns.Crafters.ItemIcon(r.item)
		local name = ns.Crafters.ItemName(r.item)
		lines[i] = (icon and ITEM_ICON:format(icon, size or 14) .. " " or "") .. r.n .. " "
			.. (name and Codec.Plain(name) or GREY .. L.CRAFT_ITEM_LOADING .. "|r")
	end
	return lines
end

-- Предмет рецепта (или заклинание, как у зачарования) в подсказке так, как его показывает игра.
local function RecipeItemTip(tt, id)
	local d = ns.Crafters.RecipeDetails(id)
	local shown = false
	if d.item and type(tt.SetItemByID) == "function" then
		shown = pcall(tt.SetItemByID, tt, d.item)
	elseif type(tt.SetSpellByID) == "function" then
		shown = pcall(tt.SetSpellByID, tt, id)
	end
	if not shown then tt:AddLine(Codec.Plain(Views.RecipeName(id)), 1, 0.82, 0) end
	return d
end

-- Подсказка значка витрины в строке каталога: предмет и что делает щелчок.
function Views.CraftShowTip(id)
	return function(tt)
		RecipeItemTip(tt, id)
		tt:AddLine(" ")
		tt:AddLine(L.CRAFT_SHOW_PINNED, 1, 0.82, 0)
		tt:AddLine(L.CRAFT_TIP_OPEN, 0.5, 0.83, 0.76)
	end
end

-- Подсказка строки рецепта: предмет, пометка витрины (pinned), ниже — реагенты и что делает
-- щелчок. open — реагенты уже раскрыты в списке.
function Views.CraftRecipeTip(id, open, pinned)
	return function(tt)
		local d = RecipeItemTip(tt, id)
		if pinned then tt:AddLine(L.CRAFT_SHOW_PINNED, 1, 0.82, 0) end
		if not d.reagents or #d.reagents == 0 then return end
		tt:AddLine(" ")
		tt:AddLine(L.CRAFT_REAGENTS, 1, 0.82, 0)
		for _, line in ipairs(Views.CraftReagents(d)) do tt:AddLine(line, 1, 1, 1) end
		tt:AddLine(open and L.CRAFT_TIP_COLLAPSE or L.CRAFT_TIP_EXPAND, 0.5, 0.83, 0.76)
	end
end

-- Строка над списком рецептов: что со списком и запросом.
function Views.CraftListState(key, prof)
	local ask = ns.Crafters.AskState(key, prof)
	if ask and ask.loading then
		if ask.n then return L.CRAFT_LOADING_PAGE:format(math.min(ask.got + 1, ask.n), ask.n) end
		return L.CRAFT_ASKING
	end
	local _, entry = ns.Crafters.Recipes(key, prof)
	local ago = entry and Views.Ago(ns.ServerTime() - (entry.at or 0))
	-- Над своим списком подписи нет: когда он прочитан, видно в «Моём ремесле».
	if key == ns.myKey then return not entry and L.CRAFT_NO_LIST or nil end
	local failed = ask and ask.failed and (ask.why == "offline" and L.CRAFT_OFFLINE or ask.why == "broken"
		and L.CRAFT_BROKEN or L.CRAFT_SILENT)
	if failed then return ORANGE .. failed .. "|r" end
	if not entry then return L.CRAFT_NO_LIST end
	local card = ns.Crafters.Get(key)
	local p = card and CraftProf(card, prof)
	local text = L.CRAFT_LIST_AT:format(ago)
	if p and p.hash ~= entry.hash then text = text .. ". " .. ORANGE .. L.CRAFT_LIST_OLD .. "|r" end
	return text
end

-- «Моё ремесло»: { profs = { id, post, label, detail }, hint, status, posted }. У профессии со
-- специализацией они видны после названия: «Кузнечное дело — Оружейник, Мастер клинков».
function Views.CraftMine()
	local Crafters = ns.Crafters
	local profs = {}
	for _, p in ipairs(Crafters.MyProfs()) do
		local specs = Views.CraftSpecs(p)
		profs[#profs + 1] = {
			id = p.id, post = p.post,
			label = Views.CraftIcon(p.id) .. " " .. Crafters.ProfName(p.id) .. (specs and (GREY .. " — " .. specs .. "|r") or ""),
			detail = L.CRAFT_READ:format(p.skill, p.max, p.n, Views.Ago(ns.ServerTime() - (p.readAt or 0))),
		}
	end
	local hint
	if not Crafters.CanRead() then
		hint = L.CRAFT_NOAPI
	elseif Crafters.lastSkip == "external" then
		hint = L.CRAFT_SKIP_EXTERNAL
	elseif Crafters.lastSkip == "combat" then
		hint = L.CRAFT_SKIP_COMBAT
	elseif #profs == 0 then
		hint = L.CRAFT_MINE_EMPTY
	else
		hint = L.CRAFT_MINE_HINT
	end
	local posted = Crafters.Posted()
	local status = posted and (Crafters.Dirty() and (ORANGE .. L.CRAFT_CHANGED .. "|r") or (GREEN .. L.CRAFT_POSTED .. "|r"))
		or L.CRAFT_NOT_POSTED
	return { profs = profs, hint = hint, status = status, posted = posted }
end

---------------------------------------------------------------------------
-- Желания (WishesPane.lua рисует, Wishes.lua хранит)
---------------------------------------------------------------------------
-- Почему не получилось сохранить свой список.
function Views.WishWhy(why, arg)
	if why == "nocert" then return ns.Security.NotReadyReason() end
	if why == "wait" and arg then return L.WISH_WHY_WAIT:format(arg) end
	return rawget(L, "WISH_WHY_" .. tostring(why):upper()) or L.WISH_WHY_FAILED
end

-- Название предмета или «Предмет №…», пока игра его догружает.
function Views.WishItemName(id)
	return ns.Wishes.ItemName(id) or L.WISH_ITEM_LOADING:format(id)
end

-- Ключ названия предмета для сортировки и поиска: на сессию, названия предметов не меняются.
local wishKeys = {}
local function WishKey(id, name)
	local k = wishKeys[id]
	if not k then
		k = SearchKey(name)
		wishKeys[id] = k
	end
	return k
end

-- Присутствие автора списка: считается один раз на сборку, а не на каждый его предмет.
local function WishPresence(card, memo)
	local p = memo[card]
	if not p then
		p = card.own and "own" or ns.Crafters.Presence(card)
		memo[card] = p
	end
	return p
end

-- Кто хочет предмет, по присутствию: { card, presence, rank }, сначала свой, затем в игре.
local function Wishers(id, memo)
	local out = {}
	for i, card in ipairs(ns.Wishes.Who(id)) do
		local presence = WishPresence(card, memo)
		out[i] = { card = card, presence = presence, rank = CRAFT_RANK[presence] or 3 }
	end
	table.sort(out, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.card.name < b.card.name
	end)
	return out
end

local function WishPerson(w)
	local card = w.card
	return Views.CraftDot(w.presence) .. " " .. Views.Name(card.name, card.class) .. " " .. GREY .. Codec.Plain(card.guild) .. "|r"
end

-- Строки вкладки: по предмету на строку — { id, name, known, count, mine }. Имена под названием
-- (Views.WishSub) панель собирает только для видимых строк. query — поиск по
-- названию предмета, имени или гильдии (Views.CraftWords: от трёх знаков). Второе значение —
-- сколько предметов всего, третье — сколько строк не показано (WISH_ROWS). Значок и подсказку
-- строки панель берёт сама и только для видимых строк.
function Views.WishRows(query)
	local words = Views.CraftWords(query)
	local index, order = ns.Wishes.Index()
	local own = ns.Wishes.Own()
	local mine = {}
	for _, id in ipairs(own and own.items or {}) do mine[id] = true end
	local people = {} -- ключ поиска автора — по разу на автора
	local out = {}
	for _, id in ipairs(order) do
		local cards = index[id]
		local name = ns.Wishes.ItemName(id)
		local fit = true
		if words then
			local text = name and WishKey(id, name) or ""
			for _, card in ipairs(cards) do
				local key = people[card]
				if not key then
					key = SearchKey(card.name .. card.guild)
					people[card] = key
				end
				text = text .. key
			end
			fit = Fits(text, words)
		end
		if fit then
			local label = name or L.WISH_ITEM_LOADING:format(id)
			out[#out + 1] = {
				id = id, name = label, known = name ~= nil, count = #cards, mine = mine[id] == true,
				sort = name and WishKey(id, name) or "",
			}
		end
	end
	table.sort(out, function(a, b)
		if a.known ~= b.known then return a.known end
		if a.count ~= b.count then return a.count > b.count end
		return a.sort < b.sort
	end)
	local hidden = math.max(0, #out - C.WISH_ROWS)
	for i = #out, C.WISH_ROWS + 1, -1 do out[i] = nil end
	return out, #order, hidden
end

-- Под названием предмета — до трёх имён: свой, затем в игре. Полный порядок — в карточке предмета.
function Views.WishSub(id)
	local best = Wishers(id, {})
	local shown = {}
	for i = 1, math.min(#best, 3) do
		local card = best[i].card
		shown[i] = Views.CraftDot(best[i].presence) .. " " .. Views.Name(card.name, card.class)
	end
	local sub = table.concat(shown, "  ")
	if #best > 3 then sub = sub .. "  " .. GREY .. L.WISH_TIP_MORE:format(#best - 3) .. "|r" end
	return sub
end

-- Гильдии авторов списков, где нужен предмет: для запроса онлайна (Online.Want).
function Views.WishGuilds(id)
	local seen, out = {}, {}
	for _, card in ipairs(ns.Wishes.Who(id)) do
		local gk = not card.own and U.GuildKey(card.guild)
		if gk and not seen[gk] then
			seen[gk] = true
			out[#out + 1] = card.guild
		end
	end
	return out
end

-- Карточка предмета для правой панели: { id, name, people = { { text, name, person, own, whisper, right, tip } } }.
function Views.WishItem(id)
	local people = {}
	for _, w in ipairs(Wishers(id, {})) do
		local card = w.card
		local state = not card.own and CRAFT_TIP[w.presence]
		people[#people + 1] = {
			text = WishPerson(w), name = card.name, own = card.own,
			right = card.own and (GOLD .. L.CRAFT_YOU .. "|r") or (GREY .. Views.Ago(ns.ServerTime() - card.at) .. "|r"),
			whisper = not card.own and (w.presence == "online" or w.presence == "recent"),
			person = not card.own and { name = card.name, class = card.class, guild = card.guild, online = w.presence == "online" } or nil,
			tip = function(tt)
				tt:AddLine(Views.Name(card.name, card.class))
				if state then tt:AddLine(L[state[1]], state[2], state[3], state[4]) end
				local who = Codec.Plain(card.guild)
				if card.level and card.level > 0 then who = who .. ", " .. L.TIP_LEVEL:format(card.level) end
				if card.class and L.CLASS[card.class] then who = who .. ", " .. L.CLASS[card.class] end
				tt:AddLine(who, 0.8, 0.8, 0.8)
				tt:AddLine(L.WISH_TIP_LIST:format(#card.items), 1, 1, 1)
				if not card.own then
					tt:AddLine(L.CRAFT_TIP_AGE:format(Views.Ago(ns.ServerTime() - card.at)), 0.6, 0.6, 0.6)
					tt:AddLine(L.TIP_MENU, 0.5, 0.83, 0.76)
				end
			end,
		}
	end
	return { id = id, name = Views.WishItemName(id), icon = ns.Crafters.ItemIcon(id), people = people }
end

-- Своя панель: состояние списка. Правка размещённого списка уходит таймером: сказано, когда.
function Views.WishMine()
	local Wishes = ns.Wishes
	local status
	if Wishes.Posted() then
		local n = #Wishes.Items()
		local count = n .. " " .. U.Plural(n, L.WISH_ITEMS_1, L.WISH_ITEMS_2, L.WISH_ITEMS_5)
		if Wishes.Dirty() then
			local wait = Wishes.UpdateWait()
			local when = wait > 60 and L.WISH_IN_MIN:format(math.ceil(wait / 60)) or L.WISH_SOON
			status = ORANGE .. L.WISH_CHANGED:format(count, when) .. "|r"
		else
			status = GREEN .. L.WISH_POSTED:format(count) .. "|r"
		end
	else
		status = L.WISH_NOT_POSTED
	end
	return { status = status, posted = Wishes.Posted() }
end
