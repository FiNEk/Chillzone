-- Chillzone: расписание рейдов. Глава, офицер или связной («Ветеран») гильдии объединения
-- заранее объявляет рейд: что, когда, кого ищем. Рейд живёт отдельно от обычного объявления
-- (Groups.lua): у автора одно объявление и один рейд.
--
-- Рейд G2 подписывается и расходится, как карточка мастера, только в конверте строки чата
-- (Codec.WrapRaid): S1 по GUILD своей гильдии и через реле остальным (режим P). Реле, репортёры и
-- чат 0.20.1 и старше пересылают конверт как строку и молча отбрасывают. Право планировать —
-- роль в сертификате подписи (глава, офицер, связной), подтверждённая не раньше AUTH_ROLE_TTL до
-- подписи: подпись рядового получатели отбрасывают. Порядок пакетов автора — по времени и номеру
-- подписи S1, отменённый рейд (X) старым пакетом не вернуть.
--
-- Получатели хранят рейд в ns.store до начала и ещё RAIDS_AFTER: он виден и после /reload, и
-- когда автор не в игре. Вошедший просит объявления запросом GQ (Groups.lua): автор повторяет
-- свой рейд, а репортёр отдаёт сохранённые рейды тех, кто не в игре, пакетом GS по GUILD —
-- подписанным пакетом автора, который получатель проверяет как обычно. Автор повторяет рейд раз в
-- RAIDS_EVERY минут и после входа.
--
-- Сохранение: рейд, в названии которого есть название сохранения автора (GetSavedInstanceInfo),
-- несёт номер инстанса и сохранения. Номер игроку не показывается: по нему клиент сравнивает
-- со своими сохранениями и пишет «вы в этом рейде» или «сохранены в другом».
--
-- Прошлый состав: на каждом убитом боссе рейда клиент запоминает, кто с ним в рейде (только
-- у себя, по сети имена не идут). У своего рейда автор видит прошлый состав этого подземелья и
-- зовёт тех, кто в игре, одной кнопкой. Приглашение — только из щелчка.
local ADDON, ns = ...

local U = ns.Util
local C = ns.Config
local Codec = ns.Codec
local L = ns.L

local Raids = {}
ns.Raids = Raids

Raids.CAPS = { 10, 20, 25, 40 }
Raids.PLANNERS = { leader = true, officer = true, rank = true }

local saved -- ns.char.raids: { mine, sentAt, rosters = { [название подземелья] = { name, at, members } } }
local store -- ns.store.raids: { list = { [ключ автора] = рейд }, closed = { [ключ автора] = { at, seq } } }
local myWire -- последний подписанный пакет моего рейда: им отвечаю на GQ
local sealing, dirty = false, false
local firstAt -- после входа свой рейд уходит не раньше
local lastPlan = -1e9
local lastServe, lastServeMine = -1e9, -1e9
local saves = {} -- мои сохранения в рейдах: { name, id, instance, progress, total, reset }
local told = {} -- [ключ автора] = true: в журнал уже написано, что его рейд не принят без права
local guildKey -- гильдия, при которой собрано расписание

Raids.stats = { heard = 0, stale = 0, rights = 0, served = 0 }

local function Changed()
	ns.Fire("GROUPS")
end

local function Stamp(wire)
	local at, seq = (type(wire) == "string" and wire or ""):match("^S1~[%w_-]+~(%d+)~(%d+)~")
	return tonumber(at), tonumber(seq)
end

local function Newer(at, seq, than)
	return not than or at > than.at or (at == than.at and seq > than.seq)
end

local function Count()
	local n = 0
	for _ in pairs(store and store.list or {}) do n = n + 1 end
	return n
end

-- Название подземелья в названии рейда: «Огненные Недра, второй заход» — тот же рейд.
local function Matches(title, place)
	local t, n = U.Fold(title or ""), U.Fold(place or "")
	return n ~= "" and t:find(n, 1, true) ~= nil
end

