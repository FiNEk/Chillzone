-- Chillzone: поиск групп. Доска объявлений объединения: «собираю группу» и «ищу группу».
--
-- Объявление G1 подписывается и расходится как строка чата: S1 по GUILD своей гильдии и через
-- реле остальным (режим P). Автор повторяет его раз в every минут. Получатели держат запись
-- два повтора и запас, считая от подписанного времени пакета, поэтому пересланный позже
-- старый пакет срок не продлевает. Порядок пакетов автора — по времени и номеру из конверта
-- S1: снятое объявление (X) старым пакетом не вернуть.
--
-- Реле и репортёры 0.13.1 и старше G1 не пересылают. Поэтому через реле объявление уходит ещё
-- и второй подписью в конверте строки чата (Codec.WrapGroup): его они пересылают как строку, а
-- их чат его молча отбрасывает. Своей гильдии по GUILD уходит только родной G1. Конверт
-- подписывается после родного пакета, и на доске получателя остаётся он; родной пакет с тем же
-- текстом запоминается отдельно: им репортёр отвечает на GQ, его читают и клиенты 0.14.0.
--
-- Заявки (GA), их отзыв (GW) и ответ автора (GR) идут шёпотом напрямую. Отправителя шёпота
-- подтверждает сервер, принадлежность к объединению — сертификат по отпечатку (как OQ в
-- Online.lua). Класс и уровень в заявке — слова просящего.
--
-- Запись не собирает группу игры: автор записывает просящего (ответ GR A), место и роль за
-- ним, а позвать в группу можно потом, когда наберутся (ответ GR I и приглашение игры). Пока
-- ждут, записанный и сам автор вольны быть в любой группе. Клиенты 0.15.1 и старше ответ A
-- молча пропускают: у них заявка остаётся «отправленной» до приглашения.
--
-- Вошедший позже просит объявления запросом GQ по GUILD: авторы из его гильдии повторяют
-- свой последний пакет, репортёр отдаёт чужие (RG) из своей памяти.
--
-- Приглашение в группу — только из щелчка игрока. Роль игрока игра аддону не сообщает:
-- роли называет сам просящий, нужные роли ведёт автор объявления. Имена состава группы
-- по сети не передаются: в объявлении только классы и роли тех, кто уже в группе (поле comp
-- G1, как GM в Olympus Groups.lua). В группе игры бывают люди без аддона и вне объединения,
-- на доску они не просились. Состав меняется вместе с размером, отдельных пакетов нет.
-- Название объявления — свободный текст: списка мест в аддоне нет,
-- список занятий игры (C_LFGList) служит только подсказкой: название для поля и рекомендуемые
-- уровни места рядом с названием (Groups.Levels). Сроки и лимиты портированы из Olympus
-- Groups.lua и Board.lua.
--
-- Уровень предметов (ilvl) — средний по надетым, его называет игра (GetAverageItemLevel). Он идёт
-- хвостовым полем в G1 и GA, а у группы ещё и нужный уровень предметов: это слова автора и
-- просящего, как класс и уровень. Клиенты 0.20.1 и старше поля не читают, заявки от них приходят
-- без ilvl. Фильтры доски («Моя роль», «Подхожу») — только на этом клиенте, по сети не идут.
local ADDON, ns = ...

local U = ns.Util
local C = ns.Config
local Codec = ns.Codec
local L = ns.L

local Groups = {}
ns.Groups = Groups

Groups.KINDS = { "D", "R", "P", "Q", "O" }
Groups.ROLES = { "t", "h", "d" }
Groups.CAPS = { 5, 10, 20, 25, 40 }

local board = {} -- [ключ автора] = объявление с доски
local closed = {} -- [ключ автора] = { at, seq } снятого объявления: старый пакет его не вернёт
-- [ключ автора] = моя заявка: { id, at, state = "sent" | "signed" | "invited" | "declined", sending,
-- restored }; sending — GA ещё в очереди отправки, сервер её пока не принял; restored — запись
-- пережила /reload, а объявления на доске ещё нет.
local applied = {}
local lastApply = {} -- [ключ автора] = когда я просился к нему
local lastHeard = {} -- [ключ просящего] = когда он просился ко мне

-- ns.char.groups: моё объявление, заявки ко мне, мои записи, роли и время последней строки в
-- общий чат (announced, по часам сервера) переживают /reload
local saved
local mine -- моё объявление: { mode, id, kind, title, note, roles = { t, h, d }, cap, min, minIlvl }
-- Заявки ко мне по порядку: { key, name, guild, class, level, ilvl, roles, note, at, state, took }.
-- state: "new" — ждёт ответа, "signed" — записан, "invited" — записан и позван; took — роль,
-- которую он занял в «Кого ещё ищем».
local applicants = {}
local declined = {} -- [ключ] = true: кому я отказал по этому объявлению
local myWire -- последний подписанный пакет моего объявления: им же отвечаю на GQ
local sealing, dirty = false, false
local wrapMsg, wrapFor -- конверт, ещё не отданный в подпись: текст G1 и номер объявления
local wrapAt, wrapId = -1e9, nil -- когда и для какого объявления подписан последний конверт
local lastSent, nextBeat, sentSize, sentComp = -1e9, 0, nil, nil
local shownIlvl -- мой уровень предметов, который видит вкладка
local lastRaise, raises = -1e9, {}
local lastAsk, lastServe, lastServeMine = -1e9, -1e9, -1e9
local askAt -- когда после входа просить объявления; nil — уже просили
local rosterPending = false

Groups.stats = { heard = 0, stale = 0, served = 0, wrapped = 0 }

---------------------------------------------------------------------------
-- Игрок и его группа
---------------------------------------------------------------------------
local function GroupSize()
	local n = GetNumGroupMembers and GetNumGroupMembers() or 0
	return math.max(1, n)
end

local function InGroup()
	return (IsInGroup and IsInGroup()) and true or false
end

-- Звать в группу может одиночка или лидер: только он приглашает наверняка.
local function Leading()
	return not InGroup() or ((UnitIsGroupLeader and UnitIsGroupLeader("player")) and true or false)
end
Groups.Leading = Leading

local function Me()
	local _, class = UnitClass("player")
	return class, UnitLevel("player") or 0
end

-- Средний уровень надетых предметов целым числом; 0 — игра его не называет. Игра отдаёт средний
-- по лучшим вещам с сумками и по надетым: в заявке и объявлении — надетые.
local function MyIlvl()
	if type(GetAverageItemLevel) ~= "function" then return 0 end
	local ok, overall, equipped = pcall(GetAverageItemLevel)
	local v = ok and (tonumber(equipped) or tonumber(overall)) or nil
	if not v or v ~= v or v <= 0 then return 0 end
	return math.min(Codec.GROUP_ILVL, math.floor(v))
end
Groups.MyIlvl = MyIlvl

-- Кто сейчас со мной в группе, кроме меня: [ключ] = класс от игры (или true, если игра его не
-- назвала). Имена остаются на этом клиенте.
local function MemberKeys()
	local out = {}
	local n = GetNumGroupMembers and GetNumGroupMembers() or 0
	if n < 2 or not UnitFullName then return out end
	local raid = IsInRaid and IsInRaid()
	for i = 1, raid and n or n - 1 do
		local unit = (raid and "raid" or "party") .. i
		local name, realm = UnitFullName(unit)
		if type(name) == "string" and name ~= "" then
			local key = U.Key((U.ParsePlayer(name, realm, ns.realm)))
			if key and key ~= ns.myKey then
				local class
				if UnitClass then class = select(2, UnitClass(unit)) end
				out[key] = type(class) == "string" and class ~= "" and class or true
			end
		end
	end
	return out
