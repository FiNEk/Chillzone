-- Chillzone: окно — как «Гильдия и сообщества»: рамка ButtonFrameTemplate с портретом, вкладки-
-- значки на правом краю. Сверху повседневные: Чат, Группы, Мастера, Перепись, Заявки (главам и офицерам).
-- Ниже, с отступом, служебные: Настройки и «Управление».
-- «Управление» собирает пять разделов с переключателем на месте названия вкладки: «Объединение»
-- (UnionPane.lua: глава главной гильдии управляет составом, офицер гильдии вне объединения запрашивает
-- связь), «Состав» (RosterPane.lua: состав своей гильдии и исключение по очереди) и «Кадры»
-- (TransferPane.lua: исключение и перенос игроков между гильдиями) — главам и офицерам гильдий
-- объединения, «Отладка» (Debug.lua, главы и офицеры) и «Журнал» (JournalPane.lua, любой игрок).
-- Кому нет ни «Объединения», ни «Кадров», ни «Отладки», значка «Управления» не видит: журнал открывает
-- кнопка в Настройках.
-- Чат рисует ChatPane.lua, Перепись — CensusPane.lua, Отладку — список строк из Debug.lua во вставке
-- окна. Кнопка у миникарты — LibDBIcon, объект запуска — LibDataBroker.
-- Размер окна игрок меняет уголком справа внизу. Меньше 860×490 окно не бывает. Вкладки свёрстаны
-- под исходное окно 814×426 (вставка 804×340), а лишнее место каждая раздаёт своим спискам и колонкам
-- (Layout вкладок): уже у наименьшего окна списки длиннее, чем в исходном.
local ADDON, ns = ...

local L = ns.L
local U = ns.Util

local UI = {}
ns.UI = UI

local ROW_H = 18
local MIN_W, MIN_H = 860, 490
local INSET_W, INSET_H = 10, 86 -- вставка уже и ниже окна: (4,-60) → (-6,26)
local GRIP = 16 -- уголок растягивания
local TABS_W = 40 -- столбец значков справа за окном: окно с ним не шире экрана
-- Вкладки со своей раскладкой под размер вставки: Layout(ширина, высота, live). live — игрок ещё
-- тянет уголок: раскладывается только открытая вкладка и только дешёвое, остальное — по отпусканию.
local LAYOUTS = { "CensusPane", "GroupsPane", "CraftersPane", "WishesPane", "RosterPane", "TransferPane", "UnionPane", "RecruitPane" }
local PANE_OF = {
	census = "CensusPane", groups = "GroupsPane", crafters = "CraftersPane", wishes = "WishesPane", roster = "RosterPane",
	transfer = "TransferPane", union = "UnionPane", join = "RecruitPane", requests = "RecruitPane",
}
-- Значок аддона: логотип «Chill Zone», обрезанный по золотому кольцу (media/icon.tga, 64×64 TGA
-- с прозрачностью). Он уже круглый, маска не нужна. Логотип целиком — media/logo.tga, для списка аддонов (toc).
local ICON = "Interface\\AddOns\\" .. ADDON .. "\\media\\icon"
-- Значки на правом краю. service — служебная группа: она стоит под повседневной с большим отступом.
local TABS = {
	{ key = "chat", text = "TAB_CHAT", icons = { "Interface\\Icons\\UI_Chat", "Interface\\Icons\\INV_Letter_15" } },
	{ key = "groups", text = "TAB_GROUPS", icons = { "Interface\\Icons\\INV_Misc_GroupNeedMore", "Interface\\Icons\\Ability_Warrior_BattleShout" } },
	{ key = "crafters", text = "TAB_CRAFTERS", icons = { "Interface\\Icons\\Trade_BlackSmithing", "Interface\\Icons\\INV_Hammer_20" } },
	{ key = "wishes", text = "TAB_WISHES", icons = { "Interface\\Icons\\INV_Scroll_03", "Interface\\Icons\\INV_Misc_Note_01" } },
	{ key = "census", text = "TAB_CENSUS", icons = { "Interface\\Icons\\achievement_guildperk_everybodysfriend", "Interface\\Icons\\INV_Misc_Book_09" } },
	{ key = "requests", text = "TAB_REQUESTS", icons = { "Interface\\Icons\\INV_Letter_15" } },
	{ key = "settings", text = "TAB_SETTINGS", icons = { "Interface\\Icons\\INV_Misc_Gear_01" }, service = true },
	{ key = "manage", text = "TAB_MANAGE", icons = { "Interface\\Icons\\Trade_Engineering", "Interface\\Icons\\INV_Misc_Spyglass_03" }, service = true },
}
-- Разделы «Управления» в порядке кнопок переключателя. Ключ раздела — это и открытая страница
-- (UI.Current, UI.Toggle, команды), а значок «Управления» только ведёт к одному из них.
local SECTIONS = {
	{ key = "union", text = "TAB_UNION" },
	{ key = "roster", text = "TAB_ROSTER" },
	{ key = "transfer", text = "TAB_TRANSFER" },
	{ key = "debug", text = "TAB_DEBUG" },
	{ key = "journal", text = "TAB_JOURNAL" },
}
local IS_SECTION, TITLES = {}, {}
for _, def in ipairs(SECTIONS) do IS_SECTION[def.key], TITLES[def.key] = true, def.text end
for _, def in ipairs(TABS) do TITLES[def.key] = def.text end
-- Без членства в объединении открываются только эти страницы, остальные заменяет экран вступления.
local OPEN_TO_ALL = { settings = true, union = true, journal = true }
-- Между значками и перед служебной группой. Восемь значков у главы и офицера: 36 + 8 * 32 + 6 * 14 + 30 =
-- 406 из 490 по высоте окна; при восьми значках и отступах 20 и 44 столбец уходил на 30 ниже нижнего края
-- окна высотой 426.
local TAB_GAP, SERVICE_GAP = 14, 30
local SECTION_H = 26 -- высота кнопки раздела: строка названия вкладки над вставкой
local DEBUG_EVERY = 5 -- «Отладка» обновляется чаще остальных: там счётчики и состояние реле
local ACTIVITY_EVERY = 0.25 -- строка «что идёт сейчас» и обратные отсчёты на кнопках
local ACTIVITY_WIDTH = 300 -- длиннее текст обрезается, самые длинные строки сюда помещаются
local DOTS = {
	done = "Interface\\FriendsFrame\\StatusIcon-Online",
	wait = "Interface\\FriendsFrame\\StatusIcon-Away",
	work = "Interface\\FriendsFrame\\StatusIcon-Away",
	block = "Interface\\FriendsFrame\\StatusIcon-DnD",
	fail = "Interface\\FriendsFrame\\StatusIcon-DnD",
}
local frame, body, scroll, child, settings = nil, nil, nil, nil, nil
local width, height = MIN_W, MIN_H -- размер окна, под который разложены вкладки
local laidOut, sizing = false, false -- вкладки уже раскладывались; игрок тянет за уголок
local status, heading -- шапка (крупно и мелко) и название вкладки слева вверху
local activity, refreshButton -- что идёт сейчас и кнопка обновления
local titleText -- свой текст заголовка, если у рамки нет SetTitle
local tabs, rows, checks = {}, {}, {}
local switcher, sections = nil, {} -- переключатель разделов «Управления» и его кнопки
local current = "chat"
local lastSection = "union" -- куда ведёт значок «Управления»: последний открытый раздел, если он доступен
local minimapLauncher, minimapBadge
local SelectTab

local function SetTip(owner, tip)
	owner:SetScript("OnEnter", function(self)
		if not self.tip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		ns.SafeCall("tooltip", self.tip, GameTooltip)
		GameTooltip:Show()
	end)
	owner:SetScript("OnLeave", function() GameTooltip:Hide() end)
	owner.tip = tip
end

-- Значок «?» (media/help.tga: золотой знак в круге) у надписи, за которой важное пояснение: на неё
-- саму навести мышь не догадаются. Подсказка — при наведении на значок. Ставит значок владелец (SetPoint),
-- подсказку меняет полем tip: UI.HelpTip(заголовок, текст) или nil.
local HELP_ICON = "Interface\\AddOns\\" .. ADDON .. "\\media\\help"
local HELP_SIZE = 16

