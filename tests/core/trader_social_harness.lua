-- SPDX-License-Identifier: MIT
-- Load once to set up the world and again after SCTraderSocial.
if not SC_TRADER_SOCIAL_FIXTURE then
    local world = {}
    SC_TRADER_SOCIAL_FIXTURE = world
    LivingFellows = {
        GameplayUtil = {
            call = function(actor, method, ...)
                local fn = actor[method]
                if fn then return fn(actor, ...) end
            end,
            sameFloor = function(a, b) return a.z == b.z end,
            distanceSq = function(a, b) return (a.x - b.x)^2 + (a.y - b.y)^2 end,
            canSee = function(observer) return observer.visible == true end,
            isValidActor = function(actor) return actor.alive ~= false end,
            isSleeping = function(actor) return actor.asleep == true end,
            nowMs = function() return world.now end,
        },
        Registry = {
            records = function() return world.companions end,
            byId = function(id)
                for _, record in ipairs(world.companions) do
                    if record.id == id then return record end
                end
            end,
        },
        Commands = { peek = function(actor) return actor.orders end },
        ActionSupervisor = { current = function(actor) return actor.action end },
        Dialogue = {
            emitResolved = function(actor, topic, text)
                table.insert(world.speech, { actor = actor, topic = topic, text = text })
                actor.topic, actor.displayUntil = topic, world.now + 1800
                return true, text, { displayUntil = actor.displayUntil }
            end,
            lastDisplayUntil = function(actor) return actor.displayUntil or 0 end,
            lastSpokenTopic = function(actor) return actor.topic end,
        },
        Banter = {
            availableSpeaker = function(record, player, current)
                return (record.actor.displayUntil or 0) < current
            end,
            budgetAllows = function() return world.chatAllowed == true end,
            spendBudget = function() world.spent = world.spent + 1 end,
        },
        TraderTradeUI = { isOpenFor = function() return world.tradeOpen == true end },
        RadioEndpoints = {
            portable = function(actor, radio)
                if radio then return { actor = actor, item = radio } end
            end,
            release = function(endpoint)
                if endpoint then world.releases = world.releases + 1 end
            end,
        },
        PickupRadio = {
            send = function(source, target, text, receipt)
                assert(source.actor ~= target.actor and type(receipt) == "string")
                table.insert(world.packets, { text = text, source = source.actor, target = target.actor,
                    receipt = receipt })
                return world.radioReceipt == true
            end,
        },
    }
    return
end

local world = SC_TRADER_SOCIAL_FIXTURE
local Social = assert(LivingFellows.TraderSocial)
local function actor(x, z)
    return { x = x, y = 0, z = z or 0,
        getVehicle = function(self) return self.vehicle end,
        isMoving = function(self) return self.moving end,
        getEquipedRadio = function(self) return self.radio end,
        setHaloNote = function(self, text) self.note = text end,
    }
end

local function visit(id)
    return { id = "visit-" .. id, traderId = id, phase = "trading" }
end

local function reset()
    Social.reset()
    world.now, world.releases, world.spent = 0, 0, 0
    world.speech, world.companions, world.packets = {}, {}, {}
    world.chatAllowed, world.tradeOpen, world.radioReceipt = false, false, false
end

local function recruit(id, x, order)
    local companion = actor(x)
    companion.orders = { recruited = true, order = order, commandSerial = 1 }
    local record = { id = id, actor = companion, runtime = {} }
    table.insert(world.companions, record)
    return record
end

local function tick(at, visibleVisit, merchant, player, hour)
    world.now = at
    return Social.tick(visibleVisit, merchant, player, at, hour or 100)
end

