-- Диагностика исходящих шёпотов всех аддонов. Только безопасные пост-хуки:
-- аргументы и результат отправки не меняем, текст сообщений и пакетов не читаем.
--
-- Ошибка игры о частоте («Вы слишком сильно разогнались») — ограничитель запросов на сервере Forever,
-- какой счётчик за ним стоит, неизвестно. Поэтому те же пост-хуки и ещё несколько (канал, /who, ростер)
-- всегда, без записи журнала, считают запросы к серверу всех аддонов и самой игры за REQUEST_WINDOW
-- секунд; у всех, кроме аддон-сообщений, запоминается место последнего вызова. При ошибке о частоте
-- журнал пишет её ключ в игре и эти запросы.
local ADDON, ns = ...
local D = { coverage = {} }
ns.Diagnostics = D
local L, U = ns.L, ns.Util
local recent, installed = {}, {}
local ownDepth = 0
local RECENT_TTL, RECENT_MAX = 60, 200

local function Secret(value)
	return type(issecretvalue) == "function" and issecretvalue(value)
end

local function Text(value)
	return not Secret(value) and type(value) == "string" and value or nil
end

function D.Enabled()
	return ns.db and ns.db.settings.debug == true
end

local function Source(skipComm)
	if type(debugstack) ~= "function" then return L.JOURNAL_SOURCE_UNKNOWN end
	local ok, stack = pcall(debugstack, 3, 12, 0)
	stack = ok and Text(stack)
	if stack then
		for line in stack:gmatch("[^\r\n]+") do
			local path = line:gsub("\\", "/")
			if line:find("AddOns", 1, true) and not line:find("Diagnostics.lua", 1, true)
				and not (skipComm and path:find("/" .. ADDON .. "/Comm.lua", 1, true)) then
				return (line:sub(1, 400):gsub("|", "||"))
			end
		end
	end
	return L.JOURNAL_SOURCE_UNKNOWN
end

function D.Callsite()
	return D.Enabled() and Source(true) or nil
end

local function Remember(api, prefix, target, owned, origin)
	if not D.Enabled() then return end
	target = Text(target)
	if not target then ns.Log("исходящий шёпот: %s, защищённый адресат", api); return end
	local now, count, oldest, oldestAt = ns.Now(), 0, nil, math.huge
	for key, entry in pairs(recent) do
		if now - entry.at > RECENT_TTL then recent[key] = nil
		else
			count = count + 1
			if entry.at < oldestAt then oldest, oldestAt = key, entry.at end
		end
	end
	local key = U.Key(target)
	if not key then return end
	if not recent[key] and count >= RECENT_MAX then recent[oldest] = nil end
	local source = owned and (origin or "Chillzone/Comm") or Source()
	prefix = Text(prefix) or L.JOURNAL_PROTECTED
	recent[key] = { at = now, owned = owned, api = api, prefix = prefix, source = source }
	ns.Log("исходящий шёпот: API=%s, адресат=%s, префикс=%s, источник=%s", api, target, prefix, source)
end

function D.LastSend(key)
	local entry = recent[key]
	return entry and ns.Now() - entry.at <= RECENT_TTL and entry or nil
end

-- Наш вызов записывается до API: системная ошибка может прийти синхронно.
-- Пост-хук его пропускает, поэтому запись не дублируется.
function D.SendAddon(send, prefix, msg, dist, target, logged, origin)
	if dist == "WHISPER" then
		Remember(logged and "SendAddonMessageLogged" or "SendAddonMessage", prefix, target, true, origin)
	end
	ownDepth = ownDepth + 1
	local ok, result = pcall(send, prefix, msg, dist, target)
	ownDepth = ownDepth - 1
	return ok, result
end

local function Observe(api, prefix, dist, target)
	if ownDepth > 0 or not D.Enabled() or Secret(dist) or dist ~= "WHISPER" then return end
	Remember(api, prefix, target, false)
end

---------------------------------------------------------------------------
-- Запросы к серверу за последние REQUEST_WINDOW секунд: по секундам, без записи журнала
---------------------------------------------------------------------------
local REQUEST_WINDOW = 16
-- requests[метка] = { n = {доля = вызовов}, own = {доля = из них Chillzone}, t = {доля = секунда}, at, source }
local requests = {}

local function Request(api, own, source)
	local now = ns.Now()
	local sec = math.floor(now)
	local r = requests[api]
	if not r then
		r = { n = {}, own = {}, t = {} }
		requests[api] = r
	end
	local slot = sec % REQUEST_WINDOW + 1
	if r.t[slot] ~= sec then r.t[slot], r.n[slot], r.own[slot] = sec, 0, 0 end
	r.n[slot] = r.n[slot] + 1
	if own then r.own[slot] = r.own[slot] + 1 end
	r.at, r.source = now, source
