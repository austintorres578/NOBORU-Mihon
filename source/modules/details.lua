Details = {}

-- trail of user actions in noboru.log ("[action]" lines), see Logger FILE_LEVEL
local trail = create_logger("action")

local status = "END"
local selectedManga = nil

local slider = CreateSlider()
local deleteFile = System.deleteFile
local doesFileExist = System.doesFileExist
local isCJK = IsCJK

local descriptionString = nil
local descriptionWordList = {}

local MANGA_COVER_CENTER_POINT = CreatePoint(140, 326 / 2 + 85)
local TOUCH_MODES = TOUCH_MODES
local DESCRIPTION_WIDTH = 670
local LINE_HEIGHT = 22

local chaptersMaxHeightOffset = 0
local descriptionMaxHeightOffset = 0

local fade = 0
local oldFade = 1

local crossIcon = Image:new(Graphics.loadImage("app0:assets/icons/cross.png"))
local menuIcon = Image:new(Graphics.loadImage("app0:assets/icons/menu.png"))
local sortIcons = {
	["N->1"] = Image:new(Graphics.loadImage("app0:assets/icons/sort-9-1.png")),
	["1->N"] = Image:new(Graphics.loadImage("app0:assets/icons/sort-1-9.png"))
}

local maxMangaNameTickerTimeMs = 0
local maxMangaNameOffset = 0
local maxChapterNameTickerTimeMs = 0
local maxChapterNameOffset = 0

local fadeTimer = Timer.new()
local mangaNameTickerTimer = Timer.new()
local chapterNameTickerTimer = Timer.new()

local is_notification_showed = false
local is_description_expanded = false
local is_chapter_list_loaded_offline = false

---`true` if chapter list was loaded from cache with not downloaded chapters hidden (`Settings.HideInOffline`)
local is_chapter_list_hidden_offline = false
local is_chapter_list_ready = false

local chaptersList = {}
local continueChapterNumber
local detailsSelector =
	Selector:new(
	-1,
	1,
	-3,
	3,
	function()
		return math.floor((slider.Y - 20 + 90) / 80)
	end
)

---Rows of chapters list that are shown on screen (filters and sorting applied)
---
---`chaptersView[row]` is index of chapter in `chaptersList`
local chaptersView = {}
local is_chapters_view_dirty = true
local chaptersViewBuiltForCount = -1
local chaptersViewDownloadsCount = -1

---Custom settings of selected manga (chapter sorting and filters), see `CuSettings`
local chapterSettings = nil

---Selection mode (select several chapters and apply action to all of them)
local is_selection_mode = false
local selectedChapters = {}
local selectedChaptersCount = 0
local selectionAnchor = nil

---Index (in `chaptersList`) of chapter that was highlighted when chapters menu was opened
local menuChapterIndex = nil

---Chapters menu filter options and names of custom settings they change
local CHAPTER_MENU_FILTERS = {
	FilterHideRead = "HideRead",
	FilterDownloaded = "DownloadedOnly",
	FilterStarred = "StarredOnly"
}

---@param section string
---@param key any
---@return string
---Gives localized string from `Language[Settings.Language][section][key]`, falls back to English and then to `key`
local function getText(section, key)
	local lang = Language[Settings.Language]
	return lang and lang[section] and lang[section][key] or Language.English[section] and Language.English[section][key] or tostring(key)
end

---@return '"1->N"' | '"N->1"'
---Gives chapter sorting for selected manga (custom or global)
local function getChapterSorting()
	local sorting = chapterSettings and chapterSettings.ChapterSorting
	if sorting == "1->N" or sorting == "N->1" then
		return sorting
	end
	return Settings.ChapterSorting
end

---@param name string
---@return boolean
---Checks if chapter filter `name` ("HideRead", "DownloadedOnly", "StarredOnly") is enabled for selected manga
local function isChapterFilterOn(name)
	if name == "DownloadedOnly" and selectedManga and selectedManga.ParserID == "IMPORTED" then
		return false
	end
	return chapterSettings ~= nil and chapterSettings[name] == "On"
end

---@return boolean
local function isAnyChapterFilterOn()
	return isChapterFilterOn("HideRead") or isChapterFilterOn("DownloadedOnly") or isChapterFilterOn("StarredOnly")
end

---Clears selected chapters
local function clearSelection()
	selectedChapters = {}
	selectedChaptersCount = 0
	selectionAnchor = nil
end

---Leaves selection mode
local function exitSelectionMode()
	is_selection_mode = false
	clearSelection()
end

