-- Расписание рейдов: формат G2, право планировать, расписание в своей и чужой гильдии, хранение и
-- ответ на GQ, отмена и срок, сохранения и прошлый состав, вкладка; запись заранее (GB, GC, GD).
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

local function Seen(viewer, author)
	return viewer.ns.Raids.Get(Key(author))
end

local function Spec(c, over)
	local spec = {
		title = "Огненные Недра", start = c.ns.ServerTime() + 2 * 86400, cap = 40, roles = { t = 2, h = 8, d = 25 },
		min = 58, minIlvl = 0, note = "сбор у входа",
	}
	for k, v in pairs(over or {}) do spec[k] = v end
	return spec
end

local function NoErrors(c, label)
	local errors = c.ns.db.errors or {}
	T.eq(#errors, 0, label .. ": " .. tostring(errors[1]))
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
	T.ok(c.K.ns.Raids.Plan(spec))
	w:Run(30)
	for _, viewer in ipairs({ c.A, c.R, c.E, c.V, c.B }) do
		local e = Seen(viewer, c.K)
		T.ok(e, viewer:Name() .. " видит рейд")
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
	T.eq(c.K.ns.Raids.Mine().title, "Огненные Недра")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids: планируют главы, офицеры и связные; подпись рядового не принимается", function()
	local w, c = Build()
	T.ok(c.A.ns.Raids.CanPlan(), "офицер")
	T.ok(c.E.ns.Raids.CanPlan(), "связной")
	T.no(c.R.ns.Raids.CanPlan(), "рядовой")
	local ok, why = c.R.ns.Raids.Plan(Spec(c.R))
	T.no(ok)
	T.eq(why, "rights")
	T.ok(c.E.ns.Raids.Plan(Spec(c.E, { title = "Логово Ониксии", cap = 40 })))
	w:Run(30)
	T.ok(Seen(c.V, c.E), "рейд связного дошёл")
	-- Рядовой подписал рейд в обход проверки: получатели его отбрасывают.
	local msg = c.R.ns.Codec.EncodeRaid({
		mode = "R", id = c.R.ns.ServerTime(), guild = "Чиллзон", class = "MAGE", level = 60, start = c.R.ns.ServerTime() + 3600,
		size = 1, cap = 10, roles = { t = 1, h = 2, d = 7 }, min = 0, title = "Поддельный рейд", note = "",
	})
	c.R.ns.Security.Seal(c.R.ns.Codec.WrapRaid(msg), function(wire)
		c.R.ns.Comm.Send("GUILD", wire, {})
		c.R.ns.Relay.Out("P", wire)
	end)
	w:Run(30)
	for _, viewer in ipairs({ c.A, c.K, c.V, c.B }) do T.no(Seen(viewer, c.R), viewer:Name() .. " не принял") end
	T.ok(c.K.ns.Raids.stats.rights > 0, "отказ посчитан")
end)

T.test("raids: правка, повтор, отмена и срок", function()
	local w, c = Build()
	local C = c.K.ns.Config
	T.ok(c.K.ns.Raids.Plan(Spec(c.K)))
	w:Run(30)
	local first = Seen(c.V, c.K)
	-- Правка уходит не сразу, а не чаще RAIDS_UPDATE_GAP.
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { start = first.start, note = "сбор в Чёрной горе" })))
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	local e = Seen(c.V, c.K)
	T.eq(e.note, "сбор в Чёрной горе")
	T.eq(e.id, first.id, "тот же рейд")
	-- Новый рейд — не чаще RAIDS_PLAN_GAP, но правка своего — когда угодно.
	-- Отмена пропадает сразу у всех.
	T.ok(c.K.ns.Raids.Cancel())
	w:Run(15)
	T.no(Seen(c.V, c.K), "отменён у чужой гильдии")
	T.no(Seen(c.A, c.K), "отменён у своей")
	-- Срок: рейд виден ещё RAIDS_AFTER после начала.
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { start = c.K.ns.ServerTime() + 600 })))
	w:Run(30)
	T.ok(Seen(c.V, c.K))
	w:Run(600 + C.RAIDS_AFTER + 30)
	T.no(Seen(c.V, c.K), "прошёл")
	T.no(c.K.ns.Raids.Mine(), "и у автора")
	-- Время начала проверяется.
	local ok, why = c.K.ns.Raids.Plan(Spec(c.K, { start = c.K.ns.ServerTime() - 3600 }))
	T.no(ok)
	T.eq(why, "start")
	ok, why = c.K.ns.Raids.Plan(Spec(c.K, { start = c.K.ns.ServerTime() + C.RAIDS_AHEAD + 3600 }))
	T.no(ok)
	T.eq(why, "start")
	ok, why = c.K.ns.Raids.Plan(Spec(c.K, { title = "  " }))
	T.no(ok)
	T.eq(why, "title")
