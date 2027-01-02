local configFileName = "FlatSongSearch.cfg"
local liveFolders = { requests = true }
local isShortcutHintEnabled = true

local maxFileChecks = 300
local openFolderCheckBudgetMs = 200

local searchBoxPositionY = 76
local searchBoxWidth = 700
local searchBoxHeight = 60
local searchBoxFontSize = 24

local shortcutLabelText = "Ctrl + F = Search\nF6 = Rescan Songs"
local shortcutLabelX = 40
local shortcutLabelBottomOffset = 5
local shortcutLabelFontSize = 25

local pollIntervalMs = 100
local hintPaintDelayMs = 150
local focusGraceSeconds = 0.6
local listSettleSeconds = 0.8
local keyReleaseDelayMs = 200
local unlockDelayMs = 500

local defaultHint = "Search title or artist, Enter to search"
local loadingHint = "Songs are still loading, please wait..."
local notInMemoryHint = "Not found. Press Enter again to search on disk"
local searchingDiskHint = "Searching on disk..."
local notOnDiskHint = "Not found on disk either"
local rescanHint = "Rescanning all songs..."

local loadCategoryPath = "/Game/Flat/Blueprints/UI/SongSelector/FlatSongSelector.FlatSongSelector_C:LoadCategory"
local setSongPath = "/Game/Flat/Blueprints/UI/InGame/FlatStartSongPanel.FlatStartSongPanel_C:SetSong"

local visibilityVisible = 0
local visibilityCollapsed = 1
local visibilityHitTestInvisible = 3

local songsManager = nil
local songSelector = nil
local currentCategory = nil
local searchCategory = nil
local searchBox = nil
local searchBoxOwner = nil
local shortcutLabel = nil
local shortcutLabelOwner = nil
local lockedController = nil
local openedAt = 0
local unfocusedPolls = 0
local isSearchOpen = false
local isShowingResults = false
local isLoadingOwnCategory = false
local isActionPending = false
local isPollPending = false
local waitingTerm = nil
local songInfoById = {}
local diskSearchTerm = nil
local isDiskBusy = false
local isFileCheckProven = false
local unlockRequestId = 0
local keepFocusUntil = 0
local lastListSize = -1

local function loadConfig()
    local scriptPath = debug.getinfo(1, "S").source:gsub("^@", "")
    local configPath = (scriptPath:match("^(.*[/\\])") or "") .. configFileName
    local configFile = io.open(configPath, "r")
    if not configFile then return end
    for line in configFile:lines() do
        local name, value = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if name == "live_folders" then
            liveFolders = {}
            for folderName in value:gmatch("[^,]+") do
                liveFolders[folderName:match("^%s*(.-)%s*$"):lower()] = true
            end
        elseif name == "show_shortcut_hint" then
            isShortcutHintEnabled = value:lower() ~= "false"
        end
    end
    configFile:close()
end

local function isUsable(object)
    if object == nil then return false end
    local callSucceeded, isValid = pcall(function() return object:IsValid() end)
    return callSucceeded and isValid == true
end

local function toText(value)
    if type(value) ~= "userdata" then return tostring(value) end
    local callSucceeded, text = pcall(function() return value:ToString() end)
    return callSucceeded and text or ""
end

local function unwrap(parameter)
    if type(parameter) ~= "userdata" and type(parameter) ~= "table" then return parameter end
    -- Calling get() on a plain UObject is not safe, only parameter wrappers support it.
    local typeSucceeded, typeName = pcall(function() return parameter:type() end)
    if typeSucceeded and type(typeName) == "string" and not typeName:find("UnrealParam") then return parameter end
    local callSucceeded, value = pcall(function() return parameter:get() end)
    if callSucceeded then return value end
    return parameter
end

local function reportError(actionName, message)
    print("[FlatSongSearch] " .. actionName .. " failed: " .. tostring(message) .. "\n")
end

local function tryRun(actionName, action)
    local callSucceeded, value = pcall(action)
    if not callSucceeded then reportError(actionName, value) end
    return callSucceeded, value
end

local function runInGameThread(actionName, action)
    ExecuteInGameThread(function()
        local callSucceeded, actionError = pcall(action)
        if not callSucceeded then reportError(actionName, actionError) end
    end)
end

local function runLater(delayMs, actionName, action)
    ExecuteWithDelay(delayMs, function() runInGameThread(actionName, action) end)
