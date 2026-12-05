-- Осмотр снаряжения: формат EQ и EL, ссылка на армори, просьба шёпотом и ответ, отказы, кукла
-- на месте правой панели «Групп».
local T = ...
local Wow = assert(loadfile(T.ROOT .. "/tests/wow.lua"))(T)

local function codec()
	return T.load({ "Config.lua", "Util.lua", "Codec.lua" }).Codec
end

local function Build()
	math.randomseed(tonumber(os.getenv("CZ_SEED") or "") or 7)
	local w = Wow.World()
	w:Guild("Чиллзон")
	w:Guild("Чиллзон Север")
	w:Guild("Чужаки")
	local c = {}
	c.A = w:Client({ first = "Арагорн", surname = "Светлый", guild = "Чиллзон", rank = 1, class = "WARRIOR", level = 24 })
	c.K = w:Client({ first = "Карл", surname = "Великий", guild = "Чиллзон", rank = 0, class = "PALADIN", level = 60, ilvl = 61,
		gear = { [1] = 12640, [16] = 3104 } })
	c.V = w:Client({ first = "Вера", surname = "Верная", guild = "Чиллзон Север", rank = 0, class = "DRUID", level = 22, ilvl = 52,
		gear = { [1] = 12640, [5] = 2852, [7] = 2854, [15] = 4320, [16] = 3104 }, display = 56, hideCloak = true,
		race = 4, sex = 3 })
	c.B = w:Client({ first = "Борис", surname = "Быстрый", guild = "Чиллзон Север", rank = 1, class = "PRIEST", level = 21 })
	c.X = w:Client({ first = "Хитрый", surname = "Чужак", guild = "Чужаки", rank = 0, class = "ROGUE", level = 30 })
	w:Run(30)
	w:Init(c.A, c.V)
	w:Pair(c.V, c.K)
	w:Run(400)
	return w, c
end

