-- Chillzone: осмотр снаряжения — кукла, как в окне персонажа: ячейки слева и справа, оружие
-- внизу, посередине модель и средний уровень предметов, под оружием — ссылка на армори для
-- копирования.
--
-- Модель рисует сцена (ModelScene), как окно персонажа Forever: у DressUpModel там нет смены расы.
-- Чужого персонажа целиком (с кожей, лицом и причёской) игра рисует только рядом с ним. Облик тела
-- по номеру (SetModelByCreatureDisplayID) она рисует без кожи — белым, но в надетом (проверено в игре).
-- Поэтому чужая модель — свой персонаж, раздетый и переодетый в присланное, а если раса другая — с
-- расой из ответа (SetModelByUnit с customRaceID): пол, лицо и причёска тогда свои или обычные для
-- расы (раса с кожей — проверено в игре). Свой персонаж грузится одетым в своё: так его грузит игра в
-- примерочной и в магазине перед примеркой, а загруженный без одежды (autoDress = false) остался голым
-- (проверено в игре). Пока его не раздели, он не виден. Облик по номеру — если игра не приняла расу
-- или не надела на своё тело ни одного предмета. Свой персонаж — как есть. Предметы надеваются, когда
-- модель загрузилась; что игра ещё не прочла, надевается повторно, а через WEAR_AGAIN всё надевается
-- ещё раз: если игра догрузила модель позже, на ней не останется своего. Чем кончилось, если надето не
-- всё, — строка в журнале. Камера своя: по размерам модели,
-- чтобы любая раса стояла целиком; первые секунды после загрузки размеры перемеряются — пока модель
-- грузится, игра называет их неверно. Поворот — мышью. Клиент без сцены или ответ без расы и облика —
-- модели нет; не нарисовалась — строка в журнале.
-- Встаёт на место правой панели вкладки «Группы» (GroupsPane), как список занятий игры.
-- Данные — Inspect.lua, строки — Views.Inspect*.
local ADDON, ns = ...

local L = ns.L
local Codec = ns.Codec
local Views = ns.Views
local Inspect = ns.Inspect

local Pane = { frames = {} }
ns.InspectPane = Pane

local ICON, STEP, TOP, WEAPON_GAP = 30, 33, 44, 8
local TURN = 0.02 -- радиан поворота модели на пиксель движения мыши
local LIGHTS = 595 -- сцена окна персонажа игры: модель освещена, как там
local FOV = 0.6 -- поле зрения камеры по вертикали, радиан
local ROOM = 1.12 -- запас вокруг модели в кадре
local TALL = 2.1 -- рост модели, пока игра его не назвала
local LOAD_WAIT = 5 -- столько ждём загрузки модели
local FIT_TIME = 2.5 -- столько после загрузки камера следит за размерами модели
local FIT_MOVE = 0.03 -- доля роста, на которую должны сдвинуться размеры, чтобы камера пошла за ними
local WEAR_GAP, WEAR_TRIES = 0.5, 10 -- повтор предметов, которых игра ещё не прочла
local WEAR_AGAIN = 1 -- через столько после одевания всё надевается ещё раз
local WEAR_LOOK = 0.3 -- через столько после одевания смотрим, что игра держит на модели
-- Видные на модели ячейки: голова, плечи, рубашка, грудь, пояс, ноги, ступни, запястья, кисти, спина,
-- гербовая накидка; оружие — каждое в свою руку. Шея, кольца, аксессуары и дальний бой не видны.
local WORN = {
	[1] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true, [8] = true, [9] = true, [10] = true,
	[15] = true, [16] = "MAINHANDSLOT", [17] = "SECONDARYHANDSLOT", [19] = true,
}
local TRY = Enum and Enum.ItemTryOnReason or {}
local TRY_OK, TRY_LATER = TRY.Success or 0, TRY.DataPending or 3
local frame, changed
local model -- { scene, actor, sig, gear, how, failed, told, wornTold, trace, rough, at, loaded, box, dress, facing,
-- dragX, busy }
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

-- Поле ссылки показывает её начало: адрес сайта, а не хвост с именем.
local function ShowStart(box)
	if box.SetCursorPosition then box:SetCursorPosition(0) end