end)

T.test("raids: расписание переживает /reload, вошедший получает рейд автора не в игре", function()
	local w, c = Build()
	T.ok(c.A.ns.Raids.Plan(Spec(c.A, { title = "Логово Ониксии" })))
	w:Run(30)
	T.ok(Seen(c.V, c.A))
	-- Перезагрузка: у автора рейд на месте и снова уходит, у получателя он сохранён.
	local A = w:Reload(c.A)
	T.eq(A.ns.Raids.Mine().title, "Логово Ониксии")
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
	T.same(c.K.ns.Raids.Mine().lock, { instance = 409, id = 77001, progress = 3, total = 10 })
	T.eq(c.A.ns.Raids.SaveState(Seen(c.A, c.K)), "in")
	T.eq(c.V.ns.Raids.SaveState(Seen(c.V, c.K)), "other")
	T.no(c.B.ns.Raids.SaveState(Seen(c.B, c.K)), "Борис не сохранён")
	-- Автор убил ещё босса: сохранение уходит правкой.
	c.K.saves[1].progress = 4
	c.K:Fire("UPDATE_INSTANCE_INFO")
	w:Run(c.K.ns.Config.RAIDS_UPDATE_GAP + 10)
	T.eq(Seen(c.V, c.K).lock.progress, 4)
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
	T.ok(c.K.ns.Raids.Plan(Spec(c.K)))
	local list, place = c.K.ns.Raids.PastRoster()
	T.eq(place, "Огненные Недра")
	local names = {}
	for _, m in ipairs(list) do names[#names + 1] = m.name end
	T.same(names, { "Арагорн Светлый", "Вера Верная", "Рядовой Простой" })
	-- Рядовой вышел из игры: по ростеру своей гильдии его не зовут.
	c.R:Logout()
	w:AddOffline("Чиллзон", c.R.first .. " " .. c.R.surname .. "-" .. c.R.realm, 3, 60, "MAGE", 0)
	c.K.ns.Roster.Scan()
	local presence = {}
	for _, m in ipairs(c.K.ns.Raids.PastRoster()) do presence[m.name] = m.presence end
	T.eq(presence["Рядовой Простой"], "offline")
	T.eq(presence["Арагорн Светлый"], "online")
	T.no(presence["Вера Верная"], "о чужой гильдии неизвестно")
	local before = #c.K.partyInvites
	T.eq(c.K.ns.Raids.CallRoster(), 2)
	T.eq(#c.K.partyInvites - before, 2)
	T.eq(c.K.partyInvites[before + 1], "Арагорн Светлый")
	T.eq(c.K.partyInvites[before + 2], "Вера Верная")
	-- Состав хранится у персонажа.
	local K = w:Reload(c.K)
	T.eq(#K.ns.Raids.PastRoster(), 3)
	NoErrors(K, "Карл")
end)

---------------------------------------------------------------------------
-- Вкладка
---------------------------------------------------------------------------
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

-- Строка рейда автора на доске.
local function RaidRow(viewer, author)
	for _, r in ipairs(viewer.ns.GroupsPane.frames.rows) do
		if r:IsShown() and r.it and r.it.raid and r.it.key == Key(author) then return r end
	end
end

local function Header(viewer, text)
	for _, r in ipairs(viewer.ns.GroupsPane.frames.rows) do
		if r:IsShown() and r.header:GetText() == text then return r end
	end
end

T.test("raids pane: офицер планирует рейд из формы, рядовой кнопки не видит, рейд — на доске у всех", function()
	local w, c = Build()
	local L = c.K.ns.L
	c.R.ns.UI.Toggle("groups")
	T.no(c.R.ns.GroupsPane.frames.idle.raid:IsShown(), "рядовой рейды не планирует")
	c.K.ns.UI.Toggle("groups")
	local f, rp = c.K.ns.GroupsPane.frames, c.K.ns.RaidsPane.frames
	T.ok(f.idle.raid:IsShown())
	T.eq(f.idle.raid:GetText(), L.RAIDS_PLAN)
	f.idle.raid:Click()
	T.ok(f.raids:IsShown(), "панель рейда на месте правой панели")
	T.no(f.idle:IsShown())
	T.ok(rp.form:IsShown())
	T.eq(rp.form.title:GetText(), L.RAIDS_FORM_NEW)
	-- Подписи дней — день недели и число по часам игрока.
	local t = os.date("*t", c.K.ns.ServerTime() + 2 * 86400)
	T.eq(rp.form.days[3].label:GetText(), L.RAIDS_DAY_CHIP:format(L.RAIDS_WEEKDAY[t.wday], t.day))
	-- Без названия не уходит.
	rp.form.submit:Click()
	T.no(c.K.ns.Raids.Mine())
	T.eq(c.K:Saw(L.RAIDS_WHY_TITLE), 1)
	-- Время с ошибкой.
	rp.form.name:SetText("Логово Ониксии")
	rp.form.hour:SetText("25")
	rp.form.submit:Click()
	T.no(c.K.ns.Raids.Mine())
	T.eq(c.K:Saw(L.RAIDS_WHY_TIME), 1)
	rp.form.days[3]:Click()
	rp.form.hour:SetText("21")
	rp.form.minute:SetText("30")
	rp.form.caps[1]:Click()
	rp.form.steppers[1].minus:Click()
	rp.form.min:SetText("60")
	rp.form.ilvl:SetText("50")
	rp.form.note:SetText("с зельями огня")
	rp.form.submit:Click()
	local mine = c.K.ns.Raids.Mine()
	T.ok(mine, "рейд запланирован")
	T.eq(mine.title, "Логово Ониксии")
	T.eq(mine.cap, 10)
	T.same(mine.roles, { t = 1, h = 8, d = 30 })
	T.eq(mine.min, 60)
	T.eq(mine.minIlvl, 50)
	T.eq(mine.note, "с зельями огня")
	local at = os.date("*t", mine.start)
	T.eq(at.hour, 21)
	T.eq(at.min, 30)
	T.eq(c.K.ns.Views.RaidDay(mine.start), 2)
	-- После формы — свой рейд.
	T.ok(rp.view:IsShown())
	T.no(rp.form:IsShown())
	T.eq(rp.view.name:GetText(), "Логово Ониксии")
	T.eq(rp.view.save:GetText(), L.RAIDS_MY_SAVE_NONE)
	-- Записавшихся и прошлого состава пока нет: разделы пустые, звать некого.
	T.eq(rp.headers[1].text:GetText(), L.RAIDS_SIGNUPS:format(0))
	T.no(rp.headers[1].call:IsShown())
	T.eq(rp.nones[1]:GetText(), L.RAIDS_SIGNUPS_NONE)
	T.eq(rp.nones[2]:GetText(), L.RAIDS_PAST_NONE)
	T.no(rp.headers[2].call:IsShown(), "прошлого состава нет")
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
	-- У чужой гильдии рейд на доске; уровень ниже нужного — оранжевое «с 60 уровня» вместо срока.
	w:Run(30)
	c.V.level = 58
	c.V.ns.UI.Toggle("groups")
	local row = RaidRow(c.V, c.K)
	T.ok(row, "рейд на доске у Веры")
	T.ok(Header(c.V, L.RAIDS_SECTION:format(1)))
	T.ok(row.sub:GetText():find("Логово Ониксии", 1, true))
	T.ok(row.sub:GetText():find(c.V.ns.Views.RaidWhen(mine.start), 1, true))
	T.ok(row.status:GetText():find(L.GROUPS_NEED_LEVEL:format(60), 1, true))
	T.eq(row.detail:GetText(), "1/10")
	local tip = Tip(c.V, row)
	T.ok(tip:find("с зельями огня", 1, true))
	T.ok(tip:find(L.GROUPS_TIP_WHISPER, 1, true))
	-- «Подхожу» скрывает рейд, куда не пускает уровень; «Рейды» оставляет только рейды.
	local fv = c.V.ns.GroupsPane.frames
	fv.only[2]:Click()
	T.no(RaidRow(c.V, c.K), "Подхожу")
	fv.only[2]:Click()
	T.ok(RaidRow(c.V, c.K))
	fv.filters.D:Click()
	T.no(RaidRow(c.V, c.K), "в подземельях расписания нет")
	fv.filters.R:Click()
	T.ok(RaidRow(c.V, c.K))
	-- Отмена — вторым нажатием.
	rp.view.cancel:Click()
	T.ok(c.K.ns.Raids.Mine(), "первое нажатие только спрашивает")
	T.eq(rp.view.cancel:GetText(), L.RAIDS_CANCEL_SURE)
	rp.view.cancel:Click()
	T.no(c.K.ns.Raids.Mine())
	T.no(f.raids:IsShown())
	w:Run(15)
	T.no(RaidRow(c.V, c.K), "отменён у Веры")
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
	T.ok(rp.headers[2].text:GetText():find("Огненные Недра (2)", 1, true))
	T.ok(rp.members[1]:IsShown())
	T.ok(rp.members[1].name:GetText():find("Арагорн Светлый", 1, true))
	T.eq(rp.members[1].right:GetText(), L.RAIDS_PAST_ONLINE)
	T.eq(rp.members[2].right:GetText(), "", "о чужой гильдии неизвестно")
	T.no(rp.members[1].strike:IsShown(), "прошлый состав не вычёркивают")
	T.ok(rp.headers[2].call:IsShown())
	local before = #c.K.partyInvites
	c.K:Hardware(function() rp.headers[2].call:Click() end)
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
	local start = c.K.ns.Raids.Mine().start
	rp.view.edit:Click()
	T.ok(rp.form:IsShown())
	T.eq(rp.form.title:GetText(), L.RAIDS_FORM_EDIT)
	T.eq(rp.form.name:GetText(), "Огненные Недра")
	rp.form.note:SetText("второй заход")
	rp.form.submit:Click()
	T.eq(c.K.ns.Raids.Mine().note, "второй заход")
	-- Время в форме — до минуты: секунды сбора отбрасываются, день и час те же.
	T.eq(c.K.ns.Raids.Mine().start, start - start % 60)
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
	for _, answer in ipairs({ "A", "D", "F" }) do
		local id, got = Codec.DecodeRaidReply(Codec.EncodeRaidReply(1794412800, answer))
		T.eq(id, 1794412800)
		T.eq(got, answer)
	end
	T.no(Codec.DecodeRaidReply("GD~1794412800~X"), "неизвестный ответ")
end)

T.test("raids signup: запись с доски, ответ автора, места у всех и выписка", function()
	local w, c = Build()
	local L, C = c.K.ns.L, c.K.ns.Config
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { cap = 10 })))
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
	RaidRow(c.V, c.K).button:Click()
	w:Run(10)
	local list = c.K.ns.Raids.Signups()
	T.eq(#list, 1)
	T.eq(list[1].name, "Вера Верная")
	T.eq(list[1].guild, "Чиллзон Север", "гильдия — из сертификата")
	T.eq(list[1].class, "DRUID")
	T.same(list[1].roles, { t = 0, h = 1, d = 0 })
	T.eq(c.K:Saw(L.RAIDS_SIGNUP:format("Огненные Недра", "Вера Верная", c.K.ns.Groups.RoleText({ t = 0, h = 1, d = 0 }))), 1)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "signed")
	T.eq(c.V:Saw(L.RAIDS_SIGNED:format("Карл Великий", "Огненные Недра")), 1)
	row = RaidRow(c.V, c.K)
	T.eq(row.button:GetText(), L.GROUPS_LEAVE)
	T.ok(row.detail:GetText():find(L.GROUPS_YOU_SIGNED, 1, true))
	local ok, why = c.V.ns.Raids.SignUp(Key(c.K))
	T.no(ok)
	T.eq(why, "already")
	-- Место занято у всех: правка рейда уходит не чаще RAIDS_UPDATE_GAP.
	T.eq(c.K.ns.Raids.Size(), 2)
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	T.eq(Seen(c.B, c.K).size, 2)
	T.eq(Seen(c.A, c.K).size, 2)
	-- Выписка: автору уходит GC, запись снята у обоих.
	RaidRow(c.V, c.K).button:Click()
	w:Run(10)
	T.eq(#c.K.ns.Raids.Signups(), 0)
	T.eq(c.K:Saw(L.RAIDS_LEFT:format("Вера Верная", "Огненные Недра")), 1)
	T.no(c.V.ns.Raids.MySignup(Seen(c.V, c.K)))
	T.eq(RaidRow(c.V, c.K).button:GetText(), L.GROUPS_APPLY)
	w:Run(C.RAIDS_SIGN_LOST + 10)
	T.no(c.V.ns.char.raids.signed[Key(c.K)], "сервер не сказал, что автора нет: выписка дошла")
	T.eq(Seen(c.B, c.K).size, 1)
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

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

T.test("raids signup: автор не в игре — запись ждёт его повтора", function()
	local w, c = Build()
	local L = c.K.ns.L
	T.ok(c.K.ns.Raids.Plan(Spec(c.K)))
	w:Run(30)
	Away(w, c.K)
	w:Run(30)
	-- Вера в другой гильдии и не знает, в игре ли автор: шёпот уходит, сервер отвечает «нет в
	-- игре», запись ждёт.
	c.V.ns.Groups.SetRole("d", true)
	T.ok(c.V.ns.Raids.SignUp(Key(c.K)))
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
	T.ok(c.R.ns.Raids.SignUp(Key(c.K)))
	T.eq(c.R.ns.Raids.MySignup(Seen(c.R, c.K)).state, "queued")
	T.eq(c.R.ns.Comm.stats.sent, sent, "шёпота нет")
	-- Автор вернулся и повторил рейд: обе записи доходят.
	local K = Back(w, c.K)
	w:Run(K.ns.Config.RAIDS_LOGIN_DELAY + 30)
	local names = {}
	for _, s in ipairs(K.ns.Raids.Signups()) do names[#names + 1] = s.name end
	table.sort(names)
	T.same(names, { "Вера Верная", "Рядовой Простой" })
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, K)).state, "signed")
	T.eq(c.R.ns.Raids.MySignup(Seen(c.R, K)).state, "signed")
	-- Выписка, пока автора нет: тоже ждёт его.
	Away(w, K)
	w:Run(30)
	T.ok(c.V.ns.Raids.Leave(Key(K)))
	T.no(c.V.ns.Raids.MySignup(Seen(c.V, K)), "у себя выписан сразу")
	w:Run(10)
	T.eq(c.V.ns.char.raids.signed[Key(K)].state, "leaving", "автор ещё не знает")
	K = Back(w, K)
	w:Run(K.ns.Config.RAIDS_LOGIN_DELAY + K.ns.Config.RAIDS_SIGN_LOST + 30)
	T.eq(#K.ns.Raids.Signups(), 1)
	T.eq(K.ns.Raids.Signups()[1].name, "Рядовой Простой")
	T.no(c.V.ns.char.raids.signed[Key(K)])
	for _, cl in ipairs({ K, c.V, c.R }) do NoErrors(cl, cl:Name()) end
end)

T.test("raids signup: мест нет, вычеркнуть и отмена рейда", function()
	local w, c = Build()
	local L, C = c.K.ns.L, c.K.ns.Config
	T.ok(c.K.ns.Raids.Plan(Spec(c.K, { cap = 2 })))
	w:Run(30)
	for _, cl in ipairs({ c.V, c.B, c.A }) do cl.ns.Groups.SetRole("d", true) end
	-- Вера и Борис записываются разом на последнее место: Вера первой, Борису — «мест нет».
	T.ok(c.V.ns.Raids.SignUp(Key(c.K)))
	T.ok(c.B.ns.Raids.SignUp(Key(c.K)))
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "signed")
	T.eq(c.B.ns.Raids.MySignup(Seen(c.B, c.K)).state, "full")
	T.eq(c.B:Saw(L.RAIDS_FULL:format("Огненные Недра")), 1)
	T.eq(#c.K.ns.Raids.Signups(), 1)
	-- Правка рейда дошла: записаться нельзя уже у себя.
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	local ok, why = c.A.ns.Raids.SignUp(Key(c.K))
	T.no(ok)
	T.eq(why, "noroom")
	-- Карл вычёркивает Веру из «Моего рейда».
	c.K.ns.UI.Toggle("groups")
	c.K.ns.GroupsPane.frames.idle.raid:Click()
	local rp = c.K.ns.RaidsPane.frames
	T.eq(rp.headers[1].text:GetText(), L.RAIDS_SIGNUPS:format(1))
	T.ok(rp.headers[1].call:IsShown())
	T.eq(rp.headers[1].call:GetText(), L.RAIDS_CALL_SIGNUPS)
	T.ok(rp.members[1].name:GetText():find("Вера Верная", 1, true))
	T.ok(rp.members[1].strike:IsShown())
	rp.members[1].strike:Click()
	w:Run(10)
	T.eq(#c.K.ns.Raids.Signups(), 0)
	T.eq(rp.headers[1].text:GetText(), L.RAIDS_SIGNUPS:format(0))
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "declined")
	T.eq(c.V:Saw(L.RAIDS_STRUCK:format("Карл Великий", "Огненные Недра")), 1)
	ok, why = c.V.ns.Raids.SignUp(Key(c.K))
	T.no(ok)
	T.eq(why, "declined")
	c.V.ns.UI.Toggle("groups")
	T.ok(RaidRow(c.V, c.K).status:GetText():find(L.RAIDS_YOU_STRUCK, 1, true))
	-- Место освободилось. Вера сняла отметку у себя, но автор помнит: снова «вычеркнуты».
	w:Run(C.RAIDS_UPDATE_GAP + 10)
	T.eq(Seen(c.V, c.K).size, 1)
	T.ok(c.V.ns.Raids.Leave(Key(c.K)))
	T.ok(c.V.ns.Raids.SignUp(Key(c.K)))
	w:Run(10)
	T.eq(c.V.ns.Raids.MySignup(Seen(c.V, c.K)).state, "declined")
	-- Борису, которому не хватило места, — снова «Записаться».
	c.B.ns.UI.Toggle("groups")
	local row = RaidRow(c.B, c.K)
	T.eq(row.button:GetText(), L.GROUPS_APPLY)
	row.button:Click()
	w:Run(10)
	T.eq(c.B.ns.Raids.MySignup(Seen(c.B, c.K)).state, "signed")
	-- Отмена рейда снимает запись.
	rp.view.cancel:Click()
	rp.view.cancel:Click()
	w:Run(15)
	T.no(c.B.ns.char.raids.signed[Key(c.K)])
	T.eq(c.B:Saw(L.RAIDS_CANCELLED:format("Огненные Недра")), 1)
	T.eq(c.V:Saw(L.RAIDS_CANCELLED:format("Огненные Недра")), 0, "вычеркнутой отмена не пишется")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("raids signup: записи переживают /reload, «Позвать всех» зовёт записавшихся", function()
	local w, c = Build()
	local L = c.K.ns.L
	T.ok(c.K.ns.Raids.Plan(Spec(c.K)))
	w:Run(30)
	for _, cl in ipairs({ c.A, c.V }) do
		cl.ns.Groups.SetRole("t", true)
		T.ok(cl.ns.Raids.SignUp(Key(c.K)))
	end
	w:Run(10)
	local K = w:Reload(c.K)
	local V = w:Reload(c.V)
	T.eq(#K.ns.Raids.Signups(), 2, "у автора")
	T.eq(V.ns.Raids.MySignup(Seen(V, K)).state, "signed", "у записавшегося")
	w:Run(K.ns.Config.RAIDS_LOGIN_DELAY + 30)
	T.eq(V.ns.Raids.MySignup(Seen(V, K)).state, "signed", "повтор рейда записи не трогает")
	T.eq(#K.ns.Raids.Signups(), 2)
	local presence = {}
	for _, s in ipairs(K.ns.Raids.Signups()) do presence[s.name] = s.presence or "?" end
	T.same(presence, { ["Арагорн Светлый"] = "online", ["Вера Верная"] = "?" })
	K.ns.UI.Toggle("groups")
	K.ns.GroupsPane.frames.idle.raid:Click()
	local rp = K.ns.RaidsPane.frames
	T.eq(rp.headers[1].text:GetText(), L.RAIDS_SIGNUPS:format(2))
	T.eq(rp.members[1].right:GetText(), L.RAIDS_PAST_ONLINE)
	local before = #K.partyInvites
	K:Hardware(function() rp.headers[1].call:Click() end)
	T.eq(#K.partyInvites - before, 2)
	T.eq(K:Saw(L.RAIDS_CALLED:format(2)), 1)
	-- В группе — отметка, второй раз их не зовут.
	K.party = { c.A, V }
	T.eq(K.ns.Raids.CallSignups(), 0)
	for _, cl in ipairs({ K, V, c.A }) do NoErrors(cl, cl:Name()) end
end)
