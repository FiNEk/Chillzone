-- Расписание рейдов: формат G2, право планировать, расписание в своей и чужой гильдии, хранение и
-- ответ на GQ, отмена и срок, до пяти рейдов у руководства и до двух у рядового, полное расписание и
-- частота повторов, сохранения и прошлый состав, вкладка и форма;
-- запись заранее (GB, GC, GD) и решения автора: принять ролью, отклонить, закрыть запись.
local T = ...
local Wow = assert(loadfile(T.ROOT .. "/tests/wow.lua"))(T)

local function codec()
	return T.load({ "Config.lua", "Util.lua", "Codec.lua" }).Codec
end

local function raid()
	return {
		mode = "R", id = 1794412800, guild = "Чиллзон", class = "PALADIN", level = 60, start = 1794600000, size = 1, cap = 40,
		roles = { t = 2, h = 8, d = 25 }, min = 58, minIlvl = 55, title = "Огненные Недра", note = "с 20:00, без опозданий",
	}
end

local function Build()
	math.randomseed(tonumber(os.getenv("CZ_SEED") or "") or 7)
	local w = Wow.World()
	w:Guild("Чиллзон")
	w:Guild("Чиллзон Север")
	local c = {}
	c.A = w:Client({ first = "Арагорн", surname = "Светлый", guild = "Чиллзон", rank = 1, class = "WARRIOR", level = 60 })
	c.K = w:Client({ first = "Карл", surname = "Великий", guild = "Чиллзон", rank = 0, class = "PALADIN", level = 60 })
	c.R = w:Client({ first = "Рядовой", surname = "Простой", guild = "Чиллзон", rank = 3, class = "MAGE", level = 60 })
	c.E = w:Client({ first = "Ветеран", surname = "Старый", guild = "Чиллзон", rank = 2, class = "HUNTER", level = 60 })
	c.V = w:Client({ first = "Вера", surname = "Верная", guild = "Чиллзон Север", rank = 0, class = "DRUID", level = 60 })
	c.B = w:Client({ first = "Борис", surname = "Быстрый", guild = "Чиллзон Север", rank = 1, class = "PRIEST", level = 60 })
	w:Run(30)
	w:Init(c.A, c.V)
	w:Pair(c.V, c.K)
	w:Run(400)
	return w, c
end

local function Key(c)
	return c.ns.Util.Key(c:Name())
end