end

-- Метод объекта через pcall: его результаты или nil, если метода нет или он упал.
local function Call(obj, method, ...)
	local fn = obj and obj[method]
	if type(fn) ~= "function" then return nil end
	local r = { pcall(fn, obj, ...) }
	if not r[1] then return nil end
	return unpack(r, 2)
end

-- Размеры модели: низ, рост и ширина с масштабом актёра или nil, пока игра их толком не назвала (в
-- загрузке рамка бывает крошечной, огромной или пустой). Рамку игра отдаёт шестью числами или двумя
-- векторами — понимаются оба.
local function Box(actor)
	local r = { Call(actor, "GetActiveBoundingBox") }
	local a, b = r[1], r[2]
	if type(a) == "table" and type(b) == "table" then r = { a.x, a.y, a.z, b.x, b.y, b.z } end
	for i = 1, 6 do
		if type(r[i]) ~= "number" or r[i] ~= r[i] then return nil end
	end
	local scale = tonumber(Call(actor, "GetScale")) or 1
	local tall, wide = (r[6] - r[3]) * scale, math.max(r[4] - r[1], r[5] - r[2]) * scale
	if tall < 0.5 or tall > 15 or wide < 0 or wide > 30 or math.abs(r[3] * scale) > 20 then return nil end
	return r[3] * scale, tall, wide
end

-- Камера по модели: смотрит ей в лицо с такого расстояния, чтобы она вся помещалась в кадр с запасом
-- и по высоте, и по ширине. Рост, пока игра его не назвала, — человеческий. Модель в покое чуть
-- качается: камера идёт только за заметной переменой размеров, а измеренные не меняет на догадку.
local function Fit()
	local scene = model.scene
	local w, h = scene:GetWidth() or 0, scene:GetHeight() or 0
	if w <= 0 or h <= 0 then return end
	local low, tall, wide = Box(model.actor)
	local measured = low ~= nil
	if not measured then low, tall, wide = 0, TALL, TALL / 2 end
	local last = model.box
	if last and last.measured and not measured then return end
	if last and last.measured == measured and last.w == w and last.h == h
		and math.abs(last.low - low) < tall * FIT_MOVE and math.abs(last.tall - tall) < tall * FIT_MOVE
		and math.abs(last.wide - wide) < tall * FIT_MOVE then
		return
	end
	model.box = { low = low, tall = tall, wide = wide, w = w, h = h, measured = measured }
	local t = math.tan(FOV / 2)
	local dist = math.max(tall * ROOM / (2 * t), wide * ROOM * h / (2 * t * w))
	Call(scene, "SetCameraFieldOfView", FOV)
	Call(scene, "SetCameraNearClip", 0.05)
	Call(scene, "SetCameraFarClip", dist * 3 + 10)
	Call(scene, "SetCameraOrientationByYawPitchRoll", math.pi, 0, 0)
	Call(scene, "SetCameraPosition", dist, 0, low + tall / 2)
end

-- Модель не нарисовалась: убрать её и сказать в журнале один раз на игрока и снаряжение.
local function Fail(why)
	model.failed = true
	if model.told ~= model.sig then
		model.told = model.sig
		ns.Log("осмотр: модель %s не нарисована: %s", target and target.name or "?", why)
	end
	model.scene:Hide()
end

-- Своя раса: номер расы игры (третье значение UnitRace) или nil.
local function MyRace()
	if type(UnitRace) ~= "function" then return nil end
	local ok, _, _, id = pcall(UnitRace, "player")
	return ok and tonumber(id) or nil
end

-- Способ одевания чужой модели для проверки в игре (/chillzone model, до /reload): nil — обычный
-- (примерка, затем облики предметов, затем облик по номеру), "tryon" — только примерка, "source" — только
-- облики предметов, "plain" — сразу облик по номеру, "norace" — обычный, но на своём теле без чужой расы.
-- С ним строка журнала пишется всегда.
local way
local WAYS = { auto = true, tryon = true, source = true, plain = true, norace = true }