local function last(topic, speaker, pattern)
    local line = world.speech[#world.speech]
    assert(line and line.topic == ("trader." .. topic), "unexpected speech topic " .. topic)
    if speaker then assert(line.actor == speaker, "unexpected speaker for " .. topic) end
    if pattern then assert(string.find(line.text, pattern, 1, true), "unexpected speech " .. line.text) end
end

reset()
local merchant, player = actor(0), actor(3)
local follower, guard = recruit("follower", 1, "follow"), recruit("guard", 4, "guard")
local hester = visit("hester")
tick(1000, hester, merchant, player)
last("greeting", merchant, "I got six cans")
assert(not hester.social.witnessId and not hester.social.noticeDelivered, "no notice through a wall")
follower.actor.visible, guard.actor.visible = true, true
tick(2000, hester, merchant, player)
last("notice", guard.actor, "pulled up")
assert(hester.social.witnessId == "guard" and hester.social.noticeDelivered, "nearby guard reports firsthand")
Social.reset()
tick(6000, hester, merchant, player)
assert(#world.speech == 2, "persisted flags prevent a second arrival report")

reset()
merchant, player = actor(0), actor(190)
local witness = recruit("watch", 2, "guard")
witness.actor.visible = true
witness.actor.radio = "companion-walkie"
player.radio = "player-walkie"
local errol = visit("errol")
tick(1000, errol, merchant, player)
assert(errol.social.witnessId == "watch" and not errol.social.noticeDelivered)
assert(#world.packets == 1 and world.releases == 2 and not player.note, "native receipt required")
tick(4000, errol, merchant, player)
assert(#world.packets == 1, "radio retries throttled")
world.radioReceipt = true
tick(6000, errol, merchant, player)
assert(errol.social.noticeDelivered and #world.packets == 2 and world.releases == 4)
assert(world.packets[1].receipt ~= world.packets[2].receipt and string.find(player.note, "wagon", 1, true))

reset()
merchant, player = actor(0), actor(190)
witness = recruit("watch", 2, "guard")
witness.actor.visible = true
local dovie = visit("dovie")
tick(1000, dovie, merchant, player, 100)
local archived = assert(Social.archive(dovie, 100))
assert(archived.phase == "departed" and Social.pending(archived, 123))
assert(not Social.pending(archived, 125), "old reports expire")
player.x = 2
tick(7000, archived, nil, player, 120)
last("notice", witness.actor, "moved on")
assert(not Social.pending(archived, 120), "archived receipt removed after actual delivery")

reset()
merchant, player = actor(0), actor(1)
witness = recruit("lookout", 2, "guard")
witness.actor.visible = true
local clovis = visit("clovis")
tick(1000, clovis, merchant, player)
last("greeting", merchant, "answers to June")
assert(not clovis.social.witnessId, "Clovis needs a companion traveling with the player")
witness.actor.orders.order = "regroup"
tick(3200, clovis, merchant, player)
last("notice", witness.actor, "Two holsters and a schoolbag")
-- Start the bargaining line after a merchant exchange to exercise the queue.
merchant.displayUntil = 3800
world.tradeOpen = true
assert(not Social.bark(clovis, merchant, "offer", player), "active greeting queues offer")
tick(4000, clovis, merchant, player)
last("offer", merchant, "count twice")
assert(not Social.bark(clovis, merchant, "sold", player), "active offer queues sale line")
tick(6000, clovis, merchant, player)
last("sold", merchant, "Fair deal")
assert(Social.bark(clovis, merchant, "withdrawal", player), "withdrawal remains timely")
last("withdrawal", merchant, "forgot its shoes")

local function startChat(id)
    reset()
    local merchant, player = actor(0), actor(1)
    local witness = recruit("chatty", 2, "follow")
    witness.actor.visible = true
    local current = visit(id)
    world.chatAllowed = true
    tick(1000, current, merchant, player)
    tick(2000, current, merchant, player)
    tick(4000, current, merchant, player)
    last("question", witness.actor)
    assert(world.spent == 1 and current.social.chatted)
    tick(5000, current, merchant, player)
    assert(#world.speech == 3, "reply waits until question display has cleared")
    return current, merchant, player, witness
end

local chat, speaker, listener, companion = startChat("hester")
tick(6000, chat, speaker, listener)
last("answer", speaker, "Paper don’t go bad")

chat, speaker, listener, companion = startChat("errol")
world.tradeOpen = true
tick(6000, chat, speaker, listener)
assert(#world.speech == 3, "opening trade interrupts the exchange")

chat, speaker, listener, companion = startChat("dovie")
companion.actor.orders.commandSerial = 2
tick(6000, chat, speaker, listener)
assert(#world.speech == 3, "receiving an order interrupts the exchange")

chat, speaker, listener, companion = startChat("clovis")
companion.runtime.snapshot = { immediateCount = 1 }
tick(6000, chat, speaker, listener)
assert(#world.speech == 3, "danger interrupts the exchange")
SC_TEST_REPORT = "Trader social PASS eyewitness, native radio receipt, archived notice, authored barks, and interrupted chatter"