function UI.HelpTip(title, text)
	return function(tt)
		if title and title ~= "" then tt:AddLine(title, 1, 0.82, 0) end
		if text then tt:AddLine(text, 1, 1, 1, true) end
	end
end

function UI.Help(parent, title, text)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(HELP_SIZE, HELP_SIZE)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetAllPoints()
	icon:SetTexture(HELP_ICON)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetTexture(HELP_ICON)
	hl:SetBlendMode("ADD")
	SetTip(b, text and UI.HelpTip(title, text) or nil)
	return b
end

local function Exists(path)
	local f = rawget(_G, "GetFileIDFromPath")
	if type(f) ~= "function" then return true end
	local ok, id = pcall(f, path)
	return not ok or id ~= nil
end

local function FirstIcon(paths)
	for _, p in ipairs(paths) do
		if Exists(p) then return p end
	end
	return "Interface\\Icons\\INV_Misc_QuestionMark"
end

---------------------------------------------------------------------------
-- Строки «Отладки»
---------------------------------------------------------------------------
local function Row(i)
	local r = rows[i]
	if r then return r end
	r = CreateFrame("Button", nil, child)
	r:SetHeight(ROW_H)
	r.left = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	r.left:SetJustifyH("LEFT")
	r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	r.right:SetJustifyH("RIGHT")
	r.right:SetPoint("RIGHT", -4, 0)
	r.left:SetPoint("LEFT", 4, 0)
	r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
	r.left:SetWordWrap(false)
	local hl = r:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	SetTip(r, nil)
	rows[i] = r
	return r
end

local function RenderRows(lines)
	child:SetWidth(scroll:GetWidth() or (UI.InsetSize() - 40))
	local y = 0
	for i, line in ipairs(lines) do
		local r = Row(i)
		if line.gap then y = y + 8 end
		r:ClearAllPoints()
		r:SetPoint("TOPLEFT", child, "TOPLEFT", (line.indent or 0) * 18, -y)
		r:SetPoint("RIGHT", child, "RIGHT", 0, 0)
		r.left:SetFontObject(line.header and "GameFontNormal" or "GameFontHighlightSmall")
		r.left:SetText(line.text or "")
		r.right:SetText(line.right or "")
		r.tip = line.tip
		r:EnableMouse(line.tip ~= nil)
		r:Show()
		y = y + ROW_H
	end
	for i = #lines + 1, #rows do rows[i]:Hide() end
	child:SetHeight(math.max(y, 10))
end

---------------------------------------------------------------------------
-- Настройки
---------------------------------------------------------------------------
local settingsY = 16 -- отступ сверху для следующей строки настроек

local function Check(key, text, tip, get, set, x)
	local c = CreateFrame("CheckButton", nil, settings, "UICheckButtonTemplate")
	c:SetSize(26, 26)
	c:SetPoint("TOPLEFT", settings, "TOPLEFT", x or 16, -settingsY)
	if not x then settingsY = settingsY + 30 end
	local label = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	label:SetPoint("LEFT", c, "RIGHT", 4, 0)
	label:SetText(text)
	c.get = get
	c:SetScript("OnClick", function(self) ns.SafeCall("check " .. key, set, self:GetChecked() and true or false) end)
	SetTip(c, function(tt)
		tt:AddLine(text, 1, 0.82, 0)
		tt:AddLine(tip, 1, 1, 1, true)
	end)
	checks[#checks + 1] = c
	return c
end

-- Вкладка чата игры для копий строк: кнопка и свой список открытых вкладок. Не UIDropDownMenu:
-- его общие глобалы на Forever дают taint, как и стандартные popup. Окна чата только читаем.
local ITEM_H = 20
local picker = { items = {} } -- label, button, list, empty, items
UI.picker = picker
local RenderList

local function RenderPicker()
	local b = picker.button
	if not b then return end
	local open, labels, missing = {}, {}, false
	for _, w in ipairs(ns.Chat.MirrorWindows()) do open[U.Fold(w.name)] = true end
	for _, name in ipairs(ns.Chat.SelectedWindows()) do
		local label = name == "" and L.WINDOW_MAIN or name
		if name ~= "" and not open[U.Fold(name)] then
			label, missing = "|cffff6060" .. L.WINDOW_GONE:format(name) .. "|r", true
		end
		labels[#labels + 1] = label
	end
	picker.selectedText = table.concat(labels, ", ")
	local text = #labels == 1 and labels[1] or L.WINDOW_COUNT:format(#labels)
	if #labels > 1 and missing then text = "|cffff6060" .. text .. "|r" end
	b:SetText(text)
	local mirror = ns.char.chatMirror ~= false
	b:SetEnabled(mirror)
	picker.label:SetFontObject(mirror and "GameFontHighlight" or "GameFontDisable")
	if not mirror then
		picker.list:Hide()
	elseif picker.list:IsShown() then
		RenderList()
	end
end

local function Pick(value)
	ns.Chat.ToggleWindow(value)
	RenderPicker()
end

ns.On("CHAT_WINDOWS", RenderPicker)

local function PickerItem(i)
	local it = picker.items[i]
	if it then return it end
	it = CreateFrame("Button", nil, picker.list)
	it:SetHeight(ITEM_H)
	it:SetPoint("TOPLEFT", picker.list, "TOPLEFT", 6, -6 - (i - 1) * ITEM_H)
	it:SetPoint("RIGHT", picker.list, "RIGHT", -6, 0)
	it.check = it:CreateTexture(nil, "ARTWORK")
	it.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
	it.check:SetSize(16, 16)
	it.check:SetPoint("LEFT", 0, 0)
	it.text = it:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	it.text:SetPoint("LEFT", 20, 0)
	it.text:SetPoint("RIGHT", -4, 0)
	it.text:SetJustifyH("LEFT")
	it.text:SetWordWrap(false)
	local hl = it:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.1)
	it:SetScript("OnClick", function(self) ns.SafeCall("window pick", Pick, self.value) end)
	picker.items[i] = it
	return it
end

-- Список собирается заново при открытии и после выбора: вкладки могли создать, закрыть
-- или переименовать. Закрытые выбранные вкладки оставляем, чтобы можно было снять галочку.
RenderList = function()
	local list = picker.list
	local entries = { { text = L.WINDOW_MAIN, value = "" } }
	local known = { [""] = true }
	for _, w in ipairs(ns.Chat.MirrorWindows()) do
		known[U.Fold(w.name)] = true
		if w.frame ~= DEFAULT_CHAT_FRAME then entries[#entries + 1] = { text = w.name, value = w.name } end
	end
	local noOthers = #entries == 1
	for _, name in ipairs(ns.Chat.SelectedWindows()) do
		if not known[U.Fold(name)] then
			entries[#entries + 1] = { text = "|cffff6060" .. L.WINDOW_GONE:format(name) .. "|r", value = name }
		end
	end
	for i, e in ipairs(entries) do
		local it = PickerItem(i)
		it.value = e.value
		it.text:SetText(e.text)
		it.check:SetShown(ns.Chat.WindowSelected(e.value))
		it:Show()
	end
	for i = #entries + 1, #picker.items do picker.items[i]:Hide() end
	local h = 12 + #entries * ITEM_H
	local empty = picker.empty
	empty:ClearAllPoints()
	empty:SetPoint("TOPLEFT", list, "TOPLEFT", 10, -h)
	empty:SetShown(noOthers)
	if noOthers then h = h + math.max(28, empty:GetStringHeight() or 0) + 6 end
	list:SetHeight(h)
end

local function ToggleList()
	if picker.list:IsShown() then
		picker.list:Hide()
		return
	end
	RenderList()
	picker.list:Show()
end

local function BuildPicker()
	local label = settings:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	label:SetPoint("TOPLEFT", settings, "TOPLEFT", 46, -settingsY - 6)
	label:SetText(L.WINDOW_TITLE .. ":")
	local b = CreateFrame("Button", nil, settings, "UIPanelButtonTemplate")
	b:SetSize(220, 22)
	b:SetPoint("LEFT", label, "RIGHT", 8, 0)
	b:SetScript("OnClick", function() ns.SafeCall("window list", ToggleList) end)
	SetTip(b, function(tt)
		tt:AddLine(L.WINDOW_TITLE, 1, 0.82, 0)
		tt:AddLine(picker.selectedText, 1, 1, 1, true)
	end)
	-- Как выбрать вкладки и добавить новую — за значком «?» справа от кнопки. Он виден и при
	-- выключенных копиях: у выключенной кнопки игра подсказку не показывает.
	local help = UI.Help(b)
	help:SetPoint("LEFT", b, "RIGHT", 6, 0)
	help.tip = function(tt)
		tt:AddLine(L.WINDOW_TITLE, 1, 0.82, 0)
		tt:AddLine(L.WINDOW_TIP, 1, 1, 1, true)
		if type(rawget(_G, "Chattynator")) == "table" then
			tt:AddLine(L.WINDOW_CHATTYNATOR_TIP, 1, 1, 1, true)
		end
	end
	local list = CreateFrame("Frame", nil, settings)
	list:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -2)
	list:SetWidth(260)
	list:SetFrameStrata("DIALOG")
	list:EnableMouse(true)
	local edge = list:CreateTexture(nil, "BACKGROUND", nil, -1)
	edge:SetPoint("TOPLEFT", -1, 1)
	edge:SetPoint("BOTTOMRIGHT", 1, -1)
	edge:SetColorTexture(0.5, 0.5, 0.5, 0.9)
	local bg = list:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0.06, 0.06, 0.06, 0.96)
	local empty = list:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	empty:SetWidth(240)
	empty:SetJustifyH("LEFT")
	empty:SetText(L.WINDOW_NONE)
	list:Hide()
	-- Список — ребёнок настроек: без этого он снова появится вместе с ними.
	settings:SetScript("OnHide", function() list:Hide() end)
	picker.label, picker.button, picker.list, picker.empty = label, b, list, empty
	settingsY = settingsY + 30
end

-- ПКМ по метке канала в чате игры. Своя рамка, как у меню людей: общие dropdown игры не меняем.
local tagMenu

local function RefreshTagMenu(m)
	local reason = ns.Chat.WindowCreateError()
	m.create:SetEnabled(not reason)
	m.create.text:SetText(reason or L.WINDOW_CREATE)
	m.create.text:SetFontObject(reason and "GameFontDisableSmall" or "GameFontHighlightSmall")
end

local function WatchTagMenu(m, dt)
	local down = IsMouseButtonDown("LeftButton") or IsMouseButtonDown("RightButton")
	if not down then
		m.waitForRelease = false
	elseif not m.waitForRelease and not m:IsMouseOver() then
		m:Hide()
		return
	end
	m.elapsed = (m.elapsed or 0) + (dt or 0)
	if m.elapsed >= 0.1 then m.elapsed = 0; RefreshTagMenu(m) end
end

function UI.TagMenu()
	if tagMenu then return tagMenu end
	local m = CreateFrame("Frame", nil, UIParent)
	m:SetSize(220, 12 + 2 * ITEM_H)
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
	m.title = m:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	m.title:SetPoint("TOPLEFT", 10, -6)
	m.title:SetPoint("RIGHT", -10, 0)
	m.title:SetHeight(ITEM_H)
	m.title:SetJustifyH("LEFT")
	local b = CreateFrame("Button", nil, m)
	b:SetPoint("TOPLEFT", 6, -6 - ITEM_H)
	b:SetPoint("RIGHT", -6, 0)
	b:SetHeight(ITEM_H)
	b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.text:SetPoint("LEFT", 4, 0)
	b.text:SetPoint("RIGHT", -4, 0)
	b.text:SetJustifyH("LEFT")
	b.text:SetWordWrap(false)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.1)
	b:SetScript("OnClick", function()
		m:Hide()
		ns.SafeCall("create chat window", ns.Chat.CreateWindow)
	end)
	m.create = b
	m:SetScript("OnUpdate", ns.Perf.Wrap("tag menu", WatchTagMenu))
	m:Hide()
	tagMenu = m
	return m