-- Сообщения вида kind в журнале мира начиная с индекса from.
local function Sent(w, kind, from)
	local out = {}
	for i = from or 1, #w.log do
		local e = w.log[i]
		if e.msg:sub(1, 2) == kind or e.msg:find(":" .. kind .. "~", 1, true) then out[#out + 1] = e end
	end
	return out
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

-- Кадры сцены модели: игра зовёт OnUpdate сама, симулятор — нет. Между кадрами идёт время.
local function Frames(w, scene, n, gap)
	for _ = 1, n do
		local fn = scene:GetScript("OnUpdate")
		if not fn then return end
		fn(scene, gap or 0.1)
		w:Run(gap or 0.1)
	end
end

local VERA_URL = "https://worldofwarcraft.blizzard.com/en-gb/forever/eu/armory/character/"
	.. "%D0%B2%D0%B5%D1%80%D0%B0-%D0%B2%D0%B5%D1%80%D0%BD%D0%B0%D1%8F"

---------------------------------------------------------------------------
-- Формат
---------------------------------------------------------------------------
T.test("inspect codec: просьба и ответ читаются обратно", function()
	local Codec = codec()
	T.eq(Codec.EncodeGearQuery("abc_DEF-123"), "EQ~abc_DEF-123")
	T.eq(Codec.DecodeGearQuery("EQ~abc_DEF-123"), "abc_DEF-123")
	T.no(Codec.DecodeGearQuery("EQ~"), "без отпечатка")
	T.no(Codec.DecodeGearQuery("EQ~a~b"), "лишнее поле")
	local msg = Codec.EncodeGear({ class = "DRUID", level = 22, ilvl = 52, items = { [16] = 3104, [1] = 12640, [5] = 2852 } })
	T.eq(msg, "EL~DR~22~52~1:12640,5:2852,16:3104", "ячейки по возрастанию")
	T.same(Codec.DecodeGear(msg), { class = "DRUID", level = 22, ilvl = 52, items = { [1] = 12640, [5] = 2852, [16] = 3104 } })
	-- Неизвестный уровень предметов и пустое снаряжение.
	local bare = Codec.DecodeGear(Codec.EncodeGear({ class = "MAGE", level = 5, items = {} }))
	T.same(bare, { class = "MAGE", level = 5, items = {} })
	-- Облик тела и скрытые шлем и плащ — для модели, хвостом после предметов; неверный облик не пишется.
	msg = Codec.EncodeGear({ class = "DRUID", level = 22, items = { [1] = 12640 }, display = 56 })
	T.eq(msg, "EL~DR~22~0~1:12640~56~")
	T.same(Codec.DecodeGear(msg), { class = "DRUID", level = 22, items = { [1] = 12640 }, display = 56 })
	msg = Codec.EncodeGear({ class = "DRUID", level = 22, items = {}, display = 1564, hideHelm = true, hideCloak = true })
	T.eq(msg, "EL~DR~22~0~~1564~HC")
	T.same(Codec.DecodeGear(msg), { class = "DRUID", level = 22, items = {}, display = 1564, hideHelm = true, hideCloak = true })
	T.same(Codec.DecodeGear("EL~DR~22~0~~49~C"), { class = "DRUID", level = 22, items = {}, display = 49, hideCloak = true })
	T.eq(Codec.EncodeGear({ class = "DRUID", level = 22, items = {}, display = 0, hideHelm = true }), "EL~DR~22~0~", "облик 0")
	T.eq(Codec.EncodeGear({ class = "DRUID", level = 22, items = {}, display = 10000000 }), "EL~DR~22~0~", "облик длиннее семи цифр")
	T.eq(Codec.EncodeGear({ class = "DRUID", level = 22, items = {}, display = 4.5 }), "EL~DR~22~0~", "облик не целый")
	T.same(Codec.DecodeGear("EL~DR~22~0~1:5~0~H"), { class = "DRUID", level = 22, items = { [1] = 5 }, hideHelm = true }, "облик 0")
	T.same(Codec.DecodeGear("EL~DR~22~0~1:5~56~H~новое"), { class = "DRUID", level = 22, items = { [1] = 5 }, display = 56,
		hideHelm = true }, "поля после облика не мешают")
	-- Раса и пол — после облика; без облика он нулевой, пол бывает неизвестен.
	msg = Codec.EncodeGear({ class = "DRUID", level = 22, items = { [1] = 12640 }, display = 56, race = 4, sex = 3 })
	T.eq(msg, "EL~DR~22~0~1:12640~56~~4~3")
	T.same(Codec.DecodeGear(msg), { class = "DRUID", level = 22, items = { [1] = 12640 }, display = 56, race = 4, sex = 3 })
	msg = Codec.EncodeGear({ class = "MAGE", level = 13, items = {}, race = 7, hideCloak = true })
	T.eq(msg, "EL~MA~13~0~~0~C~7~0", "без облика и пола")
	T.same(Codec.DecodeGear(msg), { class = "MAGE", level = 13, items = {}, race = 7, hideCloak = true })
	T.eq(Codec.EncodeGear({ class = "MAGE", level = 13, items = {}, race = 100, sex = 2 }), "EL~MA~13~0~", "раса длиннее двух цифр")
	T.eq(Codec.EncodeGear({ class = "MAGE", level = 13, items = {}, display = 49, sex = 2 }), "EL~MA~13~0~~49~", "пол без расы")
	T.same(Codec.DecodeGear("EL~MA~13~0~~49~~1~5"), { class = "MAGE", level = 13, items = {}, display = 49 }, "неверный пол")
	T.same(Codec.DecodeGear("EL~MA~13~0~~49~~1~2~новое"), { class = "MAGE", level = 13, items = {}, display = 49, race = 1, sex = 2 },
		"поля после пола не мешают")
	-- Неверные ячейки и номера не пишутся.
	T.eq(Codec.EncodeGear({ class = "MAGE", level = 5, items = { [0] = 5, [20] = 7, [3] = 0, [4] = 1.5, [2] = 10000000, [9] = 77 } }),
		"EL~MA~5~0~9:77")
end)

T.test("inspect codec: все 19 ячеек умещаются, испорченное не читается", function()
	local Codec = codec()
	local items = {}
	for slot = 1, Codec.GEAR_SLOTS do items[slot] = 9999990 + (slot % 10) end
	local msg = Codec.EncodeGear({ class = "DEATHKNIGHT", level = 255, ilvl = 999, items = items, display = Codec.GEAR_DISPLAY_MAX,
		hideHelm = true, hideCloak = true, race = Codec.GEAR_RACE_MAX, sex = 3 })
	T.ok(#msg <= 255, "длина " .. #msg)
	T.eq(Codec.DecodeGear(msg).display, Codec.GEAR_DISPLAY_MAX)
	T.eq(Codec.DecodeGear(msg).race, Codec.GEAR_RACE_MAX)
	T.same(Codec.DecodeGear(msg).items, items)
	-- Поля следующих версий после предметов ответ не ломают.
	T.same(Codec.DecodeGear("EL~WA~60~58~1:100~новое поле").items, { [1] = 100 })
	T.no(Codec.DecodeGear("EL~WA~60~58~0:100"), "ячейка 0")
	T.no(Codec.DecodeGear("EL~WA~60~58~20:100"), "ячейка 20")
	T.no(Codec.DecodeGear("EL~WA~60~58~1:100,1:200"), "повтор ячейки")
	T.no(Codec.DecodeGear("EL~WA~60~58~1:abc"), "не номер")
	T.no(Codec.DecodeGear("EL~WA~60~58~1:0"), "номер 0")
	T.no(Codec.DecodeGear("EL~WA~60~58~1:12345678"), "номер длиннее семи цифр")
	T.no(Codec.DecodeGear("EL~WA~60"), "без полей")
	T.no(Codec.DecodeGear("EL~WA~60~58~" .. ("1:1,"):rep(70)), "длиннее 255 байт")
end)

T.test("inspect: ссылка на армори — имя-фамилия строчными в процентной кодировке", function()
	local w = Wow.World()
	w:Guild("Чиллзон")
	local a = w:Client({ first = "Могаю", surname = "Прохожих", guild = "Чиллзон", rank = 0 })
	local I = a.ns.Inspect
	-- Ссылка, которую владелец открыл в игре 2026-12-05.
	T.eq(I.ArmoryUrl("Могаю Прохожих", 3), "https://worldofwarcraft.blizzard.com/en-gb/forever/eu/armory/character/"
		.. "%D0%BC%D0%BE%D0%B3%D0%B0%D1%8E-%D0%BF%D1%80%D0%BE%D1%85%D0%BE%D0%B6%D0%B8%D1%85")
	T.eq(I.ArmoryUrl("Могаю Прохожих"), I.ArmoryUrl("Могаю Прохожих", 3), "регион — у игры")
	T.eq(I.ArmoryUrl("Ёлка Ёжик", 3):match("character/(.*)$"), "%D1%91%D0%BB%D0%BA%D0%B0-%D1%91%D0%B6%D0%B8%D0%BA", "Ё строчная")
	T.eq(I.ArmoryUrl("Arthas Menethil", 1), "https://worldofwarcraft.blizzard.com/en-us/forever/us/armory/character/arthas-menethil")
	T.no(I.ArmoryUrl("Могаю Прохожих", 2), "у региона нет армори Forever")
	T.no(I.ArmoryUrl("", 3), "без имени")
	a.region = 5
	T.no(I.ArmoryUrl("Могаю Прохожих"), "регион игры без армори")
end)

---------------------------------------------------------------------------
-- Просьба и ответ
---------------------------------------------------------------------------
T.test("inspect: снаряжение игрока другой гильдии приходит шёпотом", function()
	local w, c = Build()
	local I = c.A.ns.Inspect
	T.no(I.Get("Вера Верная").state, "не спрашивали")
	local from = #w.log + 1
	T.ok(I.Ask("Вера Верная"))
	T.eq(I.Get("Вера Верная").state, "wait")
	w:Run(5)
	local st = I.Get("Вера Верная")
	T.eq(st.state, "ok")
	T.same(st.gear, { class = "DRUID", level = 22, ilvl = 52,
		items = { [1] = 12640, [5] = 2852, [7] = 2854, [15] = 4320, [16] = 3104 }, display = 56, hideCloak = true,
		race = 4, sex = 3 })
	T.eq(#Sent(w, "EQ", from), 1, "одна просьба")
	T.eq(#Sent(w, "EL", from), 1, "один ответ")
	for _, e in ipairs(Sent(w, "EL", from)) do T.eq(e.dist, "WHISPER") end
	-- Недавно полученное не переспрашивается.
	from = #w.log + 1
	T.ok(I.Ask("Вера Верная"))
	T.eq(I.Get("Вера Верная").state, "ok")
	T.eq(#Sent(w, "EQ", from), 0, "без нового шёпота")
	-- «Спросить снова» — с новым снаряжением.
	c.V.gear = { [1] = 12640 }
	c.V.ilvl = 40
	w:Run(c.A.ns.Config.INSPECT_SERVE_GAP)
	T.ok(I.Ask("Вера Верная", true))
	w:Run(5)
	st = I.Get("Вера Верная")
	T.eq(st.state, "ok")
	T.same(st.gear.items, { [1] = 12640 })
	T.eq(st.gear.ilvl, 40)
	-- Своё — сразу, без шёпота.
	from = #w.log + 1
	st = c.K.ns.Inspect.Get("Карл Великий")
	T.eq(st.state, "self")
	T.same(st.gear, { class = "PALADIN", level = 60, ilvl = 61, items = { [1] = 12640, [16] = 3104 }, display = 49, race = 1, sex = 2 })
	T.ok(c.K.ns.Inspect.Ask("Карл Великий"))
	T.eq(#Sent(w, "EQ", from), 0)
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("inspect: отказы — без сертификата, чужак, молчание, не в игре, ответ без просьбы", function()
	local w, c = Build()
	local L = c.A.ns.L
	-- Чужаку без сертификата просить нечем.
	local ok, why = c.X.ns.Inspect.Ask("Вера Верная")
	T.no(ok)
	T.eq(why, "nocert")
	T.eq(c.X.ns.Inspect.Get("Вера Верная").state, "nocert")
	-- Выдуманный отпечаток: Вера не отвечает.
	local from = #w.log + 1
	c.X.ns.Comm.Send("WHISPER", c.X.ns.Codec.EncodeGearQuery(("a"):rep(16)), { target = "Вера Верная" })
	w:Run(20)
	T.eq(#Sent(w, "EL", from), 0, "чужаку ответа нет")
	-- Прежняя версия просьбы не знает: «не ответил».
	c.B.ns.Comm.On("EQ", function() end)
	T.ok(c.A.ns.Inspect.Ask("Борис Быстрый"))
	w:Run(c.A.ns.Config.INSPECT_WAIT + 3)
	local st = c.A.ns.Inspect.Get("Борис Быстрый")
	T.eq(st.state, "silent")
	T.eq(c.A.ns.Views.InspectStatus(st), L.INSPECT_SILENT)
	-- Игрока нет в игре.
	T.ok(c.A.ns.Inspect.Ask("Нет Никого"))
	w:Run(3)
	st = c.A.ns.Inspect.Get("Нет Никого")
	T.eq(st.state, "offline")
	T.eq(c.A.ns.Views.InspectStatus(st), L.INSPECT_OFFLINE)
	-- Ответ без просьбы не принимается.
	c.B.ns.Comm.Send("WHISPER", "EL~PR~21~99~1:12640", { target = "Карл Великий" })
	w:Run(3)
	T.no(c.K.ns.Inspect.Get("Борис Быстрый").state, "без просьбы ничего нет")
	-- Повтор просьбы, когда прежний ответ есть, а новый не пришёл: прежнее остаётся на кукле.
	T.ok(c.A.ns.Inspect.Ask("Вера Верная"))
	w:Run(5)
	c.V.ns.Comm.On("EQ", function() end)
	T.ok(c.A.ns.Inspect.Ask("Вера Верная", true))
	w:Run(c.A.ns.Config.INSPECT_WAIT + 3)
	st = c.A.ns.Inspect.Get("Вера Верная")
	T.eq(st.state, "silent")
	T.ok(st.gear and st.gear.items[1] == 12640, "прежнее снаряжение")
	T.ok(c.A.ns.Views.InspectStatus(st):find(L.INSPECT_OLD:format(L.AGO_NOW), 1, true), "сказано, что оно прежнее")
	for name, cl in pairs(c) do NoErrors(cl, name) end
end)

T.test("inspect: одному спрашивающему — не чаще раза в INSPECT_SERVE_GAP", function()
	local w, c = Build()
	local from = #w.log + 1
	T.ok(c.A.ns.Inspect.Ask("Вера Верная"))
	w:Run(2)
	T.ok(c.A.ns.Inspect.Ask("Вера Верная", true))
	w:Run(2)
	T.eq(#Sent(w, "EQ", from), 2, "две просьбы")
	T.eq(#Sent(w, "EL", from), 1, "ответ один")
	w:Run(c.A.ns.Config.INSPECT_SERVE_GAP)
	T.ok(c.A.ns.Inspect.Ask("Вера Верная", true))
	w:Run(2)
	T.eq(#Sent(w, "EL", from), 2, "после паузы — снова")
end)

---------------------------------------------------------------------------
-- Кукла
---------------------------------------------------------------------------
T.test("inspect pane: кукла на месте правой панели «Групп»", function()
	local w, c = Build()
	local L = c.K.ns.L
	local G = c.K.ns.Groups
	T.ok(G.Raise({ mode = "G", kind = "R", title = "Огненные Недра", note = "", roles = { t = 1, h = 2, d = 5 }, cap = 10, min = 0 }))
	T.ok(c.V.ns.Groups.Raise({ mode = "P", kind = "R", title = "", roles = { t = 0, h = 1, d = 0 } }))
	w:Run(30)
	c.K.ns.UI.Toggle("groups")
	local f = c.K.ns.GroupsPane.frames
	local p = c.K.ns.InspectPane.frames
	T.ok(f.own:IsShown(), "справа — своё объявление")
	-- Щелчок по строке Веры на доске; Shift+щелчок — шёпот.
	local row
	for _, r in ipairs(f.rows) do
		if r:IsShown() and r.it and r.it.e.name == "Вера Верная" then row = r end
	end
	T.ok(row, "строка Веры")
	local tip = Tip(c.K, row)
	T.ok(tip:find(L.GROUPS_TIP_INSPECT, 1, true), "подсказка строки говорит про осмотр")
	T.ok(tip:find(L.GROUPS_TIP_WHISPER, 1, true), "и про шёпот")
	c.K.shift = true
	row:Click()
	c.K.shift = false
	T.no(f.inspect:IsShown(), "Shift+щелчок куклу не открывает")
	T.eq(c.K.tells[#c.K.tells], "Вера Верная", "Shift+щелчок — шёпот")
	c.K.tryLater = { [2852] = 2 }
	row:Click()
	T.ok(f.inspect:IsShown(), "кукла открыта")
	T.no(f.own:IsShown(), "своё объявление под ней")
	T.ok(p.frame.name:GetText():find("Вера Верная", 1, true))
	T.eq(p.frame.status:GetText(), L.INSPECT_WAIT)
	T.no(p.frame.ask:IsShown(), "пока ждём, кнопки нет")
	T.no(p.model:IsShown(), "пока ждём, модели нет")
	w:Run(5)
	T.eq(p.frame.ilvl.text:GetText(), L.GROUPS_ILVL:format(52))
	T.ok(p.model:IsShown(), "модель по расе из ответа")
	T.eq(p.actor.unit, "player", "на своём персонаже: облик по номеру игра рисует без кожи")
	T.eq(p.actor.race, 4, "раса Веры")
	T.eq(p.actor.dressed, true, "грузится одетым в своё, как в примерочной игры: без этого голый")
	T.no(p.actor.display, "не облик по номеру")
	T.ok(Tip(c.K, p.model):find(L.INSPECT_MODEL_BODY, 1, true), "подсказка: пол и лицо могут быть не её")
	T.ok(p.actor.worn.own, "предметы — когда модель загрузится")
	T.eq(p.model.alpha, 0, "в своём не виден")
	-- Пока модель грузится, игра называет размеры неверно: камера идёт за ними, пока не уляжется.
	c.K.modelBox = { -0.2, -0.2, 0.6, 0.2, 0.2, 1.2 }
	Frames(w, p.model, 1)
	T.ok(p.model.camera.x and p.model.camera.x > 0, "камера перед моделью")
	T.ok(math.abs(p.model.camera.z - 0.9) < 0.01, "середина неполной рамки: " .. tostring(p.model.camera.z))
	local near = p.model.camera.x
	c.K.modelBox = { -0.3, -0.5, 0, 0.3, 0.5, 2 }
	Frames(w, p.model, 1)
	T.ok(p.model.camera.z > 0.9 and p.model.camera.z < 1.1, "на середине роста: " .. tostring(p.model.camera.z))
	T.ok(p.model.camera.x > near, "отъехала: модель выше")
	T.eq(p.actor.undressed, 1, "сначала раздеть")
	T.no(p.actor.worn.own, "своё снято")
	T.eq(p.model.alpha, 1, "раздет — виден")
	T.eq(p.actor.worn[12640], true, "шлем")
	T.eq(p.actor.worn[3104], "MAINHANDSLOT", "оружие — в правую руку")
	T.no(p.actor.worn[4320], "плащ Вера скрыла")
	T.no(p.actor.worn[2852], "грудь игра ещё не прочла")
	Frames(w, p.model, 10)
	T.eq(p.actor.worn[2852], true, "надета повтором")
	-- Через WEAR_AGAIN всё надевается ещё раз; всё надето — журнал молчит.
	T.eq(p.actor.undressed, 1)
	Frames(w, p.model, 20)
	T.eq(p.actor.undressed, 2, "ещё раз")
	T.ok(p.actor.worn[12640] and p.actor.worn[2852] and p.actor.worn[3104], "на месте")
	for _, line in ipairs(c.K.ns.db.log) do T.no(line:find("осмотр", 1, true), line) end
	-- Улеглась — камера стоит: качание в покое её не трогает.
	c.K.modelBox = { -0.3, -0.5, 0.01, 0.3, 0.5, 2.01 }
	local z = p.model.camera.z
	Frames(w, p.model, 1)
	T.eq(p.model.camera.z, z, "мелкая перемена — камера на месте")
	Frames(w, p.model, 30)
	T.no(p.model:GetScript("OnUpdate"), "работы нет — кадров нет")
	-- Поворот мышью.
	c.K.env.GetCursorPosition = function() return 100, 0 end
	p.model:GetScript("OnMouseDown")(p.model, "LeftButton")
	c.K.env.GetCursorPosition = function() return 150, 0 end
	Frames(w, p.model, 1)
	T.ok(math.abs(p.actor.yaw - 1) < 1e-9, "поворот: " .. tostring(p.actor.yaw))
	p.model:GetScript("OnMouseUp")(p.model, "LeftButton")
	Frames(w, p.model, 1)
	T.no(p.model:GetScript("OnUpdate"), "отпустили — кадров нет")
	T.eq(p.items[1], 12640, "голова")
	T.eq(p.slots[1].icon:GetTexture(), 130000 + 12640, "значок предмета")
	T.no(p.items[2], "шеи нет")
	T.eq(p.slots[2].icon:GetTexture(), "Interface\\PaperDoll\\UI-PaperDoll-Slot-Neck", "пустая ячейка — значок ячейки")
	T.eq(p.items[16], 3104, "оружие внизу")
	T.ok(Tip(c.K, p.slots[2]):find(L.INSPECT_SLOT[2], 1, true), "подсказка пустой ячейки")
	w:Run(1)
	T.ok(Tip(c.K, p.slots[1]):find("Шлем львиного сердца", 1, true), "подсказка предмета")
	T.ok(p.frame.ask:IsShown(), "можно спросить снова")
	T.eq(p.box:GetText(), VERA_URL, "ссылка на армори")
	T.eq(p.box.cursor, 0, "поле показывает начало ссылки")
	T.ok(p.frame.armory:IsShown())
	-- Поле только для чтения.
	p.box:SetText("что-то своё")
	p.box:GetScript("OnTextChanged")(p.box, true)
	T.eq(p.box:GetText(), VERA_URL)
	-- Закрыли — снова своё объявление.
	p.frame.close:Click()
	T.no(f.inspect:IsShown())
	T.ok(f.own:IsShown())
	T.no(c.K.ns.InspectPane.Target())

	-- Заявка Бориса: значок осмотра в строке заявки. Его игра не называет ни облик, ни расу — модели нет.
	c.B.env.C_PlayerInfo, c.B.env.UnitRace = nil, nil
	T.ok(c.B.ns.Groups.Apply(c.B.ns.Util.Key("Карл Великий"), { t = 0, h = 1, d = 0 }, ""))
	w:Run(5)
	local applicant
	for _, r in ipairs(f.applicants) do
		if r:IsShown() and r.who == "Борис Быстрый" then applicant = r end
	end
	T.ok(applicant, "строка заявки")
	T.ok(Tip(c.K, applicant.inspect):find(L.GROUPS_INSPECT_TIP, 1, true))
	applicant.inspect:Click()
	T.ok(f.inspect:IsShown())
	T.ok(p.frame.info:GetText():find("Чиллзон Север", 1, true), "гильдия из заявки: " .. p.frame.info:GetText())
	w:Run(5)
	T.eq(p.frame.ilvl.text:GetText(), "", "уровень предметов Бориса неизвестен")
	T.no(p.model:IsShown(), "без облика и расы модели нет")
	-- Щелчок по строке заявки — тоже осмотр, Shift+щелчок — шёпот.
	p.frame.close:Click()
	applicant:Click()
	T.ok(f.inspect:IsShown(), "щелчок по заявке — кукла")
	p.frame.close:Click()
	c.K.shift = true
	applicant:Click()
	c.K.shift = false
	T.no(f.inspect:IsShown())
	T.eq(c.K.tells[#c.K.tells], "Борис Быстрый")
	-- Ушли с вкладки — кукла закрылась.
	c.K.ns.UI.Toggle("census")
	T.no(c.K.ns.InspectPane.Target())
	NoErrors(c.K, "Карл")
end)

T.test("inspect pane: щелчок по своему ilvl — своё снаряжение", function()
	local w, c = Build()
	local L = c.V.ns.L
	c.V.ns.UI.Toggle("groups")
	local f = c.V.ns.GroupsPane.frames
	local p = c.V.ns.InspectPane.frames
	T.ok(f.idle.ilvl:IsShown())
	T.ok(Tip(c.V, f.idle.ilvl):find(L.GROUPS_MY_GEAR, 1, true), "подсказка")
	local from = #w.log + 1
	f.idle.ilvl:Click()
	T.ok(f.inspect:IsShown())
	T.no(f.idle:IsShown())
	T.eq(p.frame.status:GetText(), L.INSPECT_SELF)
	T.ok(p.model:IsShown(), "своя модель")
	T.eq(p.actor.unit, "player", "сам персонаж, с его лицом")
	T.eq(p.actor.dressed, true, "в надетом")
	T.no(p.actor.race, "своей расы")
	T.ok(Tip(c.V, p.model):find(L.INSPECT_MODEL_OWN, 1, true))
	Frames(w, p.model, 2)
	T.eq(p.actor.undressed, 0, "своего не раздевают")
	T.no(p.frame.ask:IsShown(), "своё не переспрашивают")
	T.eq(p.items[7], 2854)
	T.eq(p.box:GetText(), VERA_URL)
	T.eq(#Sent(w, "EQ", from), 0, "без шёпота")
	-- Форма под куклой не теряется.
	p.frame.close:Click()
	f.idle.group:Click()
	f.form.name:SetText("Ульдаман")
	for _, r in ipairs(f.rows) do
		if r:IsShown() and r.it then r:Click() end
	end
	p.frame.close:Click()
	T.ok(f.form:IsShown(), "форма на месте")
	T.eq(f.form.name:GetText(), "Ульдаман")
	NoErrors(c.V, "Вера")
end)

T.test("inspect pane: своя раса — свой персонаж без смены расы, рамка векторами", function()
	local w, c = Build()
	c.K.ns.UI.Toggle("groups")
	local p = c.K.ns.InspectPane.frames
	c.K.boxVectors = true
	c.K.ns.InspectPane.Open("Арагорн Светлый")
	w:Run(5)
	T.ok(p.model:IsShown(), "модель")
	T.eq(p.actor.unit, "player")
	T.no(p.actor.race, "раса та же — без смены: лицо и пол свои")
	T.eq(p.actor.dressed, true, "в своём, потом раздет")
	Frames(w, p.model, 1)
	T.ok(p.model.camera.z > 0.9 and p.model.camera.z < 1.1, "рамка из векторов: " .. tostring(p.model.camera.z))
	T.no(p.actor.worn.own)
	NoErrors(c.K, "Карл")
end)

T.test("inspect pane: игра одела модель в своё позже — второе одевание снимает", function()
	local w, c = Build()
	c.K.ns.UI.Toggle("groups")
	local p = c.K.ns.InspectPane.frames
	c.K.lateDress = true
	c.K.ns.InspectPane.Open("Вера Верная")
	w:Run(5)
	Frames(w, p.model, 2)
	T.ok(p.actor.worn.own, "игра догрузила и одела в своё")
	Frames(w, p.model, 20)
	T.no(p.actor.worn.own, "второе одевание сняло своё")
	T.eq(p.actor.worn[12640], true, "присланное на месте")
	T.eq(p.actor.undressed, 2)
	NoErrors(c.K, "Карл")
end)

T.test("inspect pane: примерка не держится — облики предметов, затем облик по номеру; всё в журнале", function()
	local w, c = Build()
	local L = c.K.ns.L
	c.K.ns.UI.Toggle("groups")
	local p = c.K.ns.InspectPane.frames
	local function Logged(text)
		local n = 0
		for _, line in ipairs(c.K.ns.db.log) do
			if line:find("модель Вера Верная", 1, true) and line:find(text, 1, true) then n = n + 1 end
		end
		return n
	end
	local function Ask(gear)
		c.V.gear = gear
		w:Run(c.K.ns.Config.INSPECT_SERVE_GAP)
		p.frame.ask:Click()
		w:Run(5)
	end
	-- Примерка отвечает успехом, но на модели ничего: надеваются облики предметов, тело остаётся.
	c.K.tryNoStick = true
	c.K.ns.InspectPane.Open("Вера Верная")
	w:Run(5)
	Frames(w, p.model, 40)
	T.eq(p.actor.unit, "player", "своё тело")
	T.eq(p.actor.worn[12640], true, "шлем — обликом")
	T.eq(p.actor.worn[3104], "MAINHANDSLOT", "оружие — в правую руку")
	T.no(p.actor.worn[4320], "скрытый плащ не надет")
	T.eq(Logged("(body, раса 4, своя 1): примерка 4/4 [0:4], на модели 0; облики 4/4 [0:4], на модели 4"), 1,
		"в журнале — что вышло каждым способом")
	T.eq(Logged("повтор 4/4 [0:4], на модели 4"), 1, "повтор — тем же способом")
	T.eq(p.actor.worn[12640], true)
	T.eq(Logged("на модели"), 1, "одна строка на снаряжение")
	T.no(p.model:GetScript("OnUpdate"), "работы нет")
	-- Не держатся и облики: облик по номеру, он в присланном.
	c.K.sourceNoStick = true
	Ask({ [1] = 12640, [5] = 2852, [16] = 3104 })
	Frames(w, p.model, 40)
	T.eq(p.actor.display, 56, "облик Веры")
	T.eq(p.actor.worn[12640], true, "на облике примерка держится")
	T.eq(p.model.alpha, 1)
	T.ok(Tip(c.K, p.model):find(L.INSPECT_MODEL_PLAIN, 1, true))
	T.eq(Logged("примерка 3/3 [0:3], на модели 0; облики 3/3 [0:3], на модели 0; облик без кожи"), 1)
	-- Игра отказывает в примерке: облики.
	c.K.tryNoStick, c.K.sourceNoStick = nil, nil
	c.K.tryRefuse = { [12640] = 2, [2852] = 2, [3104] = 2 }
	Ask({ [1] = 12640, [5] = 2852, [16] = 3104, [2] = 7 })
	Frames(w, p.model, 40)
	T.eq(p.actor.unit, "player")
	T.eq(p.actor.worn[2852], true, "грудь — обликом")
	T.eq(Logged("примерка 0/3 [2:3], на модели 0; облики 3/3"), 1)
	-- Игра не говорит, что на модели: тело в примерке, строка — что проверить нечем.
	c.K.tryRefuse, c.K.noTransmogList = nil, true
	Ask({ [1] = 12640, [16] = 3104 })
	Frames(w, p.model, 40)
	T.eq(p.actor.unit, "player")
	T.eq(p.actor.worn[12640], true)
	T.eq(Logged("примерка 2/2 [0:2], на модели ?"), 1)
	NoErrors(c.K, "Карл")
end)

T.test("inspect pane: раздевание игра применяет кадром позже — надевается следующим кадром", function()
	local w, c = Build()
	c.K.lateUndress = true
	c.K.ns.UI.Toggle("groups")
	local p = c.K.ns.InspectPane.frames
	c.K.ns.InspectPane.Open("Вера Верная")
	w:Run(5)
	Frames(w, p.model, 40)
	T.eq(p.actor.race, 4)
	T.no(p.actor.worn.own, "своего нет")
	T.eq(p.actor.worn[12640], true, "присланное на модели")
	T.eq(p.actor.worn[3104], "MAINHANDSLOT")
	for _, line in ipairs(c.K.ns.db.log) do T.no(line:find("осмотр", 1, true), line) end
	NoErrors(c.K, "Карл")
end)

T.test("inspect pane: /chillzone model — способ одевания для проверки в игре, строка в журнале всегда", function()
	local w, c = Build()
	c.K.ns.UI.Toggle("groups")
	local p = c.K.ns.InspectPane.frames
	local function Logged(text)
		local n = 0
		for _, line in ipairs(c.K.ns.db.log) do
			if line:find("модель Вера Верная", 1, true) and line:find(text, 1, true) then n = n + 1 end
		end
		return n
	end
	c.K.ns.InspectPane.Open("Вера Верная")
	w:Run(5)
	Frames(w, p.model, 40)
	T.eq(Logged("на модели"), 0, "обычный способ, всё гладко — строки нет")
	-- Сразу облик по номеру.
	c.K:Slash("/chillzone", "model plain")
	T.ok(c.K:Saw("способ plain"))
	Frames(w, p.model, 40)
	T.eq(p.actor.display, 56)
	T.eq(p.actor.worn[2852], true)
	T.eq(Logged("(plain, способ plain, раса 4, своя 1): примерка 4/4 [0:4], на модели 4"), 1)
	-- Своё тело без чужой расы.
	c.K:Slash("/chillzone", "model norace")
	Frames(w, p.model, 40)
	T.eq(p.actor.unit, "player")
	T.no(p.actor.race, "без чужой расы")
	T.eq(p.actor.worn[12640], true)
	T.eq(Logged("(body, способ norace, раса 4, своя 1): примерка 4/4 [0:4], на модели 4"), 1)
	-- Только примерка: не держится — так и остаётся.
	c.K.tryNoStick = true
	c.K:Slash("/chillzone", "model TryOn")
	Frames(w, p.model, 40)
	T.eq(p.actor.race, 4)
	T.no(p.actor.worn[12640], "не надето — и облики не пробуются")
	T.eq(Logged("(body, способ tryon, раса 4, своя 1): примерка 4/4 [0:4], на модели 0; повтор 4/4 [0:4], на модели 0"), 1)
	T.eq(Logged("облики"), 0)
	-- Только облики предметов.
	c.K:Slash("/chillzone", "model source")
	Frames(w, p.model, 40)
	T.eq(p.actor.worn[12640], true)
	T.eq(Logged("(body, способ source, раса 4, своя 1): облики 4/4 [0:4], на модели 4; повтор 4/4 [0:4], на модели 4"), 1)
	-- Неизвестный способ не меняет нынешний.
	c.K:Slash("/chillzone", "model what")
	T.ok(c.K:Saw("Нет такого способа"))
	c.K:Slash("/chillzone", "model")
	T.ok(c.K:Saw("способ source"))
	-- Обратно обычный: примерка не держится — облики, строка — как всегда при неудаче.
	c.K:Slash("/chillzone", "model auto")
	Frames(w, p.model, 40)
	T.eq(p.actor.worn[12640], true)
	T.eq(Logged("(body, раса 4, своя 1): примерка 4/4 [0:4], на модели 0; облики 4/4"), 1)
	NoErrors(c.K, "Карл")
end)

T.test("inspect pane: модель не нарисовалась — кукла без неё и строка в журнале", function()
	local w, c = Build()
	local L = c.K.ns.L
	c.K.ns.UI.Toggle("groups")
	local p = c.K.ns.InspectPane.frames
	local function Logged(text, what)
		local n = 0
		for _, line in ipairs(c.K.ns.db.log) do
			if line:find(what or "модель Вера Верная не нарисована", 1, true) and line:find(text, 1, true) then n = n + 1 end
		end
		return n
	end
	-- Игра не принимает ни расу Веры, ни её облик: модели нет, в журнале — почему.
	c.K.badRace, c.K.badDisplay = { [4] = true }, { [56] = true }
	c.K.ns.InspectPane.Open("Вера Верная")
	w:Run(5)
	T.eq(p.frame.ilvl.text:GetText(), L.GROUPS_ILVL:format(52), "кукла на месте")
	T.no(p.model:IsShown(), "модели нет")
	T.eq(Logged("облик 56"), 1, "в журнале — облик")
	c.K.ns.InspectPane.Render()
	T.eq(Logged("облик 56"), 1, "одна строка на снаряжение")
	-- Облик принимает: он по номеру, без кожи, и строка в журнале.
	c.K.badDisplay = nil
	c.V.gear = { [1] = 12640, [5] = 2852 }
	w:Run(c.K.ns.Config.INSPECT_SERVE_GAP)
	p.frame.ask:Click()
	w:Run(5)
	T.ok(p.model:IsShown(), "облик по номеру")
	T.eq(p.actor.display, 56, "облик Веры")
	T.eq(p.actor.own, false, "без черт своего персонажа")
	T.ok(Tip(c.K, p.model):find(L.INSPECT_MODEL_PLAIN, 1, true), "подсказка: без кожи")
	T.eq(Logged("расу 4", "модель Вера Верная — облик без кожи"), 1, "в журнале — почему без кожи")
	-- Модель не загружается: через пять секунд её нет.
	c.K.badRace, c.K.badDisplay, c.K.modelStuck = nil, nil, true
	c.V.gear = { [1] = 12640 }
	w:Run(c.K.ns.Config.INSPECT_SERVE_GAP)
	p.frame.ask:Click()
	w:Run(5)
	T.ok(p.model:IsShown(), "ждём загрузки")
	Frames(w, p.model, 60)
	T.no(p.model:IsShown(), "не загрузилась — убрана")
	T.no(p.model:GetScript("OnUpdate"))
	T.eq(Logged("не загрузила"), 1)
	-- Клиент без сцены: кукла без модели.
	c.K.noModelScene = true
	local K = w:Reload(c.K)
	w:Run(60)
	K.ns.UI.Toggle("groups")
	T.no(K.ns.InspectPane.frames.model, "сцены нет")
	K.ns.InspectPane.Open("Вера Верная")
	w:Run(5)
	T.eq(K.ns.InspectPane.frames.items[1], 12640, "ячейки на месте")
	NoErrors(K, "Карл")
end)