end

local function getSongsManager()
    if not isUsable(songsManager) then songsManager = FindFirstOf("SongsManager") end
    return isUsable(songsManager) and songsManager or nil
end

-- An unknown state counts as loading, because searching during the preload could crash the game.
local function isSongPreloadRunning()
    local manager = getSongsManager()
    if not manager then return true end
    local callSucceeded, isPreloading = pcall(function() return manager:IsPreloadingSongs() end)
    return not callSucceeded or isPreloading ~= false
end

local function lockGameInput()
    local controllerSucceeded, controller = pcall(function() return songSelector:GetOwningPlayer() end)
    if not controllerSucceeded or not isUsable(controller) then
        return
    end
    if tryRun("DisableInput", function() controller:DisableInput(controller) end) then
        lockedController = controller
    end
end

local function unlockGameInput()
    local controller = lockedController
    lockedController = nil
    if isUsable(controller) then
        tryRun("EnableInput", function() controller:EnableInput(controller) end)
    end
end

local function setHint(hint)
    pcall(function() searchBox:SetHintText(FText(hint)) end)
end

local function hideSearchBox()
    if isUsable(searchBox) then
        pcall(function() searchBox:SetVisibility(visibilityCollapsed) end)
    end
end

local function getSelectorPath()
    return songSelector:GetFullName():match("%S+$")
end

local function findRootCanvas()
    local rootSucceeded, rootWidget = pcall(function() return songSelector.WidgetTree.RootWidget end)
    if rootSucceeded and isUsable(rootWidget) then
        if rootWidget:GetFullName():find("^CanvasPanel ") then return rootWidget end
    end
    local canvas = StaticFindObject(getSelectorPath() .. ".WidgetTree.CanvasPanel_0")
    return isUsable(canvas) and canvas or nil
end

local function createSearchBox()
    local canvas = findRootCanvas()
    if not canvas then
        return false
    end
    local boxClass = StaticFindObject("/Script/UMG.EditableTextBox")
    local _, newBox = tryRun("create EditableTextBox", function()
        return StaticConstructObject(boxClass, songSelector.WidgetTree, 0, 0, 0, nil, false, false, nil)
    end)
    if not isUsable(newBox) then return false end

    -- These values are only read while the native widget is built, so they must be set before attaching.
    tryRun("configure text box", function()
        newBox.ClearKeyboardFocusOnCommit = false
        newBox.SelectAllTextWhenFocused = true
        newBox.SelectAllTextOnCommit = true
        newBox.WidgetStyle.Font.Size = searchBoxFontSize
    end)
    local attachSucceeded, slot = tryRun("attach text box", function() return canvas:AddChildToCanvas(newBox) end)
    if not attachSucceeded or not isUsable(slot) then return false end
    tryRun("position text box", function()
        slot:SetAutoSize(false)
        -- SetAnchors takes nested structs, which UE4SS does not pass on correctly.
        slot:SetMinimum({ X = 0.5, Y = 0.0 })
        slot:SetMaximum({ X = 0.5, Y = 0.0 })
        slot:SetAlignment({ X = 0.5, Y = 0.0 })
        slot:SetPosition({ X = 0.0, Y = searchBoxPositionY })
        slot:SetSize({ X = searchBoxWidth, Y = searchBoxHeight })
        slot:SetZOrder(9000)
    end)

    searchBox = newBox
    searchBoxOwner = songSelector
    return true
end

local function belongsToCurrentSelector(widget, owner)
    return isUsable(widget) and isUsable(owner) and owner:GetFullName() == songSelector:GetFullName()
end

