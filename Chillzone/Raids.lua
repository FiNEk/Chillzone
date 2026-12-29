-- Chillzone: расписание рейдов. Любой участник гильдии объединения заранее объявляет рейд: что,
-- когда, кого ищем. Рейды живут отдельно от обычного объявления (Groups.lua): у автора одно
-- объявление и несколько рейдов, у каждого свой номер (id). Руководство гильдии (глава, офицер,
-- связной — «Ветеран», Raids.LEADS) держит до RAIDS_MINE рейдов, остальные участники — до
-- RAIDS_MINE_MEMBER; рейд руководства отмечен на доске.
--
-- Рейд G2 подписывается и расходится, как карточка мастера, только в конверте строки чата
-- (Codec.WrapRaid): S1 по GUILD своей гильдии и через реле остальным (режим P). Реле, репортёры и
-- чат 0.20.1 и старше пересылают конверт как строку и молча отбрасывают. Число рейдов и отметка
-- руководства — по роли руководства в сертификате подписи, подтверждённой не раньше AUTH_ROLE_TTL до
-- подписи (Raids.RoleAt); без подтверждения автор — участник. Сертификат участника обновляется раз в
-- несколько дней, поэтому его роль не подтверждается: планировать может любой участник. Клиенты
-- 0.21.0 и старше принимают только рейды руководства, 0.22.0 — рейды участника только в первые
-- AUTH_ROLE_TTL после выдачи его сертификата. Рейд у получателя — по ключу «автор#номер»
-- (Raids.Key); порядок пакетов одного рейда — по времени и номеру подписи S1, отменённый рейд (X)
-- старым пакетом не вернуть. Рейдов одного автора получатель держит не больше, чем бывает у его
-- роли (Raids.Limit): лишний вытесняет тот, что дольше всех не повторялся (его отмена не дошла).
-- Расписание полно (RAIDS_MAX) — новый рейд вытесняет сначала самый дальний рейд участника, а рейд
-- руководства — только рейдом руководства.
--
-- Получатели хранят рейд в ns.store до начала и ещё RAIDS_AFTER: он виден и после /reload, и
-- когда автор не в игре. Вошедший просит объявления запросом GQ (Groups.lua): автор повторяет
-- свои рейды, а репортёр отдаёт сохранённые рейды тех, кто не в игре, пакетом GS по GUILD —
-- подписанным пакетом автора, который получатель проверяет как обычно. Автор повторяет каждый
-- рейд после входа и затем раз в Raids.Every() минут: чем больше расписание, тем реже, всё
-- расписание — около RAIDS_PER_MIN повторов в минуту.
--
-- Сохранение: рейд, в названии которого есть название сохранения автора (GetSavedInstanceInfo),
-- несёт номер инстанса и сохранения. Номер игроку не показывается: по нему клиент сравнивает
-- со своими сохранениями и пишет «вы в этом рейде» или «сохранены в другом».
--
-- Прошлый состав: на каждом убитом боссе рейда клиент запоминает, кто с ним в рейде (только
-- у себя, по сети имена не идут). У своего рейда автор видит прошлый состав этого подземелья и
-- зовёт тех, кто в игре, одной кнопкой. Приглашение — только из щелчка.
--
-- Запись заранее: игрок записывается в рейд шёпотом автору (GB, как заявка GA в группу). Запись
-- ждёт решения автора (ответ GD W) и места не занимает. Автор принимает игрока одной из его ролей
-- (A с ролью): тот занимает место, а «кого ищем» этой роли у всех становится на одного меньше;
-- отклоняет (D — записаться снова можно) или закрывает ему запись в этот рейд (B). Мест нет — F.
-- Записавшихся автор хранит в своём рейде (ns.char.raids.mine[i].signups) до конца рейда, число
-- принятых уходит в G2. Автора нет в игре — запись ждёт у игрока (ns.char.raids.signed) и уходит,
-- когда автор повторит рейд по GUILD или через реле; так же ждёт выписка GC. Шёпот автору, которого
-- нет в игре, сервер отправляет, а затем отвечает «нет в игре» (WHISPER_UNAVAILABLE): ушедшая запись
-- снова ждёт, а выписка снимается у себя только через RAIDS_SIGN_LOST без такого ответа. Позвать
-- принятых — одной кнопкой.
--
-- Сверка: повтор рейда можно пропустить (подземелье, реле не ответило, очередь), а решение автора
-- уходит шёпотом один раз, и вышедшему из игры оно не достаётся. Поэтому игрок сам повторяет ждущую
-- запись и спрашивает, что с принятой (GB с полем Q): после входа, по свежему повтору рейда, раз в
-- RAIDS_ASK_EVERY или RAIDS_ASK_SIGNED (Tick) и по кнопке «Обновить» (Raids.Refresh). На сверку автор
-- отвечает тем же GD, а записи, которой у него уже нет, — D: заново она не появляется.
--
-- Роль принятого автор меняет на любую (Raids.SetRole), в том числе на ту, что игрок не отмечал.
--
-- Состав у принятых: автор может открыть его галочкой в форме рейда (raid.open, в G2 — флаг L, его
-- видят все: записываясь, игрок знает, что его имя увидят принятые). Сами имена в G2 не идут: принятый,
-- пока смотрит подробности рейда, просит состав у автора шёпотом (GL), и тот отвечает страницами GP —
-- имена, классы и роли — только тому, кто у него сейчас принят. Полученный состав лежит в записи
-- игрока (ns.char.raids.signed[ключ].list) и пропадает, когда его убрали из состава или автор закрыл
-- список. Состав не изменился — автор отвечает одной короткой страницей.
local ADDON, ns = ...

local U = ns.Util
local C = ns.Config
local Codec = ns.Codec
local L = ns.L

local Raids = {}
ns.Raids = Raids

Raids.CAPS = { 10, 20, 25, 40 }
-- Руководство гильдии: глава, офицер, связной. Их рейдов у автора больше, а из полного расписания
-- они вытесняются последними.
Raids.LEADS = { leader = true, officer = true, rank = true }
-- «Кого ищем» по умолчанию для числа мест: без автора, танки, лекари, бойцы.
Raids.NEED = {
	[10] = { t = 2, h = 2, d = 5 }, [20] = { t = 2, h = 4, d = 13 }, [25] = { t = 2, h = 5, d = 17 },
	[40] = { t = 3, h = 8, d = 28 },
}

