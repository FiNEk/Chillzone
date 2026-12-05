-- Chillzone: осмотр снаряжения — кукла, как в окне персонажа: ячейки слева и справа, оружие
-- внизу, посередине средний уровень предметов и ссылка на армори для копирования. Модели
-- персонажа нет: чужого персонажа игра рисует только рядом с ним.
-- Встаёт на место правой панели вкладки «Группы» (GroupsPane), как список занятий игры.
-- Данные — Inspect.lua, строки — Views.Inspect*.
local ADDON, ns = ...

local L = ns.L
local Views = ns.Views
local Inspect = ns.Inspect

local Pane = { frames = {} }
ns.InspectPane = Pane

local ICON, STEP, TOP, WEAPON_GAP = 30, 33, 44, 8
local frame, changed
local slots = {} -- [ячейка] = кнопка
local shown = {} -- [ячейка] = номер предмета на кукле
local target -- { name, key, guild, class, level }: кого осматриваем

-- Рамка ячейки цветом качества предмета, как в игре.
local QUALITY = {
	[0] = { 0.62, 0.62, 0.62 }, [1] = { 1, 1, 1 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 },
	[4] = { 0.64, 0.21, 0.93 }, [5] = { 1, 0.5, 0 }, [6] = { 0.9, 0.8, 0.5 }, [7] = { 0, 0.8, 1 },
}