---Rebuilds `chaptersView` from `chaptersList`
local function rebuildChaptersView()
	local hideRead = isChapterFilterOn("HideRead")
	local downloadedOnly = isChapterFilterOn("DownloadedOnly")
	local starredOnly = isChapterFilterOn("StarredOnly")
	local descending = getChapterSorting() == "N->1"
	local count = #chaptersList
	local view = {}
	for n = 1, count do
		local i = descending and count - n + 1 or n
		local chapter = chaptersList[i]
		local hidden = hideRead and Cache.isRead(chapter) or downloadedOnly and not ChapterSaver.check(chapter) or starredOnly and not Cache.isStarred(chapter)
		if not hidden then
			view[#view + 1] = i
		end
	end
	chaptersView = view
	chaptersViewBuiltForCount = count
	is_chapters_view_dirty = false
end

---Rebuilds `chaptersView` only when something that affects it has changed
local function updateChaptersView()
	local downloadsCount = -1
	if isChapterFilterOn("DownloadedOnly") then
		downloadsCount = #ChapterSaver.getDownloadingList()
	end
	if chaptersViewBuiltForCount ~= #chaptersList and is_selection_mode then
		clearSelection()
	end
	if is_chapters_view_dirty or chaptersViewBuiltForCount ~= #chaptersList or downloadsCount ~= chaptersViewDownloadsCount then
		chaptersViewDownloadsCount = downloadsCount
		rebuildChaptersView()
	end
end

---@param row integer | nil
---@return integer | nil
---Gives index in `chaptersList` of chapter shown in `row`
local function getChapterIndexByRow(row)
	return row and chaptersView[row]
end

---@param chapter table | nil
---@param value boolean
local function setChapterSelected(chapter, value)
	if chapter and (selectedChapters[chapter] == true) ~= value then
		selectedChapters[chapter] = value or nil
		selectedChaptersCount = selectedChaptersCount + (value and 1 or -1)
	end
end

---@param index integer | nil
---Selects / Deselects `chaptersList[index]`
local function toggleChapterSelection(index)
	local chapter = index and chaptersList[index]
	if chapter then
		setChapterSelected(chapter, not selectedChapters[chapter])
		selectionAnchor = chapter
	end
end

---@param index integer | nil
---Selects all shown chapters between last toggled chapter and `chaptersList[index]`
local function selectChaptersRange(index)
	local chapter = index and chaptersList[index]
	if not chapter then
		return
	end
	local anchorRow, currentRow
	for row = 1, #chaptersView do
		local c = chaptersList[chaptersView[row]]
		if c == selectionAnchor then
			anchorRow = row
		end
		if c == chapter then
			currentRow = row
		end
	end
	if anchorRow and currentRow then
		for row = math.min(anchorRow, currentRow), math.max(anchorRow, currentRow) do
			setChapterSelected(chaptersList[chaptersView[row]], true)
		end
		selectionAnchor = chapter
	else
		toggleChapterSelection(index)
	end
end

---@return table
---Gives list of selected chapters in reading order
local function getSelectedChapters()
	local list = {}
	for i = 1, #chaptersList do
		if selectedChapters[chaptersList[i]] then
			list[#list + 1] = chaptersList[i]
		end
	end
	return list
end

---Makes sure selected manga and its chapters are in cache, so bookmarks can be saved
local function prepareMangaCache()
	Cache.addManga(selectedManga, chaptersList)
	if not Cache.BookmarksLoaded(selectedManga) then
		Cache.loadBookmarks(selectedManga)
	end
end

---Recalculates everything that depends on read state of chapters
local function onReadStateChanged()
	is_chapters_view_dirty = true
	continueChapterNumber = nil
end

---@param chapters table
---@param isRead boolean
local function markChaptersRead(chapters, isRead)
	if #chapters > 0 then
		prepareMangaCache()
		Cache.setChaptersRead(selectedManga, chapters, isRead, chaptersList)
		onReadStateChanged()
	end
end

---@param chapters table
---@param isStarred boolean
local function starChapters(chapters, isStarred)
	if #chapters > 0 then
		prepareMangaCache()
		Cache.setChaptersStarred(selectedManga, chapters, isStarred)
		is_chapters_view_dirty = true
	end
end

---@param chapters table
---Downloads all `chapters` that are not downloaded yet
local function downloadChapters(chapters)
	if not Threads.netActionUnSafe(Network.isWifiEnabled) then
		Notifications.pushUnique(getText("SETTINGS", "NoConnection"))
		return
	end
	Cache.addManga(selectedManga, chaptersList)
	Cache.makeHistory(selectedManga)
	trail:warn("Download " .. #chapters .. " chapters of " .. tostring(selectedManga.Name))
	for i = 1, #chapters do
		local chapter = chapters[i]
		if not ChapterSaver.is_downloading(chapter) and not ChapterSaver.check(chapter) then
			ChapterSaver.downloadChapter(chapter, true)
		end
	end
end

---@param chapters table
---Cancels downloading and deletes saved `chapters`
local function deleteChapters(chapters)
	trail:warn("Delete " .. #chapters .. " chapters of " .. tostring(selectedManga and selectedManga.Name))
	ChapterSaver.stopList(chapters, true)
	for i = 1, #chapters do
		ChapterSaver.delete(chapters[i], true)
	end
	is_chapters_view_dirty = true
end

---Toggles chapter sorting of selected manga (stored as custom setting, "Default" if it matches global setting)
local function toggleChapterSorting()
	local newSorting = getChapterSorting() == "1->N" and "N->1" or "1->N"
	CuSettings.set(selectedManga, "ChapterSorting", newSorting == Settings.ChapterSorting and "Default" or newSorting)
	is_chapters_view_dirty = true
end

---@return table | nil
local function getMenuChapter()
	return menuChapterIndex and chaptersList[menuChapterIndex]
end

---@param key string
---@return string | nil
---Gives label for chapters menu option `key` (`nil` means use default label from Extra)
local function getChapterMenuLabel(key)
	local filter = CHAPTER_MENU_FILTERS[key]
	if filter then
		return getText("EXTRA", key) .. ": " .. getText("YORN", isChapterFilterOn(filter))
	elseif key == "ChapterToggleRead" then
		local chapter = getMenuChapter()
		return getText("EXTRA", chapter and Cache.isRead(chapter) and "MarkChapterUnread" or "MarkChapterRead")
	elseif key == "ChapterToggleStar" then
		local chapter = getMenuChapter()
		return getText("EXTRA", chapter and Cache.isStarred(chapter) and "UnstarChapter" or "StarChapter")
	elseif Language.English.EXTRA[key] then
		return getText("EXTRA", key)
	end
	return nil
end

---@param key string
---@return nil | '"stay"' | '"close"'
---Handles chapters menu option `key`, `nil` means option is handled by Extra itself
local function onChapterMenuAction(key)
	local chapter = getMenuChapter()
	if key == "ChapterToggleRead" then
		if chapter then
			markChaptersRead({chapter}, not Cache.isRead(chapter))
		end
		return "close"
	elseif key == "ChapterMarkPrevious" then
		if menuChapterIndex then
			local list = {}
			for i = 1, menuChapterIndex - 1 do
				list[#list + 1] = chaptersList[i]
			end
			markChaptersRead(list, true)
		end
		return "close"
	elseif key == "ChapterToggleStar" then
		if chapter then
			starChapters({chapter}, not Cache.isStarred(chapter))
		end
		return "close"
	elseif key == "SelectChapters" then
		is_selection_mode = true
		clearSelection()
		toggleChapterSelection(menuChapterIndex)
		return "close"
	elseif key == "MarkAllRead" then
		markChaptersRead(chaptersList, true)
		return "close"
	elseif key == "EditCategories" then
		LibraryUI.openMangaCategories(selectedManga)
		return "stay"
	elseif CHAPTER_MENU_FILTERS[key] then
		local filter = CHAPTER_MENU_FILTERS[key]
		CuSettings.set(selectedManga, filter, isChapterFilterOn(filter) and "Default" or "On")
		is_chapters_view_dirty = true
		return "stay"
	elseif key == "SelectAll" or key == "InvertSelection" then
		for row = 1, #chaptersView do
			local c = chaptersList[chaptersView[row]]
			setChapterSelected(c, key == "SelectAll" or not selectedChapters[c])
		end
		return "close"
	elseif key == "SelectionMarkRead" then
		markChaptersRead(getSelectedChapters(), true)
	elseif key == "SelectionMarkUnread" then
		markChaptersRead(getSelectedChapters(), false)
	elseif key == "SelectionStar" then
		starChapters(getSelectedChapters(), true)
	elseif key == "SelectionUnstar" then
		starChapters(getSelectedChapters(), false)
	elseif key == "SelectionDownload" then
		downloadChapters(getSelectedChapters())
	elseif key == "SelectionDelete" then
		deleteChapters(getSelectedChapters())
	elseif key ~= "ExitSelection" then
		return nil
	end
	exitSelectionMode()
	return "close"
end

---Opens chapters menu (Extra) with options for highlighted chapter, selection, filters and whole manga
local function openChaptersMenu()
	local imported = selectedManga.ParserID == "IMPORTED"
	local items = {}
	local function add(key)
		items[#items + 1] = key
	end
	if is_selection_mode then
		menuChapterIndex = nil
		add("SelectionMarkRead")
		add("SelectionMarkUnread")
		add("SelectionStar")
		add("SelectionUnstar")
		if not imported then
			add("SelectionDownload")
			add("SelectionDelete")
		end
		add("SelectAll")
		add("InvertSelection")
		add("ExitSelection")
	else
		menuChapterIndex = getChapterIndexByRow(detailsSelector.getSelected())
		if menuChapterIndex then
			add("ChapterToggleRead")
			add("ChapterMarkPrevious")
			add("ChapterToggleStar")
		end
		add("SelectChapters")
		if Shelf.check(selectedManga) then
			add("EditCategories")
		end
		add("MarkAllRead")
		add("ClearBookmarks")
		add("FilterHideRead")
		if not imported then
			add("FilterDownloaded")
		end
		add("FilterStarred")
		if not imported then
			if selectedManga.BrowserLink then
				add("OpenMangaInBrowser")
			end
			add("DownloadAll")
			add("RemoveAll")
			add("CancelAll")
			add("ResetCover")
		end
	end
	Extra.setChapters(
		selectedManga,
		chaptersList,
		nil,
		{
			Items = items,
			GetLabel = getChapterMenuLabel,
			OnAction = onChapterMenuAction
		}
	)
end

---Updates scrolling movement
local function updateScrolling()
	local selectedItem = detailsSelector.getSelected()
	if selectedItem ~= 0 then
		slider.Y = slider.Y + (selectedItem * 80 - (544 - chaptersMaxHeightOffset) / 2 - slider.Y) / 8
	end
	slider.Y = slider.Y + slider.V
	slider.V = slider.V / 1.12
	if math.abs(slider.V) < 0.1 then
		slider.V = 0
	end
	if slider.Y < -15 then
		slider.Y = -15
		slider.V = 0
	elseif slider.Y > (#chaptersView * 80 - 464 + chaptersMaxHeightOffset) then
		slider.Y = math.max(-15, #chaptersView * 80 - 464 + chaptersMaxHeightOffset)
		slider.V = 0
	end
end

local easingFunction = EaseInOutCubic

---Updates animation of fade in or out
local function updateAnimations()
	if status == "START" then
		fade = easingFunction(math.min((Timer.getTime(fadeTimer) / 500), 1))
	elseif status == "WAIT" then
		if fade == 0 then
			status = "END"
		end
		fade = 1 - easingFunction(math.min((Timer.getTime(fadeTimer) / 500), 1))
	end
	if Timer.getTime(mangaNameTickerTimer) > 3500 + maxMangaNameTickerTimeMs then
		Timer.reset(mangaNameTickerTimer)
	end
	if Timer.getTime(chapterNameTickerTimer) > 3500 + maxChapterNameTickerTimeMs then
		Timer.reset(chapterNameTickerTimer)
	end
	if ParserManager.check(chaptersList) then
		Loading.setStatus("WHITE", 580, 250)
	else
		Loading.setStatus("NONE")
	end
end

---Updates `chaptersMaxHeightOffset` depending on if description is expanded
local function updateMangaDescriptionMaxHeight()
	if #descriptionWordList > 0 then
		local linesCount = is_description_expanded and #descriptionWordList or math.min(2, #descriptionWordList)
		local finalOffset = linesCount * LINE_HEIGHT + LINE_HEIGHT + 10
		if linesCount ~= #descriptionWordList or linesCount > 2 then
			finalOffset = finalOffset + LINE_HEIGHT
			chaptersMaxHeightOffset = math.max(LINE_HEIGHT * 4 + 10, math.min(chaptersMaxHeightOffset + (math.min(LINE_HEIGHT * (linesCount + 2) + 10, 544 - 95) - chaptersMaxHeightOffset) / 8, math.min(LINE_HEIGHT * (#descriptionWordList + 2) + 10, 544 - 95)))
			if not is_description_expanded then
				descriptionMaxHeightOffset = descriptionMaxHeightOffset - descriptionMaxHeightOffset / 8
			end
		else
			chaptersMaxHeightOffset = finalOffset
		end
	else
		chaptersMaxHeightOffset = 0
	end
end

---@param newDescription string
---Updates `descriptionString` and `descriptionWordList`
---This function analizing `newDescription` and creates data to make something like `align-text:justify` on css
local function updateMangaDescription(newDescription)
	descriptionString = (newDescription or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local wordList = {}
	for word in descriptionString:gmatch("[^ ]+") do
		local newWord = ""
		for i = 1, #word do
			local s = string.sub(word, i, 1)
			if s ~= "" and isCJK(s) or s == "\n" then
				if newWord ~= "" then
					wordList[#wordList + 1] = newWord
					newWord = ""
				end
				wordList[#wordList + 1] = s
			else
				if s:match("[%.,]") then
					newWord = newWord .. s
					wordList[#wordList + 1] = newWord
					newWord = ""
				else
					newWord = newWord .. s
				end
			end
		end
		if newWord ~= "" then
			wordList[#wordList + 1] = newWord
		end
	end
	local lines = {}
	if #wordList > 0 then
		local w = 0
		lines[1] = {}
		for n = 1, #wordList do
			local word = wordList[n]
			local wordWidth = Font.getTextWidth(FONT16, word)
			if word == "\n" then
				w = 0
				lines[#lines].SpaceWidth = 4
				lines[#lines + 1] = {}
			elseif w + wordWidth + 4 > DESCRIPTION_WIDTH then
				w = wordWidth
				local spaceWidth = 0
				for i = 1, #lines[#lines] do
					spaceWidth = spaceWidth + lines[#lines][i].Width
				end
				spaceWidth = (DESCRIPTION_WIDTH - spaceWidth) / #lines[#lines]
				lines[#lines].SpaceWidth = spaceWidth
				lines[#lines + 1] = {}
			else
				w = w + wordWidth + 4
			end
			if word ~= "\n" then
				lines[#lines][#lines[#lines] + 1] = {Word = word, Width = wordWidth}
			end
		end
		lines[#lines].SpaceWidth = 4
	end
	descriptionWordList = lines
end

---Updates `chaptersList` when it's ready
local function updateChaptersList()
	if not is_chapter_list_loaded_offline and not ParserManager.check(chaptersList) then
		if #chaptersList > 0 then
			if Cache.isCached(chaptersList[1].Manga) then
				is_chapter_list_loaded_offline = true
				Cache.saveChapters(chaptersList[1].Manga, chaptersList)
			end
			local manga = chaptersList[1].Manga
			if manga.NewImageLink and not CustomCovers.hasCustomCover(manga) and manga.NewImageLink ~= selectedManga.ImageLink then
				local cover_path = "ux0:data/noboru/cache/" .. Cache.getKey(selectedManga) .. "/cover.image"
				if doesFileExist(cover_path) then
					deleteFile(cover_path)
				end
				selectedManga.ImageLink = manga.NewImageLink
				selectedManga.ImageDownload = nil
				collectgarbage("collect")
			end
		end
	end
	if not is_chapter_list_ready and not ParserManager.check(chaptersList) then
		is_chapter_list_ready = true
		if Settings.LoadSummary then
			updateMangaDescription(chaptersList.Description or "")
		else
			updateMangaDescription("")
		end
	end
end

---Sets Continue button to latest read chapter in given `Manga`
local function updateContinueChapterNumber()
	if AppMode == MENU and not continueChapterNumber and not ParserManager.check(chaptersList) then
		continueChapterNumber = 0
		if #chaptersList > 0 then
			chaptersList[1].Manga.Counter = #chaptersList
			local latestChapter = Cache.getLatestBookmark(selectedManga)
			for i = 1, #chaptersList do
				local key = chaptersList[i].Link:gsub("%p", "")
				if latestChapter == key then
					local bookmark = Cache.getBookmark(chaptersList[i])
					if bookmark == true then
						continueChapterNumber = i + 1
						if not chaptersList[continueChapterNumber] then
							continueChapterNumber = i
						end
						chaptersList[1].Manga.Counter = #chaptersList - i
					else
						continueChapterNumber = i
						chaptersList[1].Manga.Counter = #chaptersList - i + 1
					end
					break
				end
			end
			-- Chapter list loaded offline can be missing not downloaded chapters, statistics would be wrong
			if not is_chapter_list_hidden_offline then
				LibraryView.setStats(selectedManga, chaptersList[1].Manga.Counter, #chaptersList)
			end
			if continueChapterNumber > 0 then
				local continueChapterName = chaptersList[continueChapterNumber].Name or ("Chapter " .. continueChapterNumber)
				maxChapterNameTickerTimeMs = 25 * string.len(continueChapterName)
				maxChapterNameOffset = math.max(Font.getTextWidth(FONT16, continueChapterName) - 220, 0)
				Timer.reset(chapterNameTickerTimer)
			end
		end
	end
	if Extra.doesBookmarksUpdate() then
		continueChapterNumber = nil
		is_chapters_view_dirty = true
	end
end

---@param manga table
---Sets `manga` to details
function Details.setManga(manga)
	if manga then
		trail:warn("Open manga: " .. tostring(manga.ParserID) .. ", " .. tostring(manga.Name))
		selectedManga = manga
		status = "START"
		oldFade = 1
		slider.Y = -50

		maxMangaNameTickerTimeMs = 50 * string.len(manga.Name)
		maxMangaNameOffset = math.max(Font.getTextWidth(BONT30, manga.Name) - 960 + 88 + 88 + 88, 0)

		chaptersList = {}
		detailsSelector:resetSelected()

		chapterSettings = CuSettings.load(selectedManga)
		chaptersView = {}
		is_chapters_view_dirty = true
		menuChapterIndex = nil
		exitSelectionMode()

		if Cache.isCached(selectedManga) and not Cache.BookmarksLoaded(selectedManga) then
			Cache.loadBookmarks(selectedManga)
		elseif Shelf.check(selectedManga) then
			Cache.addManga(selectedManga, chaptersList)
		end

		continueChapterNumber = nil

		if Threads.netActionUnSafe(Network.isWifiEnabled) and GetParserByID(manga.ParserID) then
			ParserManager.getChaptersAsync(manga, chaptersList)
			is_chapter_list_loaded_offline = false
			is_chapter_list_hidden_offline = false
		else
			chaptersList = Cache.loadChapters(manga)
			is_chapter_list_loaded_offline = true
			is_chapter_list_hidden_offline = Settings.HideInOffline == true
		end
		is_chapter_list_ready = false
		is_notification_showed = false
		is_description_expanded = false

		descriptionWordList = {}
		descriptionMaxHeightOffset = 0

		Timer.reset(fadeTimer)
		Timer.reset(mangaNameTickerTimer)
	end
end

---Adds / Removes Manga from library
local function addToLibrary()
	if Shelf.check(selectedManga) then
		trail:warn("Remove from library: " .. tostring(selectedManga.Name))
		Shelf.removeManga(selectedManga)
		Notifications.push(Language[Settings.Language].NOTIFICATIONS.REMOVED_FROM_LIBRARY)
	else
		trail:warn("Add to library: " .. tostring(selectedManga.Name))
		Shelf.addManga(selectedManga)
		Cache.addManga(selectedManga)
		Notifications.push(Language[Settings.Language].NOTIFICATIONS.ADDED_TO_LIBRARY)
		if Categories.count() > 0 then
			LibraryUI.openMangaCategories(selectedManga)
		end
	end
end

---@param item integer
---Download / Stop Download / Delete `chapterList[item]` Chapter
local function downloadChapter(item)
	local is_wifi_enabled = Threads.netActionUnSafe(Network.isWifiEnabled)
	item = chaptersList[item]
	if item then
		Cache.addManga(selectedManga, chaptersList)
		Cache.makeHistory(selectedManga)
		if not ChapterSaver.check(item) then
			if ChapterSaver.is_downloading(item) then
				trail:warn("Stop download: " .. tostring(item.Name))
				ChapterSaver.stop(item)
			elseif is_wifi_enabled then
				trail:warn("Download: " .. tostring(selectedManga.Name) .. ", " .. tostring(item.Name))
				ChapterSaver.downloadChapter(item)
			else
				Notifications.pushUnique(Language[Settings.Language].SETTINGS.NoConnection)
			end
		else
			trail:warn("Delete download: " .. tostring(selectedManga.Name) .. ", " .. tostring(item.Name))
			ChapterSaver.delete(item)
			is_chapters_view_dirty = true
		end
	end
end

---@param item integer
---Opens Reader and loads `chapterList` and `item` chapter in
local function readChapter(item)
	if chaptersList[item] then
		Catalogs.shrink()
		Cache.addManga(selectedManga, chaptersList)
		Cache.makeHistory(selectedManga)
		Reader.load(chaptersList, item)
		AppMode = READER
		continueChapterNumber = nil
		is_chapters_view_dirty = true
	end
end

---@param oldPad table
---@param pad table
---@param oldTouch table
---@param touch table
---Updates input for Details menu
function Details.input(oldPad, pad, oldTouch, touch)
	if status == "START" then
		local oldTouchMode = TOUCH_MODES.MODE
		if TOUCH_MODES.MODE == TOUCH_MODES.NONE and touch.x and touch.x > 240 then
			TOUCH_MODES.MODE = TOUCH_MODES.READ
			TouchSliderStart(slider, touch)
		elseif TOUCH_MODES.MODE ~= TOUCH_MODES.NONE and not touch.x then
			if TOUCH_MODES.MODE == TOUCH_MODES.READ and oldTouch.x then
				if oldTouch.x > 320 and oldTouch.x < 955 and oldTouch.y > 90 + chaptersMaxHeightOffset then
					local id = getChapterIndexByRow(math.floor((slider.Y + oldTouch.y - 20 - chaptersMaxHeightOffset) / 80))
					if is_selection_mode then
						toggleChapterSelection(id)
					elseif oldTouch.x < 866 or selectedManga.ParserID == "IMPORTED" then
						readChapter(id)
					else
						downloadChapter(id)
					end
				elseif oldTouch.x > 270 and oldTouch.x < 960 and oldTouch.y > 90 and oldTouch.y <= 90 + chaptersMaxHeightOffset then
					is_description_expanded = not is_description_expanded
				end
			end
			if TOUCH_MODES.MODE == TOUCH_MODES.SLIDE then
				TouchSliderRelease(slider)
			end
			TOUCH_MODES.MODE = TOUCH_MODES.NONE
		end
		local is_description_scrollable = not (is_description_expanded and #descriptionWordList >= 13)
		if is_description_scrollable then
			detailsSelector:input(#chaptersView, oldPad, pad, touch.x)
		else
			if Controls.check(pad, SCE_CTRL_UP) then
				descriptionMaxHeightOffset = math.max(descriptionMaxHeightOffset - 3, 0)
			elseif Controls.check(pad, SCE_CTRL_DOWN) then
				descriptionMaxHeightOffset = math.min(descriptionMaxHeightOffset + 3, math.max(0, #descriptionWordList * LINE_HEIGHT - (544 - 95 - 24 - 24 - 10)))
			end
		end
		if oldTouch.x and not touch.x then
			if oldTouch.x > 20 and oldTouch.x < 260 and oldTouch.y > 416 and oldTouch.y < 475 then
				addToLibrary()
			elseif oldTouch.x > 20 and oldTouch.x < 260 and oldTouch.y > 480 then
				if continueChapterNumber and not is_selection_mode then
					readChapter(continueChapterNumber > 0 and continueChapterNumber or 1)
				end
			elseif oldTouch.x > 960 - 88 and oldTouch.y < 90 and is_chapter_list_ready and oldTouchMode == TOUCH_MODES.READ then
				openChaptersMenu()
			elseif oldTouch.x > 960 - 88 - 88 and oldTouch.y < 90 and oldTouchMode == TOUCH_MODES.READ then
				toggleChapterSorting()
			end
		elseif Controls.check(pad, SCE_CTRL_TRIANGLE) and not Controls.check(oldPad, SCE_CTRL_TRIANGLE) then
			addToLibrary()
		elseif is_description_scrollable and Controls.check(pad, SCE_CTRL_CROSS) and not Controls.check(oldPad, SCE_CTRL_CROSS) then
			local id = getChapterIndexByRow(detailsSelector.getSelected())
			if is_selection_mode then
				toggleChapterSelection(id)
			else
				readChapter(id)
			end
		elseif Controls.check(pad, SCE_CTRL_CIRCLE) and not Controls.check(oldPad, SCE_CTRL_CIRCLE) or (touch.x and not oldTouch.x and touch.x < 88 and touch.y < 90) then
			if is_selection_mode then
				exitSelectionMode()
			else
				trail:warn("Close manga")
				status = "WAIT"
				Loading.setStatus("NONE")
				ParserManager.remove(chaptersList)
				Timer.reset(fadeTimer)
				oldFade = fade
			end
		elseif is_description_scrollable and Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldPad, SCE_CTRL_SQUARE) and (is_selection_mode or selectedManga.ParserID ~= "IMPORTED") then
			local id = getChapterIndexByRow(detailsSelector.getSelected())
			if is_selection_mode then
				selectChaptersRange(id)
			else
				downloadChapter(id)
			end
		elseif Controls.check(pad, SCE_CTRL_SELECT) and not Controls.check(oldPad, SCE_CTRL_SELECT) then
			if continueChapterNumber and not is_selection_mode then
				readChapter(continueChapterNumber > 0 and continueChapterNumber or 1)
			end
		elseif Controls.check(pad, SCE_CTRL_START) and not Controls.check(oldPad, SCE_CTRL_START) and is_chapter_list_ready then
			openChaptersMenu()
		elseif Controls.check(pad, SCE_CTRL_RTRIGGER) and not Controls.check(oldPad, SCE_CTRL_RTRIGGER) and is_chapter_list_ready then
			toggleChapterSorting()
		elseif Controls.check(pad, SCE_CTRL_LTRIGGER) and not Controls.check(oldPad, SCE_CTRL_LTRIGGER) and is_chapter_list_ready then
			is_description_expanded = not is_description_expanded
		end
		local newItemID = 0
		if TOUCH_MODES.MODE == TOUCH_MODES.READ then
			if math.abs(slider.V) > 0.1 or math.abs(touch.y - slider.TouchY) > 10 then
				TOUCH_MODES.MODE = TOUCH_MODES.SLIDE
			else
				if oldTouch.x and oldTouch.x > 320 and oldTouch.x < 900 and oldTouch.y > 90 + chaptersMaxHeightOffset then
					local id = getChapterIndexByRow(math.floor((slider.Y - 20 + oldTouch.y - chaptersMaxHeightOffset) / 80))
					if id and chaptersList[id] then
						newItemID = id
					end
				end
			end
		elseif TOUCH_MODES.MODE == TOUCH_MODES.SLIDE then
			if touch.x and oldTouch.x then
				TouchSliderMove(slider, oldTouch, touch)
			end
		end
		if slider.ItemID > 0 and newItemID > 0 and slider.ItemID ~= newItemID then
			TOUCH_MODES.MODE = TOUCH_MODES.SLIDE
		else
			slider.ItemID = newItemID
		end
	end
end

---Updates Animations and Events for Details menu
function Details.update()
	if status ~= "END" then
		updateAnimations()
		updateMangaDescriptionMaxHeight()
		updateChaptersView()
		updateScrolling()
		updateChaptersList()
		updateContinueChapterNumber()
	end
end

---Draws Details menu
function Details.draw()
	if status ~= "END" then
		local M = oldFade * fade
		local Alpha = 255 * M

		local backgroundColor = Color.new(0, 0, 0, Alpha)
		local textColor = Color.new(255, 255, 255, Alpha)
		local secondTextColor = Color.new(128, 128, 128, Alpha)
		local addMangaButtonColor = Color.new(42, 47, 78, Alpha)
		local removeMangaButtonColor = Color.new(137, 30, 43, Alpha)
		local continueButtonColor = Color.new(19, 76, 76, Alpha)

		Graphics.fillRect(20, 260, 90, 544, backgroundColor)
		local start = math.max(1, math.floor(slider.Y / 80) + 1)
		local shift = (1 - M) * 544
		local y = shift - slider.Y + start * 80 + chaptersMaxHeightOffset
		local color, text = addMangaButtonColor, Language[Settings.Language].DETAILS.ADD_TO_LIBRARY

		if Shelf.check(selectedManga) then
			color = removeMangaButtonColor
			text = Language[Settings.Language].DETAILS.REMOVE_FROM_LIBRARY
		end
		Graphics.fillRect(20, 260, shift + 416, shift + 475, color)
		Font.print(FONT20, 140 - Font.getTextWidth(FONT20, text) / 2, shift + 444 - Font.getTextHeight(FONT20, text) / 2, text, textColor)
		if continueChapterNumber then
			if #chaptersList > 0 then
				Graphics.fillRect(30, 250, shift + 480, shift + 539, continueButtonColor)
				local continueButtonText = Language[Settings.Language].DETAILS.START
				local chapterName
				local dy = 0
				if continueChapterNumber > 0 and chaptersList[continueChapterNumber] and (continueChapterNumber == 1 and Cache.getBookmark(chaptersList[continueChapterNumber]) or continueChapterNumber ~= 1) then
					continueButtonText = Language[Settings.Language].DETAILS.CONTINUE
					dy = -10
					chapterName = chaptersList[continueChapterNumber].Name or ("Chapter " .. continueChapterNumber)
				end
				local continueButtonTextWidth = Font.getTextWidth(FONT20, continueButtonText)
				local continueButtonTextHeight = Font.getTextHeight(FONT20, continueButtonText)
				Font.print(FONT20, 140 - continueButtonTextWidth / 2, shift + 505 - continueButtonTextHeight / 2 + dy, continueButtonText, textColor)
				if chapterName then
					continueButtonTextWidth = math.min(Font.getTextWidth(FONT16, chapterName), 220)
					local chapterNameTickerX = maxChapterNameOffset * math.min(math.max(0, Timer.getTime(chapterNameTickerTimer) - 1500), maxChapterNameTickerTimeMs) / maxChapterNameTickerTimeMs
					Font.print(FONT16, 140 - continueButtonTextWidth / 2 - chapterNameTickerX, shift + 505 - continueButtonTextHeight / 2 + 18, chapterName, textColor)
				end
				Graphics.fillRect(20, 30, shift + 480, shift + 539, continueButtonColor)
				Graphics.fillRect(250, 260, shift + 480, shift + 539, continueButtonColor)
			end
		end
		Graphics.fillRect(0, 20, 90, 544, backgroundColor)
		if continueChapterNumber and #chaptersList > 0 then
			Graphics.drawImage(0, shift + 472, ButtonsIcons.Select.e)
		end
		Graphics.drawImageExtended(20, shift + 420, ButtonsIcons.Triangle.e, 0, 0, 16, 16, 0, 1, 1)
		DrawDetailsManga(MANGA_COVER_CENTER_POINT.x, MANGA_COVER_CENTER_POINT.y + 544 * (1 - M), selectedManga, 326 / MANGA_HEIGHT)
		Graphics.fillRect(260, 890 - 18, 90, 95, backgroundColor)
		Graphics.fillRect(260, 890 - 18, 95 + chaptersMaxHeightOffset, 544, backgroundColor)
		local listCount = #chaptersView
		for n = start, math.min(listCount, start + 8) do
			if y + 80 > 95 + chaptersMaxHeightOffset then
				local i = chaptersView[n]
				if Cache.isStarred(chaptersList[i]) then
					Graphics.fillRect(264, 269, y + 8, y + 72, Color.new(255, 196, 0, Alpha))
				end
				local bookmark = Cache.getBookmark(chaptersList[i])
				if bookmark ~= nil and bookmark ~= true then
					Font.print(FONT16, 290, y + 44, Language[Settings.Language].DETAILS.PAGE .. bookmark, textColor)
					Font.print(BONT16, 290, y + 14, chaptersList[i].Name or ("Chapter " .. i), textColor)
				elseif bookmark == true then
					Font.print(FONT16, 290, y + 44, Language[Settings.Language].DETAILS.DONE, secondTextColor)
					Font.print(BONT16, 290, y + 14, chaptersList[i].Name or ("Chapter " .. i), secondTextColor)
				else
					Font.print(BONT16, 290, y + 28, chaptersList[i].Name or ("Chapter " .. i), textColor)
				end
			end
			y = y + 80
			if y > 544 then
				break
			end
		end
		Graphics.fillRect(890 - 18, 955, 90, 95, backgroundColor)
		Graphics.fillRect(890 - 18, 955, 95 + chaptersMaxHeightOffset, 544, backgroundColor)
		y = shift - slider.Y + start * 80 + chaptersMaxHeightOffset
		for n = start, math.min(listCount, start + 8) do
			if y + 80 > 95 + chaptersMaxHeightOffset then
				local i = chaptersView[n]
				if is_selection_mode and selectedChapters[chaptersList[i]] then
					Graphics.fillRect(270, 945, y, y + 79, Color.new(66, 135, 245, 90 * M))
				end
				if selectedManga.ParserID ~= "IMPORTED" then
					if ChapterSaver.check(chaptersList[i]) then
						Graphics.drawImage(920 - 14 - 18, y + 40 - 12, crossIcon.e)
					else
						local chapterDownloadInfo = ChapterSaver.is_downloading(chaptersList[i])
						if chapterDownloadInfo then
							local downloadProgressPercentageText = "0%"
							if chapterDownloadInfo.page_count and chapterDownloadInfo.page_count > 0 then
								downloadProgressPercentageText = math.ceil(100 * chapterDownloadInfo.page / chapterDownloadInfo.page_count) .. "%"
							end
							local width = Font.getTextWidth(FONT20, downloadProgressPercentageText)
							Font.print(FONT20, 920 - width / 2 - 18, y + 26, downloadProgressPercentageText, COLOR_WHITE)
						else
							Graphics.drawImage(920 - 14 - 18, y + 40 - 12, DownloadIcon.e)
						end
					end
				end
				if i == slider.ItemID then
					Graphics.fillRect(270, 945, y, y + 79, Color.new(255, 255, 255, 24 * M))
				end
			end
			y = y + 80
		end
		if status == "START" and #chaptersList == 0 and not ParserManager.check(chaptersList) and not is_notification_showed then
			is_notification_showed = true
			Notifications.push(Language[Settings.Language].WARNINGS.NO_CHAPTERS)
		end
		if #chaptersView == 0 and #chaptersList > 0 and not ParserManager.check(chaptersList) then
			local hiddenText = getText("DETAILS", "ALL_CHAPTERS_HIDDEN")
			Font.print(FONT16, (270 + 940) / 2 - Font.getTextWidth(FONT16, hiddenText) / 2, shift + 95 + chaptersMaxHeightOffset + 40, hiddenText, secondTextColor)
		end
		local item = detailsSelector.getSelected()
		if item ~= 0 then
			y = shift - slider.Y + item * 80 + chaptersMaxHeightOffset
			if y + 80 > 95 + chaptersMaxHeightOffset then
				local SELECTED_RED = Color.new(255, 255, 255, 100 * M * math.abs(math.sin(Timer.getTime(GlobalTimer) / 500)))
				local ks = math.ceil(2 * math.sin(Timer.getTime(GlobalTimer) / 100))
				for i = ks, ks + 1 do
					Graphics.fillEmptyRect(272 + i, 950 - i, y + i + 2, y + 75 - i + 1, Color.new(255, 0, 51))
					Graphics.fillEmptyRect(272 + i, 950 - i, y + i + 2, y + 75 - i + 1, SELECTED_RED)
				end
				if selectedManga.ParserID ~= "IMPORTED" then
					Graphics.drawImage(929 - ks, y + 5 + ks, ButtonsIcons.Square.e)
				end
			end
		end
		if #descriptionWordList > 0 and chaptersMaxHeightOffset > 0 then
			local descriptionLinesCount = is_description_expanded and #descriptionWordList or math.min(2, #descriptionWordList)
			if descriptionLinesCount ~= #descriptionWordList or descriptionLinesCount > 2 then
				Graphics.fillRect(260, 955, 95, 95 + chaptersMaxHeightOffset - LINE_HEIGHT - 10, backgroundColor)
			else
				Graphics.fillRect(260, 955, 95, 95 + chaptersMaxHeightOffset, backgroundColor)
			end
			local descriptionYOffset = 95 - descriptionMaxHeightOffset
			Font.print(BONT16, (270 + 940) / 2 - Font.getTextWidth(BONT16, Language[Settings.Language].DETAILS.SUMMARY) / 2, descriptionYOffset, Language[Settings.Language].DETAILS.SUMMARY, textColor)
			descriptionYOffset = descriptionYOffset + LINE_HEIGHT
			for i = 1, #descriptionWordList do
				if descriptionYOffset + LINE_HEIGHT >= 95 then
					local line = descriptionWordList[i]
					local x = 270
					for j = 1, #line do
						Font.print(FONT16, x, descriptionYOffset, line[j].Word, textColor)
						x = x + line.SpaceWidth + line[j].Width
					end
				end
				descriptionYOffset = descriptionYOffset + LINE_HEIGHT
				if descriptionLinesCount ~= #descriptionWordList or descriptionLinesCount > 2 then
					if descriptionYOffset >= 95 + chaptersMaxHeightOffset - LINE_HEIGHT - 10 then
						break
					end
				end
			end
			if descriptionLinesCount ~= #descriptionWordList or descriptionLinesCount > 2 then
				Graphics.fillRect(260, 955, 95 + chaptersMaxHeightOffset - LINE_HEIGHT - 10, 95 + chaptersMaxHeightOffset, backgroundColor)
				if descriptionLinesCount ~= #descriptionWordList then
					Font.print(BONT16, (270 + 940) / 2 - (Font.getTextWidth(BONT16, Language[Settings.Language].DETAILS.EXPAND) + 32) / 2, 95 + chaptersMaxHeightOffset - LINE_HEIGHT - 10, Language[Settings.Language].DETAILS.EXPAND, textColor)
					Graphics.drawImage(math.ceil((270 + 940) / 2 + Font.getTextWidth(BONT16, Language[Settings.Language].DETAILS.EXPAND) / 2 + 4), 95 + chaptersMaxHeightOffset - LINE_HEIGHT - 10, ButtonsIcons.L.e, textColor)
				elseif descriptionLinesCount > 2 then
					Font.print(BONT16, (270 + 940) / 2 - (Font.getTextWidth(BONT16, Language[Settings.Language].DETAILS.SHRINK) + 32) / 2, 95 + chaptersMaxHeightOffset - LINE_HEIGHT - 10, Language[Settings.Language].DETAILS.SHRINK, textColor)
					Graphics.drawImage(math.ceil((270 + 940) / 2 + Font.getTextWidth(BONT16, Language[Settings.Language].DETAILS.SHRINK) / 2 + 4), 95 + chaptersMaxHeightOffset - LINE_HEIGHT - 10, ButtonsIcons.L.e, textColor)
				end
			end
		end
		Graphics.fillRect(88, 960 - 88 - 88, 0, 90, backgroundColor)
		local mangaNameTickerX = maxMangaNameOffset * math.min(math.max(0, Timer.getTime(mangaNameTickerTimer) - 1500), maxMangaNameTickerTimeMs) / maxMangaNameTickerTimeMs
		Font.print(BONT30, 88 - mangaNameTickerX, 70 * M - 63, selectedManga.Name, textColor)
		if is_selection_mode then
			Font.print(FONT16, 88, 70 * M - 22, string.format(getText("DETAILS", "SELECTED_COUNT"), selectedChaptersCount), Color.new(66, 135, 245, Alpha))
		elseif isAnyChapterFilterOn() then
			Font.print(FONT16, 88, 70 * M - 22, string.format(getText("DETAILS", "FILTERED_COUNT"), #chaptersView, #chaptersList), Color.new(255, 196, 0, Alpha))
		else
			Font.print(FONT16, 88, 70 * M - 22, selectedManga.RawLink, secondTextColor)
		end
		Graphics.fillRect(0, 88, 0, 90, backgroundColor)
		Graphics.drawImage(32, 90 * M - 50 - 12, BackIcon.e, COLOR_WHITE)
		Graphics.fillRect(960 - 88 - 88, 960, 0, 90, backgroundColor)
		if sortIcons[getChapterSorting()] then
			Graphics.drawImage(960 - 88 - 32 - 24, 33, sortIcons[getChapterSorting()].e, textColor)
			Graphics.drawImage(960 - 88 - 32 - 24, 5 - (1 - M) * 32, ButtonsIcons.R.e)
		end
		if is_chapter_list_ready then
			Graphics.drawImage(960 - 32 - 24, 33, menuIcon.e, textColor)
			Graphics.drawImage(960 - 32 - 24 - 20, 5 - (1 - M) * 32, ButtonsIcons.Start.e)
		end
		Graphics.fillRect(955, 960, 90, 544, backgroundColor)
		if status == "START" and #chaptersView > 5 then
			local h = #chaptersView * 80 / 454
			Graphics.fillRect(955, 960, 90 + (slider.Y + 20) / h, 90 + (slider.Y + 464) / h, COLOR_GRAY)
		end
	end
end

---@return '"START"' | '"WAIT"' | '"END"'
---Gives status of Details menu
function Details.getStatus()
	return status
end

---@return number
---Gives fade
function Details.getFade()
	return fade * oldFade
end

---@return table
---Gives `seletctedManga` loaded in Details menu
function Details.getManga()
	return selectedManga
end
