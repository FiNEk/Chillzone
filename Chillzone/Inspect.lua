-- Chillzone: осмотр снаряжения игрока объединения. Игра показывает чужое снаряжение только
-- рядом с ним, а участники объединения разбросаны по миру. Поэтому зритель шепчет просьбу EQ
-- самому игроку, а тот отвечает EL: номерами надетых предметов по ячейкам, расой и полом. Чар и
-- суффиксов в ответе нет — ссылка предмета на Forever приходит без кодов (проверено в игре).
-- Отвечает клиент только участнику с действующим сертификатом объединения, как в Online.lua.
-- Ответ — заявление ответившего: он не подписан и принимается только от того, кого спросили.
-- Своё снаряжение читается сразу, без шёпота.
--
-- Ссылка на армори (Inspect.ArmoryUrl) — только текст для копирования: «имя-фамилия» строчными
-- в процентной кодировке, без реалма (проверено в игре для EU).
local ADDON, ns = ...

local U = ns.Util
local C = ns.Config
local Codec = ns.Codec

local Inspect = {}
ns.Inspect = Inspect

-- Ячейки куклы, как в окне персонажа: слева голова, шея, плечи, спина, грудь, рубашка, гербовая
-- накидка и запястья, справа кисти, пояс, ноги, ступни, кольца и аксессуары, внизу оружие.
Inspect.LEFT = { 1, 2, 3, 15, 5, 4, 19, 9 }
Inspect.RIGHT = { 10, 6, 7, 8, 11, 12, 13, 14 }
Inspect.BOTTOM = { 16, 17, 18 }

local got = {} -- [ключ] = { name, at, gear }: последнее полученное снаряжение
local asks = {} -- [ключ] = { name, at, deadline, silent }: просьба в пути
local failed = {} -- [ключ] = почему последняя просьба не удалась: "silent", "offline", "lockdown", "nocert"
local served = {} -- [ключ спрашивающего] = когда я ему ответил
local answers = {} -- когда я отвечал за последнюю минуту
local itemInfo = {} -- [номер предмета] = { name, quality, level }

-- Своё надетое в том же виде, что приходит в EL.
function Inspect.Mine()
	local items = {}
	if type(GetInventoryItemID) == "function" then
		for slot = 1, Codec.GEAR_SLOTS do
			local ok, id = pcall(GetInventoryItemID, "player", slot)
			if ok and type(id) == "number" and id > 0 then items[slot] = id end
		end
	end
	local _, class = UnitClass("player")
	local ilvl = ns.Groups.MyIlvl()
	-- Облик тела, раса и пол и скрытые шлем и плащ — для модели у зрителя.
	local display
	if C_PlayerInfo and type(C_PlayerInfo.GetNativeDisplayID) == "function" then
		local ok, id = pcall(C_PlayerInfo.GetNativeDisplayID)
		display = ok and type(id) == "number" and id > 0 and id or nil
	end
	local function Hidden(fn)
		if type(fn) ~= "function" then return nil end
		local ok, on = pcall(fn)
		return ok and not on or nil
	end
	local race, sex
	if type(UnitRace) == "function" then
		local ok, _, _, id = pcall(UnitRace, "player")
		race = ok and tonumber(id) or nil
	end
	if type(UnitSex) == "function" then
		local ok, s = pcall(UnitSex, "player")
		sex = ok and (s == 2 or s == 3) and s or nil
	end
	return {
		class = class, level = UnitLevel("player") or 0, ilvl = ilvl > 0 and ilvl or nil, items = items,
		display = display, hideHelm = Hidden(ShowingHelm), hideCloak = Hidden(ShowingCloak), race = race, sex = sex,
	}
end

-- Что показать об игроке: { state, gear, at }. state: "self" — своё, "ok" — получено, "wait" —
-- ждём ответа, "silent" — не ответил, "offline" — не в игре, "lockdown" и "nocert" — просьба не
-- ушла, nil — не спрашивали. При "wait" и неудачном повторе gear — прежнее полученное, если есть.
function Inspect.Get(name)
	local key = U.Key(name)
	if not key then return {} end
	if key == ns.myKey then return { state = "self", gear = Inspect.Mine(), at = ns.Now() } end
	local have, ask = got[key], asks[key]
	local out = { gear = have and have.gear, at = have and have.at }
	if ask and not ask.silent then
		out.state = "wait"
	elseif failed[key] then
		out.state, out.failed = failed[key], true
	elseif have then
		out.state = "ok"
	end
	return out
end

local function Changed(key)
	ns.Fire("INSPECT", key)
end

-- Попросить у игрока его снаряжение. Недавно полученное не переспрашивается, если не force.
-- true — просьба ушла или ответ уже есть; false и причина — не ушла ("nocert", "lockdown",
-- "offline", "silent").
function Inspect.Ask(name, force)
	local key = U.Key(name)
	if not key then return false, "silent" end
	if key == ns.myKey then
		Changed(key)
		return true
	end
	local now, have, ask = ns.Now(), got[key], asks[key]
	if ask and not ask.silent then return true end
	if have and not force and not failed[key] and now - have.at < C.INSPECT_KEEP then
		Changed(key)
		return true
	end
	local mine = ns.Security.MyCertificate()
	local why = (not mine and "nocert") or (ns.Comm.InLockdown() and "lockdown") or nil
	if why then
		failed[key] = why
		Changed(key)
		return false, why
	end
	failed[key] = nil
	ask = { name = name, at = now, deadline = now + C.INSPECT_WAIT }
	asks[key] = ask
	local function Fail(reason)
		if asks[key] ~= ask then return end
		asks[key], failed[key] = nil, reason == "offline" and "offline" or "silent"
		Changed(key)
	end
	ns.Security.Introduce(name) -- игроку не придётся спрашивать мой сертификат отдельно
	local sent, err = ns.Comm.Send("WHISPER", Codec.EncodeGearQuery(mine.fp), {
		target = name, prio = true, key = "eq:" .. key,
		done = function(ok, reason)
			if not ok then Fail(reason) end
		end,
	})
	if not sent then
		Fail(err)
		return false, failed[key]
	end
	Changed(key)
	return true
