-- Chillzone: расписание рейдов на вкладке «Группы» (логика — Raids.lua). Панель встаёт на место
-- правой панели «Групп», как осмотр снаряжения: форма нового рейда или правки и свои рейды —
-- вкладками сверху (у автора их до пяти), у выбранного — когда сбор, сохранение, кто ждёт решения
-- (принять ролью, отклонить, закрыть запись), состав («Позвать всех»), кому закрыта запись и прошлый
-- состав («Позвать в сети»). У принятого вместо ролей — значок его роли: щелчок меняет роль на любую.
-- Открывают её кнопка «Запланировать рейд» или «Мои рейды» справа на «Группах» и щелчок по своему рейду
-- на доске. Правый щелчок по игроку своего рейда — меню со всеми действиями над ним
-- (GroupsPane.UI.Menu). Щелчок по чужому рейду на доске открывает здесь же его подробности
-- (Pane.Preview): кто собирает (щелчок — его снаряжение), кого ищут, требования, сохранение, примечание,
-- своя запись, свои роли и «Записаться», а у принятого — состав, если автор открыл его галочкой
-- «Показывать состав принятым» в форме (Raids.WantRoster просит его, пока панель на экране). Кнопки
-- «Записаться» и «Выписаться» в строке рейда на доске и в подробностях ведёт Pane.Act.
--
-- Время сбора игрок задаёт по своим часам: день — в календаре на месяц (недели по строкам с понедельника,
-- выбрать можно сегодня и ещё четыре недели вперёд, другой месяц — стрелками, как в календаре игры), часы и
-- минуты — в полях; колесо мыши, стрелки у поля и стрелки вверх и вниз на клавиатуре меняют их. В рейд
-- уходит серверное время (time() от местной даты), каждый получатель показывает его по своим часам и
-- рядом — по часам сервера (Views.RaidTimes); в форме оно же под полями, пока игрок набирает своё.
-- «Кого ищем» — числа в полях: сколько всего каждой роли без автора; их сумма не больше мест без
-- автора, счётчик рядом краснеет, если больше. Выбор числа мест подставляет обычный состав.
--
-- Детали интерфейса — общие с «Группами» (GroupsPane.UI). Штатные popup и выпадающие списки не
-- используются (taint). Приглашение в группу — только из щелчка.
local ADDON, ns = ...

local L = ns.L
local C = ns.Config
local Codec = ns.Codec
local Views = ns.Views
local Raids = ns.Raids
local UI = ns.GroupsPane.UI

local Pane = { frames = {} }
ns.RaidsPane = Pane

-- Календарь слева: клетки дней месяца, шесть недель; справа от него — время и число мест.
local CELL_W, CELL_H, CELL_GAP = 30, 16, 2
local CAL_W = 7 * CELL_W + 6 * CELL_GAP
local RIGHT_X = CAL_W + 14
local MONTH_ARROW = "Interface\\Buttons\\UI-SpellbookIcon-%sPage-%s" -- как у календаря игры
local HOUR_DEFAULT, MINUTE_STEP = 20, 5 -- пустое поле часов колесо крутит от 20; минуты — по 5
local TAB_W, NEW_TAB_W, TAB_FULL = 92, 64, 80 -- вкладка уже TAB_FULL — подпись без времени
local HEADER_H, PLAYER_H, NONE_H, SECTION_GAP = 22, 30, 40, 8 -- списки своего рейда
local ICON_W = 18 -- кнопки в строке игрока
local LIST_ROW_H = 18 -- строка состава в подробностях чужого рейда
local CONFIRM = 5 -- секунд на второе нажатие «Отменить рейд»
local RED, GREY = "|cffff4040", "|cff999999"
local BAN_ICON = "Interface\\FriendsFrame\\StatusIcon-DnD"
local DECLINE_ICON = "Interface\\RaidFrame\\ReadyCheck-NotReady"

local frame, form, view, card, onChange, sideW
local state -- nil, "form", "view" или "card"
local current -- номер своего рейда в виде
local cardKey -- чужой рейд в подробностях (Raids.Key)
local draft -- что в форме не лежит в полях ввода: { edit (номер рейда), day, cap, month = { year, month } }
local confirmAt -- первое нажатие «Отменить рейд»
local headerRows, playerRows, noneRows, tabs, listRows = {}, {}, {}, {}, {}

---------------------------------------------------------------------------
-- Время
---------------------------------------------------------------------------
-- День day от сегодня (0 — сегодня) по часам игрока, в hour:minute — серверное время.
local function StartOf(day, hour, minute)
	local t = date("*t", ns.ServerTime())
	return time({ year = t.year, month = t.month, day = t.day + day, hour = hour, min = minute, sec = 0 })
end

local function Noon(year, month, day)
	return time({ year = year, month = month, day = day, hour = 12, min = 0, sec = 0 })
end

-- Какой это день от сегодня (0 — сегодня) по часам игрока.
local function Offset(year, month, day)
	local t = date("*t", ns.ServerTime())
	return math.floor((Noon(year, month, day) - Noon(t.year, t.month, t.day)) / 86400 + 0.5)
end

-- Сколько дней в месяце.
local function MonthDays(year, month)
	return date("*t", Noon(year, month + 1, 0)).day
end

-- Сколько дней можно выбрать: сегодня и дальше, пока сбор не дальше RAIDS_AHEAD.
local function OpenDays()
	return math.max(1, math.floor(C.RAIDS_AHEAD / 86400))
end

-- Есть ли в месяце день, который можно выбрать.
local function MonthOpen(year, month)
	return Offset(year, month, 1) < OpenDays() and Offset(year, month, MonthDays(year, month)) >= 0
end

local function Say(why, arg)
	ns.Print("%s", Views.RaidWhy(why, arg))
end

---------------------------------------------------------------------------
-- Форма
---------------------------------------------------------------------------
local function Boxes()
	if not form then return {} end
	return { form.name, form.hour, form.minute, form.need.t, form.need.h, form.need.d, form.min, form.ilvl, form.note }
end

local function ClearFocus()
	for _, box in ipairs(Boxes()) do box:ClearFocus() end
end

local function Number(box)
	return tonumber(box:GetText()) or 0
end

-- Сколько ищем и сколько мест без автора: счётчик над полями ролей.
local function RenderSeats()
	if not draft then return end
	local sum = Number(form.need.t) + Number(form.need.h) + Number(form.need.d)
	local seats = draft.cap - 1
	if sum > seats then
		form.seats:SetText(RED .. L.RAIDS_NEED_OVER:format(sum, seats) .. "|r")
	else
		form.seats:SetText(GREY .. L.RAIDS_NEED_SEATS:format(sum, seats) .. "|r")
	end