local function ensureShortcutLabel()
    if not isShortcutHintEnabled or not isUsable(songSelector) then return end
    if belongsToCurrentSelector(shortcutLabel, shortcutLabelOwner) then return end
    local canvas = findRootCanvas()
    if not canvas then return end

    local labelClass = StaticFindObject("/Script/UMG.TextBlock")
    local _, newLabel = tryRun("create shortcut label", function()
        return StaticConstructObject(labelClass, songSelector.WidgetTree, 0, 0, 0, nil, false, false, nil)
    end)
    if not isUsable(newLabel) then return end
    tryRun("set shortcut label text", function() newLabel:SetText(FText(shortcutLabelText)) end)

    -- "Select" is the game's own label at the bottom right, so its style is reused.
    local styleSource = StaticFindObject(getSelectorPath() .. ".WidgetTree.Select")
    if isUsable(styleSource) then
        tryRun("copy label font", function()
            newLabel:SetFont(styleSource.Font)
            -- The game scales its own label down with a ScaleBox, so its font size is far too big here.
            -- Only the copy is changed, otherwise the game's label would shrink as well.
            newLabel.Font.Size = shortcutLabelFontSize
            newLabel:SetFont(newLabel.Font)
        end)
        tryRun("copy label color", function() newLabel:SetColorAndOpacity(styleSource.ColorAndOpacity) end)
        tryRun("copy label shadow", function()
            newLabel:SetShadowOffset(styleSource.ShadowOffset)
            newLabel:SetShadowColorAndOpacity(styleSource.ShadowColorAndOpacity)
        end)
    end

    local attachSucceeded, slot = tryRun("attach shortcut label", function() return canvas:AddChildToCanvas(newLabel) end)
    if not attachSucceeded or not isUsable(slot) then return end
    tryRun("position shortcut label", function()
        slot:SetAutoSize(true)
        slot:SetMinimum({ X = 0.0, Y = 1.0 })
        slot:SetMaximum({ X = 0.0, Y = 1.0 })
        slot:SetAlignment({ X = 0.0, Y = 1.0 })
        slot:SetPosition({ X = shortcutLabelX, Y = -shortcutLabelBottomOffset })
        slot:SetZOrder(100)
        newLabel:SetVisibility(visibilityHitTestInvisible)
    end)
    shortcutLabel = newLabel
    shortcutLabelOwner = songSelector
end

local function ensureSearchBox()
    if belongsToCurrentSelector(searchBox, searchBoxOwner) then return true end
    return createSearchBox()
end

local function getSearchCategory(manager)
    if isUsable(searchCategory) then return searchCategory end

    local categoryClass = StaticFindObject("/Script/Ragnarock.SongCategory")
    -- Nothing in the game references this object, so it has to be rooted to survive garbage collection.
    local rootedTransientFlags = 0x80 | 0x40
    local _, newCategory = tryRun("create search category", function()
        return StaticConstructObject(categoryClass, manager, FName("FlatSongSearchCategory"),
            rootedTransientFlags, 0, nil, false, false, nil)
    end)
    if not isUsable(newCategory) then return nil end
    local initSucceeded = tryRun("Init search category", function()
        newCategory:Init(toText(currentCategory:GetId()), FText("Search"), nil)
    end)
    if not initSucceeded then return nil end

    searchCategory = newCategory
    return searchCategory
end

local function isSearchCategory(category)
    return isUsable(category) and isUsable(searchCategory) and category:GetAddress() == searchCategory:GetAddress()
end

local function getGameInstance()
    local gameInstance = FindFirstOf("BP_GameInstance_Retail_C")
    if not isUsable(gameInstance) then gameInstance = FindFirstOf("BP_VikingInstance_C") end
    return isUsable(gameInstance) and gameInstance or nil
end

-- The game keeps the last opened category across levels, but the search category only works inside the song list.
local function restoreLastSelectedCategory()
    local gameInstance = getGameInstance()
    if not gameInstance or not isUsable(currentCategory) then return end
    if isSearchCategory(gameInstance.lastSelectedSongCategory) then
        gameInstance.lastSelectedSongCategory = currentCategory
    end
end

local function detachFromGame()
    if not isUsable(searchCategory) then return end
    tryRun("restore last category", restoreLastSelectedCategory)
    -- The search category is rooted, so songs left in it could never be released or recreated by the game.
    tryRun("empty search category", function() searchCategory.m_songsCache:Empty() end)
    isShowingResults = false
    isSearchOpen = false
    waitingTerm = nil
    unlockRequestId = unlockRequestId + 1
    unlockGameInput()
end

local function loadOwnCategory(category)
    isLoadingOwnCategory = true
    local loadSucceeded = tryRun("LoadCategory", function() songSelector:LoadCategory(category) end)
    isLoadingOwnCategory = false
    return loadSucceeded
end

local function releaseKeyboard()
    isSearchOpen = false
    waitingTerm = nil
    diskSearchTerm = nil
    unlockRequestId = unlockRequestId + 1
    local requestId = unlockRequestId
    -- A second quick Escape or Backspace would otherwise reach the game and leave the song list.
    runLater(unlockDelayMs, "Unlock game input", function()
        if requestId == unlockRequestId and not isSearchOpen then unlockGameInput() end
    end)
