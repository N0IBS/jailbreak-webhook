-- ===== CONFIG =====
local WEBHOOK_URL = (type(getgenv) == "function" and getgenv().JB_WEBHOOK_URL) or ""
local THUMBNAIL_URL = "https://i.imgur.com/LGoBL7e.png"

local ONLY_LOCAL_PLAYER = true   -- false = avisa tambem de outros jogadores
local GUI_FALLBACK      = true   -- true = tambem le TextLabels da PlayerGui
local NOTIFY_STARTUP    = true   -- aviso no webhook quando o script liga
local NOTIFY_STOP       = true   -- aviso no webhook quando o script para
local NOTIFY_ROBBERIES  = true   -- todos os roubos no chat do sistema
local NOTIFY_MANSION    = true   -- "has defeated the VP"
local NOTIFY_AIRDROP    = true   -- "collected an airdrop"
local NOTIFY_COLORS     = true   -- "got a <raridade> <cor> LvlN"
local ONLY_HYPER        = true   -- cores: so nomes que comecam com "Hyper"

local MANSION_REWARD    = 13000  -- valor fixo ganho por mansao

local WORKSPACE_FOLDER  = "JailbreakNotifier"
local STATS_FILE        = WORKSPACE_FOLDER .. "/action_counts.json"

local SCREEN_NOTICES    = true

local DEDUPE_SECONDS    = 3
local SETTLE_SECONDS    = 1.5
local MIN_RATE_SECONDS  = 60
-- ==================

local function logInfo(...)
    print("[JailbreakNotifier]", ...)
end

local function logWarn(...)
    warn("[JailbreakNotifier]", ...)
end

logInfo("script loaded")

local cref = cloneref or function(x) return x end
local function svc(name) return cref(game:GetService(name)) end

local function notice(text)
    if not SCREEN_NOTICES then return end
    task.spawn(function()
        for _ = 1, 10 do
            local ok = pcall(function()
                svc("StarterGui"):SetCore("SendNotification", {
                    Title = "Jailbreak Notifier",
                    Text = tostring(text):sub(1, 200),
                    Duration = 10,
                })
            end)
            if ok then return end
            task.wait(1)
        end
    end)
end

