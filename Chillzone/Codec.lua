-- Chillzone: формат сообщений. Чистые функции без API игры (покрыты tests/).
-- Очистка и нарезка чата, сборка кусков и поля отчёта портированы из Olympus Codec.lua.
--
-- Отчёт:  R1~guild~total~online~leader~leaderOn~leaderDays~leaderClass~leaderLevel~users
--            ~zones~classes~levels~ranks~officers~inact7~inact30~avg10~faction~st
--            ~veterans~version
--   zones    "m1453=20,tМёртвые копи=3" (m = uiMapID, t = текст зоны) — пусто у старых версий с выключенными зонами
--   classes  "WA=4,MA=2" (двухбуквенные коды классов)
--   levels   7 чисел: 1-9, 10-19, ..., 50-59, 60+
--   ranks    "Глава=1,Офицер=3,..." по порядку рангов
--   officers "имя:онлайн:дней:класс:уровень:ранг,..."
--   st       серверное время отчёта, base36
--   veterans связные, как officers (с 0.2)
--   version  версия аддона репортёра (с 0.9.0). Новые поля идут только в конец:
--            старые клиенты читают первые 21 поле и остальные не замечают.
-- Кусок:  C<id>:<i>:<n>:<piece>                (аддон-сообщение не длиннее 255 байт)
-- Привет: H1~<версия>~<флаги>                  (z — делится зонами, r — ретранслятор, n — нет сертификата)
-- Запрос: Q1~
-- Чат:    M1~tier~guild~id~class~text          (tier A|C|L, id 0-9999, class — 2 буквы)
-- Реле:   RP~fp · RY~Имя1,Имя2 · RR~guild~fp · RU~guild~преемник · RL~mode~inner
--         RM~mode~origin~inner · RG~mode~origin~inner     (fp — отпечаток сертификата)
--         RH~хэши — перед RP и RR: что из ответа реле у пингующего уже есть (после 0.16.0;
--         хэши TrustCatalog.Digest по шесть знаков, прежние версии RH молча отбрасывают)
-- Онлайн: OQ~guild~fp · OL~guild~fp~st~i~n~имя:класс:уровень[:1],...  (шёпотом напрямую, без реле; 1 — есть аддон)
-- Отчёт напрямую: RQ~guild~fp~st · RA~guild~<S1 с R1>  (шёпотом напрямую, без реле; st — base36 времени отчёта
--         у спрашивающего, 0 — нет; RA — отчёт гильдии ответившего, подписанный им самим; 0.13.1 и более ранние версии их не знают)
-- Группы: G1~mode~id~guild~class~level~kind~t.h.d~size~cap~min~every~title~note[~comp]   (после 0.13.1)
--           mode   G — собирают группу, P — игрок ищет группу, X — объявление снято
--                  (у X только G1~X~id~guild)
--           id     серверное время размещения: по нему заявка находит объявление
--           kind   D подземелья, R рейды, P PvP, Q задания, O прочее
--           t.h.d  G: сколько ещё нужно танков, лекарей и бойцов; P: кем может идти автор
--           size   сколько уже в группе (с записанными, после 0.15.1), cap — сколько всего
--                  мест, min — уровень от (0 — любой)
--           every  через сколько минут автор повторит объявление
--           title  и note — свободный текст автора без "~" и "|"
--           comp   только у G, после 0.17.1: кто уже в группе — CCRn через запятую, без имён: код
--                  класса (-- — неизвестен), роль T, H, D (- — не указана) и сколько таких; всего
--                  не больше 40. Больше GROUP_COMP байт — только роли, классы "--". Прежние
--                  версии поле не читают: их шаблон кончается примечанием.
--           ilvl   после 0.20.1, после состава (у P состав пустой): средний уровень надетых
--                  предметов автора, 0 или пусто — неизвестен; у G за ним imin — нужный уровень
--                  предметов, 0 или пусто — любой. Нули в конце не пишутся. Прежние версии поля
--                  не читают.
--         Подписывается и идёт как чат: S1 по GUILD своей гильдии и через реле (режим P).
--         Через реле — ещё и второй подписью в конверте строки чата (после 0.14.0):
--           M1~A~guild~G1~...   guild — та же, что внутри G1. Реле и репортёры 0.13.1 и
--                               старше пересылают его как строку чата и сами отбрасывают
--                               (третье поле не номер), а новые клиенты читают вложенное G1.
--         GQ~ по GUILD — вошедший просит объявления заново.
--         GA~id~fp~guild~class~level~t.h.d~note[~ilvl] (заявка; ilvl — средний уровень надетых
--         предметов, после 0.20.1, прежние версии его не читают) · GW~id (отзыв) · GR~id~A|I|D
--         (ответ: записан, приглашён, отказ; A — после 0.15.1) — шёпотом напрямую, без реле.
-- Расписание рейдов (Raids.lua, после 0.20.1):
--         G2~R~id~guild~class~level~start~size~cap~t.h.d~min~imin~title~note[~lock[~flags]] ·
--         G2~X~id~guild (рейд отменён)
--           id     серверное время, когда рейд запланирован: номер рейда у автора (их у него
--                  до трёх), по нему запись находит рейд
--           start  серверное время начала, десятичное
--           size   сколько уже в составе вместе с автором (принятые), cap — сколько всего мест
--           t.h.d  сколько ещё нужно танков, лекарей и бойцов; min и imin — уровень и уровень
--                  предметов от (0 — любой)
--           title  и note — свободный текст автора без "~" и "|"
--           lock   сохранение автора в этом рейде: инстанс:номер:убито:всего (номер инстанса и
--                  номер сохранения игры), пусто — сохранения нет. Номер игроку не показывается:
--                  по нему клиент видит, в этом ли рейде он сам сохранён.
--           flags  после 0.22.1: L — состав рейда видят принятые (GL). Нет флагов — нет и поля.
--                  Прежние версии его не читают.
--         Идёт, как карточка мастера, только в конверте строки чата M1~A~guild~G2~..., подписанном
--         как M1: S1 по GUILD своей гильдии и через реле (режим P). Реле, репортёры и чат 0.20.1 и
--         старше пересылают его и молча отбрасывают. Подписать рейд может только глава, офицер или
--         связной (роль в сертификате подписи).
--         GS~<S1 с конвертом G2> по GUILD — сохранённый рейд в ответ на GQ: его отдаёт репортёр,
--         пока автор не в игре. Подпись проверяется как у пакета автора.
--         GB~id~fp~guild~class~level~t.h.d~note[~ilvl] (запись в рейд заранее, поля — как у GA) ·
--         GC~id (выписаться) · GD~id~W|A|D|B|F[~role] (ответ автора: ждёт решения, принят ролью
--         role — t, h или d, отклонена, запись закрыта, мест нет) — шёпотом напрямую, без реле.
--         GL~id~hash (после 0.22.1: принятый просит состав рейда с флагом L; hash — состава, который у
--         него уже есть, 0 — нет) · GP~id~hash~i~n~Имя:класс:роль,... (страницы состава без автора;
--         0~0 и пусто — состав с этим hash не изменился) — шёпотом напрямую, без реле.
--         Автора нет в игре — запись ждёт у игрока следующего повтора рейда.
-- Осмотр (Inspect.lua, после 0.20.1; прежние версии их не знают): шёпотом напрямую, без реле.
--         EQ~fp                       просьба показать надетое; fp — отпечаток сертификата просящего
--         EL~class~level~ilvl~slot:item,...[~display~hide[~race~sex]]
--                                     ответ: класс и уровень ответившего, средний уровень надетых
--                                     предметов (0 — неизвестен) и надетое по ячейкам игры 1-19 по
--                                     возрастанию: номер ячейки и номер предмета, без чар и суффиксов;
--                                     display — номер облика тела (C_PlayerInfo.GetNativeDisplayID, 0 —
--                                     неизвестен); hide — H, если шлем скрыт, C — плащ (ShowingHelm,
--                                     ShowingCloak); race — номер расы игры (UnitRace), sex — пол (UnitSex:
--                                     2 — мужской, 3 — женский, 0 — неизвестен). По расе и облику зритель
--                                     рисует модель, нет обоих — модели нет.
--                                     Поля после предметов не мешают: их добавят следующие версии.
-- Мастера: W1~C~st~guild~class~level~profs~note · W1~X~st~guild (карточка снята)   (после 0.14.2)
--           st     серверное время последней правки карточки, десятичное
--           profs  id:skill:max:n:hash[:show[:specs]][,...] — не больше CRAFT_PROFS профессий:
--                  номер базовой профессии игры, навык и его предел, сколько рецептов в списке,
--                  хеш упакованного списка (4 знака base36, Codec.IdsHash) и витрина — номера
--                  рецептов этой профессии через точку, на всю карточку не больше CRAFT_SHOW
--                  (9; клиенты 0.16.0 и старше читают первые три); испорченная витрина
--                  отбрасывается, карточка остаётся. specs (после 0.18.2) — специализации
--                  профессии, номера заклинаний игры через точку, не больше CRAFT_SPECS; без
--                  витрины поле витрины пустое (hash::specs). Клиенты 0.15.0–0.18.2 читают
--                  витрину до второго ":" и specs не видят
--           note   свободный текст автора без "~" и "|", до CRAFT_NOTE байт
--         Идёт только в конверте строки чата M1~A~guild~W1~..., подписанном как M1: S1 по GUILD
--         своей гильдии и через реле (режим P). Реле, репортёры и чат 0.14.2 и старше поступают с
--         ним, как с конвертом G1: пересылают и молча отбрасывают.
--         WR~prof~fp~hash (запрос списка рецептов; hash — список у спрашивающего, 0 — нет) ·
--         WL~prof~hash~i~n~data (страница i из n упакованного списка; WL~prof~hash~0~0~ — хеш
--         совпал) — шёпотом напрямую, без реле и без подписи.
--         Список рецептов: номера по возрастанию, каждый — разность с предыдущим варинтом из
--         знаков 0-9A-Za-z-_ (5 бит на знак; знаки с номером 32 и выше — число продолжается).
-- Желания: V1~C~st~guild~class~level~items · V1~X~st~guild (список снят)   (после 0.16.0)
--           st     серверное время последней правки списка, десятичное
--           items  номера предметов, упакованные как список рецептов (Codec.PackIds), не больше
--                  WISH_ITEMS; что не уместилось в 255 байт, отбрасывается с конца по важности
--         Идёт только в конверте строки чата M1~A~guild~V1~..., как карточка мастера: S1 по GUILD
--         своей гильдии и через реле (режим P). Реле, репортёры и чат 0.16.0 и старше его
--         пересылают и молча отбрасывают.
-- Кадры (Transfer.lua, после 0.14.2; прежние версии их не знают): шёпотом напрямую, без реле.
--         TQ~1~id~K|I~guild~имя~другая~fp~st   просьба офицерам guild: K — исключить имя из неё,
--                                              I — пригласить в неё; другая — вторая гильдия
--                                              переноса или пусто; fp — отпечаток сертификата
--                                              просящего (0 — нет); st — base36 серверного времени
--         TA~1~id~R|D|N|O                      ответ просящему: получено, сделано (по ростеру),
--                                              отклонено, игрока нет в гильдии
--         TC~1~id                              просьба отозвана
local ADDON, ns = ...