end

local function closeSearch()
    local restoreFolder = isShowingResults
    isShowingResults = false
    hideSearchBox()
    if isUsable(songSelector) then
        if restoreFolder and isUsable(currentCategory) then
            loadOwnCategory(currentCategory)
        else
            tryRun("RefocusSongSelector", function() songSelector:RefocusSongSelector() end)
        end
    end
    releaseKeyboard()
end

local function openSearch()
    if not isUsable(songSelector) or not isUsable(currentCategory) then
        return
    end
    local visibleSucceeded, isVisible = pcall(function() return songSelector:IsVisible() end)
    if not visibleSucceeded or not isVisible then
        return
    end
    if not ensureSearchBox() then return end

    setHint(defaultHint)
    tryRun("show text box", function() searchBox:SetVisibility(visibilityVisible) end)
    unlockRequestId = unlockRequestId + 1
    if not isUsable(lockedController) then lockGameInput() end
    isSearchOpen = true
    openedAt = os.clock()
    unfocusedPolls = 0
    tryRun("focus text box", function() searchBox:SetKeyboardFocus() end)
end

-- string.lower only handles ASCII, so the accented UTF-8 capitals (like umlauts) are converted separately.
local function toSearchText(text)
    return (text:lower():gsub("\xC3([\x80-\x96\x98-\x9E])", function(letter)
        return "\xC3" .. string.char(letter:byte() + 0x20)
    end))
end

local function getSongInfo(songId, song)
    local songInfo = songInfoById[songId]
    if not songInfo then
        songInfo = {
            -- The line break keeps a term from matching across the end of the title and the start of the artist.
            text = toSearchText(toText(song:GetName()) .. "\n" .. toText(song:GetBand())),
            path = toText(song:GetPath()):gsub("\\", "/"):lower(),
        }
        songInfoById[songId] = songInfo
    end
    return songInfo
end