local function main()
    assert(WEBHOOK_URL ~= "" and WEBHOOK_URL ~= "COLE_SEU_WEBHOOK_AQUI", "Defina getgenv().JB_WEBHOOK_URL antes de executar.")

    local HttpService = svc("HttpService")
    local TextChatService = svc("TextChatService")
    local ReplicatedStorage = svc("ReplicatedStorage")
    local player = svc("Players").LocalPlayer
    logInfo("servicos carregados | player:", player and player.Name or "nil")

    local function playerLabel()
        if not player then return "unknown" end
        if player.DisplayName == player.Name then
            return string.format("`%s`", player.Name)
        end
        return string.format("`%s`", player.DisplayName)
    end

    -- ---------- persistencia no workspace ----------
    local canFS = (type(writefile) == "function" and type(readfile) == "function")
    local actionCounts = {
        robbery_places = {},
        robbery_total = 0,
        mansion = 0,
        airdrop = 0,
        color = 0,
        money_gained_all_time = 0,
    }

    local function saveCounts()
        if not canFS then
            logWarn("Funcoes writefile/readfile indisponiveis no executor.")
            return
        end
        pcall(function()
            if type(makefolder) == "function" and (type(isfolder) ~= "function" or not isfolder(WORKSPACE_FOLDER)) then
                makefolder(WORKSPACE_FOLDER)
            end
            writefile(STATS_FILE, HttpService:JSONEncode(actionCounts))
        end)
    end

    local function loadCounts()
        if not canFS then return end
        pcall(function()
            if type(isfile) == "function" and not isfile(STATS_FILE) then
                saveCounts()
                return
            end
            local raw = readfile(STATS_FILE)
            if type(raw) == "string" and #raw > 0 then
                local decoded = HttpService:JSONDecode(raw)
                if type(decoded) == "table" then
                    if type(decoded.robbery_places) == "table" then
                        actionCounts.robbery_places = decoded.robbery_places
                    end
                    actionCounts.robbery_total = tonumber(decoded.robbery_total) or 0
                    actionCounts.mansion = tonumber(decoded.mansion) or 0
                    actionCounts.airdrop = tonumber(decoded.airdrop) or 0
                    actionCounts.color = tonumber(decoded.color) or 0
                    actionCounts.money_gained_all_time = tonumber(decoded.money_gained_all_time) or 0
                end
            end
        end)
    end

    loadCounts()

    local function recordAction(info)
        if info.kind == "robbery" then
            local placeKey = info.place or "Unknown"
            local prevPlace = tonumber(actionCounts.robbery_places[placeKey]) or 0
            local newPlace = prevPlace + 1
            actionCounts.robbery_places[placeKey] = newPlace

            local newRobberyTotal = (tonumber(actionCounts.robbery_total) or 0) + 1
            actionCounts.robbery_total = newRobberyTotal

            saveCounts()
            return {
                placeTotal = newPlace,
                robberyTotal = newRobberyTotal,
            }
        elseif info.kind == "mansion" then
            local newMansion = (tonumber(actionCounts.mansion) or 0) + 1
            actionCounts.mansion = newMansion
            saveCounts()
            return {
                mansionTotal = newMansion,
                amount = MANSION_REWARD,
            }
        elseif info.kind == "airdrop" then
            local newAirdrop = (tonumber(actionCounts.airdrop) or 0) + 1
            actionCounts.airdrop = newAirdrop
            saveCounts()
            return {
                airdropTotal = newAirdrop,
            }
        elseif info.kind == "color" then
            local newColor = (tonumber(actionCounts.color) or 0) + 1
            actionCounts.color = newColor
            saveCounts()
            return {
                colorTotal = newColor,
            }
        end
        return nil
    end

    -- ---------- dinheiro (opcional, nao bloqueia o inicio) ----------
    local money
    local startMoney
    local lastRecordedSessionGain = 0
    task.spawn(function()
        pcall(function()
            local leaderstats = player:WaitForChild("leaderstats", 10)
            money = leaderstats and leaderstats:WaitForChild("Money", 10)
        end)
        if money then
            local ok, v = pcall(function() return money.Value end)
            if ok and type(v) == "number" then
                startMoney = v
                logInfo("Money inicial:", v)
            end
        else
            logWarn("leaderstats.Money nao encontrado")
        end
    end)

    local function readMoney()
        if not money then return nil end
        local ok, v = pcall(function() return money.Value end)
        if ok and type(v) == "number" and v == v and v > -math.huge and v < math.huge then
            return v
        end
        return nil
    end

    local function syncMoneyGainedAllTime(currentMoney)
        if not currentMoney or not startMoney then return end
        local gained = currentMoney - startMoney
        if gained > lastRecordedSessionGain then
            local delta = gained - lastRecordedSessionGain
            lastRecordedSessionGain = gained
            actionCounts.money_gained_all_time = (tonumber(actionCounts.money_gained_all_time) or 0) + delta
            saveCounts()
        end
    end

    -- ---------- funcoes puras ----------
    local function formatNumber(value)
        local formatted = tostring(math.floor(value))
        while true do
            local count
            formatted, count = formatted:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
            if count == 0 then break end
        end
        return formatted
    end

    local function formatDuration(seconds)
        local total = math.max(0, math.floor(seconds or 0))
        local hours = math.floor(total / 3600)
        local minutes = math.floor((total % 3600) / 60)
        local secs = total % 60
        if hours > 0 then
            return string.format("%dh %dm %ds", hours, minutes, secs)
        elseif minutes > 0 then
            return string.format("%dm %ds", minutes, secs)
        end
        return string.format("%ds", secs)
    end

    local function stripArticle(place)
        local s = place:gsub("[!%.]+%s*$", "")
        s = s:gsub("^%s+", ""):gsub("%s+$", "")
        s = s:gsub("^[Aa]n? ", ""):gsub("^[Tt]he ", "")
        return s
    end

    local function parseSystemMessage(text)
        if type(text) ~= "string" then return nil end
        local clean = text:gsub("<[^>]+>", "")
        clean = clean:gsub("^%s*%[System%]%s*:?%s*", "")
        clean = clean:gsub("%s+", " ")

        local who, rarity, color, level =
            clean:match("(%S+) got an? (%a+) (.-) Lvl%s*(%d+)")
        if who then
            color = (color:gsub("^%s+", ""):gsub("%s+$", ""))
            return { kind = "color", player = who, rarity = rarity,
                     color = color, level = tonumber(level), clean = clean }
        end

        local place, amount
        who, place, amount = clean:match("(%S+) stole .- from (.-) and got %$([%d,]+)")
        if who then
            return { kind = "robbery", player = who, place = stripArticle(place),
                     amount = tonumber((amount:gsub(",", ""))), clean = clean }
        end

        who, place, amount = clean:match("(%S+) just robbed (.-) for %$([%d,]+)")
        if who then
            return { kind = "robbery", player = who, place = stripArticle(place),
                     amount = tonumber((amount:gsub(",", ""))), clean = clean }
        end

        who, place, amount = clean:match("(%S+) robbed (.-) for %$([%d,]+)")
        if who then
            return { kind = "robbery", player = who, place = stripArticle(place),
                     amount = tonumber((amount:gsub(",", ""))), clean = clean }
        end

        who, amount, place = clean:match("(%S+) stole %$([%d,]+) from ([^!]+)")
        if who then
            return { kind = "robbery", player = who, place = stripArticle(place),
                     amount = tonumber((amount:gsub(",", ""))), clean = clean }
        end

        who, place = clean:match("(%S+) just robbed ([^!%.]+)")
        if who then
            return { kind = "robbery", player = who, place = stripArticle(place),
                     amount = 0, clean = clean }
        end

        who, place = clean:match("(%S+) robbed ([^!%.]+)")
        if who then
            return { kind = "robbery", player = who, place = stripArticle(place),
                     amount = 0, clean = clean }
        end

        who = clean:match("(%S+) has defeated the VP")
        if who then return { kind = "mansion", player = who, clean = clean } end

        who = clean:match("(%S+) collected an airdrop")
        if who then return { kind = "airdrop", player = who, clean = clean } end

        return nil
    end

    local function isHyper(colorName)
        return colorName:lower():find("^hyper") ~= nil
    end

    local function perHour(amount, elapsedSeconds)
        if elapsedSeconds < MIN_RATE_SECONDS then return nil end
        return amount / (elapsedSeconds / 3600)
    end

    -- ---------- transporte HTTP ----------
    local function getReqFn()
        if type(request) == "function" then return request, "request" end
        if type(http_request) == "function" then return http_request, "http_request" end
        if syn and type(syn.request) == "function" then return syn.request, "syn.request" end
        if fluxus and type(fluxus.request) == "function" then return fluxus.request, "fluxus.request" end
        if http and type(http.request) == "function" then return http.request, "http.request" end
        return nil, "none"
    end

    local function sendEmbed(title, description, colorHex, fields, label, mentionEveryone)
        local reqFn, fnName = getReqFn()
        if type(reqFn) ~= "function" then
            logWarn("Sem funcao HTTP disponivel ao tentar enviar:", label)
            notice("Sem funcao request no executor")
            return false, "request unavailable"
        end

        local embed = {
            title = tostring(title):sub(1, 256),
            description = tostring(description or ""):sub(1, 4096),
            color = colorHex or 0x5865F2,
            thumbnail = {
                url = THUMBNAIL_URL,
            },
            timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
            footer = {
                text = "Jailbreak Notifier",
            },
        }

        if fields and #fields > 0 then
            embed.fields = fields
        end

        local payload = {
            username = "Jailbreak Notifier",
            allowed_mentions = mentionEveryone and { parse = { "everyone" } } or { parse = {} },
            embeds = { embed },
        }
        if mentionEveryone then
            payload.content = "@everyone"
        end

        local okEncode, bodyText = pcall(function()
            return HttpService:JSONEncode(payload)
        end)
        if not okEncode then
            logWarn("Falha no JSONEncode (" .. tostring(label) .. "):", bodyText)
            return false, "json encode failed"
        end

        logInfo("Enviando embed (" .. tostring(label) .. ") via " .. fnName .. "...")

        local okReq, res = pcall(reqFn, {
            Url = WEBHOOK_URL,
            Method = "POST",
            Headers = {
                ["Content-Type"] = "application/json",
            },
            Body = bodyText,
        })

        if not okReq then
            logWarn("Erro ao chamar " .. fnName .. " (" .. tostring(label) .. "):", tostring(res))
            notice("Falha no request: " .. tostring(res))
            return false, tostring(res)
        end

        if type(res) == "table" then
            logInfo("Resposta (" .. tostring(label) .. ") -> StatusCode:", tostring(res.StatusCode),
                "| Success:", tostring(res.Success),
                "| Body:", tostring(res.Body))

            if res.Success == false then
                notice("Webhook falhou: HTTP " .. tostring(res.StatusCode))
                return false, "http failed"
            end
            if type(res.StatusCode) == "number" and (res.StatusCode < 200 or res.StatusCode >= 300) then
                notice("Discord HTTP " .. tostring(res.StatusCode))
                return false, "bad status"
            end
        else
            logInfo("Resposta (" .. tostring(label) .. ") -> tipo:", type(res), tostring(res))
        end

        return true
    end

    -- ---------- sessao ----------
    local sessionStart = os.clock()
    local sessionCounts = {
        robbery = 0,
        robbery_money = 0,
        robbery_places = {},
        robbery_place_money = {},
        mansion = 0,
        mansion_money = 0,
        airdrop = 0,
        color = 0,
    }

    local function statsBlock()
        local lines = {}
        local elapsed = os.clock() - sessionStart

        table.insert(lines, string.format("**Duration:** `%s`", formatDuration(elapsed)))

        local current = readMoney()
        if current then
            syncMoneyGainedAllTime(current)
            table.insert(lines, string.format("**Money:** `$%s`", formatNumber(current)))
            if startMoney then
                local gained = current - startMoney
                local sign = gained >= 0 and "+" or "-"
                table.insert(lines, string.format("**Money gained:** `%s$%s`", sign, formatNumber(math.abs(gained))))

                local rate = perHour(gained, elapsed)
                if rate then
                    table.insert(lines, string.format("**Money/hour:** `$%s`", formatNumber(rate)))
                end
            end
            local allTimeMoney = tonumber(actionCounts.money_gained_all_time) or 0
            table.insert(lines, string.format("**Money gained (all time):** `+$%s`", formatNumber(allTimeMoney)))
        end

        table.insert(lines, string.format("**Robberies:** `%d` (`+$%s`)", sessionCounts.robbery, formatNumber(sessionCounts.robbery_money)))

        local robRate = perHour(sessionCounts.robbery, elapsed)
        if robRate then
            table.insert(lines, string.format("**Robberies/hour:** `%d/h`", math.floor(robRate + 0.5)))
        end

        table.insert(lines, string.format("**Mansions:** `%d` (`+$%s`)", sessionCounts.mansion, formatNumber(sessionCounts.mansion_money)))
        table.insert(lines, string.format("**Airdrops:** `%d`", sessionCounts.airdrop))
        table.insert(lines, string.format("**Hyperchromes:** `%d`", sessionCounts.color))

        return table.concat(lines, "\n")
    end

    local function robberiesBreakdownBlock()
        local lines = {}
        local placeNames = {}
        for placeName, count in pairs(sessionCounts.robbery_places) do
            if (tonumber(count) or 0) > 0 then
                table.insert(placeNames, placeName)
            end
        end
        table.sort(placeNames)
        for _, placeName in ipairs(placeNames) do
            local pCount = tonumber(sessionCounts.robbery_places[placeName]) or 0
            local pMoney = tonumber(sessionCounts.robbery_place_money[placeName]) or 0
            table.insert(lines, string.format("**%s:** `%d` (`+$%s`)", placeName, pCount, formatNumber(pMoney)))
        end
        return table.concat(lines, "\n")
    end

    local function buildStatsFields()
        local fields = {}
        local elapsed = os.clock() - sessionStart

        local current = readMoney()
        if current then
            syncMoneyGainedAllTime(current)
            table.insert(fields, {
                name = "Money",
                value = string.format("`$%s`", formatNumber(current)),
                inline = true,
            })
            local rate = startMoney and perHour(current - startMoney, elapsed)
            if rate then
                table.insert(fields, {
                    name = "Money/hour",
                    value = string.format("`$%s`", formatNumber(rate)),
                    inline = true,
                })
            end
        end

        local robRate = perHour(sessionCounts.robbery, elapsed)
        if robRate then
            table.insert(fields, {
                name = "Robberies/hour",
                value = string.format("`%d/h`", math.floor(robRate + 0.5)),
                inline = true,
            })
        end

        return fields
    end

    local function buildEmbedData(info, countData)
        local title, desc, colorHex, mentionEveryone
        local data = countData or {}
        local hyperTotal = tonumber(actionCounts.color) or 0
        local fields = {
            {
                name = "Player",
                value = playerLabel(),
                inline = true,
            },
        }

        if info.kind == "robbery" then
            local placeKey = info.place or "Unknown"
            local sessionPlace = tonumber(sessionCounts.robbery_places[placeKey]) or 0
            title = "Robbery"
            desc = string.format(
                "**Place:** `%s`\n**Amount:** `$%s`\n**Total (%s):** `%d` (session: `%d`)\n**Total robberies:** `%d` (session: `%d`)",
                info.place,
                formatNumber(info.amount or 0),
                info.place,
                data.placeTotal or 1,
                sessionPlace,
                data.robberyTotal or actionCounts.robbery_total or 1,
                sessionCounts.robbery
            )
            colorHex = 0x2ECC71 -- verde
        elseif info.kind == "mansion" then
            title = "Mansion robbed"
            desc = string.format(
                "**VP defeated**\n**Amount:** `+$%s`\n**Total mansions:** `%d` (session: `%d`)",
                formatNumber(data.amount or MANSION_REWARD),
                data.mansionTotal or actionCounts.mansion or 1,
                sessionCounts.mansion
            )
            colorHex = 0xE74C3C -- vermelho
        elseif info.kind == "airdrop" then
            title = "Airdrop collected"
            desc = string.format(
                "An airdrop was collected.\n**Total airdrops:** `%d` (session: `%d`)",
                data.airdropTotal or actionCounts.airdrop or 1,
                sessionCounts.airdrop
            )
            colorHex = 0x3498DB -- azul
        elseif info.kind == "color" then
            local totalColors = data.colorTotal or hyperTotal
            title = "Hyper color"
            desc = string.format(
                "**Color:** `%s %s Lvl%d`\n**Total hyperchromes:** `%d` (session: `%d`)",
                info.rarity,
                info.color,
                info.level,
                totalColors,
                sessionCounts.color
            )
            colorHex = 0x9B59B6 -- roxo
            mentionEveryone = isHyper(info.color)
            table.insert(fields, {
                name = "Total Hyperchromes",
                value = string.format("`%d`", totalColors),
                inline = true,
            })
        end

        for _, f in ipairs(buildStatsFields()) do
            table.insert(fields, f)
        end

        return title, desc, colorHex, fields, mentionEveryone
    end

    -- ---------- controle de execucao ----------
    local env = (type(getgenv) == "function" and getgenv()) or _G
    local conns = {}
    local stopped = false

    local function stopScript()
        if stopped then return end
        stopped = true

        for _, c in ipairs(conns) do
            pcall(function() c:Disconnect() end)
        end
        table.clear(conns)
        env.JailbreakNotifierStop = nil
        logInfo("Script parado.")

        if NOTIFY_STOP then
            local stopFields = {
                {
                    name = "Player",
                    value = playerLabel(),
                    inline = false,
                },
            }
            local extraStats = statsBlock()
            if extraStats ~= "" then
                table.insert(stopFields, {
                    name = "Session stats",
                    value = extraStats,
                    inline = true,
                })
            end
            local breakdown = robberiesBreakdownBlock()
            if breakdown ~= "" then
                table.insert(stopFields, {
                    name = "Robberies breakdown",
                    value = breakdown,
                    inline = true,
                })
            end
            task.spawn(function()
                sendEmbed("Script stopped", "Jailbreak Notifier was stopped.", 0x95A5A6, stopFields, "stop", false)
            end)
        end
    end

    if env.JailbreakNotifierStop then
        logInfo("Encerrando execucao anterior...")
        pcall(env.JailbreakNotifierStop)
    end

    env.JailbreakNotifierStop = stopScript

    -- ---------- chat ----------
    local enabled = {
        robbery = NOTIFY_ROBBERIES, mansion = NOTIFY_MANSION,
        airdrop = NOTIFY_AIRDROP, color = NOTIFY_COLORS,
    }

    local lastSeen = {}
    local function isDuplicate(key)
        local now = os.clock()
        for k, t in pairs(lastSeen) do
            if now - t > DEDUPE_SECONDS then lastSeen[k] = nil end
        end
        if lastSeen[key] then return true end
        lastSeen[key] = now
        return false
    end

    local function handleChatText(text)
        if stopped then return end
        local info = parseSystemMessage(text)
        if not info then return end
        logInfo("Evento detectado:", info.kind, "| texto:", info.clean)

        if not enabled[info.kind] then return end
        if info.kind == "color" and ONLY_HYPER and not isHyper(info.color) then return end
        if isDuplicate(info.clean) then return end

        if ONLY_LOCAL_PLAYER then
            local who = info.player:lower()
            if who ~= player.Name:lower() and who ~= player.DisplayName:lower() then
                logInfo("Ignorado por ONLY_LOCAL_PLAYER:", info.player)
                return
            end
        end

        if info.kind == "robbery" then
            local gainedAmt = tonumber(info.amount) or 0
            if gainedAmt > 0 then
                local placeKey = info.place or "Unknown"
                sessionCounts.robbery += 1
                sessionCounts.robbery_money += gainedAmt
                sessionCounts.robbery_places[placeKey] = (tonumber(sessionCounts.robbery_places[placeKey]) or 0) + 1
                sessionCounts.robbery_place_money[placeKey] = (tonumber(sessionCounts.robbery_place_money[placeKey]) or 0) + gainedAmt
            end
        elseif sessionCounts[info.kind] ~= nil then
            sessionCounts[info.kind] += 1
        end
        if info.kind == "mansion" then
            sessionCounts.mansion_money += MANSION_REWARD
        end

        local countData = recordAction(info)

        task.spawn(function()
            task.wait(SETTLE_SECONDS)
            if stopped then return end
            local title, desc, colorHex, fields, mentionEveryone = buildEmbedData(info, countData)
            sendEmbed(title, desc, colorHex, fields, info.kind, mentionEveryone)
        end)
    end

    local function onChatText(text)
        pcall(handleChatText, text)
    end

    -- TextChatService
    pcall(function()
        table.insert(conns, TextChatService.MessageReceived:Connect(function(m)
            onChatText(m.Text)
        end))
        for _, ch in ipairs(TextChatService:GetDescendants()) do
            if ch:IsA("TextChannel") then
                table.insert(conns, ch.MessageReceived:Connect(function(m) onChatText(m.Text) end))
            end
        end
    end)

    -- chat legado
    pcall(function()
        local folder = ReplicatedStorage:FindFirstChild("DefaultChatSystemChatEvents")
        if not folder then return end
        local done = folder:FindFirstChild("OnMessageDoneFiltering")
        if done then
            table.insert(conns, done.OnClientEvent:Connect(function(d) onChatText(d.Message) end))
        end
        local sys = folder:FindFirstChild("OnNewSystemMessage")
        if sys then
            table.insert(conns, sys.OnClientEvent:Connect(function(d) onChatText(d.Message) end))
        end
    end)

    -- fallback: TextLabels da interface
    if GUI_FALLBACK then
        pcall(function()
            local gui = player:WaitForChild("PlayerGui", 10)
            if not gui then return end
            local function hook(obj, readNow)
                if not obj:IsA("TextLabel") then return end
                table.insert(conns, obj:GetPropertyChangedSignal("Text"):Connect(function()
                    onChatText(obj.Text)
                end))
                if readNow and obj.Text ~= "" then onChatText(obj.Text) end
            end
            for _, obj in ipairs(gui:GetDescendants()) do hook(obj, false) end
            table.insert(conns, gui.DescendantAdded:Connect(function(obj) hook(obj, true) end))
        end)
    end

    logInfo("Hooks conectados:", #conns)

    -- ---------- inicio ----------
    task.spawn(function()
        if not NOTIFY_STARTUP then
            notice("Started")
            logInfo("Started (NOTIFY_STARTUP = false)")
            return
        end
        local current = readMoney()
        local fields = {
            {
                name = "Player",
                value = playerLabel(),
                inline = true,
            },
            {
                name = "Chat hooks",
                value = string.format("`%d`", #conns),
                inline = true,
            },
            {
                name = "Money",
                value = current and string.format("`$%s`", formatNumber(current)) or "`not found yet`",
                inline = true,
            },
            {
                name = "GUI fallback",
                value = string.format("`%s`", tostring(GUI_FALLBACK)),
                inline = true,
            },
        }
        local ok = sendEmbed("Script started", "Jailbreak Notifier is active.", 0x5865F2, fields, "startup", false)
        if ok then
            notice("Started")
            logInfo("Started enviado com sucesso.")
        end
    end)
end

local ok, err = xpcall(main, function(e) return debug.traceback(tostring(e), 2) end)
if not ok then
    logWarn("FATAL:", tostring(err))
    notice("FATAL: " .. tostring(err):gsub("\n.*", ""))
end