end

function UI.HideTagMenu()
	if tagMenu then tagMenu:Hide() end
end

function UI.OpenTagMenu(tier)
	if not ns.Chat.TIER_LEVEL[tier] then return false end
	local m = UI.TagMenu()
	if m:IsShown() and m.tier == tier then m:Hide(); return true end
	GameTooltip:Hide()
	m.tier, m.waitForRelease, m.elapsed = tier, true, 0
	m.title:SetText(L["TIER_" .. tier])
	local x, y = GetCursorPosition()
	local scale = UIParent:GetEffectiveScale() or 1
	m:ClearAllPoints()
	m:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", x / scale, y / scale)
	RefreshTagMenu(m)
	m:Show()
	return true
end

-- Цвет текста общего чата: своя палитра. ColorPickerFrame — такой же общий глобал игры, как UIDropDownMenu.
local SWATCH = 20
local swatches = {}
UI.swatches = swatches

local function RenderSwatches()
	local chosen = ns.Chat.TextColor()
	for _, s in ipairs(swatches) do s.ring:SetShown(s.hex == chosen) end
end

local function PickColor(hex)
	ns.db.settings.chatColor = hex
	RenderSwatches()
	ns.ChatPane.Reload()
end

local function Swatch(i, hex)
	local s = CreateFrame("Button", nil, settings)
	s:SetSize(SWATCH, SWATCH)
	s.hex = hex
	s.ring = s:CreateTexture(nil, "BACKGROUND", nil, -1)
	s.ring:SetAllPoints()
	s.ring:SetColorTexture(1, 1, 1, 1)
	-- Чёрный зазор: иначе рамка выбранного сливается с белым и жёлтым квадратом.
	local gap = s:CreateTexture(nil, "BACKGROUND")
	gap:SetPoint("TOPLEFT", 2, -2)
	gap:SetPoint("BOTTOMRIGHT", -2, 2)
	gap:SetColorTexture(0, 0, 0, 1)
	local fill = s:CreateTexture(nil, "ARTWORK")
	fill:SetPoint("TOPLEFT", 3, -3)
	fill:SetPoint("BOTTOMRIGHT", -3, 3)
	fill:SetColorTexture(ns.Chat.HexToRGB(hex))
	local hl = s:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.2)
	s:SetScript("OnClick", function(self) ns.SafeCall("chat color", PickColor, self.hex) end)
	SetTip(s, function(tt)
		tt:AddLine(L.CHAT_COLOR, 1, 0.82, 0)
		tt:AddLine(L.CHAT_COLOR_TIP, 1, 1, 1, true)
	end)
	swatches[i] = s
	return s
end

-- Палитра стоит справа на строке следующей настройки: отдельный ряд в окно по высоте не помещается.
local function BuildSwatches()
	local label = settings:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	label:SetPoint("TOPLEFT", settings, "TOPLEFT", 260, -settingsY - 6)
	label:SetText(L.CHAT_COLOR .. ":")
	local prev, gap = label, 8
	for i, hex in ipairs(ns.Chat.COLORS) do
		local s = Swatch(i, hex)
		s:SetPoint("LEFT", prev, "RIGHT", gap, 0)
		prev, gap = s, 4
	end
end

