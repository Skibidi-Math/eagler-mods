-- name: Meteor Audit
-- id: meteor_audit
-- version: 0.1.0
-- author: Local security testing
-- description: Client-side audit HUD, entity inspection, movement tools and event logs for servers you are authorized to test.

settings.toggle("hudEnabled", {
  label = "Audit HUD",
  description = "Show session information and the event summary.",
  default = true,
})
settings.toggle("infoEnabled", {
  label = "Position and movement",
  description = "Show coordinates, velocity, health and game state.",
  default = true,
})
settings.toggle("entityLabels", {
  label = "Entity labels",
  description = "Show names, health and distance above visible nearby entities.",
  default = false,
})
settings.toggle("playerLabels", {
  label = "Player labels",
  description = "Include other players when entity labels are enabled.",
  default = true,
})
settings.slider("entityRadius", {
  label = "Entity scan radius",
  description = "Maximum entity-query radius, in blocks.",
  min = 8,
  max = 64,
  step = 8,
  default = 32,
})
settings.slider("maxEntityLabels", {
  label = "Maximum entity labels",
  description = "Limits drawing work on busy servers.",
  min = 4,
  max = 64,
  step = 4,
  default = 24,
})
settings.slider("eventRows", {
  label = "Visible event rows",
  description = "Number of recent local observations to show.",
  min = 3,
  max = 12,
  step = 1,
  default = 6,
})
settings.toggle("showEvents", {
  label = "Event log on HUD",
  description = "Show recent join, leave, chat, interaction and death observations.",
  default = true,
})
settings.toggle("logChat", {
  label = "Log chat locally",
  description = "Keep chat in the local event ring. No messages are transmitted by this mod.",
  default = true,
})
settings.toggle("sprintEnabled", {
  label = "Toggle sprint",
  description = "Keep sprinting while enabled. Toggle with V or /ma sprint.",
  default = false,
})
settings.toggle("fullbrightEnabled", {
  label = "Local brightness",
  description = "Temporarily increase the gamma option; this changes only your display.",
  default = false,
})
settings.slider("brightness", {
  label = "Brightness level",
  description = "Gamma used while local brightness is enabled.",
  min = 0.1,
  max = 1,
  step = 0.1,
  default = 1,
})
settings.slider("zoomFov", {
  label = "Zoom field of view",
  description = "Field of view while C is held.",
  min = 30,
  max = 70,
  step = 5,
  default = 30,
})
settings.color("accentColor", {
  label = "Accent color",
  default = "#B18CFF",
})
settings.color("textColor", {
  label = "Text color",
  default = "#FFFFFF",
})
settings.color("playerColor", {
  label = "Player label color",
  default = "#55FFFF",
})
settings.color("entityColor", {
  label = "Entity label color",
  default = "#FFAA55",
})

local MAX_EVENTS = 100
local state = {
  joined = false,
  singleplayer = false,
  server = "local / not connected",
  joinedAt = 0,
  events = {},
  counters = {},
  tick = 0,
  observations = {},
  nextObservation = 0,
  lastDeath = false,
  sprintApplied = false,
  savedGamma = nil,
  savedFov = nil,
}

local function short(text, length)
  text = tostring(text or ""):gsub("[\r\n\t]", " ")
  if #text > length then return text:sub(1, length - 1) .. "…" end
  return text
end

local function idName(id)
  return tostring(id or "unknown"):gsub("^minecraft:", "")
end

local function fmt(number, digits)
  return string.format("%." .. tostring(digits or 1) .. "f", tonumber(number) or 0)
end

local function logEvent(kind, message)
  state.counters[kind] = (state.counters[kind] or 0) + 1
  table.insert(state.events, {
    time = os.date("%H:%M:%S"),
    kind = kind,
    text = short(message, 240),
  })
  while #state.events > MAX_EVENTS do table.remove(state.events, 1) end
end

local function count(kind)
  return state.counters[kind] or 0
end

local function sessionSeconds()
  if state.joinedAt == 0 then return 0 end
  return math.max(0, os.time() - state.joinedAt)