-- saved = ns.char.raids: { mine = { рейд, ... } по времени сбора, rosters = { [название подземелья] =
-- { name, at, members } }, signed = { [ключ рейда] = моя запись } }. Свой рейд: { id, guild, title,
-- start, cap, need = { t, h, d }, min, minIlvl, note, open, lock, sentAt, signups = { запись, ... },
-- banned = { [ключ игрока] = { name, class } } }; need — сколько всего каждой роли нужно без автора,
-- open — состав видят принятые.
local saved
local store -- ns.store.raids: { list = { [ключ рейда] = рейд }, closed = { [ключ рейда] = { at, seq } } }
local wires = {} -- [номер своего рейда] = последний подписанный пакет: им отвечаю на GQ
local sealing, dirty = {}, {} -- [номер своего рейда]: идёт подпись; есть правка, которой ещё нет у остальных
local firstAt -- после входа свои рейды уходят не раньше
local lastPlan = -1e9
local lastServe, lastServeMine = -1e9, -1e9
local saves = {} -- мои сохранения в рейдах: { name, id, instance, progress, total, resetAt (серверное время, nil — неизвестно) }
local told = {} -- [ключ автора] = true: в журнал уже написано, что его рейд не принят (подпись раньше сертификата)
local guildKey -- гильдия, при которой собрано расписание
local heard = {} -- [ключ игрока#номер рейда] = когда автор слышал запись: повтор чаще RAIDS_SIGN_GAP / 2 не слушаю
local lastSign, signing = {}, {} -- [ключ рейда]: когда уходила моя запись; запись в очереди отправки
local lastAway = {} -- [ключ рейда] = когда ростер последний раз говорил, что автора нет в игре
local answered = {} -- [ключ рейда] = true: автор ответил на мою запись после моего входа
local absent = {} -- [ключ рейда] = true: в журнал уже написано, что запись ждёт автора
local listAsks = {} -- [ключ рейда] = просьба состава в пути: { deadline, hash, n, got, pages }
local listAt, listWhy, listStale = {}, {}, {} -- [ключ рейда]: когда просил; "offline" или "silent"; автор повторил рейд
local listServed, listServing = {}, {} -- [ключ игрока#номер рейда]: когда отдавал ему состав; отдаю сейчас
local SendSignup -- отдать автору ждущую запись (ниже, в «Запись заранее»)

Raids.stats = { heard = 0, stale = 0, rights = 0, served = 0 }

local function Changed()
	ns.Fire("GROUPS")
end

-- Ключ рейда: автор и номер рейда.
function Raids.Key(author, id)
	return tostring(author) .. "#" .. tostring(id)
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

local function Sum(r)
	return (r.t or 0) + (r.h or 0) + (r.d or 0)
end

---------------------------------------------------------------------------
-- Право планировать
---------------------------------------------------------------------------
-- Подпись сертификатом c в момент at не раньше его выдачи (с запасом на расхождение часов).
local function Signed(c, at)
	return c ~= nil and type(c.issued) == "number" and at >= c.issued - 60
end

-- Роль автора рейда, подписанного сертификатом c в момент at. Руководство — только подтверждённое не
-- раньше AUTH_ROLE_TTL до подписи: его сертификат издатель обновляет раз в AUTH_RENEW, пока оба в игре,
-- а пониженному старый сертификат руководства уже ничего не даёт. Иначе автор — участник: планирует
-- любой участник, а сертификат участника обновляется лишь раз в AUTH_TTL / 2, так что свежей его роль
-- почти не бывает. Второе — роль руководства в сертификате есть, но не подтверждена.
function Raids.RoleAt(c, at)
	if not Raids.LEADS[c.role] then return "member", false end
	if at - c.issued <= C.AUTH_ROLE_TTL then return c.role, false end
	return "member", true
end

-- Сколько рейдов бывает у автора с ролью role: у руководства RAIDS_MINE, у участника RAIDS_MINE_MEMBER.
function Raids.Limit(role)
	return Raids.LEADS[role] and C.RAIDS_MINE or C.RAIDS_MINE_MEMBER
end

-- Рейд e подписан руководством. Рейд без роли сохранён версией, где планировало только оно.
function Raids.Lead(e)
	return e.role == nil or Raids.LEADS[e.role] == true
end

-- Могу ли я планировать рейды: любой участник гильдии объединения (сертификат проверяет Plan).
function Raids.CanPlan()
	return ns.IsMember()
end

-- Сколько рейдов можно мне: по моему званию в гильдии.
function Raids.MyLimit()
	return Raids.Limit(ns.MyTrust())
end

---------------------------------------------------------------------------
-- Мои рейды: доступ
---------------------------------------------------------------------------
-- Мои рейды по времени сбора.
function Raids.Mine()
	return saved and saved.mine or {}
end

-- Мой рейд с номером id или nil.
function Raids.MyRaid(id)
	for i, r in ipairs(saved and saved.mine or {}) do
		if r.id == id then return r, i end
	end
end

local function SortMine()
	table.sort(saved.mine, function(a, b)
		if a.start ~= b.start then return a.start < b.start end
		return a.id < b.id
	end)
end

-- Сколько в рейде id вместе с автором: автор и принятые.
function Raids.Size(id)
	local raid = Raids.MyRaid(id)
	local n = 1
	for _, s in ipairs(raid and raid.signups or {}) do
		if s.state == "accepted" then n = n + 1 end
	end
	return n
end

-- Кого ещё ищем в моём рейде: need без принятых по их ролям.
function Raids.Left(id)
	local raid = Raids.MyRaid(id)
	if not raid then return { t = 0, h = 0, d = 0 } end
	local left = { t = raid.need.t, h = raid.need.h, d = raid.need.d }
	for _, s in ipairs(raid.signups) do
		if s.state == "accepted" and left[s.as] then left[s.as] = math.max(0, left[s.as] - 1) end
	end
	return left
end

-- Сколько записей во всех моих рейдах ждёт моего решения.
function Raids.Waiting()
	local n = 0
	for _, r in ipairs(saved and saved.mine or {}) do
		for _, s in ipairs(r.signups) do
			if s.state == "pending" then n = n + 1 end
		end
	end
	return n
end

---------------------------------------------------------------------------
-- Сохранения
---------------------------------------------------------------------------
local function ReadSaves()
	local out = {}
	if type(GetNumSavedInstances) ~= "function" or type(GetSavedInstanceInfo) ~= "function" then return out end
	local ok, n = pcall(GetNumSavedInstances)
	local now = ns.ServerTime()
	for i = 1, ok and tonumber(n) or 0 do
		local got, name, id, reset, _, locked, _, _, isRaid, _, _, total, progress, _, instance = pcall(GetSavedInstanceInfo, i)
		if got and type(name) == "string" and name ~= "" and isRaid and locked and tonumber(id) then
			-- Игра называет, сколько секунд осталось до сброса сохранения.
			local left = tonumber(reset) or 0
			out[#out + 1] = {
				name = name, id = tonumber(id), resetAt = left > 0 and now + left or nil, progress = tonumber(progress) or 0,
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

-- Будет ли сохранение s ещё действовать к сбору start: после сброса оно ничего не значит.
local function Lasts(s, start)
	return not s.resetAt or start < s.resetAt
end

-- Сохранения моих рейдов: моё сохранение в их подземелье, если оно не сбросится до сбора. Изменившиеся
-- уйдут правкой.
local function RefreshLocks()
	for _, raid in ipairs(saved and saved.mine or {}) do
		local s = SaveFor(raid.title)
		if s and not Lasts(s, raid.start) then s = nil end
		local lock = s and { instance = s.instance, id = s.id, progress = s.progress, total = s.total } or nil
		if Codec.EncodeRaidLock(raid.lock) ~= Codec.EncodeRaidLock(lock) then
			raid.lock = lock
			dirty[raid.id] = true
		end
	end
end

-- Я и рейд e: "in" — сохранён в этом же рейде, "other" — в другом рейде того же подземелья, nil —
-- не сохранён или моё сохранение сбросится до сбора. Сравнение по номеру инстанса и сохранения, без
-- номера — по названию подземелья.
function Raids.SaveState(e)
	for _, s in ipairs(saves) do
		local lock = e.lock
		local same = (lock and lock.instance > 0 and s.instance == lock.instance) or Matches(e.title, s.name)
		if same and Lasts(s, e.start) then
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
	RefreshLocks()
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

-- Рейд a важнее рейда b: рейд руководства важнее рейда участника, а из равных — ближний по началу.
local function Outranks(a, b)
	local lead = Raids.Lead(a)
	if lead ~= Raids.Lead(b) then return lead end
	return a.start < b.start
end

-- Наименее важный рейд хранилища: его вытесняет новый, когда хранилище полно.
local function Victim()
	local key
	for k, e in pairs(store.list) do
		if not key or Outranks(store.list[key], e) then key = k end
	end
	return key
end

-- Рейды автора в хранилище: число и тот, что дольше всех не повторялся.
local function ByAuthor(author)
	local n, stale
	n = 0
	for k, e in pairs(store.list) do
		if e.author == author then
			n = n + 1
			if not stale or Newer(store.list[stale].at, store.list[stale].seq, e) then stale = k end
		end
	end
	return n, stale
end

-- Состава рейда key мне больше не видно: меня убрали или автор его закрыл. s — моя запись.
local function DropList(key, s)
	if s then s.list = nil end
	listAsks[key], listAt[key], listWhy[key], listStale[key] = nil, nil, nil, nil
end

-- Моя запись в рейд автора снята: рейд отменён.
local function Cancelled(rkey)
	local s = saved and saved.signed[rkey]
	if not s then return false end
	saved.signed[rkey] = nil
	if s.state == "signed" or s.state == "sent" or s.state == "pending" then ns.Print(L.RAIDS_CANCELLED, s.title) end
	return true
end

function Raids.Receive(msg, _, dist, ctx)
	if dist ~= "GUILD" and dist ~= "RELAY" and dist ~= "STORE" then return end
	local c = ctx and ctx.authenticated and ctx.certificate
	if not c or not store or not ns.IsMember() then return end
	local r = Codec.DecodeRaid(msg)
	if not r or not U.IsMemberGuild(r.guild) then return end
	local author, name = c.key, U.Display(c.name)
	if not author or author == ns.myKey or U.GuildKey(c.guild) ~= U.GuildKey(r.guild) then return end
	local own, theirs = U.GuildKey(ns.MyGuild()), U.GuildKey(r.guild)
	if dist == "GUILD" and theirs ~= own then return end -- по GUILD пишут только согильдийцы
	if dist == "RELAY" and theirs == own then return end -- своя гильдия приходит напрямую
	local at, seq = Stamp(ctx.wire)
	if not at then return end
	Raids.stats.heard = Raids.stats.heard + 1
	local key = Raids.Key(author, r.id)
	local old = store.list[key]
	if not Newer(at, seq, store.closed[key]) or not Newer(at, seq, old) then
		Raids.stats.stale = Raids.stats.stale + 1
		return
	end
	local via = dist == "GUILD" and "своя гильдия" or dist == "RELAY" and "реле" or "сохранённый"
	if r.mode == "X" then
		store.closed[key] = { at = at, seq = seq }
		local gone = Cancelled(key)
		if Drop(key) or gone then
			ns.Log("рейды: %s <%s> отменил рейд (%s)", name, r.guild, via)
			Changed()
		end
		return
	end
	if not Signed(c, at) then
		Raids.stats.rights = Raids.stats.rights + 1
		if not told[author] then
			told[author] = true
			ns.Log("рейды: рейд %s <%s> не принят: подписан раньше выдачи сертификата (%s)", name, r.guild, via)
		end
		return
	end
	if ns.store.ignore[author] then
		local any = false
		for k, e in pairs(store.list) do
			if e.author == author then any = Drop(k) or any end
		end
		if any then Changed() end
		return
	end
	if ns.ServerTime() >= r.start + C.RAIDS_AFTER then return end
	local role, unconfirmed = Raids.RoleAt(c, at)
	-- Неподтверждённая роль руководства ничего не опровергает: рейд, подписанный подтверждённой, отметку
	-- руководства сохраняет.
	if unconfirmed and old and Raids.LEADS[old.role] then role = old.role end
	r.role = role
	if not old then
		-- У автора больше рейдов, чем бывает у его роли: отмена прежнего не дошла или автора понизили.
		-- Без подтверждения роли руководства этого не узнать: его сертификат мог просто не успеть
		-- обновиться, и его рейды не вытесняют друг друга — лишний новый не принимается.
		local limit, dropped = Raids.Limit(role), false
		local n, stale = ByAuthor(author)
		while not unconfirmed and n >= limit and stale and Newer(at, seq, store.list[stale]) do
			ns.Log("рейды: рейд %s «%s» вытеснен его новым рейдом", name, store.list[stale].title)
			Cancelled(stale)
			Drop(stale)
			dropped = true
			n, stale = ByAuthor(author)
		end
		-- Расписание полно: новый вытесняет наименее важный рейд, если сам важнее его.
		local victim = n < limit and Count() >= C.RAIDS_MAX and Victim()
		if n >= limit or (victim and not Outranks(r, store.list[victim])) then
			if dropped then Changed() end
			return
		end
		if victim then
			local e = store.list[victim]
			ns.Log("рейды: расписание полно, рейд %s «%s» вытеснен", e.name, e.title)
			Drop(victim)
		end
		ns.Log("рейды: рейд %s <%s> принят (%s)%s", name, r.guild, via,
			unconfirmed and ", роль руководства не подтверждена: как рейд участника" or "")
	end
	r.key, r.author, r.name, r.at, r.seq, r.wire, r.cert = key, author, name, at, seq, ctx.wire, c.raw
	store.list[key] = r
	-- Повтор или правка: состав мог измениться.
	if r.open then listStale[key], listWhy[key] = true, nil else DropList(key, saved and saved.signed[key]) end
	-- Автор только что подписал рейд, значит он в игре: отдать ему ждущую запись или выписку, а о
	-- записи, на которую он уже отвечал, — спросить. Через реле его собственных сообщений не слышно,
	-- поэтому прежний ответ сервера «нет в игре» снимается.
	local s = saved and saved.signed[key]
	if s and dist ~= "STORE" and ns.ServerTime() - at <= C.RAIDS_SIGN_FRESH then
		local asks = (s.state == "pending" or (s.state == "signed" and not answered[key]))
			and ns.Now() - (lastSign[key] or -1e9) >= C.RAIDS_ASK_GAP
		if asks or s.state == "queued" or (s.state == "leaving" and not s.goneAt)
			or (s.state == "sent" and ns.ServerTime() - (s.sentAt or 0) >= C.RAIDS_SIGN_RETRY) then
			ns.Comm.Reachable(name)
			-- Повтор слышат сразу все записанные: их вопросы автору разведены по времени.
			ns.After(1 + (asks and 20 or 2) * math.random(), "raids signup", function() SendSignup(key) end)
		end
	end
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
	-- Рейд, куда я записан или записываюсь, виден всегда.
	if Raids.MySignup(e) then return true end
	if only.role and not ns.Groups.RoomForMe(e, ns.Groups.MyRoles()) then return false end
	if only.fit then
		local short, low = Raids.Fits(e)
		if short or low or Raids.SaveState(e) == "other" then return false end
	end
	return true
end

-- Рейды других, которые ещё не прошли: гильдия в объединении, автор не в игноре. По времени сбора,
-- без своих рейдов. only — фильтры доски (Raids.Shown), nil — все.
function Raids.List(only)
	local out, now = {}, ns.ServerTime()
	for _, e in pairs(store and store.list or {}) do
		if U.IsMemberGuild(e.guild) and not ns.store.ignore[e.author] and now < e.start + C.RAIDS_AFTER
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

-- Рейд другого по ключу рейда (Raids.Key).
function Raids.Get(key)
	return store and store.list[key]
end

-- Сколько рейдов в расписании, считая свои.
function Raids.Count()
	return #Raids.List() + #Raids.Mine()
end

-- Согильдиец, которого нет в свежем ростере, ушёл из гильдии: его рейды не показываются.
ns.On("ROSTER", function()
	if not store or not ns.Roster.Fresh() then return end
	local own, changed = U.GuildKey(ns.MyGuild()), false
	for key, e in pairs(store.list) do
		if U.GuildKey(e.guild) == own and ns.Roster.byKey[e.author] == nil then
			ns.Log("рейды: рейд %s <%s> убран: его нет в ростере", e.name, e.guild)
			Drop(key)
			changed = true
		end
	end
	if changed then Changed() end
end)

---------------------------------------------------------------------------
-- Мои рейды: рассылка и правка
---------------------------------------------------------------------------
local function Seal(id, msg, prio, done)
	local inner = msg and Codec.WrapRaid(msg)
	if not inner then return false, "failed" end
	return ns.Security.Seal(inner, function(wire, failed)
		if wire then
			ns.Comm.Send("GUILD", wire, { prio = prio, key = "raids:" .. id })
			ns.Relay.Out("P", wire)
		end
		done(wire, failed)
	end)
end

local function Broadcast(raid, prio)
	local guild = ns.MyGuild()
	if not raid or not guild then return false, "failed" end
	local _, class = UnitClass("player")
	local id = raid.id
	local msg = Codec.EncodeRaid({
		mode = "R", id = id, guild = guild, class = class, level = UnitLevel("player") or 0, start = raid.start,
		size = Raids.Size(id), cap = raid.cap, roles = Raids.Left(id), min = raid.min, minIlvl = raid.minIlvl,
		title = raid.title, note = raid.note, lock = raid.lock, open = raid.open,
	})
	local first = wires[id] == nil
	sealing[id], dirty[id] = true, nil
	local ok, why = Seal(id, msg, prio, function(wire, failed)
		sealing[id] = nil
		if not Raids.MyRaid(id) then return end -- отменили, пока шла подпись
		if not wire then
			dirty[id] = true
			ns.Log("рейды: свой рейд «%s» не подписан: %s", raid.title, tostring(failed))
			return
		end
		wires[id] = wire
		if first then ns.Log("рейды: свой рейд «%s» ушёл гильдии и реле", raid.title) end
	end)
	if not ok then
		sealing[id], dirty[id] = nil, true
		return false, why
	end
	raid.sentAt = ns.ServerTime()
	return true
end

local function Forget(id)
	wires[id], sealing[id], dirty[id] = nil, nil, nil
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

-- «Кого ищем» для числа мест cap, когда в составе уже taken человек с автором: по Raids.NEED, а
-- без него — бойцы на все места. Лишнее снимается с бойцов, затем лекарей и танков.
function Raids.NeedFor(cap, taken)
	local base = Raids.NEED[cap] or { t = 0, h = 0, d = math.max(0, cap - 1) }
	local need = { t = base.t, h = base.h, d = base.d }
	local over = Sum(need) - math.max(0, cap - math.max(1, taken or 1))
	for _, role in ipairs({ "d", "h", "t" }) do
		local cut = math.min(over, need[role])
		if cut > 0 then
			need[role] = need[role] - cut
			over = over - cut
		end
	end
	return need
end

-- Запланировать рейд или изменить свой. spec: { id (правка; nil — новый), title, start (серверное
-- время), cap, need = { t, h, d } (сколько всего каждой роли без автора), min, minIlvl, note, open (состав
-- видят принятые) }. true и номер рейда или false, причина и подробность: rights, nocert, gone, limit (и сколько можно), title,
-- start, cap (и сколько уже в составе), toomany (и сколько мест без автора), wait (и секунды), failed.
function Raids.Plan(spec)
	if not saved then return false, "failed" end
	if not ns.IsMember() or not Raids.CanPlan() then return false, "rights" end
	if not ns.Security.MyCertificate() then return false, "nocert" end
	local old = spec.id and Raids.MyRaid(spec.id)
	if spec.id and not old then return false, "gone" end
	local limit = Raids.MyLimit()
	if not old and #saved.mine >= limit then return false, "limit", limit end
	local title = Codec.GroupText(spec.title, Codec.GROUP_TITLE)
	if title == "" then return false, "title" end
	local now = ns.ServerTime()
	local start = math.floor(tonumber(spec.start) or 0)
	local same = old and old.start == start
	if not same and (start < now - C.RAIDS_LATE or start > now + C.RAIDS_AHEAD) then return false, "start" end
	local cap = Bounded(spec.cap, 2, Codec.GROUP_CAP)
	local size = old and Raids.Size(old.id) or 1
	if cap < size then return false, "cap", size end
	local n = spec.need or {}
	local need = { t = Bounded(n.t, 0, Codec.GROUP_CAP), h = Bounded(n.h, 0, Codec.GROUP_CAP), d = Bounded(n.d, 0, Codec.GROUP_CAP) }
	if Sum(need) > cap - 1 then return false, "toomany", cap - 1 end
	if not old then
		local wait = Raids.PlanWait()
		if wait > 0 then return false, "wait", wait end
	end
	local raid = old or { id = now, signups = {}, banned = {} }
	-- Два рейда, запланированных в одну секунду, получили бы один номер.
	while not old and Raids.MyRaid(raid.id) do raid.id = raid.id + 1 end
	raid.guild, raid.title, raid.start, raid.cap, raid.need = ns.MyGuild(), title, start, cap, need
	raid.min, raid.minIlvl = Bounded(spec.min, 0, 255), Bounded(spec.minIlvl, 0, Codec.GROUP_ILVL)
	raid.note = Codec.GroupText(spec.note, Codec.GROUP_NOTE)
	raid.open = spec.open and true or nil
	if not old then
		saved.mine[#saved.mine + 1] = raid
		lastPlan = ns.Now()
	end
	SortMine()
	RefreshLocks()
	ns.Log("рейды: %s рейд «%s»", old and "изменён" or "запланирован", title)
	-- Новый рейд уходит сразу, правка — не чаще RAIDS_UPDATE_GAP (Tick).
	if not old and not sealing[raid.id] then
		Broadcast(raid, true)
	else
		dirty[raid.id] = true
	end
	Changed()
	return true, raid.id
end

-- Отменить свой рейд id: он пропадает у остальных сразу.
function Raids.Cancel(id)
	local raid, i = Raids.MyRaid(id)
	if not raid then return false end
	table.remove(saved.mine, i)
	Forget(id)
	local guild = ns.MyGuild()
	local msg = guild and ns.IsMember() and Codec.EncodeRaid({ mode = "X", id = id, guild = guild })
	if msg then Seal(id, msg, true, function() end) end
	ns.Log("рейды: свой рейд «%s» отменён", raid.title)
	Changed()
	return true
end

-- Через сколько секунд уйдёт правка рейда id (0 — правки нет или уйдёт с ближайшей проверкой).
function Raids.UpdateWait(id)
	local raid = Raids.MyRaid(id)
	if not dirty[id] or not raid then return 0 end
	return math.max(0, math.ceil((raid.sentAt or 0) + C.RAIDS_UPDATE_GAP - ns.ServerTime()))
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

-- Прошлый состав моего рейда id: те, с кем я убивал боссов в его подземелье, пока жило сохранение.
-- Список { key, name, class, presence, party } по имени; presence: "online", "offline" (по ростеру своей
-- гильдии) или nil — неизвестно. party — уже в моей группе. Второе — название подземелья.
function Raids.PastRoster(id)
	local raid = Raids.MyRaid(id)
	if not raid then return {} end
	local roster
	for _, r in pairs(saved.rosters) do
		if Matches(raid.title, r.name) and (not roster or r.at > roster.at) then roster = r end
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

-- Пригласить из списка всех, кто не в группе и не вышел из игры по ростеру. Без рейда — сколько
-- поместится в группу из пяти. Только из щелчка игрока. Возвращает число приглашённых.
local function Invite(list)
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

-- «Позвать в сети» у прошлого состава рейда id.
function Raids.CallRoster(id)
	return Invite(Raids.PastRoster(id))
end

---------------------------------------------------------------------------
-- Запись заранее: у автора
---------------------------------------------------------------------------
local function Signup(raid, key)
	for i, s in ipairs(raid and raid.signups or {}) do
		if s.key == key then return s, i end
	end
end

local function Reply(name, id, answer, role)
	ns.Comm.Send("WHISPER", Codec.EncodeRaidReply(id, answer, role),
		{ target = name, key = "gd:" .. tostring(U.Key(name)) .. "#" .. id })
end

-- Записавшиеся в мой рейд id по времени записи: { key, name, guild, class, level, roles, note, ilvl, at,
-- state, as, presence, party }; state — "pending" (ждёт решения) или "accepted" (принят ролью as);
-- presence — "online" или "offline" по ростеру своей гильдии, nil — неизвестно, party — уже в моей группе.
-- state — только эти записи (nil — все).
function Raids.Signups(id, state)
	local raid, out = Raids.MyRaid(id), {}
	if not raid then return out end
	local members, fresh, own = ns.Groups.MemberKeys(), ns.Roster.Fresh(), U.GuildKey(ns.MyGuild())
	for _, s in ipairs(raid.signups) do
		if not state or s.state == state then
			local presence
			if fresh and U.GuildKey(s.guild or "") == own and ns.Roster.byKey[s.key] ~= nil then
				presence = ns.Roster.online[s.key] and "online" or "offline"
			end
			out[#out + 1] = {
				key = s.key, name = s.name, guild = s.guild, class = s.class, level = s.level, roles = s.roles, note = s.note,
				ilvl = s.ilvl, at = s.at, state = s.state, as = s.as, presence = presence, party = members[s.key] and true or nil,
			}
		end
	end
	table.sort(out, function(a, b)
		if a.at ~= b.at then return a.at < b.at end
		return a.key < b.key
	end)
	return out
end

-- Кому закрыта запись в мой рейд id: { key, name, class } по имени.
function Raids.Banned(id)
	local raid, out = Raids.MyRaid(id), {}
	for key, b in pairs(raid and raid.banned or {}) do out[#out + 1] = { key = key, name = b.name, class = b.class } end
	table.sort(out, function(a, b) return a.name < b.name end)
	return out
end

-- «Позвать всех» у принятых: как «Позвать в сети», только из состава рейда.
function Raids.CallSignups(id)
	return Invite(Raids.Signups(id, "accepted"))
end

-- Принять записавшегося в рейд id ролью role ("t", "h" или "d"; nil — его единственная роль). Принятый
-- занимает место, «кого ищем» этой роли — на одного меньше. Причины отказа: gone, noroom, role.
function Raids.Accept(id, key, role)
	local raid = Raids.MyRaid(id)
	local s = Signup(raid, key)
	if not s then return false, "gone" end
	if not role then
		for _, r in ipairs(ns.Groups.ROLES) do
			if (s.roles[r] or 0) > 0 then
				if role then return false, "role" end -- ролей несколько: какой — решает автор
				role = r
			end
		end
	end
	if not role or (s.roles[role] or 0) == 0 then return false, "role" end
	if s.state ~= "accepted" and Raids.Size(id) >= raid.cap then return false, "noroom" end
	s.state, s.as = "accepted", role
	Reply(s.name, id, "A", role)
	dirty[id] = true
	ns.Log("рейды: %s принят в рейд «%s»", s.name, raid.title)
	Changed()
	return true
end

-- Сменить роль принятого в рейд id на role ("t", "h" или "d") — любую, даже если игрок её не отмечал:
-- о роли автор с ним договорился. Игроку уходит ответ A с новой ролью. Причины отказа: gone, role.
function Raids.SetRole(id, key, role)
	local raid = Raids.MyRaid(id)
	local s = Signup(raid, key)
	if not s or s.state ~= "accepted" then return false, "gone" end
	if role ~= "t" and role ~= "h" and role ~= "d" then return false, "role" end
	if s.as == role then return true end
	s.as = role
	Reply(s.name, id, "A", role)
	dirty[id] = true
	ns.Log("рейды: %s в рейде «%s» теперь %s", s.name, raid.title, L["GROUPS_ROLE_" .. role:upper()])
	Changed()
	return true
end

-- Отклонить запись или убрать принятого из состава: игроку уходит ответ D, записаться снова он может.
function Raids.Decline(id, key)
	local raid = Raids.MyRaid(id)
	local s, i = Signup(raid, key)
	if not i then return false end
	table.remove(raid.signups, i)
	if s.state == "accepted" then dirty[id] = true end
	Reply(s.name, id, "D")
	ns.Log("рейды: запись %s в рейд «%s» отклонена", s.name, raid.title)
	Changed()
	return true
end

-- Закрыть игроку запись в рейд id: его запись снимается, ему уходит ответ B, новые записи от него в
-- этот рейд получают тот же ответ. Снимается Raids.Unban: игроку уходит D — записаться снова можно.
function Raids.Ban(id, key)
	local raid = Raids.MyRaid(id)
	local s, i = Signup(raid, key)
	if not raid or not i then return false end
	table.remove(raid.signups, i)
	if s.state == "accepted" then dirty[id] = true end
	raid.banned[key] = { name = s.name, class = s.class }
	Reply(s.name, id, "B")
	ns.Log("рейды: %s больше не запишется в рейд «%s»", s.name, raid.title)
	Changed()
	return true
end

function Raids.Unban(id, key)
	local raid = Raids.MyRaid(id)
	local b = raid and raid.banned[key]
	if not b then return false end
	raid.banned[key] = nil
	if b.name then Reply(b.name, id, "D") end
	Changed()
	return true
end

ns.Comm.On("GB", function(msg, sender, dist)
	if dist ~= "WHISPER" or not saved or not ns.IsMember() then return end
	local a = Codec.DecodeRaidSignup(msg)
	local key = U.Key(sender)
	if not a or not key or key == ns.myKey or not Raids.MyRaid(a.id) or ns.store.ignore[key] then return end
	local id, now = a.id, ns.Now()
	local hk = key .. "#" .. id
	if heard[hk] and now - heard[hk] < C.RAIDS_SIGN_GAP / 2 then return end
	heard[hk] = now -- до проверки сертификата: иначе поток выдуманных отпечатков вызовет поток KQ
	ns.Security.Resolve(a.fp, sender, sender, function(certificate)
		local raid = Raids.MyRaid(id)
		if not raid or not U.IsMemberGuild(certificate.guild) then return end
		if raid.banned[key] then
			Reply(sender, id, "B")
			return
		end
		local s = Signup(raid, key)
		-- Сверка записи, которой уже нет: автор убрал её, пока игрока не было в игре.
		if not s and a.ask then
			Reply(sender, id, "D")
			return
		end
		if not s then
			if Raids.Size(id) >= raid.cap then
				Reply(sender, id, "F")
				return
			end
			s = { key = key, at = ns.ServerTime(), state = "pending" }
			raid.signups[#raid.signups + 1] = s
			ns.Print(L.RAIDS_SIGNUP, raid.title, U.Display(certificate.name), ns.Groups.RoleText(a.roles))
		end
		-- Гильдия — из сертификата, остальное — слова записавшегося. Повтор записи (после /reload,
		-- без ответа) — тот же ответ.
		local was = s.roles
		local changed = was ~= nil and (was.t ~= a.roles.t or was.h ~= a.roles.h or was.d ~= a.roles.d)
		s.name, s.guild = U.Display(certificate.name), certificate.guild
		s.class, s.level, s.roles, s.note, s.ilvl = a.class, a.level, a.roles, a.note, a.ilvl
		-- Принятый сменил роли и прежней среди них нет: снова ждёт решения. Роли те же, а его роли среди
		-- них нет — её дал автор (Raids.SetRole).
		if s.state == "accepted" and changed and (s.roles[s.as] or 0) == 0 then
			s.state, s.as = "pending", nil
			dirty[id] = true
		end
		if s.state == "accepted" then Reply(sender, id, "A", s.as) else Reply(sender, id, "W") end
		Changed()
	end)
end)

ns.Comm.On("GC", function(msg, sender, dist)
	if dist ~= "WHISPER" or not saved then return end
	local id, key = Codec.DecodeRaidLeave(msg), U.Key(sender)
	local raid = id and Raids.MyRaid(id)
	if not raid or not key then return end
	local s, i = Signup(raid, key)
	if not i then return end
	table.remove(raid.signups, i)
	if s.state == "accepted" then dirty[id] = true end
	ns.Print(L.RAIDS_LEFT, s.name, raid.title)
	Changed()
end)

-- Состав моего рейда id для принятых: { name, class, as } по ролям и имени, без меня.
local function ListFor(id)
	local out = {}
	for _, s in ipairs(Raids.Signups(id, "accepted")) do out[#out + 1] = { name = s.name, class = s.class, as = s.as } end
	local order = { t = 1, h = 2, d = 3 }
	table.sort(out, function(a, b)
		local x, y = order[a.as] or 3, order[b.as] or 3
		if x ~= y then return x < y end
		return a.name < b.name
	end)
	return out
end

-- Просьба состава: только от принятого в этот рейд и только если автор его открыл. Остальным — ни
-- состава, ни отказа. Страницы уходят по одной, как списки Online.
ns.Comm.On("GL", function(msg, sender, dist)
	if dist ~= "WHISPER" or not saved or not ns.IsMember() or ns.Comm.InLockdown() then return end
	local id, have = Codec.DecodeRaidListQuery(msg)
	local raid, key = id and Raids.MyRaid(id), U.Key(sender)
	if not raid or not raid.open or not key or ns.store.ignore[key] then return end
	local s = Signup(raid, key)
	if not s or s.state ~= "accepted" then return end
	local hk, now = key .. "#" .. id, ns.Now()
	if listServing[hk] or now - (listServed[hk] or -1e9) < C.RAIDS_LIST_SERVE_GAP then return end
	listServed[hk] = now
	local pages, hash = Codec.EncodeRaidList(id, ListFor(id))
	if hash == have then pages = { Codec.EncodeRaidListSame(id, hash) } end
	listServing[hk] = true
	local i = 0
	local function Step(ok)
		if ok and i < #pages then
			i = i + 1
			if ns.Comm.Send("WHISPER", pages[i], { target = sender, key = "gp:" .. hk, done = Step }) then return end
		end
		listServing[hk] = nil
	end
	Step(true)
end)

---------------------------------------------------------------------------
-- Запись заранее: у записавшегося
---------------------------------------------------------------------------
-- Моя запись в рейд e или nil. state: queued — ждёт автора (его нет в игре или шёпот не ушёл),
-- sent — ушла, ответа нет, pending — ждёт решения автора, signed — принят ролью as, declined —
-- отклонена (можно записаться снова), banned — автор закрыл мне запись, full — мест не было.
-- Выписка, о которой автор ещё не знает (leaving), записью не считается.
function Raids.MySignup(e)
	local s = saved and e and saved.signed[e.key]
	if s and s.state ~= "leaving" then return s end
end

local function OpenSignups()
	local n = 0
	for _, s in pairs(saved.signed) do
		if s.state ~= "declined" and s.state ~= "banned" and s.state ~= "full" and s.state ~= "leaving" then n = n + 1 end
	end
	return n
end

-- Автор не в игре по ростеру своей гильдии: шептать ему незачем. О чужой гильдии не знаем.
local function AuthorAway(e)
	return U.GuildKey(e.guild) == U.GuildKey(ns.MyGuild()) and ns.Roster.Fresh() and ns.Roster.online[e.author] == false
end

-- Записи, о которых есть что сказать автору или спросить у него; отклонённая, закрытая и «мест нет» —
-- уже его ответ.
local OPEN = { queued = true, sent = true, pending = true, signed = true, leaving = true }

-- Отдать автору ждущую запись или выписку, а о записи, на которую он уже отвечал, — спросить. Не ушло —
-- ждёт его следующего повтора рейда или Tick.
function SendSignup(key)
	local s, e = saved and saved.signed[key], store and store.list[key]
	local cert, guild = ns.Security.MyCertificate(), ns.MyGuild()
	if not s or not OPEN[s.state] or not e or not cert or not guild or ns.Comm.InLockdown() then return false end
	if ns.Comm.Away(e.name) then return false end
	local now = ns.Now()
	if signing[key] or (lastSign[key] and now - lastSign[key] < C.RAIDS_SIGN_GAP) then return false end
	local leaving = s.state == "leaving"
	local wire
	if leaving then
		wire = Codec.EncodeRaidLeave(s.id)
	else
		local _, class = UnitClass("player")
		wire = Codec.EncodeRaidSignup(s.id, cert.fp, guild, class, UnitLevel("player") or 0, s.roles, "", ns.Groups.MyIlvl(),
			s.state == "pending" or s.state == "signed")
		ns.Security.Introduce(e.name) -- автору не придётся спрашивать сертификат отдельно
	end
	signing[key], lastSign[key] = true, now
	local ok = ns.Comm.Send("WHISPER", wire, {
		target = e.name, prio = not leaving, key = (leaving and "gc:" or "gb:") .. key,
		done = function(sent, why)
			signing[key] = nil
			if not saved or saved.signed[key] ~= s then return end
			if not sent then
				ns.Log("рейды: %s к %s ждёт автора: %s", leaving and "выписка" or "запись", e.name, tostring(why))
			elseif leaving then
				s.goneAt = ns.ServerTime() -- снимется в Tick, если сервер не скажет, что автора нет
			elseif s.state == "queued" or s.state == "sent" then
				s.state, s.sentAt = "sent", ns.ServerTime()
			end
			Changed()
		end,
	})
	if not ok then signing[key] = nil end
	return ok
end

-- Записаться в рейд key (Raids.Key). Роли — из «Моих ролей». Причины отказа: gone, nocert, already,
-- banned, noroom, roles, level, ilvl, many. Отклонённая запись уходит заново.
function Raids.SignUp(key)
	local e = store and store.list[key]
	if not e or ns.ServerTime() >= e.start + C.RAIDS_AFTER then return false, "gone" end
	if not ns.IsMember() or not ns.Security.MyCertificate() or not ns.MyGuild() then return false, "nocert" end
	local s = saved.signed[key]
	if s and s.state == "banned" then return false, "banned" end
	if s and s.state ~= "leaving" and s.state ~= "full" and s.state ~= "declined" then return false, "already" end
	if e.size >= e.cap then return false, "noroom" end
	local my = ns.Groups.MyRoles()
	local roles = { t = my.t or 0, h = my.h or 0, d = my.d or 0 }
	if Sum(roles) == 0 then return false, "roles" end
	local short, low = Raids.Fits(e)
	if short then return false, "level" end
	if low then return false, "ilvl" end
	if not s and OpenSignups() >= C.RAIDS_SIGN_OPEN then return false, "many" end
	saved.signed[key] = {
		author = e.author, id = e.id, state = "queued", at = ns.ServerTime(), roles = roles, name = e.name, title = e.title,
		start = e.start,
	}
	lastSign[key] = nil
	if not AuthorAway(e) then SendSignup(key) end
	ns.Log("рейды: запись в рейд %s «%s»", e.name, e.title)
	Changed()
	return true
end

-- Выписаться. Автору, который знает о записи, уходит GC; нет его в игре — уйдёт с его повтором.
function Raids.Leave(key)
	local s = saved and saved.signed[key]
	if not s or s.state == "leaving" or s.state == "banned" then return false end
	if s.state == "queued" or s.state == "declined" or s.state == "full" then
		saved.signed[key] = nil
	else
		s.state = "leaving"
		lastSign[key] = nil
		DropList(key, s)
		local e = store.list[key]
		if e and not AuthorAway(e) then SendSignup(key) end
	end
	Changed()
	return true
end

-- Ответ автора принимается только от него и только на ту же запись.
ns.Comm.On("GD", function(msg, sender, dist)
	if dist ~= "WHISPER" or not saved then return end
	local id, answer, role = Codec.DecodeRaidReply(msg)
	local author = U.Key(sender)
	local key = id and author and Raids.Key(author, id)
	local s = key and saved.signed[key]
	if not s or s.state == "leaving" then return end
	local was, who = s.state, U.Display(sender)
	s.heardAt, answered[key], absent[key] = ns.ServerTime(), true, nil
	if answer == "W" then
		if was == "queued" or was == "sent" then
			s.state = "pending"
			ns.Print(L.RAIDS_PENDING, s.title, who)
		elseif was == "signed" then
			s.state, s.as = "pending", nil
		end
	elseif answer == "A" then
		local before = s.as
		s.state, s.as = "signed", role
		local text = ns.Groups.RoleText({ [role or "d"] = 1 })
		if was ~= "signed" then
			ns.Print(L.RAIDS_ACCEPTED, who, s.title, text)
		elseif role and before and role ~= before then
			ns.Print(L.RAIDS_ROLE_CHANGED, who, s.title, text)
		end
	elseif answer == "D" then
		s.state, s.as = "declined", nil
		if was == "banned" then
			ns.Print(L.RAIDS_UNBANNED, who, s.title)
		elseif was ~= "declined" then
			ns.Print(L.RAIDS_DECLINED, who, s.title)
		end
	elseif answer == "B" then
		s.state, s.as = "banned", nil
		if was ~= "banned" then ns.Print(L.RAIDS_BANNED, who, s.title) end
	else
		s.state, s.as = "full", nil
		if was ~= "full" then ns.Print(L.RAIDS_FULL, s.title) end
	end
	if s.state ~= "signed" then DropList(key, s) end
	Changed()
end)

-- Сервер ответил, что автора нет в игре: только что ушедшая запись до него не дошла и снова ждёт
-- его повтора рейда; выписка тоже.
ns.On("WHISPER_UNAVAILABLE", function(author)
	if not saved then return end
	local now = ns.ServerTime()
	for key, s in pairs(saved.signed) do
		if s.author == author then
			if listAsks[key] then
				listAsks[key], listWhy[key] = nil, "offline"
				Changed()
			end
			if s.state == "sent" and now - (s.sentAt or 0) <= C.RAIDS_SIGN_LOST then
				s.state, s.sentAt = "queued", nil
				-- Запись повторяется, пока автора нет: в журнал — один раз.
				if not absent[key] then ns.Log("рейды: автор рейда «%s» не в игре, запись ждёт его", s.title or "") end
				absent[key] = true
				Changed()
			elseif s.state == "leaving" and s.goneAt and now - s.goneAt <= C.RAIDS_SIGN_LOST then
				s.goneAt = nil
			end
		end
	end
end)

-- Пора ли говорить с автором о записи s без повода (Tick): ждущая запись, выписка и вопрос о решении —
-- раз в RAIDS_ASK_EVERY, а если автор уже подтвердил место после моего входа — раз в RAIDS_ASK_SIGNED.
-- Автора своей гильдии, который только что вошёл, сначала ждём по его повтору рейда: до него он ещё
-- не готов принять запись.
local function Due(key, s, now)
	if not OPEN[s.state] or (s.state == "leaving" and s.goneAt) then return false end
	local calm = s.state == "signed" and answered[key]
	local last = math.max(lastSign[key] or -1e9, lastAway[key] or -1e9)
	return now - last >= (calm and C.RAIDS_ASK_SIGNED or C.RAIDS_ASK_EVERY)
end

local function AskAuthors()
	local now = ns.Now()
	for key, s in pairs(saved.signed) do
		local e = store.list[key]
		if e and AuthorAway(e) then
			lastAway[key] = now
		elseif e and Due(key, s, now) then
			SendSignup(key)
		end
	end
end

-- «Обновить» (Refresh.lua): сверить свои записи с авторами сейчас, а свои рейды разослать заново, если
-- они уходили давно: по ним приходят записи тех, кто ждёт автора.
function Raids.Refresh()
	if not saved or not store or not ns.IsMember() then return end
	for key, s in pairs(saved.signed) do
		local e = store.list[key]
		listAt[key] = nil -- открытый на экране состав спросится заново
		if e and OPEN[s.state] and not (s.state == "leaving" and s.goneAt) and not AuthorAway(e) then
			ns.Comm.Reachable(e.name) -- игрок просит сейчас: прежний ответ сервера «нет в игре» мог устареть
			SendSignup(key)
		end
	end
	for _, raid in ipairs(saved.mine) do
		if ns.ServerTime() - (raid.sentAt or 0) >= C.RAIDS_REFRESH_GAP then dirty[raid.id] = true end
	end
	Changed()
end

---------------------------------------------------------------------------
-- Состав рейда у принятого
---------------------------------------------------------------------------
-- Состав рейда key, если автор открыл его и я принят, иначе nil: { people = { { name, class, as }, ... }
-- без автора (nil — ещё не пришёл), at — серверное время ответа, loading, why — "offline" или "silent" }.
function Raids.Roster(key)
	local s, e = saved and saved.signed[key], store and store.list[key]
	if not s or not e or not e.open or s.state ~= "signed" then return nil end
	local list = s.list
	return { people = list and list.people, at = list and list.at, loading = listAsks[key] ~= nil, why = listWhy[key] }
end

-- Нет ответа или следующей страницы за RAIDS_LIST_WAIT.
local function WaitList(key, ask)
	ns.After(C.RAIDS_LIST_WAIT, "raids list", function()
		if listAsks[key] ~= ask then return end
		if ns.Now() < ask.deadline then return WaitList(key, ask) end
		listAsks[key], listWhy[key] = nil, "silent"
		Changed()
	end)
end

-- Подробности рейда key на экране: попросить состав, если его нет или он мог измениться.
function Raids.WantRoster(key)
	if not Raids.Roster(key) or listAsks[key] or ns.Comm.InLockdown() then return end
	local s, e, now = saved.signed[key], store.list[key], ns.Now()
	local gap = listWhy[key] and C.RAIDS_LIST_RETRY or (not s.list or listStale[key]) and C.RAIDS_LIST_GAP
		or C.RAIDS_LIST_REFRESH
	if now - (listAt[key] or -1e9) < gap then return end
	if AuthorAway(e) or ns.Comm.Away(e.name) then
		listWhy[key] = "offline"
		return
	end
	local ask = { deadline = now + C.RAIDS_LIST_WAIT, got = 0, pages = {} }
	listAsks[key], listAt[key], listWhy[key] = ask, now, nil
	local sent = ns.Comm.Send("WHISPER", Codec.EncodeRaidListQuery(e.id, s.list and s.list.hash), {
		target = e.name, prio = true, key = "gl:" .. key,
		done = function(ok, why)
			if ok or listAsks[key] ~= ask then return end
			listAsks[key], listWhy[key] = nil, why == "offline" and "offline" or "silent"
			Changed()
		end,
	})
	if sent then
		WaitList(key, ask)
	elseif listAsks[key] == ask then
		listAsks[key], listWhy[key] = nil, "silent"
	end
end

-- Состав принимается только от автора рейда и только пока его ждут.
ns.Comm.On("GP", function(msg, sender, dist)
	if dist ~= "WHISPER" or not saved then return end
	local page, author = Codec.DecodeRaidList(msg), U.Key(sender)
	local key = page and author and Raids.Key(author, page.id)
	local ask, s = key and listAsks[key], key and saved.signed[key]
	if not ask or not s or s.state ~= "signed" then return end
	local now = ns.ServerTime()
	if page.n == 0 then
		if not s.list or s.list.hash ~= page.hash then return end
		s.list.at = now
	else
		-- Состав сменился между страницами: собираем заново.
		if ask.hash ~= page.hash or ask.n ~= page.n then ask.hash, ask.n, ask.got, ask.pages = page.hash, page.n, 0, {} end
		if not ask.pages[page.i] then ask.pages[page.i], ask.got = page.people, ask.got + 1 end
		ask.deadline = ns.Now() + C.RAIDS_LIST_WAIT
		if ask.got < ask.n then return end
		local people = {}
		for i = 1, ask.n do
			for _, p in ipairs(ask.pages[i]) do
				if #people < Codec.GROUP_CAP then people[#people + 1] = p end
			end
		end
		s.list = { hash = page.hash, at = now, people = people }
	end
	s.heardAt = now -- отвечает он только принятому
	listAsks[key], listWhy[key], listStale[key] = nil, nil, nil
	Changed()
end)

ns.Activity.Probe(function()
	if next(listAsks) then return { kind = "wait", text = L.ACT_RAID_LIST, detail = L.ACT_RAID_LIST_TIP } end
end)

---------------------------------------------------------------------------
-- Ответ на запрос объявлений (GQ, Groups.lua)
---------------------------------------------------------------------------
ns.On("GROUPS_ASKED", function(sender)
	if not store then return end
	local now = ns.Now()
	if next(wires) and now - lastServeMine >= C.RAIDS_SERVE_GAP then
		lastServeMine = now
		ns.After(2 + 3 * math.random(), "raids answer", function()
			for i, raid in ipairs(saved.mine) do
				local wire = i <= Raids.MyLimit() and wires[raid.id]
				if wire then ns.Comm.Send("GUILD", wire, { key = "raids:" .. raid.id }) end
			end
		end)
	end
	if not ns.Census.IsReporter() or now - lastServe < C.RAIDS_SERVE_GAP then return end
	lastServe = now
	-- Согильдиец в игре повторит свой рейд сам.
	local own, list = U.GuildKey(ns.MyGuild()), {}
	for _, e in ipairs(Raids.List()) do
		local online = U.GuildKey(e.guild) == own and ns.Roster.online[e.author]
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
-- Минут между повторами своего рейда: чем больше рейдов в расписании, тем реже повторяется каждый,
-- всё расписание — около RAIDS_PER_MIN повторов в минуту, но не чаще RAIDS_EVERY и не реже
-- RAIDS_EVERY_MAX минут.
function Raids.Every()
	local n = Count() + #(saved and saved.mine or {})
	return math.max(C.RAIDS_EVERY, math.min(C.RAIDS_EVERY_MAX, math.ceil(n / C.RAIDS_PER_MIN)))
end

local function Tick()
	if not saved or not store then return end
	local now = ns.ServerTime()
	local changed = false
	for i = #saved.mine, 1, -1 do
		local raid = saved.mine[i]
		if now >= raid.start + C.RAIDS_AFTER then
			-- Прошёл: у остальных он уйдёт сам по сроку, отдельной отмены не нужно.
			table.remove(saved.mine, i)
			Forget(raid.id)
			ns.Log("рейды: свой рейд «%s» прошёл", raid.title)
			changed = true
		end
	end
	if ns.IsMember() and not ns.Comm.InLockdown() and firstAt and ns.Now() >= firstAt then
		-- Рейды сверх числа моей роли (меня понизили) не рассылаются: у получателей они вытесняли бы
		-- друг друга. Ближние идут первыми.
		local every, limit = Raids.Every() * 60, Raids.MyLimit()
		for i, raid in ipairs(saved.mine) do
			if i > limit then break end
			local id = raid.id
			local since = now - (raid.sentAt or 0)
			if not sealing[id] and (not wires[id] or (dirty[id] and since >= C.RAIDS_UPDATE_GAP) or since >= every) then
				Broadcast(raid)
			end
		end
		AskAuthors()
	end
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
	for key, s in pairs(saved.signed) do
		if now >= (s.start or 0) + C.RAIDS_AFTER
			or (s.state == "leaving" and s.goneAt and now - s.goneAt > C.RAIDS_SIGN_LOST) then
			saved.signed[key] = nil
			changed = true
		end
	end
	if changed then Changed() end
end

local function ValidRaid(m)
	return type(m) == "table" and type(m.id) == "number" and type(m.start) == "number" and type(m.title) == "string"
		and type(m.cap) == "number"
end

local function Restore()
	ns.char.raids = type(ns.char.raids) == "table" and ns.char.raids or {}
	saved = ns.char.raids
	saved.rosters = type(saved.rosters) == "table" and saved.rosters or {}
	-- Рейд тестовых сборок: один, с roles и struck вместо need и banned.
	local mine = saved.mine
	if ValidRaid(mine) then mine = { mine } end
	saved.mine = {}
	for _, m in ipairs(type(mine) == "table" and mine or {}) do
		if ValidRaid(m) and #saved.mine < C.RAIDS_MINE then
			local need = type(m.need) == "table" and m.need or type(m.roles) == "table" and m.roles or {}
			m.need = { t = tonumber(need.t) or 0, h = tonumber(need.h) or 0, d = tonumber(need.d) or 0 }
			m.roles, m.struck = nil, nil
			m.signups = type(m.signups) == "table" and m.signups or {}
			m.banned = type(m.banned) == "table" and m.banned or {}
			m.open = m.open == true or nil
			for i = #m.signups, 1, -1 do
				local s = m.signups[i]
				if type(s) ~= "table" or type(s.key) ~= "string" or type(s.name) ~= "string" or type(s.roles) ~= "table" then
					table.remove(m.signups, i)
				elseif s.state ~= "accepted" then
					s.state, s.as = "pending", nil
				end
			end
			saved.mine[#saved.mine + 1] = m
		end
	end
	SortMine()
	saved.sentAt = nil
	local signed = type(saved.signed) == "table" and saved.signed or {}
	saved.signed = {}
	for key, s in pairs(signed) do
		if type(s) == "table" and type(s.id) == "number" and type(s.state) == "string" and type(s.roles) == "table" then
			-- Запись тестовых сборок — по ключу автора.
			if not s.author then
				s.author, key = key, Raids.Key(key, s.id)
				if s.state == "signed" then s.state = "pending" end
			end
			if type(s.list) ~= "table" or type(s.list.people) ~= "table" then s.list = nil end
			saved.signed[key] = s
		end
	end
	ns.store.raids = type(ns.store.raids) == "table" and ns.store.raids or {}
	store = ns.store.raids
	store.list = type(store.list) == "table" and store.list or {}
	store.closed = type(store.closed) == "table" and store.closed or {}
	for key, e in pairs(store.list) do
		if type(e) ~= "table" or type(e.start) ~= "number" or type(e.title) ~= "string" or type(e.guild) ~= "string"
			or type(e.author) ~= "string" then
			store.list[key] = nil
		end
	end
	for key in pairs(store.closed) do
		if not tostring(key):find("#", 1, true) then store.closed[key] = nil end
	end
end

ns.On("LOGIN", function()
	Restore()
	local guild = ns.MyGuild()
	guildKey = guild and U.GuildKey(guild) or nil
	-- Рейды прежней гильдии: персонаж сменил её, пока был не в игре.
	if guildKey then
		for i = #saved.mine, 1, -1 do
			if U.GuildKey(saved.mine[i].guild or "") ~= guildKey then table.remove(saved.mine, i) end
		end
	end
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
	wipe(saved.signed)
	wipe(saved.mine)
	wipe(wires)
	wipe(sealing)
	wipe(dirty)
	Changed()
end)

ns.RegisterEvent("UPDATE_INSTANCE_INFO", function() ns.SafeCall("raids saves", SavesUpdated) end)
-- Босс убит: ENCOUNTER_END с успехом, на старых клиентах — BOSS_KILL. Повтор безвреден.
pcall(ns.RegisterEvent, "ENCOUNTER_END", function(_, _, _, _, success)
	if success == 1 or success == true then ns.SafeCall("raids boss", BossKilled) end
end)
pcall(ns.RegisterEvent, "BOSS_KILL", function() ns.SafeCall("raids boss", BossKilled) end)