local function BuildSettings(parent)
	settings = CreateFrame("Frame", nil, parent)
	settings:SetAllPoints(parent)
	Check("map", L.CHECK_MAP, L.CHECK_MAP_TIP, function() return ns.db.settings.showMap end, function(on) ns.Map.SetEnabled(on) end)
	Check("mapOpenMapWide", L.CHECK_MAP_OPENMAP_WIDE, L.CHECK_MAP_OPENMAP_WIDE_TIP,
		function() return ns.db.settings.mapOpenMapWide == true end, function(on)
			ns.db.settings.mapOpenMapWide = on
			ns.Fire("SETTINGS")
		end)
	-- Настройки канала игры — справа на строках «Общий чат» и «Дублировать»: по высоте окна
	-- отдельные строки не помещаются.
	UI.channelCheck = Check("channel", L.CHECK_CHANNEL, L.CHECK_CHANNEL_TIP,
		function() return ns.char.chatViaChannel ~= false end, function(on) if ns.Channel then ns.Channel.SetEnabled(on) end end, 260)
	Check("chat", L.CHECK_CHAT, L.CHECK_CHAT_TIP, function() return ns.char.chatOn end, function(on)
		ns.char.chatOn = on
		ns.Fire("CHAT_WINDOWS")
		ns.Print(on and L.CHAT_ON or L.CHAT_OFF)
	end)
	UI.hideUnconfirmedCheck = Check("hideUnconfirmed", L.CHECK_HIDE_UNCONFIRMED, L.CHECK_HIDE_UNCONFIRMED_TIP,
		function() return ns.char.chatHideUnconfirmed == true end, function(on) ns.char.chatHideUnconfirmed = on end, 260)
	Check("mirror", L.CHECK_MIRROR, L.CHECK_MIRROR_TIP, function() return ns.char.chatMirror end, function(on)
		ns.char.chatMirror = on
		ns.Fire("CHAT_WINDOWS")
		RenderPicker()
	end)
	BuildPicker()
	BuildSwatches()
	Check("time", L.CHECK_TIME, L.CHECK_TIME_TIP, function() return ns.char.chatTime end, function(on)
		ns.char.chatTime = on
		ns.ChatPane.Reload()
	end)
	UI.guildTagsUpper = Check("guildTagsUpper", L.CHECK_GUILD_TAGS_UPPER, L.CHECK_GUILD_TAGS_UPPER_TIP,
		function() return ns.char.chatGuildTagsUpper end, function(on)
			ns.char.chatGuildTagsUpper = on
			ns.ChatPane.Reload()
		end, 260)
	Check("minimap", L.CHECK_MINIMAP, L.CHECK_MINIMAP_TIP, function() return not ns.db.settings.minimap.hide end, function(on)
		ns.db.settings.minimap.hide = not on
		UI.UpdateMinimapButton()
	end)
	Check("recruits", L.CHECK_RECRUITS, L.CHECK_RECRUITS_TIP,
		function() return not ns.Recruit.NoContactMe() end, function(on) ns.Recruit.SetNoContact(not on) end)
	UI.wishesCheck = Check("wishes", L.CHECK_WISHES, L.CHECK_WISHES_TIP,
		function() return ns.Wishes.Enabled() end, function(on) ns.Wishes.SetEnabled(on) end)
	-- Журнал нужен любому игроку, а значок «Управления» есть не у всех: кнопка в правом верхнем углу,
	-- где справа от «Кругов на карте» пусто. У кого «Управление» есть, она открывает его раздел.
	local journal = CreateFrame("Button", nil, settings, "UIPanelButtonTemplate")
	journal:SetSize(170, 22)
	journal:SetPoint("TOPRIGHT", settings, "TOPRIGHT", -16, -18)
	journal:SetText(L.SETTINGS_JOURNAL)
	journal:SetScript("OnClick", function() ns.SafeCall("settings journal", SelectTab, "journal") end)
	SetTip(journal, function(tt)
		tt:AddLine(L.SETTINGS_JOURNAL, 1, 0.82, 0)
		tt:AddLine(L.SETTINGS_JOURNAL_TIP, 1, 1, 1, true)
	end)
	UI.journalButton = journal
	local hint = settings:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	hint:SetPoint("TOPLEFT", settings, "TOPLEFT", 20, -settingsY - 8)
	hint:SetPoint("RIGHT", settings, "RIGHT", -20, 0)
	hint:SetJustifyH("LEFT")
	hint:SetText(L.SETTINGS_HINT)
	settings:Hide()
end

---------------------------------------------------------------------------
-- Окно
---------------------------------------------------------------------------
-- Заголовок окна (Views.Title): с просьбой обновиться, когда вышла версия новее.
function UI.RenderTitle()
	if not frame then return end
	local text = ns.Views.Title()
	if titleText then
		titleText:SetText(text)
	else
		pcall(frame.SetTitle, frame, text)
	end
end

-- Шапка окна: текст из Views.Status (общий счёт всех гильдий «Чиллзон»).
function UI.RenderStatus()
	if not status or not frame:IsShown() then return end
	local st = ns.Views.Status()
	status.big:SetText(st.big)
	status.small:SetText(st.small)
	-- Наведение — на ширину текста, а не на все 300 точек.
	local w = math.max(status.big:GetStringWidth() or 0, status.small:GetStringWidth() or 0)
	if w > 0 then status:SetWidth(math.ceil(w) + 4) end
	UI.RenderActivity()
end

-- Строка «что идёт сейчас» и кнопка обновления. Опрос только при открытом окне.
function UI.RenderActivity()
	if not activity or not frame:IsShown() then return end
	local row = ns.Views.Activity()
	activity:SetShown(row ~= nil)
	activity.kind = row and row.kind or nil
	if row then
		activity.text:SetText(row.text)
		activity.dot:SetTexture(DOTS[row.kind] or DOTS.wait)
		-- Наведение — на ширину текста и точку, а не на всю возможную длину.
		local w = activity.text:GetStringWidth() or 0
		activity:SetWidth(math.ceil(math.min(w, ACTIVITY_WIDTH)) + 16)
	end
	local available = ns.Refresh.Available()
	refreshButton:SetShown(available)
	if not available then return end
	local busy, wait = ns.Refresh.Busy(), ns.Refresh.Wait()
	refreshButton:SetEnabled(not busy and wait <= 0)
	if busy then refreshButton:SetText(L.REFRESH_BUSY)
	elseif wait > 0 then refreshButton:SetText(L.REFRESH_IN:format(math.ceil(wait)))
	else refreshButton:SetText(L.REFRESH) end
end

-- «Заявки» (общая очередь, RecruitSync.IsOfficer) и «Отладка» (Debug.Allowed) — только главам и
-- офицерам, «Объединение» — главе объединения и офицерам гильдий вне его, «Кадры» — по правам
-- Transfer.Rights: звание могли поменять при открытом окне. «Управление» видно, когда из его разделов
-- доступно что-то кроме журнала. «Желания» — пока их не выключили в настройках (Wishes.Enabled).
local function Allowed(key)
	if key == "requests" then return ns.RecruitSync.IsOfficer() end
	if key == "transfer" or key == "roster" then return ns.Transfer.Rights() ~= nil end
	if key == "debug" then return ns.Debug.Allowed() end
	if key == "union" then return ns.Security.CanManageUnion() or ns.Security.CanRequestUnion() end
	if key == "manage" then return Allowed("union") or Allowed("transfer") or Allowed("debug") end
	if key == "wishes" then return ns.Wishes.Enabled() end
	return true
end

-- Раздел, который открывает значок «Управления»: последний открытый, иначе первый доступный.
local function Page(key)
	if key ~= "manage" then return key end
	if Allowed(lastSection) then return lastSection end
	for _, def in ipairs(SECTIONS) do
		if Allowed(def.key) then return def.key end
	end
	return "journal"
end

-- Видимые значки идут подряд, без дыр; служебная группа отделена отступом. Кнопки разделов
-- показаны по правам, а весь переключатель — только на странице раздела (RenderSwitcher).
local function SyncTabs()
	local prev, service
	for _, def in ipairs(TABS) do
		local b, allowed = tabs[def.key], Allowed(def.key)
		b:SetShown(allowed)
		if allowed then
			b:ClearAllPoints()
			if prev then
				b:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -(def.service and not service and SERVICE_GAP or TAB_GAP))
			else
				b:SetPoint("TOPLEFT", frame, "TOPRIGHT", 0, -36)
			end
			service = service or def.service
			prev = b
		end
	end
	for _, def in ipairs(SECTIONS) do sections[def.key]:SetShown(Allowed(def.key)) end
	if not Allowed(current) then current = "chat" end
end

-- Чей значок отмечен: у раздела — «Управления», а журнал без него — Настроек, откуда его открывают.
local function Owner(key)
	if not IS_SECTION[key] then return key end
	return tabs.manage:IsShown() and "manage" or "settings"
end