end

-- Часы и минуты из полей; пустые минуты — 00. nil — такого времени нет.
local function Clock()
	local hour = tonumber(form.hour:GetText())
	local text = form.minute:GetText()
	local minute = tonumber(text ~= "" and text or "0")
	if not hour or hour > 23 or not minute or minute > 59 then return nil end
	return hour, minute
end

-- Под полями времени — тот же сбор по часам сервера.
local function RenderServer()
	if not draft then return end
	local hour, minute = Clock()
	local server = hour and Views.RaidServer(StartOf(draft.day, hour, minute))
	form.server:SetText(server and L.RAIDS_SERVER:format(server) or "")
end

local function SetNeed(need)
	for _, role in ipairs(ns.Groups.ROLES) do form.need[role]:SetText(tostring(need[role] or 0)) end
	RenderSeats()
end

-- Форма нового рейда (id nil) или правки своего рейда id.
local function OpenForm(id)
	local raid = id and Raids.MyRaid(id)
	local day, hour, minute = 1, 20, 0
	if raid then
		local t = date("*t", raid.start)
		day, hour, minute = Views.RaidDay(raid.start), t.hour, t.min
	else
		-- До вечера ещё есть время — сегодня, иначе завтра.
		local now = date("*t", ns.ServerTime())
		if now.hour < 18 then day = 0 end
	end
	local shown = date("*t", StartOf(day, 12, 0))
	draft = { edit = raid and raid.id or nil, day = day, cap = raid and raid.cap or 40,
		month = { year = shown.year, month = shown.month } }
	form.name:SetText(raid and raid.title or "")
	form.hour:SetText(("%02d"):format(hour))
	form.minute:SetText(("%02d"):format(minute))
	form.min:SetText(raid and raid.min > 0 and tostring(raid.min) or "")
	form.ilvl:SetText(raid and (raid.minIlvl or 0) > 0 and tostring(raid.minIlvl) or "")
	form.note:SetText(raid and raid.note or "")
	form.min:UpdateHint()
	form.ilvl:UpdateHint()
	SetNeed(raid and raid.need or Raids.NeedFor(draft.cap, 1))
	form.open:SetChecked(raid ~= nil and raid.open == true)
	state = "form"
end

local function Submit()
	if not draft then return end
	local hour, minute = Clock()
	if not hour then
		Say("time")
		return
	end
	local ok, why, arg = Raids.Plan({
		id = draft.edit, title = form.name:GetText(), start = StartOf(draft.day, hour, minute), cap = draft.cap,
		need = { t = Number(form.need.t), h = Number(form.need.h), d = Number(form.need.d) },
		min = Number(form.min), minIlvl = Number(form.ilvl), note = form.note:GetText(),
		open = form.open:GetChecked() and true or false,
	})
	if not ok then
		Say(why, arg)
		return
	end
	ClearFocus()
	draft, state, current = nil, "view", why
	onChange()
end

local function Numeric(box, letters)
	if box.SetNumeric then box:SetNumeric(true) end
	if box.SetMaxLetters then box:SetMaxLetters(letters) end
end

-- Число поля на шаг вверх или вниз, к ближайшему кратному step, по кругу от 0 до size - 1.
local function Spin(box, up, step, size, default)
	local n = tonumber(box:GetText()) or default
	if up then n = math.floor(n / step) * step + step else n = math.ceil(n / step) * step - step end
	box:SetText(("%02d"):format(n % size))
end

-- Колесо мыши над полем, стрелки справа от него и стрелки вверх и вниз на клавиатуре.
local function Spinner(box, step, size, default)
	local function Turn(up) ns.SafeCall("raid time", Spin, box, up, step, size, default) end
	if box.EnableMouseWheel then box:EnableMouseWheel(true) end
	box:SetScript("OnMouseWheel", function(_, delta) Turn(delta > 0) end)
	if box.SetAltArrowKeyMode then box:SetAltArrowKeyMode(false) end
	box:SetScript("OnArrowPressed", function(_, key)
		if key == "UP" or key == "DOWN" then Turn(key == "UP") end
	end)
	box.up = CreateFrame("Button", nil, box:GetParent(), "UIPanelScrollUpButtonTemplate")
	box.up:SetSize(12, 11)
	box.up:SetPoint("TOPLEFT", box, "TOPRIGHT", 2, 0)
	box.up:SetScript("OnClick", function() Turn(true) end)
	box.down = CreateFrame("Button", nil, box:GetParent(), "UIPanelScrollDownButtonTemplate")
	box.down:SetSize(12, 11)
	box.down:SetPoint("BOTTOMLEFT", box, "BOTTOMRIGHT", 2, 0)
	box.down:SetScript("OnClick", function() Turn(false) end)
end

-- Тонкая рамка вокруг клетки: сегодняшний день.
local function Outline(parent)
	local box = CreateFrame("Frame", nil, parent)
	box:SetAllPoints()
	for i, side in ipairs({ { "TOPLEFT", "TOPRIGHT" }, { "BOTTOMLEFT", "BOTTOMRIGHT" }, { "TOPLEFT", "BOTTOMLEFT" },
		{ "TOPRIGHT", "BOTTOMRIGHT" } }) do
		local line = box:CreateTexture(nil, "OVERLAY")
		line:SetColorTexture(1, 0.82, 0, 0.7)
		line:SetPoint(side[1])
		line:SetPoint(side[2])
		if i <= 2 then line:SetHeight(1) else line:SetWidth(1) end
	end
	return box
end

-- Стрелка месяца: dir — "Prev" или "Next".
local function MonthButton(dir, step)
	local b = CreateFrame("Button", nil, form)
	b:SetSize(20, 20)
	local normal, pushed, disabled = MONTH_ARROW:format(dir, "Up"), MONTH_ARROW:format(dir, "Down"),
		MONTH_ARROW:format(dir, "Disabled")
	b:SetNormalTexture(normal)
	b:SetPushedTexture(pushed)
	b:SetDisabledTexture(disabled)
	b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
	b:SetScript("OnClick", function()
		ns.SafeCall("raid month", function()
			if not draft then return end
			local t = date("*t", Noon(draft.month.year, draft.month.month + step, 1))
			if not MonthOpen(t.year, t.month) then return end
			draft.month = { year = t.year, month = t.month }
			onChange()
		end)
	end)
	return b
end

-- Серая подсказка в пустом поле, пока в нём нет курсора.
local function Placeholder(box, text)
	local hint = UI.FS(box, "GameFontDisableSmall")
	hint:SetPoint("LEFT", 6, 0)
	hint:SetText(text)
	local function Update(self)
		hint:SetShown(self:GetText() == "" and not self:HasFocus())
	end
	box:HookScript("OnTextChanged", Update)
	box:HookScript("OnEditFocusGained", Update)
	box:HookScript("OnEditFocusLost", Update)
	box:HookScript("OnShow", Update)
	box.hint = hint
	box.UpdateHint = Update
