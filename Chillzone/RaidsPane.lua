-- Chillzone: расписание рейдов на вкладке «Группы» (логика — Raids.lua). Панель встаёт на место
-- правой панели «Групп», как осмотр снаряжения: форма нового рейда или правки и свой рейд — когда
-- сбор, сохранение, записавшиеся («Позвать всех», крестик вычёркивает) и прошлый состав
-- («Позвать в сети»). Открывают её кнопка «Запланировать рейд» или «Мой рейд» справа на «Группах»
-- и щелчок по своему рейду на доске. Кнопки «Записаться» и «Выписаться» в строке рейда на доске
-- ведёт Pane.Act.
--
-- Время сбора игрок задаёт по своим часам: день из двух недель вперёд и часы с минутами. В рейд
-- уходит серверное время (time() от местной даты), каждый получатель показывает его по своим часам.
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

local DAY_W, DAY_ROW = 44, 7
local HEADER_H, MEMBER_H, NONE_H, SECTION_GAP = 22, 18, 40, 8 -- списки «Моего рейда»
local CONFIRM = 5 -- секунд на второе нажатие «Отменить рейд»

local frame, form, view, onChange, sideW
local state -- nil, "form" или "view"
local draft -- что в форме не лежит в полях ввода: { edit, day, cap, roles }
local confirmAt -- первое нажатие «Отменить рейд»
local headerRows, memberRows, noneRows = {}, {}, {}

---------------------------------------------------------------------------
-- Время
---------------------------------------------------------------------------
-- День day от сегодня (0 — сегодня) по часам игрока, в hour:minute — серверное время.
local function StartOf(day, hour, minute)
	local t = date("*t", ns.ServerTime())
	return time({ year = t.year, month = t.month, day = t.day + day, hour = hour, min = minute, sec = 0 })
end

local function Say(why, arg)
	ns.Print("%s", Views.RaidWhy(why, arg))
end

---------------------------------------------------------------------------
-- Форма
---------------------------------------------------------------------------
local function ClearFocus()
	if not form then return end
	for _, box in ipairs({ form.name, form.hour, form.minute, form.min, form.ilvl, form.note }) do box:ClearFocus() end
end

local function OpenForm()
	local mine = Raids.Mine()
	local edit = mine ~= nil
	local day, hour, minute = 1, 20, 0
	if edit then
		local t = date("*t", mine.start)
		day, hour, minute = Views.RaidDay(mine.start), t.hour, t.min
	else
		-- До вечера ещё есть время — сегодня, иначе завтра.
		local now = date("*t", ns.ServerTime())
		if now.hour < 18 then day = 0 end
	end
	draft = {
		edit = edit, day = day, cap = edit and mine.cap or 40,
		roles = edit and { t = mine.roles.t, h = mine.roles.h, d = mine.roles.d } or { t = 2, h = 8, d = 30 },
	}
	form.name:SetText(edit and mine.title or "")
	form.hour:SetText(("%02d"):format(hour))
	form.minute:SetText(("%02d"):format(minute))
	form.min:SetText(edit and mine.min > 0 and tostring(mine.min) or "")
	form.ilvl:SetText(edit and (mine.minIlvl or 0) > 0 and tostring(mine.minIlvl) or "")
	form.note:SetText(edit and mine.note or "")
	state = "form"
end

local function Submit()
	if not draft then return end
	local hour = tonumber(form.hour:GetText())
	local text = form.minute:GetText()
	local minute = tonumber(text ~= "" and text or "0")
	if not hour or hour > 23 or not minute or minute > 59 then
		Say("time")
		return
	end
	local ok, why, arg = Raids.Plan({
		title = form.name:GetText(), start = StartOf(draft.day, hour, minute), cap = draft.cap, roles = draft.roles,
		min = tonumber(form.min:GetText()) or 0, minIlvl = tonumber(form.ilvl:GetText()) or 0, note = form.note:GetText(),
	})
	if not ok then
		Say(why, arg)
		return
	end
	ClearFocus()
	draft, state = nil, "view"
	onChange()
end

local function Numeric(box, letters)
	if box.SetNumeric then box:SetNumeric(true) end
	if box.SetMaxLetters then box:SetMaxLetters(letters) end
end