-- Название раздела; у «Кадров» с ним число просьб к игроку, как у «Заявок» в подсказке значка.
local function SectionTitle(def)
	local count = def.key == "transfer" and ns.Transfer.Count() or 0
	return count > 0 and L.TAB_TRANSFER_COUNT:format(count) or L[def.text]
end

-- Переключатель стоит на месте названия вкладки: выбранный раздел золотой и подчёркнут, как
-- заголовок, остальные серые. Ширина кнопки — по надписи, скрытые разделы места не занимают.
local function RenderSwitcher()
	local on = IS_SECTION[current] and tabs.manage:IsShown() or false
	switcher:SetShown(on)
	if not on then return false end
	local prev
	for _, def in ipairs(SECTIONS) do
		local b = sections[def.key]
		if b:IsShown() then
			local selected = def.key == current
			b.text:SetText(SectionTitle(def))
			if selected then b.text:SetTextColor(1, 0.82, 0) else b.text:SetTextColor(0.6, 0.6, 0.6) end
			b.line:SetShown(selected)
			local w = b.text:GetStringWidth()
			b:SetWidth(type(w) == "number" and w > 0 and math.ceil(w) + 16 or 120)
			b:ClearAllPoints()
			if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("LEFT", switcher, "LEFT", 0, 0) end
			prev = b
		end
	end
	return true
end

function UI.Render()
	if not frame or not frame:IsShown() then return end
	SyncTabs()
	UI.UpdateBadges()
	if current ~= "union" then ns.UnionPane.Hide() end
	if current ~= "transfer" then ns.TransferPane.Hide() end
	if current ~= "roster" then ns.RosterPane.Hide() end
	if current ~= "journal" then ns.JournalPane.Hide() end
	if not ns.IsMember() and not OPEN_TO_ALL[current] then current = "join"
	elseif ns.IsMember() and current == "join" then current = "census" end
	if IS_SECTION[current] then lastSection = current end
	local owner = Owner(current)
	for key, tab in pairs(tabs) do tab:SetChecked(key == owner) end
	local switched = RenderSwitcher()
	if current ~= "requests" then ns.RecruitPane.HideInbox() end
	if current ~= "groups" then ns.GroupsPane.Hide() end
	if current ~= "crafters" then ns.CraftersPane.Hide() end
	if current ~= "wishes" then ns.WishesPane.Hide() end
	UI.RenderStatus()
	if current == "join" then
		heading:SetText(L.RECRUIT_TITLE)
		ns.ChatPane.Hide()
		body:Show()
		scroll:Hide()
		settings:Hide()
		ns.CensusPane.Hide()
		ns.RecruitPane.Show()
		return
	end
	ns.RecruitPane.Hide()
	-- У чата название канала рисует ChatPane, у разделов «Управления» его заменяет переключатель.
	heading:SetText(current ~= "chat" and not switched and TITLES[current] and L[TITLES[current]] or "")
	if current == "chat" then
		body:Hide()
		ns.ChatPane.Show()
		return
	end
	ns.ChatPane.Hide()
	body:Show()
	if current == "settings" then
		scroll:Hide()
		ns.CensusPane.Hide()
		settings:Show()
		for _, c in ipairs(checks) do c:SetChecked(c.get() and true or false) end
		RenderPicker()
		RenderSwatches()
		return
	end
	settings:Hide()
	if current == "journal" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.JournalPane.Show()
		return
	end
	if current == "requests" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.RecruitPane.ShowInbox()
		return
	end
	if current == "union" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.UnionPane.Show()
		return
	end
	if current == "transfer" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.TransferPane.Show()
		return
	end
	if current == "roster" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.RosterPane.Show()
		return
	end
	if current == "groups" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.GroupsPane.Show()
		return
	end
	if current == "crafters" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.CraftersPane.Show()
		return
	end
	if current == "wishes" then
		scroll:Hide()
		ns.CensusPane.Hide()
		ns.WishesPane.Show()
		return
	end
	if current == "census" then
		scroll:Hide()
		ns.CensusPane.Show()
		return
	end
	ns.CensusPane.Hide()
	scroll:Show()
	-- Сюда доходит только «Отладка»; незнакомая страница остаётся пустой.
	if current == "debug" then
		ns.SafeCall("debug tab", function() RenderRows(ns.Debug.Lines()) end)
	else
		RenderRows({})
	end
end

SelectTab = function(key)
	current = Page(key)
	if scroll then scroll:SetVerticalScroll(0) end
	UI.Render()
end

-- Кружок с числом заявок без ответа к своему объявлению: на значке «Группы» и на кнопке у миникарты.
-- Строку о заявке в чате легко пропустить, а сбор идёт час-два. Кружок — свой кадр поверх родителя
-- без мыши: щелчки, подсказка и перетаскивание остаются у самой кнопки. Красный диск с золотой каймой
-- рисуется маской круглого портрета, окрашенной SetVertexColor, как круги на карте (Map.lua):
-- у готовых красных точек игры внутри прочерк или крестик.
local BADGE_TEXTURE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local BADGE_RIM = 1.5

local function Badge(parent, x, y)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(16, 16)
	f:SetPoint("CENTER", parent, "TOPRIGHT", x, y)
	f.rim = f:CreateTexture(nil, "ARTWORK", nil, 0)
	f.rim:SetTexture(BADGE_TEXTURE)
	f.rim:SetVertexColor(0.9, 0.76, 0.36)
	f.rim:SetAllPoints()
	f.fill = f:CreateTexture(nil, "ARTWORK", nil, 1)
	f.fill:SetTexture(BADGE_TEXTURE)
	f.fill:SetVertexColor(0.78, 0.15, 0.12)
	f.fill:SetPoint("TOPLEFT", BADGE_RIM, -BADGE_RIM)
	f.fill:SetPoint("BOTTOMRIGHT", -BADGE_RIM, BADGE_RIM)
	f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.text:SetPoint("CENTER", 0, 0)
	f:Hide()
	return f
end

local function ShowBadge(f, n)
	if not f then return end
	f.text:SetText(tostring(n))
	f:SetShown(n > 0)
end

function UI.UpdateBadges()
	local n = ns.Groups.Waiting() + ns.Raids.Waiting()
	ShowBadge(minimapBadge, n)
	ShowBadge(tabs.groups and tabs.groups.badge, n)
end
ns.On("GROUPS", function() UI.UpdateBadges() end)