local function parseQuery(term)
    local query = { phrase = toSearchText(term), words = {}, longestWord = "" }
    for word in term:gmatch("%S+") do
        query.words[#query.words + 1] = toSearchText(word)
        if #word > #query.longestWord then query.longestWord = word end
    end
    return query
end

local function containsAllWords(text, words)
    for _, word in ipairs(words) do
        if not text:find(word, 1, true) then return false end
    end
    return true
end

local function isLiveFolder(category)
    local folderName = toText(category:GetId()):match("([^/\\|]+)$")
    return folderName ~= nil and liveFolders[folderName:lower()] == true
end

-- The game only finds exact phrases, so it searches for one word and the other words are checked here.
local function addDiskHits(manager, category, query, hitsById)
    local result = manager:SearchSongCategoryContent(category, query.longestWord)
    for idParameter, songParameter in pairs(result.m_songs) do
        local songId, song = toText(unwrap(idParameter)), unwrap(songParameter)
        if #query.words == 1 or containsAllWords(getSongInfo(songId, song).text, query.words) then
            hitsById[songId] = song
        end
    end
end

local function isRootFolder(category)
    local rootCategory = category:GetRootCategory()
    return not isUsable(rootCategory) or rootCategory:GetAddress() == category:GetAddress()
end

-- The folders recreate their own caches whenever a parent folder is opened, only the manager keeps every song.
local function forEachSongInFolder(manager, category, callback)
    local isRoot = isRootFolder(category)
    local folderId = toText(category:GetId())
    local idPrefix = isRoot and (folderId .. "|") or nil
    local pathPart = "/" .. folderId:gsub("\\", "/"):lower() .. "/"
    manager.m_songsCache:ForEach(function(idParameter, songParameter)
        local songId = toText(unwrap(idParameter))
        if isRoot and songId:sub(1, #idPrefix) ~= idPrefix then return end
        local song = unwrap(songParameter)
        if not isUsable(song) then return end
        if isRoot or getSongInfo(songId, song).path:find(pathPart, 1, true) then callback(songId, song) end
    end)
end

local function addLiveFolderHits(manager, query, hitsById)
    local liveCategories = {}
    if isLiveFolder(currentCategory) then
        liveCategories[1] = currentCategory
    else
        currentCategory.m_subCategoriesCache:ForEach(function(_, categoryParameter)
            local category = unwrap(categoryParameter)
            if isUsable(category) and isLiveFolder(category) then
                liveCategories[#liveCategories + 1] = category
            end
        end)
    end
    for _, category in ipairs(liveCategories) do addDiskHits(manager, category, query, hitsById) end
    return #liveCategories
end

local function addMemoryHits(manager, query, hitsById, statistics)
    forEachSongInFolder(manager, currentCategory, function(songId, song)
        statistics.songs = statistics.songs + 1
        if containsAllWords(getSongInfo(songId, song).text, query.words) then hitsById[songId] = song end
    end)
end

local function fileExists(path)
    local file = io.open(path, "rb")
    if not file then return false end
    file:close()
    return true
end

-- io.open cannot open paths with special characters on Windows, and built-in songs are not loose files.
local function isFileCheckable(songId, songPath)
    return songId:find("^custom|") ~= nil and not songPath:find("[\x80-\xFF]")
end

-- Returns nil if the time budget was used up before every song was checked.
local function findDeletedSongs(forEachSong, budgetMs)
    local songs = {}
    forEachSong(function(songId, song) songs[#songs + 1] = { id = songId, song = song } end)

    local checkStartTime = os.clock()
    local deletedSongs = {}
    for _, entry in ipairs(songs) do
        if budgetMs and (os.clock() - checkStartTime) * 1000 > budgetMs then return nil, #songs end
        local songPath = getSongInfo(entry.id, entry.song).path
        if isFileCheckable(entry.id, songPath) then
            if fileExists(songPath .. "/info.dat") then
                isFileCheckProven = true
            else
                deletedSongs[#deletedSongs + 1] = entry
            end
        end
    end
    -- Without a single success the song drive could be missing, and then nothing may be removed.
    if not isFileCheckProven then deletedSongs = {} end
    return deletedSongs, #songs
end

local function forgetSongs(manager, category, deletedSongs)
    for _, entry in ipairs(deletedSongs) do
        local owner = entry.song:GetOuter()
        if isUsable(owner) and owner:GetFullName():find("^SongCategory") then owner.m_songsCache:Remove(entry.id) end
        category.m_songsCache:Remove(entry.id)
        manager.m_songsCache:Remove(entry.id)
        songInfoById[entry.id] = nil
    end
end

-- Deleted and moved songs stay in the game's memory, so hits are only kept if their files still exist.
local function removeDeletedSongs(hits)
    local existing = {}
    for hitIndex, hit in ipairs(hits) do
        local songPath = toText(hit.song:GetPath())
        local isCheckable = hitIndex <= maxFileChecks and isFileCheckable(hit.id, songPath)
        if not isCheckable then
            existing[#existing + 1] = hit
        elseif fileExists(songPath .. "/info.dat") then
            isFileCheckProven = true
            existing[#existing + 1] = hit
        end
    end
    return isFileCheckProven and existing or hits
end

-- Hits with the exact phrase win, scattered words only count if the phrase is found nowhere.
local function preferExactPhrase(hits, query)
    if #query.words == 1 then return hits end
    local exactHits = {}
    for _, hit in ipairs(hits) do
        if getSongInfo(hit.id, hit.song).text:find(query.phrase, 1, true) then exactHits[#exactHits + 1] = hit end
    end
    return #exactHits > 0 and exactHits or hits
end

local function collectHits(manager, term, useDisk)
    local query = parseQuery(term)
    local hitsById = {}
    local statistics = { songs = 0, liveFolders = 0 }
    local memorySucceeded = not useDisk and tryRun("search in memory", function()
        addMemoryHits(manager, query, hitsById, statistics)
        statistics.liveFolders = addLiveFolderHits(manager, query, hitsById)
    end)
    if not memorySucceeded or (statistics.songs == 0 and statistics.liveFolders == 0) then
        hitsById = {}
        local diskSucceeded = tryRun("search on disk", function()
            addDiskHits(manager, currentCategory, query, hitsById)
        end)
        if not diskSucceeded then return nil end
    end

    local hits = {}
    for songId, song in pairs(hitsById) do hits[#hits + 1] = { id = songId, song = song } end
    local checkSucceeded, checkedHits = tryRun("check files", function() return removeDeletedSongs(hits) end)
    if checkSucceeded then hits = checkedHits end
    return preferExactPhrase(hits, query)
end

local function performSearch(term, useDisk)
    local manager = getSongsManager()
    if not manager or not isUsable(currentCategory) or not isUsable(songSelector) then return end

    diskSearchTerm = nil
    local hits = collectHits(manager, term, useDisk)
    if not hits or #hits == 0 then
        pcall(function() searchBox:SetText(FText("")) end)
        if not hits then
            setHint("Search failed")
        elseif useDisk then
            setHint(notOnDiskHint)
        else
            diskSearchTerm = term
            setHint(notInMemoryHint)
        end
        return
    end

    local category = getSearchCategory(manager)
    if not category then return end
    local fillSucceeded = tryRun("fill search category", function()
        category.m_songsCache:Empty()
        for _, hit in ipairs(hits) do category.m_songsCache:Add(hit.id, hit.song) end
    end)
    if not fillSucceeded or not loadOwnCategory(category) then return end

    isShowingResults = true
    keepFocusUntil = os.clock() + listSettleSeconds
    lastListSize = -1
    unfocusedPolls = 0
end

-- Reading the disk blocks the game, so the hint needs a moment to be drawn first.
local function runDiskAction(actionName, hint, action)
    isDiskBusy = true
    pcall(function() searchBox:SetText(FText("")) end)
    setHint(hint)
    runLater(hintPaintDelayMs, actionName, function()
        local actionSucceeded, actionError = pcall(action)
        isDiskBusy = false
        openedAt = os.clock()
        unfocusedPolls = 0
        if not actionSucceeded then
            setHint(actionName .. " failed")
            error(actionError)
        end
    end)
end

local function rescanSongs()
    local manager = getSongsManager()
    local rootCategory = currentCategory:GetRootCategory()
    if not isUsable(rootCategory) then rootCategory = currentCategory end

    songInfoById = {}
    -- A search on disk makes the game read every folder again. The term never matches, so there are no hits to copy.
    manager:SearchSongCategoryContent(rootCategory, "\n\n")
    local function forEachSong(callback) forEachSongInFolder(manager, rootCategory, callback) end
    local deletedSongs, songCount = findDeletedSongs(forEachSong)
    forgetSongs(manager, currentCategory, deletedSongs)
    songCount = songCount - #deletedSongs

    diskSearchTerm = nil
    isShowingResults = false
    loadOwnCategory(currentCategory)
    keepFocusUntil = os.clock() + listSettleSeconds
    lastListSize = -1
    setHint(songCount .. " songs found, " .. #deletedSongs .. " removed")
end

local function cleanOpenedFolder(openedCategory)
    if isSearchOpen or isShowingResults or isSongPreloadRunning() then return end
    if not isUsable(openedCategory) or not isUsable(currentCategory)
        or openedCategory:GetAddress() ~= currentCategory:GetAddress() then
        return
    end
    local manager = getSongsManager()
    local function forEachSong(callback)
        openedCategory.m_songsCache:ForEach(function(idParameter, songParameter)
            local song = unwrap(songParameter)
            if isUsable(song) then callback(toText(unwrap(idParameter)), song) end
        end)
    end
    local deletedSongs = findDeletedSongs(forEachSong, openFolderCheckBudgetMs)
    if not deletedSongs or #deletedSongs == 0 then return end

    forgetSongs(manager, openedCategory, deletedSongs)
    loadOwnCategory(openedCategory)
end

local function submitSearch()
    local textSucceeded, boxText = tryRun("Reading the text box", function() return toText(searchBox:GetText()) end)
    if not textSucceeded then
        closeSearch()
        return
    end
    local term = boxText:match("^%s*(.-)%s*$")
    if term == "" and diskSearchTerm then
        local repeatedTerm = diskSearchTerm
        runDiskAction("Search on disk", searchingDiskHint, function() performSearch(repeatedTerm, true) end)
    elseif term == "" then
        closeSearch()
    elseif isSongPreloadRunning() then
        waitingTerm = term
        pcall(function() searchBox:SetText(FText("")) end)
        setHint(loadingHint)
    else
        performSearch(term)
    end
end

local function moveToSongList()
    hideSearchBox()
    if isUsable(songSelector) then
        tryRun("RefocusSongSelector", function() songSelector:RefocusSongSelector() end)
    end
    releaseKeyboard()
end

local function toggleSearch()
    if isActionPending or isDiskBusy then return end
    if isSearchOpen then closeSearch() else openSearch() end
end

local function startRescan()
    if isActionPending or isDiskBusy then return end
    if isSongPreloadRunning() then
        return
    end
    if not isSearchOpen then openSearch() end
    if isSearchOpen then runDiskAction("Rescan", rescanHint, rescanSongs) end
end

-- The key must be released first, otherwise the refocused song list could react to it as well.
local function runAfterKeyRelease(actionName, action)
    if not isSearchOpen or isActionPending or isDiskBusy then return end
    isActionPending = true
    runLater(keyReleaseDelayMs, actionName, function()
        local actionSucceeded, actionError = pcall(function()
            if isSearchOpen then action() end
        end)
        isActionPending = false
        if not actionSucceeded then
            releaseKeyboard()
            error(actionError)
        end
    end)
end

local function pollOpenSearch()
    if not isSearchOpen or isActionPending or isDiskBusy then return end
    if not isUsable(searchBox) or not isUsable(songSelector) then
        isShowingResults = false
        releaseKeyboard()
        return
    end
    if waitingTerm and not isSongPreloadRunning() then
        local term = waitingTerm
        waitingTerm = nil
        performSearch(term)
        return
    end
    if os.clock() - openedAt < focusGraceSeconds then return end

    if os.clock() < keepFocusUntil then
        local sizeSucceeded, listSize = pcall(function() return songSelector.SongScrollBox:GetChildrenCount() end)
        if sizeSucceeded and listSize ~= lastListSize then
            lastListSize = listSize
            keepFocusUntil = os.clock() + listSettleSeconds
        end
    end

    local focusSucceeded, hasFocus = pcall(function() return searchBox:HasKeyboardFocus() end)
    if focusSucceeded and hasFocus then
        unfocusedPolls = 0
        return
    end
    -- The list grabs the focus while it is being filled, so the text box takes it back until the list is stable.
    if os.clock() < keepFocusUntil then
        pcall(function() searchBox:SetKeyboardFocus() end)
        return
    end
    unfocusedPolls = unfocusedPolls + 1
    -- Without focus nobody can type, so keeping the game input locked would leave the player stuck.
    if unfocusedPolls >= 3 then
        hideSearchBox()
        releaseKeyboard()
    end
end

loadConfig()

-- The widget classes are not loaded yet at mod start, so the hooks have to be retried.
LoopAsync(2000, function()
    local hookSucceeded = pcall(function()
        RegisterHook(loadCategoryPath, function(selfParameter, categoryParameter)
            if isLoadingOwnCategory then return end
            local category = unwrap(categoryParameter)
            if not isUsable(category) then return end
            hideSearchBox()
            isShowingResults = false
            releaseKeyboard()
            songSelector = unwrap(selfParameter)
            currentCategory = category
            runInGameThread("Create shortcut label", ensureShortcutLabel)
            runInGameThread("Folder check", function() cleanOpenedFolder(category) end)
        end)
    end)
    return hookSucceeded
end)

LoopAsync(2000, function()
    local hookSucceeded = pcall(function()
        RegisterHook(setSongPath, function()
            if not isSearchOpen then return end
            hideSearchBox()
            releaseKeyboard()
        end)
    end)
    return hookSucceeded
end)

RegisterLoadMapPreHook(function() tryRun("Level change", detachFromGame) end)

LoopAsync(pollIntervalMs, function()
    if isSearchOpen and not isPollPending then
        isPollPending = true
        ExecuteInGameThread(function()
            tryRun("Focus check", pollOpenSearch)
            isPollPending = false
        end)
    end
    return false
end)

RegisterKeyBind(Key.F, { ModifierKey.CONTROL }, function() runInGameThread("Toggle search", toggleSearch) end)
RegisterKeyBind(Key.F6, function() runInGameThread("Rescan", startRescan) end)
RegisterKeyBind(Key.DOWN_ARROW, function() runAfterKeyRelease("Move to song list", moveToSongList) end)
RegisterKeyBind(Key.RETURN, function() runAfterKeyRelease("Submit search", submitSearch) end)
RegisterKeyBind(Key.ESCAPE, function()
    if not isSearchOpen or isActionPending or isDiskBusy then return end
    runInGameThread("Close search", function()
        if isSearchOpen then closeSearch() end
    end)
end)