local Codec = {}
ns.Codec = Codec

local floor, concat = math.floor, table.concat

Codec.CHUNK = 220
Codec.MAX_CHUNKS = 32 -- полный отчёт переписи с подписью и запасом; предел всё же есть
Codec.MAX_MSG = 250 -- длиннее — режется на куски
Codec.GUILD_CAP = 1000
local MAX_COUNT = 10000

local function clean(s)
	return (tostring(s or ""):gsub("[~=,:|%c]", ""))
end
Codec.Clean = clean

local function split(s, sep)
	local out, start = {}, 1
	while true do
		local i = s:find(sep, start, true)
		if not i then
			out[#out + 1] = s:sub(start)
			return out
		end
		out[#out + 1] = s:sub(start, i - 1)
		start = i + #sep
	end
end
Codec.Split = split

-- Название гильдии — до 24 символов (не байт).
local function LongGuild(guild)
	return #guild > 72 or select(2, guild:gsub("[^\128-\191]", "")) > 24
end
Codec.LongGuild = LongGuild

local function num(v)
	local n = tonumber(v)
	if not n or n ~= n then return nil end
	n = floor(n)
	if n < 0 then n = 0 elseif n > MAX_COUNT then n = MAX_COUNT end
	return n
end
Codec.Num = num

---------------------------------------------------------------------------
-- Классы: двухбуквенные коды на проводе
---------------------------------------------------------------------------
Codec.CLASS_CODE = {
	WARRIOR = "WA", PALADIN = "PA", HUNTER = "HU", ROGUE = "RO", PRIEST = "PR",
	SHAMAN = "SH", MAGE = "MA", WARLOCK = "WL", DRUID = "DR", DEATHKNIGHT = "DK",
}
Codec.CLASS_FILE = {}
for file, code in pairs(Codec.CLASS_CODE) do Codec.CLASS_FILE[code] = file end

local function classCode(file)
	return Codec.CLASS_CODE[file or ""] or ""
end
local function classFile(code)
	return Codec.CLASS_FILE[code or ""]
end

---------------------------------------------------------------------------
-- Поля отчёта
---------------------------------------------------------------------------

-- "key=count", самые большие первыми, не больше max.
local function encMap(t, max)
	local list = {}
	for k, v in pairs(t or {}) do
		local key = clean(k)
		if key ~= "" and v and v > 0 then list[#list + 1] = { key, floor(v) } end
	end
	table.sort(list, function(a, b)
		if a[2] ~= b[2] then return a[2] > b[2] end
		return a[1] < b[1]
	end)
	local parts = {}
	for i = 1, math.min(#list, max or 60) do parts[i] = list[i][1] .. "=" .. list[i][2] end
	return concat(parts, ",")
end

local function decMap(s, maxEntries)
	local t, n = {}, 0
	for k, v in (s or ""):gmatch("([^,=]+)=(%d+)") do
		n = n + 1
		if n > maxEntries then break end
		t[k:sub(1, 48)] = num(v)
	end
	return t
end

-- Упорядоченный список "name=count" (ранги в своём порядке).
local function encList(list, max)
	local parts = {}
	for i = 1, math.min(#(list or {}), max) do
		local e = list[i]
		parts[#parts + 1] = clean(e.name) .. "=" .. floor(e.count or 0)
	end
	return concat(parts, ",")
end

local function decList(s, max)
	local out = {}
	for k, v in (s or ""):gmatch("([^,=]+)=(%d+)") do
		if #out >= max then break end
		out[#out + 1] = { name = k:sub(1, 48), count = num(v) or 0 }
	end
	return out
end

-- Офицер: "имя:онлайн:дней:класс:уровень:ранг".
local function encPerson(o)
	return ("%s:%d:%d:%s:%d:%d"):format(clean(o.name), o.online and 1 or 0, floor(o.days or 0),
		classCode(o.class), floor(o.level or 0), floor(o.rank or 1))
end

local function decPerson(entry)
	local p = split(entry, ":")
	if not p[1] or p[1] == "" or not p[2] then return nil end
	return {
		name = p[1]:sub(1, 48),
		online = p[2] == "1",
		days = num(p[3]) or 0,
		class = classFile(p[4]),
		level = num(p[5]),
		rank = num(p[6]) or 1,
	}
end

Codec.MAX_OFFICERS = 30
Codec.MAX_VETERANS = 30
Codec.MAX_RANKS = 10
Codec.MAX_ZONES = 60

local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
function Codec.Base36(n)
	n = floor(tonumber(n) or -1)
	if n < 0 then return nil end
	local out = ""
	repeat
		local d = n % 36
		out = B36:sub(d + 1, d + 1) .. out
		n = floor(n / 36)
	until n == 0
	return out
end
local function unBase36(s)
	if type(s) ~= "string" or #s > 8 or not s:find("^[0-9a-z]+$") then return nil end
	return tonumber(s, 36)
end
Codec.UnBase36 = unBase36

function Codec.EncodeReport(r)
	local levels = {}
	for i = 1, 7 do levels[i] = floor((r.levels and r.levels[i]) or 0) end
	local officers = {}
	for i = 1, math.min(#(r.officers or {}), Codec.MAX_OFFICERS) do officers[i] = encPerson(r.officers[i]) end
	local veterans = {}
	for i = 1, math.min(#(r.veterans or {}), Codec.MAX_VETERANS) do veterans[i] = encPerson(r.veterans[i]) end
	local classes = {}
	for file, n in pairs(r.classes or {}) do
		local code = classCode(file)
		if code ~= "" then classes[code] = (classes[code] or 0) + n end
	end
	return concat({
		"R1",
		clean(r.guild),
		floor(r.total or 0),
		floor(r.online or 0),
		clean(r.leader or ""),
		r.leaderOnline and 1 or 0,
		floor(r.leaderDays or 0),
		classCode(r.leaderClass),
		floor(r.leaderLevel or 0),
		floor(r.users or 0),
		encMap(r.zones, Codec.MAX_ZONES),
		encMap(classes, 12),
		concat(levels, ","),
		encList(r.ranks, Codec.MAX_RANKS),
		concat(officers, ","),
		floor(r.inactive7 or 0),
		floor(r.inactive30 or 0),
		floor((r.avgLevel or 0) * 10 + 0.5),
		r.faction == "Horde" and "H" or "A",
		Codec.Base36(r.st) or "",
		concat(veterans, ","), -- с 0.2: связные (звание Config.RELAY_RANK)
		clean(r.version):sub(1, 16), -- с 0.9.0: версия аддона репортёра (Update.lua)
	}, "~")
end

function Codec.DecodeReport(s)
	if type(s) ~= "string" or #s > Codec.CHUNK * Codec.MAX_CHUNKS then return nil end
	local f = split(s, "~")
	if f[1] ~= "R1" or #f < 20 then return nil end
	local guild = f[2]
	if guild == "" or LongGuild(guild) or guild:find("[|%c]") then return nil end
	local total, online = num(f[3]), num(f[4])
	if not total or not online or total > Codec.GUILD_CAP then return nil end
	online = math.min(online, total)
	local zones, classes = decMap(f[11], 120), decMap(f[12], 20)
	local cls = {}
	for code, n in pairs(classes) do
		local file = classFile(code)
		if file then cls[file] = n end
	end
	local levels = {}
	local lv = split(f[13], ",")
	for i = 1, 7 do levels[i] = num(lv[i]) or 0 end
	-- Каждая разбивка считает онлайн-участников не больше одного раза.
	for _, counts in ipairs({ zones, cls, levels }) do
		local sum = 0
		for _, count in pairs(counts) do sum = sum + count end
		if sum > online then return nil end
	end
	local function people(field, max)
		local out = {}
		for entry in (field or ""):gmatch("[^,]+") do
			if #out >= max then break end
			local o = decPerson(entry)
			if o then out[#out + 1] = o end
		end
		return out
	end
	local officers = people(f[15], Codec.MAX_OFFICERS)
	local veterans = people(f[21], Codec.MAX_VETERANS)
	return {
		guild = guild,
		total = total,
		online = online,
		leader = f[5] ~= "" and f[5]:sub(1, 48) or nil,
		leaderOnline = f[6] == "1",
		leaderDays = num(f[7]) or 0,
		leaderClass = classFile(f[8]),
		leaderLevel = num(f[9]),
		users = math.min(num(f[10]) or 0, total),
		zones = zones,
		classes = cls,
		levels = levels,
		ranks = decList(f[14], Codec.MAX_RANKS),
		officers = officers,
		veterans = veterans,
		inactive7 = math.min(num(f[16]) or 0, total),
		inactive30 = math.min(num(f[17]) or 0, total),
		avgLevel = (num(f[18]) or 0) / 10,
		faction = f[19] == "H" and "Horde" or "Alliance",
		st = unBase36(f[20]),
		version = f[22] and f[22] ~= "" and f[22]:sub(1, 16) or nil,
	}
end

-- Копия отчёта для отправки; sharesZones = false — без зон. Новые клиенты зонами делятся всегда,
-- без зон отчёт шлют только старые версии с выключенной настройкой.
function Codec.Shareable(r, sharesZones)
	local out = {}
	for k, v in pairs(r) do out[k] = v end
	if not sharesZones then out.zones = {} end
	return out
end

---------------------------------------------------------------------------
-- Привет и запрос
---------------------------------------------------------------------------
function Codec.EncodeHello(version, sharesZones, isRelay, unready)
	return ("H1~%s~%s%s%s"):format(clean(version), sharesZones and "z" or "", isRelay and "r" or "",
		unready and "n" or "")
end

function Codec.DecodeHello(s)
	if type(s) ~= "string" then return nil end
	local version, flags = s:match("^H1~([^~]*)~?([%a]*)")
	if not version then return nil end
	return {
		version = version:sub(1, 16),
		zones = flags:find("z", 1, true) ~= nil,
		relay = flags:find("r", 1, true) ~= nil,
		unready = flags:find("n", 1, true) ~= nil,
	}
end

---------------------------------------------------------------------------
-- Конверты реле
---------------------------------------------------------------------------
Codec.RELAY_MODES = { L = true, P = true } -- L: новый заменяет старый того же автора; P: каждое
Codec.INNER = { R1 = true, M1 = true, S1 = true, G1 = true }

function Codec.InnerType(inner)
	local t = type(inner) == "string" and inner:sub(1, 2)
	return (t and Codec.INNER[t]) and t or nil
end

function Codec.EncodeRelayList(names)
	local out = {}
	for _, n in ipairs(names or {}) do
		local c = clean(n)
		if c ~= "" then out[#out + 1] = c end
	end
	return "RY~" .. concat(out, ",")
end

function Codec.DecodeRelayList(s, max)
	local body = type(s) == "string" and s:match("^RY~(.*)$")
	if not body then return nil end
	local out = {}
	for n in body:gmatch("[^,]+") do
		if #out >= (max or 8) then break end
		if #n <= 48 and not n:find("[|%c]") then out[#out + 1] = n end
	end
	return out
end

-- RL~mode~inner (автор либо доверенное реле главной гильдии → реле).
function Codec.EncodeRL(mode, inner)
	return "RL~" .. mode .. "~" .. inner
end

-- RM/RG~mode~origin~inner (реле → репортёр, репортёр → гильдия).
function Codec.EncodeRM(kind, mode, origin, inner)
	return kind .. "~" .. mode .. "~" .. clean(origin) .. "~" .. inner
end

-- Разбор любого конверта: kind, mode, origin (nil у RL), inner.
function Codec.DecodeRelay(s)
	if type(s) ~= "string" then return nil end
	local kind = s:sub(1, 2)
	local mode, rest
	if kind == "RL" then
		mode, rest = s:match("^RL~(%u)~(.+)$")
		if not mode or not Codec.RELAY_MODES[mode] or not Codec.InnerType(rest) then return nil end
		return kind, mode, nil, rest
	elseif kind == "RM" or kind == "RG" then
		local origin, inner
		mode, origin, inner = s:match("^R[MG]~(%u)~([^~]+)~(.+)$")
		if not mode or not Codec.RELAY_MODES[mode] or #origin > 64 or origin:find("[|%c]") or not Codec.InnerType(inner) then return nil end
		return kind, mode, origin, inner
	end
	return nil
end

---------------------------------------------------------------------------
-- Поимённый онлайн гильдии (Online.lua). Страница — не больше четырёх кусков: большой
-- список не занимает очередь отправителя целиком, а потеря куска стоит одной страницы.
---------------------------------------------------------------------------
Codec.ONLINE_PAGE = Codec.CHUNK * 4
Codec.ONLINE_MAX_PAGES = 64
Codec.ONLINE_MAX_PER_PAGE = 60

function Codec.EncodeOnlineQuery(guild, fp)
	return "OQ~" .. clean(guild) .. "~" .. fp
end

-- guild, fp или nil.
function Codec.DecodeOnlineQuery(s)
	if type(s) ~= "string" then return nil end
	local guild, fp = s:match("^OQ~([^~]+)~([%w_-]+)$")
	if not guild or LongGuild(guild) then return nil end
	return guild, fp
end

---------------------------------------------------------------------------
-- Прямой запрос отчёта переписи (Pull.lua): чей отчёт, мой отпечаток и время отчёта, который у
-- меня уже есть. Ответ — подписанный пакет целиком, его проверяет Security.Open.
---------------------------------------------------------------------------
function Codec.EncodePullQuery(guild, fp, st)
	return "RQ~" .. clean(guild) .. "~" .. fp .. "~" .. (Codec.Base36(st) or "0")
end

-- guild, fp, st или nil.
function Codec.DecodePullQuery(s)
	if type(s) ~= "string" then return nil end
	local guild, fp, stamp = s:match("^RQ~([^~]+)~([%w_-]+)~([0-9a-z]+)$")
	local st = unBase36(stamp)
	if not guild or LongGuild(guild) or not st then return nil end
	return guild, fp, st
end

function Codec.EncodePullAnswer(guild, wire)
	return "RA~" .. clean(guild) .. "~" .. wire
end

-- guild, wire или nil. Внутри — только подписанный отчёт.
function Codec.DecodePullAnswer(s)
	if type(s) ~= "string" then return nil end
	local guild, wire = s:match("^RA~([^~]+)~(S1~.+)$")
	if not guild or LongGuild(guild) or not wire:find("^S1~[%w_-]+~%d+~%d+~[%w_-]+~R1~") then return nil end
	return guild, wire
end

---------------------------------------------------------------------------
-- Кадры (Transfer.lua): просьба офицерам гильдии исключить или пригласить игрока, ответ и отзыв.
-- Имя и гильдии — слова просящего; права получатель проверяет по сертификату и своему ростеру.
---------------------------------------------------------------------------
Codec.TRANSFER_ID = 24 -- длина номера просьбы

-- q: { id, kind = "K"|"I", guild, name, other, fp, st }.
function Codec.EncodeTransfer(q)
	return ("TQ~1~%s~%s~%s~%s~%s~%s~%s"):format(q.id, q.kind, clean(q.guild), clean(q.name), clean(q.other or ""),
		q.fp or "0", Codec.Base36(q.st) or "0")
end

-- Таблица как у EncodeTransfer (other без второй гильдии — nil) или nil.
function Codec.DecodeTransfer(s)
	if type(s) ~= "string" or #s > 400 then return nil end
	local id, kind, guild, name, other, fp, stamp = s:match(
		"^TQ~1~([0-9a-z.]+)~([KI])~([^~]+)~([^~]+)~([^~]*)~([%w_-]+)~([0-9a-z]+)$")
	local st = unBase36(stamp)
	if not id or #id > Codec.TRANSFER_ID or not st or LongGuild(guild) or (other ~= "" and LongGuild(other))
		or #name > 64 or #fp > 24 then return nil end
	return { id = id, kind = kind, guild = guild, name = name, other = other ~= "" and other or nil, fp = fp, st = st }
end

function Codec.EncodeTransferAnswer(id, state)
	return "TA~1~" .. id .. "~" .. state
end

-- id, state или nil.
function Codec.DecodeTransferAnswer(s)
	if type(s) ~= "string" then return nil end
	local id, state = s:match("^TA~1~([0-9a-z.]+)~([RDNO])$")
	if not id or #id > Codec.TRANSFER_ID then return nil end
	return id, state
end

function Codec.EncodeTransferCancel(id)
	return "TC~1~" .. id
end

function Codec.DecodeTransferCancel(s)
	if type(s) ~= "string" then return nil end
	local id = s:match("^TC~1~([0-9a-z.]+)$")
	return id and #id <= Codec.TRANSFER_ID and id or nil
end

-- people: { name, class, level, addon }. Без зон: другим гильдиям уходят только их числа.
function Codec.EncodeOnlinePages(guild, fp, st, people)
	local head = ("OL~%s~%s~%s~"):format(clean(guild), fp, Codec.Base36(st) or "0")
	-- Запас на самые длинные номера: сколько страниц выйдет, пока неизвестно.
	local room = Codec.ONLINE_PAGE - #head - #("99~99~")
	local bodies, current, size = {}, {}, 0
	for _, p in ipairs(people or {}) do
		local name = clean(p.name)
		if name ~= "" then
			local entry = ("%s:%s:%d"):format(name, classCode(p.class), floor(p.level or 0))
			if p.addon then entry = entry .. ":1" end
			if #current > 0 and (size + #entry + 1 > room or #current >= Codec.ONLINE_MAX_PER_PAGE) then
				bodies[#bodies + 1], current, size = concat(current, ","), {}, 0
			end
			current[#current + 1], size = entry, size + #entry + 1
		end
	end
	bodies[#bodies + 1] = concat(current, ",")
	local n, out = math.min(#bodies, Codec.ONLINE_MAX_PAGES), {}
	for i = 1, n do out[i] = head .. i .. "~" .. n .. "~" .. bodies[i] end
	return out
end

-- { guild, fp, st, i, n, people = { { name, class, level, addon } } } или nil. Отметка после
-- уровня: 1 — аддон есть, незнакомые значения не отбрасывают страницу.
function Codec.DecodeOnlinePage(s)
	if type(s) ~= "string" or #s > Codec.ONLINE_PAGE then return nil end
	local guild, fp, stamp, i, n, body = s:match("^OL~([^~]+)~([%w_-]+)~([0-9a-z]+)~(%d%d?)~(%d%d?)~([^~]*)$")
	if not guild or LongGuild(guild) then return nil end
	local st = unBase36(stamp)
	i, n = tonumber(i), tonumber(n)
	if not st or i < 1 or i > n or n > Codec.ONLINE_MAX_PAGES then return nil end
	local out = {}
	for entry in body:gmatch("[^,]+") do
		local name, code, level, flag = entry:match("^([^:]+):(%u*):(%d+):?(%w*)$")
		if not name or #name > 48 or #out >= Codec.ONLINE_MAX_PER_PAGE then return nil end
		out[#out + 1] = { name = name, class = classFile(code), level = num(level), addon = flag == "1" or nil }
	end
	return { guild = guild, fp = fp, st = st, i = i, n = n, people = out }
end

---------------------------------------------------------------------------
-- Поиск групп (Groups.lua). Название и примечание — свободный текст автора: списка мест
-- в аддоне нет, поэтому поле ничего не проверяет, кроме длины и запрещённых знаков.
---------------------------------------------------------------------------
Codec.GROUP_KINDS = { D = true, R = true, P = true, Q = true, O = true }
Codec.GROUP_TITLE = 64 -- байт: 32 буквы кириллицы
Codec.GROUP_NOTE = 100
Codec.GROUP_APPLY_NOTE = 80
Codec.GROUP_CAP = 40 -- мест в рейде
Codec.GROUP_EVERY_MAX = 60
Codec.GROUP_COMP = 60 -- байт на состав с классами; длиннее — только роли, остальное отдаётся примечанию
Codec.GROUP_ILVL = 999 -- средний уровень предметов: больше не бывает
local GROUP_TIME_MAX = 4102444800 -- 2100 год: серверное время размещения

local function IsTail(b)
	return b ~= nil and b >= 128 and b < 192
end

-- Свободный текст объявления: без "|", "~" и управляющих байтов, пробелы схлопнуты,
-- не длиннее max байт и не полбуквы. Идемпотентно.
function Codec.GroupText(s, max)
	s = tostring(s or ""):gsub("[|~%c]", " "):gsub("%s%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
	max = max or Codec.GROUP_TITLE
	if #s > max then
		local n = math.max(0, max)
		while n > 0 and IsTail(s:byte(n + 1)) do n = n - 1 end
		s = s:sub(1, n):gsub("%s+$", "")
	end
	return s
end

local function bounded(v, lo, hi)
	local n = floor(tonumber(v) or lo)
	if n ~= n or n < lo then return lo end
	if n > hi then return hi end
	return n
end

local function encRoles(r)
	r = r or {}
	return ("%d.%d.%d"):format(bounded(r.t, 0, Codec.GROUP_CAP), bounded(r.h, 0, Codec.GROUP_CAP), bounded(r.d, 0, Codec.GROUP_CAP))
end

local function decRoles(t, h, d)
	return { t = bounded(t, 0, Codec.GROUP_CAP), h = bounded(h, 0, Codec.GROUP_CAP), d = bounded(d, 0, Codec.GROUP_CAP) }
end

local function groupId(v)
	local n = type(v) == "string" and #v <= 10 and v:find("^%d+$") and tonumber(v) or nil
	return (n and n >= 1 and n <= GROUP_TIME_MAX) and n or nil
end

-- Состав группы: роли на проводе и порядок записей — танки, лекари, бойцы, без роли.
local COMP_ROLE = { t = "T", h = "H", d = "D" }
local COMP_ROLE_OF = { T = "t", H = "h", D = "d" }
local COMP_RANK = { T = 1, H = 2, D = 3, ["-"] = 4 }

-- Состав { { class, role, count } } (count по умолчанию 1: можно по записи на человека) — строкой
-- "WAT1,PRH1,MAD2" в постоянном порядке: роль, затем класс. Одинаковые класс и роль складываются,
-- всего не больше GROUP_CAP. coarse — без классов, только роли. "" — никого.
function Codec.EncodeComp(list, coarse)
	local by, keys, total = {}, {}, 0
	for _, m in ipairs(type(list) == "table" and list or {}) do
		local n = math.min(bounded(m.count or 1, 0, Codec.GROUP_CAP), Codec.GROUP_CAP - total)
		if n > 0 then
			local class = not coarse and classCode(m.class) or ""
			local key = (class ~= "" and class or "--") .. (COMP_ROLE[m.role] or "-")
			if not by[key] then
				by[key] = 0
				keys[#keys + 1] = key
			end
			by[key], total = by[key] + n, total + n
		end
	end
	table.sort(keys, function(a, b)
		local ra, rb = COMP_RANK[a:sub(3, 3)], COMP_RANK[b:sub(3, 3)]
		if ra ~= rb then return ra < rb end
		return a < b
	end)
	for i, key in ipairs(keys) do keys[i] = key .. by[key] end
	return table.concat(keys, ",")
end

-- Состав для G1: с классами, если умещается в GROUP_COMP байт, иначе только роли.
function Codec.GroupComp(list)
	local s = Codec.EncodeComp(list)
	if #s > Codec.GROUP_COMP then s = Codec.EncodeComp(list, true) end
	return s
end

-- Состав из строки EncodeComp: { { class, role, count } } (class и role — nil, если неизвестны) и
-- сколько всего. nil — пусто или испорчено: повтор пары, неверная запись, больше GROUP_CAP.
function Codec.DecodeComp(s)
	if type(s) ~= "string" or s == "" or #s > 255 then return nil end
	local out, seen, total = {}, {}, 0
	for entry in (s .. ","):gmatch("([^,]*),") do
		local class, role, n = entry:match("^(%u%u)([THD%-])(%d%d?)$")
		if not class then class, role, n = entry:match("^(%-%-)([THD%-])(%d%d?)$") end
		n = tonumber(n)
		if not class or not n or n < 1 or seen[class .. role] then return nil end
		seen[class .. role] = true
		total = total + n
		if total > Codec.GROUP_CAP then return nil end
		out[#out + 1] = { class = classFile(class), role = COMP_ROLE_OF[role], count = n }
	end
	return out, total
end

-- Уровень предметов на проводе: 0 — неизвестен или не нужен.
local function ilvlOf(v)
	return bounded(v, 0, Codec.GROUP_ILVL)
end

-- l: { mode, id, guild, class, level, kind, roles = { t, h, d }, size, cap, min, every, title, note,
-- comp, ilvl, minIlvl }. nil — нет номера, гильдии или (у группы) названия. comp — состав, как у
-- EncodeComp, только у группы; длиннее GROUP_COMP байт он уходит без классов. ilvl — средний уровень
-- предметов автора, minIlvl — нужный уровень предметов (только у группы). Примечание укорачивается,
-- чтобы всё сообщение уместилось в 255 байт.
function Codec.EncodeGroup(l)
	local guild = clean(l.guild)
	local id = groupId(tostring(floor(tonumber(l.id) or 0)))
	if not id or guild == "" or LongGuild(guild) then return nil end
	if l.mode == "X" then return ("G1~X~%d~%s"):format(id, guild) end
	if l.mode ~= "G" and l.mode ~= "P" then return nil end
	local title = Codec.GroupText(l.title, Codec.GROUP_TITLE)
	if title == "" and l.mode == "G" then return nil end
	local head = ("G1~%s~%d~%s~%s~%d~%s~%s~%d~%d~%d~%d~"):format(l.mode, id, guild, classCode(l.class),
		bounded(l.level, 0, 255), Codec.GROUP_KINDS[l.kind] and l.kind or "O", encRoles(l.roles),
		bounded(l.size, 1, Codec.GROUP_CAP), bounded(l.cap, 0, Codec.GROUP_CAP), bounded(l.min, 0, 255),
		bounded(l.every, 1, Codec.GROUP_EVERY_MAX))
	-- Хвост после примечания: состав, уровень предметов автора и нужный; пустые поля в конце не пишутся.
	local ilvl, minIlvl = ilvlOf(l.ilvl), l.mode == "G" and ilvlOf(l.minIlvl) or 0
	local fields = { l.mode == "G" and Codec.GroupComp(l.comp) or "", ilvl > 0 and tostring(ilvl) or "",
		minIlvl > 0 and tostring(minIlvl) or "" }
	while #fields > 0 and fields[#fields] == "" do fields[#fields] = nil end
	local tail = #fields > 0 and ("~" .. table.concat(fields, "~")) or ""
	local note = Codec.GroupText(l.note, math.min(Codec.GROUP_NOTE, 255 - #head - #title - 1 - #tail))
	return head .. title .. "~" .. note .. tail
end

-- Таблица как у EncodeGroup или nil. Незнакомый вид места читается как «прочее», поля после
-- уровня предметов не мешают: их добавят следующие версии. Испорченный состав отбрасывается,
-- объявление остаётся; без состава comp нет. ilvl и minIlvl есть, только если больше нуля.
function Codec.DecodeGroup(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local mode, rawId, rest = s:match("^G1~([GPX])~(%d+)~(.+)$")
	local id = groupId(rawId)
	if not id then return nil end
	if mode == "X" then
		local guild = rest:match("^([^~|]+)")
		if not guild or LongGuild(guild) then return nil end
		return { mode = "X", id = id, guild = guild }
	end
	local guild, class, level, kind, t, h, d, size, cap, min, every, title, note, after = rest:match(
		"^([^~|]+)~(%u?%u?)~(%d%d?%d?)~(%u)~(%d%d?)%.(%d%d?)%.(%d%d?)~(%d%d?)~(%d%d?)~(%d%d?%d?)~(%d%d?)~([^~]*)~([^~]*)()")
	if not guild or LongGuild(guild) then return nil end
	title = Codec.GroupText(title, Codec.GROUP_TITLE)
	if title == "" and mode == "G" then return nil end
	-- Хвост: состав, уровень предметов автора, нужный уровень предметов. Испорченное число — как пусто.
	local comp, rawIlvl, rawMin = rest:match("^~([^~]*)~?([^~]*)~?([^~]*)", after)
	local ilvl = rawIlvl and rawIlvl:find("^%d%d?%d?$") and tonumber(rawIlvl) or 0
	local minIlvl = mode == "G" and rawMin and rawMin:find("^%d%d?%d?$") and tonumber(rawMin) or 0
	return {
		mode = mode, id = id, guild = guild, class = classFile(class), level = bounded(level, 0, 255),
		kind = Codec.GROUP_KINDS[kind] and kind or "O", roles = decRoles(t, h, d),
		size = bounded(size, 1, Codec.GROUP_CAP), cap = bounded(cap, 0, Codec.GROUP_CAP),
		min = bounded(min, 0, 255), every = bounded(every, 1, Codec.GROUP_EVERY_MAX),
		title = title, note = Codec.GroupText(note, Codec.GROUP_NOTE),
		comp = mode == "G" and Codec.DecodeComp(comp) or nil,
		ilvl = ilvl > 0 and ilvl or nil, minIlvl = minIlvl > 0 and minIlvl or nil,
	}
end

-- Объявление в конверте строки чата: M1~A~guild~<G1 целиком>. Реле и репортёры 0.13.1 и старше
-- пересылают подписанное M1, а G1 отбрасывают. Третье поле — не номер строки, поэтому их чат
-- (DecodeChat) такой пакет молча пропускает. Гильдия конверта равна гильдии объявления.
function Codec.WrapGroup(msg)
	local guild = type(msg) == "string" and #msg <= 255 and msg:match("^G1~[GPX]~%d+~([^~|]+)")
	if not guild then return nil end
	return "M1~A~" .. guild .. "~" .. msg
end

-- Вложенное G1 и гильдия или nil: это не конверт объявления.
function Codec.UnwrapGroup(s)
	local guild, msg = (type(s) == "string" and s or ""):match("^M1~A~([^~|]+)~(G1~.+)$")
	if not guild or #msg > 255 or msg:match("^G1~[GPX]~%d+~([^~|]+)") ~= guild then return nil end
	return msg, guild
end

-- Заявка в группу: шёпотом автору объявления. fp — отпечаток сертификата просящего, ilvl —
-- средний уровень его надетых предметов (0 — неизвестен, поле не пишется).
function Codec.EncodeGroupApply(id, fp, guild, class, level, roles, note, ilvl)
	ilvl = ilvlOf(ilvl)
	return ("GA~%d~%s~%s~%s~%d~%s~"):format(id, fp, clean(guild), classCode(class), bounded(level, 0, 255), encRoles(roles))
		.. Codec.GroupText(note, Codec.GROUP_APPLY_NOTE) .. (ilvl > 0 and ("~" .. ilvl) or "")
end

function Codec.DecodeGroupApply(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local rawId, fp, guild, class, level, t, h, d, note, after = s:match(
		"^GA~(%d+)~([%w_-]+)~([^~|]+)~(%u?%u?)~(%d%d?%d?)~(%d%d?)%.(%d%d?)%.(%d%d?)~([^~]*)()")
	local id = groupId(rawId)
	if not id or LongGuild(guild) then return nil end
	local raw = s:match("^~([^~]*)", after)
	local ilvl = raw and raw:find("^%d%d?%d?$") and tonumber(raw) or 0
	return {
		id = id, fp = fp, guild = guild, class = classFile(class), level = bounded(level, 0, 255),
		roles = decRoles(t, h, d), note = Codec.GroupText(note, Codec.GROUP_APPLY_NOTE),
		ilvl = ilvl > 0 and ilvl or nil,
	}
end

function Codec.EncodeGroupWithdraw(id)
	return ("GW~%d"):format(id)
end

function Codec.DecodeGroupWithdraw(s)
	return groupId(type(s) == "string" and s:match("^GW~(%d+)"))
end

-- Ответ автора объявления: A — записан (место за ним, группа игры пока не собирается),
-- I — приглашён, D — отказ. Клиенты 0.15.1 и старше читают только I и D, A молча пропускают.
function Codec.EncodeGroupReply(id, answer)
	return ("GR~%d~%s"):format(id, answer)
end

function Codec.DecodeGroupReply(s)
	local rawId, answer = (type(s) == "string" and s or ""):match("^GR~(%d+)~([AID])")
	local id = groupId(rawId)
	if not id then return nil end
	return id, answer
end

---------------------------------------------------------------------------
-- Осмотр снаряжения (Inspect.lua): просьба EQ и ответ EL. Только номера предметов: ссылка
-- предмета на Forever приходит без кодов, чар и суффиксов у игры не узнать.
---------------------------------------------------------------------------
Codec.GEAR_SLOTS = 19 -- ячейки снаряжения игры: 1 — голова, ..., 18 — дальний бой, 19 — гербовая накидка
Codec.GEAR_ITEM_MAX = 9999999

function Codec.EncodeGearQuery(fp)
	return "EQ~" .. fp
end

-- fp или nil.
function Codec.DecodeGearQuery(s)
	return type(s) == "string" and s:match("^EQ~([%w_-]+)$") or nil
end

Codec.GEAR_DISPLAY_MAX = 9999999 -- номер облика тела: до семи цифр
Codec.GEAR_RACE_MAX = 99 -- номер расы игры: до двух цифр

-- g: { class, level, ilvl, items = { [ячейка] = номер предмета }, display, hideHelm, hideCloak, race, sex }.
-- Пустые и неверные ячейки не пишутся. Все 19 ячеек с семизначными номерами, облик и раса — 238 байт.
function Codec.EncodeGear(g)
	local items = {}
	for slot = 1, Codec.GEAR_SLOTS do
		local item = g.items and tonumber(g.items[slot])
		if item and item >= 1 and item <= Codec.GEAR_ITEM_MAX and item == floor(item) then
			items[#items + 1] = slot .. ":" .. item
		end
	end
	local display, race = tonumber(g.display), tonumber(g.race)
	if not (display and display >= 1 and display <= Codec.GEAR_DISPLAY_MAX and display == floor(display)) then display = nil end
	if not (race and race >= 1 and race <= Codec.GEAR_RACE_MAX and race == floor(race)) then race = nil end
	local tail = ""
	if display or race then
		tail = ("~%d~%s%s"):format(display or 0, g.hideHelm and "H" or "", g.hideCloak and "C" or "")
	end
	if race then tail = tail .. ("~%d~%d"):format(race, (g.sex == 2 or g.sex == 3) and g.sex or 0) end
	return ("EL~%s~%d~%d~%s"):format(classCode(g.class), bounded(g.level, 0, 255), ilvlOf(g.ilvl), concat(items, ",")) .. tail
end

-- { class, level, ilvl, items = { [ячейка] = номер }, display, hideHelm, hideCloak, race, sex } или nil;
-- ilvl, display, race и sex нет, если они неизвестны. Испорченная запись, повтор ячейки или ячейка вне 1-19 отбрасывают
-- весь ответ.
function Codec.DecodeGear(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local class, level, ilvl, body, after = s:match("^EL~(%u?%u?)~(%d%d?%d?)~(%d%d?%d?)~([^~]*)()")
	if not class then return nil end
	local items = {}
	for entry in body:gmatch("[^,]+") do
		local slot, item = entry:match("^(%d%d?):(%d%d?%d?%d?%d?%d?%d?)$")
		slot, item = tonumber(slot), tonumber(item)
		if not slot or slot < 1 or slot > Codec.GEAR_SLOTS or items[slot] or item < 1 then return nil end
		items[slot] = item
	end
	ilvl = tonumber(ilvl)
	local display, hide, rest = s:match("^~(%d%d?%d?%d?%d?%d?%d?)~([HC]*)()", after)
	local race, sex
	if display then race, sex = s:match("^~(%d%d?)~([023])", rest) end
	display, race, sex = tonumber(display), tonumber(race), tonumber(sex)
	if not display or display < 1 then display = nil end
	if not race or race < 1 then race, sex = nil, nil end
	hide = hide or ""
	return {
		class = classFile(class), level = bounded(level, 0, 255), ilvl = ilvl > 0 and ilvl or nil, items = items,
		display = display, hideHelm = hide:find("H", 1, true) and true or nil,
		hideCloak = hide:find("C", 1, true) and true or nil, race = race, sex = sex ~= 0 and sex or nil,
	}
end

---------------------------------------------------------------------------
-- Расписание рейдов (Raids.lua): рейд G2 в конверте строки чата и сохранённый рейд GS.
---------------------------------------------------------------------------
Codec.RAID_LOCK_MAX = 999999999999 -- номер сохранения игры: до двенадцати цифр

local function lockNum(v, max)
	local n = type(v) == "string" and v:find("^%d+$") and #v <= 12 and tonumber(v) or nil
	return n and n <= max and n or nil
end

-- Сохранение: { instance, id, progress, total } строкой "инстанс:номер:убито:всего" или "".
function Codec.EncodeRaidLock(lock)
	if type(lock) ~= "table" then return "" end
	local id = tonumber(lock.id)
	if not id or id < 1 or id > Codec.RAID_LOCK_MAX or id ~= floor(id) then return "" end
	return ("%d:%.0f:%d:%d"):format(bounded(lock.instance, 0, 9999999), id, bounded(lock.progress, 0, 99),
		bounded(lock.total, 0, 99))
end

function Codec.DecodeRaidLock(s)
	local instance, id, progress, total = (type(s) == "string" and s or ""):match("^(%d+):(%d+):(%d+):(%d+)$")
	id = lockNum(id, Codec.RAID_LOCK_MAX)
	if not id or id < 1 then return nil end
	return { instance = lockNum(instance, 9999999) or 0, id = id, progress = bounded(progress, 0, 99), total = bounded(total, 0, 99) }
end

-- r: { mode, id, guild, class, level, start, size, cap, roles = { t, h, d }, min, minIlvl, title, note,
-- lock, open }. open — состав видят принятые. nil — нет номера, начала, гильдии или (у рейда) названия. Примечание укорачивается, чтобы
-- всё уместилось в 255 байт.
function Codec.EncodeRaid(r)
	local guild = clean(r.guild)
	local id = groupId(tostring(floor(tonumber(r.id) or 0)))
	if not id or guild == "" or LongGuild(guild) then return nil end
	if r.mode == "X" then return ("G2~X~%d~%s"):format(id, guild) end
	if r.mode ~= "R" then return nil end
	local start = groupId(tostring(floor(tonumber(r.start) or 0)))
	local title = Codec.GroupText(r.title, Codec.GROUP_TITLE)
	if not start or title == "" then return nil end
	local head = ("G2~R~%d~%s~%s~%d~%d~%d~%d~%s~%d~%d~"):format(id, guild, classCode(r.class), bounded(r.level, 0, 255),
		start, bounded(r.size, 1, Codec.GROUP_CAP), bounded(r.cap, 2, Codec.GROUP_CAP), encRoles(r.roles),
		bounded(r.min, 0, 255), ilvlOf(r.minIlvl))
	local lock = Codec.EncodeRaidLock(r.lock)
	local tail = r.open and ("~" .. lock .. "~L") or lock ~= "" and ("~" .. lock) or ""
	local note = Codec.GroupText(r.note, math.min(Codec.GROUP_NOTE, 255 - #head - #title - 1 - #tail))
	return head .. title .. "~" .. note .. tail
end

-- Таблица как у EncodeRaid или nil. Испорченное сохранение отбрасывается, рейд остаётся; незнакомые
-- флаги и поля после них не мешают: их добавят следующие версии.
function Codec.DecodeRaid(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local mode, rawId, rest = s:match("^G2~([RX])~(%d+)~(.+)$")
	local id = groupId(rawId)
	if not id then return nil end
	if mode == "X" then
		local guild = rest:match("^([^~|]+)")
		if not guild or LongGuild(guild) then return nil end
		return { mode = "X", id = id, guild = guild }
	end
	local guild, class, level, rawStart, size, cap, t, h, d, min, imin, title, note, after = rest:match(
		"^([^~|]+)~(%u?%u?)~(%d%d?%d?)~(%d+)~(%d%d?)~(%d%d?)~(%d%d?)%.(%d%d?)%.(%d%d?)~(%d%d?%d?)~(%d%d?%d?)~([^~]*)~([^~]*)()")
	if not guild or LongGuild(guild) then return nil end
	local start = groupId(rawStart)
	title = Codec.GroupText(title, Codec.GROUP_TITLE)
	if not start or title == "" then return nil end
	local minIlvl = ilvlOf(imin)
	local lock, flags = rest:match("^~([^~]*)~?([^~]*)", after)
	return {
		mode = "R", id = id, guild = guild, class = classFile(class), level = bounded(level, 0, 255), start = start,
		size = bounded(size, 1, Codec.GROUP_CAP), cap = bounded(cap, 2, Codec.GROUP_CAP), roles = decRoles(t, h, d),
		min = bounded(min, 0, 255), minIlvl = minIlvl > 0 and minIlvl or nil, title = title,
		note = Codec.GroupText(note, Codec.GROUP_NOTE), lock = Codec.DecodeRaidLock(lock),
		open = flags ~= nil and flags:find("L", 1, true) ~= nil or nil,
	}
end

-- Рейд в конверте строки чата: M1~A~guild~<G2 целиком>, как Codec.WrapCraft. Реле, репортёры и чат
-- 0.20.1 и старше пересылают его как строку и молча отбрасывают (третье поле не номер).
function Codec.WrapRaid(msg)
	local guild = type(msg) == "string" and #msg <= 255 and msg:match("^G2~[RX]~%d+~([^~|]+)")
	if not guild then return nil end
	return "M1~A~" .. guild .. "~" .. msg
end

-- Вложенное G2 и гильдия или nil: это не конверт рейда.
function Codec.UnwrapRaid(s)
	local guild, msg = (type(s) == "string" and s or ""):match("^M1~A~([^~|]+)~(G2~.+)$")
	if not guild or #msg > 255 or msg:match("^G2~[RX]~%d+~([^~|]+)") ~= guild then return nil end
	return msg, guild
end

-- Запись в рейд заранее: шёпотом автору рейда, поля — как у заявки в группу (GA). ask — сверка: автор
-- уже отвечал на эту запись, и игрок спрашивает, что с ней теперь. У сверки после ilvl (0 — неизвестен)
-- стоит поле Q. Автор 0.22.1 и старше его не читает и отвечает на сверку как на повтор записи.
function Codec.EncodeRaidSignup(id, fp, guild, class, level, roles, note, ilvl, ask)
	local s = "GB" .. Codec.EncodeGroupApply(id, fp, guild, class, level, roles, note, ilvl):sub(3)
	if not ask then return s end
	return s .. (ilvlOf(ilvl) > 0 and "" or "~0") .. "~Q"
end

function Codec.DecodeRaidSignup(s)
	if type(s) ~= "string" or s:sub(1, 3) ~= "GB~" then return nil end
	local a = Codec.DecodeGroupApply("GA" .. s:sub(3))
	if a and s:find("^GB~" .. ("[^~]*~"):rep(8) .. "Q") then a.ask = true end
	return a
end

function Codec.EncodeRaidLeave(id)
	return ("GC~%d"):format(id)
end

function Codec.DecodeRaidLeave(s)
	return groupId(type(s) == "string" and s:match("^GC~(%d+)"))
end

-- Ответ автора рейда на запись: W — ждёт решения, A — принят ролью role ("t", "h" или "d"), D —
-- отклонена (можно записаться снова), B — запись в этот рейд закрыта, F — мест нет.
function Codec.EncodeRaidReply(id, answer, role)
	local tail = answer == "A" and type(role) == "string" and role:find("^[thd]$") and ("~" .. role) or ""
	return ("GD~%d~%s"):format(id, answer) .. tail
end

-- Номер рейда, ответ и роль (только у A, может не быть) или nil.
function Codec.DecodeRaidReply(s)
	local rawId, answer, rest = (type(s) == "string" and s or ""):match("^GD~(%d+)~([WADBF])(.*)$")
	local id = groupId(rawId)
	if not id then return nil end
	local role = answer == "A" and rest:match("^~([thd])") or nil
	return id, answer, role
end

-- Состав рейда для принятых. people: { name, class, as } без автора; as — "t", "h" или "d".
Codec.RAID_LIST_PAGE = Codec.CHUNK * 4
Codec.RAID_LIST_MAX_PAGES = 9

-- Просьба принятого: hash — состава, который у него уже есть (nil — нет).
function Codec.EncodeRaidListQuery(id, hash)
	return ("GL~%d~%s"):format(id, hash or "0")
end

-- Номер рейда и hash ("0" — состава у спросившего нет) или nil.
function Codec.DecodeRaidListQuery(s)
	local rawId, hash = (type(s) == "string" and s or ""):match("^GL~(%d+)~([0-9a-z]+)")
	local id = groupId(rawId)
	if not id then return nil end
	return id, hash
end

-- Страницы состава и его hash. Пустой состав — одна пустая страница.
function Codec.EncodeRaidList(id, people)
	local entries = {}
	for _, p in ipairs(people or {}) do
		local name = clean(p.name)
		if name ~= "" and #entries < Codec.GROUP_CAP then
			entries[#entries + 1] = ("%s:%s:%s"):format(name, classCode(p.class), p.as or "d")
		end
	end
	local hash = Codec.Base36(ns.Util.Hash(concat(entries, ","))) or "1"
	if hash == "0" then hash = "1" end -- 0 в просьбе — «состава нет»
	local head = ("GP~%d~%s~"):format(id, hash)
	local room = Codec.RAID_LIST_PAGE - #head - #"9~9~"
	local bodies, current, size = {}, {}, 0
	for _, entry in ipairs(entries) do
		if #current > 0 and size + #entry + 1 > room then
			bodies[#bodies + 1], current, size = concat(current, ","), {}, 0
		end
		current[#current + 1], size = entry, size + #entry + 1
	end
	bodies[#bodies + 1] = concat(current, ",")
	local n, out = math.min(#bodies, Codec.RAID_LIST_MAX_PAGES), {}
	for i = 1, n do out[i] = head .. i .. "~" .. n .. "~" .. bodies[i] end
	return out, hash
end

-- Состав с этим hash не изменился: одна короткая страница вместо всего списка.
function Codec.EncodeRaidListSame(id, hash)
	return ("GP~%d~%s~0~0~"):format(id, hash)
end

-- { id, hash, i, n, people } или nil; n = 0 — состав не изменился.
function Codec.DecodeRaidList(s)
	if type(s) ~= "string" or #s > Codec.RAID_LIST_PAGE then return nil end
	local rawId, hash, i, n, body = s:match("^GP~(%d+)~([0-9a-z]+)~(%d)~(%d)~([^~]*)")
	local id = groupId(rawId)
	if not id or #hash > 8 then return nil end
	i, n = tonumber(i), tonumber(n)
	if n == 0 then return { id = id, hash = hash, i = 0, n = 0, people = {} } end
	if i < 1 or i > n then return nil end
	local out = {}
	for entry in body:gmatch("[^,]+") do
		local name, code, as = entry:match("^([^:|]+):(%u*):([thd])")
		if not name or #name > 64 or #out >= Codec.GROUP_CAP then return nil end
		out[#out + 1] = { name = name, class = classFile(code), as = as }
	end
	return { id = id, hash = hash, i = i, n = n, people = out }
end

---------------------------------------------------------------------------
-- Мастера (Crafters.lua): карточка W1, запрос списка рецептов WR и его страницы WL.
-- По сети идут только номера: названия рецептов и предметов каждый клиент берёт у игры сам.
---------------------------------------------------------------------------
Codec.CRAFT_NOTE = 60
Codec.CRAFT_PROFS = 5
-- Рецептов на витрине на всю карточку. До 0.16.0 включительно было 3: те клиенты читают первые
-- три, остальные пропускают, карточка у них не отбрасывается.
Codec.CRAFT_SHOW = 9
-- Специализаций у профессии: путь (оружейник) и путь внутри него (мастер клинков).
Codec.CRAFT_SPECS = 2
Codec.CRAFT_PAGE = 200 -- байт упакованного списка на странице WL
Codec.CRAFT_MAX_PAGES = 32
Codec.CRAFT_IDS = 2000 -- номеров в распакованном списке: больше не бывает ни у кого
local CRAFT_ID_MAX = 9999999 -- номер рецепта или профессии
local CRAFT_SKILL_MAX = 999
local CRAFT_COUNT_MAX = 9999

local ALPHA = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-_"
local ALPHA_INDEX = {}
for i = 1, #ALPHA do ALPHA_INDEX[ALPHA:byte(i)] = i - 1 end

local function craftNum(v, max)
	local n = type(v) == "string" and #v <= 7 and v:find("^%d+$") and tonumber(v) or nil
	return (n and n <= max) and n or nil
end

local function craftHash(v)
	return type(v) == "string" and v:find("^[0-9a-z][0-9a-z][0-9a-z][0-9a-z]$") and v or nil
end

-- Номера рецептов: целые положительные, по возрастанию, без повторов, не больше max.
local function SortIds(list, max)
	local seen, out = {}, {}
	for _, v in ipairs(type(list) == "table" and list or {}) do
		local n = tonumber(v)
		if n and n == floor(n) and n >= 1 and n <= CRAFT_ID_MAX and not seen[n] then
			seen[n] = true
			out[#out + 1] = n
		end
	end
	table.sort(out)
	for i = #out, (max or Codec.CRAFT_IDS) + 1, -1 do out[i] = nil end
	return out
end
Codec.SortIds = SortIds

local function varint(n, out)
	local groups = {}
	repeat
		table.insert(groups, 1, n % 32)
		n = floor(n / 32)
	until n == 0
	for i = 1, #groups do
		local d = groups[i] + (i < #groups and 32 or 0)
		out[#out + 1] = ALPHA:sub(d + 1, d + 1)
	end
end

-- Упакованная строка: разности соседних номеров варинтами. Разность до 31 — один знак, до 1023 — два.
function Codec.PackIds(list, max)
	local ids, out, prev = SortIds(list, max), {}, 0
	for _, n in ipairs(ids) do
		varint(n - prev, out)
		prev = n
	end
	return concat(out), #ids
end

-- Список номеров или nil: мусор, слишком длинное число, номер вне границ, больше max номеров.
function Codec.UnpackIds(s, max)
	if type(s) ~= "string" or #s > Codec.CRAFT_PAGE * Codec.CRAFT_MAX_PAGES then return nil end
	max = max or Codec.CRAFT_IDS
	local out, n, digits, prev = {}, 0, 0, 0
	for i = 1, #s do
		local d = ALPHA_INDEX[s:byte(i)]
		if not d then return nil end
		digits = digits + 1
		if digits > 5 then return nil end
		n = n * 32 + (d % 32)
		if d < 32 then
			prev = prev + n
			if (n == 0 and #out > 0) or prev < 1 or prev > CRAFT_ID_MAX or #out >= max then return nil end
			out[#out + 1] = prev
			n, digits = 0, 0
		end
	end
	if digits > 0 then return nil end -- оборванное число
	return out
end

-- 4 знака base36: устойчив между клиентами и меняется при правке списка. Это проверка кэша,
-- не защита. Только арифметика: в Lua 5.1 нет битовых операций.
function Codec.IdsHash(packed)
	local h = 0
	packed = tostring(packed or "")
	for i = 1, #packed do h = (h * 31 + packed:byte(i)) % 1679616 end
	local s = Codec.Base36(h)
	return ("0"):rep(4 - #s) .. s
end

-- Страницы упакованной строки: режутся только по границам чисел, не больше size байт каждая.
function Codec.CraftPages(packed, size)
	size = size or Codec.CRAFT_PAGE
	local pages, from, last = {}, 1, 0 -- last — конец последнего целого числа в текущей странице
	packed = tostring(packed or "")
	for i = 1, #packed do
		local d = ALPHA_INDEX[packed:byte(i)] or 0
		if d < 32 then
			if i - from + 1 > size and last >= from then
				pages[#pages + 1] = packed:sub(from, last)
				from = last + 1
			end
			last = i
		end
	end
	if from <= #packed or #pages == 0 then pages[#pages + 1] = packed:sub(from) end
	return pages
end

-- Витрина одной профессии: номера рецептов без повторов (seen — на всю карточку), пока на
-- карточку их не больше out.cap (по умолчанию CRAFT_SHOW). Неподходящие номера пропускаются.
local function ShowIds(list, seen, out)
	local ids = {}
	for _, v in ipairs(type(list) == "table" and list or {}) do
		local n = tonumber(v)
		if n and n == floor(n) and n >= 1 and n <= CRAFT_ID_MAX and not seen[n] and out.n < (out.cap or Codec.CRAFT_SHOW) then
			seen[n], out.n = true, out.n + 1
			ids[#ids + 1] = n
		end
	end
	return ids
end

-- Специализации одной профессии: номера без повторов, не больше CRAFT_SPECS. Неподходящие
-- пропускаются. Какой профессии какой номер принадлежит, кодек не знает: это проверяет Crafters.
local function SpecIds(list)
	local seen, ids = {}, {}
	for _, v in ipairs(type(list) == "table" and list or {}) do
		local n = tonumber(v)
		if n and n == floor(n) and n >= 1 and n <= CRAFT_ID_MAX and not seen[n] and #ids < Codec.CRAFT_SPECS then
			seen[n] = true
			ids[#ids + 1] = n
		end
	end
	return ids
end

-- Карточка до примечания, с витриной не больше cap рецептов и со специализациями (specs); nil —
-- нет профессий.
local function CraftHead(c, st, guild, cap, specs)
	local profs, seen, shown, count = {}, {}, {}, { n = 0, cap = cap }
	for _, p in ipairs(c.profs or {}) do
		local id = floor(tonumber(p.id) or 0)
		local hash = craftHash(p.hash)
		if id >= 1 and id <= CRAFT_ID_MAX and hash and not seen[id] and #profs < Codec.CRAFT_PROFS then
			seen[id] = true
			local entry = ("%d:%d:%d:%d:%s"):format(id, bounded(p.skill, 0, CRAFT_SKILL_MAX),
				bounded(p.max, 0, CRAFT_SKILL_MAX), bounded(p.n, 0, CRAFT_COUNT_MAX), hash)
			local show = ShowIds(p.show, shown, count)
			local spec = specs and SpecIds(p.specs) or {}
			-- Специализации — третьим полем: без витрины её поле пустое.
			if #show > 0 or #spec > 0 then entry = entry .. ":" .. concat(show, ".") end
			if #spec > 0 then entry = entry .. ":" .. concat(spec, ".") end
			profs[#profs + 1] = entry
		end
	end
	if #profs == 0 then return nil end
	return ("W1~C~%d~%s~%s~%d~%s~"):format(st, guild, classCode(c.class), bounded(c.level, 0, 255), concat(profs, ","))
end

-- c: { mode, st, guild, class, level, profs = { { id, skill, max, n, hash, show, specs } }, note }.
-- nil — нет времени, гильдии или (у карточки) профессий. show — витрина профессии, номера рецептов;
-- specs — специализации профессии, номера заклинаний. Чтобы всё сообщение уместилось в 255 байт,
-- укорачивается примечание, а если и без него не умещается — витрина с конца, и только потом
-- выбрасываются специализации. С настоящими (трёхзначными) номерами профессий девять семизначных
-- рецептов и специализации умещаются и у гильдии в 24 буквы: укорачивание витрины — защита, чтобы
-- карточка ушла.
function Codec.EncodeCraft(c)
	local guild = clean(c.guild)
	local st = groupId(tostring(floor(tonumber(c.st) or 0)))
	if not st or guild == "" or LongGuild(guild) then return nil end
	if c.mode == "X" then return ("W1~X~%d~%s"):format(st, guild) end
	if c.mode ~= "C" then return nil end
	for _, specs in ipairs({ true, false }) do
		for cap = Codec.CRAFT_SHOW, 0, -1 do
			local head = CraftHead(c, st, guild, cap, specs)
			if not head then return nil end
			if #head <= 255 then return head .. Codec.GroupText(c.note, math.min(Codec.CRAFT_NOTE, 255 - #head)) end
		end
	end
	return nil
end

-- Таблица как у EncodeCraft или nil. Поля после примечания и после специализаций профессии не
-- мешают: их добавят следующие версии. Витрина и специализации без чисел или с лишними номерами
-- укорачиваются, карточка из-за них не отбрасывается.
function Codec.DecodeCraft(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local mode, rawSt, rest = s:match("^W1~([CX])~(%d+)~(.+)$")
	local st = groupId(rawSt)
	if not st then return nil end
	if mode == "X" then
		local guild = rest:match("^([^~|]+)")
		if not guild or LongGuild(guild) then return nil end
		return { mode = "X", st = st, guild = guild }
	end
	local guild, class, level, list, note = rest:match("^([^~|]+)~(%u?%u?)~(%d%d?%d?)~([^~]+)~([^~]*)")
	if not guild or LongGuild(guild) then return nil end
	local profs, seen, shown, count = {}, {}, {}, { n = 0 }
	for entry in (list .. ","):gmatch("([^,]*),") do
		local id, skill, cap, n, hash, extra = entry:match("^(%d+):(%d+):(%d+):(%d+):(%w+)(.*)$")
		id, skill, cap, n, hash = craftNum(id, CRAFT_ID_MAX), craftNum(skill, CRAFT_SKILL_MAX),
			craftNum(cap, CRAFT_SKILL_MAX), craftNum(n, CRAFT_COUNT_MAX), craftHash(hash)
		if not id or id < 1 or not skill or not cap or not n or not hash or seen[id] or #profs >= Codec.CRAFT_PROFS then
			return nil
		end
		seen[id] = true
		local p = { id = id, skill = skill, max = cap, n = n, hash = hash }
		-- Витрина и специализации: «:витрина:специализации», витрина бывает пустой.
		local rawShow, after = extra:match("^:([%d.]*)(.*)$")
		local raw, rawSpecs = {}, {}
		for v in (rawShow or ""):gmatch("[^.]+") do
			raw[#raw + 1] = craftNum(v, CRAFT_ID_MAX) or 0
		end
		for v in ((after or ""):match("^:([%d.]+)") or ""):gmatch("[^.]+") do
			rawSpecs[#rawSpecs + 1] = craftNum(v, CRAFT_ID_MAX) or 0
		end
		local show, specs = ShowIds(raw, shown, count), SpecIds(rawSpecs)
		if #show > 0 then p.show = show end
		if #specs > 0 then p.specs = specs end
		profs[#profs + 1] = p
	end
	return {
		mode = "C", st = st, guild = guild, class = classFile(class), level = bounded(level, 0, 255),
		profs = profs, note = Codec.GroupText(note, Codec.CRAFT_NOTE),
	}
end

-- Карточка в конверте строки чата: M1~A~guild~<W1 целиком>, как Codec.WrapGroup. Реле, репортёры
-- и чат 0.14.2 и старше пересылают её как строку и молча отбрасывают (третье поле не номер).
function Codec.WrapCraft(msg)
	local guild = type(msg) == "string" and #msg <= 255 and msg:match("^W1~[CX]~%d+~([^~|]+)")
	if not guild then return nil end
	return "M1~A~" .. guild .. "~" .. msg
end

-- Вложенное W1 и гильдия или nil: это не конверт карточки.
function Codec.UnwrapCraft(s)
	local guild, msg = (type(s) == "string" and s or ""):match("^M1~A~([^~|]+)~(W1~.+)$")
	if not guild or #msg > 255 or msg:match("^W1~[CX]~%d+~([^~|]+)") ~= guild then return nil end
	return msg, guild
end

---------------------------------------------------------------------------
-- Желания (Wishes.lua): карточка V1 — предметы, которые игрок ищет.
-- По сети идут только номера предметов: названия каждый клиент берёт у игры сам.
---------------------------------------------------------------------------
Codec.WISH_ITEMS = 30 -- предметов в карточке: больше не уместится в 255 байт с длинной гильдией
local WISH_ITEM_MAX = 9999999

-- Номера предметов по порядку важности: целые положительные, без повторов, не больше max.
function Codec.WishIds(list, max)
	local seen, out = {}, {}
	for _, v in ipairs(type(list) == "table" and list or {}) do
		local n = tonumber(v)
		if n and n == floor(n) and n >= 1 and n <= WISH_ITEM_MAX and not seen[n] and #out < (max or Codec.WISH_ITEMS) then
			seen[n] = true
			out[#out + 1] = n
		end
	end
	return out
end

-- w: { mode, st, guild, class, level, items = { номера по важности } }. nil — нет времени,
-- гильдии или (у карточки) предметов. Предметы упаковываются по возрастанию (Codec.PackIds);
-- если все не умещаются в 255 байт, отбрасываются последние по важности.
function Codec.EncodeWish(w)
	local guild = clean(w.guild)
	local st = groupId(tostring(floor(tonumber(w.st) or 0)))
	if not st or guild == "" or LongGuild(guild) then return nil end
	if w.mode == "X" then return ("V1~X~%d~%s"):format(st, guild) end
	if w.mode ~= "C" then return nil end
	local ids = Codec.WishIds(w.items)
	local head = ("V1~C~%d~%s~%s~%d~"):format(st, guild, classCode(w.class), bounded(w.level, 0, 255))
	for n = #ids, 1, -1 do
		local packed = Codec.PackIds({ unpack(ids, 1, n) }, Codec.WISH_ITEMS)
		if #head + #packed <= 255 then return head .. packed end
	end
	return nil
end

-- Таблица как у EncodeWish или nil. Предметы — по возрастанию номера. Поля после списка не
-- мешают: их добавят следующие версии.
function Codec.DecodeWish(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local mode, rawSt, rest = s:match("^V1~([CX])~(%d+)~(.+)$")
	local st = groupId(rawSt)
	if not st then return nil end
	if mode == "X" then
		local guild = rest:match("^([^~|]+)")
		if not guild or LongGuild(guild) then return nil end
		return { mode = "X", st = st, guild = guild }
	end
	local guild, class, level, packed = rest:match("^([^~|]+)~(%u?%u?)~(%d%d?%d?)~([%w_-]+)")
	if not guild or LongGuild(guild) then return nil end
	local items = Codec.UnpackIds(packed, Codec.WISH_ITEMS)
	if not items or #items == 0 then return nil end
	return { mode = "C", st = st, guild = guild, class = classFile(class), level = bounded(level, 0, 255), items = items }
end

-- Карточка в конверте строки чата: M1~A~guild~<V1 целиком>, как Codec.WrapCraft. Реле, репортёры
-- и чат 0.16.0 и старше пересылают её как строку и молча отбрасывают (третье поле не номер).
function Codec.WrapWish(msg)
	local guild = type(msg) == "string" and #msg <= 255 and msg:match("^V1~[CX]~%d+~([^~|]+)")
	if not guild then return nil end
	return "M1~A~" .. guild .. "~" .. msg
end

-- Вложенное V1 и гильдия или nil: это не конверт карточки желаний.
function Codec.UnwrapWish(s)
	local guild, msg = (type(s) == "string" and s or ""):match("^M1~A~([^~|]+)~(V1~.+)$")
	if not guild or #msg > 255 or msg:match("^V1~[CX]~%d+~([^~|]+)") ~= guild then return nil end
	return msg, guild
end

-- Запрос списка рецептов. hash — список у спрашивающего или nil.
function Codec.EncodeCraftQuery(prof, fp, hash)
	return ("WR~%d~%s~%s"):format(prof, fp, craftHash(hash) or "0")
end

-- prof, fp, hash (nil — списка нет) или nil.
function Codec.DecodeCraftQuery(s)
	local prof, fp, hash = (type(s) == "string" and #s <= 255 and s or ""):match("^WR~(%d+)~([%w_-]+)~([0-9a-z]+)$")
	prof = craftNum(prof, CRAFT_ID_MAX)
	if not prof or prof < 1 or (hash ~= "0" and not craftHash(hash)) then return nil end
	return prof, fp, craftHash(hash)
end

-- Страницы ответа. same — хеш совпал: одна пустая страница WL~prof~hash~0~0~.
function Codec.EncodeCraftPages(prof, hash, packed, same)
	if same then return { ("WL~%d~%s~0~0~"):format(prof, hash) } end
	local pages, out = Codec.CraftPages(packed), {}
	local n = math.min(#pages, Codec.CRAFT_MAX_PAGES)
	for i = 1, n do out[i] = ("WL~%d~%s~%d~%d~%s"):format(prof, hash, i, n, pages[i]) end
	return out
end

-- { prof, hash, i, n, data } или nil. i = n = 0 — хеш совпал.
function Codec.DecodeCraftPage(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local prof, hash, i, n, data = s:match("^WL~(%d+)~([0-9a-z]+)~(%d%d?)~(%d%d?)~([%w_-]*)$")
	prof, hash, i, n = craftNum(prof, CRAFT_ID_MAX), craftHash(hash), tonumber(i), tonumber(n)
	if not prof or prof < 1 or not hash or #data > Codec.CRAFT_PAGE then return nil end
	if i == 0 and n == 0 then return { prof = prof, hash = hash, i = 0, n = 0, data = "" } end
	if i < 1 or i > n or n > Codec.CRAFT_MAX_PAGES then return nil end
	return { prof = prof, hash = hash, i = i, n = n, data = data }
end

---------------------------------------------------------------------------
-- Чат. Текст — последнее поле, в нём могут быть ~ : , = как набраны.
---------------------------------------------------------------------------
Codec.CHAT_MAX = 250
Codec.CHAT_TIERS = { A = true, C = true, L = true }
local LINK_TYPES = { item = true, spell = true, enchant = true, quest = true }

-- Данные ссылки как их пишет игра: id от 1, затем до 31 поля — пустое или целое.
local function LinkData(data)
	if #data > 120 then return false end
	local n = 0
	for field in (data .. ":"):gmatch("([^:]*):") do
		n = n + 1
		if n == 1 and not field:find("^[1-9]%d?%d?%d?%d?%d?%d?%d?%d?$") then return false end
		if n > 32 or #field > 11 or not (field == "" or field:find("^%-?%d+$")) then return false end
	end
	return true
end

-- Длина допустимой ссылки, начинающейся в i, или nil: необязательный цвет,
-- |Htype:data|h[текст]|h и |r, если был цвет.
local function LinkAt(s, i)
	local j = i
	local color = s:match("^|c%x%x%x%x%x%x%x%x", j) or s:match("^|cn[%w_]+:", j)
	if color then
		if #color > 40 then return nil end
		j = j + #color
	end
	local kind, data, text = s:match("^|H(%a+):([^|]*)|h%[([^|%[%]%c]*)%]|h", j)
	if not kind or not LINK_TYPES[kind] or not LinkData(data) or text == "" or #text > 100 then return nil end
	j = j + #kind + #data + #text + 9
	if color then
		if s:sub(j, j + 1) ~= "|r" then return nil end
		j = j + 2
	end
	return j - i
end
Codec.LinkAt = LinkAt

-- Текст чата, как его можно показать: разрешённые ссылки и "||" остаются, любая другая
-- "|" становится "||" (текстуры, цвета, поддельные ссылки — простым текстом), управляющие
-- байты убираются. Идемпотентно.
function Codec.SanitizeChat(s)
	s = tostring(s or "")
	local out, i, n = {}, 1, #s
	while i <= n do
		local j = s:find("[%z\1-\31|\127]", i)
		if not j then
			out[#out + 1] = s:sub(i)
			break
		end
		if j > i then out[#out + 1] = s:sub(i, j - 1) end
		if s:byte(j) ~= 124 then
			i = j + 1
		elseif s:byte(j + 1) == 124 then
			out[#out + 1] = "||"
			i = j + 2
		else
			local len = LinkAt(s, j)
			out[#out + 1] = len and s:sub(j, j + len - 1) or "||"
			i = j + (len or 1)
		end
	end
	return (concat(out):gsub("%s%s+", " "):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Любой другой текст от другого игрока: без "|" и управляющих байтов.
function Codec.Plain(s)
	return (tostring(s or ""):gsub("[|%c]", ""))
end

function Codec.ChatBudget(guild, class)
	return Codec.CHAT_MAX - (12 + #clean(guild) + #clean(class))
end

local function IsContinuation(b)
	return b ~= nil and b >= 128 and b < 192
end

-- Делит очищенный текст на не больше maxParts частей по budget байт. Разрез не попадает
-- внутрь буквы UTF-8, ссылки или "||" и по возможности приходится на пробел.
-- Возвращает parts, cut (true — хвост потерян).
function Codec.SplitChat(s, budget, maxParts)
	local parts = {}
	s = (s or ""):gsub("^%s+", "")
	while s ~= "" and #parts < maxParts do
		if #s <= budget then
			parts[#parts + 1] = s
			s = ""
			break
		end
		local cut, i, space = 0, 1, nil
		while i <= #s do
			local len = 1
			if s:byte(i) == 124 then len = s:byte(i + 1) == 124 and 2 or LinkAt(s, i) or 1 end
			if i + len - 1 > budget then break end
			if len == 1 and s:byte(i) == 32 then space = i end
			cut = i + len - 1
			i = i + len
		end
		if cut < 1 then cut = budget end
		while cut > 1 and IsContinuation(s:byte(cut + 1)) do cut = cut - 1 end
		if space and space > 1 and space <= cut and space > cut - 40 then cut = space - 1 end
		parts[#parts + 1] = (s:sub(1, cut):gsub("%s+$", ""))
		s = s:sub(cut + 1):gsub("^%s+", "")
	end
	return parts, s ~= ""
end

-- text уже очищен и нарезан.
function Codec.EncodeChat(tier, guild, id, class, text)
	local msg = ("M1~%s~%s~%d~%s~"):format(tier, clean(guild), id % 10000, classCode(class)) .. text
	if #msg > 255 then return nil end
	return msg
end

function Codec.DecodeChat(s)
	if type(s) ~= "string" or #s > 255 then return nil end
	local tier, guild, id, code, text = s:match("^M1~(%u)~([^~|]+)~(%d%d?%d?%d?)~(%u?%u?)~(.+)$")
	if not tier or not Codec.CHAT_TIERS[tier] or LongGuild(guild) or guild:find("%c") then return nil end
	text = Codec.SanitizeChat(text)
	if text == "" then return nil end
	return { tier = tier, guild = guild, id = tonumber(id), class = classFile(code), text = text }
end

---------------------------------------------------------------------------
-- Куски. Сборщик ограничен: несколько открытых сообщений на отправителя и
-- несколько сотен всего; при переполнении закрывается самое старое сообщение
-- того, кто держит больше всех.
---------------------------------------------------------------------------
function Codec.Chunk(payload, id)
	local n = math.max(1, math.ceil(#payload / Codec.CHUNK))
	local out = {}
	for i = 1, n do
		out[i] = ("C%s:%d:%d:"):format(id, i, n) .. payload:sub((i - 1) * Codec.CHUNK + 1, i * Codec.CHUNK)
	end
	return out
end

-- Сообщение целиком или куски (если длинное).
function Codec.Pack(payload, id)
	if #payload <= Codec.MAX_MSG and payload:sub(1, 1) ~= "C" then return { payload } end
	return Codec.Chunk(payload, id)
end

Codec.OPEN_PER_SENDER = 4
Codec.OPEN_MAX = 200

function Codec.NewAssembler()
	return { buf = {}, open = 0, bySender = {}, refused = 0, evicted = 0 }
end

function Codec.Close(asm, key)
	local e = asm.buf[key]
	if not e then return end
	asm.buf[key] = nil
	asm.open = math.max(0, asm.open - 1)
	local left = (asm.bySender[e.sender] or 1) - 1
	asm.bySender[e.sender] = left > 0 and left or nil
end

local function Evict(asm, sender)
	local who, most = nil, 1
	for s, held in pairs(asm.bySender) do
		if s ~= sender and (held > most or (held == most and who and s < who)) then who, most = s, held end
	end
	if not who then return false end
	local victim
	for key, e in pairs(asm.buf) do
		if e.sender == who and (not victim or e.t < asm.buf[victim].t or (e.t == asm.buf[victim].t and key < victim)) then victim = key end
	end
	if not victim then return false end
	Codec.Close(asm, victim)
	asm.evicted = asm.evicted + 1
	return true
end

-- Целое сообщение, когда пришли все куски от этого отправителя с этим id, и время первого
-- пришедшего куска (now при Feed).
function Codec.Feed(asm, sender, msg, now)
	local id, i, n, body = msg:match("^C(%w+):(%d+):(%d+):(.*)$")
	if not id then return nil end
	i, n = tonumber(i), tonumber(n)
	if n < 1 or n > Codec.MAX_CHUNKS or i < 1 or i > n then return nil end
	local key = sender .. "#" .. id
	local e = asm.buf[key]
	if not e or e.n ~= n then
		if not e then
			local mine = asm.bySender[sender] or 0
			if mine < Codec.OPEN_PER_SENDER and asm.open >= Codec.OPEN_MAX then Evict(asm, sender) end
			if mine >= Codec.OPEN_PER_SENDER or asm.open >= Codec.OPEN_MAX then
				asm.refused = asm.refused + 1
				return nil
			end
			asm.bySender[sender], asm.open = mine + 1, asm.open + 1
		end
		e = { n = n, parts = {}, got = 0, t = now, sender = sender }
		asm.buf[key] = e
	end
	if not e.parts[i] then
		e.parts[i] = body
		e.got = e.got + 1
	end
	if e.got == n then
		Codec.Close(asm, key)
		return concat(e.parts), e.t
	end
	return nil
end

-- Выбрасывает сборки старше 60 с.
function Codec.Gc(asm, now)
	local dropped = 0
	for k, e in pairs(asm.buf) do
		if now - e.t > 60 then
			dropped = dropped + 1
			Codec.Close(asm, k)
		end
	end
	return dropped
end

---------------------------------------------------------------------------
-- Выборы
---------------------------------------------------------------------------

-- Один репортёр на гильдию: наименьший Key среди тех, кто на связи и кому гильдия доверяет
-- связь (trusted(key); nil — всем). Если хоть кто-то из них делится зонами, выбирают только
-- из делящихся. Все считают одинаково — переговоры не нужны. Нет ни одного доверенного — nil.
-- peers: [key] = { t = последний H1, z = делится зонами }.
-- Один проход: trusted у каждого на связи спрашивается один раз (у большой гильдии выборы идут
-- на каждое пересылаемое сообщение).
function Codec.PickReporter(selfKey, selfShares, peers, now, window, trusted)
	local function ok(key) return trusted == nil or trusted(key) == true end
	local selfOk = selfKey ~= nil and ok(selfKey)
	local bestShares, bestAny -- наименьший Key среди делящихся зонами и среди всех доверенных
	for key, p in pairs(peers) do
		if now - p.t <= window and ok(key) then
			if not bestAny or key < bestAny then bestAny = key end
			if p.z and (not bestShares or key < bestShares) then bestShares = key end
		end
	end
	local anyShares = (selfOk and selfShares) or bestShares ~= nil
	local best = bestAny
	if anyShares then best = bestShares end
	if selfOk and (not anyShares or selfShares) and (not best or selfKey < best) then best = selfKey end
	return best
end

-- Реле для гильдии: по хешу гильдии и 10-минутного окна среди names (упорядоченных по Key).
function Codec.PickRelay(guildKey, keys, now, window)
	if #keys == 0 then return nil end
	local sorted = {}
	for i, k in ipairs(keys) do sorted[i] = k end
	table.sort(sorted)
	local h = ns.Util.Hash(guildKey .. "#" .. floor(now / (window or 600)))
	return sorted[h % #sorted + 1]
end

-- Ключ дедупликации реле.
function Codec.DedupeKey(originKey, inner)
	-- Хеш до 2^32 - 1 не помещается в знаковый %d клиента игры.
	return ("%s|%d|%.0f"):format(originKey or "?", #inner, ns.Util.Hash(inner))
end