end

-- Метка с полосой: "C_ChatInfo.SendAddonMessage/GUILD".
local function Lane(api, dist)
	dist = Text(dist)
	return dist and dist:find("^%u+$") and api .. "/" .. dist or api
end

-- Строка для журнала: самые частые первыми, у каждого — давность и место последнего вызова.
local function Requests()
	local now = ns.Now()
	local sec = math.floor(now)
	local list = {}
	for api, r in pairs(requests) do
		local n, own = 0, 0
		for slot, t in pairs(r.t) do
			if t > sec - REQUEST_WINDOW then n, own = n + r.n[slot], own + r.own[slot] end
		end
		if n > 0 then list[#list + 1] = { api = api, n = n, own = own, ago = now - r.at, source = r.source } end
	end
	if #list == 0 then return "нет" end
	table.sort(list, function(a, b)
		if a.n ~= b.n then return a.n > b.n end
		return a.api < b.api
	end)
	local parts = {}
	for i, e in ipairs(list) do
		local text = ("%s %d"):format(e.api, e.n)
		if e.own > 0 then text = text .. (", из них Chillzone %d"):format(e.own) end
		text = text .. (", последний %d с назад"):format(math.floor(e.ago))
		if e.source then text = text .. ": " .. e.source end
		parts[i] = text
	end
	return table.concat(parts, "; ")
end

-- Запросы, у которых запоминается место вызова: редкие, а вызвать их может и сам игрок.
local PLAIN = { "JoinChannelByName", "JoinPermanentChannel", "JoinTemporaryChannel", "LeaveChannelByName",
	"DisplayChannelOwner", "SetChannelPassword", "ChannelUnban", "ChannelBan", "ChannelKick",
	"ListChannelByName", "GuildRoster", "SendWho" }

function D.Install()
	if type(hooksecurefunc) ~= "function" then
		D.coverage.hooksecurefunc = L.JOURNAL_HOOK_FAILED
		return
	end
	local function hook(owner, space, name, kind)
		local api = space and space .. "." .. name or name
		if type(owner) ~= "table" or type(owner[name]) ~= "function" or installed[api] then return end
		local callback
		if kind == "chat" then
			callback = function(_, dist, language, target)
				Request(Lane(api, dist), false, Source())
				Observe(api, "—", dist, target)
			end
		elseif kind == "addon" then
			callback = function(prefix, _, dist, target)
				Request(Lane(api, dist), ownDepth > 0)
				Observe(api, prefix, dist, target)
			end
		else
			callback = function() Request(api, false, Source()) end
		end
		local ok = pcall(hooksecurefunc, owner, name, callback)
		installed[api] = ok or nil
		D.coverage[api] = ok and L.JOURNAL_HOOK_OK or L.JOURNAL_HOOK_FAILED
	end
	for _, name in ipairs({ "SendAddonMessage", "SendAddonMessageLogged", "SendChatMessage" }) do
		local kind = name == "SendChatMessage" and "chat" or "addon"
		hook(C_ChatInfo, "C_ChatInfo", name, kind)
		hook(_G, nil, name, kind)
	end
	for _, name in ipairs(PLAIN) do hook(_G, nil, name, "plain") end
	hook(C_GuildInfo, "C_GuildInfo", "GuildRoster", "plain")
	hook(C_FriendList, "C_FriendList", "SendWho", "plain")
end

function D.SetEnabled(on)
	D.Install()
	ns.db.settings.debug = on and true or false
	recent = {}
	ns.Log("v%s: %s", ns.VERSION, on and L.DEBUG_ON or L.DEBUG_OFF)
end

local seenErrors = {} -- при записи журнала прочие ошибки игры пишутся по разу на тип до /reload

function D.Clear()
	ns.db.log, ns.db.errors, recent, seenErrors = {}, {}, {}, {}
	ns.Perf.Clear()
	ns.Net.Clear()
	ns.Log(L.JOURNAL_CLEARED)
end

---------------------------------------------------------------------------
-- Ошибки игры
---------------------------------------------------------------------------
-- Ключ сервера Forever неизвестен, поэтому ошибка о частоте узнаётся и по ключу, и по тексту.
local THROTTLE_KEYS = { "THROTTL", "TOO_FAST", "TOO_OFTEN" }
local THROTTLE_TEXTS = { "разогнал", "too fast", "too quickly", "too often" }
local THROTTLE_GAP = 1 -- чаще одной записи в секунду не пишется
local lastThrottle = -math.huge

local function Throttle(key, text)
	if key then
		for _, p in ipairs(THROTTLE_KEYS) do
			if key:find(p, 1, true) then return true end
		end
	end
	if text then
		local lower = text:lower()
		for _, p in ipairs(THROTTLE_TEXTS) do
			if lower:find(p, 1, true) then return true end
		end
	end
	return false
end

local function Throttled(event, kind, key, text)
	local now = ns.Now()
	if now - lastThrottle < THROTTLE_GAP then return end
	lastThrottle = now
	ns.Log("ошибка игры о частоте (%s, тип %s, ключ %s): %q; запросы к серверу за %d с: %s; "
		.. "очередь Chillzone: GUILD %d, WHISPER %d", event, tostring(kind or "?"), key or "?",
		((text or "?"):gsub("|", "||")), REQUEST_WINDOW, Requests(),
		ns.Comm.QueueSize("GUILD"), ns.Comm.QueueSize("WHISPER"))
end

-- UI_ERROR_MESSAGE и UI_INFO_MESSAGE: тип и текст; старые клиенты передают только текст.
local function GameMessage(event, kind, text)
	if text == nil and type(kind) == "string" then kind, text = nil, kind end
	text = Text(text)
	if Secret(kind) or type(kind) ~= "number" then kind = nil end
	local key
	if kind and type(GetGameMessageInfo) == "function" then
		local ok, id = pcall(GetGameMessageInfo, kind)
		key = ok and Text(id) or nil
	end
	if Throttle(key, text) then return Throttled(event, kind, key, text) end
	if not D.Enabled() then return end
	local seen = key or kind or text
	if not seen or seenErrors[seen] then return end
	seenErrors[seen] = true
	ns.Log("%s, первая за сессию такого типа: %q, тип %s, ключ %s", event,
		((text or "?"):gsub("|", "||")), tostring(kind or "?"), key or "?")
end

ns.RegisterEvent("UI_ERROR_MESSAGE", function(kind, text) GameMessage("UI_ERROR_MESSAGE", kind, text) end)
ns.RegisterEvent("UI_INFO_MESSAGE", function(kind, text) GameMessage("UI_INFO_MESSAGE", kind, text) end)

-- Ответы системы пишутся независимо от наличия и давности наших отправок.
-- Привязка к шёпоту означает совпадение адресата, а не доказанную доставку.
ns.RegisterEvent("CHAT_MSG_SYSTEM", function(text)
	local plain = Text(text)
	if plain and Throttle(nil, plain) then Throttled("CHAT_MSG_SYSTEM", nil, nil, plain) end
	if not D.Enabled() then return end
	text = Text(text)
	if not text then ns.Log("CHAT_MSG_SYSTEM: защищённая строка"); return end
	ns.Log("CHAT_MSG_SYSTEM, ответ системы после шёпота или другого события: %q", (text:gsub("|", "||")))
	local key = ns.Comm.NotFoundKey(text)
	local entry = key and D.LastSend(key)
	if entry then
		ns.Log("совпадение адресата %s: последняя отправка %s с назад, API=%s, префикс=%s, источник=%s",
			key, math.floor(ns.Now() - entry.at), entry.api, entry.prefix, entry.source)
	elseif key then
		ns.Log("адресат %s: исходящей отправки в записи нет", key)
	end
end)

function D.Report(limit)
	local lines = { L.JOURNAL_REPORT:format(ns.VERSION, ns.me or "?", ns.realm or "?") }
	local coverage = {}
	for api, state in pairs(D.coverage) do coverage[#coverage + 1] = api .. ": " .. state end
	table.sort(coverage)
	lines[#lines + 1] = L.JOURNAL_HOOKS .. table.concat(coverage, "; ")
	local s = ns.Comm.stats
	lines[#lines + 1] = L.STATUS_COMM:format(s.sent, s.recv, ns.Comm.QueueSize(), s.fails, s.dropped)
	lines[#lines + 1] = ns.Net.Report()
	lines[#lines + 1] = ns.Perf.Report()
	lines[#lines + 1] = L.JOURNAL_EVENTS
	local log = ns.db and ns.db.log or {}
	for i = math.max(1, #log - (limit or #log) + 1), #log do lines[#lines + 1] = log[i] end
	lines[#lines + 1] = L.JOURNAL_ERRORS
	for _, err in ipairs(ns.db and ns.db.errors or {}) do
		lines[#lines + 1] = err:match("^%[%d%d%-%d%d ") and err or (L.JOURNAL_OLD_ERROR .. err)
	end
	return table.concat(lines, "\n")
end

ns.On("LOGIN", function()
	D.Install()
	if D.Enabled() then ns.Log("v%s: %s", ns.VERSION, L.DEBUG_ON) end
end)