---------------------------------------------------------------------------
-- Право планировать
---------------------------------------------------------------------------
-- Подпись сертификатом c в момент at: роль главы, офицера или связного подтверждена не раньше
-- AUTH_ROLE_TTL до подписи (сертификат обновляется, пока владелец в игре).
local function Planner(c, at)
	return c ~= nil and Raids.PLANNERS[c.role] == true and type(c.issued) == "number"
		and at - c.issued <= C.AUTH_ROLE_TTL and at >= c.issued - 60
end

-- Могу ли я планировать рейды: моё звание в гильдии и сертификат.
function Raids.CanPlan()
	return Raids.PLANNERS[ns.MyTrust() or ""] == true
end

---------------------------------------------------------------------------
-- Сохранения
---------------------------------------------------------------------------
local function ReadSaves()
	local out = {}
	if type(GetNumSavedInstances) ~= "function" or type(GetSavedInstanceInfo) ~= "function" then return out end
	local ok, n = pcall(GetNumSavedInstances)
	for i = 1, ok and tonumber(n) or 0 do
		local got, name, id, reset, _, locked, _, _, isRaid, _, _, total, progress, _, instance = pcall(GetSavedInstanceInfo, i)
		if got and type(name) == "string" and name ~= "" and isRaid and locked and tonumber(id) then
			out[#out + 1] = {
				name = name, id = tonumber(id), reset = tonumber(reset) or 0, progress = tonumber(progress) or 0,
				total = tonumber(total) or 0, instance = tonumber(instance) or 0,
			}
		end
	end
	return out
end

function Raids.Saves()
	return saves
end

-- Моё сохранение в подземелье рейда с этим названием или nil.
local function SaveFor(title)
	for _, s in ipairs(saves) do
		if Matches(title, s.name) then return s end
	end
end

-- Сохранение моего рейда: моё сохранение в его подземелье. true — изменилось.
local function RefreshLock()
	local mine = saved and saved.mine
	if not mine then return false end
	local s = SaveFor(mine.title)
	local lock = s and { instance = s.instance, id = s.id, progress = s.progress, total = s.total } or nil
	local old = mine.lock
	if Codec.EncodeRaidLock(old) == Codec.EncodeRaidLock(lock) then return false end
	mine.lock = lock
	return true
end

-- Я и рейд e: "in" — сохранён в этом же рейде, "other" — в другом рейде того же подземелья, nil —
-- не сохранён. Сравнение по номеру инстанса и сохранения, без номера — по названию подземелья.
function Raids.SaveState(e)
	for _, s in ipairs(saves) do
		local lock = e.lock
		local same = (lock and lock.instance > 0 and s.instance == lock.instance) or Matches(e.title, s.name)
		if same then
			if lock and lock.id == s.id then return "in" end
			return "other"
		end
	end
	return nil
end

