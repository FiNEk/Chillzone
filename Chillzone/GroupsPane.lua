-- Chillzone: вкладка «Группы». Слева доска объявлений объединения, справа — своё: роли,
-- форма объявления, размещённое объявление и заявки к нему. Строки готовит Views.lua,
-- логика — в Groups.lua.
--
-- Название объявления — свободный текст. Список занятий игры (Groups.Catalog) — только
-- подсказка: кнопка «Из списка» подставляет название в поле, и его можно править. Список
-- с поиском по названию встаёт на место формы, а не поверх неё.
--
-- Штатные выпадающие списки и popup игры не используются (taint): подсказка названий — свой
-- список, поля ввода — свои EditBox. Приглашение в группу вызывается только из щелчка.
--
-- Осмотр снаряжения (InspectPane) встаёт на место правой панели: щелчок по строке доски или заявки,
-- значок в строке заявки, щелчок по своему уровню предметов; Shift+щелчок по строке — шёпот.
-- Закрылся — панель прежняя.
-- Так же встаёт расписание рейдов (RaidsPane): форма рейда и свой рейд — кнопкой «Запланировать
-- рейд» или «Мой рейд» и щелчком по своему рейду на доске, подробности чужого рейда — щелчком по
-- нему. Осмотр — поверх рейда.
-- Правый щелчок по заявке (и по игроку своего рейда) открывает своё меню со всеми действиями над
-- ней (Menu): не UIDropDownMenu, его общие глобалы дают taint.
--
-- Заявки к своей группе разложены по разделам (Views.GroupApplicants): новые, записанные,
-- приглашённые. «Записать» занимает место без приглашения; «Позвать» и «Позвать всех» в заголовке
-- записанных приглашают в группу игры; крестик отказывает или вычёркивает. «Кого ещё ищем» на
-- панели только показано: записанные убавляют роль сами, вручную число меняют в «Изменить».
--
-- Ширины заданы под наименьшее окно (вставка 850 в ширину), высоты — под исходную вставку 340.
-- Растянутое окно (Layout) отдаёт лишнюю ширину доске, а правая панель той же ширины стоит у правого
-- края и растёт вниз: длиннее список заявок.
local ADDON, ns = ...

local L = ns.L
local C = ns.Config
local Codec = ns.Codec
local Views = ns.Views
local Groups = ns.Groups

local Pane = { frames = {} }
ns.GroupsPane = Pane

local LIST_W = 468 -- доска; справа от неё полоса прокрутки
local SIDE_X, SIDE_W = 512, 328 -- панель шире исходной на 46: на столько наименьшее окно шире исходного
local HEADER_H, ROW_H = 22, 38
local APPLICANT_H, SECTION_H, SECTION_GAP = 36, 20, 12 -- SECTION_GAP — пустое место перед вторым и дальше разделом
local ACTION_W, INFO_W = 96, 112
local BASE_W, BASE_H, SIDE_V = 850, 340, 16 -- ширина вставки наименьшего окна, высота исходной; панель ниже её верха и выше низа
local listW, sideX = LIST_W, SIDE_X -- доска и правая панель под ширину вставки (Layout)

-- Ширина названия и строки под ним в строке доски: справа сведения и кнопка.
local function TextW() return listW - 6 - ACTION_W - INFO_W - 16 end

local pane, list, listChild, empty, side, divider
local idle, form, own, picker, inspect, raids
local rows, filters, applicantRows, sectionRows, pickerRows = {}, {}, {}, {}, {}
local onlyChips, kindsRight = {}, 0 -- фильтры «Моя роль» и «Подхожу»; где кончаются виды мест
local filter -- вид мест или nil — все
local editing -- "G" или "P", пока открыта форма
local picking = false -- открыт список занятий игры: он показан вместо формы
local draft -- то, что в форме не лежит в полях ввода: { mode, edit, kind, cap, roles }

---------------------------------------------------------------------------
-- Детали интерфейса
---------------------------------------------------------------------------
local function FS(parent, font, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	fs:SetJustifyH(justify or "LEFT")
	return fs
end

local function Label(parent, x, y, text, font)
	local fs = FS(parent, font)
	fs:SetPoint("TOPLEFT", x, -y)
	fs:SetWidth(SIDE_W - x)
	if text then fs:SetText(text) end
	return fs
end

local function Tip(owner, fn)
	owner.tip = fn
	owner:SetScript("OnEnter", function(self)
		if not self.tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		ns.SafeCall("groups tooltip", self.tip, GameTooltip)
		GameTooltip:Show()
	end)
	owner:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function TipText(title, text)
	return function(tt)
		tt:AddLine(title, 1, 0.82, 0)
		if text then tt:AddLine(text, 1, 1, 1, true) end
	end
end

local function TextTip(owner, title, text)
	Tip(owner, TipText(title, text))
end

local function Button(parent, text, width, where, fn)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(text)
	b:SetScript("OnClick", function(self) ns.SafeCall("groups: " .. where, fn, self) end)
	return b
end

-- Ширина надписи; запасной расчёт — для клиента, который её не сообщает.
local function TextWidth(fs, text)
	local w = fs:GetStringWidth()
	if type(w) == "number" and w > 0 then return w end
	return select(2, text:gsub("[^\128-\191]", "")) * 7
end

-- Плоская кнопка-переключатель: фильтры, виды мест, роли, число мест.
local function Chip(parent, text, where, fn)
	local b = CreateFrame("Button", nil, parent)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(1, 1, 1, 0.06)
	b.on = b:CreateTexture(nil, "BORDER")
	b.on:SetAllPoints()
	b.on:SetColorTexture(1, 0.82, 0, 0.25)
	b.on:Hide()
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	b.label = FS(b, "GameFontHighlightSmall", "CENTER")
	b.label:SetPoint("CENTER")
	b.label:SetText(text)
	b.w = math.floor(TextWidth(b.label, text) + 14)
	b:SetSize(b.w, 20)
	b:SetScript("OnClick", function(self) ns.SafeCall("groups: " .. where, fn, self) end)
	return b
end

local function Mark(chip, on)
	chip.on:SetShown(on and true or false)
	if on then chip.label:SetTextColor(1, 0.82, 0) else chip.label:SetTextColor(1, 1, 1) end
end

-- Кнопки в ряд от x, y; возвращает x после последней.
local function PlaceRow(parent, chips, x, y, gap)
	for _, chip in ipairs(chips) do
		chip:ClearAllPoints()
		chip:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
		x = x + chip.w + (gap or 4)
	end
	return x
end

local function Input(parent, width, maxBytes)
	local box = CreateFrame("EditBox", nil, parent)
	box:SetAutoFocus(false)
	box:SetFontObject("ChatFontNormal")
	box:SetTextInsets(6, 6, 0, 0)
	box:SetSize(width, 22)
	box:SetMaxBytes(maxBytes + 1)
	local bg = box:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.55)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	return box
end

