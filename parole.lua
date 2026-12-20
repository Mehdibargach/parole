-- Parole: hold fn, speak, release -> your words are typed where the cursor is.
-- Runs inside Hammerspoon. Everything stays on this Mac (whisper.cpp, no cloud).

local VF = {} -- Parole

local HOME    = os.getenv("HOME")
local DIR     = HOME .. "/.local/share/parole"
local REC     = hs.fs.attributes("/opt/homebrew/bin/sox") and "/opt/homebrew/bin/sox" or "/usr/local/bin/sox"
local SERVER  = DIR .. "/bin/whisper-server" -- built from github.com/ggml-org/whisper.cpp
local CURL    = "/usr/bin/curl"
local MODEL   = DIR .. "/ggml-large-v3-turbo-q5_0.bin"
local WAV     = DIR .. "/last.wav"
local LOG     = DIR .. "/history.log"      -- old format (before 2026-12-20), migrated once
local HISTORY = DIR .. "/history.jsonl"    -- one dictation per line: the text backup
local AUDIO   = DIR .. "/recordings"       -- audio kept ONLY when a transcription failed
local HTML    = hs.configdir .. "/parole_history.html"
local PORT    = "8178"     -- local only (127.0.0.1), nothing leaves the Mac
local URL     = "http://127.0.0.1:" .. PORT .. "/inference"

local FN_KEYCODE   = 63     -- the fn / globe key
local MIN_HOLD     = 0.35   -- shorter = a tap (hands-free mode), longer = hold-to-talk
local TAIL         = 0.20   -- keep recording a moment after release so the last word is not cut
local MAX_SECONDS  = 180    -- safety: a recording never runs longer than 3 minutes
-- Personal settings live in ~/.local/share/parole/config.lua (not in the code), e.g.:
--   return { vocabulary = "Alex, Acme Corp, Kubernetes.", languages = "en,fr" }
local CONFIG = {}
do
  local ok, cfg = pcall(dofile, DIR .. "/config.lua")
  if ok and type(cfg) == "table" then CONFIG = cfg end
end
local LANGUAGE     = CONFIG.language or "auto"   -- "auto" detects; or force one, e.g. "en"
local LANGUAGES    = CONFIG.languages or ""      -- with "auto": only choose among these, e.g. "en,fr"
local VOCAB_PROMPT = CONFIG.vocabulary or ""     -- names and words Whisper should spell right

-- Phrases Whisper invents when it hears silence.
local HALLUCINATIONS = {
  ["thank you."] = true, ["thanks for watching!"] = true, ["thank you for watching."] = true,
  ["merci."] = true, ["merci d'avoir regardé."] = true, ["you"] = true, ["."] = true,
  ["sous-titres réalisés para la communauté d'amara.org"] = true,
  ["sous-titres réalisés par la communauté d'amara.org"] = true,
  ["sous-titrage st' 501"] = true, ["[blank_audio]"] = true, ["[silence]"] = true,
}

local state      = "idle" -- idle | recording | transcribing
local recTask    = nil
local fnDownAt   = 0
local cancelled  = false
local pill       = nil