-- Рейды автора у зрителя по времени сбора.
local function SeenAll(viewer, author)
	local out = {}
	for _, e in pairs(viewer.ns.store.raids.list) do
		if e.author == Key(author) then out[#out + 1] = e end
	end
	table.sort(out, function(a, b) return a.start < b.start end)
	return out
end

-- Ближайший рейд автора у зрителя.
local function Seen(viewer, author)
	return SeenAll(viewer, author)[1]
end

local function Mine(c)
	return c.ns.Raids.Mine()[1]
end

local function Spec(c, over)
	local spec = {
		title = "Огненные Недра", start = c.ns.ServerTime() + 2 * 86400, cap = 40, need = { t = 2, h = 8, d = 25 },
		min = 58, minIlvl = 0, note = "сбор у входа",
	}
	for k, v in pairs(over or {}) do spec[k] = v end
	if over and over.cap and not over.need then spec.need = c.ns.Raids.NeedFor(over.cap, 1) end
	return spec
end

local function NoErrors(c, label)
	local errors = c.ns.db.errors or {}
	T.eq(#errors, 0, label .. ": " .. tostring(errors[1]))
end

-- Строки подсказки при наведении на owner.
local function Tip(c, owner)
	local lines = {}
	c.stubs.GameTooltip = true
	c.env.GameTooltip = {
		SetOwner = function() end, Show = function() end, Hide = function() end,
		AddLine = function(_, text) lines[#lines + 1] = text end,
	}
	owner:GetScript("OnEnter")(owner)
	return table.concat(lines, "\n")
end

-- Строка ближайшего рейда автора на доске зрителя.
local function RaidRow(viewer, author, title)
	for _, r in ipairs(viewer.ns.GroupsPane.frames.rows) do
		if r:IsShown() and r.it and r.it.raid and r.it.e.author == Key(author) and (not title or r.it.e.title == title) then
			return r
		end
	end
end

local function Header(viewer, text)
	for _, r in ipairs(viewer.ns.GroupsPane.frames.rows) do
		if r:IsShown() and r.header:GetText() == text then return r end
	end
end

-- Строка игрока в своём рейде (RaidsPane).
local function Player(c, name)
	for _, r in ipairs(c.ns.RaidsPane.frames.players) do
		if r:IsShown() and r.it and r.it.who == name then return r end
	end
end

-- Набрать число в поле: игра зовёт OnTextChanged сама, симулятор — нет.
local function Type(box, text)
	box:SetText(text)
	local fn = box:GetScript("OnTextChanged")
	if fn then fn(box, true) end
end

-- Клетка календаря формы рейда на день off от сегодня: в другом месяце — стрелкой к нему.
local function Day(rp, off)
	local function Find()
		for _, cell in ipairs(rp.form.cells) do
			if cell:IsShown() and cell.day == off then return cell end
		end
	end
	local cell = Find()
	if not cell then
		rp.form.next:Click()
		cell = Find()
	end
	if not cell then
		rp.form.prev:Click()
		rp.form.prev:Click()
		cell = Find()
	end
	return cell
end

-- Вышел из игры: в ростере гильдии он остаётся, как в игре. Вернулся — /reload с теми же сохранениями.
local function Away(w, cl)
	cl:Logout()
	w:AddOffline(cl.guild, cl.first .. " " .. cl.surname .. "-" .. cl.realm, cl.rank, cl.level, cl.class, 0)
end

local function Back(w, cl)
	local members = w.guilds[cl.guild].members
	for i = #members, 1, -1 do
		if members[i].full == cl.first .. " " .. cl.surname .. "-" .. cl.realm then table.remove(members, i) end
	end
	return w:Reload(cl)
end

---------------------------------------------------------------------------
-- Формат
---------------------------------------------------------------------------
T.test("raids codec: рейд читается обратно и умещается в 255 байт", function()
	local Codec = codec()
	local msg = Codec.EncodeRaid(raid())
	T.ok(msg and #msg <= 255)
	local want = raid()
	T.same(Codec.DecodeRaid(msg), want)
	-- С сохранением автора.
	local r = raid()
	r.lock = { instance = 409, id = 4123456789, progress = 3, total = 10 }
	T.same(Codec.DecodeRaid(Codec.EncodeRaid(r)).lock, r.lock)
	-- Длинные поля: примечание укорачивается, сохранение остаётся.
	r.guild, r.title, r.note = ("Щ"):rep(24), ("Ж"):rep(40), ("я"):rep(90)
	msg = Codec.EncodeRaid(r)
	T.ok(#msg <= 255, "длина " .. #msg)
	local d = Codec.DecodeRaid(msg)
	T.eq(d.title, ("Ж"):rep(32))
	T.same(d.lock, r.lock)
	T.same(Codec.DecodeRaid(Codec.EncodeRaid({ mode = "X", id = 1794412800, guild = "Чиллзон" })),
		{ mode = "X", id = 1794412800, guild = "Чиллзон" })
end)

T.test("raids codec: конверт строки чата и испорченное", function()
	local Codec = codec()
	local msg = Codec.EncodeRaid(raid())
	local wrapped = Codec.WrapRaid(msg)
	T.eq(wrapped, "M1~A~Чиллзон~" .. msg)
	T.eq(Codec.UnwrapRaid(wrapped), msg)
	T.no(Codec.UnwrapRaid("M1~A~Другая~" .. msg), "гильдия конверта не та")
	T.no(Codec.DecodeChat(wrapped), "старый чат такую строку отбрасывает")
	T.no(Codec.UnwrapGroup(wrapped), "это не объявление")
	local r = raid()
	r.title = ""
	T.no(Codec.EncodeRaid(r), "без названия")
	r = raid()
	r.start = 0
	T.no(Codec.EncodeRaid(r), "без начала")
	T.no(Codec.DecodeRaid("G2~R~1794412800~Чиллзон~PA~60~1794600000~1~40~2.8.25~58~55~~"), "пустое название")
	-- Испорченное сохранение — рейд без сохранения.
	local d = Codec.DecodeRaid(msg .. "~abc")
	T.ok(d and not d.lock)
	T.eq(Codec.DecodeRaid(msg .. "~409:1:2:10~новое поле").lock.id, 1, "поля следующих версий не мешают")
	T.eq(Codec.EncodeRaidLock({ instance = 1, id = 0 }), "", "номер сохранения 0")
end)

---------------------------------------------------------------------------
-- Право и расписание
---------------------------------------------------------------------------
T.test("raids: рейд главы видят своя гильдия и чужая через реле", function()
	local w, c = Build()
	T.ok(c.K.ns.Raids.CanPlan())
	local spec = Spec(c.K)
	local ok, id = c.K.ns.Raids.Plan(spec)
	T.ok(ok)
	w:Run(30)
	for _, viewer in ipairs({ c.A, c.R, c.E, c.V, c.B }) do
		local e = Seen(viewer, c.K)
		T.ok(e, viewer:Name() .. " видит рейд")
		T.eq(e.key, viewer.ns.Raids.Key(Key(c.K), id), "ключ — автор и номер")
		T.eq(e.id, id)
		T.eq(e.title, "Огненные Недра")
		T.eq(e.start, spec.start)
		T.eq(e.cap, 40)
		T.same(e.roles, { t = 2, h = 8, d = 25 })
		T.eq(e.min, 58)
		T.eq(e.note, "сбор у входа")
		T.eq(e.name, "Карл Великий")
	end
	-- Своего рейда у себя на доске нет: он показывается отдельно.
	T.no(Seen(c.K, c.K))
	T.eq(Mine(c.K).title, "Огненные Недра")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

-- Рейд, подписанный в обход Raids.Plan: как у изменённого клиента.
local function Forge(cl, title, start)
	local msg = cl.ns.Codec.EncodeRaid({
		mode = "R", id = cl.ns.ServerTime(), guild = cl.guild, class = cl.class, level = 60, start = start,
		size = 1, cap = 10, roles = { t = 1, h = 2, d = 7 }, min = 0, title = title, note = "",
	})
	cl.ns.Security.Seal(cl.ns.Codec.WrapRaid(msg), function(wire)
		cl.ns.Comm.Send("GUILD", wire, {})
		cl.ns.Relay.Out("P", wire)
	end)
end

T.test("raids: планирует любой участник, у рядового до двух рейдов, рейд руководства отмечен", function()
	local w, c = Build()
	local C, L = c.R.ns.Config, c.R.ns.L
	local R = c.R.ns.Raids
	T.ok(c.A.ns.Raids.CanPlan(), "офицер")
	T.ok(c.E.ns.Raids.CanPlan(), "связной")
	T.ok(R.CanPlan(), "рядовой")
	T.eq(c.K.ns.Raids.MyLimit(), C.RAIDS_MINE)
	T.eq(c.E.ns.Raids.MyLimit(), C.RAIDS_MINE)
	T.eq(R.MyLimit(), C.RAIDS_MINE_MEMBER)
	T.ok(C.RAIDS_MINE_MEMBER < C.RAIDS_MINE)
	local now = c.R.ns.ServerTime()
	for i = 1, C.RAIDS_MINE_MEMBER do
		T.ok(R.Plan(Spec(c.R, { title = "Зул'Гуруб", start = now + i * 86400, cap = 20 })), "рейд рядового " .. i)
		w:Run(C.RAIDS_PLAN_GAP + 1)
	end
	local ok, why, arg = R.Plan(Spec(c.R, { title = "Лишний", start = now + 9 * 86400 }))
	T.no(ok)
	T.eq(why, "limit")
	T.eq(arg, C.RAIDS_MINE_MEMBER)
	T.eq(c.R.ns.Views.RaidWhy(why, arg), L.RAIDS_WHY_LIMIT:format(C.RAIDS_MINE_MEMBER))
	-- Вкладки «+ Новый» у рядового с двумя рейдами нет.
	c.R.ns.UI.Toggle("groups")
	c.R.ns.RaidsPane.Open()
	local shown = 0
	for _, tab in ipairs(c.R.ns.RaidsPane.frames.tabs) do
		if tab:IsShown() then
			shown = shown + 1
			T.ok(tab.raid, "только вкладки рейдов")
		end
	end
	T.eq(shown, C.RAIDS_MINE_MEMBER)
	T.ok(c.E.ns.Raids.Plan(Spec(c.E, { title = "Логово Ониксии", cap = 40 })))
	w:Run(30)
	for _, viewer in ipairs({ c.A, c.K, c.E, c.V, c.B }) do
		T.eq(#SeenAll(viewer, c.R), C.RAIDS_MINE_MEMBER, viewer:Name() .. " видит рейды рядового")
	end
	T.eq(Seen(c.V, c.R).role, "member")
	T.eq(Seen(c.V, c.E).role, "rank")
	-- На доске у рейда связного — его звание, у рейда рядового звания нет; подсказка говорит, чей рейд.
	c.V.ns.UI.Toggle("groups")
	local lead, member = RaidRow(c.V, c.E), RaidRow(c.V, c.R)
	T.ok(lead.name:GetText():find(L.RAIDS_ROLE.rank, 1, true), "звание связного")
	T.ok(Tip(c.V, lead):find(L.RAIDS_TIP_LEAD:format(L.RAIDS_ROLE.rank), 1, true))
	for _, role in pairs(L.RAIDS_ROLE) do T.no(member.name:GetText():find(role, 1, true), "у рядового нет " .. role) end
	T.ok(Tip(c.V, member):find(L.RAIDS_TIP_MEMBER, 1, true))
	-- В подробностях — то же в подсказке у собирающего.
	member:Click()
	T.ok(Tip(c.V, c.V.ns.RaidsPane.frames.card.author):find(L.RAIDS_TIP_MEMBER, 1, true))
	-- Третий рейд рядового в обход Plan: получатели держат два, новый вытесняет давний.
	Forge(c.R, "Поддельный рейд", now + 3600)
	w:Run(30)
	for _, viewer in ipairs({ c.A, c.K, c.V, c.B }) do
		local seen = SeenAll(viewer, c.R)
		T.eq(#seen, C.RAIDS_MINE_MEMBER, viewer:Name() .. " держит не больше двух")
		T.eq(seen[1].title, "Поддельный рейд", viewer:Name() .. " принял новый")
	end
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

-- Сертификат участника обновляется раз в AUTH_TTL / 2, и обычно он выдан давно: часы, а то и дни.
T.test("raids: рейд рядового с давним сертификатом и его повторы видят своя гильдия и чужая", function()
	local w, c = Build()
	local C = c.R.ns.Config
	local issued = c.R.ns.Security.MyCertificate().issued
	w:Run(C.AUTH_ROLE_TTL + 120)
	local mine = c.R.ns.Security.MyCertificate()
	T.eq(mine.issued, issued, "сертификат тот же")
	T.eq(mine.role, "member")
	T.ok(c.R.ns.ServerTime() - mine.issued > C.AUTH_ROLE_TTL, "роль в нём уже не свежая")
	T.ok(c.R.ns.Raids.Plan(Spec(c.R, { title = "Зул'Гуруб", cap = 20 })))
	w:Run(30)
	for _, viewer in ipairs({ c.A, c.K, c.E, c.V, c.B }) do
		local e = Seen(viewer, c.R)
		T.ok(e, viewer:Name() .. " видит рейд рядового")
		T.eq(e and e.role, "member", viewer:Name())
	end
	-- Повтор через Raids.Every() минут принимается так же: по нему видят и вошедшие позже.
	local at = Seen(c.V, c.R).at
	w:Run(C.RAIDS_EVERY_MAX * 60 + 60)
	T.ok(Seen(c.V, c.R).at > at, "повтор принят")
	T.eq(c.V.ns.Raids.stats.rights, 0, "отказов нет")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

-- Рейд «Фальш Старый» из Чиллзон у зрителя V через реле: подписан в at сертификатом с ролью role,
-- выданным в issued.
local function Fake(V, id, title, at, role, issued)
	local msg = V.Codec.EncodeRaid({
		mode = "R", id = id, guild = "Чиллзон", class = "MAGE", level = 60, start = at + 3600,
		size = 1, cap = 10, roles = { t = 1, h = 2, d = 7 }, min = 0, title = title, note = "",
	})
	V.Raids.Receive(msg, "Фальш Старый", "RELAY", { authenticated = true, wire = "S1~x~" .. at .. "~1~", certificate = {
		key = V.Util.Key("Фальш Старый"), name = "Фальш Старый", guild = "Чиллзон", role = role, issued = issued,
	} })
end

T.test("raids: роль руководства без подтверждения — рейд участника, подпись раньше сертификата не принимается", function()
	local _, c = Build()
	local V = c.V.ns
	local TTL = V.Config.AUTH_ROLE_TTL
	local key = V.Util.Key("Фальш Старый")
	local function Get(id) return V.store.raids.list[V.Raids.Key(key, id)] end
	local at = V.ServerTime()
	-- Сертификат участника выдан три дня назад: рейд принят, это рейд участника.
	Fake(V, 1, "Давний участник", at, "member", at - 3 * 86400)
	T.eq(Get(1) and Get(1).role, "member")
	-- Роль офицера подтверждена раньше AUTH_ROLE_TTL до подписи: рейд участника. Рейдов участника уже
	-- два — лишний не принимается и прежние не вытесняет: сертификат мог просто не успеть обновиться.
	Fake(V, 2, "Офицер", at + 1, "officer", at - TTL - 60)
	T.eq(Get(2) and Get(2).role, "member")
	Fake(V, 3, "Третий", at + 2, "officer", at - TTL - 60)
	T.no(Get(3), "у участника не больше двух")
	T.ok(Get(1) and Get(2), "прежние на месте")
	-- С подтверждённой ролью — рейд руководства, и третий принят.
	Fake(V, 2, "Офицер", at + 3, "officer", at + 3)
	T.eq(Get(2).role, "officer")
	Fake(V, 3, "Третий", at + 4, "officer", at + 4)
	T.eq(Get(3) and Get(3).role, "officer")
	-- Повтор без подтверждения отметку руководства не снимает.
	Fake(V, 2, "Офицер", at + 5, "officer", at - TTL - 60)
	T.eq(Get(2).role, "officer")
	-- Подписан раньше выдачи сертификата — не принят.
	local before = V.Raids.stats.rights
	Fake(V, 4, "Раньше сертификата", at + 6, "member", at + 6 + 120)
	T.eq(V.Raids.stats.rights, before + 1, "отказ посчитан")
	T.no(Get(4))
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids: полное расписание вытесняет сначала рейды участников, рейд руководства — только руководство", function()
	local w, c = Build()
	local C = c.V.ns.Config
	C.RAIDS_MAX = 3
	local now = c.K.ns.ServerTime()
	local function Titles()
		local out = {}
		for _, e in pairs(c.V.ns.store.raids.list) do out[#out + 1] = e.title end
		table.sort(out)
		return table.concat(out, ", ")
	end
	local day = 86400
	T.ok(c.R.ns.Raids.Plan(Spec(c.R, { title = "Р5", start = now + 5 * day })))
	w:Run(C.RAIDS_PLAN_GAP + 1)
	local ok, r8 = c.R.ns.Raids.Plan(Spec(c.R, { title = "Р8", start = now + 8 * day }))
	T.ok(ok)
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { title = "К20", start = now + 20 * day })))
	w:Run(30)
	T.eq(Titles(), "К20, Р5, Р8", "расписание полно")
	-- Рейд руководства вытесняет рейд участника, даже если сам дальше.
	T.ok(c.A.ns.Raids.Plan(Spec(c.A, { title = "А25", start = now + 25 * day })))
	w:Run(30)
	T.eq(Titles(), "А25, К20, Р5")
	T.ok(c.E.ns.Raids.Plan(Spec(c.E, { title = "Е27", start = now + 27 * day })))
	w:Run(30)
	T.eq(Titles(), "А25, Е27, К20", "рейдов участников не осталось")
	-- Рейд участника рейд руководства не вытесняет, даже ближний.
	T.ok(c.R.ns.Raids.Cancel(r8))
	w:Run(C.RAIDS_PLAN_GAP + 1)
	T.ok(c.R.ns.Raids.Plan(Spec(c.R, { title = "Р3", start = now + 3 * day })))
	w:Run(30)
	T.eq(Titles(), "А25, Е27, К20")
	-- Из рейдов руководства вытесняется самый дальний, и только более близким.
	w:Run(C.RAIDS_PLAN_GAP + 1)
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { title = "К22", start = now + 22 * day })))
	w:Run(30)
	T.eq(Titles(), "А25, К20, К22")
	T.ok(c.B.ns.Raids.Plan(Spec(c.B, { title = "Б26", start = now + 26 * day })))
	w:Run(30)
	-- Б26 из своей гильдии приходит по GUILD, расписание полно, а он дальше всех.
	T.eq(Titles(), "А25, К20, К22")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids: чем больше расписание, тем реже повтор; пониженный рассылает только свои два", function()
	local w, c = Build()
	local C = c.V.ns.Config
	local list = c.V.ns.store.raids.list
	T.eq(c.V.ns.Raids.Every(), C.RAIDS_EVERY, "пустое расписание")
	local now = c.V.ns.ServerTime()
	for i = 1, 100 do list["x#" .. i] = { start = now + 86400, title = "x", guild = "Чиллзон", author = "x" } end
	T.eq(c.V.ns.Raids.Every(), math.max(C.RAIDS_EVERY, math.ceil(100 / C.RAIDS_PER_MIN)))
	for i = 101, 400 do list["x#" .. i] = { start = now + 86400, title = "x", guild = "Чиллзон", author = "x" } end
	T.eq(c.V.ns.Raids.Every(), C.RAIDS_EVERY_MAX, "не реже RAIDS_EVERY_MAX")
	for k in pairs(list) do list[k] = nil end
	-- Офицер с тремя рейдами стал рядовым: новые не планирует, повторяет только два ближних.
	local A = c.A.ns
	for i = 1, 3 do
		T.ok(A.Raids.Plan(Spec(c.A, { title = "Рейд " .. i, start = A.ServerTime() + i * 86400 })))
		w:Run(C.RAIDS_PLAN_GAP + 1)
	end
	w:Run(30)
	T.eq(#SeenAll(c.V, c.A), 3)
	c.A.rank = 3
	for _, cl in ipairs(w.clients) do cl.ns.Roster.Scan() end
	T.eq(A.Raids.MyLimit(), C.RAIDS_MINE_MEMBER)
	local sent = {}
	for i, r in ipairs(A.Raids.Mine()) do sent[i] = r.sentAt end
	-- Сертификат с прежней ролью снят, новый выдаётся не сразу.
	w:Run(120)
	T.ok(A.Security.MyCertificate(), "сертификат участника")
	local ok, why = A.Raids.Plan(Spec(c.A, { title = "Ещё", start = A.ServerTime() + 9 * 86400 }))
	T.no(ok)
	T.eq(why, "limit")
	w:Run(C.RAIDS_EVERY_MAX * 60 + 60)
	local mine = A.Raids.Mine()
	T.ok(mine[1].sentAt > sent[1] and mine[2].sentAt > sent[2], "два ближних повторяются")
	T.eq(mine[3].sentAt, sent[3], "третий — нет")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids: правка, повтор, отмена и срок; места и роли проверяются", function()
	local w, c = Build()
	local C = c.K.ns.Config
	local R = c.K.ns.Raids
	local ok, id = R.Plan(Spec(c.K))
	T.ok(ok)
	w:Run(30)
	local first = Seen(c.V, c.K)
	-- Правка уходит не сразу, а не чаще RAIDS_UPDATE_GAP.
	T.ok(R.Plan(Spec(c.K, { id = id, start = first.start, note = "сбор в Чёрной горе" })))
	T.eq(#R.Mine(), 1, "правка — тот же рейд")
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	local e = Seen(c.V, c.K)
	T.eq(e.note, "сбор в Чёрной горе")
	T.eq(e.id, first.id, "тот же рейд")
	-- Ищут больше, чем мест без автора; мест меньше, чем в составе.
	local why, arg
	ok, why, arg = R.Plan(Spec(c.K, { id = id, cap = 10, need = { t = 2, h = 3, d = 5 } }))
	T.no(ok)
	T.eq(why, "toomany")
	T.eq(arg, 9)
	T.eq(c.K.ns.Views.RaidWhy(why, arg), c.K.ns.L.RAIDS_WHY_TOOMANY:format(9))
	ok, why = R.Plan(Spec(c.K, { id = 12345 }))
	T.no(ok)
	T.eq(why, "gone", "правка чужого номера")
	-- Отмена пропадает сразу у всех.
	T.ok(R.Cancel(id))
	w:Run(15)
	T.no(Seen(c.V, c.K), "отменён у чужой гильдии")
	T.no(Seen(c.A, c.K), "отменён у своей")
	-- Срок: рейд виден ещё RAIDS_AFTER после начала.
	T.ok(R.Plan(Spec(c.K, { start = c.K.ns.ServerTime() + 600 })))
	w:Run(30)
	T.ok(Seen(c.V, c.K))
	w:Run(600 + C.RAIDS_AFTER + 30)
	T.no(Seen(c.V, c.K), "прошёл")
	T.eq(#R.Mine(), 0, "и у автора")
	-- Время начала проверяется.
	ok, why = R.Plan(Spec(c.K, { start = c.K.ns.ServerTime() - 3600 }))
	T.no(ok)
	T.eq(why, "start")
	ok, why = R.Plan(Spec(c.K, { start = c.K.ns.ServerTime() + C.RAIDS_AHEAD + 3600 }))
	T.no(ok)
	T.eq(why, "start")
	ok, why = R.Plan(Spec(c.K, { title = "  " }))
	T.no(ok)
	T.eq(why, "title")
end)

T.test("raids: у автора до пяти рейдов, получатели держат их отдельно, вкладки помещаются", function()
	local w, c = Build()
	local C, L = c.K.ns.Config, c.K.ns.L
	local R = c.K.ns.Raids
	local now = c.K.ns.ServerTime()
	local M = C.RAIDS_MINE
	local TITLES = { "Огненные Недра", "Логово Ониксии", "Логово Крыла Тьмы", "Руины Ан'Киража", "Храм Ан'Киража",
		"Наксрамас", "Зул'Гуруб" }
	T.ok(M >= 3 and M <= 5, "названий хватает")
	local ids = {}
	for i = 1, M do
		local ok, id = R.Plan(Spec(c.K, { title = TITLES[i], start = now + i * 86400 }))
		T.ok(ok, TITLES[i])
		ids[i] = id
		local wait
		ok, wait = R.Plan(Spec(c.K, { title = "ещё", start = now + 9 * 86400 }))
		T.no(ok)
		T.eq(wait, i < M and "wait" or "limit", "новый — не чаще RAIDS_PLAN_GAP и не больше RAIDS_MINE")
		w:Run(C.RAIDS_PLAN_GAP + 1)
	end
	local ok, why, arg = R.Plan(Spec(c.K, { title = "Лишний", start = now + 9 * 86400 }))
	T.no(ok)
	T.eq(why, "limit")
	T.eq(c.K.ns.Views.RaidWhy(why, arg), L.RAIDS_WHY_LIMIT:format(M))
	T.eq(#R.Mine(), M)
	T.ok(ids[1] ~= ids[2] and ids[2] ~= ids[3], "у каждого рейда свой номер")
	-- Вкладки всех рейдов помещаются в панель; узкие подписаны только днём, время — в подсказке.
	c.K.ns.UI.Toggle("groups")
	c.K.ns.RaidsPane.Open()
	local rp = c.K.ns.RaidsPane.frames
	local width, shown = -3, 0
	for _, tab in ipairs(rp.tabs) do
		if tab:IsShown() then
			shown = shown + 1
			width = width + tab.w + 3
			T.ok(tab.raid, "вкладки «+ Новый» при пяти рейдах нет")
		end
	end
	T.eq(shown, M)
	T.ok(width <= rp.width, "вкладки не шире панели: " .. width)
	local first = os.date("*t", R.Mine()[1].start)
	T.eq(rp.tabs[1].label:GetText(), L.RAIDS_TAB_SHORT:format(L.RAIDS_WEEKDAY[first.wday], first.day))
	T.ok(Tip(c.K, rp.tabs[1]):find(c.K.ns.Views.RaidWhen(R.Mine()[1].start), 1, true), "время — в подсказке")
	w:Run(30)
	local seen = SeenAll(c.V, c.K)
	T.eq(#seen, M)
	T.eq(seen[2].title, "Логово Ониксии")
	c.V.ns.UI.Toggle("groups")
	T.ok(Header(c.V, L.RAIDS_SECTION:format(M)))
	T.ok(RaidRow(c.V, c.K, "Логово Крыла Тьмы"))
	-- Отмена второго не трогает остальные; вкладка «+ Новый» вернулась, все снова помещаются.
	T.ok(R.Cancel(ids[2]))
	c.K.ns.GroupsPane.Render()
	width, shown = -3, 0
	for _, tab in ipairs(rp.tabs) do
		if tab:IsShown() then shown, width = shown + 1, width + tab.w + 3 end
	end
	T.eq(shown, M)
	T.ok(width <= rp.width, "с «+ Новым» тоже: " .. width)
	w:Run(15)
	seen = SeenAll(c.V, c.K)
	T.eq(#seen, M - 1)
	T.eq(seen[1].title, "Огненные Недра")
	T.eq(seen[2].title, "Логово Крыла Тьмы")
	-- Правка третьего — у него, первый прежний.
	T.ok(R.Plan(Spec(c.K, { id = ids[3], title = "Логово Крыла Тьмы", start = now + 3 * 86400, note = "с огнестойкостью" })))
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	seen = SeenAll(c.V, c.K)
	T.eq(seen[2].note, "с огнестойкостью")
	T.eq(seen[1].note, "сбор у входа")
	-- Ещё рейд, а его отмена до получателей не дошла: у автора снова M - 1, у получателей M.
	ok, ids[M + 1] = R.Plan(Spec(c.K, { title = TITLES[M + 2], start = now + (M + 1) * 86400 }))
	T.ok(ok)
	w:Run(30)
	T.eq(#SeenAll(c.V, c.K), M)
	local mine = c.K.ns.char.raids.mine
	for i = #mine, 1, -1 do
		if mine[i].id == ids[M + 1] then table.remove(mine, i) end
	end
	-- Живые рейды повторяются, потерянный — нет. Новый рейд автора вытесняет у получателя тот, что
	-- дольше всех не повторялся.
	w:Run(C.RAIDS_EVERY * 60 + 60)
	ok = R.Plan(Spec(c.K, { title = TITLES[M + 1], start = now + (M + 2) * 86400 }))
	T.ok(ok)
	w:Run(30)
	local titles, want = {}, { TITLES[1] }
	for i = 3, M do want[#want + 1] = TITLES[i] end
	want[#want + 1] = TITLES[M + 1]
	for _, e in ipairs(SeenAll(c.V, c.K)) do titles[#titles + 1] = e.title end
	T.same(titles, want)
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids: расписание переживает /reload, вошедший получает рейд автора не в игре", function()
	local w, c = Build()
	T.ok(c.A.ns.Raids.Plan(Spec(c.A, { title = "Логово Ониксии" })))
	w:Run(30)
	T.ok(Seen(c.V, c.A))
	-- Перезагрузка: у автора рейд на месте и снова уходит, у получателя он сохранён.
	local A = w:Reload(c.A)
	T.eq(Mine(A).title, "Логово Ониксии")
	local V = w:Reload(c.V)
	T.ok(Seen(V, A), "получатель хранит рейд")
	-- Автор вышел из игры. Вера заходит с пустой памятью и получает рейд от репортёра своей гильдии.
	A:Logout()
	T.ok(c.B.ns.Census.IsReporter(), "репортёр Чиллзон Север — Борис")
	V = w:Reload(V)
	V.ns.store.raids.list = {}
	w:Run(V.ns.Config.GROUPS_ASK_AFTER + 60)
	T.ok(Seen(V, A), "рейд пришёл ответом на GQ, пока автор не в игре")
	T.eq(Seen(V, A).title, "Логово Ониксии")
	T.ok(c.B.ns.Raids.stats.served > 0)
end)

T.test("raids: рейд и записи тестовых сборок читаются после обновления", function()
	local w, c = Build()
	local now = c.K.ns.ServerTime()
	c.K.ns.char.raids = {
		mine = {
			id = now, guild = "Чиллзон", title = "Огненные Недра", start = now + 86400, cap = 40, roles = { t = 2, h = 8, d = 25 },
			min = 0, minIlvl = 0, note = "", signups = { { key = "вера верная", name = "Вера Верная", roles = { t = 0, h = 1, d = 0 }, at = now } },
			struck = {},
		},
		signed = {},
		rosters = {},
	}
	c.V.ns.char.raids.signed = { [Key(c.A)] = { id = now, state = "signed", roles = { t = 1, h = 0, d = 0 }, title = "Логово", start = now + 86400 } }
	local K = w:Reload(c.K)
	local V = w:Reload(c.V)
	local own = Mine(K)
	T.ok(own)
	T.same(own.need, { t = 2, h = 8, d = 25 })
	T.eq(own.signups[1].state, "pending", "прежние записи ждут решения")
	T.same(own.banned, {})
	local s = V.ns.char.raids.signed[V.ns.Raids.Key(Key(c.A), now)]
	T.ok(s, "запись — по ключу рейда")
	T.eq(s.author, Key(c.A))
	NoErrors(K, "Карл")
	NoErrors(V, "Вера")
end)

---------------------------------------------------------------------------
-- Сохранения и прошлый состав
---------------------------------------------------------------------------
T.test("raids: сохранение автора — «вы в этом рейде» или «сохранены в другом»", function()
	local w, c = Build()
	c.K.saves = { { name = "Огненные Недра", id = 77001, instance = 409, progress = 3, total = 10 } }
	c.A.saves = { { name = "Огненные Недра", id = 77001, instance = 409, progress = 3, total = 10 } }
	c.V.saves = { { name = "Огненные Недра", id = 88002, instance = 409, progress = 1, total = 10 } }
	for _, cl in ipairs({ c.K, c.A, c.V }) do cl:Fire("UPDATE_INSTANCE_INFO") end
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { title = "Огненные Недра, второй заход" })))
	w:Run(30)
	T.same(Mine(c.K).lock, { instance = 409, id = 77001, progress = 3, total = 10 })
	T.eq(c.A.ns.Raids.SaveState(Seen(c.A, c.K)), "in")
	T.eq(c.V.ns.Raids.SaveState(Seen(c.V, c.K)), "other")
	T.no(c.B.ns.Raids.SaveState(Seen(c.B, c.K)), "Борис не сохранён")
	-- Автор убил ещё босса: сохранение уходит правкой.
	c.K.saves[1].progress = 4
	c.K:Fire("UPDATE_INSTANCE_INFO")
	w:Run(c.K.ns.Config.RAIDS_UPDATE_GAP + 10)
	T.eq(Seen(c.V, c.K).lock.progress, 4)
end)

T.test("raids: сохранение, которое сбросится до сбора, ничего не значит", function()
	local w, c = Build()
	local L = c.K.ns.L
	-- Сброс через сутки, рейд — через двое.
	c.K.saves = { { name = "Огненные Недра", id = 77001, instance = 409, progress = 3, total = 10, reset = 86400 } }
	c.A.saves = { { name = "Огненные Недра", id = 77001, instance = 409, progress = 3, total = 10, reset = 86400 } }
	c.V.saves = { { name = "Огненные Недра", id = 88002, instance = 409, progress = 1, total = 10, reset = 86400 } }
	for _, cl in ipairs({ c.K, c.A, c.V }) do cl:Fire("UPDATE_INSTANCE_INFO") end
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { title = "Огненные Недра" })))
	w:Run(30)
	T.no(Mine(c.K).lock, "сохранение автора к сбору сбросится: рейд пойдёт с нуля")
	T.no(c.A.ns.Raids.SaveState(Seen(c.A, c.K)), "и Арагорна тоже")
	T.no(c.V.ns.Raids.SaveState(Seen(c.V, c.K)), "Вера к сбору свободна")
	c.V.ns.UI.Toggle("groups")
	c.V.ns.GroupsPane.frames.only[2]:Click()
	local row = RaidRow(c.V, c.K)
	T.ok(row, "«Подхожу» рейд не прячет")
	T.no(row.detail:GetText():find(L.RAIDS_SAVE_OTHER, 1, true), "и «сохранены в другом» не пишет")
	-- Сохранение Веры продлили (сброс через неделю): к сбору оно ещё действует.
	c.V.saves[1].reset = 7 * 86400
	c.V:Fire("UPDATE_INSTANCE_INFO")
	w:Run(1)
	T.eq(c.V.ns.Raids.SaveState(Seen(c.V, c.K)), "other")
	-- Автор переносит рейд до сброса: его сохранение снова в рейде.
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { id = Mine(c.K).id, title = "Огненные Недра",
		start = c.K.ns.ServerTime() + 3600 })))
	T.same(Mine(c.K).lock, { instance = 409, id = 77001, progress = 3, total = 10 })
	w:Run(c.K.ns.Config.RAIDS_UPDATE_GAP + 10)
	T.eq(c.A.ns.Raids.SaveState(Seen(c.A, c.K)), "in")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids: прошлый состав запоминается на боссе, «Позвать в сети» зовёт тех, кто в игре", function()
	local w, c = Build()
	-- Карл в рейде с Арагорном, Рядовым и Верой в Огненных Недрах, босс убит.
	c.K.party, c.K.raid, c.K.instance = { c.A, c.R, c.V }, true, { name = "Огненные Недра", id = 409 }
	c.K:Fire("ENCOUNTER_END", 663, "Люцифрон", 9, 40, 1)
	c.K:Fire("ENCOUNTER_END", 664, "Магмадар", 9, 40, 0)
	-- Рейд распался. Вечером Карл планирует продолжение.
	c.K.party, c.K.raid, c.K.instance = nil, nil, nil
	c.K.saves = { { name = "Огненные Недра", id = 77001, instance = 409, progress = 1, total = 10 } }
	c.K:Fire("UPDATE_INSTANCE_INFO")
	local _, id = c.K.ns.Raids.Plan(Spec(c.K))
	local list, place = c.K.ns.Raids.PastRoster(id)
	T.eq(place, "Огненные Недра")
	local names = {}
	for _, m in ipairs(list) do names[#names + 1] = m.name end
	T.same(names, { "Арагорн Светлый", "Вера Верная", "Рядовой Простой" })
	-- Рядовой вышел из игры: по ростеру своей гильдии его не зовут.
	c.R:Logout()
	w:AddOffline("Чиллзон", c.R.first .. " " .. c.R.surname .. "-" .. c.R.realm, 3, 60, "MAGE", 0)
	c.K.ns.Roster.Scan()
	local presence = {}
	for _, m in ipairs(c.K.ns.Raids.PastRoster(id)) do presence[m.name] = m.presence end
	T.eq(presence["Рядовой Простой"], "offline")
	T.eq(presence["Арагорн Светлый"], "online")
	T.no(presence["Вера Верная"], "о чужой гильдии неизвестно")
	local before = #c.K.partyInvites
	T.eq(c.K.ns.Raids.CallRoster(id), 2)
	T.eq(#c.K.partyInvites - before, 2)
	T.eq(c.K.partyInvites[before + 1], "Арагорн Светлый")
	T.eq(c.K.partyInvites[before + 2], "Вера Верная")
	-- Состав хранится у персонажа.
	local K = w:Reload(c.K)
	T.eq(#K.ns.Raids.PastRoster(id), 3)
	NoErrors(K, "Карл")
end)

---------------------------------------------------------------------------
-- Вкладка
---------------------------------------------------------------------------
T.test("raids pane: офицер планирует рейд из формы, рядовой кнопку тоже видит, рейд — на доске у всех", function()
	local w, c = Build()
	local L = c.K.ns.L
	c.R.ns.UI.Toggle("groups")
	T.ok(c.R.ns.GroupsPane.frames.idle.raid:IsShown(), "рядовой тоже планирует")
	c.K.ns.UI.Toggle("groups")
	local f, rp = c.K.ns.GroupsPane.frames, c.K.ns.RaidsPane.frames
	T.ok(f.idle.raid:IsShown())
	T.eq(f.idle.raid:GetText(), L.RAIDS_PLAN)
	f.idle.raid:Click()
	T.ok(f.raids:IsShown(), "панель рейда на месте правой панели")
	T.no(f.idle:IsShown())
	T.ok(rp.form:IsShown())
	T.eq(rp.form.title:GetText(), L.RAIDS_FORM_NEW)
	-- По умолчанию — сорок мест и обычный состав для них.
	T.eq(rp.form.need.t:GetText(), "3")
	T.eq(rp.form.need.h:GetText(), "8")
	T.eq(rp.form.need.d:GetText(), "28")
	T.ok(rp.form.seats:GetText():find(L.RAIDS_NEED_SEATS:format(39, 39), 1, true))
	-- В календаре — числа дней по часам игрока.
	local t = os.date("*t", c.K.ns.ServerTime() + 2 * 86400)
	T.eq(Day(rp, 2).label:GetText(), tostring(t.day))
	-- Без названия не уходит.
	rp.form.submit:Click()
	T.eq(#c.K.ns.Raids.Mine(), 0)
	T.eq(c.K:Saw(L.RAIDS_WHY_TITLE), 1)
	-- Время с ошибкой.
	rp.form.name:SetText("Логово Ониксии")
	rp.form.hour:SetText("25")
	rp.form.submit:Click()
	T.eq(#c.K.ns.Raids.Mine(), 0)
	T.eq(c.K:Saw(L.RAIDS_WHY_TIME), 1)
	Day(rp, 2):Click()
	rp.form.hour:SetText("21")
	rp.form.minute:SetText("30")
	-- Десять мест: состав подставляется под них.
	rp.form.caps[1]:Click()
	T.eq(rp.form.need.t:GetText(), "2")
	T.eq(rp.form.need.h:GetText(), "2")
	T.eq(rp.form.need.d:GetText(), "5")
	-- Бойцов больше, чем мест: счётчик красный, рейд не уходит.
	Type(rp.form.need.d, "20")
	T.ok(rp.form.seats:GetText():find(L.RAIDS_NEED_OVER:format(24, 9), 1, true))
	rp.form.submit:Click()
	T.eq(#c.K.ns.Raids.Mine(), 0)
	T.eq(c.K:Saw(L.RAIDS_WHY_TOOMANY:format(9)), 1)
	Type(rp.form.need.d, "5")
	Type(rp.form.need.t, "1")
	T.ok(rp.form.seats:GetText():find(L.RAIDS_NEED_SEATS:format(8, 9), 1, true))
	-- Пустые «уровень от» и «ilvl от» — подсказка «любой».
	T.ok(rp.form.min.hint:IsShown())
	T.eq(rp.form.min.hint:GetText(), L.RAIDS_FIELD_ANY)
	Type(rp.form.min, "60")
	T.no(rp.form.min.hint:IsShown(), "с числом подсказки нет")
	rp.form.ilvl:SetText("50")
	rp.form.note:SetText("с зельями огня")
	rp.form.submit:Click()
	local mine = Mine(c.K)
	T.ok(mine, "рейд запланирован")
	T.eq(mine.title, "Логово Ониксии")
	T.eq(mine.cap, 10)
	T.same(mine.need, { t = 1, h = 2, d = 5 })
	T.eq(mine.min, 60)
	T.eq(mine.minIlvl, 50)
	T.eq(mine.note, "с зельями огня")
	local at = os.date("*t", mine.start)
	T.eq(at.hour, 21)
	T.eq(at.min, 30)
	T.eq(c.K.ns.Views.RaidDay(mine.start), 2)
	-- После формы — свой рейд: вкладка рейда и «+ Новый».
	T.ok(rp.view:IsShown())
	T.no(rp.form:IsShown())
	T.eq(c.K.ns.RaidsPane.Current(), mine.id)
	T.ok(rp.tabs[1]:IsShown())
	T.eq(rp.tabs[1].raid, mine.id)
	T.eq(rp.tabs[2].label:GetText(), L.RAIDS_NEW_TAB)
	T.eq(rp.view.name:GetText(), "Логово Ониксии")
	T.eq(rp.view.save:GetText(), L.RAIDS_MY_SAVE_NONE)
	-- Ждущих, состава и прошлого состава пока нет: разделы пустые, звать некого.
	T.eq(rp.headers[1].text:GetText(), L.RAIDS_PENDING_HEADER:format(0))
	T.eq(rp.headers[2].text:GetText(), L.RAIDS_ROSTER_HEADER:format(1, 10))
	T.no(rp.headers[2].call:IsShown())
	T.eq(rp.nones[1]:GetText(), L.RAIDS_PENDING_NONE)
	T.eq(rp.nones[2]:GetText(), L.RAIDS_ROSTER_NONE)
	T.eq(rp.nones[3]:GetText(), L.RAIDS_PAST_NONE)
	T.no(rp.headers[3].call:IsShown(), "прошлого состава нет")
	-- Свой рейд на доске — последним разделом.
	local own = RaidRow(c.K, c.K)
	T.ok(own)
	T.ok(own.status:GetText():find(L.RAIDS_YOURS, 1, true))
	T.ok(Header(c.K, L.RAIDS_SECTION:format(1)))
	rp.view.close:Click()
	T.no(f.raids:IsShown())
	T.ok(f.idle:IsShown())
	T.eq(f.idle.raid:GetText(), L.RAIDS_MINE_BUTTON)
	own:Click()
	T.ok(f.raids:IsShown(), "щелчок по своему рейду открывает его")
	-- Второй рейд — из вкладки «+ Новый»; вкладки переключают рейды.
	w:Run(c.K.ns.Config.RAIDS_PLAN_GAP + 1)
	rp.tabs[2]:Click()
	T.ok(rp.form:IsShown())
	T.eq(rp.form.title:GetText(), L.RAIDS_FORM_NEW)
	rp.form.name:SetText("Огненные Недра")
	Day(rp, 4):Click()
	rp.form.submit:Click()
	T.eq(#c.K.ns.Raids.Mine(), 2)
	T.eq(rp.view.name:GetText(), "Огненные Недра")
	T.eq(rp.tabs[3].label:GetText(), L.RAIDS_NEW_TAB)
	rp.tabs[1]:Click()
	T.eq(rp.view.name:GetText(), "Логово Ониксии")
	-- У чужой гильдии рейды на доске; уровень ниже нужного — оранжевое «с 60 уровня» вместо срока.
	w:Run(30)
	c.V.level = 58
	c.V.ns.UI.Toggle("groups")
	local row = RaidRow(c.V, c.K, "Логово Ониксии")
	T.ok(row, "рейд на доске у Веры")
	T.ok(Header(c.V, L.RAIDS_SECTION:format(2)))
	T.ok(row.sub:GetText():find(c.V.ns.Views.RaidWhen(mine.start), 1, true))
	T.ok(row.status:GetText():find(L.GROUPS_NEED_LEVEL:format(60), 1, true))
	T.eq(row.detail:GetText(), "1/10")
	local tip = Tip(c.V, row)
	T.ok(tip:find("с зельями огня", 1, true))
	T.ok(tip:find(L.RAIDS_TIP_CARD, 1, true), "щелчок — подробности")
	T.ok(tip:find(L.GROUPS_TIP_WHISPER, 1, true))
	-- Щелчок по чужому рейду — подробности на месте правой панели.
	local fv = c.V.ns.GroupsPane.frames
	local card = c.V.ns.RaidsPane.frames.card
	row:Click()
	T.ok(fv.raids:IsShown(), "подробности рейда")
	T.ok(card:IsShown())
	T.no(fv.idle:IsShown(), "своя панель под ними")
	T.eq(card.title:GetText(), "Логово Ониксии")
	T.ok(card.when:GetText():find(c.V.ns.Views.RaidWhen(mine.start), 1, true))
	T.ok(card.author.text:GetText():find("Карл Великий", 1, true))
	T.ok(card.size:GetText():find(L.RAIDS_TIP_SIZE:format(1, 10), 1, true))
	T.ok(card.req:GetText():find("|cffff9933" .. L.GROUPS_TIP_MIN:format(60), 1, true), "не дотягиваю — оранжевым")
	T.ok(card.note:GetText():find("с зельями огня", 1, true))
	T.ok(card.status:GetText():find(L.GROUPS_NEED_LEVEL:format(60), 1, true), "почему записаться нельзя")
	T.eq(card.act.enabled, false, "записаться нельзя")
	T.no(card.roles[1]:IsShown(), "роли — только когда можно записаться")
	-- Щелчок по собирающему — его снаряжение; закрыли куклу — снова подробности.
	card.author:Click()
	T.eq(c.V.ns.InspectPane.Target().name, "Карл Великий", "снаряжение собирающего")
	c.V.ns.InspectPane.frames.frame.close:Click()
	T.ok(card:IsShown(), "закрыли куклу — снова подробности")
	-- Shift+щелчок по строке — шёпот, подробности на месте.
	c.V.shift = true
	row:Click()
	c.V.shift = false
	T.eq(c.V.tells[#c.V.tells], "Карл Великий")
	card.close:Click()
	T.no(fv.raids:IsShown(), "закрыли — своя панель")
	T.ok(fv.idle:IsShown())
	-- «Подхожу» скрывает рейд, куда не пускает уровень; «Рейды» оставляет только рейды.
	fv.only[2]:Click()
	T.no(RaidRow(c.V, c.K, "Логово Ониксии"), "Подхожу")
	fv.only[2]:Click()
	T.ok(RaidRow(c.V, c.K, "Логово Ониксии"))
	fv.filters.D:Click()
	T.no(RaidRow(c.V, c.K), "в подземельях расписания нет")
	fv.filters.R:Click()
	T.ok(RaidRow(c.V, c.K))
	-- Отмена — вторым нажатием; в панели остаётся второй рейд.
	rp.view.cancel:Click()
	T.eq(#c.K.ns.Raids.Mine(), 2, "первое нажатие только спрашивает")
	T.eq(rp.view.cancel:GetText(), L.RAIDS_CANCEL_SURE)
	rp.view.cancel:Click()
	T.eq(#c.K.ns.Raids.Mine(), 1)
	T.ok(f.raids:IsShown())
	T.eq(rp.view.name:GetText(), "Огненные Недра")
	w:Run(15)
	T.no(RaidRow(c.V, c.K, "Логово Ониксии"), "отменён у Веры")
	T.ok(RaidRow(c.V, c.K, "Огненные Недра"))
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids pane: календарь на месяц, колесо и стрелки у часов и минут", function()
	local _, c = Build()
	local L = c.K.ns.L
	c.K.ns.UI.Toggle("groups")
	local f, rp = c.K.ns.GroupsPane.frames, c.K.ns.RaidsPane.frames
	f.idle.raid:Click()
	local form = rp.form
	local now = os.date("*t", c.K.ns.ServerTime())
	local function DateOf(off) return os.date("*t", os.time({ year = now.year, month = now.month, day = now.day + off, hour = 12 })) end
	local function Title(d) return L.RAIDS_MONTH_TITLE:format(L.RAIDS_MONTH[d.month], d.year) end
	local function Picked()
		for _, cell in ipairs(form.cells) do
			if cell:IsShown() and cell.on:IsShown() then return cell end
		end
	end
	-- Открыт месяц выбранного дня.
	local picked = Picked()
	T.ok(picked, "выбранный день отмечен")
	T.eq(form.month:GetText(), Title(DateOf(picked.day)))
	if form.month:GetText() ~= Title(now) then form.prev:Click() end
	T.eq(form.month:GetText(), Title(now), "месяц сегодняшнего дня")
	-- Неделя с понедельника: первое число — в столбце своего дня недели.
	local first, lead = os.date("*t", os.time({ year = now.year, month = now.month, day = 1, hour = 12 })), nil
	for i, cell in ipairs(form.cells) do
		if cell:IsShown() and not lead then lead = i - 1 T.eq(cell.label:GetText(), "1") end
	end
	T.eq(lead, (first.wday + 5) % 7, "понедельник — первый столбец")
	-- Сегодня — в рамке и доступно; вчера — серое, не выбирается и объясняет почему.
	local today = Day(rp, 0)
	T.ok(today.today:IsShown(), "сегодня в рамке")
	T.ok(today.open)
	local before = Picked()
	local yesterday = Day(rp, -1)
	if yesterday then
		T.no(yesterday.open)
		T.no(yesterday.today:IsShown())
		yesterday:Click()
		T.eq(Picked(), before, "прошедший день не выбирается")
		T.ok(Tip(c.K, yesterday):find(L.RAIDS_DAY_CLOSED_TIP, 1, true), "подсказка — почему")
	end
	T.no(Tip(c.K, today):find(L.RAIDS_DAY_CLOSED_TIP, 1, true), "у доступного дня подсказки нет")
	-- Четыре недели: последний день срока можно, следующий — нет.
	local open = math.floor(c.K.ns.Config.RAIDS_AHEAD / 86400)
	T.ok(Day(rp, open - 1).open, "последний день срока — можно")
	local far = Day(rp, open)
	if far then T.no(far.open, "дальше срока — нельзя") end
	-- Стрелки: раньше месяца сегодняшнего дня и позже последнего доступного — некуда.
	Day(rp, 0)
	T.eq(form.prev.enabled, false, "в прошлый месяц нельзя")
	form.prev:Click()
	T.eq(form.month:GetText(), Title(now))
	local lastOpen = DateOf(open - 1)
	if lastOpen.month ~= now.month then
		T.eq(form.next.enabled, true)
		form.next:Click()
		T.eq(form.month:GetText(), Title(lastOpen))
		T.eq(form.prev.enabled, true)
		T.eq(form.next.enabled, false, "дальше срока — нельзя")
		form.next:Click()
		T.eq(form.month:GetText(), Title(lastOpen))
	else
		T.eq(form.next.enabled, false)
	end
	-- Часы: колесо, стрелки и клавиши — на один по кругу; пустое поле — от 20.
	local hour, minute = form.hour, form.minute
	local wheel, keys = hour:GetScript("OnMouseWheel"), hour:GetScript("OnArrowPressed")
	hour:SetText("20")
	wheel(hour, 1)
	T.eq(hour:GetText(), "21")
	hour:SetText("23")
	wheel(hour, 1)
	T.eq(hour:GetText(), "00", "после 23 — 00")
	wheel(hour, -1)
	T.eq(hour:GetText(), "23")
	keys(hour, "DOWN")
	T.eq(hour:GetText(), "22", "стрелка вниз на клавиатуре")
	keys(hour, "LEFT")
	T.eq(hour:GetText(), "22", "влево и вправо — курсор, не число")
	hour.up:Click()
	T.eq(hour:GetText(), "23", "стрелка у поля")
	hour:SetText("")
	wheel(hour, 1)
	T.eq(hour:GetText(), "21", "пустое — от 20")
	-- Минуты — по пять, к ближайшему кратному.
	wheel = minute:GetScript("OnMouseWheel")
	minute:SetText("32")
	wheel(minute, 1)
	T.eq(minute:GetText(), "35")
	minute:SetText("32")
	wheel(minute, -1)
	T.eq(minute:GetText(), "30")
	minute:SetText("55")
	wheel(minute, 1)
	T.eq(minute:GetText(), "00", "после 55 — 00")
	minute.down:Click()
	T.eq(minute:GetText(), "55")
	minute:GetScript("OnArrowPressed")(minute, "UP")
	T.eq(minute:GetText(), "00")
	minute.up:Click()
	minute.up:Click()
	T.ok(Tip(c.K, hour):find(L.RAIDS_FIELD_TIME_TIP, 1, true), "подсказка о колесе")
	-- Рейд уходит с выбранным днём и временем.
	form.name:SetText("Логово Ониксии")
	Day(rp, 1):Click()
	form.submit:Click()
	local planned = c.K.ns.Raids.Mine()[1]
	T.ok(planned, "рейд запланирован")
	local start, want = os.date("*t", planned.start), DateOf(1)
	T.eq(start.day, want.day)
	T.eq(start.month, want.month)
	T.eq(start.hour, 21)
	T.eq(start.min, 10)
	-- Правка открывает месяц рейда с отмеченным днём.
	rp.view.edit:Click()
	T.eq(form.month:GetText(), Title(want))
	T.eq(Picked().day, 1)
	NoErrors(c.K, "Карл")
end)

T.test("raids pane: время сбора по часам игрока и по часам сервера", function()
	local w, c = Build()
	local L, V = c.K.ns.L, c.K.ns.Views
	-- Завтра в 00:30 по часам этого компьютера и его сдвиг от UTC.
	local now = c.K.ns.ServerTime()
	local t = os.date("*t", now)
	local start = os.time({ year = t.year, month = t.month, day = t.day + 1, hour = 0, min = 30, sec = 0 })
	local utc = os.date("!*t", start)
	utc.isdst = os.date("*t", start).isdst
	local here = start - os.time(utc)
	-- Сервер в нашем поясе, на час впереди и на полчаса впереди.
	w.realmZone = here
	T.eq(V.RaidServer(start), "00:30")
	T.ok(V.RaidTimes(start):find(V.RaidWhen(start), 1, true))
	T.ok(V.RaidTimes(start):find("(" .. L.RAIDS_SERVER:format("00:30") .. ")", 1, true))
	w.realmZone = here + 3600
	T.eq(V.RaidServer(start), "01:30")
	w.realmZone = here + 1800
	T.eq(V.RaidServer(start), "01:00")
	-- На час позади там ещё вчера: рядом со временем — день недели.
	w.realmZone = here - 3600
	local eve = L.RAIDS_WEEKDAY[os.date("*t", start - 3600).wday] .. " 23:30"
	T.eq(V.RaidServer(start), eve)
	-- Минута на часах сервера меняется не вместе с нашей: ответ тот же.
	local game = c.K.env.GetGameTime
	for _, lag in ipairs({ -1, 1 }) do
		c.K.env.GetGameTime = function()
			local hour, minute = game()
			local at = (hour * 60 + minute + lag) % 1440
			return math.floor(at / 60), at % 60
		end
		T.eq(V.RaidServer(start), eve, "минута " .. lag)
	end
	-- Игра времени не назвала: только своё.
	c.K.env.GetGameTime = function() end
	T.eq(V.RaidServer(start), nil)
	T.no(V.RaidTimes(start):find("(", 1, true))
	c.K.env.GetGameTime = nil
	T.eq(V.RaidServer(start), nil)
	c.K.env.GetGameTime = game

	-- В форме серверное время под полями и меняется вместе с ними и с днём.
	c.K.ns.UI.Toggle("groups")
	local f, rp = c.K.ns.GroupsPane.frames, c.K.ns.RaidsPane.frames
	f.idle.raid:Click()
	local form = rp.form
	Day(rp, 1):Click()
	Type(form.hour, "00")
	Type(form.minute, "30")
	T.eq(form.server:GetText(), L.RAIDS_SERVER:format(eve))
	Type(form.hour, "01")
	T.eq(form.server:GetText(), L.RAIDS_SERVER:format("00:30"), "меняется сразу")
	Type(form.hour, "25")
	T.eq(form.server:GetText(), "", "такого времени нет")
	Type(form.hour, "")
	T.eq(form.server:GetText(), "")
	Type(form.hour, "00")
	Day(rp, 2):Click()
	T.eq(form.server:GetText(), L.RAIDS_SERVER:format(L.RAIDS_WEEKDAY[os.date("*t", start + 86400 - 3600).wday] .. " 23:30"))
	Day(rp, 1):Click()
	form.name:SetText("Логово Ониксии")
	form.submit:Click()
	local mine = Mine(c.K)
	T.eq(mine.start, start)
	-- Свой рейд, его вкладка, доска, подсказка и подробности — с обоими временами.
	local both = V.RaidTimes(start)
	T.ok(both:find(eve, 1, true))
	T.ok(rp.view.when:GetText():find(both, 1, true))
	T.ok(Tip(c.K, rp.tabs[1]):find(both, 1, true))
	w:Run(30)
	c.V.ns.UI.Toggle("groups")
	local row = RaidRow(c.V, c.K)
	T.ok(row, "рейд на доске у Веры")
	T.ok(row.sub:GetText():find(both, 1, true))
	T.ok(Tip(c.V, row):find(L.RAIDS_TIP_SERVER:format(eve), 1, true))
	-- Короткие сведения справа отдают место строке с временем и названием, длинные — не больше столбца.
	local width
	row.sub.SetWidth = function(_, n) width = n end
	local function SubWidth(detail)
		row.detail.GetStringWidth = function() return detail end
		c.V.ns.GroupsPane.Render()
		return width
	end
	local narrow = SubWidth(500)
	T.eq(SubWidth(112), narrow)
	T.eq(SubWidth(40), narrow + 72)
	row:Click()
	T.ok(c.V.ns.RaidsPane.frames.card.when:GetText():find(both, 1, true))
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids pane: сохранение в чужом рейде, прошлый состав и «Позвать в сети»", function()
	local w, c = Build()
	local L = c.K.ns.L
	c.K.party, c.K.raid, c.K.instance = { c.A, c.V }, true, { name = "Огненные Недра", id = 409 }
	c.K:Fire("ENCOUNTER_END", 663, "Люцифрон", 9, 40, 1)
	c.K.party, c.K.raid, c.K.instance = nil, nil, nil
	c.K.saves = { { name = "Огненные Недра", id = 77001, instance = 409, progress = 1, total = 10 } }
	c.V.saves = { { name = "Огненные Недра", id = 88002, instance = 409, progress = 4, total = 10 } }
	c.K:Fire("UPDATE_INSTANCE_INFO")
	c.V:Fire("UPDATE_INSTANCE_INFO")
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { title = "Огненные Недра" })))
	w:Run(30)
	c.K.ns.UI.Toggle("groups")
	local rp = c.K.ns.RaidsPane.frames
	c.K.ns.GroupsPane.frames.idle.raid:Click()
	T.ok(rp.view:IsShown())
	T.eq(rp.view.save:GetText(), L.RAIDS_MY_SAVE:format(1, 10))
	T.ok(rp.headers[3].text:GetText():find("Огненные Недра (2)", 1, true))
	local a = Player(c.K, "Арагорн Светлый")
	T.ok(a)
	T.eq(a.it.kind, "past")
	T.ok(a.info:GetText():find(L.RAIDS_PAST_ONLINE, 1, true))
	T.eq(Player(c.K, "Вера Верная").info:GetText(), "", "о чужой гильдии неизвестно")
	T.no(a.decline:IsShown(), "прошлый состав не отклоняют")
	T.no(a.ban:IsShown())
	T.ok(rp.headers[3].call:IsShown())
	local before = #c.K.partyInvites
	c.K:Hardware(function() rp.headers[3].call:Click() end)
	T.eq(#c.K.partyInvites - before, 2)
	T.eq(c.K:Saw(L.RAIDS_CALLED:format(2)), 1)
	-- Вера сохранена в другом рейде Огненных Недр.
	c.V.ns.UI.Toggle("groups")
	local row = RaidRow(c.V, c.K)
	T.ok(row)
	-- Записаться можно: до сбора сохранение может сброситься. Под кнопкой — «сохранены в другом».
	T.eq(row.button:GetText(), L.GROUPS_APPLY)
	T.ok(row.detail:GetText():find(L.RAIDS_SAVE_OTHER, 1, true))
	T.ok(Tip(c.V, row):find(L.RAIDS_SAVE_OTHER_TIP, 1, true))
	c.V.ns.GroupsPane.frames.only[2]:Click()
	T.no(RaidRow(c.V, c.K), "Подхожу скрывает рейд, куда игра не пустит")
	-- Арагорн в том же рейде.
	c.A.saves = { { name = "Огненные Недра", id = 77001, instance = 409, progress = 1, total = 10 } }
	c.A:Fire("UPDATE_INSTANCE_INFO")
	c.A.ns.UI.Toggle("groups")
	T.ok(RaidRow(c.A, c.K).detail:GetText():find(L.RAIDS_SAVE_IN, 1, true))
	-- Правка из своего рейда: форма с прежними полями.
	local start = Mine(c.K).start
	rp.view.edit:Click()
	T.ok(rp.form:IsShown())
	T.eq(rp.form.title:GetText(), L.RAIDS_FORM_EDIT)
	T.eq(rp.form.name:GetText(), "Огненные Недра")
	T.eq(rp.form.need.d:GetText(), "25")
	rp.form.note:SetText("второй заход")
	rp.form.submit:Click()
	T.eq(Mine(c.K).note, "второй заход")
	T.eq(#c.K.ns.Raids.Mine(), 1, "правка — не новый рейд")
	-- Время в форме — до минуты: секунды сбора отбрасываются, день и час те же.
	T.eq(Mine(c.K).start, start - start % 60)
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

---------------------------------------------------------------------------
-- Запись заранее
---------------------------------------------------------------------------
T.test("raids codec: запись, выписка и ответ автора", function()
	local Codec = codec()
	local msg = Codec.EncodeRaidSignup(1794412800, "ab12-cd_34", "Чиллзон Север", "DRUID", 60, { t = 0, h = 1, d = 1 }, "", 57)
	T.eq(msg:sub(1, 3), "GB~")
	T.same(Codec.DecodeRaidSignup(msg), {
		id = 1794412800, fp = "ab12-cd_34", guild = "Чиллзон Север", class = "DRUID", level = 60, roles = { t = 0, h = 1, d = 1 },
		note = "", ilvl = 57,
	})
	T.no(Codec.DecodeGroupApply(msg), "запись в рейд — не заявка в группу")
	T.no(Codec.DecodeRaidSignup("GA" .. msg:sub(3)), "заявка в группу — не запись в рейд")
	T.eq(Codec.DecodeRaidLeave(Codec.EncodeRaidLeave(1794412800)), 1794412800)
	T.no(Codec.DecodeRaidLeave("GC~abc"))
	for _, answer in ipairs({ "W", "D", "B", "F" }) do
		local wire = Codec.EncodeRaidReply(1794412800, answer, "h")
		T.eq(wire, "GD~1794412800~" .. answer, "роль — только у A")
		local id, got, role = Codec.DecodeRaidReply(wire)
		T.eq(id, 1794412800)
		T.eq(got, answer)
		T.no(role)
	end
	T.eq(Codec.EncodeRaidReply(1794412800, "A", "h"), "GD~1794412800~A~h")
	T.eq(select(3, Codec.DecodeRaidReply("GD~1794412800~A~h")), "h")
	T.eq(Codec.EncodeRaidReply(1794412800, "A", "x"), "GD~1794412800~A", "неизвестная роль не пишется")
	T.no(select(3, Codec.DecodeRaidReply("GD~1794412800~A")), "принят без роли")
	T.no(Codec.DecodeRaidReply("GD~1794412800~X"), "неизвестный ответ")
end)

T.test("raids codec: сверка записи — та же запись с полем Q", function()
	local Codec = codec()
	local roles = { t = 0, h = 1, d = 1 }
	for _, ilvl in ipairs({ 0, 58 }) do
		local plain = Codec.EncodeRaidSignup(1794412800, "abcDEF_-12", "Чиллзон Север", "DRUID", 60, roles, "", ilvl)
		local ask = Codec.EncodeRaidSignup(1794412800, "abcDEF_-12", "Чиллзон Север", "DRUID", 60, roles, "", ilvl, true)
		T.no(Codec.DecodeRaidSignup(plain).ask)
		local a = Codec.DecodeRaidSignup(ask)
		T.eq(a.ask, true)
		T.eq(a.ilvl, ilvl > 0 and ilvl or nil)
		T.same(a.roles, roles)
		-- Автор 0.22.1 и старше читает её как заявку GA: лишнее поле не мешает.
		T.same(Codec.DecodeGroupApply("GA" .. ask:sub(3)), Codec.DecodeGroupApply("GA" .. plain:sub(3)))
	end
	local quiet = Codec.EncodeRaidSignup(1794412800, "abcDEF_-12", "Чиллзон", nil, 60, roles, "", 0, true)
	T.eq(Codec.DecodeRaidSignup(quiet).ask, true, "класс неизвестен")
end)

T.test("raids signup: запись ждёт решения, автор принимает ролью, места и роли у всех, выписка", function()
	local w, c = Build()
	local L, C = c.K.ns.L, c.K.ns.Config
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K, { cap = 10, need = { t = 2, h = 2, d = 5 } }))
	w:Run(30)
	c.V.ns.UI.Toggle("groups")
	local row = RaidRow(c.V, c.K)
	T.ok(row)
	T.eq(row.button:GetText(), L.GROUPS_APPLY)
	-- Без отмеченных ролей запись не уходит.
	row.button:Click()
	T.eq(c.V:Saw(L.GROUPS_WHY_ROLES), 1)
	T.no(c.V.ns.Raids.MySignup(Seen(c.V, c.K)))
	c.V.ns.Groups.SetRole("h", true)
	c.V.ns.Groups.SetRole("d", true)
	RaidRow(c.V, c.K).button:Click()
	w:Run(10)
	-- У автора запись ждёт решения и места не занимает.
	local list = R.Signups(id)
	T.eq(#list, 1)
	T.eq(list[1].name, "Вера Верная")
	T.eq(list[1].state, "pending")
	T.eq(list[1].guild, "Чиллзон Север", "гильдия — из сертификата")
	T.same(list[1].roles, { t = 0, h = 1, d = 1 })
	T.eq(c.K:Saw(L.RAIDS_SIGNUP:format("Огненные Недра", "Вера Верная", c.K.ns.Groups.RoleText({ t = 0, h = 1, d = 1 }))), 1)
	T.eq(R.Size(id), 1)
	T.eq(R.Waiting(), 1, "кружок на значке «Группы»")
	-- У Веры — «ждёт решения».
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "pending")
	T.eq(c.V:Saw(L.RAIDS_PENDING:format("Огненные Недра", "Карл Великий")), 1)
	row = RaidRow(c.V, c.K)
	T.eq(row.button:GetText(), L.GROUPS_LEAVE)
	T.ok(row.detail:GetText():find(L.RAIDS_YOU_PENDING, 1, true))
	T.ok(Tip(c.V, row):find(L.RAIDS_TIP_PENDING, 1, true))
	local ok, why = c.V.ns.Raids.SignUp(Seen(c.V, c.K).key)
	T.no(ok)
	T.eq(why, "already")
	-- Ролей две: без выбора не принять.
	ok, why = R.Accept(id, Key(c.V))
	T.no(ok)
	T.eq(why, "role")
	T.no(R.Accept(id, Key(c.V), "t"), "танком она не записывалась")
	-- Автор принимает её лекарем: место занято, лекарей ищут на одного меньше.
	T.ok(R.Accept(id, Key(c.V), "h"))
	T.eq(R.Size(id), 2)
	T.same(R.Left(id), { t = 2, h = 1, d = 5 })
	T.eq(R.Waiting(), 0)
	w:Run(5)
	local s = c.V.ns.Raids.MySignup(Seen(c.V, c.K))
	T.eq(s.state, "signed")
	T.eq(s.as, "h")
	T.eq(c.V:Saw(L.RAIDS_ACCEPTED:format("Карл Великий", "Огненные Недра", c.V.ns.Groups.RoleText({ h = 1 }))), 1)
	T.ok(RaidRow(c.V, c.K).detail:GetText():find(L.RAIDS_YOU_IN, 1, true))
	-- Правка рейда уходит не чаще RAIDS_UPDATE_GAP.
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	for _, viewer in ipairs({ c.B, c.A }) do
		T.eq(Seen(viewer, c.K).size, 2)
		T.same(Seen(viewer, c.K).roles, { t = 2, h = 1, d = 5 })
	end
	-- Выписка: автору уходит GC, запись снята у обоих, лекарь снова нужен.
	RaidRow(c.V, c.K).button:Click()
	w:Run(10)
	T.eq(#R.Signups(id), 0)
	T.eq(c.K:Saw(L.RAIDS_LEFT:format("Вера Верная", "Огненные Недра")), 1)
	T.no(c.V.ns.Raids.MySignup(Seen(c.V, c.K)))
	T.eq(RaidRow(c.V, c.K).button:GetText(), L.GROUPS_APPLY)
	w:Run(C.RAIDS_SIGN_LOST + 10)
	T.no(c.V.ns.char.raids.signed[Seen(c.V, c.K).key], "сервер не сказал, что автора нет: выписка дошла")
	T.eq(Seen(c.B, c.K).size, 1)
	T.same(Seen(c.B, c.K).roles, { t = 2, h = 2, d = 5 })
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids pane: подробности чужого рейда — роли, запись, решение автора и выписка", function()
	local w, c = Build()
	local L = c.K.ns.L
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K, { cap = 10, need = { t = 2, h = 2, d = 5 }, min = 0, note = "" }))
	w:Run(30)
	c.V.ns.UI.Toggle("groups")
	local fv = c.V.ns.GroupsPane.frames
	local card = c.V.ns.RaidsPane.frames.card
	RaidRow(c.V, c.K):Click()
	T.ok(card:IsShown(), "щелчок по рейду — подробности")
	T.eq(card.title:GetText(), "Огненные Недра")
	T.ok(card.size:GetText():find(L.RAIDS_TIP_SIZE:format(1, 10), 1, true))
	T.ok(card.size:GetText():find(L.RAIDS_CARD_NEED, 1, true), "кого ищут")
	T.ok(card.req:GetText():find(L.RAIDS_CARD_ANY_LEVEL, 1, true), "уровень не важен")
	T.no(card.note:IsShown(), "без примечания — без строки")
	T.no(card.signup:IsShown())
	T.no(card.status:IsShown(), "записаться можно — пояснения нет")
	T.eq(card.act:GetText(), L.GROUPS_APPLY)
	T.ok(card.act.enabled ~= false)
	-- Роли — те же, что «Мои роли» на панели «Групп»: отмеченная светится и там, и тут.
	T.ok(card.rolesLabel:IsShown())
	for _, chip in ipairs(card.roles) do T.ok(chip:IsShown()) end
	T.no(card.roles[2].on:IsShown())
	card.act:Click()
	T.eq(c.V:Saw(L.GROUPS_WHY_ROLES), 1, "без ролей запись не уходит")
	T.eq(card.roles[2].role, "h")
	card.roles[2]:Click()
	T.ok(card.roles[2].on:IsShown(), "лекарь отмечен")
	T.eq(c.V.ns.Groups.MyRoles().h, 1)
	card.act:Click()
	w:Run(10)
	-- Запись ушла: подробности говорят, что она ждёт решения, кнопка — «Выписаться».
	T.eq(#R.Signups(id), 1)
	T.ok(card:IsShown(), "подробности на месте")
	T.ok(card.signup:GetText():find(L.RAIDS_TIP_SIGNUP:format(L.RAIDS_YOU_PENDING), 1, true))
	T.eq(card.why:GetText(), L.RAIDS_TIP_PENDING)
	T.no(card.rolesLabel:IsShown(), "записалась — роли не нужны")
	T.no(card.roles[1]:IsShown())
	T.eq(card.act:GetText(), L.GROUPS_LEAVE)
	-- Автор принял: «вы в составе» с ролью.
	T.ok(R.Accept(id, Key(c.V)))
	w:Run(5)
	T.ok(card.signup:GetText():find(L.RAIDS_YOU_IN, 1, true), "принята")
	-- Выписка из подробностей.
	card.act:Click()
	w:Run(10)
	T.eq(#R.Signups(id), 0)
	T.no(card.signup:IsShown())
	T.eq(card.act:GetText(), L.GROUPS_APPLY)
	-- Рейд отменён — подробности закрываются сами.
	T.ok(R.Cancel(id))
	w:Run(30)
	T.no(fv.raids:IsShown(), "отменённого рейда нет — своя панель")
	T.ok(fv.idle:IsShown())
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids signup: автор не в игре — запись ждёт его повтора", function()
	local w, c = Build()
	local L = c.K.ns.L
	local _, id = c.K.ns.Raids.Plan(Spec(c.K))
	w:Run(30)
	local key = Seen(c.V, c.K).key
	Away(w, c.K)
	w:Run(30)
	-- Вера в другой гильдии и не знает, в игре ли автор: шёпот уходит, сервер отвечает «нет в
	-- игре», запись ждёт.
	c.V.ns.Groups.SetRole("d", true)
	T.ok(c.V.ns.Raids.SignUp(key))
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "queued")
	c.V.ns.UI.Toggle("groups")
	local row = RaidRow(c.V, c.K)
	T.eq(row.button:GetText(), L.GROUPS_LEAVE)
	T.ok(row.detail:GetText():find(L.RAIDS_YOU_QUEUED, 1, true))
	T.ok(Tip(c.V, row):find(L.RAIDS_TIP_QUEUED, 1, true))
	-- Рядовой своей гильдии видит по ростеру, что автора нет, и не шепчет вовсе.
	c.R.ns.Roster.Scan()
	T.ok(Seen(c.R, c.K), "рейд согильдийца не в игре остаётся")
	c.R.ns.Groups.SetRole("t", true)
	local sent = c.R.ns.Comm.stats.sent
	T.ok(c.R.ns.Raids.SignUp(key))
	T.eq(c.R.ns.Raids.MySignup(Seen(c.R, c.K)).state, "queued")
	T.eq(c.R.ns.Comm.stats.sent, sent, "шёпота нет")
	-- Автор вернулся и повторил рейд: обе записи доходят и ждут его решения.
	local K = Back(w, c.K)
	w:Run(K.ns.Config.RAIDS_LOGIN_DELAY + 30)
	local names = {}
	for _, s in ipairs(K.ns.Raids.Signups(id)) do names[#names + 1] = s.name end
	table.sort(names)
	T.same(names, { "Вера Верная", "Рядовой Простой" })
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, K)).state, "pending")
	T.eq(c.R.ns.Raids.MySignup(Seen(c.R, K)).state, "pending")
	-- Выписка, пока автора нет: тоже ждёт его.
	Away(w, K)
	w:Run(30)
	T.ok(c.V.ns.Raids.Leave(key))
	T.no(c.V.ns.Raids.MySignup(Seen(c.V, K)), "у себя выписан сразу")
	w:Run(10)
	T.eq(c.V.ns.char.raids.signed[key].state, "leaving", "автор ещё не знает")
	K = Back(w, K)
	w:Run(K.ns.Config.RAIDS_LOGIN_DELAY + K.ns.Config.RAIDS_SIGN_LOST + 30)
	T.eq(#K.ns.Raids.Signups(id), 1)
	T.eq(K.ns.Raids.Signups(id)[1].name, "Рядовой Простой")
	T.no(c.V.ns.char.raids.signed[key])
	for _, cl in ipairs({ K, c.V, c.R }) do NoErrors(cl, cl:Name()) end
end)

T.test("raids signup: мест нет, отклонить, закрыть запись и вернуть, отмена рейда", function()
	local w, c = Build()
	local L, C = c.K.ns.L, c.K.ns.Config
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K, { cap = 2 }))
	w:Run(30)
	for _, cl in ipairs({ c.V, c.B, c.A }) do cl.ns.Groups.SetRole("d", true) end
	local key = Seen(c.V, c.K).key
	-- Ждущие места не занимают: записываются оба.
	T.ok(c.V.ns.Raids.SignUp(key))
	T.ok(c.B.ns.Raids.SignUp(key))
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "pending")
	T.eq(c.B.ns.Raids.MySignup(Seen(c.B, c.K)).state, "pending")
	T.eq(R.Waiting(), 2)
	-- Карл принимает Веру из панели: последнее место занято, Бориса уже не принять.
	c.K.ns.UI.Toggle("groups")
	c.K.ns.GroupsPane.frames.idle.raid:Click()
	local rp = c.K.ns.RaidsPane.frames
	T.eq(rp.headers[1].text:GetText(), L.RAIDS_PENDING_HEADER:format(2))
	local vera = Player(c.K, "Вера Верная")
	T.eq(vera.it.kind, "pending")
	T.ok(vera.accept.d:IsShown(), "принять бойцом")
	T.no(vera.accept.t:IsShown(), "танком не записывалась")
	T.ok(vera.decline:IsShown())
	T.ok(vera.ban:IsShown())
	T.ok(Tip(c.K, vera.accept.d):find(L.RAIDS_ACCEPT_AS:format(L.GROUPS_ROLE_D_CAP), 1, true))
	-- Щелчок по строке — снаряжение поверх рейда, Shift+щелчок — шёпот.
	local tip = Tip(c.K, vera)
	T.ok(tip:find(L.GROUPS_TIP_INSPECT, 1, true) and tip:find(L.GROUPS_TIP_WHISPER, 1, true))
	vera:Click()
	T.eq(c.K.ns.InspectPane.Target().name, "Вера Верная", "щелчок — осмотр")
	c.K.ns.InspectPane.frames.frame.close:Click()
	T.ok(rp.view:IsShown(), "закрыли куклу — снова рейд")
	c.K.shift = true
	vera:Click()
	c.K.shift = false
	T.no(c.K.ns.InspectPane.Target())
	T.eq(c.K.tells[#c.K.tells], "Вера Верная", "Shift+щелчок — шёпот")
	-- Правый щелчок — меню со всеми действиями; повторный закрывает.
	local function Items()
		local out = {}
		for _, b in ipairs(c.K.ns.GroupsPane.Menu().items) do
			if b:IsShown() then out[#out + 1] = b end
		end
		return out
	end
	local function Texts()
		local out = {}
		for _, b in ipairs(Items()) do out[#out + 1] = b.text:GetText() end
		return out
	end
	local function Pick(text)
		for _, b in ipairs(Items()) do
			if b.text:GetText() == text then return b end
		end
	end
	T.ok(tip:find(L.GROUPS_TIP_MENU, 1, true), "подсказка про меню")
	vera:Click("RightButton")
	local menu = c.K.ns.GroupsPane.Menu()
	T.ok(menu:IsShown(), "меню открыто")
	T.ok(menu.title:GetText():find("Вера Верная", 1, true))
	T.same(Texts(), { L.RAIDS_ACCEPT_AS:format(L.GROUPS_ROLE_D_CAP), L.RAIDS_DECLINE, L.RAIDS_BAN, L.MENU_INVITE,
		L.MENU_INSPECT, L.MENU_WHISPER })
	T.no(c.K.ns.InspectPane.Target(), "правый щелчок не осматривает")
	vera:Click("RightButton")
	T.no(menu:IsShown(), "повторный правый щелчок закрывает")
	vera:Click("RightButton")
	Pick(L.MENU_INSPECT):Click()
	T.no(menu:IsShown(), "пункт закрывает меню")
	T.eq(c.K.ns.InspectPane.Target().name, "Вера Верная", "снаряжение из меню")
	c.K.ns.InspectPane.frames.frame.close:Click()
	vera:Click("RightButton")
	Pick(L.RAIDS_ACCEPT_AS:format(L.GROUPS_ROLE_D_CAP)):Click()
	T.eq(R.Size(id), 2, "принята из меню")
	vera = Player(c.K, "Вера Верная")
	vera:Click("RightButton")
	T.same(Texts(), { L.RAIDS_MENU_ROLE:format(L.GROUPS_ROLE_T_CAP), L.RAIDS_MENU_ROLE:format(L.GROUPS_ROLE_H_CAP),
		L.RAIDS_REMOVE, L.RAIDS_BAN, L.MENU_INVITE, L.MENU_INSPECT, L.MENU_WHISPER }, "у принятой")
	menu:Hide()
	T.eq(R.Size(id), 2)
	T.eq(rp.headers[2].text:GetText(), L.RAIDS_ROSTER_HEADER:format(2, 2))
	T.ok(rp.headers[2].call:IsShown())
	T.eq(rp.headers[2].call:GetText(), L.RAIDS_CALL_SIGNUPS)
	vera = Player(c.K, "Вера Верная")
	T.eq(vera.it.kind, "accepted")
	T.no(vera.accept.d:IsShown())
	T.ok(Tip(c.K, vera.decline):find(L.RAIDS_REMOVE, 1, true))
	local ok, why = R.Accept(id, Key(c.B), "d")
	T.no(ok)
	T.eq(why, "noroom")
	-- Арагорн ещё видит свободное место и записывается: автор отвечает «мест нет».
	T.ok(c.A.ns.Raids.SignUp(key))
	w:Run(5)
	T.eq(c.A.ns.Raids.MySignup(Seen(c.A, c.K)).state, "full")
	T.eq(c.A:Saw(L.RAIDS_FULL:format("Огненные Недра")), 1)
	T.eq(R.Waiting(), 1, "ждёт решения только Борис")
	-- Правка рейда дошла: записаться нельзя уже у себя.
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	ok, why = c.A.ns.Raids.SignUp(key)
	T.no(ok)
	T.eq(why, "noroom")
	-- Карл убирает Веру из состава: она «отклонена» и может записаться снова, когда есть место.
	Player(c.K, "Вера Верная").decline:Click()
	w:Run(5)
	T.eq(R.Size(id), 1)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "declined")
	T.eq(c.V:Saw(L.RAIDS_DECLINED:format("Карл Великий", "Огненные Недра")), 1)
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	c.V.ns.UI.Toggle("groups")
	local row = RaidRow(c.V, c.K)
	T.eq(row.button:GetText(), L.GROUPS_APPLY, "записаться снова")
	T.ok(row.detail:GetText():find(L.RAIDS_YOU_DECLINED, 1, true))
	row.button:Click()
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "pending")
	-- Закрыть запись: снимается, и снова в этот рейд она не запишется.
	Player(c.K, "Вера Верная").ban:Click()
	w:Run(5)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "banned")
	T.eq(c.V:Saw(L.RAIDS_BANNED:format("Карл Великий", "Огненные Недра")), 1)
	ok, why = c.V.ns.Raids.SignUp(key)
	T.no(ok)
	T.eq(why, "banned")
	T.no(c.V.ns.Raids.Leave(key), "выписаться нечего")
	row = RaidRow(c.V, c.K)
	T.no(row.button:IsShown())
	T.ok(row.status:GetText():find(L.RAIDS_YOU_BANNED, 1, true))
	-- Даже если Вера забыла запрет у себя (другой компьютер), автор отвечает тем же.
	c.V.ns.char.raids.signed[key] = nil
	T.ok(c.V.ns.Raids.SignUp(key))
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "banned")
	T.eq(#R.Signups(id), 1, "в списке только Борис")
	-- В панели — раздел «Запись закрыта» с кнопкой «Вернуть».
	T.eq(rp.headers[3].text:GetText(), L.RAIDS_BANNED_HEADER:format(1))
	vera = Player(c.K, "Вера Верная")
	T.eq(vera.it.kind, "banned")
	T.ok(vera.unban:IsShown())
	vera:Click("RightButton")
	T.same(Texts(), { L.RAIDS_MENU_UNBAN, L.MENU_INSPECT, L.MENU_WHISPER }, "у закрытой — вернуть запись")
	Pick(L.RAIDS_MENU_UNBAN):Click()
	w:Run(5)
	T.eq(#R.Banned(id), 0)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "declined", "запись снова открыта")
	T.eq(c.V:Saw(L.RAIDS_UNBANNED:format("Карл Великий", "Огненные Недра")), 1)
	T.ok(c.V.ns.Raids.SignUp(key))
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "pending")
	-- Отмена рейда снимает записи.
	rp.view.cancel:Click()
	rp.view.cancel:Click()
	w:Run(15)
	T.no(c.B.ns.char.raids.signed[key])
	T.eq(c.B:Saw(L.RAIDS_CANCELLED:format("Огненные Недра")), 1)
	T.eq(c.V:Saw(L.RAIDS_CANCELLED:format("Огненные Недра")), 1)
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids signup: записи переживают /reload, «Позвать всех» зовёт принятых", function()
	local w, c = Build()
	local L = c.K.ns.L
	local _, id = c.K.ns.Raids.Plan(Spec(c.K))
	w:Run(30)
	for _, cl in ipairs({ c.A, c.V, c.B }) do
		cl.ns.Groups.SetRole("t", true)
		T.ok(cl.ns.Raids.SignUp(Seen(cl, c.K).key))
	end
	w:Run(10)
	T.ok(c.K.ns.Raids.Accept(id, Key(c.A)))
	T.ok(c.K.ns.Raids.Accept(id, Key(c.V)))
	w:Run(5)
	local K = w:Reload(c.K)
	local V = w:Reload(c.V)
	T.eq(#K.ns.Raids.Signups(id, "accepted"), 2, "у автора")
	T.eq(#K.ns.Raids.Signups(id, "pending"), 1)
	T.eq(K.ns.Raids.Waiting(), 1)
	T.eq(V.ns.Raids.MySignup(Seen(V, K)).state, "signed", "у записавшегося")
	w:Run(K.ns.Config.RAIDS_LOGIN_DELAY + 30)
	T.eq(V.ns.Raids.MySignup(Seen(V, K)).state, "signed", "повтор рейда записи не трогает")
	T.same(Seen(c.B, K).roles, { t = 0, h = 8, d = 25 }, "двое танков приняты")
	local presence = {}
	for _, s in ipairs(K.ns.Raids.Signups(id, "accepted")) do presence[s.name] = s.presence or "?" end
	T.same(presence, { ["Арагорн Светлый"] = "online", ["Вера Верная"] = "?" })
	K.ns.UI.Toggle("groups")
	K.ns.GroupsPane.frames.idle.raid:Click()
	local rp = K.ns.RaidsPane.frames
	T.eq(rp.headers[2].text:GetText(), L.RAIDS_ROSTER_HEADER:format(3, 40))
	T.ok(Player(K, "Арагорн Светлый").info:GetText():find(L.RAIDS_PAST_ONLINE, 1, true))
	-- Зовут только принятых: Борис ждёт решения.
	local before = #K.partyInvites
	K:Hardware(function() rp.headers[2].call:Click() end)
	T.eq(#K.partyInvites - before, 2)
	T.eq(K:Saw(L.RAIDS_CALLED:format(2)), 1)
	-- В группе — отметка, второй раз их не зовут.
	K.party = { c.A, V }
	T.eq(K.ns.Raids.CallSignups(id), 0)
	for _, cl in ipairs({ K, V, c.A }) do NoErrors(cl, cl:Name()) end
end)

T.test("raids signup: решение, принятое без игрока, он узнаёт после входа", function()
	local w, c = Build()
	local L = c.K.ns.L
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K))
	w:Run(30)
	local key = Seen(c.V, c.K).key
	for _, cl in ipairs({ c.V, c.B }) do
		cl.ns.Groups.SetRole("h", true)
		T.ok(cl.ns.Raids.SignUp(key))
	end
	w:Run(10)
	T.eq(R.Waiting(), 2)
	-- Оба вышли, автор решает без них: ответы сервер не доставит.
	Away(w, c.V)
	Away(w, c.B)
	w:Run(5)
	T.ok(R.Accept(id, Key(c.V), "h"))
	T.ok(R.Decline(id, Key(c.B)))
	w:Run(60)
	local V, B = Back(w, c.V), Back(w, c.B)
	T.eq(V.ns.Raids.MySignup(Seen(V, c.K)).state, "pending", "ещё не знает")
	w:Run(V.ns.Config.RAIDS_LOGIN_DELAY + 90)
	local s = V.ns.Raids.MySignup(Seen(V, c.K))
	T.eq(s.state, "signed")
	T.eq(s.as, "h")
	T.eq(V:Saw(L.RAIDS_ACCEPTED:format("Карл Великий", "Огненные Недра", V.ns.Groups.RoleText({ h = 1 }))), 1)
	T.eq(B.ns.Raids.MySignup(Seen(B, c.K)).state, "declined")
	T.eq(B:Saw(L.RAIDS_DECLINED:format("Карл Великий", "Огненные Недра")), 1)
	T.eq(#R.Signups(id), 1, "сверка отклонённого не записывает заново")
	T.eq(c.K:Saw(L.RAIDS_SIGNUP:format("Огненные Недра", "Борис Быстрый", c.K.ns.Groups.RoleText({ h = 1 }))), 1)
	for _, cl in ipairs({ c.K, V, B }) do NoErrors(cl, cl:Name()) end
end)

T.test("raids signup: запись доходит сама, даже если повтор рейда автора пропущен", function()
	local w, c = Build()
	local _, id = c.K.ns.Raids.Plan(Spec(c.K))
	w:Run(30)
	local key = Seen(c.V, c.K).key
	Away(w, c.K)
	w:Run(30)
	c.V.ns.Groups.SetRole("d", true)
	T.ok(c.V.ns.Raids.SignUp(key))
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "queued")
	-- Автор вернулся и повторил рейд, а Вера в это время в подземелье: игра держит шёпот аддонов.
	c.V.lockdown = true
	local K = Back(w, c.K)
	w:Run(K.ns.Config.RAIDS_LOGIN_DELAY + 60)
	T.eq(#K.ns.Raids.Signups(id), 0)
	c.V.lockdown = false
	w:Run(11 * 60)
	T.eq(#K.ns.Raids.Signups(id), 1, "не дожидаясь следующего повтора рейда")
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, K)).state, "pending")
	for _, cl in ipairs({ K, c.V }) do NoErrors(cl, cl:Name()) end
end)

T.test("raids signup: автор меняет роль принятого на любую, игрок узнаёт, повтор записи её не сбрасывает", function()
	local w, c = Build()
	local L, C = c.K.ns.L, c.K.ns.Config
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K, { cap = 10, need = { t = 2, h = 2, d = 5 } }))
	w:Run(30)
	local key = Seen(c.V, c.K).key
	c.V.ns.Groups.SetRole("d", true)
	T.ok(c.V.ns.Raids.SignUp(key))
	w:Run(10)
	local ok, why = R.SetRole(id, Key(c.V), "h")
	T.no(ok, "ещё не принята")
	T.eq(why, "gone")
	T.ok(R.Accept(id, Key(c.V)))
	w:Run(5)
	T.same(R.Left(id), { t = 2, h = 2, d = 4 })
	-- В строке принятой — значок её роли, щелчок открывает меню остальных ролей.
	c.K.ns.UI.Toggle("groups")
	c.K.ns.GroupsPane.frames.idle.raid:Click()
	local vera = Player(c.K, "Вера Верная")
	T.ok(vera.role:IsShown())
	T.ok(Tip(c.K, vera.role):find(L.RAIDS_ROLE_SET, 1, true))
	vera.role:Click()
	local menu = c.K.ns.GroupsPane.Menu()
	T.ok(menu:IsShown())
	local texts = {}
	for _, b in ipairs(menu.items) do
		if b:IsShown() then texts[#texts + 1] = b.text:GetText() end
	end
	T.same(texts, { L.RAIDS_ROLE_UNMARKED:format(L.GROUPS_ROLE_T_CAP), L.RAIDS_ROLE_UNMARKED:format(L.GROUPS_ROLE_H_CAP) })
	menu.items[2]:Click()
	w:Run(5)
	T.same(R.Left(id), { t = 2, h = 1, d = 5 }, "лекарей нужно меньше, бойцов снова пять")
	T.eq(R.Size(id), 2)
	local s = c.V.ns.Raids.MySignup(Seen(c.V, c.K))
	T.eq(s.state, "signed")
	T.eq(s.as, "h")
	T.eq(c.V:Saw(L.RAIDS_ROLE_CHANGED:format("Карл Великий", "Огненные Недра", c.V.ns.Groups.RoleText({ h = 1 }))), 1)
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	T.same(Seen(c.B, c.K).roles, { t = 2, h = 1, d = 5 }, "у остальных — правкой рейда")
	-- Вера перезашла и сверяется: роль, которую она не отмечала, остаётся.
	local V = w:Reload(c.V)
	w:Run(C.RAIDS_LOGIN_DELAY + 40)
	T.eq(#R.Signups(id, "accepted"), 1)
	T.eq(V.ns.Raids.MySignup(Seen(V, c.K)).as, "h")
	T.eq(V:Saw(L.RAIDS_ROLE_CHANGED:format("Карл Великий", "Огненные Недра", V.ns.Groups.RoleText({ h = 1 }))), 0, "повторно не пишем")
	V.ns.UI.Toggle("groups")
	local tip = Tip(V, RaidRow(V, c.K))
	T.no(tip:find("RAIDS_TIP", 1, true), "ключа строки в подсказке нет")
	T.ok(tip:find(L.RAIDS_TIP_HEARD:format(L.AGO_NOW), 1, true))
	RaidRow(V, c.K):Click()
	T.eq(V.ns.RaidsPane.frames.card.heard:GetText(), L.RAIDS_TIP_HEARD:format(L.AGO_NOW))
	-- Выписалась: места за ней больше нет.
	T.ok(V.ns.Raids.Leave(key))
	w:Run(10)
	T.eq(#R.Signups(id), 0)
	for _, cl in ipairs({ c.K, V, c.B }) do NoErrors(cl, cl:Name()) end
end)

T.test("raids signup: «Обновить» сверяет записи и рассылает давно ушедший рейд, сверка не частит", function()
	local w, c = Build()
	local C = c.K.ns.Config
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K))
	w:Run(30)
	local key = Seen(c.V, c.K).key
	c.V.ns.Groups.SetRole("d", true)
	T.ok(c.V.ns.Raids.SignUp(key))
	w:Run(10)
	local function Sent(from, kind, since)
		local n = 0
		for _, m in ipairs(w.log) do
			if m.t >= since and m.from == from:Name() and m.dist == "WHISPER" and m.msg:sub(1, 3) == kind .. "~" then n = n + 1 end
		end
		return n
	end
	local from = w.now
	w:Run(60 * 60)
	local asks = Sent(c.V, "GB", from)
	T.ok(asks >= 5 and asks <= 9, "ждущая сверяется раз в десять минут: " .. asks)
	T.eq(#R.Signups(id), 1)
	-- Решение не дошло: ответ снят из очереди автора.
	local send = c.K.ns.Comm.Send
	c.K.ns.Comm.Send = function(dist, msg, opts)
		if msg:sub(1, 3) == "GD~" then return false end
		return send(dist, msg, opts)
	end
	T.ok(R.Accept(id, Key(c.V)))
	c.K.ns.Comm.Send = send
	w:Run(3)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "pending")
	w:Run(C.RAIDS_SIGN_GAP)
	T.ok(c.V.ns.Refresh.Run())
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "signed", "«Обновить» у игрока узнаёт решение")
	from = w.now
	w:Run(60 * 60)
	asks = Sent(c.V, "GB", from)
	T.ok(asks >= 1 and asks <= 3, "принятая сверяется реже: " .. asks)
	-- «Обновить» у автора рассылает рейд заново, если он ушёл давно.
	local own = Mine(c.K)
	w:Run(math.max(0, C.RAIDS_REFRESH_GAP + 1 - (c.K.ns.ServerTime() - own.sentAt)))
	local sentAt = own.sentAt
	T.ok(c.K.ns.Refresh.Run())
	w:Run(10)
	T.ok(own.sentAt > sentAt, "рейд ушёл заново")
	sentAt = own.sentAt
	w:Run(C.REFRESH_GAP + 5)
	T.ok(c.K.ns.Refresh.Run())
	w:Run(10)
	T.eq(own.sentAt, sentAt, "второй раз подряд — нет")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids codec: флаг «состав видят принятые», просьба состава и страницы", function()
	local Codec = codec()
	-- Флаг — после сохранения; без него пакет прежний.
	for _, lock in ipairs({ false, { instance = 409, id = 123456, progress = 3, total = 10 } }) do
		local r = raid()
		r.lock = lock or nil
		local plain = Codec.EncodeRaid(r)
		r.open = true
		local open = Codec.EncodeRaid(r)
		T.eq(Codec.DecodeRaid(plain).open, nil)
		T.eq(plain:find("~L", 1, true), nil)
		local got = Codec.DecodeRaid(open)
		T.eq(got.open, true)
		T.eq(got.note, r.note)
		T.eq(got.lock and got.lock.id, lock and lock.id or nil)
		T.eq(Codec.DecodeRaid(open .. "X~9").open, true, "новые флаги и поля не мешают")
		r.title, r.note = ("Щ"):rep(32), ("Ж"):rep(50)
		local long = Codec.EncodeRaid(r)
		T.ok(#long <= 255, #long)
		T.eq(Codec.DecodeRaid(long).open, true, "примечание укорочено, флаг цел")
	end
	-- Просьба.
	local id, hash = Codec.DecodeRaidListQuery(Codec.EncodeRaidListQuery(1794412800))
	T.eq(id, 1794412800)
	T.eq(hash, "0")
	T.eq(select(2, Codec.DecodeRaidListQuery(Codec.EncodeRaidListQuery(1794412800, "1a2b"))), "1a2b")
	T.no(Codec.DecodeRaidListQuery("GL~x~0"))
	-- Полный рейд с длинными именами — несколько страниц, все читаются обратно.
	local people = {}
	for i = 1, 39 do
		people[i] = { name = ("Александрина%d Преображенская"):format(i), class = i % 2 == 0 and "MAGE" or nil, as = i < 3 and "t" or "d" }
	end
	local pages, full = Codec.EncodeRaidList(1794412800, people)
	T.ok(#pages > 1 and #pages <= Codec.RAID_LIST_MAX_PAGES, #pages)
	local n = 0
	for i, page in ipairs(pages) do
		T.ok(#page <= Codec.RAID_LIST_PAGE)
		local p = Codec.DecodeRaidList(page)
		T.eq(p.id, 1794412800)
		T.eq(p.hash, full)
		T.eq(p.i, i)
		T.eq(p.n, #pages)
		for _, m in ipairs(p.people) do
			n = n + 1
			T.same(m, people[n])
		end
	end
	T.eq(n, 39)
	people[1].as = "h"
	T.ok(select(2, Codec.EncodeRaidList(1794412800, people)) ~= full, "сменилась роль — другой hash")
	local same = Codec.DecodeRaidList(Codec.EncodeRaidListSame(1794412800, full))
	T.eq(same.n, 0)
	T.eq(same.hash, full)
	local none = Codec.EncodeRaidList(1794412800, {})
	T.eq(#none, 1)
	T.same(Codec.DecodeRaidList(none[1]).people, {})
	T.no(Codec.DecodeRaidList("GP~1794412800~1~2~1~Вера:DR:h"), "страница за концом")
	T.no(Codec.DecodeRaidList("GP~1794412800~1~1~1~Вера:DR:x"), "неизвестная роль")
end)

T.test("raids list: состав видят только принятые, если автор его открыл", function()
	local w, c = Build()
	local L, C = c.K.ns.L, c.K.ns.Config
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K))
	w:Run(30)
	local key = Seen(c.V, c.K).key
	T.eq(Seen(c.V, c.K).open, nil, "по умолчанию закрыт")
	for _, cl in ipairs({ c.V, c.B, c.R }) do
		cl.ns.Groups.SetRole("h", true)
		T.ok(cl.ns.Raids.SignUp(key))
	end
	w:Run(10)
	T.ok(R.Accept(id, Key(c.V), "h"))
	T.ok(R.Accept(id, Key(c.R), "h"))
	w:Run(30)
	-- Игроки: сколько пакетов вида kind ушло от from после since и кому.
	local function Sent(from, kind, since)
		local n, to = 0, {}
		for _, m in ipairs(w.log) do
			if m.t >= since and m.from == from:Name() and m.msg:sub(1, 3) == kind .. "~" then
				T.eq(m.dist, "WHISPER", kind .. " — только шёпотом")
				n = n + 1
				to[c.K.ns.Util.Key(m.target)] = true
			end
		end
		return n, to
	end
	local function Card(cl)
		cl.ns.UI.Toggle("groups")
		RaidRow(cl, c.K):Click()
		return cl.ns.RaidsPane.frames.card
	end
	local function Names(cl)
		local out = {}
		for _, r in ipairs(cl.ns.RaidsPane.frames.list) do
			if r:IsShown() then out[#out + 1] = r.it.who end
		end
		return out
	end
	local cards = { V = Card(c.V), B = Card(c.B) }
	w:Run(40)
	T.eq(c.V.ns.Raids.Roster(key), nil, "закрыт: принятой не виден")
	T.no(cards.V.listHeader:IsShown())
	T.no(cards.V.open:IsShown())
	T.eq(Sent(c.V, "GL", 0), 0, "и не спрашивается")

	-- Автор открывает состав галочкой в форме.
	c.K.ns.UI.Toggle("groups")
	c.K.ns.GroupsPane.frames.idle.raid:Click()
	local rp = c.K.ns.RaidsPane.frames
	T.ok(Tip(c.K, rp.headers[2]):find(L.RAIDS_ROSTER_TIP_CLOSED, 1, true))
	rp.view.edit:Click()
	T.no(rp.form.open:GetChecked())
	rp.form.open:SetChecked(true)
	rp.form.submit:Click()
	T.eq(Mine(c.K).open, true)
	T.ok(Tip(c.K, rp.headers[2]):find(L.RAIDS_ROSTER_TIP_OPEN, 1, true))
	rp.view.edit:Click()
	T.ok(rp.form.open:GetChecked(), "правка помнит галочку")
	rp.form.cancel:Click()
	w:Run(C.RAIDS_UPDATE_GAP + 40)
	T.eq(Seen(c.V, c.K).open, true)
	T.same(Names(c.V), { "Карл Великий", "Вера Верная", "Рядовой Простой" })
	T.eq(cards.V.listHeader:GetText(), L.RAIDS_ROSTER_HEADER:format(3, 40))
	T.no(cards.V.open:IsShown())
	local row = c.V.ns.RaidsPane.frames.list
	T.no(row[1].icon:IsShown(), "роли автора не знаем")
	T.ok(row[2].icon:IsShown())
	T.ok(row[2].name:GetText():find(L.RAIDS_LIST_YOU, 1, true))
	T.ok(Tip(c.V, row[3]):find("Рядовой", 1, true))
	-- Ждущий решения знает, что состав виден принятым, но сам его не видит и ответа не получает.
	T.eq(c.B.ns.Raids.Roster(key), nil)
	T.eq(cards.B.open:GetText(), L.RAIDS_LIST_NOTE)
	T.same(Names(c.B), {})
	local from = w.now
	T.ok(c.B.ns.Comm.Send("WHISPER", c.B.ns.Codec.EncodeRaidListQuery(id), { target = c.K:Name() }))
	w:Run(15)
	local _, to = Sent(c.K, "GP", 0)
	T.same(to, { [Key(c.V)] = true }, "состав ушёл только принятой, смотревшей рейд")
	T.eq((Sent(c.K, "GP", from)), 0)

	-- Приняли ждущего: состав обновился у обоих.
	T.ok(R.Accept(id, Key(c.B), "h"))
	w:Run(C.RAIDS_UPDATE_GAP + 40)
	T.same(Names(c.V), { "Карл Великий", "Борис Быстрый", "Вера Верная", "Рядовой Простой" })
	T.same(Names(c.B), Names(c.V))
	-- Состав не менялся: просьба раз в RAIDS_LIST_REFRESH и короткий ответ.
	from = w.now
	c.V.ns.UI.Toggle() -- закрыла окно
	for _ = 1, 20 do
		c.B.ns.GroupsPane.Render()
		w:Run(30)
	end
	T.eq((Sent(c.V, "GL", from)), 0, "вкладка закрыта — просьб нет")
	local asks = Sent(c.B, "GL", from)
	T.ok(asks >= 3 and asks <= 6, "просьб за десять минут: " .. asks)
	for _, m in ipairs(w.log) do
		if m.t >= from and m.msg:sub(1, 3) == "GP~" then T.ok(m.msg:find("~0~0~$"), m.msg) end
	end

	-- Убранный из состава больше его не видит.
	T.ok(R.Decline(id, Key(c.B)))
	w:Run(5)
	T.eq(c.B.ns.Raids.Roster(key), nil)
	T.eq(c.B.ns.char.raids.signed[key].list, nil, "и у себя не хранит")
	T.same(Names(c.B), {})
	T.no(cards.B.list:IsShown())

	-- После /reload состав на месте, автор вышел — виден прежний.
	local V = w:Reload(c.V)
	Away(w, c.K)
	w:Run(C.RAIDS_LOGIN_DELAY + 10)
	V.ns.UI.Toggle("groups")
	RaidRow(V, c.K):Click()
	w:Run(C.RAIDS_LIST_WAIT + 10)
	V.ns.GroupsPane.Render()
	T.eq(#V.ns.Raids.Roster(key).people, 3)
	T.ok(V.ns.RaidsPane.frames.card.listStatus:GetText():find(L.RAIDS_LIST_OFFLINE, 1, true))
	local K = Back(w, c.K)
	w:Run(C.RAIDS_LOGIN_DELAY + 120)
	V.ns.GroupsPane.Render()
	w:Run(20)
	T.eq(#V.ns.Raids.Roster(key).people, 2, "автор вернулся — состав свежий")

	-- Автор закрыл состав: у принятых он пропал.
	T.ok(K.ns.Raids.Plan(Spec(K, { id = id, start = Mine(K).start })))
	w:Run(C.RAIDS_UPDATE_GAP + 40)
	T.eq(V.ns.Raids.Roster(key), nil)
	T.eq(V.ns.char.raids.signed[key].list, nil)
	T.no(V.ns.RaidsPane.frames.card.listHeader:IsShown())
	for _, cl in ipairs({ K, V, c.B, c.R, c.A }) do NoErrors(cl, cl:Name()) end
end)

T.test("raids list: большой состав приходит страницами, молчание автора видно и переспрашивается", function()
	local w, c = Build()
	local L, C = c.K.ns.L, c.K.ns.Config
	local R = c.K.ns.Raids
	local _, id = R.Plan(Spec(c.K, { open = true }))
	w:Run(30)
	local key = Seen(c.V, c.K).key
	T.eq(Seen(c.V, c.K).open, true)
	c.V.ns.Groups.SetRole("h", true)
	T.ok(c.V.ns.Raids.SignUp(key))
	w:Run(10)
	T.ok(R.Accept(id, Key(c.V), "h"))
	local signups = Mine(c.K).signups
	for i = 1, 38 do
		local name = ("Александрина%d Преображенская"):format(i)
		signups[#signups + 1] = {
			key = c.K.ns.Util.Key(name), name = name, class = "MAGE", level = 60, roles = { t = 0, h = 0, d = 1 }, at = w.now,
			state = "accepted", as = "d", guild = "Чиллзон",
		}
	end
	w:Run(5)
	-- Ответы автора теряются.
	local send = c.K.ns.Comm.Send
	c.K.ns.Comm.Send = function(dist, msg, opts)
		if msg:sub(1, 3) == "GP~" then return true end
		return send(dist, msg, opts)
	end
	c.V.ns.UI.Toggle("groups")
	RaidRow(c.V, c.K):Click()
	local card = c.V.ns.RaidsPane.frames.card
	T.eq(card.listStatus:GetText(), L.RAIDS_LIST_WAIT)
	T.no(card.list:IsShown())
	w:Run(C.RAIDS_LIST_WAIT + 5)
	T.eq(card.listStatus:GetText(), L.RAIDS_LIST_SILENT)
	c.K.ns.Comm.Send = send
	c.K = w:Reload(c.K) -- недоставленная отдача забыта
	w:Run(C.RAIDS_LIST_RETRY)
	c.V.ns.GroupsPane.Render()
	w:Run(30)
	T.eq(#c.V.ns.Raids.Roster(key).people, 39)
	T.ok(card.list:IsShown())
	T.eq(card.listHeader:GetText(), L.RAIDS_ROSTER_HEADER:format(40, 40))
	local shown = 0
	for _, r in ipairs(c.V.ns.RaidsPane.frames.list) do shown = shown + (r:IsShown() and 1 or 0) end
	T.eq(shown, 40)
	for _, cl in ipairs({ c.K, c.V }) do NoErrors(cl, cl:Name()) end
end)
