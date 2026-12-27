# Recipes from Project Zomboid

These recipes use the game's Lua calls in Build 42.23. They work outside the Living Fellows API. Use your add-on's event, choice or debug command to decide when to call them. Check the examples in a disposable save on the build you support.

## Radio

Pass a radio object you already obtained from a player interaction. Read its tuned channel after the player has used the game's controls. Radio frequency is an integer such as `88000` for 88 MHz. A true result tells you the radio is on and tuned, so your story can make its next check.

```lua
local function tunedRadio(radio, frequency)
    local data = radio and radio:getDeviceData()
    return data ~= nil and not data:getIsTelevision()
        and data:getIsTurnedOn() and data:getChannel() == frequency
end
```

The game's radio window reads the device state in `ISRadioWindow.lua` and `RWMGeneral.lua`. Use the stock tuning action for a change to the device.

## Television

Pass the television object the player chose. A TV can be on without playing recorded media. Check playback if the story depends on a tape being in use, and keep the game's own controls for starting it.

```lua
local function playingTape(television)
    local data = television and television:getDeviceData()
    return data ~= nil and data:getIsTelevision()
        and data:getIsTurnedOn() and data:isPlayingMedia()
end
```

The stock device action distinguishes televisions in `ISRadioAction.lua`. The media panel reads playback in `RWMMedia.lua`.

## Sounds

Play a sound from the player while an action runs. The sound name must exist in the game's sound definitions. This recipe plays audio from the player's emitter. The game uses a separate world-sound system for noises zombies can react to.

```lua
local function playRummage(player)
    if not player then return end
    return player:getEmitter():playSound("RummageInInventory")
end
```

Keep the handle returned by `playRummage`. The sound loops. When the action ends or is cancelled, call `player:getEmitter():stopSound(handle)` if the handle is present and nonzero.

The game's inventory transfer action plays the same sound in `ISInventoryTransferAction.lua`.

## A small test horde

Pick one known open outdoor ground square away from the player in a throwaway save. Use whole-number world coordinates. Call this once from your test command. The game creates up to three zombies and controls how they move.

```lua
local function spawnTestHorde(x, y)
    local cell = getCell()
    local square = cell and cell:getGridSquare(x, y, 0)
    if not square or not square:isOutside() or not square:isFree(false) then return end
    return addZombiesInOutfit(x, y, 0, 3, nil, 50)
end
```

The stock `FenrisScenario.lua` uses the six-argument spawn call. For a story, store that the one-time trigger fired so entering the area again cannot start a second horde.

## A test vehicle

In a disposable save, choose a loaded outdoor ground square with enough open room for an SUV. Use whole-number coordinates. The square check is small. You still need to choose a location with space around it. Call this once from your test command and check the returned vehicle.

```lua
local function spawnTestCar(x, y)
    local cell = getCell()
    local square = cell and cell:getGridSquare(x, y, 0)
    if not square or not square:isOutside() or not square:isFree(false) then return end
    return addVehicleDebug("Base.SUV", IsoDirections.N, nil, square)
end
```

The stock `FenrisScenario.lua` uses `addVehicleDebug` with the same model. For a story involving an existing vehicle, use the game's normal vehicle actions for entry and use.

## Loot

Put this block in your add-on's `server` Lua folder. Replace `YourName.FieldDressing` with the full type of an item you defined in a game item script. This adds an item and a weight to one stock loot list before the game reads it. The weight affects the chance of finding the item.

```lua
Events.OnPreDistributionMerge.Add(function()
    local lists = ProceduralDistributions and ProceduralDistributions.list
    local clinic = lists and lists.MedicalClinicDrugs
    local items = clinic and clinic.items
    if not items then return end

    local item = "YourName.FieldDressing"
    for index = 1, #items, 2 do
        if items[index] == item then return end
    end
    items[#items + 1] = item
    items[#items + 1] = 2
end)
```

Check containers the game is filling for the first time. `SuburbsDistributions.lua` shows the pre-merge event and `ProceduralDistributions.lua` contains the clinic list.

## Map marks

Pass the native map API object from a map UI you already opened. Give the world coordinates where the text should appear. This adds text to that map's symbol collection. Call it once and record that you placed the mark before allowing the story to repeat the cue.

```lua
local function addMeetingMark(mapAPI, x, y)
    if not mapAPI then return end
    local symbols = mapAPI:getSymbolsAPIv2()
    return symbols:addUntranslatedText("Meet here.", symbols:getDefaultTextLayerID(), x, y)
end
```

The stock map symbol tool in `ISWorldMapSymbols.lua` gets the text layer and adds an untranslated note. Check where your mark appears and whether that map keeps it after reload.