------------------------------------------------------------------ indicator
local function showPill(label, color)
  if pill then pill:delete() end
  local screen = hs.mouse.getCurrentScreen() or hs.screen.mainScreen()
  local f = screen:frame()
  local w, h = 60 + math.ceil(#label * 7.2), 34
  pill = hs.canvas.new({ x = f.x + (f.w - w) / 2, y = f.y + f.h - h - 24, w = w, h = h })
  pill:level(hs.canvas.windowLevels.overlay)
  pill:behavior({ "canJoinAllSpaces", "stationary" })
  pill[1] = { type = "rectangle", action = "fill", roundedRectRadii = { xRadius = 17, yRadius = 17 },
              fillColor = { white = 0.08, alpha = 0.92 } }
  pill[2] = { type = "circle", action = "fill", center = { x = 22, y = h / 2 }, radius = 6, fillColor = color }
  pill[3] = { type = "text", text = label, frame = { x = 38, y = 8, w = w - 44, h = h - 10 },
              textColor = { white = 1 }, textSize = 13, textFont = ".AppleSystemUIFont" }
  pill:show()
end

local function hidePill()
  if pill then pill:delete(); pill = nil end
end

------------------------------------------------------------------ paste
local function pasteText(text)
  local saved = hs.pasteboard.readAllData()
  hs.pasteboard.setContents(text)
  hs.timer.doAfter(0.05, function()
    hs.eventtap.keyStroke({ "cmd" }, "v", 0)
    -- put back whatever was on the clipboard before
    hs.timer.doAfter(0.6, function()
      if saved then hs.pasteboard.writeAllData(saved) end
    end)
  end)
end

------------------------------------------------------------------ history (the backup)
VF.history = {} -- oldest first: { id, ts, text, app, secs, status = "ok" | "failed", audio }

local function saveHistory()
  local f = io.open(HISTORY .. ".tmp", "w")
  if not f then return end
  for _, e in ipairs(VF.history) do f:write(hs.json.encode(e) .. "\n") end
  f:close()
  os.rename(HISTORY .. ".tmp", HISTORY)
end

local function loadHistory()
  VF.history = {}
  local f = io.open(HISTORY, "r")
  if f then
    for line in f:lines() do
      local ok, e = pcall(hs.json.decode, line)
      if ok and type(e) == "table" then table.insert(VF.history, e) end
    end
    f:close()
    return
  end
  -- first run with the new format: bring over the old history.log
  local old = io.open(LOG, "r")
  if not old then return end
  for line in old:lines() do
    local y, mo, d, h, mi, se, text = line:match("^(%d+)-(%d+)-(%d+) (%d+):(%d+):(%d+)  (.*)$")
    if y then
      local ts = os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = se })
      table.insert(VF.history, { id = ts .. "-" .. #VF.history, ts = ts, text = text, status = "ok" })
    end
  end
  old:close()
  saveHistory()
end

local refreshUI -- defined with the menu bar / window below

local function addEntry(e)
  e.id = e.id or (os.time() .. "-" .. math.random(1000, 9999))
  e.ts = e.ts or os.time()
  table.insert(VF.history, e)
  local f = io.open(HISTORY, "a")
  if f then f:write(hs.json.encode(e) .. "\n"); f:close() end
  if refreshUI then refreshUI() end
  return e
end

local function findEntry(id)
  for _, e in ipairs(VF.history) do if e.id == id then return e end end
end

local function clean(out)
  local text = (out or ""):gsub("%[[%u_ ]+%]", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
  if HALLUCINATIONS[text:lower()] then return "" end
  return text
end

------------------------------------------------------------------ transcribe
-- Whisper normally reads a fixed 30 s window (1500 units). A smaller window is faster,
-- but below 768 short phrases turn into gibberish ("Hello Claude" -> "Henoklod", tested
-- 2026-12-20). So: at least 768, more when the recording is longer than ~14 s.
local MIN_CTX = 768
local function audioCtx()
  local attr = hs.fs.attributes(WAV)
  local secs = attr and (attr.size - 44) / 32000 or 30
  return tostring(math.min(1500, math.max(MIN_CTX, math.ceil(secs * 50) + 64)))
end

-- Sends a WAV to the local whisper server. done(text) on success, failed(reason) otherwise.
local function whisper(wavPath, done, failed)
  local attr = hs.fs.attributes(wavPath)
  local secs = attr and (attr.size - 44) / 32000 or 30
  local ctx = tostring(math.min(1500, math.max(MIN_CTX, math.ceil(secs * 50) + 64)))
  local args = { "-s", "--max-time", "60", URL,
                 "-F", "file=@" .. wavPath, "-F", "response_format=text",
                 "--form-string", "language=" .. LANGUAGE, "-F", "audio_ctx=" .. ctx }
  if VOCAB_PROMPT ~= "" then
    -- --form-string: sent as plain text (with -F, a value starting with @ or < would read a file)
    table.insert(args, "--form-string"); table.insert(args, "prompt=" .. VOCAB_PROMPT)
  end
  hs.task.new(CURL, function(code, out, err)
    if code ~= 0 or (out or ""):match('^%s*{%s*"error"') then
      failed((err or "") .. (out or "") .. " (curl " .. tostring(code) .. ")")
    else
      done(clean(out), secs)
    end
  end, args):start()
end

local function transcribe()
  state = "transcribing"
  showPill("Writing…", { red = 1, green = 0.75, blue = 0.1 })
  local started = hs.timer.secondsSinceEpoch()
  local app = VF.targetApp
  whisper(WAV, function(text, secs)
    state = "idle"
    hidePill()
    print(string.format("[parole] %.2fs -> %s", hs.timer.secondsSinceEpoch() - started, text))
    if text ~= "" then
      addEntry({ text = text, app = app, secs = math.floor(secs * 10 + 0.5) / 10, status = "ok" })
      pasteText(text .. " ")
    end
  end, function(reason)
    state = "idle"
    hidePill()
    print("[parole] whisper error: " .. tostring(reason))
    -- keep the audio so nothing you said is lost: History > Retry turns it into text later
    hs.fs.mkdir(AUDIO)
    local id = os.time() .. "-" .. math.random(1000, 9999)
    local kept = AUDIO .. "/" .. id .. ".wav"
    os.rename(WAV, kept)
    addEntry({ id = id, text = "", app = app, status = "failed", audio = kept })
    hs.alert.show("Parole: transcription failed. Your audio is saved, retry it from History.")
  end)
end

------------------------------------------------------------------ record
-- Two ways to dictate, both on fn:
--   HOLD fn (longer than MIN_HOLD) -> talk while holding, release to write   ("hold")
--   TAP fn (short press)           -> hands-free, tap fn again to write      ("handsfree")
--   Esc during hands-free cancels. fn + another key while holding = normal shortcut, cancels.
local mode = nil -- "pending" (fn is down, hold or tap not known yet) | "handsfree"

local function finishRecording(discard)
  if state ~= "recording" or not recTask then return end
  if VF.maxTimer then VF.maxTimer:stop() end
  local task = recTask
  recTask = nil
  mode = nil
  if discard then
    task:terminate()
    state = "idle"
    hidePill()
    return
  end
  state = "transcribing"
  hs.timer.doAfter(TAIL, function()
    if task:isRunning() then
      task:setCallback(function() transcribe() end)
      task:interrupt() -- SIGINT: sox closes the WAV file cleanly, then we transcribe
    else
      transcribe()
    end
  end)
end

-- fn went up (seen by the key event OR by the polling timer, whichever comes first)
local function onFnUp()
  if state ~= "recording" or mode ~= "pending" then return end
  if cancelled then return finishRecording(true) end
  if hs.timer.secondsSinceEpoch() - fnDownAt < MIN_HOLD then
    mode = "handsfree" -- a short tap: keep listening until the next tap
    showPill("Listening… tap fn to stop", { red = 1, green = 0.2, blue = 0.25 })
  else
    finishRecording(false)
  end
end

local function startRecording()
  os.remove(WAV)
  cancelled = false
  state = "recording"
  mode = "pending"
  fnDownAt = hs.timer.secondsSinceEpoch()
  local front = hs.application.frontmostApplication()
  VF.targetApp = front and front:name() or nil
  -- default mic, mono, 16 kHz, 16-bit: exactly what Whisper wants
  recTask = hs.task.new(REC, function(code, _, err)
    -- sox stopped by itself (mic refused, device gone…): never stay stuck on "Listening…"
    if state == "recording" then
      state = "idle"; recTask = nil; mode = nil; hidePill()
      hs.alert.show("Parole: the microphone stopped (" .. tostring(code) .. ")")
      print("[parole] sox error: " .. tostring(err))
    end
  end, { "-q", "-d", "-c", "1", "-r", "16000", "-b", "16", WAV })
  recTask:start()
  showPill("Listening…", { red = 1, green = 0.2, blue = 0.25 })
  -- No polling of the modifier state here: since Parole swallows fn, the system never
  -- sees fn as pressed, so polling made every hold look like a tap (bug of 2026-12-20).
  -- If a key-up is ever missed, the next fn press stops the recording (see flagsTap).
  -- safety: never record forever
  VF.maxTimer = hs.timer.doAfter(MAX_SECONDS, function()
    if state == "recording" then finishRecording(false) end
  end)
end

------------------------------------------------------------------ fn key
VF.flagsTap = hs.eventtap.new({ hs.eventtap.event.types.flagsChanged }, function(e)
  if e:getKeyCode() ~= FN_KEYCODE then return false end
  local flags = e:getFlags()
  local others = flags.cmd or flags.alt or flags.ctrl or flags.shift
  if others then return false end
  if flags.fn then -- fn pressed
    if state == "idle" then
      startRecording()
    elseif state == "recording" then
      finishRecording(false) -- second tap in hands-free (or a missed release): write it
    end
  else -- fn released
    onFnUp()
  end
  return true -- swallow fn: macOS must not also switch keyboard layout / open emoji
end)

VF.keyTap = hs.eventtap.new({ hs.eventtap.event.types.keyDown }, function(e)
  if state ~= "recording" then return false end
  if mode == "handsfree" then
    if e:getKeyCode() == hs.keycodes.map.escape then
      finishRecording(true)
      return true
    end
    return false -- typing while hands-free is fine
  end
  cancelled = true -- fn + another key is a shortcut (fn+arrows, fn+delete…), not dictation
  return false
end)

------------------------------------------------------------------ menu bar + History window
local function copyText(text, note)
  hs.pasteboard.setContents(text)
  hs.alert.show(note or "Copied", 0.8)
end

local function retryEntry(id)
  local e = findEntry(id)
  if not (e and e.audio and hs.fs.attributes(e.audio)) then
    hs.alert.show("Parole: this recording is no longer on disk"); return
  end
  hs.alert.show("Parole: transcribing again…", 0.8)
  whisper(e.audio, function(text, secs)
    if text == "" then hs.alert.show("Parole: nothing heard in this recording"); return end
    os.remove(e.audio)
    e.text, e.status, e.audio, e.secs = text, "ok", nil, math.floor(secs * 10 + 0.5) / 10
    saveHistory()
    refreshUI()
    copyText(text, "Recovered and copied")
  end, function(reason)
    print("[parole] retry failed: " .. tostring(reason))
    hs.alert.show("Parole: still failing, try again in a moment")
  end)
end

VF.retry = retryEntry

local function historyJSON()
  local list = {}
  for i = #VF.history, 1, -1 do table.insert(list, VF.history[i]) end -- newest first
  return hs.json.encode(list) or "[]"
end

local function onMessage(msg)
  local body = msg.body or {}
  if body.action == "copy" then
    local e = findEntry(body.id)
    if e and e.text ~= "" then copyText(e.text) end
  elseif body.action == "retry" then
    retryEntry(body.id)
  end
end

function VF.openHistory()
  if VF.window then
    VF.window:show():bringToFront(true)
    hs.application.get("Hammerspoon"):activate()
    return
  end
  local f = io.open(HTML, "r")
  if not f then hs.alert.show("Parole: parole_history.html is missing, run install.sh"); return end
  local html = f:read("*a"); f:close()
  local data = historyJSON():gsub("</", "<\\/")
  html = html:gsub("__DATA__", function() return data end)

  local screen = hs.screen.mainScreen():frame()
  local w, h = 760, 680
  VF.content = hs.webview.usercontent.new("parole"):setCallback(onMessage)
  VF.window = hs.webview.new({ x = screen.x + (screen.w - w) / 2, y = screen.y + (screen.h - h) / 2, w = w, h = h },
                             { developerExtrasEnabled = false }, VF.content)
    :windowStyle({ "titled", "closable", "resizable", "miniaturizable" })
    :windowTitle("Parole: History")
    :allowTextEntry(true)
    :allowNewWindows(false)
    :deleteOnClose(true)
    :closeOnEscape(true)
    :windowCallback(function(action)
      if action == "closing" then VF.window = nil end
    end)
    :html(html)
    :show()
  VF.window:bringToFront(true)
  hs.application.get("Hammerspoon"):activate()
end

local function shorten(text, n)
  text = text:gsub("%s+", " ")
  if utf8.len(text) and utf8.len(text) > n then
    return text:sub(1, utf8.offset(text, n + 1) - 1) .. "…"
  end
  return text
end

local function buildMenu()
  local items = {
    { title = "Parole: hold fn to dictate, tap fn for hands-free", disabled = true },
    { title = "-" },
  }
  local shown = 0
  for i = #VF.history, 1, -1 do
    local e = VF.history[i]
    local when = os.date("%H:%M", e.ts)
    if e.status == "failed" then
      table.insert(items, { title = when .. "   ⚠︎ Not transcribed: click to retry", fn = function() retryEntry(e.id) end })
    else
      table.insert(items, { title = when .. "   " .. shorten(e.text, 60), fn = function() copyText(e.text) end })
    end
    shown = shown + 1
    if shown >= 8 then break end
  end
  if shown == 0 then table.insert(items, { title = "No dictations yet", disabled = true }) end
  table.insert(items, { title = "-" })
  table.insert(items, { title = "Open History…", fn = VF.openHistory })
  return items
end


refreshUI = function()
  if VF.window then VF.window:evaluateJavaScript("window.setData(" .. historyJSON() .. ")") end
end

------------------------------------------------------------------ whisper server
-- Keeps the model loaded in memory so each dictation only costs the transcription.
local function startServer()
  if VF.server and VF.server:isRunning() then return end
  VF.server = hs.task.new(SERVER, function(code)
    print("[parole] whisper-server stopped (" .. tostring(code) .. "), restarting in 2 s")
    hs.timer.doAfter(2, startServer)
  end, { "-m", MODEL, "--host", "127.0.0.1", "--port", PORT, "-t", "4", "-nt" })
  -- our whisper.cpp patch reads PAROLE_LANGS to limit language detection (e.g. "en,fr")
  VF.server:setEnvironment({ HOME = HOME, PATH = "/usr/bin:/bin", PAROLE_LANGS = LANGUAGES })
  VF.server:start()
  -- warm-up: the very first request is slow, so spend it now on half a second of silence
  hs.timer.doAfter(3, function()
    os.execute(REC .. " -q -n -c 1 -r 16000 -b 16 '" .. DIR .. "/warmup.wav' trim 0 0.5")
    hs.task.new(CURL, function() print("[parole] warm") end,
      { "-s", "--retry", "10", "--retry-connrefused", "--retry-delay", "1", URL,
        "-F", "file=@" .. DIR .. "/warmup.wav", "-F", "response_format=text",
        "-F", "audio_ctx=" .. MIN_CTX }):start()
  end)
end

function VF.start()
  hs.fs.mkdir(DIR)
  -- lets install.sh reload Parole after an update (open hammerspoon://parole-reload); it can only reload
  hs.urlevent.bind("parole-reload", function() hs.reload() end)
  loadHistory()
  VF.menu = hs.menubar.new()
  local icon = hs.image.imageFromName("NSTouchBarAudioInputTemplate")
  if icon then VF.menu:setIcon(icon:setSize({ w = 16, h = 16 }), true) else VF.menu:setTitle("P") end
  VF.menu:setTooltip("Parole")
  VF.menu:setMenu(buildMenu)
  -- a server left over from a previous Hammerspoon session would hold the port
  os.execute("/usr/bin/pkill -f 'whisper-server.*--port " .. PORT .. "'")
  startServer()
  VF.flagsTap:start()
  VF.keyTap:start()
  -- the taps can be switched off by macOS after a sleep: re-arm them every 30 s
  VF.watchdog = hs.timer.doEvery(30, function()
    if not VF.flagsTap:isEnabled() then VF.flagsTap:start() end
    if not VF.keyTap:isEnabled() then VF.keyTap:start() end
  end)
  hs.alert.show("Parole ready: hold fn, or tap fn for hands-free")
end

return VF