end

local function updateObservation(key, value)
  if state.observations[key] == value then return end
  state.observations[key] = value
  logEvent("player", key .. ": " .. tostring(value))
end

local function restoreOptions()
  if state.savedGamma ~= nil then
    game.setOption("gamma", state.savedGamma)
    state.savedGamma = nil
  end
  if state.savedFov ~= nil then
    game.setOption("fov", state.savedFov)
    state.savedFov = nil
  end
end

local function setBrightness(enabled)
  enabled = enabled == true
  if settings.fullbrightEnabled ~= enabled then settings.fullbrightEnabled = enabled end
  if enabled then
    if state.savedGamma == nil then
      state.savedGamma = game.option("gamma")
      state.appliedBrightness = settings.brightness
    end
    game.setOption("gamma", settings.brightness)
    state.appliedBrightness = settings.brightness
  elseif state.savedGamma ~= nil then
    -- Do not overwrite a brightness choice made in the game's own options menu.
    if game.option("gamma") == state.appliedBrightness then
      game.setOption("gamma", state.savedGamma)
    end
    state.savedGamma = nil
    state.appliedBrightness = nil
  end
end

local function inspectEntities(radius, playersOnly)
  local result = {}
  if not player.exists() then return result end
  local px, py, pz = player.pos()
  local ok, entities = pcall(world.entities, radius)
  if not ok or type(entities) ~= "table" then return result end
  for _, entity in ipairs(entities) do
    if type(entity) == "table" and (not playersOnly or entity.isPlayer) then
      local dx, dy, dz = (entity.x or px) - px, (entity.y or py) - py, (entity.z or pz) - pz
      entity._distance = tonumber(entity.distance) or math.sqrt(dx * dx + dy * dy + dz * dz)
      table.insert(result, entity)
    end
  end
  table.sort(result, function(a, b) return a._distance < b._distance end)
  return result
end

local function entityText(entity)
  local name = short(entity.name or idName(entity.type), 32)
  local text = name .. " [" .. fmt(entity._distance) .. "m]"
  if tonumber(entity.health) and tonumber(entity.maxHealth) and entity.maxHealth > 0 then
    text = text .. " " .. fmt(entity.health) .. "/" .. fmt(entity.maxHealth)
  end
  return text
end

local function drawPanel(ctx, x, y, lines, accent)
  if #lines == 0 then return y end
  local width = 0
  for _, line in ipairs(lines) do width = math.max(width, ctx:textWidth(line)) end
  width = math.min(width + 10, math.max(80, ctx.width - x - 4))
  local height = #lines * 11 + 7
  ctx:rect(x, y, width, height, "#B0101018")
  ctx:rect(x, y, 2, height, accent)
  for i, line in ipairs(lines) do
    ctx:text(line, x + 5, y + 4 + (i - 1) * 11, settings.textColor, true)
  end
  return y + height + 5
end

