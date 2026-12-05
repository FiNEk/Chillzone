-- Симулятор мира WoW: Forever для тестов. Несколько клиентов, каждый со своим окружением
-- (setfenv) и своей копией аддона; гильдии, ростер, GUILD/WHISPER аддон-сообщения,
-- обычный текст в канале, системное «нет такого игрока», таймеры и общие часы.
-- Текст в канал сервер принимает только из нажатия клавиши: Client:Slash и Client:Press
-- ставят признак, SendChatMessage в CHANNEL без него строку не доставляет (c.blocked) и
-- игра шлёт ADDON_ACTION_BLOCKED. Сервер пропускает channelLimit строк игрока за скользящие
-- channelWindow секунд, лишние не раздаёт и отвечает автору THROTTLED (как в игре 2026-11-11).
-- Лимит сервера на аддон-сообщения GUILD (World:GuildRefused) по умолчанию выключен.
local T = ...

local Wow = {}

local SERVER0 = 1793000000
-- Названия рецептов, которые знает игра (C_Spell.GetSpellName, C_TradeSkillUI.GetRecipeInfo).
-- Номер 2660 и его название проверены в игре 2026-11-13.
Wow.RECIPE_NAMES = {
	[2660] = "Грубое точило", [2661] = "Медная кольчуга", [2662] = "Медные поножи", [2663] = "Медные наручи",
	[2664] = "Рунический медный пояс", [3115] = "Тяжёлое точило", [3116] = "Грубый точильный камень",
	[7408] = "Тяжёлая медная кольчуга", [9983] = "Медный когтевой клинок", [16639] = "Плотное точило",
	[2149] = "Кожаные ботинки", [2152] = "Лёгкая обработанная кожа", [3104] = "Бронзовый топор", [7418] = "Чары для наручей",
	[16988] = "Шлем львиного сердца",
}
-- Предмет, значок и реагенты рецепта (C_TradeSkillUI.GetRecipeOutputItemData, GetRecipeInfo().icon,
-- GetRecipeSchematic): reagents — { предмет, число[, необязательный] }. Рецепт без предмета — как у
-- зачарования. Названия предметов (C_Item) клиент знает только после догрузки с сервера.
Wow.RECIPES = {
	[2660] = { item = 2862, icon = 135248, reagents = { { 2835, 1 } } },
	[2661] = { item = 2852, icon = 132624, reagents = { { 2840, 8 } } },
	[2662] = { item = 2854, icon = 134583, reagents = { { 2840, 6 }, { 2320, 2 }, { 4357, 1, true } } },
	[7418] = { icon = 136244, reagents = { { 10940, 1 } } },
	[16988] = { item = 12640, icon = 133073, reagents = { { 12359, 80 } } },
}
Wow.ITEM_NAMES = {
	[2862] = "Грубое точило", [2852] = "Медная кольчуга", [2854] = "Медные поножи", [2835] = "Грубый камень",
	[2840] = "Медный слиток", [2320] = "Грубая нить", [4357] = "Грубый порох", [10940] = "Странная пыль",
	[12640] = "Шлем львиного сердца", [12359] = "Ториевый слиток",
}
-- Тип привязки предмета (14-е значение GetItemInfo): 1 — персональный при поднятии, 2 — при
-- надевании; остальные — 0.
Wow.ITEM_BIND = { [12640] = 1, [2852] = 2, [2854] = 2 }
-- Требуемый уровень предмета (5-е значение GetItemInfo); остальные — 0.
Wow.ITEM_LEVEL = { [2852] = 7, [2854] = 9, [12640] = 56 }
local NOT_FOUND = "No player named '%s' is currently playing."

local World = {}
World.__index = World

-- channelClosed — сервер не доставляет строки каналов никому; guidClass — классы игроков
-- без аддона по GUID (World:ChannelSay); channelLimit и channelWindow — лимит строк игрока в канал.
function Wow.World()
	local w = setmetatable({ now = 0, timers = {}, seq = 0, clients = {}, guilds = {}, channels = {}, log = {}, guidClass = {}, lineId = 0,
		channelLimit = 3, channelWindow = 30 }, World)
	return w
end