-- Вкладки-значки на правом краю, как у окна гильдии (32×32, фон вкладки книги заклинаний).
-- Места вкладкам раздаёт SyncTabs.
local function SideTab(def)
	local b = CreateFrame("CheckButton", nil, frame)
	b:SetSize(32, 32)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\SpellBook\\SpellBook-SkillLineTab")
	bg:SetSize(64, 64)
	bg:SetPoint("TOPLEFT", -3, 11)
	-- Значок — своя текстура, а не NormalTexture: её не прячет ни нажатие, ни выбор вкладки.
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(32, 32)
	icon:SetPoint("LEFT")
	icon:SetTexture(FirstIcon(def.icons))
	b.icon = icon
	if def.key == "groups" then b.badge = Badge(b, -3, -3) end
	b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
	-- SetCheckedTexture режим наложения не принимает: без ADD чёрная середина рамки закрывает значок.
	b:SetCheckedTexture("Interface\\Buttons\\CheckButtonHilight")
	local checked = b.GetCheckedTexture and b:GetCheckedTexture()
	if checked and checked.SetBlendMode then checked:SetBlendMode("ADD") end
	b:SetScript("OnClick", function() ns.SafeCall("tab " .. def.key, SelectTab, def.key) end)
	SetTip(b, function(tt)
		-- «Управление» перечисляет свои доступные разделы, чтобы было видно, куда делись прежние вкладки.
		if def.key == "manage" then
			tt:AddLine(L[def.text], 1, 1, 1)
			local names = {}
			for _, s in ipairs(SECTIONS) do
				if Allowed(s.key) then names[#names + 1] = SectionTitle(s) end
			end
			tt:AddLine(table.concat(names, ", "), 0.7, 0.7, 0.7)
			return
		end
		-- Число заявок и объявлений — в подсказке: подпись рядом со значком растягивала вкладку.
		if def.key == "groups" then
			local count, waiting = ns.Groups.Count(), ns.Groups.Waiting()
			tt:AddLine(count > 0 and L.TAB_GROUPS_COUNT:format(count) or L[def.text], 1, 1, 1)
			if waiting > 0 then tt:AddLine(L.GROUPS_WAITING:format(waiting), 1, 0.5, 0.25) end
			local raids = ns.Raids.Waiting()
			if raids > 0 then tt:AddLine(L.RAIDS_WAITING:format(raids), 1, 0.5, 0.25) end
			return
		end
		if def.key == "crafters" then
			local count = ns.Crafters.Count()
			tt:AddLine(count > 0 and L.TAB_CRAFTERS_COUNT:format(count) or L[def.text], 1, 1, 1)
			return
		end
		if def.key == "wishes" then
			local count = ns.Wishes.Count()
			tt:AddLine(count > 0 and L.TAB_WISHES_COUNT:format(count) or L[def.text], 1, 1, 1)
			return
		end
		local count = def.key == "requests" and #ns.Recruit.Requests() or 0
		tt:AddLine(count > 0 and L.TAB_REQUESTS_COUNT:format(count) or L[def.text], 1, 1, 1)
	end)
	tabs[def.key] = b
end

-- Кнопка раздела «Управления»: надпись шрифтом названия вкладки, подчёркивание у выбранной.
-- Свои кнопки, без шаблонов вкладок игры: их наличие на клиентах Forever разное.
local function SectionButton(def)
	local b = CreateFrame("Button", nil, switcher)
	b:SetSize(120, SECTION_H)
	b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	b.text:SetPoint("LEFT", 8, 0)
	b.text:SetText(L[def.text])
	b.line = b:CreateTexture(nil, "ARTWORK")
	b.line:SetColorTexture(1, 0.82, 0, 0.9)
	b.line:SetHeight(2)
	b.line:SetPoint("BOTTOMLEFT", 6, 0)
	b.line:SetPoint("BOTTOMRIGHT", -6, 0)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.08)
	b:SetScript("OnClick", function() ns.SafeCall("section " .. def.key, SelectTab, def.key) end)
	sections[def.key] = b
end

local function Portrait(f)
	local tex = f.portrait or f.Portrait or (f.PortraitContainer and f.PortraitContainer.portrait)
	if tex then tex:SetTexture(ICON) end
end

-- Место и размер окна переживают /reload. Размер пишется, только если он не исходный.
local function SavePosition(f)
	local old, saved = ns.db.settings.frame or {}, {}
	local point, _, rel, x, y = f:GetPoint(1)
	if point then
		saved.point, saved.rel, saved.x, saved.y = point, rel or point, x or 0, y or 0
	else
		saved.point, saved.rel, saved.x, saved.y = old.point, old.rel, old.x, old.y
	end
	if width ~= MIN_W or height ~= MIN_H then saved.w, saved.h = width, height end
	ns.db.settings.frame = saved
end

-- Пределы размера окна: не меньше исходного и не больше экрана (справа за окном ещё значки).
-- Экран меряется при каждом растягивании: игрок мог сменить разрешение или масштаб интерфейса.
local function Bounds()
	local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
	local maxW = type(sw) == "number" and sw > 0 and math.max(MIN_W, math.floor(sw - TABS_W)) or 2 * MIN_W
	local maxH = type(sh) == "number" and sh > 0 and math.max(MIN_H, math.floor(sh)) or 2 * MIN_H
	return maxW, maxH
end

local function Fit(w, h)
	local maxW, maxH = Bounds()
	w = math.floor((tonumber(w) or MIN_W) + 0.5)
	h = math.floor((tonumber(h) or MIN_H) + 0.5)
	return math.max(MIN_W, math.min(w, maxW)), math.max(MIN_H, math.min(h, maxH))
end

-- SetResizeBounds — у новых клиентов, SetMinResize и SetMaxResize — у старых.
local function ApplyBounds(f)
	local maxW, maxH = Bounds()
	if type(f.SetResizeBounds) == "function" then
		f:SetResizeBounds(MIN_W, MIN_H, maxW, maxH)
		return
	end
	if type(f.SetMinResize) == "function" then f:SetMinResize(MIN_W, MIN_H) end
	if type(f.SetMaxResize) == "function" then f:SetMaxResize(maxW, maxH) end
end

-- Размер вставки окна, в которой живут вкладки: у наименьшего окна 850×404 (вкладки свёрстаны под 804×340).
function UI.InsetSize()
	return math.max(width, MIN_W) - INSET_W, math.max(height, MIN_H) - INSET_H
end

local function Round(v, fallback)
	return math.floor((tonumber(v) or fallback) + 0.5)
end

-- Привязка окна для журнала: точка, к чему и смещение.
local function Anchor(f)
	local point, _, rel, x, y = f:GetPoint(1)
	return ("%s %s %d %d"):format(tostring(point), tostring(rel), Round(x, 0), Round(y, 0))
end

-- Окно держится одной точкой TOPLEFT от верхнего левого угла экрана и явным размером. После
-- StartMoving, StartSizing и StopMovingOrSizing игра сама перепривязывает окно к ближайшему углу
-- экрана, а раз окно именованное — ещё и пишет его место и размер в свой кэш расположения
-- (layout-local.txt) как поставленное игроком. Место и размер хранит аддон, кэш игры выключен.
local function Pin(f)
	local left, top, screenTop = f:GetLeft(), f:GetTop(), UIParent:GetTop()
	if type(left) == "number" and type(top) == "number" and type(screenTop) == "number" then
		f:ClearAllPoints()
		f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", left, top - screenTop)
	end
	f:SetSize(Round(f:GetWidth(), width), Round(f:GetHeight(), height))
	if type(f.SetUserPlaced) == "function" then f:SetUserPlaced(false) end
end

-- Окно сменило размер: вкладки раскладывают свои списки под новую вставку. Пока игрок тянет за
-- уголок, это бывает каждый кадр: тогда раскладывается только открытая вкладка и без нового сбора
-- и сортировки (live), а все вкладки и полная отрисовка — по отпусканию. force — разложить все
-- вкладки, даже если размер тот же: пока тянули, остальные не раскладывались.
local function Resized(w, h, force)
	w, h = Round(w, width), Round(h, height)
	if not force and laidOut and w == width and h == height then return end
	width, height, laidOut = w, h, true
	local iw, ih = UI.InsetSize()
	if child then child:SetWidth(iw - 40) end
	if sizing then
		local name = PANE_OF[current]
		local pane = name and ns[name]
		if pane and pane.Layout then ns.SafeCall("layout " .. name, pane.Layout, iw, ih, true) end
		return
	end
	for _, name in ipairs(LAYOUTS) do
		local pane = ns[name]
		if pane and pane.Layout then ns.SafeCall("layout " .. name, pane.Layout, iw, ih) end
	end
	UI.Render()
end

-- OnSizeChanged. Размер окна меняют только уголок и сам аддон. Если он сменился без них (так
-- было: после растягивания, закрытия и нового открытия окно само становилось больше), прежний
-- размер возвращается, а в журнале остаётся запись.
local function SizeChanged(w, h)
	if not sizing and laidOut and (Round(w, width) ~= width or Round(h, height) ~= height) then
		ns.Log("окно: размер %dx%d без уголка, возвращён %dx%d (%s)", Round(w, width), Round(h, height), width, height,
			Anchor(frame))
		frame:SetSize(width, height)
		return
	end
	Resized(w, h)
end

local function StopSizing()
	if not sizing then return end
	sizing = false
	frame:StopMovingOrSizing()
	Resized(frame:GetWidth(), frame:GetHeight(), true)
	Pin(frame)
	SavePosition(frame)
	ns.Log("окно: размер %dx%d (%s)", width, height, Anchor(frame))
end

