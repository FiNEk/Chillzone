-- Chillzone: расписание рейдов на вкладке «Группы» (логика — Raids.lua). Панель встаёт на место
-- правой панели «Групп», как осмотр снаряжения: форма нового рейда или правки и свои рейды —
-- вкладками сверху (у автора их до трёх), у выбранного — когда сбор, сохранение, кто ждёт решения
-- (принять ролью, отклонить, закрыть запись), состав («Позвать всех»), кому закрыта запись и прошлый
-- состав («Позвать в сети»). Открывают её кнопка «Запланировать рейд» или «Мои рейды» справа на
-- «Группах» и щелчок по своему рейду на доске. Правый щелчок по игроку своего рейда — меню со всеми
-- действиями над ним (GroupsPane.UI.Menu). Щелчок по чужому рейду на доске открывает здесь же его
-- подробности (Pane.Preview): кто собирает (щелчок — его снаряжение), кого ищут, требования, сохранение,
-- примечание, своя запись, свои роли и «Записаться». Кнопки «Записаться» и «Выписаться» в строке рейда
-- на доске и в подробностях ведёт Pane.Act.
--
-- Время сбора игрок задаёт по своим часам: день из двух недель вперёд и часы с минутами. В рейд
-- уходит серверное время (time() от местной даты), каждый получатель показывает его по своим часам.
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

local DAY_W, DAY_ROW = 44, 7
local TAB_W, NEW_TAB_W = 92, 64
local HEADER_H, PLAYER_H, NONE_H, SECTION_GAP = 22, 30, 40, 8 -- списки своего рейда
local ICON_W = 18 -- кнопки в строке игрока
local CONFIRM = 5 -- секунд на второе нажатие «Отменить рейд»
local RED, GREY = "|cffff4040", "|cff999999"
local BAN_ICON = "Interface\\FriendsFrame\\StatusIcon-DnD"
local DECLINE_ICON = "Interface\\RaidFrame\\ReadyCheck-NotReady"