-- Одевание: list — что ещё надеть, all — всё присланное, pass — первый раз или повтор через WEAR_AGAIN,
-- method — "tryon" (примерка TryOn, как в примерочной игры) или "source" (облики предметов
-- SetItemTransmogInfo, как в окне трансмогрификации).
local function Outfit(list, pass, at, method)
	return { list = list, all = list, pass = pass, method = method or "tryon", tries = 0, worn = 0, refused = 0,
		codes = {}, next = at }
end

-- Сколько предметов игра держит на модели (GetItemTransmogInfoList) или nil — не говорит.
local function OnModel(actor)
	local list = Call(actor, "GetItemTransmogInfoList")
	if type(list) ~= "table" then return nil end
	local n = 0
	for _, info in pairs(list) do
		if type(info) == "table" and (tonumber(info.appearanceID) or 0) > 0 then n = n + 1 end
	end
	return n
end

-- Облик предмета (itemModifiedAppearanceID) для SetItemTransmogInfo или nil: игра его не знает или
-- ещё не прочла предмет.
local function Source(item)
	local api = C_TransmogCollection
	if not (api and type(api.GetItemInfo) == "function") then return nil end
	local ok, _, source = pcall(api.GetItemInfo, item)
	source = ok and tonumber(source) or nil
	return source and source > 0 and source or nil
end

-- Надеть предмет e способом d.method. Ответ игры (код ItemTryOnReason, "-" — облика нет) или ошибка.
local function Put(d, e)
	local actor = model.actor
	if d.method == "source" then
		local source = Source(e.item)
		if not source then return true, nil, "-" end
		local util = ItemUtil
		if not (util and type(util.CreateItemTransmogInfo) == "function") then return false, "нет ItemUtil" end
		local made, info = pcall(util.CreateItemTransmogInfo, source)
		if not made or type(info) ~= "table" then return false, tostring(info) end
		-- Ячейку — только оружию: в какую руку; остальное игра ставит сама, как в окне трансмогрификации.
		return pcall(actor.SetItemTransmogInfo, actor, info, e.hand and e.slot or nil)
	end
	return pcall(actor.TryOn, actor, "item:" .. e.item, e.hand)
end

-- Журнал одевания модели: что вышло каждым способом. В журнал — один раз на игрока и снаряжение и
-- только если не всё гладко.
local function Note(text, bad)
	model.trace = (model.trace and (model.trace .. "; ") or "") .. text
	model.rough = model.rough or bad
end

local function Told()
	if not (model.rough or way) or model.wornTold == model.sig then return end
	model.wornTold = model.sig
	local gear = model.gear or {}
	ns.Log("осмотр: модель %s (%s%s, раса %s, своя %s): %s", target and target.name or "?", model.how or "?",
		way and (", способ " .. way) or "", tostring(gear.race), tostring(MyRace()), model.trace or "")
end

-- Облик по номеру вместо своего тела, на которое игра ничего не надела: он без кожи, зато в присланном
-- (проверено в игре). all — что надеть. true — облик загружен.
local function Plain(all)
	local m, gear = model, model.gear
	if not (gear and gear.display) then return false end
	local actor = m.actor
	Call(actor, "ClearModel")
	local ok, drawn = pcall(actor.SetModelByCreatureDisplayID, actor, gear.display, false)
	if not ok or drawn == false then return false end
	m.how = "plain"
	Call(m.scene, "SetAlpha", 1)
	Call(actor, "SetYaw", m.facing)
	m.at, m.loaded, m.box = GetTime(), nil, nil
	m.dress = Outfit(all, 1, 0)
	return true
end