-- Значок роли, «-», число, «+». get() — текущее число, set(n) — новое.
local function Stepper(parent, role, get, set)
	local s = CreateFrame("Frame", nil, parent)
	s:SetSize(88, 22)
	s.w = 88
	local icon = s:CreateTexture(nil, "ARTWORK")
	icon:SetSize(18, 18)
	icon:SetPoint("LEFT", 0, 0)
	icon:SetTexture(Views.ROLE_ICON[role])
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local function Step(by)
		return function()
			set(math.max(0, math.min(Codec.GROUP_CAP, (get() or 0) + by)))
			s.value:SetText(tostring(get() or 0))
		end
	end
	local minus = Button(s, "-", 22, "less " .. role, Step(-1))
	minus:SetPoint("LEFT", icon, "RIGHT", 3, 0)
	s.value = FS(s, "GameFontHighlight", "CENTER")
	s.value:SetPoint("LEFT", minus, "RIGHT", 0, 0)
	s.value:SetWidth(22)
	local plus = Button(s, "+", 22, "more " .. role, Step(1))
	plus:SetPoint("LEFT", s.value, "RIGHT", 0, 0)
	s:EnableMouse(true)
	TextTip(s, L.GROUPS_STEP_TIP:format(L["GROUPS_ROLE_" .. role:upper() .. "_CAP"]))
	function s.Render() s.value:SetText(tostring(get() or 0)) end
	s.minus, s.plus = minus, plus
	return s
end