end

local function BuildForm()
	form = CreateFrame("Frame", nil, frame)
	form:SetAllPoints(frame)
	form.title = UI.Label(form, 0, 4, nil, "GameFontNormal")

	local titleLabel = UI.Label(form, 0, 26, L.RAIDS_FIELD_TITLE, "GameFontDisableSmall")
	form.name = UI.Input(form, sideW, Codec.GROUP_TITLE)
	form.name:SetPoint("TOPLEFT", 0, -40)
	UI.TextTip(form.name, L.RAIDS_FIELD_TITLE, L.RAIDS_FIELD_TITLE_TIP)
	-- Название сверяют с сохранениями игроков: об этом — значок «?» у подписи поля.
	form.titleHelp = ns.UI.Help(form, L.RAIDS_FIELD_TITLE, L.RAIDS_FIELD_TITLE_TIP)
	form.titleHelp:SetPoint("LEFT", titleLabel, "LEFT", math.ceil(UI.TextWidth(titleLabel, L.RAIDS_FIELD_TITLE)) + 4, 0)

	-- Календарь: месяц и стрелки, дни недели с понедельника, шесть недель клеток.
	form.prev = MonthButton("Prev", -1)
	form.prev:SetPoint("TOPLEFT", 0, -66)
	form.next = MonthButton("Next", 1)
	form.next:SetPoint("TOPLEFT", CAL_W - 20, -66)
	form.month = UI.FS(form, "GameFontNormal", "CENTER")
	form.month:SetPoint("TOPLEFT", 20, -70)
	form.month:SetWidth(CAL_W - 40)
	for i = 1, 7 do
		local wday = i % 7 + 1
		local fs = UI.FS(form, "GameFontDisableSmall", "CENTER")
		fs:SetPoint("TOPLEFT", (i - 1) * (CELL_W + CELL_GAP), -90)
		fs:SetWidth(CELL_W)
		fs:SetText(L.RAIDS_WEEKDAY[wday])
		if wday == 1 or wday == 7 then fs:SetTextColor(0.9, 0.45, 0.45) end
	end
	form.cells = {}
	for i = 1, 42 do
		local cell = UI.Chip(form, "", "day", function(self)
			if draft and self.open then draft.day = self.day end
			onChange()
		end)
		cell.w = CELL_W
		cell:SetSize(CELL_W, CELL_H)
		cell:SetPoint("TOPLEFT", ((i - 1) % 7) * (CELL_W + CELL_GAP), -(104 + math.floor((i - 1) / 7) * (CELL_H + CELL_GAP)))
		cell.today = Outline(cell)
		UI.Tip(cell, nil)
		form.cells[i] = cell
	end

	UI.Label(form, RIGHT_X, 70, L.RAIDS_FIELD_TIME, "GameFontDisableSmall")
	form.hour = UI.Input(form, 28, 2)
	form.hour:SetPoint("TOPLEFT", RIGHT_X, -84)
	form.hour:SetTextInsets(6, 2, 0, 0)
	Numeric(form.hour, 2)
	Spinner(form.hour, 1, 24, HOUR_DEFAULT)
	local colon = UI.FS(form, "GameFontHighlight", "CENTER")
	colon:SetPoint("LEFT", form.hour, "RIGHT", 14, 0)
	colon:SetWidth(6)
	colon:SetText(":")
	form.minute = UI.Input(form, 28, 2)
	form.minute:SetPoint("LEFT", colon, "RIGHT", 0, 0)
	form.minute:SetTextInsets(6, 2, 0, 0)
	Numeric(form.minute, 2)
	Spinner(form.minute, MINUTE_STEP, 60, 0)
	form.server = UI.Label(form, RIGHT_X, 110, nil, "GameFontHighlightSmall")
	if form.server.SetWordWrap then form.server:SetWordWrap(false) end
	for _, box in ipairs({ form.hour, form.minute }) do
		box:SetScript("OnTextChanged", RenderServer)
		UI.TextTip(box, L.RAIDS_FIELD_TIME, L.RAIDS_FIELD_TIME_TIP)
	end

	-- Число мест: подставляет обычный состав для него. Два ряда по два.
	UI.Label(form, RIGHT_X, 128, L.RAIDS_FIELD_CAP, "GameFontDisableSmall")
	form.caps = {}
	for i, cap in ipairs(Raids.CAPS) do
		local chip = UI.Chip(form, tostring(cap), "raid cap", function()
			if not draft or draft.cap == cap then return end
			draft.cap = cap
			SetNeed(Raids.NeedFor(cap, draft.edit and Raids.Size(draft.edit) or 1))
			onChange()
		end)
		chip.w = 40
		chip:SetSize(chip.w, 22)
		chip.cap = cap
		chip:SetPoint("TOPLEFT", RIGHT_X + ((i - 1) % 2) * 44, -(142 + math.floor((i - 1) / 2) * 24))
		form.caps[#form.caps + 1] = chip
	end

	-- Кого ищем: значок роли и число; справа — сколько это из мест.
	UI.Label(form, 0, 218, L.RAIDS_FIELD_NEED, "GameFontDisableSmall")
	form.seats = UI.FS(form, "GameFontDisableSmall", "RIGHT")
	form.seats:SetPoint("TOPRIGHT", 0, -218)
	form.seats:SetWidth(150)
	form.need = {}
	for i, role in ipairs(ns.Groups.ROLES) do
		local x = (i - 1) * 84
		local icon = form:CreateTexture(nil, "ARTWORK")
		icon:SetSize(20, 20)
		icon:SetPoint("TOPLEFT", x, -233)
		icon:SetTexture(Views.ROLE_ICON[role])
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		local box = UI.Input(form, 44, 2)
		box:SetPoint("TOPLEFT", x + 24, -232)
		Numeric(box, 2)
		box:SetScript("OnTextChanged", function() RenderSeats() end)
		UI.TextTip(box, L["GROUPS_ROLE_" .. role:upper() .. "_CAP"], L.RAIDS_FIELD_NEED_TIP)
		form.need[role] = box
	end

	UI.Label(form, 0, 266, L.GROUPS_FIELD_MIN, "GameFontDisableSmall")
	form.min = UI.Input(form, 68, 2)
	form.min:SetPoint("TOPLEFT", 0, -280)
	Numeric(form.min, 2)
	Placeholder(form.min, L.RAIDS_FIELD_ANY)
	UI.Label(form, 84, 266, L.GROUPS_FIELD_ILVL, "GameFontDisableSmall")
	form.ilvl = UI.Input(form, 68, 3)
	form.ilvl:SetPoint("TOPLEFT", 84, -280)
	Numeric(form.ilvl, 3)
	Placeholder(form.ilvl, L.RAIDS_FIELD_ANY)
	UI.TextTip(form.ilvl, L.GROUPS_FIELD_ILVL, L.GROUPS_FIELD_ILVL_TIP)
	UI.Label(form, 168, 266, L.GROUPS_FIELD_NOTE, "GameFontDisableSmall")
	form.note = UI.Input(form, sideW - 168, Codec.GROUP_NOTE)
	form.note:SetPoint("TOPLEFT", 168, -280)

	-- Состав принятым: по умолчанию его видит только автор.
	form.open = CreateFrame("CheckButton", nil, form, "UICheckButtonTemplate")
	form.open:SetSize(24, 24)
	form.open:SetPoint("TOPLEFT", -4, -305)
	form.openLabel = UI.FS(form, "GameFontHighlightSmall")
	form.openLabel:SetPoint("LEFT", form.open, "RIGHT", 2, 0)
	form.openLabel:SetText(L.RAIDS_FIELD_OPEN)
	UI.TextTip(form.open, L.RAIDS_FIELD_OPEN, L.RAIDS_FIELD_OPEN_TIP)

	form.hint = UI.Label(form, 0, 333, L.RAIDS_FORM_HINT, "GameFontDisableSmall")

	-- Tab — по полям сверху вниз.
	local order = Boxes()
	for i, box in ipairs(order) do
		local nextBox = order[i % #order + 1]
		box:SetScript("OnTabPressed", function() nextBox:SetFocus() end)
	end

	form.submit = UI.Button(form, L.RAIDS_SUBMIT, 150, "raid submit", Submit)
	form.submit:SetPoint("BOTTOMLEFT", 0, 2)
	form.cancel = UI.Button(form, L.GROUPS_CANCEL, 110, "raid form cancel", function()
		ClearFocus()
		draft = nil
		state = #Raids.Mine() > 0 and "view" or nil
		onChange()
	end)
	form.cancel:SetPoint("BOTTOMRIGHT", 0, 2)
end

-- Календарь месяца draft.month: клетки с числами дней, неделя — строка с понедельника; день, который
-- нельзя выбрать, серый и с подсказкой почему.
local function RenderDays()
	local year, month = draft.month.year, draft.month.month
	local lead = (date("*t", Noon(year, month, 1)).wday + 5) % 7
	local last, open = MonthDays(year, month), OpenDays()
	for i, cell in ipairs(form.cells) do
		local d = i - lead
		if d >= 1 and d <= last then
			cell.day = Offset(year, month, d)
			cell.open = cell.day >= 0 and cell.day < open
			cell.label:SetText(tostring(d))
			UI.Mark(cell, cell.open and cell.day == draft.day)
			if not cell.open then cell.label:SetTextColor(0.45, 0.45, 0.45) end
			cell.today:SetShown(cell.day == 0)
			cell.tip = not cell.open and UI.TipText(L.RAIDS_DAY_CLOSED, L.RAIDS_DAY_CLOSED_TIP) or nil
			cell:Show()
		else
			cell.day, cell.open = nil, nil
			cell:Hide()
		end
	end
	form.month:SetText(L.RAIDS_MONTH_TITLE:format(L.RAIDS_MONTH[month], year))
	local before = date("*t", Noon(year, month - 1, 1))
	local after = date("*t", Noon(year, month + 1, 1))
	form.prev:SetEnabled(MonthOpen(before.year, before.month))
	form.next:SetEnabled(MonthOpen(after.year, after.month))
end

local function RenderForm()
	form.title:SetText(draft.edit and L.RAIDS_FORM_EDIT or L.RAIDS_FORM_NEW)
	RenderDays()
	RenderServer()
	for _, chip in ipairs(form.caps) do UI.Mark(chip, chip.cap == draft.cap) end
	RenderSeats()
	form.submit:SetText(draft.edit and L.RAIDS_SAVE or L.RAIDS_SUBMIT)
end

---------------------------------------------------------------------------
-- Свой рейд
---------------------------------------------------------------------------
local function IconButton(parent, texture, where, fn)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(ICON_W, ICON_W)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetAllPoints()
	b.icon:SetTexture(texture)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.25)
	b:SetScript("OnClick", function(self) ns.SafeCall("raids: " .. where, fn, self) end)
	UI.Tip(b, nil)
	return b
end

local function Decided(ok, why, arg)
	if not ok and why then Say(why, arg) end
end

local function Role(role)
	return L["GROUPS_ROLE_" .. role:upper() .. "_CAP"]
end

-- Меню значка роли у принятого: остальные роли, о неотмеченных самим игроком сказано.
local function RoleMenu(b, it)
	local id, items, marked = current, {}, {}
	for _, role in ipairs(it.roles or {}) do marked[role] = true end
	for _, role in ipairs(ns.Groups.ROLES) do
		if role ~= it.as then
			items[#items + 1] = {
				text = marked[role] and Role(role) or L.RAIDS_ROLE_UNMARKED:format(Role(role)),
				fn = function() Decided(Raids.SetRole(id, it.key, role)) end,
			}
		end
	end
	UI.Menu(b, L.RAIDS_ROLE_SET, items)
end

-- Все действия над игроком своего рейда в меню правого щелчка: те же, что кнопки строки, приглашение в
-- группу, снаряжение и шёпот.
local function PlayerMenu(r)
	local it, id = r.it, current
	local items = {}
	local function Add(text, fn, off) items[#items + 1] = { text = text, fn = fn, off = off } end
	if it.kind == "pending" then
		for _, role in ipairs(it.roles or {}) do
			Add(L.RAIDS_ACCEPT_AS:format(Role(role)), function() Decided(Raids.Accept(id, it.key, role)) end)
		end
		Add(L.RAIDS_DECLINE, function() Raids.Decline(id, it.key) end)
		Add(L.RAIDS_BAN, function() Raids.Ban(id, it.key) end)
	elseif it.kind == "accepted" then
		for _, role in ipairs(ns.Groups.ROLES) do
			if role ~= it.as then
				Add(L.RAIDS_MENU_ROLE:format(Role(role)), function() Decided(Raids.SetRole(id, it.key, role)) end)
			end
		end
		Add(L.RAIDS_REMOVE, function() Raids.Decline(id, it.key) end)
		Add(L.RAIDS_BAN, function() Raids.Ban(id, it.key) end)
	elseif it.kind == "banned" then
		Add(L.RAIDS_MENU_UNBAN, function() Raids.Unban(id, it.key) end)
	end
	if it.kind ~= "banned" then
		-- Уже в группе или точно не в игре — пункт есть, но недоступен.
		Add(L.MENU_INVITE, function() ns.Groups.GameInvite(it.who) end, it.party or it.presence == "offline")
	end
	Add(L.MENU_INSPECT, function() UI.Inspect({ name = it.who, guild = it.guild, class = it.class, level = it.level }) end)
	Add(L.MENU_WHISPER, function() UI.Whisper(it.who) end)
	UI.Menu(r, Views.Name(it.who, it.class), items)
end

-- Строка игрока: имя с ролями, ниже — гильдия, уровень, ilvl и в игре ли. Справа — кнопки по виду
-- строки (Views.RaidViewRows). Щелчок — снаряжение, Shift — шёпот, правый щелчок — меню.
local function PlayerRow(i)
	local r = playerRows[i]
	if r then return r end
	r = CreateFrame("Button", nil, view.child)
	r:SetSize(sideW - 26, PLAYER_H)
	local bg = r:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(1, 1, 1, 0.03)
	local hl = r:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.07)
	r.name = UI.FS(r, "GameFontHighlightSmall")
	r.name:SetPoint("TOPLEFT", 4, -3)
	r.info = UI.FS(r, "GameFontHighlightSmall")
	r.info:SetPoint("BOTTOMLEFT", 4, 3)
	for _, fs in ipairs({ r.name, r.info }) do
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end
	-- Принять ролью — значки ролей на зелёном.
	r.accept = {}
	for _, role in ipairs(ns.Groups.ROLES) do
		local b = IconButton(r, Views.ROLE_ICON[role], "accept", function()
			if r.it then Decided(Raids.Accept(current, r.it.key, role)) end
		end)
		b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		local green = b:CreateTexture(nil, "BACKGROUND")
		green:SetPoint("TOPLEFT", -1, 1)
		green:SetPoint("BOTTOMRIGHT", 1, -1)
		green:SetColorTexture(0.2, 0.8, 0.2, 0.45)
		b.tip = UI.TipText(L.RAIDS_ACCEPT_AS:format(L["GROUPS_ROLE_" .. role:upper() .. "_CAP"]), L.RAIDS_ACCEPT_TIP)
		r.accept[role] = b
	end
	-- Роль принятого: щелчок — выбрать другую.
	r.role = IconButton(r, nil, "role", function(self)
		if r.it then RoleMenu(self, r.it) end
	end)
	r.role.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	r.decline = IconButton(r, DECLINE_ICON, "decline", function()
		if r.it then Raids.Decline(current, r.it.key) end
	end)
	r.ban = IconButton(r, BAN_ICON, "ban", function()
		if r.it then Raids.Ban(current, r.it.key) end
	end)
	r.ban.tip = UI.TipText(L.RAIDS_BAN, L.RAIDS_BAN_TIP)
	r.unban = UI.Button(r, L.RAIDS_UNBAN, 74, "raid unban", function()
		if r.it then Raids.Unban(current, r.it.key) end
	end)
	r.unban:SetHeight(20)
	UI.TextTip(r.unban, L.RAIDS_UNBAN, L.RAIDS_UNBAN_TIP)
	r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	r:SetScript("OnClick", function(self, button)
		local it = self.it
		if not it then return end
		if button == "RightButton" then
			ns.SafeCall("raids: menu", PlayerMenu, self)
		elseif UI.Shift() then
			ns.SafeCall("raids: whisper", UI.Whisper, it.who)
		else
			ns.SafeCall("raids: inspect", UI.Inspect, { name = it.who, guild = it.guild, class = it.class, level = it.level })
		end
	end)
	UI.Tip(r, nil)
	playerRows[i] = r
	return r
end

-- Кнопки строки справа налево; возвращает ширину, которую они заняли.
local function PlaceButtons(r, buttons)
	local x = 2
	for i = #buttons, 1, -1 do
		local b = buttons[i]
		b:ClearAllPoints()
		b:SetPoint("RIGHT", r, "RIGHT", -x, 0)
		b:Show()
		x = x + (b == r.unban and 74 or ICON_W) + 3
	end
	return x
end

local function RenderPlayer(r, it)
	r.it, r.tip = it, it.tip
	r.name:SetText(it.name)
	r.info:SetText(it.info or "")
	for _, b in pairs(r.accept) do b:Hide() end
	r.role:Hide()
	r.decline:Hide()
	r.ban:Hide()
	r.unban:Hide()
	local buttons = {}
	if it.kind == "pending" then
		for _, role in ipairs(it.roles or {}) do buttons[#buttons + 1] = r.accept[role] end
	end
	if it.kind == "pending" or it.kind == "accepted" then
		local accepted = it.kind == "accepted"
		if accepted and it.as then
			r.role.icon:SetTexture(Views.ROLE_ICON[it.as])
			r.role.tip = UI.TipText(L.RAIDS_ROLE_SET, L.RAIDS_ROLE_SET_TIP:format(ns.Groups.RoleText({ [it.as] = 1 })))
			buttons[#buttons + 1] = r.role
		end
		r.decline.tip = UI.TipText(accepted and L.RAIDS_REMOVE or L.RAIDS_DECLINE, accepted and L.RAIDS_REMOVE_TIP or L.RAIDS_DECLINE_TIP)
		buttons[#buttons + 1] = r.decline
		buttons[#buttons + 1] = r.ban
	elseif it.kind == "banned" then
		buttons[#buttons + 1] = r.unban
	end
	local used = PlaceButtons(r, buttons)
	local w = sideW - 26 - used - 6
	r.name:SetWidth(w)
	r.info:SetWidth(w)
end

-- Заголовок раздела, у состава и прошлого состава — с кнопкой «Позвать».
local function HeaderRow(i)
	local h = headerRows[i]
	if h then return h end
	h = CreateFrame("Frame", nil, view.child)
	h:SetSize(sideW - 26, HEADER_H)
	h:EnableMouse(true)
	h.text = UI.FS(h, "GameFontNormal")
	h.text:SetPoint("BOTTOMLEFT", 2, 3)
	h.text:SetWidth(sideW - 26 - 126)
	if h.text.SetWordWrap then h.text:SetWordWrap(false) end
	local line = h:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 1, 1, 0.12)
	line:SetHeight(1)
	line:SetPoint("BOTTOMLEFT", 0, 0)
	line:SetPoint("BOTTOMRIGHT", 0, 0)
	h.call = UI.Button(h, "", 120, "raid call", function()
		local n = h.it and (h.it.call == "signups" and Raids.CallSignups(current) or Raids.CallRoster(current)) or 0
		if n > 0 then ns.Print(L.RAIDS_CALLED, n) end
	end)
	h.call:SetHeight(18)
	h.call:SetPoint("BOTTOMRIGHT", 0, 2)
	UI.Tip(h, nil)
	UI.Tip(h.call, nil)
	-- Пояснение раздела — за значком «?» сразу после названия (у надписи ширина постоянная).
	h.help = ns.UI.Help(h)
	headerRows[i] = h
	return h
end

-- Раздел пуст: что в нём будет.
local function NoneRow(i)
	local n = noneRows[i]
	if n then return n end
	n = UI.FS(view.child, "GameFontDisableSmall")
	n:SetWidth(sideW - 30)
	noneRows[i] = n
	return n
end

-- Вкладка своего рейда (raid — его номер) или «+ Новый» (raid false).
local function Tab(i)
	local t = tabs[i]
	if t then return t end
	t = UI.Chip(view, "", "raid tab", function(self)
		if self.raid then
			current, confirmAt = self.raid, nil
			onChange()
		else
			Pane.New()
		end
	end)
	UI.Tip(t, nil)
	tabs[i] = t
	return t
end

local function BuildView()
	view = CreateFrame("Frame", nil, frame)
	view:SetAllPoints(frame)
	view.name = UI.Label(view, 0, 28, nil, "GameFontHighlight")
	if view.name.SetWordWrap then view.name:SetWordWrap(false) end
	view.when = UI.Label(view, 0, 46, nil, "GameFontHighlightSmall")
	view.info = UI.Label(view, 0, 62, nil, "GameFontHighlightSmall")
	view.save = UI.Label(view, 0, 78, nil, "GameFontDisableSmall")
	view.note = UI.Label(view, 0, 94, nil, "GameFontDisableSmall")
	if view.note.SetMaxLines then view.note:SetMaxLines(1) end
	-- Ждущие, состав, кому закрыта запись и прошлый состав — одним списком с прокруткой, разделами.
	view.scroll = CreateFrame("ScrollFrame", nil, view, "UIPanelScrollFrameTemplate")
	view.scroll:SetPoint("TOPLEFT", 0, -110)
	view.scroll:SetPoint("BOTTOMRIGHT", -24, 30)
	view.child = CreateFrame("Frame", nil, view.scroll)
	view.child:SetSize(sideW - 26, 10)
	view.scroll:SetScrollChild(view.child)

	-- Три кнопки внизу во всю ширину панели, как у своего объявления.
	view.edit = UI.Button(view, L.RAIDS_EDIT, 104, "raid edit", function()
		OpenForm(current)
		onChange()
	end)
	view.edit:SetPoint("BOTTOMLEFT", 0, 2)
	view.cancel = UI.Button(view, L.RAIDS_CANCEL, 112, "raid cancel", function()
		local now = ns.Now()
		if confirmAt and now - confirmAt <= CONFIRM then
			confirmAt = nil
			Raids.Cancel(current)
			current = nil
			onChange()
			return
		end
		confirmAt = now
		onChange()
		ns.After(CONFIRM + 0.1, "raid cancel confirm", function() onChange() end)
	end)
	view.cancel:SetPoint("BOTTOMLEFT", view.edit, "BOTTOMRIGHT", 4, 0)
	UI.TextTip(view.cancel, L.RAIDS_CANCEL, L.RAIDS_CANCEL_TIP)
	view.close = UI.Button(view, L.RAIDS_CLOSE, 104, "raid close", function() Pane.Close() end)
	view.close:SetPoint("BOTTOMRIGHT", 0, 2)
end

-- Вкладки делят ширину панели: при четырёх-пяти рейдах они уже и подписаны только днём, время — в
-- подсказке.
local function RenderTabs()
	local mine, list = Raids.Mine(), {}
	local new = #mine < Raids.MyLimit() and Raids.CanPlan()
	local free = sideW - (new and NEW_TAB_W + 3 or 0) - 3 * math.max(0, #mine - 1)
	local w = math.min(TAB_W, math.floor(free / math.max(1, #mine)))
	for i, raid in ipairs(mine) do
		local t = Tab(i)
		t.raid = raid.id
		t.label:SetText(Views.RaidTab(raid, w < TAB_FULL))
		t.w = w
		t:SetSize(w, 20)
		t.tip = UI.TipText(raid.title, Views.RaidTimes(raid.start))
		UI.Mark(t, raid.id == current)
		t:Show()
		list[#list + 1] = t
	end
	local n = #mine
	if new then
		n = n + 1
		local t = Tab(n)
		t.raid = false
		t.label:SetText(L.RAIDS_NEW_TAB)
		t.w = NEW_TAB_W
		t:SetSize(NEW_TAB_W, 20)
		t.tip = UI.TipText(L.RAIDS_NEW_TAB, L.RAIDS_NEW_TAB_TIP)
		UI.Mark(t, false)
		t:Show()
		list[#list + 1] = t
	end
	for i = n + 1, #tabs do tabs[i]:Hide() end
	UI.PlaceRow(view, list, 0, 2, 3)
end

local function RenderView(raid)
	RenderTabs()
	local id = raid.id
	view.name:SetText(raid.title)
	view.when:SetText(Views.RaidTimes(raid.start) .. ", " .. Views.RaidIn(raid.start))
	local need = Views.GroupRoles(Raids.Left(id), true)
	view.info:SetText(L.RAIDS_MINE_INFO:format(Raids.Size(id), raid.cap) .. (need ~= "" and ("  " .. need) or ""))
	local lock = raid.lock
	view.save:SetText(lock and L.RAIDS_MY_SAVE:format(lock.progress, lock.total) or L.RAIDS_MY_SAVE_NONE)
	view.note:SetText(raid.note)
	local waiting = confirmAt and ns.Now() - confirmAt <= CONFIRM
	if not waiting then confirmAt = nil end
	view.cancel:SetText(waiting and L.RAIDS_CANCEL_SURE or L.RAIDS_CANCEL)

	local y, headers, players, nones = 0, 0, 0, 0
	for _, it in ipairs(Views.RaidViewRows(id)) do
		if it.header then
			if headers > 0 then y = y + SECTION_GAP end
			headers = headers + 1
			local h = HeaderRow(headers)
			h.it = it
			h.text:SetText(it.header)
			h.tip = it.tip and UI.TipText(it.header, it.tip) or nil
			h.help.tip = h.tip
			h.help:SetShown(it.tip ~= nil)
			if it.tip then
				local textW = math.min(UI.TextWidth(h.text, it.header), sideW - 26 - 126)
				h.help:ClearAllPoints()
				h.help:SetPoint("LEFT", h.text, "LEFT", math.ceil(textW) + 6, 0)
			end
			local signups = it.call == "signups"
			h.call:SetShown(it.call ~= nil)
			h.call:SetText(signups and L.RAIDS_CALL_SIGNUPS or L.RAIDS_CALL)
			h.call.tip = UI.TipText(signups and L.RAIDS_CALL_SIGNUPS or L.RAIDS_CALL, signups and L.RAIDS_CALL_SIGNUPS_TIP or L.RAIDS_CALL_TIP)
			h.call:SetEnabled(it.any == true)
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", view.child, "TOPLEFT", 0, -y)
			h:Show()
			y = y + HEADER_H + 2
		elseif it.none then
			nones = nones + 1
			local n = NoneRow(nones)
			n:SetText(it.none)
			n:ClearAllPoints()
			n:SetPoint("TOPLEFT", view.child, "TOPLEFT", 2, -y)
			n:Show()
			y = y + NONE_H
		else
			players = players + 1
			local r = PlayerRow(players)
			RenderPlayer(r, it)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", view.child, "TOPLEFT", 0, -y)
			r:Show()
			y = y + PLAYER_H + 2
		end
	end
	for i = headers + 1, #headerRows do headerRows[i]:Hide() end
	for i = players + 1, #playerRows do playerRows[i]:Hide() end
	for i = nones + 1, #noneRows do noneRows[i]:Hide() end
	view.child:SetHeight(math.max(y, 10))
end

---------------------------------------------------------------------------
-- Чужой рейд
---------------------------------------------------------------------------
-- Строка состава: значок роли и имя. Щелчок — снаряжение, Shift — шёпот.
local function ListRow(i)
	local r = listRows[i]
	if r then return r end
	r = CreateFrame("Button", nil, card.listChild)
	r:SetSize(sideW - 26, LIST_ROW_H)
	r:SetPoint("TOPLEFT", 0, -(i - 1) * LIST_ROW_H)
	local hl = r:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.07)
	r.icon = r:CreateTexture(nil, "ARTWORK")
	r.icon:SetSize(14, 14)
	r.icon:SetPoint("LEFT", 2, 0)
	r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	r.name = UI.FS(r, "GameFontHighlightSmall")
	r.name:SetPoint("LEFT", 22, 0)
	r.name:SetWidth(sideW - 26 - 24)
	if r.name.SetWordWrap then r.name:SetWordWrap(false) end
	r:SetScript("OnClick", function(self)
		local it = self.it
		if not it then return end
		if UI.Shift() then
			ns.SafeCall("raids: whisper", UI.Whisper, it.who)
		else
			ns.SafeCall("raids: inspect", UI.Inspect, { name = it.who, class = it.class })
		end
	end)
	UI.Tip(r, nil)
	listRows[i] = r
	return r
end

-- Подробности: куда, когда, кто собирает (щелчок — снаряжение, Shift — шёпот), состав и кого ищут,
-- требования, сохранение, примечание и моя запись — строками подряд, пустые места не занимают. Внизу —
-- мои роли (пока можно записаться), «Записаться» или «Выписаться», «Шепнуть» и «Закрыть». У принятого на
-- месте ролей и выше — состав с прокруткой, если автор его открыл.
local function BuildCard()
	card = CreateFrame("Frame", nil, frame)
	card:SetAllPoints(frame)
	UI.Label(card, 0, 4, L.RAIDS_CARD, "GameFontNormal")
	card.title = UI.Label(card, 0, 26, nil, "GameFontHighlight")
	card.when = UI.Label(card, 0, 46, nil, "GameFontHighlightSmall")
	for _, fs in ipairs({ card.title, card.when }) do
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end
	card.author = CreateFrame("Button", nil, card)
	card.author:SetSize(sideW, 18)
	card.author:SetPoint("TOPLEFT", 0, -62)
	card.author.text = UI.FS(card.author, "GameFontHighlightSmall")
	card.author.text:SetPoint("LEFT", 0, 0)
	card.author.text:SetWidth(sideW)
	if card.author.text.SetWordWrap then card.author.text:SetWordWrap(false) end
	local hl = card.author:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.07)
	card.author:SetScript("OnClick", function()
		local e = cardKey and Raids.Get(cardKey)
		if not e then return end
		if UI.Shift() then
			ns.SafeCall("raids: whisper", UI.Whisper, e.name)
		else
			ns.SafeCall("raids: inspect", UI.Inspect, { name = e.name, guild = e.guild, class = e.class, level = e.level })
		end
	end)
	UI.Tip(card.author, function(tt)
		local e = cardKey and Raids.Get(cardKey)
		if not e then return end
		tt:AddLine(Views.Name(e.name, e.class))
		local _, lead = Views.RaidLead(e)
		if lead then tt:AddLine(lead, 0.8, 0.8, 0.8, true) end
		tt:AddLine(L.GROUPS_TIP_INSPECT, 0.5, 0.83, 0.76)
		tt:AddLine(L.GROUPS_TIP_WHISPER, 0.5, 0.83, 0.76)
	end)
	card.lines = {}
	for _, k in ipairs({ "size", "req", "save", "note", "open", "signup", "why", "heard", "status", "listHeader", "listStatus" }) do
		local font = (k == "note" or k == "open" or k == "why" or k == "heard" or k == "listStatus") and "GameFontDisableSmall"
			or (k == "signup" or k == "listHeader") and "GameFontNormalSmall" or "GameFontHighlightSmall"
		local fs = UI.FS(card, font)
		fs:SetWidth(sideW)
		card[k] = fs
	end
	-- Длинное примечание и пояснение — не больше двух строк: ниже стоят роли и кнопки.
	for _, fs in ipairs({ card.note, card.why, card.save }) do
		if fs.SetMaxLines then fs:SetMaxLines(2) end
	end
	card.list = CreateFrame("ScrollFrame", nil, card, "UIPanelScrollFrameTemplate")
	card.listChild = CreateFrame("Frame", nil, card.list)
	card.listChild:SetSize(sideW - 26, 10)
	card.list:SetScrollChild(card.listChild)
	-- Мои роли: с ними уйдёт запись. Те же, что в «Моих ролях» на панели «Групп».
	card.rolesLabel = UI.FS(card, "GameFontNormalSmall")
	card.rolesLabel:SetPoint("BOTTOMLEFT", 0, 58)
	card.rolesLabel:SetText(L.GROUPS_MY_ROLES)
	card.roles = UI.RoleChips(card)
	local x = 0
	for _, chip in ipairs(card.roles) do
		chip:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", x, 30)
		x = x + chip.w + 6
		UI.TextTip(chip, L.GROUPS_MY_ROLES, L.RAIDS_CARD_ROLES_TIP)
	end
	-- Три кнопки внизу во всю ширину панели: 104 + 4 + 112 + 4 + 104.
	card.act = UI.Button(card, L.GROUPS_APPLY, 104, "raid card act", function()
		local c = cardKey and Views.RaidCard(cardKey)
		if c and c.action then Pane.Act({ action = c.action, key = cardKey }) end
	end)
	card.act:SetPoint("BOTTOMLEFT", 0, 2)
	card.whisper = UI.Button(card, L.RAIDS_CARD_WHISPER, 112, "raid card whisper", function()
		local e = cardKey and Raids.Get(cardKey)
		if e then UI.Whisper(e.name) end
	end)
	card.whisper:SetPoint("BOTTOMLEFT", card.act, "BOTTOMRIGHT", 4, 0)
	card.close = UI.Button(card, L.RAIDS_CLOSE, 104, "raid card close", function() Pane.Close() end)
	card.close:SetPoint("BOTTOMRIGHT", 0, 2)
end

local function RenderCard()
	Raids.WantRoster(cardKey)
	local c = Views.RaidCard(cardKey)
	if not c then return end
	card.title:SetText(c.title)
	card.when:SetText(c.when)
	card.author.text:SetText(c.author)
	local y = 84
	local function Line(fs, text, gap)
		if not text or text == "" then
			fs:Hide()
			return
		end
		y = y + (gap or 0)
		fs:SetText(text)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", card, "TOPLEFT", 0, -y)
		fs:Show()
		y = y + math.max(14, fs:GetStringHeight() or 14) + 2
	end
	Line(card.size, c.size .. "   " .. c.need)
	Line(card.req, c.req)
	Line(card.save, c.save)
	Line(card.note, c.note, 4)
	Line(card.open, c.open, 4)
	Line(card.signup, c.signup, 8)
	Line(card.why, c.why)
	Line(card.heard, c.heard)
	Line(card.status, c.status, 8)
	local list = c.list
	Line(card.listHeader, list and list.header, 10)
	Line(card.listStatus, list and list.status)
	local people = list and list.people or {}
	for i, it in ipairs(people) do
		local r = ListRow(i)
		r.it, r.tip = it, it.tip
		r.name:SetText(it.name)
		r.icon:SetShown(it.as ~= nil)
		if it.as then r.icon:SetTexture(Views.ROLE_ICON[it.as]) end
		r:Show()
	end
	for i = #people + 1, #listRows do listRows[i]:Hide() end
	card.list:SetShown(#people > 0)
	if #people > 0 then
		card.list:ClearAllPoints()
		card.list:SetPoint("TOPLEFT", 0, -(y + 2))
		card.list:SetPoint("BOTTOMRIGHT", -24, 30)
		card.listChild:SetHeight(#people * LIST_ROW_H)
	end
	local roles = c.action == "signup"
	card.rolesLabel:SetShown(roles)
	for _, chip in ipairs(card.roles) do chip:SetShown(roles) end
	if roles then UI.MarkRoles(card.roles) end
	card.act:SetText(c.actionText or L.GROUPS_APPLY)
	card.act:SetEnabled(c.action ~= nil)
end

---------------------------------------------------------------------------
-- Панель
---------------------------------------------------------------------------
-- Панель рейда на месте правой панели «Групп»; onChange — перерисовать вкладку.
function Pane.Build(parent, width, changed)
	sideW, onChange = width, changed
	frame = CreateFrame("Frame", nil, parent)
	frame:SetAllPoints(parent)
	BuildForm()
	BuildView()
	BuildCard()
	frame:Hide()
	Pane.frames = {
		frame = frame, form = form, view = view, card = card, headers = headerRows, players = playerRows, nones = noneRows,
		tabs = tabs, list = listRows, width = sideW,
	}
	return frame
end

-- Открыта ли панель. Свой рейд отменён или прошёл — в виде следующий, своих нет — панель закрыта;
-- чужого рейда в подробностях больше нет — тоже.
function Pane.Shown()
	if state == "card" and not (cardKey and Raids.Get(cardKey)) then state, cardKey = nil, nil end
	if state == "view" and not (current and Raids.MyRaid(current)) then
		local first = Raids.Mine()[1]
		current = first and first.id or nil
		if not current then state = nil end
	end
	return state ~= nil
end

function Pane.State()
	return Pane.Shown() and state or nil
end

-- Какой свой рейд в виде.
function Pane.Current()
	return Pane.State() == "view" and current or nil
end

-- Свой рейд id, а без него — показанный раньше или первый; своих нет — форма нового.
function Pane.Open(id)
	if not frame then return end
	confirmAt = nil
	local mine = Raids.Mine()
	if id and Raids.MyRaid(id) then
		current = id
	elseif not (current and Raids.MyRaid(current)) then
		current = mine[1] and mine[1].id or nil
	end
	if current then
		ClearFocus()
		draft, state = nil, "view"
	elseif Raids.CanPlan() then
		OpenForm(nil)
	else
		Say("rights")
		return
	end
	onChange()
end

-- Подробности чужого рейда key (Raids.Key) с доски.
function Pane.Preview(key)
	if not frame or not Raids.Get(key) then return end
	ClearFocus()
	cardKey, draft, confirmAt, state = key, nil, nil, "card"
	onChange()
end

-- Какой чужой рейд в подробностях.
function Pane.Card()
	return Pane.State() == "card" and cardKey or nil
end

-- Форма ещё одного рейда.
function Pane.New()
	if not frame then return end
	if not Raids.CanPlan() then return Say("rights") end
	local limit = Raids.MyLimit()
	if #Raids.Mine() >= limit then return Say("limit", limit) end
	confirmAt = nil
	OpenForm(nil)
	onChange()
end

-- Кнопка в строке рейда на доске (Views: action "signup" или "leave").
function Pane.Act(it)
	if it.action == "signup" then
		local ok, why, arg = Raids.SignUp(it.key)
		if not ok then Say(why, arg) end
	elseif it.action == "leave" then
		Raids.Leave(it.key)
	end
end

function Pane.Close(quiet)
	ClearFocus()
	state, draft, confirmAt, cardKey = nil, nil, nil, nil
	if not quiet and onChange then onChange() end
end

function Pane.Render()
	if not frame or not Pane.Shown() then return end
	form:SetShown(state == "form")
	view:SetShown(state == "view")
	card:SetShown(state == "card")
	if state == "form" then
		RenderForm()
	elseif state == "card" then
		RenderCard()
	else
		RenderView(Raids.MyRaid(current))
	end
end