-- Уголок справа внизу, как у окон чата игры.
local function BuildGrip(f)
	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(GRIP, GRIP)
	grip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 4)
	grip:SetFrameLevel((f:GetFrameLevel() or 1) + 20)
	grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	local hl = grip.GetHighlightTexture and grip:GetHighlightTexture()
	if hl and hl.SetBlendMode then hl:SetBlendMode("ADD") end
	grip:SetScript("OnMouseDown", function(_, button)
		if button ~= "LeftButton" then return end
		ns.Log("окно: растягивание с %dx%d (%s)", Round(f:GetWidth(), width), Round(f:GetHeight(), height), Anchor(f))
		ApplyBounds(f)
		-- Тянется правый нижний угол, поэтому окно держится за левый верхний, а не за угол из кэша игры.
		Pin(f)
		sizing = true
		f:StartSizing("BOTTOMRIGHT")
	end)
	grip:SetScript("OnMouseUp", function() ns.SafeCall("window size", StopSizing) end)
	UI.grip = grip
end

local function Create()
	local ok, f = pcall(CreateFrame, "Frame", "ChillzoneFrame", UIParent, "ButtonFrameTemplate")
	if not ok or not f then f = CreateFrame("Frame", "ChillzoneFrame", UIParent, "BasicFrameTemplateWithInset") end
	frame = f
	UI.frame = f
	local pos = ns.db.settings.frame
	width, height = Fit(pos and pos.w, pos and pos.h)
	f:SetSize(width, height)
	f:ClearAllPoints()
	if pos and pos.point then
		f:SetPoint(pos.point, UIParent, pos.rel or pos.point, pos.x or 0, pos.y or 0)
	else
		f:SetPoint("CENTER", 0, 40)
	end
	f:SetResizable(true)
	ApplyBounds(f)
	f:SetFrameStrata("MEDIUM")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	-- Прежние версии оставили окно в кэше расположения игры: без этого оно там и останется.
	if type(f.SetUserPlaced) == "function" then f:SetUserPlaced(false) end
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		Pin(self)
		SavePosition(self)
	end)
	f:Hide()
	if type(f.SetTitle) ~= "function" then
		titleText = f.TitleText or (f.TitleContainer and f.TitleContainer.TitleText) or f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		if not f.TitleText then titleText:SetPoint("TOP", 0, -5) end
	end
	UI.RenderTitle()
	Portrait(f)
	-- Крестик закрывает окно без HideUIPanel (та в бою не работает).
	local close = f.CloseButton or rawget(_G, "ChillzoneFrameCloseButton")
	if close then close:SetScript("OnClick", function() f:Hide() end) end
	if f.Inset then f.Inset:Hide() end
	tinsert(UISpecialFrames, "ChillzoneFrame")

	-- Шапка, как у Olympus: справа вверху крупно — все участники гильдий «Чиллзон», мелко — сколько
	-- в игре, гильдий и когда обновлено. Одна на все вкладки; наведение — по гильдиям.
	status = CreateFrame("Frame", nil, f)
	status:SetPoint("TOPRIGHT", f, "TOPRIGHT", -26, -25)
	status:SetSize(300, 34)
	status.big = status:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	status.big:SetPoint("TOPRIGHT", 0, -2)
	status.big:SetJustifyH("RIGHT")
	status.small = status:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	status.small:SetPoint("TOPRIGHT", status.big, "BOTTOMRIGHT", 0, -3)
	status.small:SetJustifyH("RIGHT")
	status.small:SetTextColor(0.7, 0.7, 0.7)
	status:EnableMouse(true)
	SetTip(status, function(tt) ns.Views.StatusTip(tt) end)
	-- За шапку окно тоже можно таскать.
	status:RegisterForDrag("LeftButton")
	status:SetScript("OnDragStart", function() f:StartMoving() end)
	status:SetScript("OnDragStop", function()
		f:StopMovingOrSizing()
		Pin(f)
		SavePosition(f)
	end)
	-- Нижняя полоса окна, под вставкой: в правом углу уголок растягивания, левее кнопка, строка растёт
	-- влево от неё. Кнопка текстовая, чтобы не зависеть от наличия значка в разных клиентах.
	BuildGrip(f)
	refreshButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	refreshButton:SetSize(96, 18)
	refreshButton:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8 - GRIP, 6)
	refreshButton:SetNormalFontObject("GameFontNormalSmall")
	refreshButton:SetHighlightFontObject("GameFontHighlightSmall")
	refreshButton:SetDisabledFontObject("GameFontDisableSmall")
	refreshButton:SetText(L.REFRESH)
	-- Отключённая кнопка тоже показывает подсказку: там написано, когда она снова заработает.
	if refreshButton.SetMotionScriptsWhileDisabled then refreshButton:SetMotionScriptsWhileDisabled(true) end
	refreshButton:SetScript("OnClick", function()
		ns.SafeCall("refresh click", ns.Refresh.Run, false)
		UI.RenderActivity()
	end)
	SetTip(refreshButton, function(tt) ns.Views.RefreshTip(tt) end)
	activity = CreateFrame("Frame", nil, f)
	activity:SetSize(16, 16)
	activity:SetPoint("RIGHT", refreshButton, "LEFT", -8, 0)
	activity.dot = activity:CreateTexture(nil, "ARTWORK")
	activity.dot:SetSize(12, 12)
	activity.dot:SetPoint("RIGHT", 0, 0)
	activity.text = activity:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	activity.text:SetPoint("RIGHT", activity.dot, "LEFT", -4, 0)
	activity.text:SetWidth(ACTIVITY_WIDTH)
	activity.text:SetJustifyH("RIGHT")
	if activity.text.SetWordWrap then activity.text:SetWordWrap(false) end
	activity:EnableMouse(true)
	SetTip(activity, function(tt) ns.Views.ActivityTip(tt) end)
	activity:Hide()
	UI.activity, UI.refreshButton = activity, refreshButton
	-- Название вкладки слева вверху (у чата там название канала — ChatPane).
	heading = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	heading:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 70, -54)
	-- Переключатель разделов «Управления» — на той же строке: надписи начинаются там же, где название,
	-- подчёркивание ложится на верх вставки.
	switcher = CreateFrame("Frame", nil, f)
	switcher:SetSize(400, SECTION_H)
	switcher:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 62, -58)
	for _, def in ipairs(SECTIONS) do SectionButton(def) end
	switcher:Hide()
	UI.status, UI.heading, UI.switcher, UI.sections = status, heading, switcher, sections

	-- Перепись, Отладка и Настройки — во вставке, как Inset у ButtonFrameTemplate: (4,-60) → (-6,26).
	local okInset, inset = pcall(CreateFrame, "Frame", nil, f, "InsetFrameTemplate")
	body = okInset and inset or CreateFrame("Frame", nil, f)
	body:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -60)
	body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -6, 26)
	scroll = CreateFrame("ScrollFrame", nil, body, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 8, -8)
	scroll:SetPoint("BOTTOMRIGHT", -30, 8)
	child = CreateFrame("Frame", nil, scroll)
	child:SetSize(MIN_W - INSET_W - 40, 10)
	scroll:SetScrollChild(child)
	BuildSettings(body)
	ns.RecruitPane.Build(body)
	ns.RecruitPane.BuildInbox(body)
	ns.CensusPane.Build(body)
	ns.GroupsPane.Build(body)
	ns.CraftersPane.Build(body)
	ns.WishesPane.Build(body)
	ns.UnionPane.Build(body)
	ns.TransferPane.Build(body)
	ns.RosterPane.Build(body)
	ns.JournalPane.Build(body)
	body:Hide()

	ns.ChatPane.Build(f)
	for _, def in ipairs(TABS) do SideTab(def) end
	UI.tabs = tabs

	-- Вкладки собраны под исходное окно: сохранённый размер раздаём им сразу.
	Resized(width, height)
	-- HookScript: рамка из шаблона игры может сама слушать свой размер.
	f:HookScript("OnSizeChanged", function(_, w, h) ns.SafeCall("window resize", SizeChanged, w, h) end)
	f:SetScript("OnShow", function() UI.Render() end)
	f:SetScript("OnHide", function()
		-- Окно закрыли, пока игрок тянул уголок (Esc): размер всё равно сохраняется.
		if sizing then ns.SafeCall("window size", StopSizing) end
		ns.ChatPane.Hide(); ns.Recruit.Cancel(); ns.UnionPane.Hide(); ns.TransferPane.Hide(); ns.RosterPane.Hide()
		ns.JournalPane.Hide(); ns.GroupsPane.Hide(); ns.CraftersPane.Hide(); ns.WishesPane.Hide()
	end)
	local elapsed, debugElapsed, activityElapsed, pulse = 0, 0, 0, 0
	f:SetScript("OnUpdate", ns.Perf.Wrap("window update", function(_, dt)
		elapsed, debugElapsed = elapsed + (dt or 0), debugElapsed + (dt or 0)
		activityElapsed, pulse = activityElapsed + (dt or 0), pulse + (dt or 0)
		if activityElapsed >= ACTIVITY_EVERY then
			activityElapsed = 0
			UI.RenderActivity()
			if current == "join" then ns.RecruitPane.RenderSearch()
			elseif current == "census" then ns.CensusPane.RenderEmpty() end
		end
		if activity:IsShown() then
			local waiting = activity.kind == "wait" or activity.kind == "work"
			activity.dot:SetAlpha(waiting and 0.45 + 0.55 * math.abs(math.sin(pulse * 3)) or 1)
		end
		if current == "debug" and debugElapsed >= DEBUG_EVERY then
			elapsed, debugElapsed = 0, 0
			UI.Render()
		elseif elapsed >= 30 then
			elapsed, debugElapsed = 0, 0
			if current == "census" or current == "join" or current == "requests" or current == "union"
				or current == "groups" or current == "crafters" or current == "wishes" or current == "transfer" or current == "roster" then
				UI.Render()
			else UI.RenderStatus() end
		end
	end))