-- Пройдено одевание d: что игра держит на модели — по нему следующий шаг. На своём теле ничего —
-- облики предметов, и они не помогли — облик по номеру. Иначе через WEAR_AGAIN всё надевается ещё
-- раз: игра могла догрузить модель позже и одеть её в своё.
local function Judge(d, now)
	model.dress = nil
	local total = #d.all
	if total == 0 then return Told() end
	local seen = OnModel(model.actor)
	local codes = {}
	for code, n in pairs(d.codes) do codes[#codes + 1] = code .. ":" .. n end
	table.sort(codes)
	local name = d.method == "source" and "облики" or "примерка"
	if d.pass == 2 then name = "повтор" end
	local bare = seen == 0 or (seen == nil and d.worn == 0)
	Note(("%s %d/%d [%s]%s, на модели %s"):format(name, d.worn, total, table.concat(codes, " "),
		d.waiting > 0 and (", не прочитано " .. d.waiting) or "", seen and tostring(seen) or "?"),
		bare or seen == nil or d.worn < total)
	if model.how == "body" and d.pass == 1 and bare and way ~= "tryon" and way ~= "source" then
		if d.method == "tryon" then
			model.dress = Outfit(d.all, 1, now, "source")
			return
		end
		if Plain(d.all) then
			Note("облик без кожи", true)
			return
		end
	end
	if model.how == "body" and d.pass == 1 then
		model.dress = Outfit(d.all, 2, now + WEAR_AGAIN, d.method)
		return
	end
	Told()
end

-- Надеть присланное, когда модель загрузилась; что игра ещё не прочла — снова через WEAR_GAP. Что
-- вышло, смотрит Judge чуть позже: игра могла показать надетое не сразу.
local function Wear(now)
	local d, actor = model.dress, model.actor
	if now < d.next then return end
	if d.waiting then return Judge(d, now) end
	if not d.undressed then
		-- Надевать — со следующего кадра: раздевание игра могла бы применить позже примерки того же кадра.
		d.undressed = true
		Call(actor, "Undress")
		return
	end
	local again = {}
	for _, e in ipairs(d.list) do
		local ok, reason, code = Put(d, e)
		code = not ok and "x" or code or (reason == nil and "nil" or tostring(reason))
		d.codes[code] = (d.codes[code] or 0) + 1
		if ok and (reason == nil or reason == TRY_LATER) then
			again[#again + 1] = e
		elseif ok and reason == TRY_OK then
			d.worn = d.worn + 1
		else
			d.refused = d.refused + 1
		end
	end
	-- Своё тело грузится одетым в своё и до этого не видно.
	Call(model.scene, "SetAlpha", 1)
	d.tries = d.tries + 1
	if #again > 0 and d.tries < WEAR_TRIES then
		d.list, d.next = again, now + WEAR_GAP
		return
	end
	d.waiting, d.next = #again, now + WEAR_LOOK
end

-- Кадр сцены: поворот мышью, загрузка, камера и предметы. Работы нет — кадр не нужен.
local function Step(scene)
	local m = model
	if m.dragX then
		local x = GetCursorPosition()
		m.facing = (m.facing + (x - m.dragX) * TURN) % (2 * math.pi)
		m.dragX = x
		Call(m.actor, "SetYaw", m.facing)
	end
	if m.busy then
		local now = GetTime()
		if not Call(m.actor, "IsLoaded") then
			if now - m.at > LOAD_WAIT then
				m.busy = false
				Fail("игра не загрузила модель")
			end
		else
			m.loaded = m.loaded or now
			local fitting = now - m.loaded <= FIT_TIME
			if fitting or not m.box then Fit() end
			if m.dress then Wear(now) end
			m.busy = fitting or not m.box or m.dress ~= nil
		end
	end
	if not m.dragX and not m.busy then scene:SetScript("OnUpdate", nil) end
end
local step = ns.Perf.Wrap("inspect model", Step)

local function Wake()
	model.scene:SetScript("OnUpdate", step)
end

-- Сцена посередине куклы с актёром или nil: клиент их не умеет. Свет — как в окне персонажа.
local function BuildModel(width, height)
	local ok, scene = pcall(CreateFrame, "ModelScene", nil, frame)
	if not ok or type(scene) ~= "table" or type(scene.CreateActor) ~= "function" then return nil end
	local made, actor = pcall(scene.CreateActor, scene)
	if not made or type(actor) ~= "table" then return nil end
	scene:SetSize(width, height)
	scene:SetPoint("TOP", 0, -(TOP + 26))
	Call(scene, "SetLightVisible", true)
	Call(scene, "SetLightType", Enum and Enum.ModelLightType and Enum.ModelLightType.Directional or 1)
	Call(scene, "SetLightDirection", -0.6, 0.4, -0.7)
	Call(scene, "SetLightAmbientColor", 0.6, 0.6, 0.6)
	Call(scene, "SetLightDiffuseColor", 0.7, 0.7, 0.7)
	if C_ModelInfo and type(C_ModelInfo.AddActiveModelScene) == "function" then
		pcall(C_ModelInfo.AddActiveModelScene, scene, LIGHTS)
	end
	model = { scene = scene, actor = actor, facing = 0 }
	scene:EnableMouse(true)
	scene:SetScript("OnMouseDown", function(_, button)
		if button ~= "LeftButton" then return end
		model.dragX = GetCursorPosition()
		Wake()
	end)
	scene:SetScript("OnMouseUp", function() model.dragX = nil end)
	scene:SetScript("OnHide", function(self)
		model.dragX, model.busy = nil, false
		self:SetScript("OnUpdate", nil)
		-- Скрытую модель при показе одеть заново; ту, что не нарисовалась, — только с новым снаряжением.
		if not model.failed then model.sig = nil end
	end)
	-- Подсказка — какую модель игра нарисовала: своего персонажа, чужую расу на своём теле или облик.
	scene:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(L.INSPECT_MODEL, 1, 0.82, 0)
		local how = model.how and L["INSPECT_MODEL_" .. model.how:upper()]
		if how then GameTooltip:AddLine(how, 1, 1, 1, true) end
		GameTooltip:AddLine(L.INSPECT_MODEL_TURN, 0.5, 0.83, 0.76, true)
		GameTooltip:Show()
	end)
	scene:SetScript("OnLeave", function() GameTooltip:Hide() end)
	scene:Hide()
	return scene
end

-- Окно на месте панели parent шириной width. onChange — окно открылось или закрылось: вкладке
-- пора показать его или своё.
function Pane.Build(parent, width, onChange)
	changed = onChange
	frame = CreateFrame("Frame", nil, parent)
	frame:SetAllPoints(parent)
	-- Шапка: имя, справа «Спросить снова» и крестик; ниже гильдия, уровень и класс.
	frame.close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	frame.close:SetSize(24, 24)
	frame.close:SetPoint("TOPRIGHT", 2, 2)
	frame.close:SetScript("OnClick", function() ns.SafeCall("inspect close", Pane.Close) end)
	frame.ask = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	frame.ask:SetSize(112, 20)
	frame.ask:SetText(L.INSPECT_ASK)
	frame.ask:SetPoint("TOPRIGHT", -24, -1)
	frame.ask:SetScript("OnClick", function()
		ns.SafeCall("inspect ask", function()
			if target then Inspect.Ask(target.name, true) end
		end)
	end)
	frame.name = FS(frame, "GameFontNormal")
	frame.name:SetPoint("TOPLEFT", 0, -4)
	frame.name:SetWidth(width - 142)
	frame.info = FS(frame, "GameFontDisableSmall")
	frame.info:SetPoint("TOPLEFT", 0, -24)
	frame.info:SetWidth(width - 4)
	for _, fs in ipairs({ frame.name, frame.info }) do
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end

	for i, slot in ipairs(Inspect.LEFT) do Slot(slot):SetPoint("TOPLEFT", 0, -(TOP + (i - 1) * STEP)) end
	for i, slot in ipairs(Inspect.RIGHT) do Slot(slot):SetPoint("TOPLEFT", width - ICON, -(TOP + (i - 1) * STEP)) end
	local row = #Inspect.BOTTOM * ICON + (#Inspect.BOTTOM - 1) * WEAPON_GAP
	local bottom = TOP + (#Inspect.LEFT - 1) * STEP
	for i, slot in ipairs(Inspect.BOTTOM) do
		Slot(slot):SetPoint("TOPLEFT", math.floor((width - row) / 2) + (i - 1) * (ICON + WEAPON_GAP), -bottom)
	end

	-- Середина между столбцами ячеек: модель, сверху уровень предметов, снизу — что с ответом.
	local mid = width - 2 * (ICON + 8)
	model = nil
	local scene = BuildModel(mid, bottom - TOP - 44)
	frame.ilvl = CreateFrame("Frame", nil, frame)
	frame.ilvl:SetSize(mid, 24)
	frame.ilvl:SetPoint("TOP", 0, -(TOP + 2))
	frame.ilvl:SetFrameLevel((scene and scene:GetFrameLevel() or 1) + 2)
	frame.ilvl:EnableMouse(true)
	frame.ilvl.text = FS(frame.ilvl, "GameFontNormalLarge", "CENTER")
	frame.ilvl.text:SetAllPoints()
	TextTip(frame.ilvl, L.GROUPS_ILVL_TITLE, L.INSPECT_ILVL_TIP)
	-- Надписи поверх модели — на своём кадре выше неё.
	frame.over = CreateFrame("Frame", nil, frame)
	frame.over:SetAllPoints(frame)
	frame.over:SetFrameLevel(frame.ilvl:GetFrameLevel())
	frame.status = FS(frame.over, "GameFontDisableSmall", "CENTER")
	frame.status:SetWidth(mid)
	frame.status:SetPoint("BOTTOM", frame, "TOP", 0, -(bottom - 6))

	-- Армори — одной строкой под оружием: подпись и поле во всю ширину.
	frame.armory = CreateFrame("Frame", nil, frame)
	frame.armory:SetSize(width, 20)
	frame.armory:SetPoint("TOPLEFT", 0, -(bottom + ICON + 10))
	frame.armory:EnableMouse(true)
	TextTip(frame.armory, L.INSPECT_ARMORY, L.INSPECT_ARMORY_TIP)
	local label = FS(frame.armory, "GameFontNormalSmall")
	label:SetPoint("LEFT", 0, 0)
	label:SetText(L.INSPECT_ARMORY)
	local labelW = math.ceil(label.GetStringWidth and label:GetStringWidth() or 0)
	labelW = labelW > 0 and labelW or 44
	-- Поле только для чтения: набранное заменяется ссылкой, выделенной для копирования.
	local box = CreateFrame("EditBox", nil, frame.armory)
	box:SetAutoFocus(false)
	box:SetFontObject("GameFontHighlightSmall")
	box:SetTextInsets(4, 4, 0, 0)
	box:SetSize(width - labelW - 8, 20)
	box:SetPoint("RIGHT", 0, 0)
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
	box:SetScript("OnEditFocusLost", function(self)
		if self.HighlightText then self:HighlightText(0, 0) end
		ShowStart(self)
	end)
	box:SetScript("OnShow", ShowStart)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(L.INSPECT_ARMORY, 1, 0.82, 0)
		GameTooltip:AddLine(L.INSPECT_ARMORY_TIP, 1, 1, 1, true)
		GameTooltip:AddLine(L.INSPECT_ARMORY_HINT, 0.5, 0.83, 0.76, true)
		GameTooltip:Show()
	end)
	box:SetScript("OnLeave", function() GameTooltip:Hide() end)
	frame.box = box

	Pane.frames.frame, Pane.frames.slots, Pane.frames.box, Pane.frames.items = frame, slots, box, shown
	Pane.frames.model, Pane.frames.actor = scene, model and model.actor
	frame:Hide()
	return frame
end

-- Кто сейчас на кукле: { name, key, guild, class, level } или nil.
function Pane.Target()
	return target
end

-- Ячейки, видные на модели, в порядке ячеек; скрытые игроком шлем и плащ не надеваются.
local function Visible(gear)
	local list = {}
	for slot = 1, Codec.GEAR_SLOTS do
		local hand, item = WORN[slot], gear.items[slot]
		if hand and item and not (slot == 1 and gear.hideHelm) and not (slot == 15 and gear.hideCloak) then
			list[#list + 1] = { item = item, slot = slot, hand = type(hand) == "string" and hand or nil }
		end
	end
	return list
end

-- Загрузить модель в актёра. Как — "own" (свой персонаж в надетом), "body" (свой персонаж, при другой
-- расе — с расой из ответа; его надетое снимает Wear) или "plain" (облик тела по номеру: без кожи) — или
-- nil и почему не вышло.
local function Load(actor, gear, own)
	local ok, drawn
	if own then
		-- С лицом и причёской, в надетом; оружие в руках, облик без превращений.
		Call(model.scene, "SetAlpha", 1)
		ok, drawn = pcall(actor.SetModelByUnit, actor, "player", false, true, false, true)
		if ok and drawn ~= false then return "own" end
		return nil, ok and "игра не нарисовала своего персонажа" or tostring(drawn)
	end
	local why
	if gear.race and way ~= "plain" then
		-- Одетым в своё, как игра перед примеркой: раздевается и одевается в присланное в Wear, а до
		-- этого сцена прозрачна (не актёр: прозрачность актёра могла не дойти до надетого на него).
		-- Своя раса — без смены: так и лицо, и пол свои.
		Call(model.scene, "SetAlpha", 0)
		if gear.race == MyRace() or way == "norace" then
			ok, drawn = pcall(actor.SetModelByUnit, actor, "player", false, true, false, true)
		else
			ok, drawn = pcall(actor.SetModelByUnit, actor, "player", false, true, false, true, false, gear.race)
		end
		if ok and drawn ~= false then return "body" end
		why = ok and ("игра не приняла расу " .. gear.race) or tostring(drawn)
	end
	Call(model.scene, "SetAlpha", 1)
	if gear.display then
		-- Без черт своего персонажа: чужая раса с его причёской может уронить игру.
		ok, drawn = pcall(actor.SetModelByCreatureDisplayID, actor, gear.display, false)
		if ok and drawn ~= false then
			if why then ns.Log("осмотр: модель %s — облик без кожи: %s", target.name, why) end
			return "plain"
		end
		why = ok and ("игра не приняла облик " .. gear.display) or tostring(drawn)
	end
	return nil, why
end

-- Одеть модель: своя — сам персонаж, чужая — по Load и в присланных предметах. Одевается заново,
-- только когда сменились игрок или его снаряжение: иначе модель сбрасывала бы поворот. false — модели
-- нет (клиент не умеет, в ответе нет ни расы, ни облика или модель не нарисовалась).
local function Dress(st)
	local m = model
	if not m then return false end
	local gear = st.gear
	local own = st.state == "self"
	if not gear or (not own and not gear.race and not gear.display) then
		m.sig, m.failed, m.how = nil, nil, nil
		m.scene:Hide()
		return false
	end
	if not frame:IsVisible() then return true end
	local sig = target.key .. "|" .. (own and "" or way or "") .. "|" .. Codec.EncodeGear(gear)
	if m.sig == sig then return not m.failed end
	m.sig, m.failed, m.gear, m.trace, m.rough = sig, nil, gear, nil, nil
	local actor = m.actor
	Call(actor, "ClearModel")
	local how, why = Load(actor, gear, own)
	m.how = how
	if not how then
		Fail(why or "?")
		return false
	end
	Call(actor, "SetPosition", 0, 0, 0)
	Call(actor, "SetPitch", 0)
	Call(actor, "SetRoll", 0)
	m.facing = 0
	Call(actor, "SetYaw", 0)
	Call(actor, "Show")
	m.at, m.loaded, m.box, m.busy = GetTime(), nil, nil, true
	m.dress = not own and Outfit(Visible(gear), 1, 0, way == "source" and "source" or nil) or nil
	m.scene:Show()
	Wake()
	return true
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
	Dress(st)
	frame.url = Inspect.ArmoryUrl(target.name)
	frame.armory:SetShown(frame.url ~= nil)
	if frame.box:GetText() ~= (frame.url or "") then
		frame.box:SetText(frame.url or "")
		ShowStart(frame.box)
	end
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

-- Проверка модели в игре: способ одевания чужой модели до /reload, открытая модель одевается заново.
ns.Command("model", function(arg)
	arg = ns.Util.Trim(arg or ""):lower()
	if arg ~= "" then
		if not WAYS[arg] then return ns.Print(L.INSPECT_WAY_BAD) end
		way = arg ~= "auto" and arg or nil
		if frame and target and frame:IsVisible() then Pane.Render() end
	end
	ns.Print(L.INSPECT_WAY:format(way or "auto"))
end)

-- Игра догрузила предметы: качество и уровень ячеек.
ns.On("CRAFTERS_NAMES", function()
	if frame and target and frame:IsVisible() then Pane.Render() end
end)