function World:Schedule(at, fn, client)
	self.seq = self.seq + 1
	self.timers[#self.timers + 1] = { at = at, fn = fn, seq = self.seq, client = client }
end

-- Часы идут до t, по пути срабатывают таймеры (в порядке времени).
function World:Run(seconds)
	local stop = self.now + seconds
	while true do
		local best, bi
		for i, t in ipairs(self.timers) do
			if t.at <= stop and (not best or t.at < best.at or (t.at == best.at and t.seq < best.seq)) then best, bi = t, i end
		end
		if not best then break end
		table.remove(self.timers, bi)
		if best.at > self.now then self.now = best.at end
		if not best.client or best.client.online then best.fn() end
	end
	self.now = stop
end

-- Офицеры задают корни доверия своих гильдий (/chillzone trust init): раз на гильдию.
function World:Init(...)
	local list = { ... }
	for _, c in ipairs(list) do assert(c.ns.Security.Init(), c:Name() .. ": /chillzone trust init отклонён") end
	self:Run(12)
	for _, c in ipairs(list) do
		local root = c.ns.Security.Roots()[c.ns.Util.GuildKey(c.guild)]
		assert(root and root.name == c:Name(), c:Name() .. ": корень не задан")
	end
end

function World:Pair(source, receiver)
	assert(source.ns.Security.Link(receiver:Name()), "officer could not initiate pairing")
	self:Run(5)
	assert(receiver.ns.Security.Accept(source:Name()), "receiving officer could not approve pairing")
	self:Run(10)
end

---------------------------------------------------------------------------
-- Гильдии: участники — клиенты или просто строки ростера (не в игре)
---------------------------------------------------------------------------
-- officers — rankIndex званий с игровым флагом «офицер» (по умолчанию 0 и 1).
function World:Guild(name, ranks, officers)
	local g = {
		name = name, ranks = ranks or { "Глава", "Офицер", "Ветеран", "Рядовой" }, members = {},
		officers = officers or { [0] = true, [1] = true },
	}
	self.guilds[name] = g
	return g
end

function World:AddOffline(guild, full, rank, level, class, days)
	local g = self.guilds[guild]
	g.members[#g.members + 1] = { full = full, rank = rank, level = level or 60, class = class or "WARRIOR", days = days or 3 }
end

-- Согильдиец в игре без аддона: есть в ростере, но клиента у него нет.
function World:AddOnline(guild, full, rank, level, class)
	local g = self.guilds[guild]
	g.members[#g.members + 1] = { full = full, rank = rank, level = level or 60, class = class or "WARRIOR", online = true }
end

-- Системные строки гильдии (в игре — свои для языка клиента).
local ERR_GUILD_REMOVE_SS = "%s has been kicked out of the guild by %s."
local ERR_GUILD_LEAVE_S = "%s has left the guild."
local ERR_GUILD_JOIN_S = "%s has joined the guild."

-- Системная строка гильдии: её видят все её участники в игре.
function World:GuildSystem(guild, text)
	for _, c in ipairs(self.clients) do
		if c.online and c.guild == guild then
			self:Schedule(self.now + 0.05, function() c:Fire("CHAT_MSG_SYSTEM", text) end, c)
		end
	end
end

-- Исключение: клиент теряет гильдию, строка ростера пропадает. name — «Имя Фамилия».
-- by — кто исключил (клиент): тогда гильдия получает системную строку, как в игре.
function World:Uninvite(guild, name, by)
	local short = name:gsub("%-.*$", "")
	local done = false
	for _, o in ipairs(self.clients) do
		if not done and o.guild == guild and (o.first .. " " .. o.surname) == short then
			o.guild = nil
			if o.online then o:Fire("PLAYER_GUILD_UPDATE", "player") end
			done = true
		end
	end
	local g = self.guilds[guild]
	for i, m in ipairs(g and g.members or {}) do
		if not done and m.full:gsub("%-.*$", "") == short then
			table.remove(g.members, i)
			done = true
		end
	end
	if done and by then self:GuildSystem(guild, ERR_GUILD_REMOVE_SS:format(short, by:Name())) end
	return done
end

-- Игрок вступил в гильдию (принял приглашение): who — клиент или «Имя Фамилия-Реалм» строки
-- ростера без клиента. Гильдия получает системную строку.
function World:Join(guild, who, rank)
	local g = self.guilds[guild]
	rank = rank or #g.ranks - 1
	local short
	if type(who) == "table" then
		who.guild, who.rank = guild, rank
		short = who:Name()
		if who.online then who:Fire("PLAYER_GUILD_UPDATE", "player") end
	else
		g.members[#g.members + 1] = { full = who, rank = rank, level = 60, class = "WARRIOR", days = 0 }
		short = who:gsub("%-.*$", "")
	end
	self:GuildSystem(guild, ERR_GUILD_JOIN_S:format(short))
end

local CLASS_LOCAL = { WARRIOR = "Воин", MAGE = "Маг", PRIEST = "Жрец", PALADIN = "Паладин", DRUID = "Друид", ROGUE = "Разбойник", HUNTER = "Охотник", WARLOCK = "Чернокнижник", SHAMAN = "Шаман" }

---------------------------------------------------------------------------
-- Клиент
---------------------------------------------------------------------------
local Client = {}
Client.__index = Client

local function Stamp(c)
	return c.first .. " " .. c.surname .. "-" .. c.realm
end

function World:FindByTell(name)
	for _, c in ipairs(self.clients) do
		if c.online and (c.first .. " " .. c.surname) == name then return c end
	end
	return nil
end

function World:Deliver(from, dist, prefix, msg, target, logged)
	local event = logged and "CHAT_MSG_ADDON_LOGGED" or "CHAT_MSG_ADDON"
	self.log[#self.log + 1] = { t = self.now, from = from.first .. " " .. from.surname, dist = dist, msg = msg, target = target }
	if dist == "GUILD" then
		local g = from.guild
		for _, c in ipairs(self.clients) do
			if c.online and c.guild == g then
				local stamp = Stamp(from)
				self:Schedule(self.now + 0.05, function() c:Fire(event, prefix, msg, "GUILD", stamp) end, c)
			end
		end
		return 0
	elseif dist == "WHISPER" then
		local to = self:FindByTell(target)
		if not to or (to.faction ~= from.faction) then
			self:Schedule(self.now + 0.05, function() from:Fire("CHAT_MSG_SYSTEM", NOT_FOUND:format(target)) end, from)
			return 0
		end
		local stamp = Stamp(from)
		self:Schedule(self.now + 0.05, function() to:Fire(event, prefix, msg, "WHISPER", stamp) end, to)
		return 0
	end
	return 4
end

-- Лимит сервера на аддон-сообщения GUILD, как на Forever: ведро на клиента и префикс — burst
-- сразу, затем rate в секунду; лишнее не доставляется и получает код 3 (AddonMessageThrottle).
-- Включается полем guildLimit мира или клиента: true — 10 сразу и 1 в секунду, либо таблица
-- { burst, rate }. По умолчанию выключен. Отказы клиента считает c.guildRefused.
function World:GuildRefused(c, prefix)
	local limit = c.guildLimit
	if limit == nil then limit = self.guildLimit end
	if not limit then return false end
	local burst = type(limit) == "table" and limit.burst or 10
	local rate = type(limit) == "table" and limit.rate or 1
	c.guildBuckets = c.guildBuckets or {}
	local b = c.guildBuckets[prefix]
	if not b then
		b = { n = burst, at = self.now }
		c.guildBuckets[prefix] = b
	end
	b.n = math.min(burst, b.n + (self.now - b.at) * rate)
	b.at = self.now
	if b.n < 1 then
		c.guildRefused = (c.guildRefused or 0) + 1
		return true
	end
	b.n = b.n - 1
	return false
end

-- Фильтр брани клиента: слова из c.profanity заменяются знаками прямо в тексте события, как
-- в игре (у владельца вернулось «#$%^&*!@а»). Длина замены другая, чем у слова.
local function Profane(c, msg)
	for _, word in ipairs(c.profanity or {}) do
		msg = msg:gsub(word:gsub("%p", "%%%0"), "#$%%^&*!@")
	end
	return msg
end

-- Строка в канал всем, кто в нём: (текст, автор, язык, «5. Название», …, номер, название,
-- язык, номер строки, GUID), как CHAT_MSG_CHANNEL в игре. channelDeaf — сервер держит
-- клиента вне канала, а клиент об этом не знает (бан без уведомления): строк он не получает.
function World:ChannelDeliver(stamp, guid, chan, msg)
	if self.channelClosed then return end
	self.lineId = self.lineId + 1
	local line = self.lineId
	for _, c in ipairs(self.clients) do
		if c.online and c.joined and c.joined[chan] and not c.channelDeaf and c.channelDisabled ~= chan then
			local cid, text = c.joined[chan], Profane(c, msg)
			self:Schedule(self.now + 0.05, function() c:Fire("CHAT_MSG_CHANNEL", text, stamp, "", cid .. ". " .. chan, "", "", 0, cid, chan, 0, line, guid) end, c)
		end
	end
end

-- Уведомление канала одному клиенту, как CHAT_MSG_CHANNEL_NOTICE в игре.
function World:NoticeTo(c, chan, notice)
	local cid = c.joined[chan] or 0
	self:Schedule(self.now + 0.05, function() c:Fire("CHAT_MSG_CHANNEL_NOTICE", notice, "", "", cid .. ". " .. chan, "", "", 0, cid, chan) end, c)
end

-- Текст клиента в канал. Без нажатия клавиши (таймер, обратный вызов) сервер его не принимает,
-- а игра шлёт ADDON_ACTION_BLOCKED. channelRefused — сервер молча не раздаёт строки этого
-- игрока («призрачное» членство); "throttled" — отвечает на каждую THROTTLED (так отвечают
-- забаненному). Сверх channelLimit строк за channelWindow — THROTTLED, в счёт не идёт.
function World:Say(from, msg, id)
	local chan = from.joinedById[id]
	if not chan then return end
	if not from.hardware then
		from.blocked = (from.blocked or 0) + 1
		from:Fire("ADDON_ACTION_BLOCKED", "Chillzone", "UNKNOWN()")
		return
	end
	if from.channelRefused == "throttled" then
		from.throttled = (from.throttled or 0) + 1
		self:NoticeTo(from, chan, "THROTTLED")
		return
	end
	local said = from.channelSaid or {}
	from.channelSaid = said
	while said[1] and self.now - said[1] >= self.channelWindow do table.remove(said, 1) end
	if #said >= self.channelLimit then
		from.throttled = (from.throttled or 0) + 1
		self:NoticeTo(from, chan, "THROTTLED")
		return
	end
	said[#said + 1] = self.now
	self.log[#self.log + 1] = { t = self.now, from = from.first .. " " .. from.surname, dist = "CHANNEL", msg = msg, chan = chan }
	if from.channelRefused then return end
	self:ChannelDeliver(Stamp(from), from:Guid(), chan, msg)
end

-- Игрок без аддона пишет в канал сам: full — «Имя Фамилия-Реалм».
function World:ChannelSay(full, chan, msg, class)
	local guid = "Player-" .. full:gsub("[%s%-]", "")
	self.guidClass[guid] = class or "WARRIOR"
	self.log[#self.log + 1] = { t = self.now, from = full, dist = "CHANNEL", msg = msg, chan = chan }
	self:ChannelDeliver(full, guid, chan, msg)
end

---------------------------------------------------------------------------
-- Канал на сервере, как в игре 2026-11-11: участники по порядку входа, владелец — кто дольше
-- всех; при его выходе канал переходит следующему (OWNER_CHANGED и SET_MODERATOR), пустой
-- канал исчезает вместе с банами и паролем. Первому вошедшему игра о владельце ничего не
-- сообщает (Forever 2026-11-14), владельца называет ответ на /owner без имени (CHANNEL_OWNER),
-- и то без фамилии. Бан выкидывает игрока, но его клиенту ничего не
-- приходит: клиент считает себя в канале, строк не получает, на свои — THROTTLED. Вход
-- забаненного — NOT_ALLOWED_IN_CHANNEL (так, по-видимому, отвечает Forever), вход без пароля —
-- CHANNEL_PASSWORD_REQUEST и WRONG_PASSWORD. После отказа во входе клиент держит канал в списке
-- с номером и пометкой «выключен» (c.channelDisabled), а вход и выход до перезахода ничего не
-- отправляют (Forever 2026-11-14). Посторонние без аддона — World:ChanStranger.
-- channelOpsBlocked — игра запрещает аддону ChannelUnban и SetChannelPassword
-- (ADDON_ACTION_BLOCKED с UNKNOWN(), как отправка из таймера): true — всегда, "timer" — кроме
-- нажатия клавиши. invalidName[op] — сервер отвечает на команду INVALID_NAME (World:InvalidName).
---------------------------------------------------------------------------
local function Short(full)
	return (full:gsub("%-.*$", ""))
end

function World:Chan(name)
	local ch = self.channels[name]
	if not ch then
		ch = { members = {}, banned = {}, mods = {} }
		self.channels[name] = ch
	end
	return ch
end

local function MemberIndex(ch, short)
	for i, m in ipairs(ch.members) do
		if m.short == short then return i end
	end
end

-- Уведомление всем участникам канала с клиентом — по членству на сервере.
function World:ChanNotify(name, notice, player, player2)
	local ch = self.channels[name]
	if not ch then return end
	for _, m in ipairs(ch.members) do
		local c = m.client
		if c and c.online then
			self:Schedule(self.now + 0.05, function()
				local cid = c.joined[name] or 0
				c:Fire("CHAT_MSG_CHANNEL_NOTICE_USER", notice, player or "", "", cid .. ". " .. name, player2 or "", "", 0, cid, name)
			end, c)
		end
	end
end

-- Ответ сервера одному клиенту на его команду.
function World:ChanReply(c, name, notice, player)
	self:Schedule(self.now + 0.05, function()
		local cid = c.joined[name] or 0
		c:Fire("CHAT_MSG_CHANNEL_NOTICE_USER", notice, player or "", "", cid .. ". " .. name, "", "", 0, cid, name)
	end, c)
end

function World:ChanAdd(name, full, client)
	local ch = self:Chan(name)
	local short = Short(full)
	local i = MemberIndex(ch, short)
	if i then
		ch.members[i].client = client
		return
	end
	ch.members[#ch.members + 1] = { full = full, short = short, client = client }
	if not ch.owner then ch.owner = short end
end

function World:ChanRemove(name, short)
	local ch = self.channels[name]
	local i = ch and MemberIndex(ch, short)
	if not i then return end
	table.remove(ch.members, i)
	ch.mods[short] = nil
	if #ch.members == 0 then
		self.channels[name] = nil
		return
	end
	if ch.owner == short then
		local heir = ch.members[1]
		ch.owner, ch.mods[heir.short] = heir.short, true
		self:ChanNotify(name, "OWNER_CHANGED", heir.full)
		self:ChanNotify(name, "SET_MODERATOR", heir.full)
	end
end

function World:ChanOwner(name)
	local ch = self.channels[name]
	return ch and ch.owner
end

local function CanModerate(ch, short)
	return ch.owner == short or ch.mods[short] == true
end

-- Посторонний без аддона входит в канал (leave — выходит из него и из игры).
function World:ChanStranger(name, full, leave)
	self.strangers = self.strangers or {}
	local short = Short(full)
	if leave then
		self.strangers[short] = nil
		return self:ChanRemove(name, short)
	end
	self.strangers[short] = true
	local ch = self:Chan(name)
	if ch.banned[short] or ch.password then return false end
	self:ChanAdd(name, full, nil)
	return true
end

-- Бан от владельца или модератора by («Имя Фамилия-Реалм»): клиент забаненного ничего не узнаёт.
function World:ChanBan(name, by, target)
	local ch = assert(self.channels[name], "нет канала " .. name)
	assert(CanModerate(ch, Short(by)), by .. " не владелец и не модератор")
	local short = Short(target)
	ch.banned[short] = true
	local i = MemberIndex(ch, short)
	local victim = i and ch.members[i].client
	if victim then victim.channelDeaf, victim.channelRefused = true, "throttled" end
	if i then self:ChanRemove(name, short) end
	self:ChanNotify(name, "PLAYER_BANNED", target, by)
end

-- Пароль от владельца by; "" — снять.
function World:ChanPassword(name, by, password)
	local ch = assert(self.channels[name], "нет канала " .. name)
	assert(ch.owner == Short(by), by .. " не владелец")
	ch.password = password ~= "" and password or nil
	self:ChanNotify(name, "PASSWORD_CHANGED", by)
end

-- INVALID_NAME клиенту c: так Forever ответил на /owner с «Имя Фамилия» (2026-11-14). Игра
-- понимает его как «неверное название канала» и теряет канал, а сервер держит игрока в нём:
-- повторный вход — NOT_ALLOWED_IN_CHANNEL до перезахода.
function World:InvalidName(c, name)
	self:Schedule(self.now + 0.05, function()
		local cid = c.joined[name] or 0
		if c.joined[name] then c.joinedById[c.joined[name]] = nil end
		c.joined[name], c.channelNotAllowed = nil, true
		c:Fire("CHAT_MSG_CHANNEL_NOTICE", "INVALID_NAME", "", "", cid .. ". " .. name, "", "", 0, cid, name)
	end, c)
end

-- Команда канала от клиента c: unban — снять бан, password — пароль, owner — кто владелец.
function World:ChanOp(c, op, name, arg)
	c.chanOps = c.chanOps or {}
	c.chanOps[#c.chanOps + 1] = { op = op, name = name, arg = arg, t = self.now }
	if self.channelOpsBlocked == true or (self.channelOpsBlocked == "timer" and not c.hardware) then
		c.chanOps[#c.chanOps].blocked = true
		c:Fire("ADDON_ACTION_BLOCKED", "Chillzone", "UNKNOWN()")
		return
	end
	if self.invalidName and self.invalidName[op] then return self:InvalidName(c, name) end
	local ch, me = self.channels[name], c:Name()
	if not ch or not MemberIndex(ch, me) then return self:ChanReply(c, name, "NOT_MEMBER") end
	if op == "owner" then
		-- Forever называет владельца в ответе без фамилии («Могаю», 2026-11-14).
		local i = ch.owner and MemberIndex(ch, ch.owner)
		return self:ChanReply(c, name, "CHANNEL_OWNER", i and ch.members[i].full:match("^(%S+)") or "Nobody")
	end
	if op == "password" then
		if ch.owner ~= me then return self:ChanReply(c, name, "NOT_OWNER") end
		ch.password = arg ~= "" and arg or nil
		return self:ChanNotify(name, "PASSWORD_CHANGED", c.first .. " " .. c.surname .. "-" .. c.realm)
	end
	if not CanModerate(ch, me) then return self:ChanReply(c, name, "NOT_MODERATOR") end
	local short = Short(arg)
	if not (self:FindByTell(short) or (self.strangers and self.strangers[short])) then
		local text = c.env.ERR_CHAT_PLAYER_NOT_FOUND_S:format(short)
		self:Schedule(self.now + 0.05, function() c:Fire("CHAT_MSG_SYSTEM", text) end, c)
		return
	end
	-- unbanNotFound — сервер вроде TrinityCore: на снятие бана, которого нет, «не найден».
	if not ch.banned[short] then
		return self:ChanReply(c, name, self.unbanNotFound and "PLAYER_NOT_FOUND" or "PLAYER_NOT_BANNED", arg)
	end
	ch.banned[short] = nil
	self:ChanNotify(name, "PLAYER_UNBANNED", arg, c.first .. " " .. c.surname .. "-" .. c.realm)
end

-- Уведомление канала всем, кто в нём: (вид, игрок, язык, «5. Название», второй игрок, …).
function World:ChannelNotice(chan, notice, player, player2)
	for _, c in ipairs(self.clients) do
		if c.online and c.joined and c.joined[chan] then
			local cid = c.joined[chan]
			self:Schedule(self.now + 0.05, function() c:Fire("CHAT_MSG_CHANNEL_NOTICE_USER", notice, player or "", "", cid .. ". " .. chan, player2 or "", "", 0, cid, chan) end, c)
		end
	end
end

-- Обычный чат гильдии и офицеров: сервер отдаёт строку всем в игре (и автору), офицерам — по рангу.
function World:GuildSay(from, msg, kind)
	local event = kind == "OFFICER" and "CHAT_MSG_OFFICER" or "CHAT_MSG_GUILD"
	self.log[#self.log + 1] = { t = self.now, from = from:Name(), dist = kind, msg = msg }
	for _, c in ipairs(self.clients) do
		if c.online and c.guild == from.guild and (kind ~= "OFFICER" or c.rank <= 1) then
			local stamp = Stamp(from)
			self:Schedule(self.now + 0.05, function() c:Fire(event, msg, stamp, "", "", stamp, "", 0, 0, "", 0, 1, from:Guid()) end, c)
		end
	end
end

function World:Whisper(from, msg, target)
	self.log[#self.log + 1] = { t = self.now, from = from:Name(), dist = "CHAT_WHISPER", msg = msg, target = target }
	local to = self:FindByTell(target)
	if not to then return end
	local stamp = Stamp(from)
	self:Schedule(self.now + 0.05, function() to:Fire("CHAT_MSG_WHISPER", msg, stamp) end, to)
end

-- Любое неизвестное поле кадра: и вызывается, и индексируется, ничего не делая.
local NOOP = setmetatable({}, { __call = function() return nil end })
getmetatable(NOOP).__index = function() return NOOP end

-- Кадр-заглушка. Show/Hide зовут OnShow/OnHide; поле ввода хранит текст и фокус;
-- ScrollingMessageFrame записывает строки в lines.
local function NewFrame(c, name)
	local f = { scripts = {}, shown = false, text = "", lines = {}, name = name }
	if name then c.named[name] = f end
	local methods = {}
	function methods.RegisterEvent(self, e)
		c.handlers[e] = c.handlers[e] or {}
		table.insert(c.handlers[e], self)
	end
	function methods.SetScript(self, k, fn) self.scripts[k] = fn end
	function methods.GetScript(self, k) return self.scripts[k] end
	function methods.GetVerticalScroll(self) return rawget(self, "verticalScroll") or 0 end
	function methods.SetVerticalScroll(self, offset)
		self.verticalScroll = offset
		if self.scripts.OnVerticalScroll then self.scripts.OnVerticalScroll(self, offset) end
	end
	function methods.GetFrameLevel(self) return rawget(self, "frameLevel") or 1 end
	function methods.SetFrameLevel(self, level) self.frameLevel = level end
	function methods.HookScript(self, k, fn)
		local original = self.scripts[k]
		self.scripts[k] = function(...)
			if original then original(...) end
			fn(...)
		end
	end
	function methods.IsShown(self) return self.shown end
	function methods.IsVisible(self) return self.shown end
	function methods.Show(self)
		if self.shown then return end
		self.shown = true
		if self.scripts.OnShow then self.scripts.OnShow(self) end
	end
	function methods.Hide(self)
		if not self.shown then return end
		self.shown = false
		if self.scripts.OnHide then self.scripts.OnHide(self) end
	end
	function methods.SetShown(self, on) if on then self:Show() else self:Hide() end end
	function methods.CreateFontString() return NewFrame(c) end
	function methods.CreateTexture() return NewFrame(c) end
	function methods.SetText(self, t) self.text = t or "" end
	function methods.SetTexture(self, t) self.texture = t end
	function methods.GetTexture(self) return rawget(self, "texture") end
	function methods.GetText(self) return self.text end
	function methods.GetStringHeight(self) return 14 * (1 + select(2, self.text:gsub("\n", ""))) end
	-- Щелчок кнопкой button (по умолчанию левой).
	function methods.Click(self, button) if self.scripts.OnClick then self.scripts.OnClick(self, button or "LeftButton") end end
	function methods.Insert(self, t) self.text = self.text .. (t or "") end
	function methods.SetFocus(self)
		local previous = c.focus
		c.focus = self
		if previous and previous ~= self and previous.scripts.OnEditFocusLost then
			previous.scripts.OnEditFocusLost(previous)
		end
	end
	function methods.ClearFocus(self)
		if c.focus ~= self then return end
		c.focus = nil
		if self.scripts.OnEditFocusLost then self.scripts.OnEditFocusLost(self) end
	end
	function methods.HasFocus(self) return c.focus == self end
	function methods.SetCursorPosition(self, n) self.cursor = n end
	function methods.SetChecked(self, on) self.checked = on and true or false end
	function methods.GetChecked(self) return self.checked end
	function methods.SetEnabled(self, on) self.enabled = on and true or false end
	function methods.SetAlpha(self, alpha) self.alpha = alpha end
	function methods.GetAlpha(self) return rawget(self, "alpha") or 1 end
	function methods.AddMessage(self, t, r, g, b)
		self.lines[#self.lines + 1] = t
		self.color = { r, g, b }
	end
	function methods.Clear(self) self.lines = {} end
	function methods.AtBottom() return true end
	return setmetatable(f, { __index = function(_, k) return methods[k] or NOOP end })
end

-- Сцена модели (InspectPane): актёр запоминает облик, надетое (worn = { [предмет] = рука или true })
-- и поворот, сцена — камеру. c.modelStuck — модель не загружается, c.badDisplay = { [облик] = true } —
-- игра облик не принимает, c.tryLater = { [предмет] = сколько раз игра его ещё «не прочла» }.
local function ModelScene(c, scene)
	scene.camera = {}
	function scene.SetSize(self, w, h) self.width, self.height = w, h end
	function scene.GetWidth(self) return rawget(self, "width") end
	function scene.GetHeight(self) return rawget(self, "height") end
	function scene.SetCameraPosition(self, x, y, z) self.camera.x, self.camera.y, self.camera.z = x, y, z end
	function scene.SetCameraFieldOfView(self, fov) self.camera.fov = fov end
	function scene.CreateActor()
		local actor = { worn = {}, undressed = 0, alpha = 1 }
		function actor.SetModelByCreatureDisplayID(a, id, own)
			a.display, a.unit, a.own, a.worn, a.late = id, nil, own, {}, nil
			return not (c.badDisplay and c.badDisplay[id])
		end
		-- autoDress — в надетом: на модели своё (worn.own), как в игре. Загруженный без него свой персонаж
		-- на Forever остаётся голым: TryOn отвечает успехом, но ничего не надевает (проверено в игре). race —
		-- чужая раса на своём персонаже (c.badRace = { [раса] = true } — игра её не принимает).
		function actor.SetModelByUnit(a, unit, _, autoDress, _, _, _, race)
			a.unit, a.display, a.dressed, a.race, a.late = unit, nil, autoDress, race, nil
			a.worn = autoDress and { own = true } or {}
			return not (race and c.badRace and c.badRace[race])
		end
		function actor.ClearModel(a) a.display, a.unit, a.worn, a.race = nil, nil, {}, nil end
		-- c.lateDress — игра догружает свой персонаж после первого раздевания и снова одевает в своё.
		function actor.IsLoaded(a)
			if a.strip then a.worn, a.strip = {}, nil end
			if c.lateDress and a.unit and a.dressed and a.undressed > 0 and not a.late then
				a.late = true
				a.worn = { own = true }
			end
			return not c.modelStuck
		end
		-- c.lateUndress — раздевание игра применяет на следующем кадре (при следующем IsLoaded): надетое в
		-- том же кадре оно снимает.
		function actor.Undress(a)
			if c.lateUndress then a.strip = true else a.worn = {} end
			a.undressed = a.undressed + 1
		end
		-- c.tryLater = { [номер] = сколько раз «данные грузятся» }, c.tryRefuse = { [номер] = ответ };
		-- c.tryNoStick — на своём персонаже TryOn отвечает успехом, но ничего не надевает.
		function actor.TryOn(a, link, hand)
			local id = tonumber(tostring(link):match("^item:(%d+)$"))
			local later = c.tryLater and c.tryLater[id]
			if later and later > 0 then
				c.tryLater[id] = later - 1
				return 3
			end
			if c.tryRefuse and c.tryRefuse[id] then return c.tryRefuse[id] end
			if a.unit and (not a.dressed or c.tryNoStick) then return 0 end
			a.worn[id] = hand or true
			return 0
		end
		-- Облик предмета — номер предмета + 500000 (C_TransmogCollection.GetItemInfo ниже);
		-- c.sourceNoStick — и так на своём персонаже ничего не надевается.
		function actor.SetItemTransmogInfo(a, info, slot)
			local id = info.appearanceID - 500000
			if a.unit and c.sourceNoStick then return 0 end
			a.worn[id] = slot == 16 and "MAINHANDSLOT" or slot == 17 and "SECONDARYHANDSLOT" or true
			return 0
		end
		function actor.SetAlpha(a, alpha) a.alpha = alpha end
		-- Что на модели: номер предмета вместо облика предмета; c.noTransmogList — игра не говорит.
		function actor.GetItemTransmogInfoList(a)
			if c.noTransmogList then return nil end
			local list = {}
			for id in pairs(a.worn) do list[#list + 1] = { appearanceID = type(id) == "number" and id or 1 } end
			return list
		end
		-- c.modelBox — рамка модели { x1, y1, z1, x2, y2, z2 } (пока грузится, её можно менять);
		-- c.boxVectors — игра отдаёт её двумя векторами.
		function actor.GetActiveBoundingBox()
			local b = c.modelBox or { -0.3, -0.5, 0, 0.3, 0.5, 2 }
			if c.boxVectors then return { x = b[1], y = b[2], z = b[3] }, { x = b[4], y = b[5], z = b[6] } end
			return b[1], b[2], b[3], b[4], b[5], b[6]
		end
		function actor.GetScale() return 1 end
		function actor.SetYaw(a, yaw) a.yaw = yaw end
		function actor.Show(a) a.shown = true end
		return actor
	end
	return scene
end

-- Линии навыков профессий. В списке C_SkillInfo они стоят в разделе «Профессии» и дважды: под
-- номером профессии и под номером её линии (на Forever: Кулинария 185 и 2939), здесь — номер + 10000.
local PROFESSION_LINES = {
	[164] = true, [165] = true, [171] = true, [197] = true, [202] = true, [333] = true, [755] = true,
	[773] = true, [186] = true, [185] = true, [129] = true, [356] = true, [182] = true, [393] = true,
}

-- Список навыков персонажа, как его отдаёт C_SkillInfo.GetSkillLineInfo: разделы «Профессии» и
-- «Навыки», у заголовков свой номер и навык 0. Без c.skills список пуст (игра его ещё не загрузила);
-- c.skillsCollapsed = { [название раздела] = true } — свёрнутые разделы, их строк в списке нет.
local function SkillList(c)
	if not c.skills then return {} end
	local folded = c.skillsCollapsed or {}
	local ids = {}
	for id in pairs(c.skills) do ids[#ids + 1] = id end
	table.sort(ids)
	local out = {}
	for _, section in ipairs({ { 11, "Профессии", true }, { 6, "Навыки", false } }) do
		local head, title, profs = section[1], section[2], section[3]
		local rows = {}
		for _, id in ipairs(ids) do
			if (PROFESSION_LINES[id] == true) == profs then
				local name, rank = "навык " .. id, c.skills[id]
				rows[#rows + 1] = { skillID = id, name = name, isHeader = false, rank = rank, maxRank = 300 }
				if profs then
					rows[#rows + 1] = { skillID = id + 10000, name = name, isHeader = false, rank = rank, maxRank = 300 }
				end
			end
		end
		if #rows > 0 then
			out[#out + 1] = { skillID = head, name = title, isHeader = true, isCollapsed = folded[title] == true, rank = 0 }
			if not folded[title] then
				for _, row in ipairs(rows) do out[#out + 1] = row end
			end
		end
	end
	return out
end

-- Окружение клиента: всё, к чему аддон обращается как к глобалам.
local function Env(c)
	local w = c.world
	local env = {}
	env._G = env
	env.UIParent = NewFrame(c, "UIParent")
	env.UIParent.GetEffectiveScale = function() return 1 end
	env.bit = require("bit")
	env.debugprofilestop = function() return os.clock() * 1000 end
	env.GetTime = function() return w.now end
	env.GetServerTime = function() return SERVER0 + math.floor(w.now) + (c.clockSkew or 0) end
	env.time = function(t)
		if type(t) == "table" then return os.time(t) end
		return env.GetServerTime()
	end
	env.date = os.date
	-- Настройки игры клиента: c.cvars = { showTimestamps = "%H:%M " } и т. п.
	env.GetCVar = function(name) return c.cvars and c.cvars[name] end
	env.wipe = function(t) for k in pairs(t) do t[k] = nil end return t end
	env.tinsert = table.insert
	env.C_Timer = {
		After = function(s, fn) w:Schedule(w.now + s, fn, c) end,
		NewTicker = function(s, fn)
			local h = { cancelled = false }
			function h.Cancel() h.cancelled = true end
			local function tick()
				if h.cancelled then return end
				fn()
				w:Schedule(w.now + s, tick, c)
			end
			w:Schedule(w.now + s, tick, c)
			return h
		end,
	}
	env.CreateFrame = function(kind, name, _, template)
		local frame = NewFrame(c, name)
		if kind == "ModelScene" and not c.noModelScene then return ModelScene(c, frame) end
		if template == "ChatConfigCheckboxWithSwatchTemplate" then
			frame.CheckButton = NewFrame(c)
			frame.CheckButton.Text = NewFrame(c)
			frame.ColorSwatch = NewFrame(c)
			local texture = NewFrame(c)
			frame.ColorSwatch.GetNormalTexture = function() return texture end
		end
		return frame
	end
	env.GameTooltip = NewFrame(c, "GameTooltip")
	-- Группа игрока: c.party — остальные её участники (клиенты), c.raid — это рейд,
	-- c.partyLeader == false — лидер не я. Без c.party игрок один.
	env.UnitFullName = function(unit)
		if unit == "player" then return c.first, c.surname end
		local kind, index = tostring(unit):match("^(%a+)(%d+)$")
		local member = (kind == "party" or kind == "raid") and c.party and c.party[tonumber(index)]
		if member then return member.first, member.surname end
	end
	env.GetNumGroupMembers = function() return c.party and #c.party + 1 or 0 end
	env.IsInGroup = function() return c.party ~= nil end
	env.IsInRaid = function() return c.party ~= nil and c.raid == true end
	env.UnitIsGroupLeader = function() return c.party ~= nil and c.partyLeader ~= false end
	-- c.hideRealm — игра не называет реалм, как Forever с 19–20.11.2026: пустые ответы при входе.
	env.GetNormalizedRealmName = function() if c.hideRealm then return nil end return c.realm end
	env.GetRealmName = function() if c.hideRealm then return "" end return c.realm end
	-- Версия интерфейса: по умолчанию классическая, как у Forever; c.interface — другой клиент.
	env.GetBuildInfo = function() return "1.15.7", "60000", "Jan 1 2026", c.interface or 11507 end
	env.UnitFactionGroup = function() return c.faction end
	-- Участник группы — своим классом (у гостя без класса игра ничего не называет).
	env.UnitClass = function(unit)
		local kind, index = tostring(unit):match("^(%a+)(%d+)$")
		local member = (kind == "party" or kind == "raid") and c.party and c.party[tonumber(index)]
		if member then
			if member.class then return CLASS_LOCAL[member.class], member.class end
			return nil
		end
		return CLASS_LOCAL[c.class], c.class
	end
	env.UnitLevel = function() return c.level end
	-- Облик тела: c.display (по умолчанию 49, человек); c.hideHelm и c.hideCloak — скрытые шлем и плащ.
	env.C_PlayerInfo = { GetNativeDisplayID = function() return c.display or 49 end }
	-- Облик предмета для SetItemTransmogInfo: номер предмета + 500000; c.noSource = { [номер] = true } —
	-- облика нет.
	env.C_TransmogCollection = {
		GetItemInfo = function(item)
			if c.noSource and c.noSource[item] then return nil end
			return item, item + 500000
		end,
	}
	env.ItemUtil = { CreateItemTransmogInfo = function(source) return { appearanceID = source } end }
	env.ShowingHelm = function() return not c.hideHelm end
	env.ShowingCloak = function() return not c.hideCloak end
	-- Раса и пол: c.race (по умолчанию 1, человек) и c.sex (по умолчанию 2, мужской).
	env.UnitRace = function() return "Раса " .. (c.race or 1), "Race" .. (c.race or 1), c.race or 1 end
	env.UnitSex = function() return c.sex or 2 end
	-- Средний уровень предметов: по лучшим с сумками, надетых и для PvP; тест задаёт c.ilvl.
	env.GetAverageItemLevel = function() return c.ilvl or 0, c.ilvl or 0, c.ilvl or 0 end
	-- Надетое: тест задаёт c.gear = { [ячейка] = номер предмета }. Регион игры: 3 — EU.
	env.GetInventoryItemID = function(unit, slot) return unit == "player" and c.gear and c.gear[slot] or nil end
	env.GetCurrentRegion = function() return c.region or 3 end
	-- Сохранения в рейдах: c.saves = { { name, id, instance, progress, total, locked } }; ответ игры на
	-- RequestRaidInfo — событие UPDATE_INSTANCE_INFO. c.instance = { name, id } — подземелье, где игрок.
	env.GetNumSavedInstances = function() return c.saves and #c.saves or 0 end
	env.GetSavedInstanceInfo = function(i)
		local s = c.saves and c.saves[i]
		if not s then return nil end
		return s.name, s.id, s.reset or 86400, 9, s.locked ~= false, false, 0, true, 40, "40 игроков", s.total or 10,
			s.progress or 0, false, s.instance or 409
	end
	env.RequestRaidInfo = function()
		c.raidInfoAsks = (c.raidInfoAsks or 0) + 1
		w:Schedule(w.now + 0.2, function() c:Fire("UPDATE_INSTANCE_INFO") end, c)
	end
	env.GetInstanceInfo = function()
		local i = c.instance
		if not i then return c.zone or "", "none", 0, "", 0, 0, false, 0 end
		return i.name, "raid", 9, "40 игроков", 40, 0, false, i.id or 409
	end
	env.issecretvalue = function() return false end
	-- Ключ сообщения игры по его типу; тест задаёт свой c.gameMessages.
	env.GetGameMessageInfo = function(kind) return c.gameMessages and c.gameMessages[kind] end
	env.GetMaxPlayerLevel = function() return 60 end
	c.invites, c.partyInvites, c.whoQueries = {}, {}, {}
	env.InviteUnit = function(name) c.partyInvites[#c.partyInvites + 1] = name end
	env.IsMouseButtonDown = function(button) return c.mouseDown == button end
	env.GetCursorPosition = function() return 400, 300 end
	env.CanGuildInvite = function()
		if c.canInvite ~= nil then return c.canInvite end
		return c.guild ~= nil and c.rank <= 1
	end
	c.uninvites = {}
	env.CanGuildRemove = function()
		if c.canRemove ~= nil then return c.canRemove end
		return c.guild ~= nil and c.rank <= 1
	end
	-- Исключать и приглашать в гильдию Forever не даёт ни аддону, ни макросу: вызов записывается
	-- в c.forbidden и падает, как ADDON_ACTION_FORBIDDEN в игре. Команду игрок вводит сам —
	-- Client:GuildCommand; она и пишет c.invites и c.uninvites.
	c.forbidden = {}
	local function Forbidden(what)
		return function(name)
			c.forbidden[#c.forbidden + 1] = what .. " " .. tostring(name)
			error("ADDON_ACTION_FORBIDDEN " .. what)
		end
	end
	env.GuildInvite, env.GuildUninvite = Forbidden("GuildInvite"), Forbidden("GuildUninvite")
	env.C_FriendList = {
		SetWhoToUi = function(on) c.whoToUi = on end,
		SendWho = function(query)
			c.whoQueries[#c.whoQueries + 1] = query
			if c.whoTimeout then return end
			local rows = {}
			local Fold = c.ns.Util.Fold
			local token = query:match('g%-"([^"]+)"')
			-- Имя — строка в кавычках без префикса, как /who "Имя Фамилия" на Forever.
			local named = query:match('^"([^"]+)"$')
			local low, high = query:match(" (%d+)%-(%d+)$")
			for _, other in ipairs(w.clients) do
				if other.online and other.faction == c.faction and other.guild
					and c.ns.Util.GroupOf(other.realm) == c.ns.group
					and ((token and Fold(other.guild):find(Fold(token), 1, true))
						or (named and Fold(other.first .. " " .. other.surname):find(Fold(named), 1, true)))
					and (not low or (other.level >= tonumber(low) and other.level <= tonumber(high))) then
					rows[#rows + 1] = { fullName = Stamp(other), fullGuildName = other.guild, level = other.level, filename = other.class }
				end
			end
			-- whoRows: готовая выдача или функция (запрос, честная выдача) -> выдача.
			local results = rows
			if type(c.whoRows) == "function" then results = c.whoRows(query, rows) elseif c.whoRows then results = c.whoRows end
			w:Schedule(w.now + 0.1, function()
				c.whoResults = results
				c:Fire("WHO_LIST_UPDATE")
			end, c)
		end,
		GetNumWhoResults = function() return math.min(50, #(c.whoResults or {})), #(c.whoResults or {}) end,
		GetWhoInfo = function(i) return c.whoResults[i] end,
		-- Чёрный список игры: c.ignores — имена так, как их отдаёт GetIgnoreName. На Forever это
		-- «Имя Фамилия», и IsIgnored("Имя Фамилия") — true (проверено в игре 2026-11-27); другие
		-- формы тесты задают сами. IsIgnored сравнивает имя с записью байт в байт,
		-- IsIgnoredByGuid — по c.ignoredGuids. Менять список — Client:Ignore.
		GetNumIgnores = function() return #c.ignores end,
		GetIgnoreName = function(i) return c.ignores[i] end,
		IsIgnored = function(name)
			for _, n in ipairs(c.ignores) do
				if n == name then return true end
			end
			return false
		end,
		IsIgnoredByGuid = function(guid) return c.ignoredGuids[guid] == true end,
	}
	c.ignores, c.ignoredGuids = {}, {}
	env.SendWho = function(query) return env.C_FriendList.SendWho(query) end
	env.GetNumWhoResults = function() return env.C_FriendList.GetNumWhoResults() end
	env.GetWhoInfo = function(i)
		local row = env.C_FriendList.GetWhoInfo(i)
		return row.fullName, row.fullGuildName, row.level, "Человек", CLASS_LOCAL[row.filename], c.zone, row.filename
	end
	env.IsInGuild = function() return c.guild ~= nil end
	env.GetGuildInfo = function()
		if not c.guild then return nil end
		local g = w.guilds[c.guild]
		return c.guild, g.ranks[c.rank + 1], c.rank
	end
	-- Строки ростера. c.hideOffline — в окне гильдии снят «Показать всех»: игра отдаёт только
	-- тех, кто в игре, а GetNumGuildMembers по-прежнему считает всех. all — все строки.
	-- c.rosterHide — { ["Имя Фамилия"] = true }: сервер ещё не показал этому клиенту вступивших.
	local function Rows(all)
		local g = c.guild and w.guilds[c.guild]
		local rows = {}
		if not g then return rows end
		for _, o in ipairs(w.clients) do
			if o.guild == c.guild and not (c.rosterHide and c.rosterHide[o:Name()]) then
				rows[#rows + 1] = { full = Stamp(o), rank = o.rank, level = o.level, class = o.class, online = o.online, zone = o.zone, days = 0 }
			end
		end
		for _, m in ipairs(g.members) do
			rows[#rows + 1] = { full = m.full, rank = m.rank, level = m.level, class = m.class, online = m.online or false, days = m.days }
		end
		if c.hideOffline and not all then
			for i = #rows, 1, -1 do if not rows[i].online then table.remove(rows, i) end end
		end
		return rows
	end
	env.GetNumGuildMembers = function()
		local rows, on = Rows(true), 0
		for _, r in ipairs(rows) do if r.online then on = on + 1 end end
		return #rows, on, on
	end
	env.GetGuildRosterShowOffline = function() return not c.hideOffline end
	env.SetGuildRosterShowOffline = function(on) c.hideOffline = not on end
	-- Зажатый Ctrl: тест ставит c.ctrl перед нажатием клавиши в поле.
	env.IsControlKeyDown = function() return c.ctrl == true end
	env.GetGuildRosterInfo = function(i)
		local r = Rows()[i]
		if not r then return nil end
		local g = w.guilds[c.guild]
		return r.full, g.ranks[r.rank + 1], r.rank, r.level, CLASS_LOCAL[r.class], r.zone, "", "", r.online, 0, r.class
	end
	env.GetGuildRosterLastOnline = function(i)
		local r = Rows()[i]
		if not r or r.online then return nil end
		return 0, 0, math.floor(r.days or 0), 0
	end
	env.C_GuildInfo = {
		Invite = env.GuildInvite,
		Uninvite = env.GuildUninvite,
		GuildRoster = function() w:Schedule(w.now + 0.2, function() c:Fire("GUILD_ROSTER_UPDATE") end, c) end,
		-- Права звания rankOrder (с 1): таблица из 24 флагов, [22] — «офицер».
		GuildControlGetRankFlags = function(order)
			local g = c.guild and w.guilds[c.guild]
			assert(type(order) == "number" and order >= 1, "звания считаются с 1")
			local flags = {}
			for i = 1, 24 do flags[i] = false end
			if g and order <= #g.ranks then flags[22] = g.officers[order - 1] == true end
			return flags
		end,
	}
	env.C_ChatInfo = {
		RegisterAddonMessagePrefix = function() return true end,
		SendAddonMessage = function(prefix, msg, dist, target)
			assert(#msg <= 255, "сообщение длиннее 255 байт")
			if dist == "GUILD" and w:GuildRefused(c, prefix) then return 3 end
			return w:Deliver(c, dist, prefix, msg, target, false)
		end,
		SendAddonMessageLogged = function(prefix, msg, dist, target)
			assert(#msg <= 255, "сообщение длиннее 255 байт")
			if dist == "GUILD" and w:GuildRefused(c, prefix) then return 3 end
			return w:Deliver(c, dist, prefix, msg, target, true)
		end,
		InChatMessagingLockdown = function() return c.lockdown == true end,
	}
	env.GetChannelName = function(id)
		if type(id) == "number" then
			for name, n in pairs(c.joined) do if n == id then return n, name end end
			return 0, nil
		end
		return c.joined[id] or 0, id
	end
	-- Отказ во входе: канал остаётся в списке клиента с номером, выключенным (Forever 2026-11-14).
	local function Off(name)
		c.refusedJoins = (c.refusedJoins or 0) + 1
		if not c.joined[name] then
			c.nextChan = (c.nextChan or 4) + 1
			c.joined[name], c.joinedById[c.nextChan] = c.nextChan, name
		end
		c.channelDisabled = name
	end
	env.JoinChannelByName = function(name, password)
		-- Выключенный канал: до перезахода вход ничего не отправляет.
		if c.channelDisabled == name and c.joined[name] then return end
		-- channelLimbo: сервер отвечает YOU_LEFT и YOU_JOINED, а канала в списке клиента нет
		-- (журнал офицера 2026-11-29, после NOT_ALLOWED_IN_CHANNEL при входе в игру).
		if c.channelLimbo then
			c.joins = (c.joins or 0) + 1
			w:Schedule(w.now + 0.1, function()
				c:Fire("CHAT_MSG_CHANNEL_NOTICE", "YOU_LEFT", "", "", "0. " .. name, "", "", 0, 0, name)
				c:Fire("CHAT_MSG_CHANNEL_NOTICE", "YOU_JOINED", "", "", "0. " .. name, "", "", 0, 0, name)
			end, c)
			return
		end
		local ch = w.channels[name]
		-- Сервер держит игрока в канале, а клиент его потерял, или игрок забанен: вход отклоняется.
		if c.channelNotAllowed or (ch and ch.banned[c:Name()]) then
			Off(name)
			w:Schedule(w.now + 0.1, function() c:Fire("CHAT_MSG_CHANNEL_NOTICE", "NOT_ALLOWED_IN_CHANNEL", "", "", "0. " .. name, "", "", 0, 0, name) end, c)
			return
		end
		if ch and ch.password and password ~= ch.password then
			Off(name)
			w:Schedule(w.now + 0.1, function()
				c:Fire("CHANNEL_PASSWORD_REQUEST", name)
				c:Fire("CHAT_MSG_CHANNEL_NOTICE", "WRONG_PASSWORD", "", "", "0. " .. name, "", "", 0, 0, name)
			end, c)
			return
		end
		c.joins = (c.joins or 0) + 1
		c.nextChan = (c.nextChan or 4) + 1
		local id = c.nextChan
		c.joined[name], c.joinedById[id] = id, name
		w:Schedule(w.now + 0.1, function()
			-- Forever на вход в канал присылает YOU_CHANGED, а не YOU_JOINED (2026-11-14).
			c:Fire("CHAT_MSG_CHANNEL_NOTICE", "YOU_CHANGED", "", "", id .. ". " .. name, "", "", 0, id, name)
			w:ChanAdd(name, Stamp(c), c)
		end, c)
	end
	env.GetChannelList = function()
		local out = {}
		for id, name in pairs(c.joinedById) do out[#out + 1] = { id, name } end
		table.sort(out, function(a, b) return a[1] < b[1] end)
		local flat = {}
		for _, e in ipairs(out) do
			flat[#flat + 1], flat[#flat + 2], flat[#flat + 3] = e[1], e[2], c.channelDisabled == e[2]
		end
		return unpack(flat)
	end
	env.LeaveChannelByName = function(name)
		if c.channelDisabled == name then return end -- выключенный канал: до перезахода выход ничего не делает
		local id = c.joined[name]
		if id then c.joinedById[id] = nil end
		c.joined[name] = nil
		local ch = w.channels[name]
		local i = ch and MemberIndex(ch, c:Name())
		if i and ch.members[i].client == c then w:ChanRemove(name, c:Name()) end
	end
	env.ChannelUnban = function(name, who) return w:ChanOp(c, "unban", name, who) end
	env.DisplayChannelOwner = function(name) return w:ChanOp(c, "owner", name) end
	env.SetChannelPassword = function(name, password) return w:ChanOp(c, "password", name, password) end
	env.SendChatMessage = function(msg, kind, _, id)
		assert(#msg <= 255, "строка чата длиннее 255 байт")
		if kind == "CHANNEL" then return w:Say(c, msg, id) end
		if kind == "GUILD" or kind == "OFFICER" then return w:GuildSay(c, msg, kind) end
		if kind == "WHISPER" then return w:Whisper(c, msg, id) end
		error("SendChatMessage: " .. tostring(kind))
	end
	env.GetPlayerInfoByGUID = function(guid)
		for _, o in ipairs(w.clients) do
			if o:Guid() == guid then return CLASS_LOCAL[o.class], o.class end
		end
		local class = w.guidClass[guid]
		if class then return CLASS_LOCAL[class], class end
	end
	env.hooksecurefunc = function(name, fn, callback)
		if type(name) == "table" then
			local original = name[fn]
			c.hooks[fn] = c.hooks[fn] or {}
			table.insert(c.hooks[fn], callback)
			name[fn] = function(...)
				local result = original(...)
				callback(...)
				return result
			end
			return
		end
		if name == "SendWho" or name == "SendChatMessage" then
			local original = env[name]
			env[name] = function(...)
				local result = original(...)
				fn(...)
				return result
			end
		end
		c.hooks[name] = c.hooks[name] or {}
		table.insert(c.hooks[name], fn)
	end
	env.debugstack = function() return "Interface\\AddOns\\OtherAddon\\Sender.lua:42: вызов" end
	env.GetBindingKey = function(action) if action == "OPENCHAT" then return "ENTER" end end
	env.ClearOverrideBindings = function(owner)
		for k, b in pairs(c.bindings) do if b.owner == owner then c.bindings[k] = nil end end
	end
	env.SetOverrideBindingClick = function(owner, _, key, button)
		assert(not c.combat, "привязка в бою")
		c.bindings[key] = { owner = owner, button = button }
	end
	env.InCombatLockdown = function() return c.combat == true end
	env.IsShiftKeyDown = function() return c.shift == true end
	env.ChatFrame_RemoveChannel = function() end
	local function AddChatFilter(event, fn)
		c.filters[event] = c.filters[event] or {}
		table.insert(c.filters[event], fn)
	end
	-- SendTell: шёпот в штатном поле чата игры; c.tells — кому открыт.
	c.tells = {}
	env.ChatFrameUtil = {
		InsertLink = function() return false end,
		SendTell = function(name) c.tells[#c.tells + 1] = name end,
	}
	if c.chatFilterAPI == "modern" then
		env.ChatFrameUtil.AddMessageEventFilter = AddChatFilter
	else
		env.ChatFrame_AddMessageEventFilter = AddChatFilter
	end
	env.ChatFrame1EditBox = NewFrame(c, "ChatFrame1EditBox")
	env.ChatFrame2EditBox = NewFrame(c, "ChatFrame2EditBox")
	-- Открытое поле чата игры: c.activeChat (обычно nil — поле закрыто).
	env.ChatEdit_GetActiveWindow = function() return c.activeChat end
	env.DEFAULT_CHAT_FRAME = { editBox = env.ChatFrame1EditBox, AddMessage = function(_, text) c.printed[#c.printed + 1] = text end }
	-- Вкладки чата: 1 — основное окно, 2 — журнал боя; ещё вкладки заводит Client:ChatWindow.
	env.ChatFrame1 = env.DEFAULT_CHAT_FRAME
	env.ChatFrame2 = NewFrame(c, "ChatFrame2")
	env.COMBATLOG = env.ChatFrame2
	c.windows = { { name = "Общий", shown = true, docked = 1 }, { name = "Журнал боя", docked = 2 } }
	env.GetChatWindowInfo = function(i)
		local win = c.windows[i] or { name = "" }
		return win.name, 14, 1, 1, 1, 0, win.shown == true, false, win.docked
	end
	env.NUM_CHAT_WINDOWS = 10
	env.FCF_GetCurrentChatFrame = function() return c.currentChatFrame end
	c.createdWindows = {}
	env.FCF_GetNumActiveChatFrames = function()
		local count = 0
		for _, win in pairs(c.windows) do
			if win.shown or win.docked then count = count + 1 end
		end
		return count
	end
	env.FCF_CanOpenNewWindow = function()
		return env.FCF_GetNumActiveChatFrames() < env.NUM_CHAT_WINDOWS
	end
	env.FCF_OpenNewWindow = function(name, noDefaultChannels)
		assert(not c.combat, "создание вкладки в бою")
		c.createdWindows[#c.createdWindows + 1] = { name = name, noDefaultChannels = noDefaultChannels }
		for i = 3, env.NUM_CHAT_WINDOWS do
			local win = c.windows[i]
			if not win or not (win.shown or win.docked) then return c:ChatWindow(i, name), i end
		end
	end
	env.SlashCmdList = {}
	env.UISpecialFrames = {}
	env.RAID_CLASS_COLORS = {}
	env.CLASS_ICON_TCOORDS = { DRUID = { 0.74, 0.98, 0, 0.25 }, PALADIN = { 0, 0.25, 0.5, 0.75 } }
	env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
	-- Окно профессии (Crafters.lua): c.profession = { id, skill, max, recipes = { [номер] = изучен },
	-- linked — чужое окно по ссылке, npc — окно у НИП }. Client:OpenProfession открывает его.
	env.C_TradeSkillUI = {
		GetBaseProfessionInfo = function()
			local p = c.profession
			if not p then return { professionID = 0 } end
			return { professionID = p.id, professionName = "?", skillLevel = p.skill, maxSkillLevel = p.max }
		end,
		GetChildProfessionInfo = function()
			local p = c.profession
			return p and { skillLevel = p.skill, maxSkillLevel = p.max } or {}
		end,
		GetAllRecipeIDs = function()
			local out = {}
			for id in pairs(c.profession and c.profession.recipes or {}) do out[#out + 1] = id end
			table.sort(out)
			return out
		end,
		GetRecipeInfo = function(id)
			local p = c.profession
			local learned = p and p.recipes and p.recipes[id]
			local name = Wow.RECIPE_NAMES[id]
			if learned == nil and not name then return nil end
			return { recipeID = id, name = name, learned = learned == true, icon = Wow.RECIPES[id] and Wow.RECIPES[id].icon }
		end,
		GetRecipeOutputItemData = function(id)
			local r = Wow.RECIPES[id]
			return { itemID = r and r.item }
		end,
		GetRecipeSchematic = function(id)
			local slots = {}
			for _, x in ipairs(Wow.RECIPES[id] and Wow.RECIPES[id].reagents or {}) do
				slots[#slots + 1] = { reagents = { { itemID = x[1] } }, quantityRequired = x[2], required = not x[3] }
			end
			return { recipeID = id, reagentSlotSchematics = slots }
		end,
		IsTradeSkillLinked = function() return c.profession ~= nil and c.profession.linked == true end,
		IsTradeSkillGuild = function() return false end,
		IsTradeSkillGuildMember = function() return false end,
		IsNPCCrafting = function() return c.profession ~= nil and c.profession.npc == true end,
	}
	-- Навыки персонажа (Crafters.lua): c.skills = { [номер линии навыка] = навык }, список — SkillList.
	-- По номеру незнакомого навыка (и второй строки профессии) игра отвечает nil, как на Forever, а при
	-- c.skillsUnknown = "zero" — строкой с навыком 0. Client:Unlearn отказывается от профессии.
	env.C_SkillInfo = {
		GetNumSkillLines = function() return #SkillList(c) end,
		GetSkillLineInfo = function(i) return SkillList(c)[i] end,
		GetSkillLineInfoByID = function(id)
			local rank = c.skills and c.skills[id]
			if rank then return { skillID = id, name = "навык " .. id, isHeader = false, rank = rank, maxRank = 300 } end
			if c.skillsUnknown == "zero" then return { skillID = id, name = "?", isHeader = false, rank = 0, maxRank = 0 } end
			return nil
		end,
	}
	env.C_Spell = { GetSpellName = function(id) return Wow.RECIPE_NAMES[id] end }
	-- Заклинания персонажа (специализации профессий в Crafters.lua): c.spells = { [номер] = true }.
	-- c.noSpells — игра о заклинаниях не отвечает (IsPlayerSpell нет). Client:LearnSpell учит.
	if not c.noSpells then
		env.IsPlayerSpell = function(id) return c.spells ~= nil and c.spells[id] == true end
	end
	c.items = {} -- предметы, названия которых клиент уже догрузил
	c.itemLoads = 0
	local function ItemInfo(id)
		local name = c.items[id] and Wow.ITEM_NAMES[id]
		if not name then return nil end
		return name, "|Hitem:" .. id .. "|h[" .. name .. "]|h", 2, 20, Wow.ITEM_LEVEL[id] or 0, "Armor", "Mail", 1, "", 130000 + id, 100, 4, 3,
			Wow.ITEM_BIND[id] or 0
	end
	env.GetItemInfo = ItemInfo
	env.C_Item = {
		GetItemInfo = ItemInfo,
		GetItemNameByID = function(id) return c.items[id] and Wow.ITEM_NAMES[id] or nil end,
		GetItemIconByID = function(id) return Wow.ITEM_NAMES[id] and 130000 + id or nil end,
		RequestLoadItemDataByID = function(id)
			c.itemLoads = c.itemLoads + 1
			w:Schedule(w.now + 0.1, function()
				c.items[id] = true
				c:Fire("GET_ITEM_INFO_RECEIVED", id, Wow.ITEM_NAMES[id] ~= nil)
			end, c)
		end,
	}
	if c.noTradeSkill then env.C_TradeSkillUI = nil end
	env.ERR_GUILD_REMOVE_SS, env.ERR_GUILD_LEAVE_S, env.ERR_GUILD_JOIN_S = ERR_GUILD_REMOVE_SS, ERR_GUILD_LEAVE_S, ERR_GUILD_JOIN_S
	c.stubs = {}
	for k in pairs(env) do c.stubs[k] = true end
	return setmetatable(env, { __index = _G })
end

-- opts: first, surname, realm, faction, guild, rank, class, level, zone, config (поля Config
-- поверх Config.lua), chatFilterAPI ("modern" — только ChatFrameUtil, иначе старый API),
-- db (сохранения прежнего клиента), reload (перезагрузка интерфейса, а не вход персонажа),
-- version (номер аддона вместо Config.VERSION; по умолчанию world.version, если он задан, —
-- кроме клиентов 0.9).
function World:Client(opts)
	local version = opts.version or (not opts.legacy and self.version) or nil
	if version then
		local config = { VERSION = version }
		for k, v in pairs(opts.config or {}) do config[k] = v end
		opts = setmetatable({ config = config }, { __index = opts })
	end
	local c = setmetatable({
		world = self, first = opts.first, surname = opts.surname, realm = opts.realm or "CAMWOWUS2Realm7PvE",
		faction = opts.faction or "Alliance", guild = opts.guild, rank = opts.rank or 3, class = opts.class or "MAGE",
		level = opts.level or 60, ilvl = opts.ilvl, gear = opts.gear, display = opts.display, hideHelm = opts.hideHelm, hideCloak = opts.hideCloak, race = opts.race, sex = opts.sex, zone = opts.zone or "Штормград", online = true, clockSkew = opts.clockSkew,
		chatFilterAPI = opts.chatFilterAPI, noTradeSkill = opts.noTradeSkill, interface = opts.interface,
		skills = opts.skills, spells = opts.spells, noSpells = opts.noSpells, hideRealm = opts.hideRealm,
		noModelScene = opts.noModelScene,
		handlers = {}, filters = {}, printed = {}, joined = {}, joinedById = {},
		named = {}, hooks = {}, bindings = {},
	}, Client)
	c.env = Env(c)
	c.env.ChillzoneDB = opts.db
	c.ns = {}
	for _, f in ipairs(T.tocFiles()) do
		if (not f:find("^libs/") or f == "libs/Ed25519.lua")
			and not (opts.legacy and (f == "Issuers.lua" or f == "IssuerRevocations.lua" or f == "UnionAuthority.lua" or f == "TrustCatalog.lua" or f == "Online.lua" or f == "Pull.lua" or f == "Channel.lua" or f == "Groups.lua" or f == "Raids.lua" or f == "Crafters.lua" or f == "Wishes.lua")) then
			if opts.legacy and (f == "Config.lua" or f == "Util.lua" or f == "Security.lua" or f == "Relay.lua" or f == "Census.lua") then
				local chunk = assert(loadfile(T.ROOT .. "/tests/legacy/0.9/" .. f))
				setfenv(chunk, c.env)("Chillzone", c.ns)
			else
				T.load({ f }, c.env, c.ns)
			end
			if f == "Config.lua" then
				for k, v in pairs(opts.config or {}) do c.ns.Config[k] = v end
			end
		end
	end
	self.clients[#self.clients + 1] = c
	c:Fire("ADDON_LOADED", "Chillzone")
	c:Fire("PLAYER_LOGIN")
	-- Клиент 0.9 читает настройку «делиться зонами»; у вышедших версий она включена, пока игрок её
	-- не выключил. Новый Core её больше не заводит.
	if opts.legacy and c.ns.char and c.ns.char.shareZones == nil then c.ns.char.shareZones = true end
	-- Вход персонажа или перезагрузка интерфейса (opts.reload).
	c:Fire("PLAYER_ENTERING_WORLD", not opts.reload, opts.reload == true)
	return c
end

function Client:Fire(event, ...)
	for _, f in ipairs(self.handlers[event] or {}) do
		local fn = f.scripts.OnEvent
		if fn then fn(f, event, ...) end
	end
end

function Client:Name()
	return self.first .. " " .. self.surname
end

-- Открыть окно профессии: p — { id, skill, max, recipes = { [номер] = изучен }, linked, npc }.
-- Аддон читает его через полсекунды после события: нужно World:Run.
function Client:OpenProfession(p)
	self.profession = p
	self:Fire("TRADE_SKILL_SHOW")
end

function Client:CloseProfession()
	self.profession = nil
	self:Fire("TRADE_SKILL_CLOSE")
end

-- Отказаться от профессии (линии навыка id) в окне навыков персонажа.
function Client:Unlearn(id)
	self.skills[id] = nil
	self:Fire("SKILL_LINES_CHANGED")
end

-- Выучить заклинание у наставника (on = false — забыть): игра сообщает об этом событиями.
function Client:LearnSpell(id, on)
	self.spells = self.spells or {}
	self.spells[id] = on ~= false or nil
	self:Fire("LEARNED_SPELL_IN_TAB", id, 1)
	self:Fire("SPELLS_CHANGED")
end

function Client:Guid()
	return "Player-" .. self.first .. "-" .. self.surname
end

-- Добавить имя в чёрный список игры (off — убрать), как /ignore: игра сообщает событием.
function Client:Ignore(name, off)
	for i = #self.ignores, 1, -1 do
		if self.ignores[i] == name then table.remove(self.ignores, i) end
	end
	if not off then self.ignores[#self.ignores + 1] = name end
	self:Fire("IGNORELIST_UPDATE")
end

-- Вызвать пост-хуки, поставленные аддоном через hooksecurefunc(name, ...).
function Client:CallHooks(name, ...)
	for _, fn in ipairs(self.hooks[name] or {}) do fn(...) end
end

-- Нажатие клавиши: пока fn выполняется, сервер принимает текст в канал.
function Client:Hardware(fn, ...)
	local was = self.hardware
	self.hardware = true
	local ok, res = pcall(fn, ...)
	self.hardware = was
	if not ok then error(res, 0) end
	return res
end

-- Слэш-команда ищется, как в игре: по глобалам SLASH_<ключ><n>, которые завёл аддон.
-- Её выполняет Enter в игровом чате — это нажатие клавиши.
function Client:Slash(cmd, text)
	for key, fn in pairs(self.env.SlashCmdList) do
		local i = 1
		while rawget(self.env, "SLASH_" .. key .. i) do
			if rawget(self.env, "SLASH_" .. key .. i) == cmd then return self:Hardware(fn, text or "") end
			i = i + 1
		end
	end
	error("нет слэш-команды " .. cmd)
end

-- Команда гильдии, которую игрок ввёл в чате сам: "/gremove Имя Фамилия" или "/ginvite ...".
-- Без права игры команда молча ничего не делает, как в игре. Исключение проходит сразу, а
-- приглашённый вступает, когда примет приглашение (World:Join).
function Client:GuildCommand(text)
	local cmd, name = text:match("^(/%a+) (.+)$")
	if cmd == "/gremove" then
		if not self.env.CanGuildRemove() then return false end
		self.uninvites[#self.uninvites + 1] = name
		return self.world:Uninvite(self.guild, name, self)
	elseif cmd == "/ginvite" then
		if not self.env.CanGuildInvite() then return false end
		self.invites[#self.invites + 1] = name
		return true
	end
	error("неизвестная команда гильдии " .. tostring(text))
end

-- Enter в поле ввода (окно Chillzone, вкладка чата): нажатие клавиши.
function Client:Press(box)
	return self:Hardware(box.scripts.OnEnterPressed, box)
end

-- Выход из игры: сервер выводит персонажа из каналов (keepChannels — перезагрузка интерфейса,
-- в каналах он остаётся, см. World:Reload).
function Client:Logout(keepChannels)
	self.online = false
	for i, c in ipairs(self.world.clients) do
		if c == self then
			table.remove(self.world.clients, i)
			break
		end
	end
	if keepChannels then return end
	for name, ch in pairs(self.world.channels) do
		local i = MemberIndex(ch, self:Name())
		if i and ch.members[i].client == self then self.world:ChanRemove(name, self:Name()) end
	end
end

-- Перезагрузка интерфейса: тот же персонаж с теми же сохранениями; в каналах игры он остаётся,
-- клиент их помнит (номера те же), уведомлений о входе нет. Флаги отказов сервера — те же.
function World:Reload(old)
	old:Logout(true)
	local c = self:Client({ first = old.first, surname = old.surname, realm = old.realm, faction = old.faction,
		guild = old.guild, rank = old.rank, class = old.class, level = old.level, ilvl = old.ilvl, gear = old.gear, display = old.display, hideHelm = old.hideHelm, hideCloak = old.hideCloak, race = old.race, sex = old.sex,
		db = old.ns.db, reload = true,
		hideRealm = old.hideRealm, noModelScene = old.noModelScene })
	c.joined, c.joinedById, c.nextChan = old.joined, old.joinedById, old.nextChan
	c.channelDeaf, c.channelRefused = old.channelDeaf, old.channelRefused
	c.channelDisabled, c.channelNotAllowed = old.channelDisabled, old.channelNotAllowed -- /reload не помогает
	for _, ch in pairs(self.channels) do
		local i = MemberIndex(ch, c:Name())
		if i and ch.members[i].client == old then ch.members[i].client = c end
	end
	return c
end

-- Вкладка чата игры номер i (3 и дальше) с названием name, пристыкованная к основному окну;
-- closed — вкладку закрыли, название у окна осталось. Строки вкладки — в lines возвращённого окна.
function Client:ChatWindow(i, name, closed)
	local key, env = "ChatFrame" .. i, self.env
	local f = rawget(env, key)
	if not f then
		f = NewFrame(self, key)
		env[key], self.stubs[key] = f, true
	end
	if i > env.NUM_CHAT_WINDOWS then env.NUM_CHAT_WINDOWS = i end
	self.windows[i] = { name = name, shown = not closed, docked = not closed and i or nil }
	return f
end

-- Строки, которые клиент вывел в чат и которые содержат text.
function Client:Saw(text)
	local n = 0
	for _, line in ipairs(self.printed) do
		if line:find(text, 1, true) then n = n + 1 end
	end
	return n
end

-- Глобалы, которые аддон создал сам (кроме разрешённых).
function Client:Leaks()
	local out = {}
	for k in pairs(self.env) do
		if not self.stubs[k] and k ~= "ChillzoneDB" and not tostring(k):find("^SLASH_CHILLZONE") then out[#out + 1] = tostring(k) end
	end
	table.sort(out)
	return out
end

-- Ранг name в guild, который подтверждает свежий сертификат (глава — 0), или nil.
function Wow.CertRank(ns, guild, name)
	local c = ns.Security.Member(guild, name)
	if c and ns.Security.Level(c) > 1 then return c.role == "leader" and 0 or c.rank end
	return nil
end

Wow.SERVER0 = SERVER0

-- Клиент прежней версии с выключенной настройкой «делиться зонами»: привет без флага зон, в
-- выборах репортёра себя считает не делящимся, отчёт без зон. Новые клиенты зонами делятся всегда,
-- а такой привет по-прежнему уступает выборы.
function Wow.ZonesOff(cl)
	local Codec = cl.ns.Codec
	local hello, pick, shareable = Codec.EncodeHello, Codec.PickReporter, Codec.Shareable
	Codec.EncodeHello = function(version, _, ...) return hello(version, false, ...) end
	Codec.PickReporter = function(me, _, ...) return pick(me, false, ...) end
	Codec.Shareable = function(r) return shareable(r, false) end
	cl.ns.Census.SendHello()
end

-- Номер вышедшей версии без помощников репортёра (Config.LAST_WITHOUT_HELPERS) и следующий за ним.
-- Номер аддона в ветке может совпадать с вышедшим: тогда помощников нет, и тестам помощников нужны
-- клиенты с номером выше (World.version или opts.version).
do
	local config = T.load({ "Config.lua" }).Config
	local head, tail = config.LAST_WITHOUT_HELPERS:match("^(.-)(%d+)$")
	Wow.RELEASED_VERSION = config.LAST_WITHOUT_HELPERS
	Wow.HELPER_VERSION = head .. (tonumber(tail) + 1)
end

return Wow