-- Пустая ячейка — значок ячейки из окна персонажа игры.
local EMPTY = {
	[1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist", [7] = "Legs",
	[8] = "Feet", [9] = "Wrists", [10] = "Hands", [11] = "Finger", [12] = "Finger", [13] = "Trinket",
	[14] = "Trinket", [15] = "Chest", [16] = "MainHand", [17] = "SecondaryHand", [18] = "Ranged", [19] = "Tabard",
}

local function FS(parent, font, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
	fs:SetJustifyH(justify or "LEFT")
	return fs
end

local function TextTip(owner, title, text)
	owner:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(title, 1, 0.82, 0)
		if text then GameTooltip:AddLine(text, 1, 1, 1, true) end
		GameTooltip:Show()
	end)
	owner:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Подсказка ячейки: предмет — подсказкой игры, иначе название ячейки.
local function SlotTip(b)
	GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
	local item, done = shown[b.slot], false
	if item then
		if type(GameTooltip.SetItemByID) == "function" then done = pcall(GameTooltip.SetItemByID, GameTooltip, item) end
		if not done and type(GameTooltip.SetHyperlink) == "function" then
			done = pcall(GameTooltip.SetHyperlink, GameTooltip, "item:" .. item)
		end
		if not done then
			local info = Inspect.Item(item)
			GameTooltip:AddLine(info and info.name or L.INSPECT_ITEM:format(item), 1, 1, 1)
		end
	else
		GameTooltip:AddLine(L.INSPECT_SLOT[b.slot] or "", 0.6, 0.6, 0.6)
	end
	GameTooltip:Show()
end

local function Slot(slot)
	local b = CreateFrame("Button", nil, frame)
	b:SetSize(ICON, ICON)
	b.slot = slot
	b.border = b:CreateTexture(nil, "BACKGROUND")
	b.border:SetAllPoints()
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetPoint("TOPLEFT", 2, -2)
	b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
	b.level = FS(b, "GameFontHighlightSmall", "RIGHT")
	b.level:SetPoint("BOTTOMRIGHT", -2, 3)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.15)
	b:SetScript("OnEnter", function(self) ns.SafeCall("inspect tooltip", SlotTip, self) end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	slots[slot] = b
	return b
end

local function RenderSlot(b, gear)
	local item = gear and gear.items[b.slot]
	shown[b.slot] = item
	if item then
		local info = Inspect.Item(item)
		local q = QUALITY[info and info.quality or 1] or QUALITY[1]
		b.border:SetColorTexture(q[1], q[2], q[3], 0.9)
		b.icon:SetTexture(ns.Crafters.ItemIcon(item) or "Interface\\Icons\\INV_Misc_QuestionMark")
		b.icon:SetVertexColor(1, 1, 1)
		b.level:SetText(info and info.level > 1 and tostring(info.level) or "")
	else
		b.border:SetColorTexture(0, 0, 0, 0.6)
		b.icon:SetTexture("Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. EMPTY[b.slot])
		b.icon:SetVertexColor(0.6, 0.6, 0.6)
		b.level:SetText("")
	end
end

-- Окно на месте панели parent шириной width. onChange — окно открылось или закрылось: вкладке
-- пора показать его или своё.
function Pane.Build(parent, width, onChange)
	changed = onChange
	frame = CreateFrame("Frame", nil, parent)
	frame:SetAllPoints(parent)
	frame.name = FS(frame, "GameFontNormal")
	frame.name:SetPoint("TOPLEFT", 0, -4)
	frame.name:SetWidth(width - 28)
	frame.info = FS(frame, "GameFontDisableSmall")
	frame.info:SetPoint("TOPLEFT", 0, -22)
	frame.info:SetWidth(width - 28)
	for _, fs in ipairs({ frame.name, frame.info }) do
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end
	frame.close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	frame.close:SetSize(24, 24)
	frame.close:SetPoint("TOPRIGHT", 2, 2)
	frame.close:SetScript("OnClick", function() ns.SafeCall("inspect close", Pane.Close) end)

	for i, slot in ipairs(Inspect.LEFT) do Slot(slot):SetPoint("TOPLEFT", 0, -(TOP + (i - 1) * STEP)) end
	for i, slot in ipairs(Inspect.RIGHT) do Slot(slot):SetPoint("TOPLEFT", width - ICON, -(TOP + (i - 1) * STEP)) end
	local row = #Inspect.BOTTOM * ICON + (#Inspect.BOTTOM - 1) * WEAPON_GAP
	local bottom = TOP + (#Inspect.LEFT - 1) * STEP
	for i, slot in ipairs(Inspect.BOTTOM) do
		Slot(slot):SetPoint("TOPLEFT", math.floor((width - row) / 2) + (i - 1) * (ICON + WEAPON_GAP), -bottom)
	end

	-- Середина между столбцами ячеек.
	local mid = width - 2 * (ICON + 8)
	frame.ilvl = CreateFrame("Frame", nil, frame)
	frame.ilvl:SetSize(mid, 24)
	frame.ilvl:SetPoint("TOP", 0, -(TOP + 4))
	frame.ilvl:EnableMouse(true)
	frame.ilvl.text = FS(frame.ilvl, "GameFontNormalLarge", "CENTER")
	frame.ilvl.text:SetAllPoints()
	TextTip(frame.ilvl, L.GROUPS_ILVL_TITLE, L.INSPECT_ILVL_TIP)
	frame.status = FS(frame, "GameFontDisableSmall", "CENTER")
	frame.status:SetPoint("TOP", 0, -(TOP + 34))
	frame.status:SetWidth(mid)
	frame.ask = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	frame.ask:SetSize(130, 22)
	frame.ask:SetText(L.INSPECT_ASK)
	frame.ask:SetPoint("TOP", 0, -(TOP + 92))
	frame.ask:SetScript("OnClick", function()
		ns.SafeCall("inspect ask", function()
			if target then Inspect.Ask(target.name, true) end
		end)
	end)

	frame.armory = CreateFrame("Frame", nil, frame)
	frame.armory:SetSize(mid, 60)
	frame.armory:SetPoint("TOP", 0, -(bottom - 70))
	local label = FS(frame.armory, "GameFontNormalSmall", "CENTER")
	label:SetPoint("TOP", 0, 0)
	label:SetWidth(mid)
	label:SetText(L.INSPECT_ARMORY)
	frame.armory:EnableMouse(true)
	TextTip(frame.armory, L.INSPECT_ARMORY, L.INSPECT_ARMORY_TIP)
	-- Поле только для чтения: набранное заменяется ссылкой, выделенной для копирования.
	local box = CreateFrame("EditBox", nil, frame.armory)
	box:SetAutoFocus(false)
	box:SetFontObject("GameFontHighlightSmall")
	box:SetTextInsets(4, 4, 0, 0)
	box:SetSize(mid, 20)
	box:SetPoint("TOP", 0, -16)
	local bg = box:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.55)
	box:SetScript("OnTextChanged", function(self, userInput)
		if userInput and frame.url and self:GetText() ~= frame.url then
			self:SetText(frame.url)
			self:HighlightText()
		end
	end)
	box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	frame.box = box
	local hint = FS(frame.armory, "GameFontDisableSmall", "CENTER")
	hint:SetPoint("TOP", 0, -40)
	hint:SetWidth(mid)
	hint:SetText(L.INSPECT_ARMORY_HINT)

	Pane.frames.frame, Pane.frames.slots, Pane.frames.box, Pane.frames.items = frame, slots, box, shown
	frame:Hide()
	return frame
end

-- Кто сейчас на кукле: { name, key, guild, class, level } или nil.
function Pane.Target()
	return target
end

function Pane.Render()
	if not frame or not target then return end
	local st = Inspect.Get(target.name)
	local gear = st.gear
	local class = gear and gear.class or target.class
	local level = gear and gear.level and gear.level > 0 and gear.level or target.level
	frame.name:SetText(Views.Name(target.name, class))
	frame.info:SetText(Views.InspectInfo(target.guild, level, class))
	frame.ilvl.text:SetText(gear and gear.ilvl and L.GROUPS_ILVL:format(gear.ilvl) or "")
	frame.status:SetText(Views.InspectStatus(st))
	frame.ask:SetShown(st.state ~= "self" and st.state ~= "wait")
	for _, b in pairs(slots) do RenderSlot(b, gear) end
	frame.url = Inspect.ArmoryUrl(target.name)
	frame.armory:SetShown(frame.url ~= nil)
	if frame.box:GetText() ~= (frame.url or "") then frame.box:SetText(frame.url or "") end
end

-- Осмотреть игрока name; info — что о нём уже известно: { guild, class, level }.
function Pane.Open(name, info)
	if not frame or not name then return end
	info = info or {}
	target = { name = name, key = ns.Util.Key(name), guild = info.guild, class = info.class, level = info.level }
	Inspect.Ask(name)
	if changed then changed() end
	Pane.Render()
end

-- quiet — вкладка закрывается сама: перерисовывать её не нужно.
function Pane.Close(quiet)
	if not target then return end
	target = nil
	if frame then
		frame.box:ClearFocus()
		frame:Hide()
	end
	if changed and not quiet then changed() end
end

ns.On("INSPECT", function(key)
	if frame and target and target.key == key and frame:IsVisible() then Pane.Render() end
end)

-- Игра догрузила предметы: качество и уровень ячеек.
ns.On("CRAFTERS_NAMES", function()
	if frame and target and frame:IsVisible() then Pane.Render() end
end)