end
Groups.MemberKeys = MemberKeys

-- Сколько записано ко мне, считая позванных.
local function Signed()
	local n = 0
	for _, a in ipairs(applicants) do
		if a.state ~= "new" then n = n + 1 end
	end
	return n
end

-- Одна роль из отмеченных или nil: при нескольких неизвестно, кем игрок пойдёт.
local function OneRole(r)
	local one
	for _, k in ipairs(Groups.ROLES) do
		if type(r) == "table" and (tonumber(r[k]) or 0) > 0 then
			if one then return nil end
			one = k
		end
	end
	return one
end

-- Кто в собираемой группе, по записи на человека: { class, role }, без имён. Я — с ролью, если в
-- «Моих ролях» отмечена одна. Записанные и позванные — с занятой ролью (или одной своей) и
-- классом из заявки, а уже вошедшие в мою группу игры — с классом от игры. Группа игры, где я
-- лидер, добавляет и тех, кто в ней мимо записи: их роль неизвестна. Чужая группа, где я не
-- лидер, не в счёт: в ней я сам по себе.
local function People()
	local out = { { class = (Me()), role = OneRole(Groups.MyRoles()) } }
	local party = Leading() and MemberKeys() or {}
	local listed = {}
	for _, a in ipairs(applicants) do
		if a.state ~= "new" then
			listed[a.key] = true
			local class = party[a.key]
			out[#out + 1] = { class = type(class) == "string" and class or a.class, role = a.took or OneRole(a.roles) }
		end
	end
	for key, class in pairs(party) do
		if not listed[key] then out[#out + 1] = { class = type(class) == "string" and class or nil } end
	end
	return out
end

-- Размер собираемой группы — столько, сколько людей в People: я, записанные и, если я лидер
-- группы игры, те, кто в ней мимо записи.
local function Size()
	return math.min(#People(), Codec.GROUP_CAP)
end
Groups.Size = Size

-- Состав моей группы так, как его увидят остальные: { { class, role, count } } по ролям (Codec.DecodeComp).
function Groups.Composition()
	return (Codec.DecodeComp(Codec.GroupComp(People())))
end

-- Заявки без ответа: их число горит кружком на кнопке у миникарты и на значке «Группы».
function Groups.Waiting()
	return #applicants - Signed()
end

-- Группа игры, где я лидер, заполнена: собирать больше некого.
local function PartyFull(cap)
	return InGroup() and Leading() and GroupSize() >= cap
end

local function AnyRole(r)
	return type(r) == "table" and ((r.t or 0) > 0 or (r.h or 0) > 0 or (r.d or 0) > 0)
end

local function CopyRoles(r, flags)
	local out = {}
	for _, k in ipairs(Groups.ROLES) do
		local n = math.max(0, math.min(Codec.GROUP_CAP, math.floor(tonumber(type(r) == "table" and r[k]) or 0)))
		out[k] = flags and math.min(1, n) or n
	end
	return out
end

-- «танк, 2 лекаря»: counts — писать числа (нужные роли группы), иначе только названия.
function Groups.RoleText(r, counts)
	local out = {}
	for _, k in ipairs(Groups.ROLES) do
		local n = type(r) == "table" and r[k] or 0
		if n > 0 then
			local key = "GROUPS_ROLE_" .. k:upper()
			if counts and n > 1 then
				out[#out + 1] = n .. " " .. U.Plural(n, L[key], L[key .. "_FEW"], L[key .. "_MANY"])
			else
				out[#out + 1] = L[key]
			end
		end
	end
	return table.concat(out, ", ")
end

---------------------------------------------------------------------------
-- Мои роли: запоминаются на персонажа, подставляются в заявку и в «ищу группу»
---------------------------------------------------------------------------
function Groups.MyRoles()
	local r = saved and saved.roles or {}
	return { t = r.t and 1 or 0, h = r.h and 1 or 0, d = r.d and 1 or 0 }
end

function Groups.SetRole(role, on)
	if not saved or (role ~= "t" and role ~= "h" and role ~= "d") then return end
	saved.roles[role] = on and true or false
	ns.Fire("GROUPS")
end

-- Отметка «сообщить в общий чат» при размещении.
function Groups.Announcing()
	return not saved or saved.announce ~= false
end

function Groups.SetAnnouncing(on)
	if saved then saved.announce = on and true or false end
end

---------------------------------------------------------------------------
-- Доска
---------------------------------------------------------------------------
local function Count()
	local n = 0
	for _ in pairs(board) do n = n + 1 end
	return n
end

-- Чем больше объявлений, тем реже каждое повторяется: вся доска — около GROUPS_PER_MIN в минуту.
local function Every()
	return math.max(C.GROUPS_EVERY_MIN, math.min(C.GROUPS_EVERY_MAX, math.ceil((Count() + 1) / C.GROUPS_PER_MIN)))
end

-- at — время подписи пакета, по которому судить (по умолчанию пакета на доске).
local function Expired(e, now, at)
	return now >= e.raised + C.GROUPS_LIFE + 60 or now >= (at or e.at) + (2 * e.every + 2) * 60
end

-- Родной пакет записи доски и время его подписи или nil. Родной пакет с тем же текстом G1, что
-- и конверт на доске, — то же объявление в том же виде, даже если подписан раньше (конверт правки
-- ждёт GROUPS_WRAP_GAP). Срок родного пакета считается по его собственному времени.
local function Native(e)
	if e.native then return e.native, e.nativeAt end
	if not e.wrapped then return e.wire, e.at end
end

local function Stamp(wire)
	local at, seq = (type(wire) == "string" and wire or ""):match("^S1~[%w_-]+~(%d+)~(%d+)~")
	return tonumber(at), tonumber(seq)
end

local function Newer(at, seq, than)
	return not than or at > than.at or (at == than.at and seq > than.seq)
end

local function Drop(key)
	if not board[key] then return false end
	board[key] = nil
	applied[key] = nil
	return true
end

function Groups.Receive(msg, _, dist, ctx)
	if dist ~= "GUILD" and dist ~= "RELAY" then return end
	local c = ctx and ctx.authenticated and ctx.certificate
	if not c or not ns.IsMember() then return end
	local l = Codec.DecodeGroup(msg)
	if not l or not U.IsMemberGuild(l.guild) then return end
	local key = c.key
	if not key or key == ns.myKey or U.GuildKey(c.guild) ~= U.GuildKey(l.guild) then return end
	local own, theirs = U.GuildKey(ns.MyGuild()), U.GuildKey(l.guild)
	if dist == "GUILD" and theirs ~= own then return end -- по GUILD пишут только согильдийцы
	if dist == "RELAY" and theirs == own then return end -- своя гильдия приходит напрямую
	local at, seq = Stamp(ctx.wire)
	if not at then return end
	-- Конверт строки чата (Codec.WrapGroup): Comm.Dispatch уже достал из него G1.
	local wrapped = ctx.wrapped == true
	Groups.stats.heard = Groups.stats.heard + 1
	if wrapped then Groups.stats.wrapped = Groups.stats.wrapped + 1 end
	local old = board[key]
	if not Newer(at, seq, closed[key]) or not Newer(at, seq, old) then
		-- Родная копия пришла позже конверта с тем же текстом: на доске остаётся конверт, а
		-- родной пакет нужен для ответа на GQ.
		if not wrapped and old and old.wrapped and old.text == msg and (not old.nativeAt or at > old.nativeAt) then
			old.native, old.nativeAt = ctx.wire, at
		end
		Groups.stats.stale = Groups.stats.stale + 1
		return
	end
	-- Журнал: по нему видно, дошло ли объявление и каким путём. Повторы того же объявления
	-- и вторая копия той же рассылки не пишутся.
	local via = (dist == "GUILD" and "своя гильдия" or "реле") .. (wrapped and ", в конверте чата" or "")
	if l.mode == "X" then
		closed[key] = { at = at, seq = seq }
		-- Записанному — строка в чат: места больше нет. Кто уже в группе автора, тот дождался.
		local a = applied[key]
		if a and a.id == l.id then
			applied[key] = nil
			if (a.state == "signed" or a.state == "invited") and not MemberKeys()[key] then
				ns.Print(L.GROUPS_CANCELLED, U.Display(c.name))
			end
		end
		if Drop(key) then
			ns.Log("группы: %s <%s> снял объявление (%s)", U.Display(c.name), l.guild, via)
			ns.Fire("GROUPS")
		end
		return
	end
	l.key, l.name, l.at, l.seq, l.wire, l.cert = key, U.Display(c.name), at, seq, ctx.wire, c.raw
	l.text, l.wrapped = msg, wrapped or nil
	l.raised = math.min(l.id, at) -- размещено не позже, чем подписано
	-- Конверт с тем же текстом сменяет родную копию на доске, но родной пакет остаётся при записи.
	if wrapped and old and old.text == msg then l.native, l.nativeAt = Native(old) end
	local ignored = ns.store and ns.store.ignore[key]
	local late = Expired(l, ns.ServerTime())
	if ignored or late or (not old and Count() >= C.GROUPS_MAX) then
		if not ignored then
			ns.Log("группы: объявление %s <%s> не принято: %s (%s)", l.name, l.guild,
				late and "пришло просроченным" or "доска полна", via)
		end
		if Drop(key) then ns.Fire("GROUPS") end
		return
	end
	-- Новое объявление того же автора: прежняя заявка к нему уже не относится.
	local a = applied[key]
	if a and a.id ~= l.id then applied[key] = nil end
	if a and a.id == l.id then a.restored = nil end
	if not old or old.id ~= l.id then
		ns.Log("группы: объявление %s <%s> принято (%s)", l.name, l.guild, via)
	end
	board[key] = l
	ns.Fire("GROUPS")
end
ns.Comm.On("G1", Groups.Receive)

-- Фильтры доски на этом персонаже: role — только группы с местом под одну из моих ролей, fit —
-- без групп, куда не пускает уровень персонажа или предметов.
Groups.FILTERS = { "role", "fit" }

function Groups.Only()
	local only = saved and saved.only or {}
	return { role = only.role == true, fit = only.fit == true }
end

function Groups.SetOnly(name, on)
	if not saved or (name ~= "role" and name ~= "fit") then return end
	saved.only[name] = on and true or nil
	ns.Fire("GROUPS")
end

-- Есть место под одну из моих ролей: автор ищет её или «любые роли», и группа не полна. Без моих
-- ролей фильтр ничего не скрывает: судить не по чему.
local function RoomForMe(e, roles)
	if not AnyRole(roles) then return true end
	if e.size >= e.cap then return false end
	if not AnyRole(e.roles) then return true end
	for _, k in ipairs(Groups.ROLES) do
		if roles[k] > 0 and (e.roles[k] or 0) > 0 then return true end
	end
	return false
end
Groups.RoomForMe = RoomForMe

-- Объявления для вкладки: группы и игроки, новые сверху. kind — только этот вид мест, only —
-- фильтры групп как у Groups.Only (игроков они не касаются; группа с моей заявкой видна всегда).
-- У записи: applied — состояние моей заявки, sending — заявка ещё ждёт отправки,
-- short — мой уровень ниже нужного, lowIlvl — мой уровень предметов ниже нужного.
function Groups.List(kind, only)
	local groups, players = {}, {}
	local _, level = Me()
	local ilvl, roles = MyIlvl(), Groups.MyRoles()
	for key, e in pairs(board) do
		if not kind or e.kind == kind then
			local a = applied[key]
			e.applied = a and a.id == e.id and a.state or nil
			e.sending = a and a.id == e.id and a.sending or nil
			e.short = e.min > 0 and level < e.min
			e.lowIlvl = (e.minIlvl or 0) > 0 and ilvl < e.minIlvl
			local shown = e.mode ~= "G" or e.applied or not only
				or ((not only.role or RoomForMe(e, roles)) and (not only.fit or (not e.short and not e.lowIlvl)))
			if shown then
				local list = e.mode == "G" and groups or players
				list[#list + 1] = e
			end
		end
	end
	local function order(a, b)
		if a.raised ~= b.raised then return a.raised > b.raised end
		return a.key < b.key
	end
	table.sort(groups, order)
	table.sort(players, order)
	return groups, players
end

function Groups.Get(key)
	return board[key]
end

-- Сколько объявлений на доске, считая моё.
function Groups.Count()
	return Count() + (mine and 1 or 0)
end

---------------------------------------------------------------------------
-- Моё объявление
---------------------------------------------------------------------------
local LOWERED = { expired = "GROUPS_LOWERED_EXPIRED", full = "GROUPS_LOWERED_FULL", joined = "GROUPS_LOWERED_JOINED" }
local LOWERED_LOG = { expired = "вышел срок", full = "группа полна", joined = "я вошёл в группу" }

local function Forget()
	mine, myWire, dirty, sentSize, sentComp = nil, nil, false, nil, nil
	wrapMsg, wrapFor = nil, nil
	wipe(applicants)
	wipe(declined)
	wipe(lastHeard)
	if saved then saved.mine = nil end
end

-- Отложенный конверт моего объявления — в подпись и через реле, если пауза GROUPS_WRAP_GAP прошла.
-- Своей гильдии конверт не нужен: она читает родной пакет по GUILD.
local function SendWrapped()
	if not wrapMsg then return end
	if not mine or mine.id ~= wrapFor then
		wrapMsg, wrapFor = nil, nil
		return
	end
	if wrapId == wrapFor and ns.Now() - wrapAt < C.GROUPS_WRAP_GAP then return end
	local id, inner = wrapFor, Codec.WrapGroup(wrapMsg)
	if not inner then
		wrapMsg, wrapFor = nil, nil
		return
	end
	local ok, why = ns.Security.Seal(inner, function(wire, failed)
		if not wire then
			ns.Log("группы: конверт объявления не подписан: %s", tostring(failed))
			return
		end
		if mine and mine.id == id then ns.Relay.Out("P", wire) end
	end)
	if not ok then
		-- Очередь подписей полна — повтор в следующий тик. Без сертификата ждать нечего.
		if why ~= "busy" then
			wrapMsg, wrapFor = nil, nil
			ns.Log("группы: конверт объявления не подписан: %s", tostring(why))
		end
		return
	end
	wrapMsg, wrapFor, wrapAt, wrapId = nil, nil, ns.Now(), id
end

-- Конверт для читателей за реле и репортёрами 0.13.1 и старше. Отдаётся в подпись из обратного
-- вызова родного пакета: строка в общий чат, которую Raise подписывает сразу за родным пакетом,
-- уходит раньше конверта. Отказ родной подписи конверту не мешает, и наоборот.
local function Wrap(msg, id)
	wrapMsg, wrapFor = msg, id
	SendWrapped()
end

local function Broadcast(prio)
	local guild = ns.MyGuild()
	if not mine or not guild then return false, "failed" end
	local class, level = Me()
	local people, every = People(), Every()
	local size = math.min(#people, Codec.GROUP_CAP)
	local msg = Codec.EncodeGroup({
		mode = mine.mode, id = mine.id, guild = guild, class = class, level = level, kind = mine.kind,
		roles = mine.roles, size = mine.mode == "G" and size or 1, cap = mine.cap, min = mine.min,
		every = every, title = mine.title, note = mine.note, comp = people, ilvl = MyIlvl(), minIlvl = mine.minIlvl,
	})
	if not msg then return false, "failed" end
	local id, now = mine.id, ns.Now()
	dirty, sealing, lastSent, nextBeat = false, true, now, now + every * 60
	sentSize, sentComp = size, Codec.GroupComp(people)
	local ok, why = ns.Security.Seal(msg, function(wire)
		sealing = false
		if not mine or mine.id ~= id then return end -- сняли, пока шла подпись
		if wire then
			local first = myWire == nil
			myWire = wire
			ns.Comm.Send("GUILD", wire, { prio = prio, key = "groups:mine" })
			local relayed = ns.Relay.Out("P", wire)
			-- Повторы в журнал не идут, пока реле отвечает: иначе запись раз в every минут.
			if not relayed then
				ns.Log("группы: своё объявление ушло гильдии, отвечающего реле нет: остальным уйдёт после его ответа")
			elseif first then
				ns.Log("группы: своё объявление ушло гильдии и реле")
			end
		else
			dirty = true
		end
		Wrap(msg, id)
	end)
	if not ok then
		sealing, dirty = false, true
		return false, why
	end
	return true
end

function Groups.Mine()
	return mine
end

-- Заявки ко мне, как пришли. У записи party — игрок сейчас в моей группе игры.
function Groups.Applicants()
	local members = #applicants > 0 and MemberKeys() or nil
	for _, a in ipairs(applicants) do a.party = members and members[a.key] and true or nil end
	return applicants
end

function Groups.Lower(reason)
	if not mine then return false end
	local id, guild = mine.id, ns.MyGuild()
	Forget()
	local msg = guild and ns.IsMember() and Codec.EncodeGroup({ mode = "X", id = id, guild = guild })
	if msg then
		ns.Security.Seal(msg, function(wire)
			if not wire then return end
			ns.Comm.Send("GUILD", wire, { prio = true, key = "groups:mine" })
			ns.Relay.Out("P", wire)
		end)
		-- Снятие — и в конверте, сразу и своей подписью: без него за реле 0.13.1 объявление
		-- провисело бы до конца срока.
		local wrapped = Codec.WrapGroup(msg)
		if wrapped then
			ns.Security.Seal(wrapped, function(wire)
				if wire then ns.Relay.Out("P", wire) end
			end)
		end
	end
	if reason and LOWERED[reason] then ns.Print(L[LOWERED[reason]]) end
	ns.Log("группы: своё объявление снято (%s)", LOWERED_LOG[reason] or "сам автор")
	ns.Fire("GROUPS")
	return true
end

-- Сколько секунд до следующего размещения (0 — можно сейчас).
function Groups.RaiseWait()
	local now = ns.Now()
	local wait = math.max(0, lastRaise + C.GROUPS_LIST_GAP - now)
	while raises[1] and now - raises[1] >= 3600 do table.remove(raises, 1) end
	if #raises >= C.GROUPS_LIST_HOUR then wait = math.max(wait, raises[1] + 3600 - now) end
	return math.ceil(wait)
end

local function Normalize(spec)
	local mode = spec.mode == "P" and "P" or "G"
	local cap = math.floor(tonumber(spec.cap) or 5)
	if cap < 2 or cap > Codec.GROUP_CAP then cap = 5 end
	return {
		mode = mode,
		kind = Codec.GROUP_KINDS[spec.kind] and spec.kind or "O",
		title = Codec.GroupText(spec.title, Codec.GROUP_TITLE),
		note = Codec.GroupText(spec.note, Codec.GROUP_NOTE),
		roles = CopyRoles(spec.roles, mode == "P"),
		cap = mode == "G" and cap or 0,
		min = math.max(0, math.min(255, math.floor(tonumber(spec.min) or 0))),
		minIlvl = mode == "G" and math.max(0, math.min(Codec.GROUP_ILVL, math.floor(tonumber(spec.minIlvl) or 0))) or 0,
	}
end

local function AnnounceText(l, title)
	if l.mode == "G" then
		local need = Groups.RoleText(l.roles, true)
		return L.GROUPS_ANNOUNCE_G:format(title) .. (need ~= "" and (" " .. L.GROUPS_ANNOUNCE_NEED:format(need)) or "")
			.. " " .. L.GROUPS_ANNOUNCE_TAIL
	end
	local class, level = Me()
	local who = (L.CLASS[class] or "?") .. ", " .. level
	return L.GROUPS_ANNOUNCE_P:format(who, Groups.RoleText(l.roles))
		.. (title ~= "" and (" " .. L.GROUPS_ANNOUNCE_WANT:format(title)) or "") .. " " .. L.GROUPS_ANNOUNCE_TAIL
end

-- Строка для общего чата: её видят и те, кто не открывал вкладку. Отправляется из нажатия:
-- строка /cz1 уходит и в канал игры (Chat.Send). true — ушла; время запоминается на персонажа,
-- от него считается пауза до повтора. Уровни идут в скобках после названия, если строка с ними
-- остаётся одной частью: каждая часть — отдельная строка канала из бюджета сервера.
local function Announce(l)
	if not ns.Chat then return false end
	local text = AnnounceText(l, l.title)
	local levels = l.title ~= "" and Groups.Needs(l.title, l.mode == "G" and l.min or 0, l.minIlvl) or ""
	if levels ~= "" then
		local full = AnnounceText(l, L.GROUPS_TITLE_LEVELS:format(l.title, levels))
		if #full <= ns.Chat.PartBudget() or #text > ns.Chat.PartBudget() then text = full end
	end
	if not ns.Chat.Send("A", text) then return false end
	if saved then saved.announced = ns.ServerTime() end
	return true
end

-- Сколько секунд до следующей строки о своём объявлении в общий чат (0 — можно сейчас).
function Groups.AnnounceWait()
	local at = saved and saved.announced
	if type(at) ~= "number" then return 0 end
	return math.max(0, math.min(C.GROUPS_ANNOUNCE_GAP, math.ceil(at + C.GROUPS_ANNOUNCE_GAP - ns.ServerTime())))
end

-- Ещё раз написать о своём объявлении в общий чат: строка с нынешними «Нужны», не чаще раза в
-- GROUPS_ANNOUNCE_GAP. Вызывается только из нажатия. Причины отказа: "gone" — объявления нет,
-- "full" — мест в группе не осталось, "repeat" и секунды — пауза не прошла, "chat" — строку не
-- отправил Chat.Send, причину он уже сказал сам.
function Groups.Announce()
	if not mine then return false, "gone" end
	if mine.mode == "G" and Size() >= mine.cap then return false, "full" end
	local wait = Groups.AnnounceWait()
	if wait > 0 then return false, "repeat", wait end
	if not Announce(mine) then return false, "chat" end
	ns.Log("группы: строка о своём объявлении повторена в общем чате")
	return true
end

-- Разместить объявление или поправить своё. spec: { mode = "G" | "P", kind, title, note,
-- roles = { t, h, d }, cap, min, minIlvl, announce }. Возвращает true или false и причину:
-- "member", "nocert", "ingroup", "title", "roles", "full", "wait" (и секунды), причины
-- Security.Seal. Правка того же вида объявления лимит размещений не тратит. Собирать можно и из
-- чужой группы: звать записанных автор будет, когда выйдет из неё или станет лидером.
function Groups.Raise(spec)
	if not ns.IsMember() or not ns.MyGuild() then return false, "member" end
	if not ns.Security.MyCertificate() then return false, "nocert" end
	local l = Normalize(spec or {})
	if l.mode == "G" then
		if l.title == "" then return false, "title" end
		-- Записанные остаются при правке: мест должно хватить им всем.
		if PartyFull(l.cap) or 1 + Signed() > l.cap then return false, "full" end
	else
		if InGroup() then return false, "ingroup" end
		if not AnyRole(l.roles) then return false, "roles" end
	end
	local edit = mine ~= nil and mine.mode == l.mode
	local before = mine
	if not edit then
		local wait = Groups.RaiseWait()
		if wait > 0 then return false, "wait", wait end
		l.id = ns.ServerTime()
	else
		l.id = mine.id
	end
	mine = l
	local ok, why = Broadcast(true)
	if not ok then
		mine = before
		return false, why
	end
	saved.mine = l
	if not edit then
		-- Другое объявление: заявки и пакет прежнего к нему не относятся.
		wipe(applicants)
		wipe(declined)
		wipe(lastHeard)
		myWire = nil
		local now = ns.Now()
		lastRaise, raises[#raises + 1] = now, now
		if spec.announce then ns.SafeCall("groups announce", Announce, l) end
	end
	ns.Fire("GROUPS")
	return true
end

-- Автор сам правит нужные роли: игра не говорит, кем пришёл человек.
function Groups.SetNeed(role, n)
	if not mine or mine.mode ~= "G" or (role ~= "t" and role ~= "h" and role ~= "d") then return end
	n = math.max(0, math.min(Codec.GROUP_CAP, math.floor(tonumber(n) or 0)))
	if mine.roles[role] == n then return end
	mine.roles[role] = n
	dirty = true
	ns.Fire("GROUPS")
end

---------------------------------------------------------------------------
-- Заявки: сторона просящего
---------------------------------------------------------------------------
local function OpenApplies()
	local n = 0
	for _, a in pairs(applied) do
		if a.state == "sent" then n = n + 1 end
	end
	return n
end

-- Попроситься в группу автора key. Причины отказа: "gone", "nocert", "lockdown", "already",
-- "noroom", "wait", "many", "roles", "level", "ilvl", "failed".
function Groups.Apply(key, roles, note)
	local e = board[key]
	if not e or e.mode ~= "G" then return false, "gone" end
	local cert, guild = ns.Security.MyCertificate(), ns.MyGuild()
	if not cert or not guild then return false, "nocert" end
	if ns.Comm.InLockdown() then return false, "lockdown" end
	local a, now = applied[key], ns.Now()
	if a and a.id == e.id then return false, "already" end
	if e.size >= e.cap then return false, "noroom" end
	if lastApply[key] and now - lastApply[key] < C.GROUPS_APPLY_GAP then return false, "wait" end
	if OpenApplies() >= C.GROUPS_APPLY_OPEN then return false, "many" end
	roles = CopyRoles(roles, true)
	if not AnyRole(roles) then return false, "roles" end
	local class, level = Me()
	if e.min > 0 and level < e.min then return false, "level" end
	local ilvl = MyIlvl()
	if (e.minIlvl or 0) > 0 and ilvl < e.minIlvl then return false, "ilvl" end
	-- «Заявка отправлена» — только когда сервер принял GA; до того она «отправляется».
	local entry = { id = e.id, at = now, state = "sent", roles = roles, sending = true }
	local name = e.name
	ns.Security.Introduce(name) -- автору не придётся спрашивать сертификат отдельно
	local sent = ns.Comm.Send("WHISPER", Codec.EncodeGroupApply(e.id, cert.fp, guild, class, level, roles, note, ilvl), {
		target = name, prio = true, key = "ga:" .. key,
		done = function(ok, why)
			if applied[key] ~= entry then return end
			if ok then
				entry.sending = nil
				ns.Fire("GROUPS")
				return
			end
			applied[key] = nil
			if why == "offline" then
				ns.Print(L.GROUPS_APPLY_FAILED, name)
			else
				-- Очередь не отправила заявку (простой, переполнение, отказ сервера): до автора
				-- ничего не дошло, проситься снова можно сразу.
				lastApply[key] = nil
				ns.Log("группы: заявка к %s не ушла: %s", name, tostring(why))
				ns.Print(L.GROUPS_APPLY_NOT_SENT, name)
			end
			ns.Fire("GROUPS")
		end,
	})
	if not sent then return false, "failed" end
	applied[key], lastApply[key] = entry, now
	ns.Fire("GROUPS")
	return true
end

-- Отозвать заявку или выписаться: автор освободит место.
function Groups.Withdraw(key)
	local a = applied[key]
	if not a then return false end
	applied[key] = nil
	local e = board[key]
	if e and e.id == a.id and a.state ~= "declined" then
		ns.Comm.Send("WHISPER", Codec.EncodeGroupWithdraw(a.id), { target = e.name, key = "gw:" .. key })
	end
	ns.Fire("GROUPS")
	return true
end

-- Ответ принимается только от того, к кому я просился, и только на ту же заявку.
ns.Comm.On("GR", function(msg, sender, dist)
	if dist ~= "WHISPER" then return end
	local id, answer = Codec.DecodeGroupReply(msg)
	local key = U.Key(sender)
	local a = key and applied[key]
	if not id or not a or a.id ~= id or a.state == "declined" then return end
	if answer == "A" then
		-- Повтор записи и запоздавшая запись после приглашения ничего не меняют. Кого автор уже
		-- позвал в группу сам, тому «позовёт потом» не пишется.
		if a.state ~= "sent" then return end
		a.state = "signed"
		if not MemberKeys()[key] then ns.Print(L.GROUPS_SIGNED, U.Display(sender)) end
	elseif answer == "I" then
		a.state = "invited"
		ns.Print(L.GROUPS_INVITED, U.Display(sender))
	else
		a.state = "declined"
		ns.Print(L.GROUPS_DECLINED, U.Display(sender))
	end
	ns.Fire("GROUPS")
end)

---------------------------------------------------------------------------
-- Заявки: сторона автора
---------------------------------------------------------------------------
local function Applicant(key)
	for i, a in ipairs(applicants) do
		if a.key == key then return a, i end
	end
end

local function Reply(a, answer)
	if not mine then return end
	ns.Comm.Send("WHISPER", Codec.EncodeGroupReply(mine.id, answer), { target = a.name, key = "gr:" .. a.key })
end

-- Записанный занимает роль: из его ролей берётся первая ещё нужная, начиная с самых редких;
-- иначе автор поправит числа сам.
local function Take(a)
	for _, k in ipairs(Groups.ROLES) do
		if (a.roles[k] or 0) > 0 and (mine.roles[k] or 0) > 0 then
			mine.roles[k] = mine.roles[k] - 1
			return k
		end
	end
end

-- Выбывший записанный освобождает занятую роль.
local function Give(a)
	if a.state == "new" then return end
	if a.took and mine and (mine.roles[a.took] or 0) < Codec.GROUP_CAP then
		mine.roles[a.took] = mine.roles[a.took] + 1
	end
	a.took, dirty = nil, true
end

local function Sign(a)
	a.state, a.took, dirty = "signed", Take(a), true
	Reply(a, "A")
end

ns.Comm.On("GA", function(msg, sender, dist)
	if dist ~= "WHISPER" or not mine or mine.mode ~= "G" or not ns.IsMember() then return end
	local a = Codec.DecodeGroupApply(msg)
	local key = U.Key(sender)
	if not a or not key or key == ns.myKey or a.id ~= mine.id then return end
	if declined[key] or (ns.store and ns.store.ignore[key]) then return end
	local now = ns.Now()
	if lastHeard[key] and now - lastHeard[key] < C.GROUPS_APPLY_GAP / 2 then return end
	lastHeard[key] = now -- до проверки сертификата: иначе поток выдуманных отпечатков вызовет поток KQ
	local id = mine.id
	ns.Security.Resolve(a.fp, sender, sender, function(certificate)
		if not mine or mine.id ~= id or not U.IsMemberGuild(certificate.guild) then return end
		local known = Applicant(key)
		if not known then
			if #applicants >= C.GROUPS_APPLICANTS then return end
			known = { key = key, state = "new", at = ns.ServerTime() }
			applicants[#applicants + 1] = known
			ns.Print(L.GROUPS_APPLICANT, U.Display(certificate.name), Groups.RoleText(a.roles))
		end
		-- Гильдия — из сертификата, остальное — слова просящего.
		known.name, known.guild = U.Display(certificate.name), certificate.guild
		known.class, known.level, known.roles, known.note, known.ilvl = a.class, a.level, a.roles, a.note, a.ilvl
		-- Записанный просится снова, например после /reload: напомнить ему, что он записан.
		if known.state ~= "new" then Reply(known, "A") end
		ns.Fire("GROUPS")
	end)
end)

ns.Comm.On("GW", function(msg, sender, dist)
	if dist ~= "WHISPER" or not mine then return end
	local id, key = Codec.DecodeGroupWithdraw(msg), U.Key(sender)
	if id ~= mine.id or not key then return end
	local a, i = Applicant(key)
	if not i then return end
	table.remove(applicants, i)
	if a.state ~= "new" then ns.Print(L.GROUPS_LEFT, a.name) end
	Give(a)
	ns.Fire("GROUPS")
end)

local function GameInvite(name)
	local invite = C_PartyInfo and C_PartyInfo.InviteUnit or InviteUnit
	if type(invite) ~= "function" or not pcall(invite, U.TellName(name) or name) then
		ns.Print(L.PARTY_INVITE_UNAVAILABLE)
		return false
	end
	return true
end
Groups.GameInvite = GameInvite

-- Звать можно одиночке или лидеру: приглашение из чужой группы игра не пропустит.
local function CanCall()
	if Leading() then return true end
	ns.Print(L.GROUPS_CALL_NOT_LEADER)
	return false
end

local function Call(a)
	if not GameInvite(a.name) then return false end
	a.state, a.invitedAt = "invited", ns.Now()
	Reply(a, "I")
	return true
end

-- Записать просящего: место и роль за ним, а в группу игры он пока не попадает. Причины
-- отказа: "gone", "full".
function Groups.Sign(key)
	local a = Applicant(key)
	if not a or not mine or mine.mode ~= "G" then return false, "gone" end
	if a.state ~= "new" then return true end
	if 1 + Signed() >= mine.cap then
		ns.Print(L.GROUPS_NO_ROOM)
		return false, "full"
	end
	Sign(a)
	ns.Fire("GROUPS")
	return true
end

-- Позвать в группу игры записанного, а просящего — сразу записав. Только из щелчка игрока:
-- приглашение — действие от его имени.
function Groups.Invite(key)
	local a = Applicant(key)
	if not a or not mine or not CanCall() then return false end
	if a.state == "new" and not Groups.Sign(key) then return false end
	if not Call(a) then return false end
	ns.Fire("GROUPS")
	return true
end

-- Позвать всех записанных, кого нет в группе и кого ещё не звали. Без рейда — сколько
-- поместится в группу из пяти: остальных игра всё равно не впустила бы. Возвращает число
-- приглашённых. Только из щелчка игрока.
function Groups.InviteAll()
	if not mine or mine.mode ~= "G" or not CanCall() then return 0 end
	local members = MemberKeys()
	local room = ((IsInRaid and IsInRaid()) and 40 or 5) - GroupSize()
	for _, a in ipairs(applicants) do
		if a.state == "invited" and not members[a.key] then room = room - 1 end
	end
	local n, left = 0, 0
	for _, a in ipairs(applicants) do
		if a.state == "signed" and not members[a.key] then
			if n >= room then
				left = left + 1
			elseif Call(a) then
				n = n + 1
			else
				break -- приглашать нечем, игрок уже знает почему
			end
		end
	end
	if left > 0 then ns.Print(L.GROUPS_CALL_RAID, left) end
	if n > 0 then ns.Fire("GROUPS") end
	return n
end

-- Отказать просящему или вычеркнуть записанного: повторно проситься он не сможет.
function Groups.Decline(key)
	local a, i = Applicant(key)
	if not a then return false end
	table.remove(applicants, i)
	Give(a)
	declined[key] = true
	Reply(a, "D")
	ns.Fire("GROUPS")
	return true
end

-- Пригласить игрока, который сам ищет группу: объявление «ищу группу» заявок не ждёт.
function Groups.InvitePlayer(key)
	local e = board[key]
	if not e or e.mode ~= "P" then return false end
	return GameInvite(e.name)
end

---------------------------------------------------------------------------
-- Состав группы
---------------------------------------------------------------------------

-- Что стало с моим объявлением после изменений в группе. true — объявление снято. Чужая
-- группа объявлению «собираю группу» не мешает: записанные ждут, пока автор её не покинет.
local function CheckMine()
	if not mine then return true end
	if ns.ServerTime() >= mine.id + C.GROUPS_LIFE then return Groups.Lower("expired") end
	if mine.mode == "P" then
		if InGroup() then return Groups.Lower("joined") end
		return false
	end
	if PartyFull(mine.cap) then return Groups.Lower("full") end
	-- Состав меняется и без смены размера: один вышел, другой вошёл, автор поменял свою роль.
	local people = People()
	if math.min(#people, Codec.GROUP_CAP) ~= sentSize or Codec.GroupComp(people) ~= sentComp then dirty = true end
	return false
end

-- Кто из заявок уже в моей группе игры. Позванный вошёл — звать его больше не нужно; просящего
-- автор позвал сам, мимо записи, — он записан.
local function Joined()
	if not mine or mine.mode ~= "G" or #applicants == 0 then return end
	local members = MemberKeys()
	for _, a in ipairs(applicants) do
		if members[a.key] then
			if a.state == "invited" then
				a.state, a.invitedAt = "signed", nil
			elseif a.state == "new" and 1 + Signed() < mine.cap then
				Sign(a)
			end
		end
	end
end

ns.RegisterEvent("GROUP_ROSTER_UPDATE", function()
	if rosterPending or not mine then return end
	rosterPending = true
	ns.After(1, "groups roster", function()
		rosterPending = false
		Joined()
		CheckMine()
		ns.Fire("GROUPS")
	end)
end)

---------------------------------------------------------------------------
-- Запрос объявлений после входа
---------------------------------------------------------------------------
function Groups.Ask()
	if not ns.IsMember() or ns.Comm.InLockdown() then return false end
	local now = ns.Now()
	if now - lastAsk < C.GROUPS_ASK_GAP then return false end
	lastAsk = now
	ns.Comm.Send("GUILD", "GQ~", { key = "groups-ask" })
	ns.Log("группы: запрос объявлений у своей гильдии")
	return true
end

ns.Comm.On("GQ", function(_, sender, dist)
	if dist ~= "GUILD" or ns.IsMe(sender) or not ns.IsMember() then return end
	ns.Fire("GROUPS_ASKED", sender) -- расписание рейдов (Raids.lua) отвечает тому же запросу
	local now = ns.Now()
	-- Своё объявление — тем же пакетом: у видевших его проверка подписи уже в кэше.
	if mine and myWire and now - lastServeMine >= C.GROUPS_SERVE_GAP then
		lastServeMine = now
		ns.After(1 + 3 * math.random(), "groups answer", function()
			if mine and myWire then ns.Comm.Send("GUILD", myWire, { key = "groups:mine" }) end
		end)
	end
	if not ns.Census.IsReporter() or now - lastServe < C.GROUPS_SERVE_GAP then return end
	lastServe = now
	local own, list, time = U.GuildKey(ns.MyGuild()), {}, ns.ServerTime()
	for _, e in pairs(board) do
		if e.wire and e.cert and U.GuildKey(e.guild) ~= own and not Expired(e, time) then list[#list + 1] = e end
	end
	table.sort(list, function(a, b)
		if a.at ~= b.at then return a.at > b.at end
		return a.key < b.key
	end)
	local wrapped = 0
	for i = 1, math.min(#list, C.GROUPS_SERVE_MAX) do
		local e = list[i]
		-- Родной пакет понимают и клиенты 0.14.0; конверт — только если родного нет.
		local native, nativeAt = Native(e)
		local wire = native and not Expired(e, time, nativeAt) and native or e.wire
		if wire ~= native then wrapped = wrapped + 1 end
		ns.Security.Introduce("GUILD", e.cert)
		ns.Comm.Send("GUILD", Codec.EncodeRM("RG", "P", e.name, wire), { key = "gq:" .. e.key })
		Groups.stats.served = Groups.stats.served + 1
	end
	if #list > 0 then
		ns.Log("группы: на запрос %s отдано чужих объявлений: %d%s", U.Display(sender), math.min(#list, C.GROUPS_SERVE_MAX),
			wrapped > 0 and (", из них в конверте чата: " .. wrapped) or "")
	end
end)

---------------------------------------------------------------------------
-- Подсказка названий: список занятий игры. Необязателен: без него форма просто
-- остаётся с пустым полем названия.
---------------------------------------------------------------------------
local KIND_BY_CATEGORY = { [2] = "D", [114] = "R", [116] = "Q", [118] = "P", [120] = "O" }
local KIND_ORDER = { D = 1, R = 2, P = 3, Q = 4, O = 5 }
local catalog -- nil — ещё не читали, false — в этом клиенте списка нет

local function Level(n)
	return math.max(0, math.min(255, math.floor(tonumber(n) or 0)))
end

-- Название, места, порог входа и рекомендуемые уровни занятия. Forever (проверено в игре)
-- порога не называет (minLevel = 0), а рекомендуемые уровни — да: minLevelSuggestion и
-- maxLevelSuggestion. Без них нижней рекомендацией служит порог.
local function Activity(api, id)
	local name, cap, min, lo, hi
	if type(api.GetActivityInfoTable) == "function" then
		local ok, info = pcall(api.GetActivityInfoTable, id)
		if ok and type(info) == "table" then
			name, cap, min = info.fullName or info.shortName, info.maxNumPlayers, info.minLevel
			lo, hi = info.minLevelSuggestion, info.maxLevelSuggestion
		end
	end
	if not name and type(api.GetActivityInfo) == "function" then
		local ok, full, short, _, _, _, _, minLevel, maxPlayers = pcall(api.GetActivityInfo, id)
		if ok then name, cap, min = full or short, maxPlayers, minLevel end
	end
	name = type(name) == "string" and Codec.GroupText(name, Codec.GROUP_TITLE) or ""
	if name == "" then return nil end
	min, lo, hi = Level(min), Level(lo), Level(hi)
	if lo == 0 then lo = min end
	if hi < lo then hi = 0 end
	return name, math.floor(tonumber(cap) or 0), min, lo, hi
end

-- { { name, kind, cap, min, lo, hi } } или nil. Читается из игры по первой просьбе. min — порог
-- входа (его форма подставляет в «Уровень от»), lo и hi — рекомендуемые уровни места, 0 — неизвестно.
function Groups.Catalog()
	if catalog ~= nil then return catalog or nil end
	local api = C_LFGList
	if type(api) ~= "table" or type(api.GetAvailableCategories) ~= "function"
		or type(api.GetAvailableActivities) ~= "function" then
		catalog = false
		return nil
	end
	local okCategories, categories = pcall(api.GetAvailableCategories)
	if not okCategories or type(categories) ~= "table" then return nil end
	local out, seen = {}, {}
	for _, category in ipairs(categories) do
		local kind = KIND_BY_CATEGORY[category] or "O"
		local okActivities, activities = pcall(api.GetAvailableActivities, category)
		if okActivities and type(activities) == "table" then
			for _, id in ipairs(activities) do
				local name, cap, min, lo, hi = Activity(api, id)
				if name and not seen[kind .. name] then
					seen[kind .. name] = true
					out[#out + 1] = { name = name, kind = kind, cap = cap, min = min, lo = lo, hi = hi }
				end
			end
		end
	end
	if #out == 0 then return nil end -- данные могли ещё не прийти: спросим в следующий раз
	table.sort(out, function(a, b)
		if a.kind ~= b.kind then return KIND_ORDER[a.kind] < KIND_ORDER[b.kind] end
		if a.lo ~= b.lo then return a.lo < b.lo end
		return a.name < b.name
	end)
	catalog = out
	return out
end

local places, placesOf -- [название без регистра] = занятие; строится по готовому списку

-- Занятие из списка игры с точно таким названием (регистр не важен) или nil. Название
-- объявления — свободный текст: «Ульдаман, только сундуки» с местом не сопоставляется.
function Groups.Place(title)
	local list = Groups.Catalog()
	if not list or type(title) ~= "string" or title == "" then return nil end
	if placesOf ~= list then
		places, placesOf = {}, list
		for _, a in ipairs(list) do
			local key = U.Fold(a.name)
			if not places[key] then places[key] = a end
		end
	end
	return places[U.Fold(title)]
end

-- Уровни текстом: «ур. 40-47», «ур. 60», «от 45 ур.»; "" — уровней нет. Дефис, а не тире:
-- длинного тире «–» в шрифте игры нет.
function Groups.LevelRange(from, to)
	from, to = Level(from), Level(to)
	if from == 0 then return "" end
	if to > from then return L.GROUPS_LEVELS:format(from, to) end
	if to == from then return L.GROUPS_LEVEL_ONE:format(from) end
	return L.GROUPS_FROM_LEVEL:format(from)
end

-- Требования объявления рядом с названием: уровни (Groups.Levels) и нужный уровень предметов.
-- "" — требований нет.
function Groups.Needs(title, min, minIlvl)
	local levels = title ~= "" and Groups.Levels(title, min) or ""
	minIlvl = math.floor(tonumber(minIlvl) or 0)
	local items = minIlvl > 0 and L.GROUPS_FROM_ILVL:format(minIlvl) or ""
	if levels ~= "" and items ~= "" then return levels .. ", " .. items end
	return levels ~= "" and levels or items
end

-- Уровни объявления рядом с названием. Нижняя граница — «Уровень от» автора, если он его
-- задал, иначе рекомендация игры для места; верхняя — рекомендация игры. Получатель берёт
-- место из своего списка игры: в G1 верхней границы нет, формат обмена тот же.
function Groups.Levels(title, min)
	local place = Groups.Place(title)
	local from = Level(min)
	if from == 0 and place then from = place.lo end
	return Groups.LevelRange(from, place and place.hi or 0)
end

---------------------------------------------------------------------------
-- Расписание
---------------------------------------------------------------------------
local function Tick()
	local time, now, changed = ns.ServerTime(), ns.Now(), false
	for key, e in pairs(board) do
		if Expired(e, time) then
			ns.Log("группы: объявление %s <%s> пропало с доски: %s", e.name, e.guild,
				time >= e.raised + C.GROUPS_LIFE + 60 and "вышел срок" or "автор его не повторил")
			Drop(key)
			changed = true
		end
	end
	for key, tomb in pairs(closed) do
		if time - tomb.at > C.GROUPS_WINDOW + 60 then closed[key] = nil end
	end
	for key, a in pairs(applied) do
		local e = board[key]
		-- Запись, пережившая /reload, ждёт объявления до конца его срока: доска после входа
		-- наполняется не сразу.
		local waiting = not e and a.restored and time < a.id + C.GROUPS_LIFE + 60
		if (not e or e.id ~= a.id) and not waiting then
			applied[key] = nil
			changed = true
		end
	end
	for key, at in pairs(lastApply) do
		if now - at >= C.GROUPS_APPLY_GAP then lastApply[key] = nil end
	end
	-- Просить объявления есть смысл, когда есть свой сертификат: без корней доверия чужие
	-- подписи проверить нечем, и ответы пропали бы.
	if askAt and now >= askAt and ns.Security.MyCertificate() and Groups.Ask() then askAt = nil end
	if mine and not CheckMine() then
		for _, a in ipairs(applicants) do
			if a.state == "invited" and now - (a.invitedAt or 0) > C.GROUPS_INVITE_WAIT then
				a.state, a.invitedAt = "signed", nil -- позвать снова
				changed = true
			end
		end
		-- В блокировке сообщение застряло бы в очереди: объявление уйдёт после неё.
		if not sealing and not ns.Comm.InLockdown()
			and ((dirty and now - lastSent >= C.GROUPS_UPDATE_GAP) or now >= nextBeat) then
			Broadcast(false)
		end
		-- Отложенный конверт: пауза между правками прошла или подпись была занята.
		if not ns.Comm.InLockdown() then SendWrapped() end
	end
	if changed then ns.Fire("GROUPS") end
end
Groups.Tick = Tick

local function Restore()
	ns.char.groups = type(ns.char.groups) == "table" and ns.char.groups or {}
	saved = ns.char.groups
	saved.roles = type(saved.roles) == "table" and saved.roles or {}
	saved.only = type(saved.only) == "table" and saved.only or {}
	if type(saved.announced) ~= "number" then saved.announced = nil end
	local m = saved.mine
	local valid = type(m) == "table" and (m.mode == "G" or m.mode == "P") and type(m.id) == "number"
		and type(m.title) == "string" and type(m.roles) == "table" and ns.ServerTime() < m.id + C.GROUPS_LIFE
	if not valid then
		saved.mine, saved.applicants, saved.declined = nil, nil, nil
		m = nil
	end
	saved.applicants = type(saved.applicants) == "table" and saved.applicants or {}
	saved.declined = type(saved.declined) == "table" and saved.declined or {}
	applicants, declined = saved.applicants, saved.declined
	for i = #applicants, 1, -1 do
		local a = applicants[i]
		if type(a) ~= "table" or type(a.key) ~= "string" or type(a.name) ~= "string" or type(a.roles) ~= "table" then
			table.remove(applicants, i)
		else
			-- Записанные остаются записанными, а приглашения игры /reload не переживают.
			a.state = (a.state == "signed" or a.state == "invited") and "signed" or "new"
			a.invitedAt, a.party = nil, nil
			if type(a.ilvl) ~= "number" then a.ilvl = nil end
			if a.state == "new" or (a.took ~= "t" and a.took ~= "h" and a.took ~= "d") then a.took = nil end
		end
	end
	-- Мои записи в чужие группы. Заявку без ответа после /reload можно подать заново, а записанному
	-- автор и так напишет, когда позовёт.
	saved.applied = type(saved.applied) == "table" and saved.applied or {}
	applied = saved.applied
	for key, a in pairs(applied) do
		if type(key) ~= "string" or type(a) ~= "table" or type(a.id) ~= "number"
			or (a.state ~= "signed" and a.state ~= "invited") then
			applied[key] = nil
		else
			a.state, a.sending, a.restored, a.at = "signed", nil, true, ns.Now()
		end
	end
	if m then
		local l = Normalize(m)
		l.id = m.id
		mine, saved.mine = l, l
		-- Сертификату после входа нужно время: объявление вернётся на доску чуть позже.
		nextBeat = ns.Now() + C.GROUPS_ASK_AFTER
	end
end

local function GuildKeyNow()
	local guild = ns.MyGuild()
	return guild and U.GuildKey(guild) or nil
end

local guildKey -- гильдия, при которой собрана доска

ns.On("LOGIN", function()
	Restore()
	guildKey = GuildKeyNow()
	askAt = ns.Now() + C.GROUPS_ASK_AFTER
	ns.Every(5, "groups tick", Tick)
end)

-- GUILD_CHANGED приходит и без смены гильдии (вход, смена звания): доска сбрасывается
-- только когда гильдия действительно другая.
ns.On("GUILD_CHANGED", function()
	local now, before = GuildKeyNow(), guildKey
	if now == before then return end
	guildKey = now
	if before == nil then return end
	wipe(board)
	wipe(closed)
	wipe(applied)
	if mine then Forget() end
	ns.Fire("GROUPS")
end)

-- Другой уровень предметов: вкладка показывает новый. Своё объявление унесёт его следующим
-- плановым повтором: отдельная правка на каждую смену снаряжения (удочка, другой комплект) тратила
-- бы полосу GUILD и реле.
local function GearChanged()
	local ilvl = MyIlvl()
	if ilvl == shownIlvl then return end
	shownIlvl = ilvl
	ns.Fire("GROUPS")
end
-- Второго события у старых клиентов может не быть: регистрация без него не должна падать.
for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_AVG_ITEM_LEVEL_UPDATE" }) do
	pcall(ns.RegisterEvent, event, GearChanged)
end

ns.Status(function()
	local own = mine and (mine.mode == "G" and L.GROUPS_STATUS_GROUP or L.GROUPS_STATUS_PLAYER) or L.GROUPS_STATUS_NONE
	return L.GROUPS_STATUS:format(Count(), own, Groups.Waiting(), Signed())
end)