-- Сохранения одной строкой: сравнить прочитанное с прежним.
local function SavesText(list)
	local out = {}
	for _, s in ipairs(list) do out[#out + 1] = ("%s:%d:%d:%d:%d"):format(s.name, s.instance, s.id, s.progress, s.total) end
	return table.concat(out, "|")
end

-- UPDATE_INSTANCE_INFO приходит часто (смена зоны, ответ на RequestRaidInfo): вкладку
-- перерисовываем, только когда сохранения правда другие.
local function SavesUpdated()
	local before = SavesText(saves)
	saves = ReadSaves()
	if RefreshLock() then dirty = true end
	-- Прошлый состав живёт, пока живо сохранение: подземелье сброшено — состав уже не тот.
	if saved then
		local now = ns.ServerTime()
		for k, r in pairs(saved.rosters) do
			if now - (r.at or 0) > 3600 and not SaveFor(r.name) then saved.rosters[k] = nil end
		end
	end
	if SavesText(saves) ~= before then Changed() end
end

local function AskSaves()
	if type(RequestRaidInfo) == "function" then pcall(RequestRaidInfo) end
end

---------------------------------------------------------------------------
-- Рейды других
---------------------------------------------------------------------------
local function Drop(key)
	if not store or not store.list[key] then return false end
	store.list[key] = nil
	return true
end

-- Самый далёкий по началу рейд: его вытесняет новый, когда хранилище полно.
local function Furthest()
	local key, start
	for k, e in pairs(store.list) do
		if not start or e.start > start then key, start = k, e.start end
	end
	return key
end

function Raids.Receive(msg, _, dist, ctx)
	if dist ~= "GUILD" and dist ~= "RELAY" and dist ~= "STORE" then return end
	local c = ctx and ctx.authenticated and ctx.certificate
	if not c or not store or not ns.IsMember() then return end
	local r = Codec.DecodeRaid(msg)
	if not r or not U.IsMemberGuild(r.guild) then return end
	local key, name = c.key, U.Display(c.name)
	if not key or key == ns.myKey or U.GuildKey(c.guild) ~= U.GuildKey(r.guild) then return end
	local own, theirs = U.GuildKey(ns.MyGuild()), U.GuildKey(r.guild)
	if dist == "GUILD" and theirs ~= own then return end -- по GUILD пишут только согильдийцы
	if dist == "RELAY" and theirs == own then return end -- своя гильдия приходит напрямую
	local at, seq = Stamp(ctx.wire)
	if not at then return end
	Raids.stats.heard = Raids.stats.heard + 1
	local old = store.list[key]
	if not Newer(at, seq, store.closed[key]) or not Newer(at, seq, old) then
		Raids.stats.stale = Raids.stats.stale + 1
		return
	end
	local via = dist == "GUILD" and "своя гильдия" or dist == "RELAY" and "реле" or "сохранённый"
	if r.mode == "X" then
		store.closed[key] = { at = at, seq = seq }
		if Drop(key) then
			ns.Log("рейды: %s <%s> отменил рейд (%s)", name, r.guild, via)
			Changed()
		end
		return
	end
	if not Planner(c, at) then
		Raids.stats.rights = Raids.stats.rights + 1
		if not told[key] then
			told[key] = true
			ns.Log("рейды: рейд %s <%s> не принят: в подписи нет роли главы, офицера или связного (%s)", name, r.guild, via)
		end
		return
	end
	if ns.store.ignore[key] then
		if Drop(key) then Changed() end
		return
	end
	if ns.ServerTime() >= r.start + C.RAIDS_AFTER then return end
	if not old and Count() >= C.RAIDS_MAX then
		local far = Furthest()
		if not far or store.list[far].start <= r.start then return end
		Drop(far)
	end
	if not old or old.id ~= r.id then
		ns.Log("рейды: рейд %s <%s> принят (%s)", name, r.guild, via)
	end
	r.key, r.name, r.at, r.seq, r.wire, r.cert = key, name, at, seq, ctx.wire, c.raw
	store.list[key] = r
	Changed()
end
ns.Comm.On("G2", Raids.Receive)

-- Сохранённый рейд от согильдийца в ответ на GQ: подписанный пакет автора.
ns.Comm.On("GS", function(msg, sender, dist)
	if dist ~= "GUILD" or ns.IsMe(sender) or not ns.IsMember() or not store then return end
	local wire = msg:match("^GS~(S1~.+)$")
	if not wire then return end
	ns.Security.Open(wire, sender, function(inner, c)
		local raid = Codec.UnwrapRaid(inner)
		if raid then Raids.Receive(raid, c.name, "STORE", { authenticated = true, certificate = c, wire = wire, wrapped = true }) end
	end, true, true)
end)

-- Рейды других, которые ещё не прошли: гильдия в объединении, автор не в игноре. По началу.
-- Пускают ли меня в рейд e: первое — мой уровень ниже нужного, второе — уровень предметов ниже нужного.
function Raids.Fits(e)
	local level = UnitLevel("player") or 0
	local short = (e.min or 0) > 0 and level < e.min
	local low = (e.minIlvl or 0) > 0 and ns.Groups.MyIlvl() < e.minIlvl
	return short, low
end

-- Виден ли рейд при фильтрах доски only (Groups.Only): role — есть место под одну из моих ролей,
-- fit — пускают уровень персонажа и предметов и я не сохранён в другом рейде того же подземелья.
function Raids.Shown(e, only)
	if not only then return true end
	if only.role and not ns.Groups.RoomForMe(e, ns.Groups.MyRoles()) then return false end
	if only.fit then
		local short, low = Raids.Fits(e)
		if short or low or Raids.SaveState(e) == "other" then return false end
	end
	return true
end

-- Расписание по времени сбора, без своего рейда. only — фильтры доски (Raids.Shown), nil — все.
function Raids.List(only)
	local out, now = {}, ns.ServerTime()
	for key, e in pairs(store and store.list or {}) do
		if U.IsMemberGuild(e.guild) and not ns.store.ignore[key] and now < e.start + C.RAIDS_AFTER
			and Raids.Shown(e, only) then
			out[#out + 1] = e
		end
	end
	table.sort(out, function(a, b)
		if a.start ~= b.start then return a.start < b.start end
		return a.key < b.key
	end)
	return out
end

function Raids.Get(key)
	return store and store.list[key]
end

-- Сколько рейдов в расписании, считая свой.
function Raids.Count()
	return #Raids.List() + (Raids.Mine() and 1 or 0)
end

-- Согильдиец, которого нет в свежем ростере, ушёл из гильдии: его рейд не показывается.
ns.On("ROSTER", function()
	if not store or not ns.Roster.Fresh() then return end
	local own, changed = U.GuildKey(ns.MyGuild()), false
	for key, e in pairs(store.list) do
		if U.GuildKey(e.guild) == own and ns.Roster.byKey[key] == nil then
			ns.Log("рейды: рейд %s <%s> убран: его нет в ростере", e.name, e.guild)
			Drop(key)
			changed = true
		end
	end
	if changed then Changed() end
end)

---------------------------------------------------------------------------
-- Мой рейд
---------------------------------------------------------------------------
function Raids.Mine()
	return saved and saved.mine
end

-- Сколько записано вместе с автором. Запись заранее — следующим этапом.
function Raids.Size()
	return 1
end

local function Seal(msg, prio, done)
	local inner = msg and Codec.WrapRaid(msg)
	if not inner then return false, "failed" end
	return ns.Security.Seal(inner, function(wire, failed)
		if wire then
			ns.Comm.Send("GUILD", wire, { prio = prio, key = "raids:mine" })
			ns.Relay.Out("P", wire)
		end
		done(wire, failed)
	end)
end

local function Broadcast(prio)
	local mine, guild = saved and saved.mine, ns.MyGuild()
	if not mine or not guild then return false, "failed" end
	local _, class = UnitClass("player")
	local msg = Codec.EncodeRaid({
		mode = "R", id = mine.id, guild = guild, class = class, level = UnitLevel("player") or 0, start = mine.start,
		size = Raids.Size(), cap = mine.cap, roles = mine.roles, min = mine.min, minIlvl = mine.minIlvl,
		title = mine.title, note = mine.note, lock = mine.lock,
	})
	local id, first = mine.id, myWire == nil
	sealing, dirty = true, false
	local ok, why = Seal(msg, prio, function(wire, failed)
		sealing = false
		if not saved.mine or saved.mine.id ~= id then return end -- отменили, пока шла подпись
		if not wire then
			dirty = true
			ns.Log("рейды: свой рейд не подписан: %s", tostring(failed))
			return
		end
		myWire = wire
		if first then ns.Log("рейды: свой рейд ушёл гильдии и реле") end
	end)
	if not ok then
		sealing, dirty = false, true
		return false, why
	end
	saved.sentAt = ns.ServerTime()
	return true
end

-- Сколько секунд до нового рейда (0 — можно сейчас).
function Raids.PlanWait()
	return math.max(0, math.ceil(lastPlan + C.RAIDS_PLAN_GAP - ns.Now()))
end

local function Bounded(v, lo, hi)
	local n = math.floor(tonumber(v) or lo)
	if n ~= n or n < lo then return lo end
	return math.min(hi, n)
end

-- Запланировать рейд или изменить свой. spec: { title, start (серверное время), cap, roles = { t, h, d },
-- min, minIlvl, note }. true или false, причина: rights, nocert, title, start, wait (и секунды), failed.
function Raids.Plan(spec)
	if not saved then return false, "failed" end
	if not ns.IsMember() or not Raids.CanPlan() then return false, "rights" end
	if not ns.Security.MyCertificate() then return false, "nocert" end
	local title = Codec.GroupText(spec.title, Codec.GROUP_TITLE)
	if title == "" then return false, "title" end
	local old, now = saved.mine, ns.ServerTime()
	local start = math.floor(tonumber(spec.start) or 0)
	local same = old and old.start == start
	if not same and (start < now - C.RAIDS_LATE or start > now + C.RAIDS_AHEAD) then return false, "start" end
	if not old then
		local wait = Raids.PlanWait()
		if wait > 0 then return false, "wait", wait end
	end
	local roles = spec.roles or {}
	saved.mine = {
		id = old and old.id or now, guild = ns.MyGuild(), title = title, start = start, cap = Bounded(spec.cap, 2, Codec.GROUP_CAP),
		roles = { t = Bounded(roles.t, 0, Codec.GROUP_CAP), h = Bounded(roles.h, 0, Codec.GROUP_CAP), d = Bounded(roles.d, 0, Codec.GROUP_CAP) },
		min = Bounded(spec.min, 0, 255), minIlvl = Bounded(spec.minIlvl, 0, Codec.GROUP_ILVL),
		note = Codec.GroupText(spec.note, Codec.GROUP_NOTE), lock = old and old.lock or nil,
	}
	if not old then lastPlan = ns.Now() end
	RefreshLock()
	ns.Log("рейды: %s рейд «%s»", old and "изменён" or "запланирован", title)
	-- Новый рейд уходит сразу, правка — не чаще RAIDS_UPDATE_GAP (Tick).
	if not old and not sealing then
		Broadcast(true)
	else
		dirty = true
	end
	Changed()
	return true
end

-- Отменить свой рейд: он пропадает у остальных сразу.
function Raids.Cancel()
	local mine = saved and saved.mine
	if not mine then return false end
	saved.mine, myWire, dirty = nil, nil, false
	local guild = ns.MyGuild()
	local msg = guild and ns.IsMember() and Codec.EncodeRaid({ mode = "X", id = mine.id, guild = guild })
	if msg then Seal(msg, true, function() end) end
	ns.Log("рейды: свой рейд «%s» отменён", mine.title)
	Changed()
	return true
end

-- Через сколько секунд уйдёт правка своего рейда (0 — правки нет или уйдёт с ближайшей проверкой).
function Raids.UpdateWait()
	if not dirty or not saved or not saved.mine then return 0 end
	return math.max(0, math.ceil((saved.sentAt or 0) + C.RAIDS_UPDATE_GAP - ns.ServerTime()))
end

---------------------------------------------------------------------------
-- Прошлый состав
---------------------------------------------------------------------------
-- Босс убит в рейде: кто сейчас со мной в рейде, тот сохранён вместе со мной.
local function BossKilled()
	if not saved or not (IsInRaid and IsInRaid()) or type(GetInstanceInfo) ~= "function" then return end
	local ok, place = pcall(GetInstanceInfo)
	if not ok or type(place) ~= "string" or place == "" then return end
	local k = U.Fold(place)
	local r = saved.rosters[k] or { name = place, members = {} }
	r.at = ns.ServerTime()
	local n = GetNumGroupMembers and GetNumGroupMembers() or 0
	for i = 1, n do
		local unit = "raid" .. i
		local first, realm = UnitFullName(unit)
		if type(first) == "string" and first ~= "" then
			local full = U.ParsePlayer(first, realm, ns.realm)
			local key = U.Key(full)
			if key and key ~= ns.myKey then
				local _, class = UnitClass(unit)
				r.members[key] = { name = U.Display(full), class = type(class) == "string" and class or nil }
			end
		end
	end
	saved.rosters[k] = r
	AskSaves() -- сохранение появится в ответе игры
	ns.Log("рейды: босс убит в «%s», в прошлом составе %d", place, Raids.RosterSize(r))
	Changed()
end

function Raids.RosterSize(r)
	local n = 0
	for _ in pairs(r and r.members or {}) do n = n + 1 end
	return n
end

-- Прошлый состав моего рейда: те, с кем я убивал боссов в его подземелье, пока жило сохранение.
-- Список { key, name, class, presence, party } по имени; presence: "online", "offline" (по ростеру своей
-- гильдии) или nil — неизвестно. party — уже в моей группе.
function Raids.PastRoster()
	local mine = saved and saved.mine
	if not mine then return {} end
	local roster
	for _, r in pairs(saved.rosters) do
		if Matches(mine.title, r.name) and (not roster or r.at > roster.at) then roster = r end
	end
	if not roster or ns.ServerTime() - roster.at > C.RAIDS_ROSTER_KEEP then return {} end
	local members = ns.Groups.MemberKeys()
	local fresh = ns.Roster.Fresh()
	local out = {}
	for key, m in pairs(roster.members) do
		local presence
		if fresh and ns.Roster.byKey[key] ~= nil then presence = ns.Roster.online[key] and "online" or "offline" end
		out[#out + 1] = { key = key, name = m.name, class = m.class, presence = presence, party = members[key] and true or nil }
	end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out, roster.name
end

-- «Позвать в сети»: пригласить из прошлого состава всех, кто не в группе и не вышел из игры по
-- ростеру. Без рейда — сколько поместится в группу из пяти. Только из щелчка игрока. Возвращает
-- число приглашённых.
function Raids.CallRoster()
	local list = Raids.PastRoster()
	if #list == 0 then return 0 end
	if not ns.Groups.Leading() then
		ns.Print(L.GROUPS_CALL_NOT_LEADER)
		return 0
	end
	local raid = IsInRaid and IsInRaid()
	local size = math.max(1, GetNumGroupMembers and GetNumGroupMembers() or 0)
	local room = (raid and 40 or 5) - size
	local n, left = 0, 0
	for _, m in ipairs(list) do
		if not m.party and m.presence ~= "offline" then
			if n >= room then
				left = left + 1
			elseif ns.Groups.GameInvite(m.name) then
				n = n + 1
			else
				break -- приглашать нечем, игрок уже знает почему
			end
		end
	end
	if left > 0 then ns.Print(L.RAIDS_CALL_RAID, left) end
	return n
end

---------------------------------------------------------------------------
-- Ответ на запрос объявлений (GQ, Groups.lua)
---------------------------------------------------------------------------
ns.On("GROUPS_ASKED", function(sender)
	if not store then return end
	local now = ns.Now()
	if saved.mine and myWire and now - lastServeMine >= C.RAIDS_SERVE_GAP then
		lastServeMine = now
		ns.After(2 + 3 * math.random(), "raids answer", function()
			if saved.mine and myWire then ns.Comm.Send("GUILD", myWire, { key = "raids:mine" }) end
		end)
	end
	if not ns.Census.IsReporter() or now - lastServe < C.RAIDS_SERVE_GAP then return end
	lastServe = now
	-- Согильдиец в игре повторит свой рейд сам.
	local own, list = U.GuildKey(ns.MyGuild()), {}
	for _, e in ipairs(Raids.List()) do
		local online = U.GuildKey(e.guild) == own and ns.Roster.online[e.key]
		if e.wire and e.cert and not online then list[#list + 1] = e end
	end
	for i = 1, math.min(#list, C.RAIDS_SERVE_MAX) do
		local e = list[i]
		ns.Security.Introduce("GUILD", e.cert)
		ns.Comm.Send("GUILD", "GS~" .. e.wire, { key = "gs:" .. e.key })
		Raids.stats.served = Raids.stats.served + 1
	end
	if #list > 0 then
		ns.Log("рейды: на запрос %s отдано сохранённых рейдов: %d", U.Display(sender), math.min(#list, C.RAIDS_SERVE_MAX))
	end
end)

---------------------------------------------------------------------------
-- Расписание
---------------------------------------------------------------------------
local function Tick()
	if not saved or not store then return end
	local now = ns.ServerTime()
	local mine = saved.mine
	if mine and now >= mine.start + C.RAIDS_AFTER then
		-- Прошёл: у остальных он уйдёт сам по сроку, отдельной отмены не нужно.
		saved.mine, myWire, dirty = nil, nil, false
		ns.Log("рейды: свой рейд «%s» прошёл", mine.title)
		Changed()
	elseif mine and ns.IsMember() and not sealing and not ns.Comm.InLockdown() and firstAt and ns.Now() >= firstAt then
		local since = now - (saved.sentAt or 0)
		if not myWire or (dirty and since >= C.RAIDS_UPDATE_GAP) or since >= C.RAIDS_EVERY * 60 then Broadcast() end
	end
	local changed = false
	for key, e in pairs(store.list) do
		if now >= e.start + C.RAIDS_AFTER then
			store.list[key] = nil
			changed = true
		end
	end
	for key, tomb in pairs(store.closed) do
		if now - tomb.at > C.RAIDS_KEEP then store.closed[key] = nil end
	end
	for k, r in pairs(saved.rosters) do
		if now - (r.at or 0) > C.RAIDS_ROSTER_KEEP then saved.rosters[k] = nil end
	end
	if changed then Changed() end
end

local function Restore()
	ns.char.raids = type(ns.char.raids) == "table" and ns.char.raids or {}
	saved = ns.char.raids
	saved.rosters = type(saved.rosters) == "table" and saved.rosters or {}
	local m = saved.mine
	if type(m) ~= "table" or type(m.id) ~= "number" or type(m.start) ~= "number" or type(m.title) ~= "string" then
		saved.mine = nil
	end
	ns.store.raids = type(ns.store.raids) == "table" and ns.store.raids or {}
	store = ns.store.raids
	store.list = type(store.list) == "table" and store.list or {}
	store.closed = type(store.closed) == "table" and store.closed or {}
	for key, e in pairs(store.list) do
		if type(e) ~= "table" or type(e.start) ~= "number" or type(e.title) ~= "string" or type(e.guild) ~= "string" then
			store.list[key] = nil
		end
	end
end

ns.On("LOGIN", function()
	Restore()
	local guild = ns.MyGuild()
	guildKey = guild and U.GuildKey(guild) or nil
	-- Рейд прежней гильдии: персонаж сменил её, пока был не в игре.
	local mine = saved.mine
	if mine and guildKey and U.GuildKey(mine.guild or "") ~= guildKey then saved.mine = nil end
	firstAt = ns.Now() + C.RAIDS_LOGIN_DELAY
	saves = ReadSaves()
	AskSaves()
	-- Без разброса: тик только свой, а лишний math.random при входе сдвигает случайность клиента.
	ns.Every(5, "raids", Tick, true)
end)

-- Другая гильдия: прежнее расписание к ней не относится. GUILD_CHANGED приходит и без смены гильдии
-- (вход, смена звания).
ns.On("GUILD_CHANGED", function()
	local guild = ns.MyGuild()
	local now, before = guild and U.GuildKey(guild) or nil, guildKey
	if now == before then return end
	guildKey = now
	if before == nil or not store then return end
	wipe(store.list)
	wipe(store.closed)
	if saved.mine then saved.mine, myWire, dirty = nil, nil, false end
	Changed()
end)

ns.RegisterEvent("UPDATE_INSTANCE_INFO", function() ns.SafeCall("raids saves", SavesUpdated) end)
-- Босс убит: ENCOUNTER_END с успехом, на старых клиентах — BOSS_KILL. Повтор безвреден.
pcall(ns.RegisterEvent, "ENCOUNTER_END", function(_, _, _, _, success)
	if success == 1 or success == true then ns.SafeCall("raids boss", BossKilled) end
end)
pcall(ns.RegisterEvent, "BOSS_KILL", function() ns.SafeCall("raids boss", BossKilled) end)