local frame, form, view, card, onChange, sideW
local state -- nil, "form", "view" или "card"
local current -- номер своего рейда в виде
local cardKey -- чужой рейд в подробностях (Raids.Key)
local draft -- что в форме не лежит в полях ввода: { edit (номер рейда), day, cap }
local confirmAt -- первое нажатие «Отменить рейд»
local headerRows, playerRows, noneRows, tabs = {}, {}, {}, {}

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
	draft = { edit = raid and raid.id or nil, day = day, cap = raid and raid.cap or 40 }
	form.name:SetText(raid and raid.title or "")
	form.hour:SetText(("%02d"):format(hour))
	form.minute:SetText(("%02d"):format(minute))
	form.min:SetText(raid and raid.min > 0 and tostring(raid.min) or "")
	form.ilvl:SetText(raid and (raid.minIlvl or 0) > 0 and tostring(raid.minIlvl) or "")
	form.note:SetText(raid and raid.note or "")
	form.min:UpdateHint()
	form.ilvl:UpdateHint()
	SetNeed(raid and raid.need or Raids.NeedFor(draft.cap, 1))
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
		id = draft.edit, title = form.name:GetText(), start = StartOf(draft.day, hour, minute), cap = draft.cap,
		need = { t = Number(form.need.t), h = Number(form.need.h), d = Number(form.need.d) },
		min = Number(form.min), minIlvl = Number(form.ilvl), note = form.note:GetText(),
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

	UI.Label(form, 0, 26, L.RAIDS_FIELD_TITLE, "GameFontDisableSmall")
	form.name = UI.Input(form, sideW, Codec.GROUP_TITLE)
	form.name:SetPoint("TOPLEFT", 0, -40)
	UI.TextTip(form.name, L.RAIDS_FIELD_TITLE, L.RAIDS_FIELD_TITLE_TIP)

	-- Дни — две недели рядами по семь; подписи (день недели и число) — при показе формы.
	UI.Label(form, 0, 70, L.RAIDS_FIELD_DAY, "GameFontDisableSmall")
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
		UI.PlaceRow(form, chips, 0, 84 + row * 22, 3)
	end

	UI.Label(form, 0, 134, L.RAIDS_FIELD_TIME, "GameFontDisableSmall")
	form.hour = UI.Input(form, 34, 2)
	form.hour:SetPoint("TOPLEFT", 0, -148)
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

	-- Число мест: подставляет обычный состав для него.
	UI.Label(form, 118, 134, L.RAIDS_FIELD_CAP, "GameFontDisableSmall")
	form.caps = {}
	for _, cap in ipairs(Raids.CAPS) do
		local chip = UI.Chip(form, tostring(cap), "raid cap", function()
			if not draft or draft.cap == cap then return end
			draft.cap = cap
			SetNeed(Raids.NeedFor(cap, draft.edit and Raids.Size(draft.edit) or 1))
			onChange()
		end)
		chip.w = math.max(chip.w, 34)
		chip:SetSize(chip.w, 22)
		chip.cap = cap
		form.caps[#form.caps + 1] = chip
	end
	UI.PlaceRow(form, form.caps, 118, 148, 3)

	-- Кого ищем: значок роли и число; справа — сколько это из мест.
	UI.Label(form, 0, 182, L.RAIDS_FIELD_NEED, "GameFontDisableSmall")
	form.seats = UI.FS(form, "GameFontDisableSmall", "RIGHT")
	form.seats:SetPoint("TOPRIGHT", 0, -182)
	form.seats:SetWidth(150)
	form.need = {}
	for i, role in ipairs(ns.Groups.ROLES) do
		local x = (i - 1) * 84
		local icon = form:CreateTexture(nil, "ARTWORK")
		icon:SetSize(20, 20)
		icon:SetPoint("TOPLEFT", x, -197)
		icon:SetTexture(Views.ROLE_ICON[role])
		icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		local box = UI.Input(form, 44, 2)
		box:SetPoint("TOPLEFT", x + 24, -196)
		Numeric(box, 2)
		box:SetScript("OnTextChanged", function() RenderSeats() end)
		UI.TextTip(box, L["GROUPS_ROLE_" .. role:upper() .. "_CAP"], L.RAIDS_FIELD_NEED_TIP)
		form.need[role] = box
	end

	UI.Label(form, 0, 230, L.GROUPS_FIELD_MIN, "GameFontDisableSmall")
	form.min = UI.Input(form, 68, 2)
	form.min:SetPoint("TOPLEFT", 0, -244)
	Numeric(form.min, 2)
	Placeholder(form.min, L.RAIDS_FIELD_ANY)
	UI.Label(form, 84, 230, L.GROUPS_FIELD_ILVL, "GameFontDisableSmall")
	form.ilvl = UI.Input(form, 68, 3)
	form.ilvl:SetPoint("TOPLEFT", 84, -244)
	Numeric(form.ilvl, 3)
	Placeholder(form.ilvl, L.RAIDS_FIELD_ANY)
	UI.TextTip(form.ilvl, L.GROUPS_FIELD_ILVL, L.GROUPS_FIELD_ILVL_TIP)
	UI.Label(form, 168, 230, L.GROUPS_FIELD_NOTE, "GameFontDisableSmall")
	form.note = UI.Input(form, sideW - 168, Codec.GROUP_NOTE)
	form.note:SetPoint("TOPLEFT", 168, -244)

	form.hint = UI.Label(form, 0, 282, L.RAIDS_FORM_HINT, "GameFontDisableSmall")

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

local function RenderForm()
	form.title:SetText(draft.edit and L.RAIDS_FORM_EDIT or L.RAIDS_FORM_NEW)
	for _, chip in ipairs(form.days) do
		local t = date("*t", StartOf(chip.day, 12, 0))
		chip.label:SetText(L.RAIDS_DAY_CHIP:format(L.RAIDS_WEEKDAY[t.wday], t.day))
		UI.Mark(chip, chip.day == draft.day)
	end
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

-- Все действия над игроком своего рейда в меню правого щелчка: те же, что кнопки строки, смена роли
-- принятого, приглашение в группу, снаряжение и шёпот.
local function PlayerMenu(r)
	local it, id = r.it, current
	local items = {}
	local function Add(text, fn, off) items[#items + 1] = { text = text, fn = fn, off = off } end
	local function Role(role) return L["GROUPS_ROLE_" .. role:upper() .. "_CAP"] end
	if it.kind == "pending" then
		for _, role in ipairs(it.roles or {}) do
			Add(L.RAIDS_ACCEPT_AS:format(Role(role)), function() Decided(Raids.Accept(id, it.key, role)) end)
		end
		Add(L.RAIDS_DECLINE, function() Raids.Decline(id, it.key) end)
		Add(L.RAIDS_BAN, function() Raids.Ban(id, it.key) end)
	elseif it.kind == "accepted" then
		for _, role in ipairs(it.roles or {}) do
			if role ~= it.as then
				Add(L.RAIDS_MENU_ROLE:format(Role(role)), function() Decided(Raids.Accept(id, it.key, role)) end)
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
	r.decline:Hide()
	r.ban:Hide()
	r.unban:Hide()
	local buttons = {}
	if it.kind == "pending" then
		for _, role in ipairs(it.roles or {}) do buttons[#buttons + 1] = r.accept[role] end
	end
	if it.kind == "pending" or it.kind == "accepted" then
		local accepted = it.kind == "accepted"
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

local function RenderTabs()
	local mine, list = Raids.Mine(), {}
	for i, raid in ipairs(mine) do
		local t = Tab(i)
		t.raid = raid.id
		t.label:SetText(Views.RaidTab(raid))
		t.w = TAB_W
		t:SetSize(TAB_W, 20)
		t.tip = UI.TipText(raid.title, Views.RaidWhen(raid.start))
		UI.Mark(t, raid.id == current)
		t:Show()
		list[#list + 1] = t
	end
	local n = #mine
	if n < C.RAIDS_MINE and Raids.CanPlan() then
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
	view.when:SetText("|cffffd100" .. Views.RaidWhen(raid.start) .. "|r, " .. Views.RaidIn(raid.start))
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
-- Подробности: куда, когда, кто собирает (щелчок — снаряжение, Shift — шёпот), состав и кого ищут,
-- требования, сохранение, примечание и моя запись — строками подряд, пустые места не занимают. Внизу —
-- мои роли (пока можно записаться), «Записаться» или «Выписаться», «Шепнуть» и «Закрыть».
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
		tt:AddLine(L.GROUPS_TIP_INSPECT, 0.5, 0.83, 0.76)
		tt:AddLine(L.GROUPS_TIP_WHISPER, 0.5, 0.83, 0.76)
	end)
	card.lines = {}
	for _, k in ipairs({ "size", "req", "save", "note", "signup", "why", "status" }) do
		local font = (k == "note" or k == "why") and "GameFontDisableSmall" or k == "signup" and "GameFontNormalSmall"
			or "GameFontHighlightSmall"
		local fs = UI.FS(card, font)
		fs:SetWidth(sideW)
		card[k] = fs
	end
	-- Длинное примечание и пояснение — не больше двух строк: ниже стоят роли и кнопки.
	for _, fs in ipairs({ card.note, card.why, card.save }) do
		if fs.SetMaxLines then fs:SetMaxLines(2) end
	end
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
	Line(card.signup, c.signup, 8)
	Line(card.why, c.why)
	Line(card.status, c.status, 8)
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
		tabs = tabs,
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
	if #Raids.Mine() >= C.RAIDS_MINE then return Say("limit", C.RAIDS_MINE) end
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