local function drawAuditHud(ctx)
  if not settings.hudEnabled or not player.exists() then return end
  local accent = settings.accentColor
  local vx, vy, vz = player.velocity()
  local px, py, pz = player.pos()
  local speed = math.sqrt(vx * vx + vy * vy + vz * vz) * 20
  local entities = inspectEntities(math.floor(settings.entityRadius), false)
  local players = 0
  for _, entity in ipairs(entities) do if entity.isPlayer then players = players + 1 end end

  local top = {
    "METEOR AUDIT  |  " .. (state.singleplayer and "LOCAL" or "SERVER"),
    short(state.server, 54) .. "  |  " .. util.formatTime(sessionSeconds()),
    "Players " .. players .. "  Entities " .. #entities .. "  FPS " .. game.fps(),
  }
  local y = drawPanel(ctx, 4, 36, top, accent)

  if settings.infoEnabled then
    local info = {
      "XYZ  " .. fmt(px, 2) .. " / " .. fmt(py, 2) .. " / " .. fmt(pz, 2),
      "Facing " .. player.facing() .. "  Speed " .. fmt(speed, 2) .. " b/s",
      "HP " .. fmt(player.health()) .. "/" .. fmt(player.maxHealth()) .. "  Food " .. fmt(player.food(), 0) .. "  " .. player.gamemode(),
    }
    y = drawPanel(ctx, 4, y, info, accent)
  end

  if settings.showEvents then
    local lines = { "LOCAL OBSERVATIONS  |  /ma events" }
    local first = math.max(1, #state.events - math.floor(settings.eventRows) + 1)
    for i = first, #state.events do
      local event = state.events[i]
      table.insert(lines, event.time .. " " .. short(event.kind .. ": " .. event.text, 56))
    end
    if #state.events == 0 then table.insert(lines, "No events recorded in this session.") end
    drawPanel(ctx, 4, ctx.height - 22 - (#lines * 11 + 7), lines, accent)
  end

  local status = {}
  if settings.sprintEnabled then table.insert(status, "SPRINT [V]") end
  if settings.fullbrightEnabled then table.insert(status, "BRIGHTNESS") end
  if state.savedFov ~= nil then table.insert(status, "ZOOM [C]") end
  if #status > 0 then
    ctx:rect(ctx.width - 152, 36, 148, #status * 12 + 6, "#B0101018")
    for i, text in ipairs(status) do ctx:text(text, ctx.width - 147, 40 + (i - 1) * 12, accent) end
  end
end

local function drawEntityLabels(ctx)
  if not settings.entityLabels or not player.exists() then return end
  local entities = inspectEntities(math.floor(settings.entityRadius), false)
  local shown = 0
  for _, entity in ipairs(entities) do
    if shown >= math.floor(settings.maxEntityLabels) then break end
    if entity.isPlayer and not settings.playerLabels then
      -- Deliberately excluded by the player's setting.
    else
      local sx, sy = camera.project(entity.x, entity.y + 2.25, entity.z)
      if sx and sx > -100 and sx < ctx.width + 100 and sy > -20 and sy < ctx.height + 20 then
        local color = entity.isPlayer and settings.playerColor or settings.entityColor
        ctx:centeredText(entityText(entity), sx, sy, color)
        shown = shown + 1
      end
    end
  end
end

hud.add("meteor_audit_info", drawAuditHud)
hud.add("meteor_audit_entities", drawEntityLabels)

local menu, eventMenu
menu = ui.screen({
  title = "Meteor Audit",
  pause = false,
  init = function(screen)
    screen:label({ text = "Authorized client-side testing · no network permissions", centered = true })
    screen:button({
      text = "HUD: " .. (settings.hudEnabled and "ON" or "OFF"),
      onClick = function() settings.hudEnabled = not settings.hudEnabled screen:rebuild() end,
    })
    screen:button({
      text = "Entity labels: " .. (settings.entityLabels and "ON" or "OFF"),
      onClick = function() settings.entityLabels = not settings.entityLabels screen:rebuild() end,
    })
    screen:button({
      text = "Toggle sprint: " .. (settings.sprintEnabled and "ON" or "OFF"),
      onClick = function() settings.sprintEnabled = not settings.sprintEnabled screen:rebuild() end,
    })
    screen:button({
      text = "Event log (" .. #state.events .. ")",
      onClick = function() ui.open(eventMenu) end,
    })
    screen:button({ text = "Mod settings", onClick = function() settings.open() end })
    screen:button({ text = "Close", onClick = function() screen:close() end })
  end,
})

eventMenu = ui.screen({
  title = "Audit observations",
  pause = false,
  init = function(screen)
    local items = {}
    for i = #state.events, 1, -1 do
      local event = state.events[i]
      table.insert(items, {
        title = event.time .. "  " .. event.kind,
        subtitle = event.text,
        data = event,
      })
    end
    if #items == 0 then table.insert(items, "No observations recorded yet.") end
    screen:list({
      items = items,
      width = math.min(420, screen.width - 20),
      height = math.min(230, screen.height - 90),
      itemHeight = 28,
    })
    screen:button({
      text = "Copy visible session log",
      onClick = function()
        local rows = {}
        for _, event in ipairs(state.events) do
          table.insert(rows, event.time .. "\t" .. event.kind .. "\t" .. event.text)
        end
        clipboard.set(table.concat(rows, "\n"))
        ui.notify("Meteor Audit", "Copied the current session's local observations.")
      end,
    })
    screen:button({ text = "Back", onClick = function() ui.open(menu) end })
  end,
})

keys.bind({
  id = "open_audit",
  label = "Open Meteor Audit",
  description = "Open the audit control panel.",
  default = "right.shift",
  onPress = function() ui.open(menu) end,
})
keys.bind({
  id = "toggle_labels",
  label = "Toggle entity labels",
  default = "f6",
  onPress = function()
    settings.entityLabels = not settings.entityLabels
    ui.notify("Meteor Audit", "Entity labels " .. (settings.entityLabels and "enabled" or "disabled"))
  end,
})
keys.bind({
  id = "toggle_sprint",
  label = "Toggle sprint",
  default = "v",
  onPress = function()
    settings.sprintEnabled = not settings.sprintEnabled
    logEvent("setting", "toggle sprint " .. tostring(settings.sprintEnabled))
  end,
})
keys.bind({
  id = "zoom",
  label = "Hold to zoom",
  description = "Restores the previous field of view when released or unloaded.",
  default = "c",
  onPress = function()
    if state.savedFov == nil then
      state.savedFov = game.option("fov")
      game.setOption("fov", math.floor(settings.zoomFov))
    end
  end,
  onRelease = function()
    if state.savedFov ~= nil then
      game.setOption("fov", state.savedFov)
      state.savedFov = nil
    end
  end,
})
keys.bind({
  id = "toggle_brightness",
  label = "Toggle local brightness",
  default = "b",
  onPress = function() setBrightness(not settings.fullbrightEnabled) end,
})

commands.register("ma", function(args, raw)
  local action = (args[1] or "help"):lower()
  if action == "menu" then
    ui.open(menu)
  elseif action == "hud" then
    settings.hudEnabled = not settings.hudEnabled
    chat.print("Audit HUD: " .. tostring(settings.hudEnabled))
  elseif action == "labels" then
    settings.entityLabels = not settings.entityLabels
    chat.print("Entity labels: " .. tostring(settings.entityLabels))
  elseif action == "sprint" then
    settings.sprintEnabled = not settings.sprintEnabled
    chat.print("Toggle sprint: " .. tostring(settings.sprintEnabled))
  elseif action == "brightness" then
    setBrightness(not settings.fullbrightEnabled)
    chat.print("Local brightness: " .. tostring(settings.fullbrightEnabled))
  elseif action == "events" then
    ui.open(eventMenu)
  elseif action == "players" then
    local entities = inspectEntities(math.floor(settings.entityRadius), true)
    chat.print("Nearby players: " .. #entities)
    for i = 1, math.min(#entities, 15) do chat.print(entityText(entities[i])) end
  elseif action == "export" then
    local rows = { "time\tkind\tmessage" }
    for _, event in ipairs(state.events) do
      table.insert(rows, event.time .. "\t" .. event.kind .. "\t" .. event.text)
    end
    files.save("meteor-audit-" .. os.date("%Y%m%d-%H%M%S") .. ".tsv", table.concat(rows, "\n"), "text/tab-separated-values")
    chat.print("Saved local observations; no data was sent anywhere.")
  elseif action == "clear" then
    state.events = {}
    state.counters = {}
    chat.print("Local session observations cleared.")
  elseif action == "help" then
    chat.print("Meteor Audit: /ma menu | hud | labels | sprint | brightness | events | players | export | clear")
    chat.print("Right Shift: menu; F6: labels; V: sprint; B: brightness; hold C: zoom.")
  else
    chat.print("Unknown action. Use /ma help.")
  end
end, "Local client audit tools; use /ma help")

on("world_join", function(event)
  state.joined = true
  state.singleplayer = event.singleplayer == true
  state.server = event.singleplayer and "Singleplayer" or tostring(event.server or "Multiplayer server")
  state.joinedAt = os.time()
  state.observations = {}
  logEvent("session", "joined " .. state.server)
end)

on("world_leave", function()
  logEvent("session", "left " .. state.server)
  state.joined = false
  state.joinedAt = 0
  state.server = "local / not connected"
  state.observations = {}
  state.nextObservation = 0
  state.lastDeath = false
  state.sprintApplied = false
  settings.sprintEnabled = false
  settings.fullbrightEnabled = false
  restoreOptions()
end)

on("tick", function()
  state.tick = state.tick + 1
  if not player.exists() then
    if state.sprintApplied and settings.sprintEnabled then
      state.sprintApplied = false
      settings.sprintEnabled = false
    end
    restoreOptions()
    return
  end
  if not settings.sprintEnabled or player.isSneaking() then
    if state.sprintApplied then player.setSprinting(false) end
    state.sprintApplied = false
  else
    player.setSprinting(true)
    state.sprintApplied = true
  end
  if state.tick % 10 ~= 0 then return end
  updateObservation("dimension", player.dimension())
  updateObservation("gamemode", player.gamemode())
  local dead = player.health() <= 0
  if dead and not state.lastDeath then logEvent("player", "health reached zero") end
  state.lastDeath = dead
  if state.tick < state.nextObservation then return end
  state.nextObservation = state.tick + 20
  local bx, by, bz = player.blockPos()
  local target = player.lookingAt()
  if target and target.type == "block" then
    updateObservation("target", idName(target.id) .. " @ " .. target.x .. "," .. target.y .. "," .. target.z)
  end
  if settings.logChat then
    -- Position samples remain in memory only, never persist or leave the client.
    state.lastPosition = fmt(bx, 0) .. "," .. fmt(by, 0) .. "," .. fmt(bz, 0)
  end
end)

on("setting_changed", function(key, value)
  if key == "fullbrightEnabled" then
    setBrightness(value)
  elseif key == "brightness" and settings.fullbrightEnabled then
    game.setOption("gamma", value)
  elseif key == "sprintEnabled" and not value then
    if state.sprintApplied and player.exists() then player.setSprinting(false) end
    state.sprintApplied = false
  end
end)

on("unload", function()
  if state.sprintApplied and player.exists() then player.setSprinting(false) end
  state.sprintApplied = false
  settings.sprintEnabled = false
  settings.fullbrightEnabled = false
  restoreOptions()
end)

on("chat_receive", function(event)
  if not settings.logChat then return end
  local message = tostring(event.message or "")
  if message:find("Meteor Audit", 1, true) then return end
  logEvent("chat", message)
end)

on("chat_send", function(event)
  if settings.logChat then logEvent("sent", event.message) end
end)

on("block_break", function(event)
  logEvent("interaction", "break " .. idName(event.block) .. " @ " .. event.x .. "," .. event.y .. "," .. event.z)
end)

on("block_use", function(event)
  logEvent("interaction", "use " .. idName(event.block) .. " @ " .. event.x .. "," .. event.y .. "," .. event.z)
end)

on("entity_attack", function(event)
  local entity = event.entity
  logEvent("interaction", "attack " .. tostring(entity.name or entity.type or "entity"))
end)

on("screen_open", function(event)
  if event.screen == "death" then logEvent("player", "death screen opened") end
end)

if player.exists() then
  state.joined = true
  state.singleplayer = game.isSingleplayer()
  state.server = state.singleplayer and "Singleplayer" or "Multiplayer server"
  state.joinedAt = os.time()
  logEvent("session", "mod loaded inside " .. state.server)
end

mod.export = {
  version = 1,
  events = function() return state.events end,
  counters = function() return state.counters end,
  nearbyPlayers = function() return inspectEntities(math.floor(settings.entityRadius), true) end,
}

logEvent("session", "Meteor Audit ready; Right Shift opens the menu")
print("Meteor Audit 0.1.0 loaded. Use /ma help or Right Shift.")