local function BuildForm()
	form = CreateFrame("Frame", nil, frame)
	form:SetAllPoints(frame)
	form.title = UI.Label(form, 0, 4, nil, "GameFontNormal")

	UI.Label(form, 0, 26, L.RAIDS_FIELD_TITLE, "GameFontDisableSmall")
	form.name = UI.Input(form, sideW, Codec.GROUP_TITLE)
	form.name:SetPoint("TOPLEFT", 0, -40)
	UI.TextTip(form.name, L.RAIDS_FIELD_TITLE, L.RAIDS_FIELD_TITLE_TIP)

	-- Дни — две недели рядами по семь; подписи (день недели и число) — при показе формы.
	UI.Label(form, 0, 68, L.RAIDS_FIELD_DAY, "GameFontDisableSmall")
	form.days = {}
	-- Сегодня и дальше, пока сбор не дальше RAIDS_AHEAD; больше двух рядов не помещается.
	local days = math.max(1, math.min(2 * DAY_ROW, math.floor(C.RAIDS_AHEAD / 86400)))
	for d = 0, days - 1 do
		local chip = UI.Chip(form, "", "day", function()
			if draft then draft.day = d end
			onChange()
		end)
		chip.w = DAY_W
		chip:SetSize(DAY_W, 20)
		chip.day = d
		form.days[#form.days + 1] = chip
	end
	for row = 0, math.ceil(#form.days / DAY_ROW) - 1 do
		local chips = {}
		for i = row * DAY_ROW + 1, math.min(#form.days, (row + 1) * DAY_ROW) do chips[#chips + 1] = form.days[i] end
		UI.PlaceRow(form, chips, 0, 82 + row * 22, 3)
	end

	form.timeLabel = UI.Label(form, 0, 130, L.RAIDS_FIELD_TIME, "GameFontDisableSmall")
	form.hour = UI.Input(form, 34, 2)
	form.hour:SetPoint("TOPLEFT", 0, -144)
	Numeric(form.hour, 2)
	local colon = UI.FS(form, "GameFontHighlight", "CENTER")
	colon:SetPoint("LEFT", form.hour, "RIGHT", 0, 0)
	colon:SetWidth(10)
	colon:SetText(":")
	form.minute = UI.Input(form, 34, 2)
	form.minute:SetPoint("LEFT", colon, "RIGHT", 0, 0)
	Numeric(form.minute, 2)
	UI.TextTip(form.hour, L.RAIDS_FIELD_TIME, L.RAIDS_FIELD_TIME_TIP)
	UI.TextTip(form.minute, L.RAIDS_FIELD_TIME, L.RAIDS_FIELD_TIME_TIP)

	UI.Label(form, 118, 130, L.RAIDS_FIELD_CAP, "GameFontDisableSmall")
	form.caps = {}
	for _, cap in ipairs(Raids.CAPS) do
		local chip = UI.Chip(form, tostring(cap), "raid cap", function()
			if draft then draft.cap = cap end
			onChange()
		end)
		chip.w = math.max(chip.w, 30)
		chip:SetSize(chip.w, 20)
		chip.cap = cap
		form.caps[#form.caps + 1] = chip
	end
	UI.PlaceRow(form, form.caps, 118, 145, 3)

	UI.Label(form, 0, 172, L.GROUPS_FIELD_NEED, "GameFontDisableSmall")
	form.steppers = {}
	for _, role in ipairs(ns.Groups.ROLES) do
		form.steppers[#form.steppers + 1] = UI.Stepper(form, role,
			function() return draft and draft.roles[role] or 0 end,
			function(n) if draft then draft.roles[role] = n end end)
	end
	UI.PlaceRow(form, form.steppers, 0, 186, 9)

	UI.Label(form, 0, 214, L.GROUPS_FIELD_MIN, "GameFontDisableSmall")
	form.min = UI.Input(form, 44, 2)
	form.min:SetPoint("TOPLEFT", 0, -228)
	Numeric(form.min, 2)
	UI.Label(form, 60, 214, L.GROUPS_FIELD_ILVL, "GameFontDisableSmall")
	form.ilvl = UI.Input(form, 50, 3)
	form.ilvl:SetPoint("TOPLEFT", 60, -228)
	Numeric(form.ilvl, 3)
	UI.TextTip(form.ilvl, L.GROUPS_FIELD_ILVL, L.GROUPS_FIELD_ILVL_TIP)
	UI.Label(form, 126, 214, L.GROUPS_FIELD_NOTE, "GameFontDisableSmall")
	form.note = UI.Input(form, sideW - 126, Codec.GROUP_NOTE)
	form.note:SetPoint("TOPLEFT", 126, -228)
	form.name:SetScript("OnTabPressed", function() form.hour:SetFocus() end)
	form.hour:SetScript("OnTabPressed", function() form.minute:SetFocus() end)
	form.minute:SetScript("OnTabPressed", function() form.note:SetFocus() end)
	form.note:SetScript("OnTabPressed", function() form.name:SetFocus() end)

	form.submit = UI.Button(form, L.RAIDS_SUBMIT, 150, "raid submit", Submit)
	form.submit:SetPoint("BOTTOMLEFT", 0, 2)
	form.cancel = UI.Button(form, L.GROUPS_CANCEL, 110, "raid form cancel", function()
		ClearFocus()
		draft = nil
		state = Raids.Mine() and "view" or nil
		onChange()
	end)
	form.cancel:SetPoint("BOTTOMRIGHT", 0, 2)
end

local function RenderForm()
	form.title:SetText(draft.edit and L.RAIDS_FORM_EDIT or L.RAIDS_FORM_NEW)
	for _, chip in ipairs(form.days) do
		local t = date("*t", StartOf(chip.day, 12, 0))
		chip.label:SetText(L.RAIDS_DAY_CHIP:format(L.RAIDS_WEEKDAY[t.wday], t.day))
		UI.Mark(chip, chip.day == draft.day)
	end
	for _, chip in ipairs(form.caps) do UI.Mark(chip, chip.cap == draft.cap) end
	for _, s in ipairs(form.steppers) do s.Render() end
	form.submit:SetText(draft.edit and L.RAIDS_SAVE or L.RAIDS_SUBMIT)
end

---------------------------------------------------------------------------
-- Мой рейд
---------------------------------------------------------------------------
-- Строка игрока: записавшийся или из прошлого состава. Щелчок — шёпот, Shift — снаряжение.
local function MemberRow(i)
	local r = memberRows[i]
	if r then return r end
	r = CreateFrame("Button", nil, view.child)
	r:SetSize(sideW - 26, MEMBER_H)
	local hl = r:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.07)
	r.strike = CreateFrame("Button", nil, r, "UIPanelCloseButton")
	r.strike:SetSize(20, 20)
	r.strike:SetPoint("RIGHT", 2, 0)
	r.strike:SetScript("OnClick", function() if r.it then ns.SafeCall("raids: strike", Raids.Strike, r.it.key) end end)
	UI.TextTip(r.strike, L.RAIDS_STRIKE, L.RAIDS_STRIKE_TIP)
	r.name = UI.FS(r, "GameFontHighlightSmall")
	r.name:SetPoint("LEFT", 4, 0)
	r.name:SetWidth(sideW - 26 - 128)
	r.right = UI.FS(r, "GameFontDisableSmall", "RIGHT")
	r.right:SetPoint("RIGHT", -20, 0)
	r.right:SetWidth(104)
	for _, fs in ipairs({ r.name, r.right }) do
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end
	r:SetScript("OnClick", function(self)
		local it = self.it
		if not it then return end
		if UI.Shift() then
			ns.SafeCall("raids: inspect", UI.Inspect, { name = it.who, guild = it.guild, class = it.class, level = it.level })
		else
			ns.SafeCall("raids: whisper", UI.Whisper, it.who)
		end
	end)
	UI.Tip(r, nil)
	memberRows[i] = r
	return r
end

-- Заголовок раздела с кнопкой «Позвать»: у записавшихся — всех, у прошлого состава — кто в сети.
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
	h.call = UI.Button(h, "", 120, "raid call", function()
		local n = h.it and (h.it.call == "signups" and Raids.CallSignups() or Raids.CallRoster()) or 0
		if n > 0 then ns.Print(L.RAIDS_CALLED, n) end
	end)
	h.call:SetHeight(18)
	h.call:SetPoint("BOTTOMRIGHT", 0, 2)
	UI.Tip(h, nil)
	UI.Tip(h.call, nil)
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

local function BuildView()
	view = CreateFrame("Frame", nil, frame)
	view:SetAllPoints(frame)
	view.title = UI.Label(view, 0, 4, L.RAIDS_MINE, "GameFontNormal")
	view.name = UI.Label(view, 0, 24, nil, "GameFontHighlight")
	if view.name.SetWordWrap then view.name:SetWordWrap(false) end
	view.when = UI.Label(view, 0, 42, nil, "GameFontHighlightSmall")
	view.info = UI.Label(view, 0, 58, nil, "GameFontHighlightSmall")
	view.save = UI.Label(view, 0, 74, nil, "GameFontDisableSmall")
	view.note = UI.Label(view, 0, 90, nil, "GameFontDisableSmall")
	if view.note.SetMaxLines then view.note:SetMaxLines(2) end
	-- Записавшиеся и прошлый состав — одним списком с прокруткой, разделами.
	view.scroll = CreateFrame("ScrollFrame", nil, view, "UIPanelScrollFrameTemplate")
	view.scroll:SetPoint("TOPLEFT", 0, -114)
	view.scroll:SetPoint("BOTTOMRIGHT", -24, 30)
	view.child = CreateFrame("Frame", nil, view.scroll)
	view.child:SetSize(sideW - 26, 10)
	view.scroll:SetScrollChild(view.child)

	-- Три кнопки внизу во всю ширину панели, как у своего объявления.
	view.edit = UI.Button(view, L.RAIDS_EDIT, 104, "raid edit", function()
		OpenForm()
		onChange()
	end)
	view.edit:SetPoint("BOTTOMLEFT", 0, 2)
	view.cancel = UI.Button(view, L.RAIDS_CANCEL, 112, "raid cancel", function()
		local now = ns.Now()
		if confirmAt and now - confirmAt <= CONFIRM then
			confirmAt = nil
			Raids.Cancel()
			state = nil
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

local function RenderView(mine)
	view.name:SetText(mine.title)
	view.when:SetText("|cffffd100" .. Views.RaidWhen(mine.start) .. "|r, " .. Views.RaidIn(mine.start))
	local need = Views.GroupRoles(mine.roles, true)
	view.info:SetText(L.RAIDS_MINE_INFO:format(Raids.Size(), mine.cap) .. (need ~= "" and ("  " .. need) or ""))
	local lock = mine.lock
	view.save:SetText(lock and L.RAIDS_MY_SAVE:format(lock.progress, lock.total) or L.RAIDS_MY_SAVE_NONE)
	view.note:SetText(mine.note)
	local waiting = confirmAt and ns.Now() - confirmAt <= CONFIRM
	if not waiting then confirmAt = nil end
	view.cancel:SetText(waiting and L.RAIDS_CANCEL_SURE or L.RAIDS_CANCEL)

	local y, headers, members, nones = 0, 0, 0, 0
	for _, it in ipairs(Views.RaidViewRows()) do
		if it.header then
			if headers > 0 then y = y + SECTION_GAP end
			headers = headers + 1
			local h = HeaderRow(headers)
			h.it = it
			h.text:SetText(it.header)
			h.tip = it.tip and UI.TipText(it.header, it.tip) or nil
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
			members = members + 1
			local r = MemberRow(members)
			r.it, r.tip = it, it.tip
			r.name:SetText(it.name)
			r.right:SetText(it.right or "")
			r.strike:SetShown(it.strike == true)
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", view.child, "TOPLEFT", 0, -y)
			r:Show()
			y = y + MEMBER_H + 1
		end
	end
	for i = headers + 1, #headerRows do headerRows[i]:Hide() end
	for i = members + 1, #memberRows do memberRows[i]:Hide() end
	for i = nones + 1, #noneRows do noneRows[i]:Hide() end
	view.child:SetHeight(math.max(y, 10))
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
	frame:Hide()
	Pane.frames = { frame = frame, form = form, view = view, headers = headerRows, members = memberRows, nones = noneRows }
	return frame
end

-- Открыта ли панель. Свой рейд отменён или прошёл — его вида больше нет.
function Pane.Shown()
	if state == "view" and not Raids.Mine() then state = nil end
	return state ~= nil
end

function Pane.State()
	return Pane.Shown() and state or nil
end

-- Свой рейд или форма нового, если своего нет.
function Pane.Open()
	if not frame then return end
	confirmAt = nil
	if Raids.Mine() then
		ClearFocus()
		draft, state = nil, "view"
	elseif Raids.CanPlan() then
		OpenForm()
	else
		Say("rights")
		return
	end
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
	state, draft, confirmAt = nil, nil, nil
	if not quiet and onChange then onChange() end
end

function Pane.Render()
	if not frame or not Pane.Shown() then return end
	local mine = Raids.Mine()
	form:SetShown(state == "form")
	view:SetShown(state == "view")
	if state == "form" then
		RenderForm()
	else
		RenderView(mine)
	end
end