end

-- Ответ принимается только от того, кого спросили, и ещё INSPECT_LATE после просьбы.
ns.Comm.On("EL", function(msg, sender, dist)
	if dist ~= "WHISPER" then return end
	local key = U.Key(sender)
	local ask = key and asks[key]
	if not ask then return end
	local gear = Codec.DecodeGear(msg)
	if not gear then return end
	asks[key], failed[key] = nil, nil
	got[key] = { name = ask.name, at = ns.Now(), gear = gear }
	Changed(key)
end)

-- Шёпот не дошёл: игрока нет в игре (Comm узнаёт это из строки игры).
ns.On("WHISPER_UNAVAILABLE", function(key)
	local ask = asks[key]
	if not ask then return end
	asks[key], failed[key] = nil, "offline"
	Changed(key)
end)

---------------------------------------------------------------------------
-- Отвечающий
---------------------------------------------------------------------------
local function Budget(now)
	local keep = {}
	for _, at in ipairs(answers) do
		if now - at < 60 then keep[#keep + 1] = at end
	end
	answers = keep
	return #answers < C.INSPECT_SERVE_PER_MIN
end

ns.Comm.On("EQ", function(msg, sender, dist)
	if dist ~= "WHISPER" or not ns.IsMember() or ns.Comm.InLockdown() then return end
	local fp = Codec.DecodeGearQuery(msg)
	local key, now = U.Key(sender), ns.Now()
	if not fp or not key or key == ns.myKey or not Budget(now) then return end
	if served[key] and now - served[key] < C.INSPECT_SERVE_GAP then return end
	served[key] = now -- до проверки сертификата: иначе поток выдуманных отпечатков вызовет поток KQ
	ns.Security.Resolve(fp, sender, sender, function(certificate)
		if not U.IsMemberGuild(certificate.guild) or not Budget(ns.Now()) then return end
		answers[#answers + 1] = ns.Now()
		ns.Comm.Send("WHISPER", Codec.EncodeGear(Inspect.Mine()), { target = sender, key = "el:" .. key })
	end)
end)

---------------------------------------------------------------------------
-- Предметы и армори
---------------------------------------------------------------------------
-- { name, quality, level } предмета или nil: игра его ещё не знает. Тогда она его догрузит, и
-- окна перерисуются по CRAFTERS_NAMES (Crafters.ItemName).
function Inspect.Item(item)
	local info = itemInfo[item]
	if info then return info end
	local get = type(C_Item) == "table" and C_Item.GetItemInfo or GetItemInfo
	if type(get) == "function" then
		local ok, name, _, quality, level = pcall(get, item)
		if ok and type(name) == "string" and name ~= "" then
			info = { name = name, quality = tonumber(quality), level = tonumber(level) or 0 }
			itemInfo[item] = info
			return info
		end
	end
	ns.Crafters.ItemName(item)
	return nil
end

-- Путь армори по региону игры (GetCurrentRegion): EU проверен в игре, US — по его образцу.
local ARMORY = { [1] = "en-us/forever/us", [3] = "en-gb/forever/eu" }

-- Ссылка на страницу персонажа в армори или nil: регион без армори Forever или нет имени.
function Inspect.ArmoryUrl(name, region)
	if region == nil and type(GetCurrentRegion) == "function" then
		local ok, r = pcall(GetCurrentRegion)
		region = ok and r or nil
	end
	local path = ARMORY[region]
	local short = type(name) == "string" and U.Display(name) or ""
	if not path or short == "" or short == "?" then return nil end
	local slug = U.Fold(short):gsub("%s+", "-"):gsub("[^%w%-]", function(c) return ("%%%02X"):format(c:byte()) end)
	return "https://worldofwarcraft.blizzard.com/" .. path .. "/armory/character/" .. slug
end

---------------------------------------------------------------------------
-- Расписание
---------------------------------------------------------------------------
ns.On("LOGIN", function()
	ns.Every(2, "inspect deadlines", function()
		local now, due = ns.Now(), {}
		-- Сначала список: окно может попросить заново прямо во время обхода.
		for key, ask in pairs(asks) do
			if now - ask.at >= C.INSPECT_LATE then
				asks[key] = nil
			elseif not ask.silent and now >= ask.deadline then
				due[#due + 1] = key
			end
		end
		for _, key in ipairs(due) do
			local ask = asks[key]
			if ask and not ask.silent then
				ask.silent, failed[key] = true, "silent"
				Changed(key)
			end
		end
		for key, at in pairs(served) do
			if now - at >= C.INSPECT_SERVE_GAP then served[key] = nil end
		end
	end, true) -- без разброса: лишний math.random при входе сдвигает случайность клиента
end)