-- Три переключателя «Мои роли»: одни и те же сохранённые роли в двух местах панели.
local function RoleChips(parent)
	local chips = {}
	for _, role in ipairs(Groups.ROLES) do
		local text = Views.RoleIcon(role, 14) .. " " .. L["GROUPS_ROLE_" .. role:upper() .. "_CAP"]
		local chip = Chip(parent, text, "role " .. role, function()
			Groups.SetRole(role, Groups.MyRoles()[role] == 0)
		end)
		chip.w = chip.w + 4
		chip:SetSize(chip.w, 22)
		chip.role = role
		chips[#chips + 1] = chip
	end
	return chips
end

local function MarkRoles(chips)
	local mine = Groups.MyRoles()
	for _, chip in ipairs(chips) do Mark(chip, mine[chip.role] > 0) end
end

-- Шёпот в поле чата игры (в режиме геймпада — в окне Chillzone), см. ChatPane.Whisper.
local function Whisper(name)
	ns.ChatPane.Whisper(name)
end

local function Say(why, arg)
	ns.Print("%s", Views.GroupWhy(why, arg))
end

-- Осмотр снаряжения игрока из строки: e — { name, guild, class, level }.
local function Inspect(e)
	ns.InspectPane.Open(e.name, { guild = e.guild, class = e.class, level = e.level })
end

local function Shift()
	return IsShiftKeyDown ~= nil and IsShiftKeyDown() and true or false
end

-- Меню правого щелчка: имя в заголовке и пункты { text, fn, off } — off: пункт есть, но сейчас
-- недоступен. Своё окошко, как меню человека в ChatPane: закрывается щелчком мимо, повторным правым
-- щелчком по той же строке и вместе с ней.
local MENU_W, MENU_ITEM = 200, 20
local menu

local function WatchMenu(m)
	local outside = (IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")) and not m:IsMouseOver()
	if outside or not (m.owner and m.owner:IsVisible()) then m:Hide() end
end

local function MenuItem(m, i)
	local b = m.items[i]
	if b then return b end
	b = CreateFrame("Button", nil, m)
	b:SetHeight(MENU_ITEM)
	b:SetPoint("TOPLEFT", m, "TOPLEFT", 6, -6 - i * MENU_ITEM)
	b:SetPoint("RIGHT", m, "RIGHT", -6, 0)
	b.text = FS(b, "GameFontHighlightSmall")
	b.text:SetPoint("LEFT", 4, 0)
	b.text:SetPoint("RIGHT", -4, 0)
	if b.text.SetWordWrap then b.text:SetWordWrap(false) end
	b.hl = b:CreateTexture(nil, "HIGHLIGHT")
	b.hl:SetAllPoints()
	b.hl:SetColorTexture(1, 1, 1, 0.1)
	b:SetScript("OnClick", function(self)
		m:Hide()
		if self.fn then ns.SafeCall("groups menu", self.fn) end
	end)
	m.items[i] = b
	return b
end

local function BuildMenu()
	local m = CreateFrame("Frame", nil, UIParent)
	m:SetWidth(MENU_W)
	m:SetFrameStrata("DIALOG")
	m:SetClampedToScreen(true)
	m:EnableMouse(true)
	local edge = m:CreateTexture(nil, "BACKGROUND", nil, -1)
	edge:SetPoint("TOPLEFT", -1, 1)
	edge:SetPoint("BOTTOMRIGHT", 1, -1)
	edge:SetColorTexture(0.5, 0.5, 0.5, 0.9)
	local bg = m:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.06, 0.06, 0.06, 0.96)
	m.title = FS(m, "GameFontNormalSmall")
	m.title:SetHeight(MENU_ITEM)
	m.title:SetPoint("TOPLEFT", 10, -6)
	m.title:SetPoint("RIGHT", -10, 0)
	if m.title.SetWordWrap then m.title:SetWordWrap(false) end
	m.items = {}
	m:SetScript("OnUpdate", ns.Perf.Wrap("groups menu", WatchMenu))
	m:Hide()
	return m
end

local function Menu(owner, title, items)
	menu = menu or BuildMenu()
	local m = menu
	if m:IsShown() and m.owner == owner then
		m:Hide()
		return
	end
	GameTooltip:Hide()
	m.owner = owner
	m.title:SetText(title)
	for i, it in ipairs(items) do
		local b = MenuItem(m, i)
		b.fn = not it.off and it.fn or nil
		b.text:SetText(it.text)
		b.text:SetFontObject(it.off and "GameFontDisableSmall" or "GameFontHighlightSmall")
		b:SetEnabled(not it.off)
		b.hl:SetShown(not it.off)
		b:Show()
	end
	for i = #items + 1, #m.items do m.items[i]:Hide() end
	m:SetHeight(12 + (#items + 1) * MENU_ITEM)
	-- У курсора, как меню игры.
	local x, y = GetCursorPosition()
	local scale = UIParent.GetEffectiveScale and UIParent:GetEffectiveScale() or 1
	m:ClearAllPoints()
	m:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", (x or 0) / scale, (y or 0) / scale)
	m:Show()
end

function Pane.Menu()
	return menu
end

-- Детали для панели рейдов (RaidsPane.lua): тот же вид, что у формы объявления.
Pane.UI = {
	FS = FS, Label = Label, Tip = Tip, TipText = TipText, TextTip = TextTip, Button = Button, Chip = Chip,
	Mark = Mark, PlaceRow = PlaceRow, Input = Input, Stepper = Stepper, Whisper = Whisper, Inspect = Inspect,
	Shift = Shift, Menu = Menu, RoleChips = RoleChips, MarkRoles = MarkRoles, TextWidth = TextWidth,
}

-- Кнопка рейда: свои рейды или новый. Видна автору рейда и тем, кто может планировать.
local function RaidButton(b)
	local mine = #ns.Raids.Mine() > 0
	b:SetShown(mine or ns.Raids.CanPlan())
	b:SetText(mine and L.RAIDS_MINE_BUTTON or L.RAIDS_PLAN)
end

---------------------------------------------------------------------------
-- Доска
---------------------------------------------------------------------------
local function Act(it)
	if it.raid then
		ns.RaidsPane.Act(it)
	elseif it.action == "apply" then
		local ok, why, arg = Groups.Apply(it.key, Groups.MyRoles(), "")
		if not ok then Say(why, arg) end
	elseif it.action == "withdraw" then
		Groups.Withdraw(it.key)
	elseif it.action == "invite" then
		Groups.InvitePlayer(it.key)
	end
end

local function Row(i)
	local r = rows[i]
	if r then return r end
	r = CreateFrame("Button", nil, listChild)
	r:SetWidth(listW)
	r.bg = r:CreateTexture(nil, "BACKGROUND")
	r.bg:SetAllPoints()
	r.bg:SetColorTexture(1, 1, 1, 0.03)
	r.mine = r:CreateTexture(nil, "BORDER")
	r.mine:SetAllPoints()
	r.mine:SetColorTexture(1, 0.82, 0, 0.1)
	r.hl = r:CreateTexture(nil, "HIGHLIGHT")
	r.hl:SetAllPoints()
	r.hl:SetColorTexture(1, 1, 1, 0.07)
	r.header = FS(r, "GameFontNormal")
	r.header:SetPoint("LEFT", 4, -2)
	r.button = Button(r, "", ACTION_W - 4, "row", function() if r.it then Act(r.it) end end)
	r.button:SetHeight(20)
	r.button:SetPoint("RIGHT", -4, 0)
	r.status = FS(r, "GameFontHighlightSmall", "CENTER")
	r.status:SetPoint("RIGHT", -4, 0)
	r.status:SetWidth(ACTION_W - 4)
	r.right = FS(r, "GameFontHighlightSmall", "RIGHT")
	r.right:SetPoint("TOPRIGHT", -(ACTION_W + 8), -6)
	r.right:SetWidth(INFO_W)
	r.detail = FS(r, "GameFontDisableSmall", "RIGHT")
	r.detail:SetPoint("BOTTOMRIGHT", -(ACTION_W + 8), 6)
	r.detail:SetWidth(INFO_W)
	local textWidth = TextW()
	r.name = FS(r, "GameFontHighlight")
	r.name:SetPoint("TOPLEFT", 6, -5)
	r.name:SetWidth(textWidth)
	r.sub = FS(r, "GameFontHighlightSmall")
	r.sub:SetPoint("BOTTOMLEFT", 6, 6)
	r.sub:SetWidth(textWidth)
	for _, fs in ipairs({ r.name, r.sub, r.right, r.detail, r.status }) do
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end
	r:SetScript("OnClick", function(self)
		local it = self.it
		if not it then return end
		if it.raid and it.own then
			ns.SafeCall("groups: my raid", ns.RaidsPane.Open, it.e.id)
		elseif it.raid and not Shift() then
			ns.SafeCall("groups: raid card", ns.RaidsPane.Preview, it.key)
		elseif not Shift() then
			ns.SafeCall("groups: inspect", Inspect, it.e)
		elseif not it.own then
			ns.SafeCall("groups: whisper", Whisper, it.e.name)
		end
	end)
	Tip(r, nil)
	rows[i] = r
	return r
end

-- Строка под названием — до самих сведений справа внизу: они обычно уже своего столбца, а у рейда в ней
-- время по двум часам и куда идут.
local function FitSub(r)
	local used = math.min(INFO_W, math.ceil(TextWidth(r.detail, r.detail:GetText() or "")))
	r.sub:SetWidth(TextW() + INFO_W - used)
end

local function RenderList()
	for key, chip in pairs(filters) do Mark(chip, (key == "all" and filter == nil) or key == filter) end
	local only = Groups.Only()
	for _, chip in ipairs(onlyChips) do Mark(chip, only[chip.only]) end
	local items, total = Views.GroupRows(filter, only)
	local y = 0
	for i, it in ipairs(items) do
		local r = Row(i)
		local header = it.header ~= nil
		r.it = not header and it or nil
		r.tip = it.tip
		r:SetHeight(header and HEADER_H or ROW_H)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", listChild, "TOPLEFT", 0, -y)
		y = y + (header and HEADER_H or ROW_H) + 2
		r.header:SetText(header and it.header or "")
		r.bg:SetShown(not header)
		r.hl:SetAlpha(header and 0 or 1)
		r.mine:SetShown(it.own == true)
		r.name:SetText(header and "" or it.name)
		r.sub:SetText(header and "" or it.sub)
		r.right:SetText(header and "" or it.right)
		local action = not header and it.action ~= nil
		r.button:SetShown(action)
		if action then r.button:SetText(it.actionText) end
		r.status:SetText((header or action) and "" or (it.status or ""))
		r.detail:SetText(header and "" or (action and it.status or it.detail) or "")
		FitSub(r)
		r:Show()
	end
	for i = #items + 1, #rows do rows[i]:Hide() end
	listChild:SetHeight(math.max(y, 10))
	empty:SetShown(#items == 0)
	empty:SetText(total > 0 and L.GROUPS_EMPTY_FILTER:format(total) or L.GROUPS_EMPTY)
end

-- Фильтры групп у правого края доски (полоса прокрутки — справа от неё, до черты панели), но не
-- поверх видов мест.
local function PlaceOnly()
	local w = 0
	for i, chip in ipairs(onlyChips) do w = w + chip.w + (i > 1 and 4 or 0) end
	PlaceRow(pane, onlyChips, math.max(kindsRight + 6, 8 + listW + 20 - w), 8)
end

local function BuildList()
	local chips = {}
	local function Filter(key, kind, text)
		local chip = Chip(pane, text, "filter", function()
			filter = kind
			if list then list:SetVerticalScroll(0) end
			Pane.Render()
		end)
		filters[key] = chip
		chips[#chips + 1] = chip
	end
	Filter("all", nil, L.GROUPS_FILTER_ALL)
	for _, kind in ipairs(Groups.KINDS) do Filter(kind, kind, L["GROUPS_KIND_" .. kind]) end
	kindsRight = PlaceRow(pane, chips, 8, 8)
	-- Фильтры групп — переключатели в том же ряду, у правого края доски.
	for _, name in ipairs(Groups.FILTERS) do
		local key = "GROUPS_FILTER_" .. name:upper()
		local chip = Chip(pane, L[key], "only " .. name, function()
			if list then list:SetVerticalScroll(0) end
			Groups.SetOnly(name, not Groups.Only()[name])
		end)
		chip.only = name
		TextTip(chip, L[key], L[key .. "_TIP"])
		onlyChips[#onlyChips + 1] = chip
	end

	list = CreateFrame("ScrollFrame", nil, pane, "UIPanelScrollFrameTemplate")
	list:SetPoint("TOPLEFT", 8, -34)
	list:SetPoint("BOTTOMLEFT", 8, 8)
	list:SetWidth(LIST_W)
	listChild = CreateFrame("Frame", nil, list)
	listChild:SetSize(LIST_W, 10)
	list:SetScrollChild(listChild)
	empty = FS(listChild, "GameFontDisable")
	empty:SetPoint("TOPLEFT", 6, -8)
	empty:SetWidth(LIST_W - 12)
	empty:Hide()

	PlaceOnly()

	divider = pane:CreateTexture(nil, "ARTWORK")
	divider:SetColorTexture(1, 1, 1, 0.08)
	divider:SetWidth(1)
	divider:SetPoint("TOPLEFT", SIDE_X - 8, -10)
	divider:SetPoint("BOTTOMLEFT", SIDE_X - 8, 10)
end

---------------------------------------------------------------------------
-- Справа: ничего не размещено
---------------------------------------------------------------------------
local function DefaultNeed()
	local need, mine = { t = 1, h = 1, d = 3 }, Groups.MyRoles()
	local picked, count = nil, 0
	for _, role in ipairs(Groups.ROLES) do
		if mine[role] > 0 then picked, count = role, count + 1 end
	end
	-- Одна своя роль — её место уже занято; при нескольких неизвестно, кем пойдёт автор.
	if count == 1 then need[picked] = need[picked] - 1 end
	return need
end

-- Список занятий закрывается, на его место возвращается форма: поля и draft не трогаем.
local function ClosePicker()
	picking = false
	if picker then
		picker.search:ClearFocus()
		picker:Hide()
	end
end

local function CloseForm()
	editing, draft = nil, nil
	ClosePicker()
	if form then
		form.name:ClearFocus()
		form.note:ClearFocus()
		form.min:ClearFocus()
		form.ilvl:ClearFocus()
	end
end

local function OpenForm(mode)
	ClosePicker()
	local mine = Groups.Mine()
	local edit = mine ~= nil and mine.mode == mode
	draft = {
		mode = mode, edit = edit,
		kind = edit and mine.kind or "D",
		cap = edit and mine.cap > 0 and mine.cap or 5,
		roles = edit and { t = mine.roles.t, h = mine.roles.h, d = mine.roles.d } or DefaultNeed(),
	}
	form.name:SetText(edit and mine.title or "")
	form.note:SetText(edit and mine.note or "")
	form.min:SetText(edit and mine.min > 0 and tostring(mine.min) or "")
	form.ilvl:SetText(edit and (mine.minIlvl or 0) > 0 and tostring(mine.minIlvl) or "")
	form.announce:SetChecked(Groups.Announcing())
	editing = mode
	Pane.Render()
end

local function BuildIdle()
	idle = CreateFrame("Frame", nil, side)
	idle:SetAllPoints(side)
	Label(idle, 0, 4, L.GROUPS_MY_ROLES, "GameFontNormal")
	-- Мой уровень предметов: его увидят в заявках и в объявлении.
	-- Щелчок — своё снаряжение на кукле.
	idle.ilvl = CreateFrame("Button", nil, idle)
	idle.ilvl:SetSize(140, 16)
	idle.ilvl:SetPoint("TOPRIGHT", -20, -6)
	idle.ilvl.text = FS(idle.ilvl, "GameFontHighlightSmall", "RIGHT")
	idle.ilvl.text:SetAllPoints()
	idle.ilvl:SetScript("OnClick", function()
		ns.SafeCall("groups: my gear", function()
			local _, class = UnitClass("player")
			Inspect({ name = ns.Util.Display(ns.me), guild = ns.MyGuild(), class = class, level = UnitLevel("player") })
		end)
	end)
	local function IlvlTip(tt)
		tt:AddLine(L.GROUPS_ILVL_TITLE, 1, 0.82, 0)
		tt:AddLine(L.GROUPS_MY_ILVL_TIP, 1, 1, 1, true)
		tt:AddLine(L.GROUPS_MY_GEAR, 0.5, 0.83, 0.76)
	end
	Tip(idle.ilvl, IlvlTip)
	-- Что число в заявках и что щелчок открывает снаряжение, по надписи не догадаться: значок «?»
	-- справа, с той же подсказкой; прячется вместе с надписью.
	idle.ilvl.help = ns.UI.Help(idle.ilvl)
	idle.ilvl.help:SetPoint("LEFT", idle.ilvl, "RIGHT", 4, 0)
	idle.ilvl.help.tip = IlvlTip
	idle.roles = RoleChips(idle)
	PlaceRow(idle, idle.roles, 0, 26, 6)
	local group = Button(idle, L.GROUPS_NEW_GROUP, SIDE_W, "new group", function() OpenForm("G") end)
	group:SetPoint("TOPLEFT", 0, -62)
	local player = Button(idle, L.GROUPS_NEW_PLAYER, SIDE_W, "new player", function() OpenForm("P") end)
	player:SetPoint("TOPLEFT", 0, -90)
	local about = Label(idle, 0, 126, L.GROUPS_IDLE_HINT, "GameFontDisableSmall")
	about:SetWidth(SIDE_W)
	-- Расписание рейдов — внизу панели: оно на дни вперёд.
	local raid = Button(idle, L.RAIDS_PLAN, SIDE_W, "raid", function() ns.RaidsPane.Open() end)
	raid:SetPoint("BOTTOMLEFT", 0, 2)
	TextTip(raid, L.RAIDS_PLAN, L.RAIDS_PLAN_TIP)
	idle.group, idle.player, idle.raid = group, player, raid
end

---------------------------------------------------------------------------
-- Справа: форма объявления
---------------------------------------------------------------------------
local function PickerRow(i)
	local r = pickerRows[i]
	if r then return r end
	r = CreateFrame("Button", nil, picker.child)
	r:SetSize(SIDE_W - 26, 18)
	r:SetPoint("TOPLEFT", picker.child, "TOPLEFT", 0, -(i - 1) * 19)
	r.hl = r:CreateTexture(nil, "HIGHLIGHT")
	r.hl:SetAllPoints()
	r.hl:SetColorTexture(1, 1, 1, 0.08)
	r.right = FS(r, "GameFontDisableSmall", "RIGHT")
	r.right:SetPoint("RIGHT", -4, 0)
	r.name = FS(r, "GameFontHighlightSmall")
	r.name:SetPoint("LEFT", 4, 0)
	r.name:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
	if r.name.SetWordWrap then r.name:SetWordWrap(false) end
	r:SetScript("OnClick", function(self)
		local a = self.activity
		if not a or not draft then return end
		ns.SafeCall("groups: pick", function()
			form.name:SetText(a.name)
			draft.kind = a.kind
			if draft.mode == "G" then
				if a.cap >= 2 and a.cap <= Codec.GROUP_CAP then draft.cap = a.cap end
				form.min:SetText(a.min > 1 and tostring(a.min) or "")
			end
			ClosePicker()
			Pane.Render()
		end)
	end)
	pickerRows[i] = r
	return r
end

-- Строки списка по запросу из поля поиска (строки готовит Views.GroupPicks). Запрос и
-- прокрутку не сбрасывает: зовётся и при перерисовке вкладки, пока игрок ищет.
local function RenderPicker()
	local query = picker.search:GetText() or ""
	local items = Views.GroupPicks(query)
	for i, it in ipairs(items) do
		local r = PickerRow(i)
		r.activity = it.activity
		-- Заголовок раздела не щёлкается: подсветка только у занятий.
		r.hl:SetAlpha(it.header and 0 or 1)
		r.name:SetText(it.header or it.name)
		r.right:SetText(it.right or "")
		r:Show()
	end
	for i = #items + 1, #pickerRows do pickerRows[i]:Hide() end
	picker.child:SetHeight(math.max(#items * 19, 10))
	picker.none:SetShown(#items == 0)
	picker.hint:SetShown(query == "")
end

-- «Из списка»: список встаёт на место формы с пустым поиском, прокруткой в начале и
-- фокусом в поле поиска — можно сразу печатать. Щелчок по занятию подставляет название.
local function OpenPicker()
	if not draft or not Groups.Catalog() then return end
	picker.search:SetText("")
	picker.scroll:SetVerticalScroll(0)
	picking = true
	Pane.Render()
	picker.search:SetFocus()
end

local function BuildPicker()
	picker = CreateFrame("Frame", nil, side)
	picker:SetAllPoints(side)
	Label(picker, 0, 4, L.GROUPS_PICK_TITLE, "GameFontNormal")
	picker.search = Input(picker, SIDE_W, 60)
	picker.search:SetPoint("TOPLEFT", 0, -24)
	-- Подсказка лежит на самом поле, иначе её закроет его подложка.
	picker.hint = FS(picker.search, "GameFontDisableSmall")
	picker.hint:SetPoint("LEFT", 6, 0)
	picker.hint:SetText(L.GROUPS_PICK_SEARCH)
	picker.search:SetScript("OnTextChanged", function()
		ns.SafeCall("groups: picker search", function()
			if not picking then return end
			picker.scroll:SetVerticalScroll(0)
			RenderPicker()
		end)
	end)
	picker.scroll = CreateFrame("ScrollFrame", nil, picker, "UIPanelScrollFrameTemplate")
	picker.scroll:SetPoint("TOPLEFT", 0, -52)
	picker.scroll:SetPoint("BOTTOMRIGHT", -24, 30)
	picker.child = CreateFrame("Frame", nil, picker.scroll)
	picker.child:SetSize(SIDE_W - 26, 10)
	picker.scroll:SetScrollChild(picker.child)
	-- Уже панели: справа стоит полоса прокрутки, она видна и при пустом списке.
	picker.none = Label(picker, 2, 56, L.GROUPS_PICK_NONE, "GameFontDisableSmall")
	picker.none:SetWidth(SIDE_W - 30)
	picker.none:Hide()
	picker.close = Button(picker, L.GROUPS_CLOSE, 100, "picker close", function()
		ClosePicker()
		Pane.Render()
	end)
	picker.close:SetPoint("BOTTOMRIGHT", 0, 2)
	picker:Hide()
end

local function Submit()
	if not draft then return end
	local announce = form.announce:GetChecked() and true or false
	if not draft.edit then Groups.SetAnnouncing(announce) end
	local ok, why, arg = Groups.Raise({
		mode = draft.mode, kind = draft.kind, title = form.name:GetText(), note = form.note:GetText(),
		roles = draft.mode == "P" and Groups.MyRoles() or draft.roles,
		cap = draft.cap, min = tonumber(form.min:GetText()) or 0, minIlvl = tonumber(form.ilvl:GetText()) or 0,
		announce = announce and not draft.edit,
	})
	if not ok then
		Say(why, arg)
		return
	end
	CloseForm()
	Pane.Render()
end

local function BuildForm()
	form = CreateFrame("Frame", nil, side)
	form:SetAllPoints(side)
	form.title = Label(form, 0, 4, nil, "GameFontNormal")

	form.kinds = {}
	for _, kind in ipairs(Groups.KINDS) do
		local chip = Chip(form, L["GROUPS_KIND_ONE_" .. kind], "kind", function()
			if draft then draft.kind = kind end
			Pane.Render()
		end)
		chip.kind = kind
		form.kinds[#form.kinds + 1] = chip
	end
	PlaceRow(form, form.kinds, 0, 26, 3)

	form.nameLabel = Label(form, 0, 54, nil, "GameFontDisableSmall")
	form.name = Input(form, SIDE_W, Codec.GROUP_TITLE)
	form.name:SetPoint("TOPLEFT", 0, -68)
	form.pick = Button(form, L.GROUPS_PICK, 84, "picker", OpenPicker)
	form.pick:SetPoint("TOPRIGHT", form, "TOPRIGHT", 0, -68)
	TextTip(form.pick, L.GROUPS_PICK, L.GROUPS_PICK_TIP)

	-- Только у группы: кого ищем, сколько мест, уровень.
	form.needLabel = Label(form, 0, 98, L.GROUPS_FIELD_NEED, "GameFontDisableSmall")
	form.steppers = {}
	for _, role in ipairs(Groups.ROLES) do
		form.steppers[#form.steppers + 1] = Stepper(form, role,
			function() return draft and draft.roles[role] or 0 end,
			function(n) if draft then draft.roles[role] = n end end)
	end
	PlaceRow(form, form.steppers, 0, 112, 9)
	form.capLabel = Label(form, 0, 142, L.GROUPS_FIELD_CAP, "GameFontDisableSmall")
	form.caps = {}
	for _, cap in ipairs(Groups.CAPS) do
		local chip = Chip(form, tostring(cap), "cap", function()
			if draft then draft.cap = cap end
			Pane.Render()
		end)
		chip.w = math.max(chip.w, 30)
		chip:SetSize(chip.w, 20)
		chip.cap = cap
		form.caps[#form.caps + 1] = chip
	end
	PlaceRow(form, form.caps, 0, 156, 3)
	form.minLabel = Label(form, 196, 142, L.GROUPS_FIELD_MIN, "GameFontDisableSmall")
	form.min = Input(form, 44, 2)
	form.min:SetPoint("TOPLEFT", 196, -155)
	if form.min.SetNumeric then form.min:SetNumeric(true) end
	if form.min.SetMaxLetters then form.min:SetMaxLetters(2) end
	form.ilvlLabel = Label(form, 262, 142, L.GROUPS_FIELD_ILVL, "GameFontDisableSmall")
	form.ilvl = Input(form, 50, 3)
	form.ilvl:SetPoint("TOPLEFT", 262, -155)
	if form.ilvl.SetNumeric then form.ilvl:SetNumeric(true) end
	if form.ilvl.SetMaxLetters then form.ilvl:SetMaxLetters(3) end
	TextTip(form.ilvl, L.GROUPS_FIELD_ILVL, L.GROUPS_FIELD_ILVL_TIP)

	-- Только у «ищу группу»: свои роли.
	form.rolesLabel = Label(form, 0, 98, L.GROUPS_MY_ROLES, "GameFontDisableSmall")
	form.roles = RoleChips(form)
	PlaceRow(form, form.roles, 0, 112, 6)

	form.noteLabel = Label(form, 0, 186, L.GROUPS_FIELD_NOTE, "GameFontDisableSmall")
	form.note = Input(form, SIDE_W, Codec.GROUP_NOTE)
	form.note:SetPoint("TOPLEFT", 0, -200)
	form.name:SetScript("OnTabPressed", function() form.note:SetFocus() end)
	form.note:SetScript("OnTabPressed", function() form.name:SetFocus() end)

	form.announce = CreateFrame("CheckButton", nil, form, "UICheckButtonTemplate")
	form.announce:SetSize(24, 24)
	form.announce:SetPoint("TOPLEFT", -4, -230)
	form.announceLabel = FS(form, "GameFontHighlightSmall")
	form.announceLabel:SetPoint("LEFT", form.announce, "RIGHT", 2, 0)
	form.announceLabel:SetText(L.GROUPS_ANNOUNCE)
	TextTip(form.announce, L.GROUPS_ANNOUNCE, L.GROUPS_ANNOUNCE_TIP)

	form.submit = Button(form, L.GROUPS_SUBMIT, 150, "submit", Submit)
	form.submit:SetPoint("BOTTOMLEFT", 0, 2)
	local cancel = Button(form, L.GROUPS_CANCEL, 110, "cancel", function()
		CloseForm()
		Pane.Render()
	end)
	cancel:SetPoint("BOTTOMRIGHT", 0, 2)
	form.cancel = cancel
end

local function RenderForm()
	local group = draft.mode == "G"
	form.title:SetText(draft.edit and L.GROUPS_FORM_EDIT or (group and L.GROUPS_FORM_GROUP or L.GROUPS_FORM_PLAYER))
	for _, chip in ipairs(form.kinds) do Mark(chip, chip.kind == draft.kind) end
	form.nameLabel:SetText(group and L.GROUPS_FIELD_TITLE or L.GROUPS_FIELD_WISH)
	local catalog = Groups.Catalog() ~= nil
	form.pick:SetShown(catalog)
	form.name:SetWidth(catalog and SIDE_W - 90 or SIDE_W)
	form.needLabel:SetShown(group)
	form.capLabel:SetShown(group)
	form.minLabel:SetShown(group)
	form.min:SetShown(group)
	form.ilvlLabel:SetShown(group)
	form.ilvl:SetShown(group)
	for _, s in ipairs(form.steppers) do
		s:SetShown(group)
		s.Render()
	end
	for _, chip in ipairs(form.caps) do
		chip:SetShown(group)
		Mark(chip, chip.cap == draft.cap)
	end
	form.rolesLabel:SetShown(not group)
	for _, chip in ipairs(form.roles) do chip:SetShown(not group) end
	MarkRoles(form.roles)
	-- О правке в чат не пишем: строка нужна только новому объявлению.
	form.announce:SetShown(not draft.edit)
	form.announceLabel:SetShown(not draft.edit)
	form.submit:SetText(draft.edit and L.GROUPS_SAVE or L.GROUPS_SUBMIT)
end

---------------------------------------------------------------------------
-- Справа: моё объявление и заявки к нему
---------------------------------------------------------------------------
-- Все действия над заявкой r в меню правого щелчка: те же, что кнопки строки, и осмотр с шёпотом.
local function ApplicantMenu(r)
	local key, state, items = r.key, r.state, {}
	local function Add(text, fn) items[#items + 1] = { text = text, fn = fn } end
	if state == "new" then
		Add(L.GROUPS_SIGN, function() Groups.Sign(key) end)
		Add(L.GROUPS_MENU_SIGN_CALL, function() Groups.Invite(key) end)
		Add(L.GROUPS_REFUSE, function() Groups.Decline(key) end)
	elseif state == "signed" then
		Add(L.GROUPS_CALL, function() Groups.Invite(key) end)
		Add(L.GROUPS_DROP, function() Groups.Decline(key) end)
	elseif state == "invited" then
		Add(L.GROUPS_MENU_CALL_AGAIN, function() Groups.Invite(key) end)
		Add(L.GROUPS_DROP, function() Groups.Decline(key) end)
	end
	local a, who = r.a, r.who
	Add(L.MENU_INSPECT, function() Inspect(a) end)
	Add(L.MENU_WHISPER, function() Whisper(who) end)
	Menu(r, Views.Name(a.name, a.class), items)
end

local function ApplicantRow(i)
	local r = applicantRows[i]
	if r then return r end
	r = CreateFrame("Button", nil, own.child)
	r:SetSize(SIDE_W - 26, APPLICANT_H)
	local bg = r:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(1, 1, 1, 0.03)
	-- Новая заявка ждёт ответа, записанный занял место; у позванных подсветки нет.
	r.fresh = r:CreateTexture(nil, "BORDER")
	r.fresh:SetAllPoints()
	r.fresh:SetColorTexture(1, 0.82, 0, 0.07)
	r.roster = r:CreateTexture(nil, "BORDER")
	r.roster:SetAllPoints()
	r.roster:SetColorTexture(0.25, 1, 0.25, 0.08)
	local hl = r:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.07)
	-- Отказ и вычёркивание — крестик: большая кнопка в строке одна.
	r.refuse = CreateFrame("Button", nil, r, "UIPanelCloseButton")
	r.refuse:SetSize(24, 24)
	r.refuse:SetPoint("RIGHT", 0, 0)
	r.refuse:SetScript("OnClick", function() ns.SafeCall("groups: decline", Groups.Decline, r.key) end)
	TextTip(r.refuse, L.GROUPS_REFUSE, L.GROUPS_REFUSE_TIP)
	-- Заявку записывает, записанного зовёт в группу игры.
	r.take = Button(r, L.GROUPS_SIGN, 68, "sign", function()
		if r.state == "new" then Groups.Sign(r.key) else Groups.Invite(r.key) end
	end)
	r.take:SetHeight(20)
	r.take:SetPoint("RIGHT", r.refuse, "LEFT", 0, 0)
	TextTip(r.take, L.GROUPS_SIGN, L.GROUPS_SIGN_TIP)
	r.mark = FS(r, "GameFontDisableSmall", "RIGHT")
	r.mark:SetPoint("RIGHT", -6, 0)
	r.mark:SetText(L.GROUPS_INVITED_MARK)
	-- Осмотр — значок левее кнопок: он есть в каждой строке.
	r.inspect = CreateFrame("Button", nil, r)
	r.inspect:SetSize(20, 20)
	r.inspect:SetPoint("RIGHT", -96, 0)
	local glass = r.inspect:CreateTexture(nil, "ARTWORK")
	glass:SetAllPoints()
	glass:SetTexture("Interface\\Icons\\INV_Misc_Spyglass_03")
	glass:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	local glassHl = r.inspect:CreateTexture(nil, "HIGHLIGHT")
	glassHl:SetAllPoints()
	glassHl:SetColorTexture(1, 1, 1, 0.2)
	r.inspect:SetScript("OnClick", function() if r.a then ns.SafeCall("groups: inspect", Inspect, r.a) end end)
	TextTip(r.inspect, L.GROUPS_INSPECT, L.GROUPS_INSPECT_TIP)
	r.name = FS(r, "GameFontHighlight")
	r.name:SetPoint("TOPLEFT", 5, -4)
	r.name:SetWidth(SIDE_W - 26 - 124)
	r.sub = FS(r, "GameFontHighlightSmall")
	r.sub:SetPoint("BOTTOMLEFT", 5, 5)
	r.sub:SetWidth(SIDE_W - 26 - 124)
	for _, fs in ipairs({ r.name, r.sub }) do
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end
	r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	r:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			if self.a then ns.SafeCall("groups: applicant menu", ApplicantMenu, self) end
		elseif self.a and not Shift() then
			ns.SafeCall("groups: inspect", Inspect, self.a)
		elseif self.who then
			ns.SafeCall("groups: whisper", Whisper, self.who)
		end
	end)
	Tip(r, nil)
	applicantRows[i] = r
	return r
end

-- Заголовок раздела заявок: название с числом и черта под ним.
local function SectionRow(i)
	local h = sectionRows[i]
	if h then return h end
	h = CreateFrame("Frame", nil, own.child)
	h:SetSize(SIDE_W - 26, SECTION_H)
	h.text = FS(h, "GameFontNormalSmall")
	h.text:SetPoint("BOTTOMLEFT", 2, 4)
	local line = h:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 1, 1, 0.12)
	line:SetHeight(1)
	line:SetPoint("BOTTOMLEFT", 0, 1)
	line:SetPoint("BOTTOMRIGHT", 0, 1)
	sectionRows[i] = h
	return h
end

local function BuildOwn()
	own = CreateFrame("Frame", nil, side)
	own:SetAllPoints(side)
	own.title = Label(own, 0, 4, nil, "GameFontNormal")
	own.title:SetWidth(SIDE_W - 154)
	own.raid = Button(own, L.RAIDS_PLAN, 150, "raid", function() ns.RaidsPane.Open() end)
	own.raid:SetHeight(20)
	own.raid:SetPoint("TOPRIGHT", 0, 0)
	TextTip(own.raid, L.RAIDS_PLAN, L.RAIDS_PLAN_TIP)
	-- Название — одной строкой, примечание — не больше двух: ниже стоят роли и заявки.
	own.name = Label(own, 0, 26, nil, "GameFontHighlight")
	own.name:SetWidth(SIDE_W)
	if own.name.SetWordWrap then own.name:SetWordWrap(false) end
	own.note = Label(own, 0, 42, nil, "GameFontDisableSmall")
	own.note:SetWidth(SIDE_W)
	if own.note.SetMaxLines then own.note:SetMaxLines(2) end
	own.info = Label(own, 0, 70, nil, "GameFontHighlightSmall")
	own.info:SetWidth(SIDE_W)
	-- «Кого ещё ищем» — строка без кнопок: те же счётчики есть в «Изменить».
	own.need = CreateFrame("Frame", nil, own)
	own.need:SetPoint("TOPLEFT", 0, -88)
	own.need:SetSize(SIDE_W, 18)
	own.need:EnableMouse(true)
	own.need.text = FS(own.need, "GameFontDisableSmall")
	own.need.text:SetPoint("LEFT", 0, 0)
	own.need.text:SetWidth(SIDE_W)
	TextTip(own.need, L.GROUPS_FIELD_NEED, L.GROUPS_NEED_TIP)
	own.scroll = CreateFrame("ScrollFrame", nil, own, "UIPanelScrollFrameTemplate")
	own.scroll:SetPoint("TOPLEFT", 0, -108)
	own.scroll:SetPoint("BOTTOMRIGHT", -24, 30)
	own.child = CreateFrame("Frame", nil, own.scroll)
	own.child:SetSize(SIDE_W - 26, 10)
	own.scroll:SetScrollChild(own.child)
	own.none = FS(own.child, "GameFontDisableSmall")
	own.none:SetPoint("TOPLEFT", 2, -4)
	own.none:SetWidth(SIDE_W - 30)
	own.none:SetText(L.GROUPS_NO_APPLICANTS)
	-- «Позвать всех» встаёт в заголовок раздела записанных, когда их двое и больше.
	own.callAll = Button(own.child, L.GROUPS_CALL_ALL, 104, "invite all", function() Groups.InviteAll() end)
	own.callAll:SetHeight(18)
	TextTip(own.callAll, L.GROUPS_CALL_ALL, L.GROUPS_CALL_ALL_TIP)
	own.hint = Label(own, 0, 92, L.GROUPS_MINE_PLAYER_HINT, "GameFontDisableSmall")
	own.hint:SetWidth(SIDE_W)
	-- Три кнопки внизу во всю ширину панели: 104 + 4 + 112 + 4 + 104 = SIDE_W.
	local edit = Button(own, L.GROUPS_EDIT, 104, "edit", function()
		local mine = Groups.Mine()
		if mine then OpenForm(mine.mode) end
	end)
	edit:SetPoint("BOTTOMLEFT", 0, 2)
	-- Строка в общий чат — из щелчка: так она уходит и в канал игры (Chat.Send).
	local announce = Button(own, L.GROUPS_REPEAT, 112, "announce", function()
		local ok, why, arg = Groups.Announce()
		if not ok and why ~= "chat" then Say(why, arg) end
	end)
	announce:SetPoint("BOTTOMLEFT", edit, "BOTTOMRIGHT", 4, 0)
	Tip(announce, function(tt)
		tt:AddLine(L.GROUPS_REPEAT, 1, 0.82, 0)
		tt:AddLine(L.GROUPS_REPEAT_TIP:format(math.floor(C.GROUPS_ANNOUNCE_GAP / 60)), 1, 1, 1, true)
		local wait = Groups.AnnounceWait()
		if wait > 0 then tt:AddLine(Views.GroupWhy("repeat", wait), 1, 0.5, 0.5, true) end
	end)
	local lower = Button(own, L.GROUPS_LOWER, 104, "lower", function() Groups.Lower() end)
	lower:SetPoint("BOTTOMRIGHT", 0, 2)
	own.edit, own.announce, own.lower = edit, announce, lower
end

local function RenderApplicant(r, it)
	r.key, r.who, r.a, r.tip, r.state = it.key, it.who, it.a, it.tip, it.state
	r.name:SetText(it.name)
	r.sub:SetText(it.sub)
	r.fresh:SetShown(it.state == "new")
	r.roster:SetShown(it.state == "signed")
	-- Кнопки — у заявки и у записанного, которого ещё не звали; позванный и вошедший — отметка.
	local buttons = it.state == "new" or it.state == "signed"
	r.take:SetShown(buttons)
	r.refuse:SetShown(buttons)
	r.mark:SetShown(not buttons)
	if it.state == "new" then
		r.take:SetText(L.GROUPS_SIGN)
		r.take.tip = TipText(L.GROUPS_SIGN, L.GROUPS_SIGN_TIP)
		r.refuse.tip = TipText(L.GROUPS_REFUSE, L.GROUPS_REFUSE_TIP)
	elseif it.state == "signed" then
		r.take:SetText(L.GROUPS_CALL)
		r.take.tip = TipText(L.GROUPS_CALL, L.GROUPS_CALL_TIP)
		r.refuse.tip = TipText(L.GROUPS_DROP, L.GROUPS_DROP_TIP)
	else
		r.mark:SetText(it.state == "party" and L.GROUPS_PARTY_MARK or L.GROUPS_INVITED_MARK)
	end
end

local function RenderOwn(mine)
	local group = mine.mode == "G"
	own.title:SetText(group and L.GROUPS_MINE_GROUP or L.GROUPS_MINE_PLAYER)
	own.name:SetText(mine.title ~= "" and mine.title or L.GROUPS_ANYWHERE)
	own.note:SetText(mine.note)
	local left = Views.GroupLeft(mine)
	if group then
		own.info:SetText(L.GROUPS_MINE_SIZE:format(Groups.Size(), mine.cap, left))
	else
		own.info:SetText(L.GROUPS_TIP_ROLES:format(Groups.RoleText(mine.roles)) .. ". " .. L.GROUPS_MINE_LEFT:format(left))
	end
	own.need:SetShown(group)
	own.scroll:SetShown(group)
	own.hint:SetShown(not group)
	own.callAll:Hide()
	if not group then return end
	own.need.text:SetText(Views.GroupNeed(mine.roles))
	-- Разделы идут подряд: заголовок перед первой строкой каждого.
	local items, counts = Views.GroupApplicants()
	local y, section, headers = 0, nil, 0
	for i, it in ipairs(items) do
		if it.section ~= section then
			if section then y = y + SECTION_GAP end
			section = it.section
			headers = headers + 1
			local h = SectionRow(headers)
			h.section = section
			h.text:SetText(L["GROUPS_APPLICANTS_" .. section:upper()]:format(counts[section]))
			h:ClearAllPoints()
			h:SetPoint("TOPLEFT", own.child, "TOPLEFT", 0, -y)
			h:Show()
			if section == "signed" and counts.signed >= 2 then
				own.callAll:ClearAllPoints()
				own.callAll:SetPoint("BOTTOMRIGHT", h, "BOTTOMRIGHT", 0, 3)
				own.callAll:Show()
			end
			y = y + SECTION_H + 2
		end
		local r = ApplicantRow(i)
		RenderApplicant(r, it)
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", own.child, "TOPLEFT", 0, -y)
		r:Show()
		y = y + APPLICANT_H + 2
	end
	for i = #items + 1, #applicantRows do applicantRows[i]:Hide() end
	for i = headers + 1, #sectionRows do sectionRows[i]:Hide() end
	own.child:SetHeight(math.max(y, 10))
	own.none:SetShown(#items == 0)
end

---------------------------------------------------------------------------
-- Вкладка
---------------------------------------------------------------------------
local function RenderSide()
	-- Осмотр закрывает собой панель, а форма, список занятий и черновик под ним остаются.
	if ns.InspectPane.Target() then
		for _, f in ipairs({ idle, form, picker, own, raids }) do f:Hide() end
		inspect:Show()
		ns.InspectPane.Render()
		return
	end
	inspect:Hide()
	if ns.RaidsPane.Shown() then
		for _, f in ipairs({ idle, form, picker, own }) do f:Hide() end
		raids:Show()
		ns.RaidsPane.Render()
		return
	end
	raids:Hide()
	local mine = Groups.Mine()
	local state = editing and "form" or (mine and "own" or "idle")
	if state ~= "form" and picking then ClosePicker() end
	idle:SetShown(state == "idle")
	-- Список занятий показан вместо формы: под ним ничего не просвечивает.
	form:SetShown(state == "form" and not picking)
	picker:SetShown(state == "form" and picking)
	own:SetShown(state == "own")
	if state == "idle" then
		RaidButton(idle.raid)
		MarkRoles(idle.roles)
		local ilvl = Groups.MyIlvl()
		idle.ilvl.text:SetText(L.GROUPS_MY_ILVL:format(ilvl))
		idle.ilvl:SetShown(ilvl > 0)
	elseif state == "form" and picking then
		RenderPicker()
	elseif state == "form" then
		RenderForm()
	else
		RaidButton(own.raid)
		RenderOwn(mine)
	end
end

function Pane.Build(parent)
	pane = CreateFrame("Frame", nil, parent)
	pane:SetAllPoints(parent)
	BuildList()
	side = CreateFrame("Frame", nil, pane)
	side:SetPoint("TOPLEFT", SIDE_X, -8)
	side:SetSize(SIDE_W, BASE_H - SIDE_V)
	BuildIdle()
	BuildForm()
	BuildOwn()
	BuildPicker()
	inspect = ns.InspectPane.Build(side, SIDE_W, function() Pane.Render() end)
	raids = ns.RaidsPane.Build(side, SIDE_W, function() Pane.Render() end)
	Pane.frames.pane, Pane.frames.rows, Pane.frames.filters, Pane.frames.only = pane, rows, filters, onlyChips
	Pane.frames.idle, Pane.frames.form, Pane.frames.own, Pane.frames.picker = idle, form, own, picker
	Pane.frames.applicants, Pane.frames.sections, Pane.frames.pickerRows = applicantRows, sectionRows, pickerRows
	Pane.frames.list, Pane.frames.side, Pane.frames.inspect, Pane.frames.raids = list, side, inspect, raids
	pane:Hide()
	return pane
end

-- Раскладка под вставку width×height (UI.lua): доска шире, правая панель у правого края и выше.
-- Её содержимое привязано к её краям: кнопки снизу, списки заявок и занятий тянутся вниз.
function Pane.Layout(width, height)
	if not pane then return end
	local extra = math.max(0, math.floor(width - BASE_W))
	listW, sideX = LIST_W + extra, SIDE_X + extra
	PlaceOnly()
	list:SetWidth(listW)
	listChild:SetWidth(listW)
	empty:SetWidth(listW - 12)
	local textWidth = TextW()
	for _, r in ipairs(rows) do
		r:SetWidth(listW)
		r.name:SetWidth(textWidth)
		FitSub(r)
	end
	divider:ClearAllPoints()
	divider:SetPoint("TOPLEFT", sideX - 8, -10)
	divider:SetPoint("BOTTOMLEFT", sideX - 8, 10)
	side:ClearAllPoints()
	side:SetPoint("TOPLEFT", sideX, -8)
	side:SetHeight(math.max(BASE_H, math.floor(height)) - SIDE_V)
end

function Pane.Render()
	if not pane or not pane:IsShown() then return end
	RenderList()
	RenderSide()
end

function Pane.Show()
	if not pane then return end
	-- Доску не переспрашиваем: объявления приходят и при закрытой вкладке, запрос GQ уходит
	-- один раз после входа (Groups.lua).
	pane:Show()
	Pane.Render()
end

function Pane.Hide()
	if not pane or not pane:IsShown() then return end
	CloseForm()
	ns.InspectPane.Close(true)
	ns.RaidsPane.Close(true)
	pane:Hide()
end

-- Форма объявления из кода (команды, тесты): mode — "G" или "P".
function Pane.Open(mode)
	if pane and pane:IsShown() then OpenForm(mode) end
end

-- Изменения доски и своего объявления рисуем сразу. Минуты до снятия объявления идут сами:
-- их раз в полминуты обновляет общий тик окна (UI.lua), своего таймера у вкладки нет.
ns.On("GROUPS", function()
	if pane and pane:IsVisible() then Pane.Render() end
end)