end

-- Окно на вкладке tab (без tab — открыть или закрыть). tab — страница: вкладка, раздел
-- «Управления» («union», «debug», «journal») или «manage» — последний открытый раздел.
function UI.Toggle(tab)
	if not frame then Create() end
	if tab then current = Page(tab) end
	if frame:IsShown() and not tab then
		frame:Hide()
	else
		frame:Show()
		UI.Render()
	end
end

-- Размер окна из кода (тесты): в тех же пределах, что у уголка, и сохраняется так же.
function UI.Resize(w, h)
	if not frame then Create() end
	w, h = Fit(w, h)
	frame:SetSize(w, h)
	Resized(w, h, true)
	SavePosition(frame)
	return w, h
end

-- Размер окна сейчас: исходный, пока окно не открывали.
function UI.Size()
	return width, height
end

-- Окно на чате, на канале channel; focus — курсор в поле ввода.
function UI.OpenChat(channel, focus)
	if not frame then Create() end
	current = "chat"
	frame:Show()
	UI.Render()
	if ns.IsMember() then ns.ChatPane.Select(channel, focus) end
end

-- Открытая вкладка или nil, если окно закрыто.
function UI.Current()
	return frame and frame:IsShown() and current or nil
end

local function TabsChanged()
	for _, list in ipairs({ tabs, sections }) do
		for key, b in pairs(list) do
			if (b:IsShown() and true or false) ~= (Allowed(key) and true or false) then return true end
		end
	end
	return false
end

local function Refresh()
	if not frame or not frame:IsShown() then return end
	if current == "census" or current == "debug" or current == "union" or current == "requests"
		or TabsChanged() then
		UI.Render()
	else
		UI.RenderStatus()
	end
end
ns.On("DATA", Refresh)
ns.On("ROSTER", Refresh)
ns.On("RELAYS", Refresh)
ns.On("SETTINGS", Refresh)
ns.On("UNION", Refresh)
ns.On("GUILD_CHANGED", Refresh)
ns.On("RECRUIT", function() if frame and frame:IsShown() then UI.Render() end end)
-- Число просьб «Кадров» стоит на переключателе разделов: обновить его, не перерисовывая страницу.
ns.On("TRANSFER", function() if frame and frame:IsShown() then RenderSwitcher() end end)
ns.On("UPDATE", function() UI.RenderTitle() end)

---------------------------------------------------------------------------
-- Кнопка у миникарты: левый щелчок — окно, правый — круги на карте, перетаскивание — место.
---------------------------------------------------------------------------
function UI.UpdateMinimapButton()
	if not rawget(_G, "Minimap") then return end
	local icon = LibStub("LibDBIcon-1.0")
	local db = ns.db.settings.minimap
	-- Старые настройки переносим один раз: после перетаскивания положение хранит LibDBIcon.
	if db.minimapPos == nil then db.minimapPos = db.angle or 200 end
	if not minimapLauncher then
		minimapLauncher = LibStub("LibDataBroker-1.1"):NewDataObject(ADDON, {
			type = "launcher",
			label = "Chillzone",
			icon = ICON,
			OnClick = function(_, button)
				ns.SafeCall("minimap click", function()
					if button == "RightButton" then ns.Map.SetEnabled(not ns.db.settings.showMap)
					elseif button == "LeftButton" then
						-- Пока горит кружок заявок, окно открывается сразу на «Группах».
						local groups = ns.Groups.Waiting() + ns.Raids.Waiting() > 0 and UI.Current() ~= "groups"
						UI.Toggle(groups and "groups" or nil)
					end
				end)
			end,
			OnTooltipShow = function(tt) ns.SafeCall("minimap tip", ns.Views.MinimapTip, tt) end,
		})
		icon:Register(ADDON, minimapLauncher, db)
		-- Сохраняем прежнюю геометрию и пути текстур для клиента Forever.
		icon:SetButtonIcon(ADDON, ICON, 18, "TOPLEFT", 7, -7)
		icon:SetButtonBackground(ADDON, "Interface\\Minimap\\UI-Minimap-Background", 20, "TOPLEFT", 6, -6)
		icon:SetButtonBorder(ADDON, "Interface\\Minimap\\MiniMap-TrackingBorder", 53, "TOPLEFT", 0, 0)
		icon:SetButtonHighlightTexture(ADDON, "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
		local button = icon:GetMinimapButton(ADDON)
		if button then minimapBadge = Badge(button, -5, -5) end
		UI.minimapBadge = minimapBadge
	end
	if db.hide then icon:Hide(ADDON) else icon:Show(ADDON) end
	UI.UpdateBadges()
end

ns.On("LOGIN", function()
	UI.UpdateMinimapButton()
end)

ns.Command("minimap", function()
	ns.db.settings.minimap.hide = not ns.db.settings.minimap.hide
	UI.UpdateMinimapButton()
	ns.Print(ns.db.settings.minimap.hide and L.MINIMAP_HIDDEN or L.MINIMAP_SHOWN)
end, L.HELP_MINIMAP)

ns.Command("census", function() UI.Toggle("census") end, L.HELP_CENSUS)
ns.Command("groups", function() UI.Toggle("groups") end, L.HELP_GROUPS)
ns.Command("crafters", function() UI.Toggle("crafters") end, L.HELP_CRAFTERS)
ns.Command("wishes", function(arg)
	arg = U.Fold(U.Trim(arg))
	if arg == "on" or arg == "вкл" then
		ns.Wishes.SetEnabled(true)
	elseif arg == "off" or arg == "выкл" then
		ns.Wishes.SetEnabled(false)
	elseif not ns.Wishes.Enabled() then
		ns.Print(L.WISH_OFF)
	else
		UI.Toggle("wishes")
	end
end, L.HELP_WISHES)
ns.Command("requests", function()
	if not ns.RecruitSync.IsOfficer() then
		ns.Print(L.REQUESTS_ONLY_OFFICERS)
		return
	end
	UI.Toggle("requests")
end, L.HELP_REQUESTS)
ns.Command("transfer", function()
	if not ns.Transfer.Rights() then
		ns.Print(L.TRANSFER_ONLY_OFFICERS)
		return
	end
	UI.Toggle("transfer")
end, L.HELP_TRANSFER)
ns.Command("settings", function() UI.Toggle("settings") end, L.HELP_SETTINGS)
ns.Command("diag", function()
	if not ns.Debug.Allowed() then
		ns.Print(L.DIAG_ONLY_OFFICERS)
		return
	end
	UI.Toggle("debug")
end, L.HELP_DIAG)
