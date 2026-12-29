Catalogs = {}
Panels = {}

-- trail of user actions in noboru.log ("[action]" lines), see Logger FILE_LEVEL
local trail = create_logger("action")

local slider = CreateSlider()
local TOUCH_MODES = TOUCH_MODES

local doesFileExist = System.doesFileExist
local doesDirExist = System.doesDirExist
local listDirectory = System.listDirectory
local abs = math.abs
local ceil = math.ceil
local floor = math.floor
local max = math.max
local min = math.min
local copyFile = CopyFile

local currentParser = nil
local touchTimer = Timer.new()

local status = "CATALOGS"
local keyboardMode = "NONE"
local downloadBarValue = 0

local downloadedImages = {}
local page = 1
local currentMangaList = {}
local parsersList = {}

---Height of bar with category tabs, search and filters info above library grid
local LIBRARY_HEADER_HEIGHT = 40

---Signature of library view `currentMangaList` was built for (see `LibraryView.getSignature`)
local librarySignature = nil

---Category tabs `{{ID, Name, Count}...}` from last library build
local libraryTabs = {}

---Horizontal scroll of category tabs and tab rectangles from last draw `{{X1, X2, ID}...}`
local libraryTabsOffset = 0
local libraryTabRects = {}

---Library statistics progress `{Ready, Total}`
local libraryStatsReady, libraryStatsTotal = 0, 0

---Was bar above library grid shown in previous frame (grid is moved when it appears or disappears)
local was_library_header_shown = false

---Covers of manga that left library list while their Details were opened `{manga...}` (freed after Details are closed)
local detailsKeptCovers = {}

---@return boolean
---Checks if bar above library grid is shown
local function isLibraryHeaderShown()
	-- Progress of statistics counting isn't a reason to show bar (bar would vanish when counting is done and grid would jump)
	return status == "LIBRARY" and (#libraryTabs > 0 or LibraryView.isAnyFilterOn() or LibraryView.getSearch() ~= "")
end

---@return number
---Gives smallest scroll position of manga grid (negative when grid is moved down by library header)
local function getGridTop()
	return isLibraryHeaderShown() and -LIBRARY_HEADER_HEIGHT or 0
end

local chaptersFolderSize
local cacheFolderSize
local sure_clear_library
local sure_clear_chapters
local sure_clear_all_cache
local sure_clear_cache
local manga_load_status = 0

local smilesList = {"ಥ_ಥ", "ಠ_ಠ", "ヽ(`Д´)ﾉ", "ఠ౬ఠ", "°Д°", "(ó﹏ò｡)", "(╥﹏╥)", "(⊙_⊙)", "(✖╭╮✖)", "ʘ‿ʘ", "(￣ω￣)", "(´• ω •`) ♡", "(⌒_⌒;)", "( ╥ω╥ )", "(✧∀✧)/", "	╰( ͡° ͜ʖ ͡° )つ──☆*:・ﾟ"}
local smile = nil

local mangaSelector =
	Selector:new(
	-4,
	4,
	-1,
	1,
	function()
		return max(1, floor((slider.Y - 20) / (MANGA_HEIGHT + 12)) * 4 + 1)
	end
)

local parserSelector =
	Selector:new(
	-1,
	1,
	-3,
	3,
	function()
		return max(1, floor((slider.Y - 10) / 75))
	end
)

local downloadSelector =
	Selector:new(
	-1,
	1,
	-3,
	3,
	function()
		return max(1, floor((slider.Y - 10) / 75))
	end
)

local settingSelector =
	Selector:new(
	-1,
	1,
	-3,
	3,
	function()
		return max(1, floor((slider.Y - 10) / 75))
	end
)

local importSelector =
	Selector:new(
	-1,
	1,
	-3,
	3,
	function()
		return max(1, floor((slider.Y - 10) / 75))
	end
)

local updatesSelector =
	Selector:new(
	-1,
	1,
	-3,
	3,
	function()
		return max(1, floor((slider.Y - 10) / 75))
	end
)

---Filters of "CATALOGS" tab the list was built with (selection is reset when they change)
local catalogFilterSignature = nil

---List of extensions is downloaded once when "EXTENSIONS" tab is opened first time
local was_extensions_refreshed = false

local extensionsSelector =
	Selector:new(
	-1,
	1,
	-3,
	3,
	function()
		return max(1, floor((slider.Y - 10) / 75))
	end
)

---List of entries shown in "UPDATES" tab and version of Updates list it was built from
local updatesList = {}
local updatesListVersion = -1

---Opens Details for manga from Updates tab (defined after cover loading functions)
local openUpdateManga

local was_details_opened = false

---Rebuilds `updatesList` if updates were changed or Details was just closed (library could be changed there)
local function updateUpdatesList()
	local is_details_opened = Details.getStatus() ~= "END"
	local was_details_closed = was_details_opened and not is_details_opened
	was_details_opened = is_details_opened
	if updatesListVersion ~= Updates.getVersion() or was_details_closed then
		updatesList = Updates.getList()
		updatesListVersion = Updates.getVersion()
		for i = 1, #updatesList do
			local manga = updatesList[i].Manga
			if Cache.isCached(manga) and not Cache.BookmarksLoaded(manga) then
				Cache.loadBookmarks(manga)
			end
		end
	end
end

---@param entry table
---Opens chapter from updates `entry` in Reader (or opens manga details if chapter isn't in cache)
local function readUpdate(entry)
	if not entry then
		return
	end
	local manga = entry.Manga
	if not Cache.isCached(manga) then
		openUpdateManga(manga)
		return
	end
	local chapters = Cache.loadChapters(manga, true)
	local index
	for i = 1, #chapters do
		if chapters[i].Link == entry.Chapter.Link then
			index = i
			break
		end
	end
	if not index then
		openUpdateManga(manga)
		return
	end
	if not Cache.BookmarksLoaded(manga) then
		Cache.loadBookmarks(manga)
	end
	Cache.makeHistory(manga)
	Reader.load(chapters, index)
	AppMode = READER
end

---@param entry table
---Downloads chapter from updates `entry`, cancels download if it is running or deletes it if it is downloaded
local function toggleUpdateDownload(entry)
	if not entry then
		return
	end
	local chapter = Updates.getChapter(entry)
	if ChapterSaver.check(chapter) then
		ChapterSaver.delete(chapter)
	elseif ChapterSaver.is_downloading(chapter) then
		ChapterSaver.stop(chapter)
	elseif Threads.netActionUnSafe(Network.isWifiEnabled) then
		Cache.addManga(chapter.Manga)
		ChapterSaver.downloadChapter(chapter)
	else
		Notifications.pushUnique(Language[Settings.Language].SETTINGS.NoConnection)
	end
end

local function freeMangaImage(manga)
	if manga and manga.ImageDownload then
		Threads.remove(manga)
		if manga.Image and manga.Image.free then
			manga.Image:free()
		end
		manga.ImageDownload = nil
	end
end

local function loadMangaImage(manga)
	if CustomCovers.hasCustomCover(manga) then
		local customCoverPath = "ux0:data/noboru/cache/" .. Cache.getKey(manga) .. "/custom_cover.image"
		if doesFileExist(customCoverPath) and System.getPictureResolution(customCoverPath) or -1 > 0 then
			Threads.addTask(
				manga,
				{
					Type = "Image",
					Path = customCoverPath,
					Table = manga,
					MaxHeight = MANGA_HEIGHT * 2,
					Index = "newImage",
					OnFinalComplete = function()
						if manga.Image ~= nil and type(manga.Image) == "table" and manga.Image.Type == "image" then
							manga.Image:free()
						end
						manga.Image = manga.newImage
					end
				}
			)
		else
			if not Cache.isCached(manga) then
				Cache.addManga(manga)
			end
			local cover = CustomCovers.getCustomCover(manga)
			local cacheKey = Cache.getKey(manga)
			local t = {}
			if cover.Path then
				copyFile(cover.Path:find("^...?0:") and cover.Path or ("ux0:data/noboru/" .. cover.Path), "ux0:data/noboru/cache/" .. cacheKey .. "/custom_cover.image")
				Threads.addTask(
					manga,
					{
						Type = "Image",
						Path = customCoverPath,
						Table = manga,
						MaxHeight = MANGA_HEIGHT * 2,
						Index = "newImage",
						OnFinalComplete = function()
							if manga.Image ~= nil and type(manga.Image) == "table" and manga.Image.Type == "image" then
								manga.Image:free()
							end
							manga.Image = manga.newImage
						end
					}
				)
			elseif cover.ParserID then
				Threads.insertTask(
					manga,
					{
						Type = "function",
						OnComplete = function()
							ParserManager.getPageImage(cover.ParserID, cover.Link, t)
							while ParserManager.check(t) do
								coroutine.yield(false)
							end
							Threads.insertTask(
								manga,
								{
									Type = "FileDownload",
									Link = t.Link,
									Path = "ux0:data/noboru/cache/" .. cacheKey .. "/custom_cover.image",
									OnComplete = function()
										Threads.addTask(
											manga,
											{
												Type = "Image",
												Path = customCoverPath,
												Table = manga,
												MaxHeight = MANGA_HEIGHT * 2,
												Index = "newImage",
												OnFinalComplete = function()
													if manga.Image ~= nil and type(manga.Image) == "table" and manga.Image.Type == "image" then
														manga.Image:free()
													end
													manga.Image = manga.newImage
												end
											}
										)
									end
								}
							)
						end
					}
				)
			elseif cover.Link then
				Threads.insertTask(
					manga,
					{
						Type = "FileDownload",
						Link = cover.Link,
						Path = "ux0:data/noboru/cache/" .. cacheKey .. "/custom_cover.image",
						OnComplete = function()
							Threads.addTask(
								manga,
								{
									Type = "Image",
									Path = customCoverPath,
									Table = manga,
									MaxHeight = MANGA_HEIGHT * 2,
									Index = "newImage",
									OnFinalComplete = function()
										if manga.Image ~= nil and type(manga.Image) == "table" and manga.Image.Type == "image" then
											manga.Image:free()
										end
										manga.Image = manga.newImage
									end
								}
							)
						end
					}
				)
			else
				CustomCovers.setMangaCover(manga, nil)
			end
		end
	else
		local path = manga.Path or ("cache/" .. Cache.getKey(manga) .. "/cover.image")
		if path and doesFileExist("ux0:data/noboru/" .. path) and System.getPictureResolution("ux0:data/noboru/" .. path) or -1 > 0 then
			Threads.addTask(
				manga,
				{
					Type = "Image",
					Path = path,
					Table = manga,
					MaxHeight = MANGA_HEIGHT * 2,
					Index = "newImage",
					OnFinalComplete = function()
						if manga.Image ~= nil and type(manga.Image) == "table" and manga.Image.Type == "image" then
							manga.Image:free()
						end
						manga.Image = manga.newImage
					end
				}
			)
		else
			if Shelf.check(manga) and not Cache.isCached(manga) then
				Cache.addManga(manga)
			end
			-- manga not in library: cover is saved in cover cache (CoverCache) instead of temp file
			local coverPath = not Cache.isCached(manga) and CoverCache.path(manga.ImageLink)
			local saved = coverPath and CoverCache.use(manga.ImageLink)
			Threads.addTask(
				manga,
				{
					-- saved cover loads from card; Link makes a broken file download again
					Type = saved and "Image" or "ImageDownload",
					Link = manga.ImageLink,
					Table = manga,
					Index = "newImage",
					OnFinalComplete = function()
						if manga.Image ~= nil and type(manga.Image) == "table" and manga.Image.Type == "image" then
							manga.Image:free()
						end
						manga.Image = manga.newImage
						if coverPath and manga.newImage then
							CoverCache.added(manga.ImageLink)
						end
					end,
					MaxHeight = MANGA_HEIGHT * 2,
					Path = Cache.isCached(manga) and path or coverPath or nil
				}
			)
		end
	end
end

---Manga from Updates tab whose cover is loaded (only one at a time)
local updatesCoverManga = nil

---@param manga table
openUpdateManga = function(manga)
	if updatesCoverManga and updatesCoverManga ~= manga then
		freeMangaImage(updatesCoverManga)
	end
	if not manga.ImageDownload then
		loadMangaImage(manga)
		manga.ImageDownload = true
	end
	updatesCoverManga = manga
	Details.setManga(manga)
end

---Frees cover loaded for manga from Updates tab
local function freeUpdatesCover()
	if updatesCoverManga then
		freeMangaImage(updatesCoverManga)
		updatesCoverManga = nil
	end
end

---Rebuilds library list if category, filters, search, sorting or library itself were changed
---
---Loaded covers are kept for manga that stay in list
local function updateLibraryList()
	local detailsManga = Details.getStatus() ~= "END" and Details.getManga()
	if #detailsKeptCovers > 0 then
		local kept = {}
		for _, manga in ipairs(detailsKeptCovers) do
			if manga == detailsManga then
				kept[#kept + 1] = manga
			else
				freeMangaImage(manga)
			end
		end
		detailsKeptCovers = kept
	end
	libraryStatsReady, libraryStatsTotal = LibraryView.computeMissing()
	local signature = LibraryView.getSignature()
	if signature ~= librarySignature then
		librarySignature = signature
		local newList, tabs = LibraryView.build()
		local newIndex = {}
		for i = 1, #newList do
			newIndex[newList[i]] = i
		end
		local newImages = {}
		for _, i in ipairs(downloadedImages) do
			local manga = currentMangaList[i]
			if manga and newIndex[manga] then
				newImages[#newImages + 1] = newIndex[manga]
			elseif manga == detailsManga and manga then
				detailsKeptCovers[#detailsKeptCovers + 1] = manga
			elseif manga then
				freeMangaImage(manga)
			end
		end
		-- Cover kept for Details is tracked by list again if manga came back to it
		local kept = {}
		for _, manga in ipairs(detailsKeptCovers) do
			if newIndex[manga] then
				newImages[#newImages + 1] = newIndex[manga]
			else
				kept[#kept + 1] = manga
			end
		end
		detailsKeptCovers = kept
		downloadedImages = newImages
		currentMangaList = newList
		libraryTabs = tabs
	end
	-- Keep first row visible when bar above grid appears or disappears while grid is at the top
	local is_header_shown = isLibraryHeaderShown()
	if is_header_shown ~= was_library_header_shown then
		was_library_header_shown = is_header_shown
		if slider.Y <= LIBRARY_HEADER_HEIGHT then
			slider.Y = getGridTop()
			slider.V = 0
		end
	end
end

local function UpdateMangas()
	if slider.V == 0 and Timer.getTime(touchTimer) > 200 then
		local start = max(1, floor(slider.Y / (MANGA_HEIGHT + 6)) * 4 + 1)
		if #downloadedImages > CoverWindow.KEEP then
			local first, last = CoverWindow.range(start, #currentMangaList)
			local newTable = {}
			for _, i in ipairs(downloadedImages) do
				if i < first or i > last then
					freeMangaImage(currentMangaList[i])
				else
					newTable[#newTable + 1] = i
				end
			end
			downloadedImages = newTable
		end
		-- covers on screen first, then row below and row above, so scrolling finds them loaded
		for _, i in ipairs(CoverWindow.order(start, #currentMangaList)) do
			local manga = currentMangaList[i]
			if manga and not manga.ImageDownload then
				loadMangaImage(manga)
				manga.ImageDownload = true
				downloadedImages[#downloadedImages + 1] = i
			end
		end
	else
		local newTable = {}
		for _, i in ipairs(downloadedImages) do
			local manga = currentMangaList[i]
			if Threads.check(manga) and (Details.getFade() == 0 or manga ~= Details.getManga()) then
				Threads.remove(manga)
				manga.ImageDownload = nil
			else
				newTable[#newTable + 1] = i
			end
		end
		downloadedImages = newTable
	end
end

local function selectManga(index)
	local manga = currentMangaList[index]
	if manga then
		Details.setManga(manga)
	end
end

local function selectParser(index)
	local newParser = parsersList[index]
	if newParser then
		trail:warn("Open catalog: " .. tostring(newParser.Name) .. " (" .. tostring(newParser.ID) .. ")")
		currentParser = newParser
		Catalogs.setStatus("MANGA")
		CatalogModes.load(newParser)
	end
end

local function selectSetting(index)
	local item = Settings.list()[index]
	if item and Settings.isTab(item) then
		if Settings.getTab() ~= "AdvancedChaptersDeletion" then
			settingSelector:resetSelected()
			slider.Y = -100
		end
		Settings.setTab(item)
	elseif item then
		-- values before change, to write what setting changed into log
		local before = {}
		for k, v in pairs(Settings) do
			if type(v) ~= "table" and type(v) ~= "function" then
				before[k] = v
			end
		end
		if SettingsFunctions[item] then
			if item == "ClearChapters" then
				sure_clear_chapters = sure_clear_chapters + 1
				if sure_clear_chapters == 2 then
					SettingsFunctions[item]()
					chaptersFolderSize = nil
					sure_clear_chapters = 0
				end
			elseif item == "ClearLibrary" then
				sure_clear_library = sure_clear_library + 1
				if sure_clear_library == 2 then
					SettingsFunctions[item]()
					sure_clear_library = 0
				end
			elseif item == "ClearAllCache" then
				sure_clear_all_cache = sure_clear_all_cache + 1
				if sure_clear_all_cache == 2 then
					cacheFolderSize = nil
					SettingsFunctions[item]()
					sure_clear_all_cache = 0
				end
			elseif item == "ClearCache" then
				sure_clear_cache = sure_clear_cache + 1
				if sure_clear_cache == 2 then
					cacheFolderSize = nil
					SettingsFunctions[item]()
					sure_clear_cache = 0
				end
			else
				SettingsFunctions[item]()
				Settings.save()
			end
		end
		if item ~= "ClearChapters" then
			sure_clear_chapters = 0
		end
		if item ~= "ClearCache" then
			sure_clear_cache = 0
		end
		if item ~= "ClearAllCache" then
			sure_clear_all_cache = 0
		end
		if item ~= "ClearLibrary" then
			sure_clear_library = 0
		end
		local changes = {}
		for k, v in pairs(Settings) do
			if before[k] ~= nil and before[k] ~= v then
				changes[#changes + 1] = k .. " " .. tostring(before[k]) .. " -> " .. tostring(v)
			end
		end
		table.sort(changes)
		trail:warn("Setting " .. tostring(item) .. (#changes > 0 and (": " .. table.concat(changes, ", ")) or ""))
	end
end

local function selectImport(index)
	local list = Import.listDir()
	if index > 0 and index <= #list then
		Import.go(list[index])
	end
end

mangaSelector:xaction(selectManga)
parserSelector:xaction(selectParser)
downloadSelector:xaction(
	function(item)
		ChapterSaver.stopByListItem(ChapterSaver.getDownloadingList()[item])
	end
)
settingSelector:xaction(selectSetting)
importSelector:xaction(selectImport)
updatesSelector:xaction(
	function(item)
		readUpdate(updatesList[item])
	end
)
extensionsSelector:xaction(
	function(item)
		ExtensionsUI.select(ExtensionsUI.getList()[item])
	end
)
function Catalogs.input(oldpad, pad, oldtouch, touch)
	if status == "MANGA" then
		if Controls.check(pad, SCE_CTRL_CIRCLE) and not Controls.check(oldpad, SCE_CTRL_CIRCLE) then
			status = "CATALOGS"
			Catalogs.terminate()
		elseif Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) then
			CatalogModes.show()
		elseif Controls.check(pad, SCE_CTRL_TRIANGLE) and not Controls.check(oldpad, SCE_CTRL_TRIANGLE) then
			Keyboard.show(Language[Settings.Language].SETTINGS.InputValue, 1, 128, TYPE_NUMBER, MODE_TEXT, OPT_NO_AUTOCAP)
			keyboardMode = "JUMP_PAGE"
		end
	elseif status == "CATALOGS" then
		if Controls.check(pad, SCE_CTRL_TRIANGLE) and not Controls.check(oldpad, SCE_CTRL_TRIANGLE) then
			-- Only installed catalogs are updated, new catalogs are installed in "EXTENSIONS" tab
			if Extensions.hasInstalled() then
				Extensions.updateAll()
			else
				Menu.setMode("EXTENSIONS")
				return
			end
		end
		if Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) then
			local item = parsersList[parserSelector:getSelected()]
			if item then
				Settings.toggleFavouriteParser(item)
			end
		end
		if Controls.check(pad, SCE_CTRL_START) and not Controls.check(oldpad, SCE_CTRL_START) and not Controls.check(pad, SCE_CTRL_LEFT) then
			-- START + LEFT is debug menu combination
			CatalogFilter.openMenu()
		end
		if Controls.check(pad, SCE_CTRL_SELECT) and not Controls.check(oldpad, SCE_CTRL_SELECT) and Debug.getStatus() == 2 then
			local item = parsersList[parserSelector:getSelected()]
			if item then
				ParserChecker.addCheck(item)
			end
		end
	elseif status == "HISTORY" then
		if Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) then
			local item = currentMangaList[mangaSelector:getSelected()]
			if item then
				Cache.removeHistory(item)
			end
		end
	elseif status == "SETTINGS" then
		if Controls.check(pad, SCE_CTRL_CIRCLE) and not Controls.check(oldpad, SCE_CTRL_CIRCLE) then
			Settings.back()
			settingSelector:resetSelected()
		end
		if Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) and Settings.getTab() == "AdvancedChaptersDeletion" then
			local id = settingSelector:getSelected()
			local item = Settings.list()[id]
			if item then
				Settings.delTab(item)
			end
		end
	elseif status == "IMPORT" then
		if Controls.check(pad, SCE_CTRL_CIRCLE) and not Controls.check(oldpad, SCE_CTRL_CIRCLE) then
			Import.back()
			importSelector:resetSelected()
		end
		if Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) then
			local item = Import.listDir()[importSelector:getSelected()]
			if item and item.active and item.name ~= "..." then
				ChapterSaver.importManga(Import.getPath(item))
				importSelector:resetSelected()
			end
		end
	elseif status == "LIBRARY" then
		if Controls.check(pad, SCE_CTRL_TRIANGLE) and not Controls.check(oldpad, SCE_CTRL_TRIANGLE) then
			ParserManager.updateCounters()
		elseif Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) then
			if #libraryTabs > 0 then
				local was_selected = mangaSelector:getSelected() > 0
				LibraryView.switchCategory(libraryTabs, 1)
				mangaSelector:resetSelected()
				if was_selected then
					mangaSelector:setSelected(1)
				end
				slider.Y = -LIBRARY_HEADER_HEIGHT
				slider.V = 0
			end
		elseif Controls.check(pad, SCE_CTRL_START) and not Controls.check(oldpad, SCE_CTRL_START) and not Controls.check(pad, SCE_CTRL_LEFT) then
			-- START + LEFT is debug menu combination
			LibraryUI.openLibraryMenu()
		end
	elseif status == "UPDATES" then
		if Controls.check(pad, SCE_CTRL_TRIANGLE) and not Controls.check(oldpad, SCE_CTRL_TRIANGLE) then
			ParserManager.updateCounters()
		elseif Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) then
			toggleUpdateDownload(updatesList[updatesSelector:getSelected()])
		elseif Controls.check(pad, SCE_CTRL_START) and not Controls.check(oldpad, SCE_CTRL_START) then
			local entry = updatesList[updatesSelector:getSelected()]
			if entry then
				openUpdateManga(entry.Manga)
			end
		end
	elseif status == "EXTENSIONS" then
		if Controls.check(pad, SCE_CTRL_TRIANGLE) and not Controls.check(oldpad, SCE_CTRL_TRIANGLE) then
			Extensions.refresh()
		elseif Controls.check(pad, SCE_CTRL_SQUARE) and not Controls.check(oldpad, SCE_CTRL_SQUARE) then
			ExtensionsUI.nextLanguage()
			extensionsSelector:resetSelected()
			slider.Y = -10
			slider.V = 0
		elseif Controls.check(pad, SCE_CTRL_START) and not Controls.check(oldpad, SCE_CTRL_START) and not Controls.check(pad, SCE_CTRL_LEFT) then
			-- START + LEFT is debug menu combination
			ExtensionsUI.openOptions()
		elseif Controls.check(pad, SCE_CTRL_SELECT) and not Controls.check(oldpad, SCE_CTRL_SELECT) then
			-- marks catalog for actions on several catalogs, then Cross marks other ones
			ExtensionsUI.toggleMark(ExtensionsUI.getList()[extensionsSelector:getSelected()])
		elseif Controls.check(pad, SCE_CTRL_CIRCLE) and not Controls.check(oldpad, SCE_CTRL_CIRCLE) and ExtensionsUI.isMarking() then
			ExtensionsUI.clearMarks()
		end
	end
	if slider.V ~= 0 or Controls.check(pad, SCE_CTRL_UP) or Controls.check(pad, SCE_CTRL_DOWN) or Controls.check(pad, SCE_CTRL_LEFT) or Controls.check(pad, SCE_CTRL_RIGHT) or Controls.check(pad, SCE_CTRL_RTRIGGER) or Controls.check(pad, SCE_CTRL_LTRIGGER) or touch.x then
		Timer.reset(touchTimer)
	end
	if status == "MANGA" or status == "LIBRARY" or status == "HISTORY" then
		mangaSelector:input(#currentMangaList, oldpad, pad, touch.x)
	elseif status == "CATALOGS" then
		parserSelector:input(#parsersList, oldpad, pad, touch.x)
	elseif status == "DOWNLOAD" then
		downloadSelector:input(#ChapterSaver.getDownloadingList(), oldpad, pad, touch.x)
	elseif status == "SETTINGS" then
		settingSelector:input(#Settings.list(), oldpad, pad, touch.x)
	elseif status == "IMPORT" then
		importSelector:input(#Import.listDir(), oldpad, pad, touch.x)
	elseif status == "UPDATES" then
		updatesSelector:input(#updatesList, oldpad, pad, touch.x)
	elseif status == "EXTENSIONS" then
		extensionsSelector:input(#ExtensionsUI.getList(), oldpad, pad, touch.x)
	end
	-- Tabs of library header start at the left edge of grid area, so touches there are accepted too
	local is_header_touch = touch.x and touch.x > 205 and status == "LIBRARY" and touch.y < LIBRARY_HEADER_HEIGHT and isLibraryHeaderShown()
	if TOUCH_MODES.MODE == TOUCH_MODES.NONE and touch.x and (touch.x > 240 or is_header_touch) then
		TOUCH_MODES.MODE = TOUCH_MODES.READ
		TouchSliderStart(slider, touch)
	elseif TOUCH_MODES.MODE ~= TOUCH_MODES.NONE and not touch.x then
		if oldtouch.x then
			if TOUCH_MODES.MODE == TOUCH_MODES.READ then
				if status == "LIBRARY" and isLibraryHeaderShown() and oldtouch.y < LIBRARY_HEADER_HEIGHT then
					for _, rect in ipairs(libraryTabRects) do
						if oldtouch.x >= rect.X1 and oldtouch.x < rect.X2 then
							LibraryView.setCategory(rect.ID)
							slider.Y = -LIBRARY_HEADER_HEIGHT
							slider.V = 0
							break
						end
					end
				elseif status == "MANGA" or status == "LIBRARY" or status == "HISTORY" then
					local start = max(1, floor((slider.Y - 20) / (MANGA_HEIGHT + 6)) * 4 + 1)
					for i = start, min(#currentMangaList, start + 11) do
						local lx = ((i - 1) % 4 - 2) * (MANGA_WIDTH + 6) + 610
						local uy = floor((i - 1) / 4) * (MANGA_HEIGHT + 6) - slider.Y + 6
						if oldtouch.x > lx and oldtouch.x < lx + MANGA_WIDTH and oldtouch.y > uy and oldtouch.y < uy + MANGA_HEIGHT then
							selectManga(i)
							break
						end
					end
				elseif oldtouch.x > 205 and oldtouch.x < 955 then
					local id = floor((slider.Y - 10 + oldtouch.y) / 75) + 1
					if status == "CATALOGS" then
						selectParser(id)
					elseif status == "DOWNLOAD" then
						local list = ChapterSaver.getDownloadingList()
						if list[id] then
							ChapterSaver.stopByListItem(list[id])
						end
					elseif status == "UPDATES" then
						if oldtouch.x < 866 then
							readUpdate(updatesList[id])
						else
							toggleUpdateDownload(updatesList[id])
						end
					elseif status == "EXTENSIONS" then
						ExtensionsUI.select(ExtensionsUI.getList()[id])
					elseif status == "SETTINGS" then
						local list = Settings.list()
						if list[id] then
							selectSetting(id)
						end
					elseif status == "IMPORT" then
						if oldtouch.x < 850 then
							local list = Import.listDir()
							if list[id] then
								selectImport(id)
							end
						else
							local item = Import.listDir()[id]
							if item and item.active and item.name ~= "..." then
								ChapterSaver.importManga(Import.getPath(item))
								importSelector:resetSelected()
							end
						end
					end
				end
			end
		end
		if TOUCH_MODES.MODE == TOUCH_MODES.SLIDE then
			TouchSliderRelease(slider)
		end
		TOUCH_MODES.MODE = TOUCH_MODES.NONE
	end
	local newItemID = 0
	if TOUCH_MODES.MODE == TOUCH_MODES.READ then
		if abs(slider.V) > 0.1 or abs(slider.TouchY - touch.y) > 10 then
			TOUCH_MODES.MODE = TOUCH_MODES.SLIDE
		elseif oldtouch.x and oldtouch.x > 205 and oldtouch.x < 945 then
			local id = floor((slider.Y - 10 + oldtouch.y) / 75) + 1
			if status == "CATALOGS" and parsersList[id] then
				newItemID = id
			elseif status == "DOWNLOAD" and ChapterSaver.getDownloadingList()[id] then
				newItemID = id
			elseif status == "UPDATES" and updatesList[id] then
				newItemID = id
			elseif status == "EXTENSIONS" and ExtensionsUI.getList()[id] then
				newItemID = id
			elseif status == "SETTINGS" and Settings.list()[id] then
				newItemID = id
			elseif status == "IMPORT" and Import.listDir()[id] then
				newItemID = id
			end
		end
	end
	if slider.ItemID > 0 and newItemID > 0 and slider.ItemID ~= newItemID then
		TOUCH_MODES.MODE = TOUCH_MODES.SLIDE
	else
		slider.ItemID = newItemID
	end
	if TOUCH_MODES.MODE == TOUCH_MODES.SLIDE and oldtouch.x and touch.x and touch.x > 205 then
		TouchSliderMove(slider, oldtouch, touch)
	end
end

function GenPanels()
	Panels["MANGA"] = {
		"L\\R",
		"Square",
		"DPad",
		"Cross",
		"Circle",
		"Triangle",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		Square = Language[Settings.Language].PANEL.MODE,
		Triangle = Language[Settings.Language].PANEL.JUMPTOPAGE,
		Circle = Language[Settings.Language].PANEL.BACK,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.SELECT
	}
	Panels["IMPORT"] = {
		"L\\R",
		"DPad",
		"Circle",
		"Cross",
		"Square",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.SELECT
	}
	Panels["HISTORY"] = {
		"L\\R",
		"DPad",
		"Cross",
		"Square",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.SELECT,
		Square = Language[Settings.Language].PANEL.DELETE
	}
	Panels["LIBRARY"] = {
		"L\\R",
		"DPad",
		"Triangle",
		"Square",
		"Start",
		"Cross",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.SELECT,
		Triangle = Language[Settings.Language].PANEL.UPDATE,
		Start = Language[Settings.Language].PANEL.OPTIONS
	}
	Panels["CATALOGS"] = {
		"L\\R",
		"DPad",
		"Square",
		"Cross",
		"Start",
		"Triangle",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		Triangle = Language[Settings.Language].PANEL.UPDATE,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.SELECT
	}
	Panels["UPDATES"] = {
		"L\\R",
		"DPad",
		"Cross",
		"Square",
		"Start",
		"Triangle",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.READ,
		Square = Language[Settings.Language].PANEL.DOWNLOAD,
		Start = Language[Settings.Language].PANEL.OPEN_MANGA,
		Triangle = Language[Settings.Language].PANEL.UPDATE
	}
	Panels["EXTENSIONS"] = {
		"L\\R",
		"DPad",
		"Cross",
		"Circle",
		"Select",
		"Square",
		"Start",
		"Triangle",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.SELECT,
		Start = Language[Settings.Language].PANEL.OPTIONS,
		Triangle = Extensions.getText("REFRESH")
	}
	Panels["DOWNLOAD"] = {
		"L\\R",
		"DPad",
		"Cross",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.CANCEL
	}
	Panels["SETTINGS"] = {
		"L\\R",
		"DPad",
		"Circle",
		"Cross",
		"Square",
		["L\\R"] = Language[Settings.Language].PANEL.CHANGE_SECTION,
		DPad = Language[Settings.Language].PANEL.CHOOSE,
		Cross = Language[Settings.Language].PANEL.SELECT
	}
end

function Catalogs.update()
	local prevSliderY = slider.Y
	if abs(slider.V) < 1 then
		slider.V = 0
	else
		slider.Y = slider.Y + slider.V
		slider.V = slider.V / 1.12
	end
	if status == "MANGA" or status == "LIBRARY" or status == "HISTORY" then
		if status == "LIBRARY" then
			updateLibraryList()
			Panels["LIBRARY"].Square = #libraryTabs > 0 and Language[Settings.Language].PANEL.NEXT_CATEGORY or nil
		end
		UpdateMangas()
		CoverCache.update()
		if ParserManager.check(currentMangaList) then
			manga_load_status = 1
			Loading.setStatus(COLOR_FONT == COLOR_BLACK and "BLACK" or "WHITE", 580, 272)
		elseif Details.getStatus() == "END" then
			Loading.setStatus("NONE")
		end
		local item = mangaSelector:getSelected()
		if item ~= 0 then
			slider.Y = slider.Y + (math.floor((item - 1) / 4) * (MANGA_HEIGHT + 6) + MANGA_HEIGHT / 2 - 232 - slider.Y) / 8
			if status == "MANGA" and not currentMangaList.NoPages and currentParser and item > #currentMangaList - 4 then
				if not ParserManager.check(currentMangaList) then
					ParserManager.getMangaListAsync(CatalogModes.getMangaMode(), currentParser, page, currentMangaList, CatalogModes.getSearchData(), CatalogModes.getTagsData())
					page = page + 1
				end
			end
		end
		local gridTop = getGridTop()
		if slider.Y < gridTop then
			slider.Y = gridTop
			slider.V = 0
		elseif slider.Y > ceil(#currentMangaList / 4) * (MANGA_HEIGHT + 6) - 512 - 6 then
			slider.Y = max(gridTop, ceil(#currentMangaList / 4) * (MANGA_HEIGHT + 6) - 512 - 6)
			slider.V = 0
			if status == "MANGA" then
				if not currentMangaList.NoPages and currentParser then
					if not ParserManager.check(currentMangaList) then
						ParserManager.getMangaListAsync(CatalogModes.getMangaMode(), currentParser, page, currentMangaList, CatalogModes.getSearchData(), CatalogModes.getTagsData())
						page = page + 1
					end
				end
			end
		end
		if status == "HISTORY" then
			currentMangaList = Cache.getHistory()
		end
	else
		local list = {}
		local item = 0
		if status == "CATALOGS" then
			parsersList = CatalogFilter.apply(GetParserList())
			local filterSignature = CatalogFilter.getSignature()
			if filterSignature ~= catalogFilterSignature then
				-- filters were changed, list is different now
				if catalogFilterSignature ~= nil then
					parserSelector:resetSelected()
					slider.Y = -10
					slider.V = 0
				end
				catalogFilterSignature = filterSignature
			end
			list = parsersList
			item = parserSelector:getSelected()
			local activeFilters = CatalogFilter.getActiveCount()
			Panels["CATALOGS"].Start = activeFilters > 0 and string.format(CatalogFilter.getText("FILTERS_ON"), activeFilters) or CatalogFilter.getText("FILTERS")
			Panels["CATALOGS"].Square = parsersList[item] and (Settings.FavouriteParsers[parsersList[item].ID] and Language[Settings.Language].PANEL.UNFOLLOW or Language[Settings.Language].PANEL.FOLLOW)
		elseif status == "DOWNLOAD" then
			list = ChapterSaver.getDownloadingList()
			item = downloadSelector:getSelected()
		elseif status == "SETTINGS" then
			list = Settings.list()
			Panels["SETTINGS"].Cirlce = Settings.inTab() and Language[Settings.Language].PANEL.BACK
			if Settings.getTab() == "AdvancedChaptersDeletion" then
				if #list > 0 then
					Panels["SETTINGS"].Cross = Language[Settings.Language].PANEL.READ
					Panels["SETTINGS"].Square = Language[Settings.Language].PANEL.DELETE
				else
					Panels["SETTINGS"].Cross = nil
					Panels["SETTINGS"].Square = nil
				end
			elseif Settings.getTab() == "DonatorsList" then
				Panels["SETTINGS"].Cross = nil
				Panels["SETTINGS"].Square = nil
			else
				Panels["SETTINGS"].Cross = Language[Settings.Language].PANEL.SELECT
				Panels["SETTINGS"].Square = nil
			end
			item = settingSelector:getSelected()
		elseif status == "IMPORT" then
			list = Import.listDir()
			item = importSelector:getSelected()
			Panels["IMPORT"].Square = list[item] and Import.canImport(list[item]) and Language[Settings.Language].PANEL.IMPORT
			Panels["IMPORT"].Circle = Import.canBack() and Language[Settings.Language].PANEL.BACK
		elseif status == "UPDATES" then
			updateUpdatesList()
			list = updatesList
			item = updatesSelector:getSelected()
			local entry = updatesList[item]
			local chapter = entry and Updates.getChapter(entry)
			if chapter and ChapterSaver.check(chapter) then
				Panels["UPDATES"].Square = Language[Settings.Language].PANEL.DELETE
			elseif chapter and ChapterSaver.is_downloading(chapter) then
				Panels["UPDATES"].Square = Language[Settings.Language].PANEL.CANCEL
			else
				Panels["UPDATES"].Square = entry and Language[Settings.Language].PANEL.DOWNLOAD
			end
			Panels["UPDATES"].Start = entry and Language[Settings.Language].PANEL.OPEN_MANGA
			Panels["UPDATES"].Cross = entry and Language[Settings.Language].PANEL.READ
			local progress = ParserManager.check("UpdateCounters") and Updates.getRefreshProgress()
			if progress then
				Panels["UPDATES"].Triangle = string.format(Language[Settings.Language].MESSAGE.REFRESHING_LIBRARY, progress.Current, progress.Total)
			else
				Panels["UPDATES"].Triangle = Language[Settings.Language].PANEL.UPDATE
			end
		elseif status == "EXTENSIONS" then
			if not was_extensions_refreshed then
				was_extensions_refreshed = true
				Extensions.refreshIfNeeded()
			end
			list = ExtensionsUI.getList()
			item = extensionsSelector:getSelected()
			local fixedItem = ExtensionsUI.fixSelection(item)
			if fixedItem ~= item then
				-- list was sorted again (catalog was installed), keep selection on same catalog
				if fixedItem > 0 then
					extensionsSelector:setSelected(fixedItem)
				else
					extensionsSelector:resetSelected()
				end
				item = fixedItem
			end
			local entry = list[item]
			local marking = ExtensionsUI.isMarking()
			if marking then
				Panels["EXTENSIONS"].Cross = entry and Extensions.getText("MARK")
			elseif entry and entry.State then
				Panels["EXTENSIONS"].Cross = nil
			elseif entry and entry.Installed then
				Panels["EXTENSIONS"].Cross = Language[Settings.Language].PANEL.OPTIONS
			else
				Panels["EXTENSIONS"].Cross = entry and Extensions.getText("INSTALL")
			end
			-- bottom bar is short, so Select is shown only before marking and Circle only while marking
			Panels["EXTENSIONS"].Select = not marking and entry and Extensions.getText("MARK") or nil
			Panels["EXTENSIONS"].Circle = marking and Extensions.getText("CLEAR_MARKS") or nil
			Panels["EXTENSIONS"].Start = marking and string.format(Extensions.getText("MARKED_ACTIONS"), ExtensionsUI.getMarkedCount()) or Language[Settings.Language].PANEL.OPTIONS
			Panels["EXTENSIONS"].Square = ExtensionsUI.getLanguageLabel()
			local scan = Extensions.getScanProgress()
		if Extensions.isLoading() then
			Panels["EXTENSIONS"].Triangle = Extensions.getText("LOADING_SHORT")
		elseif scan then
			Panels["EXTENSIONS"].Triangle = string.format(Extensions.getText("SCANNING"), scan.Current, scan.Total)
		else
			Panels["EXTENSIONS"].Triangle = Extensions.getText("REFRESH")
		end
		end
		if status == "SETTINGS" then
			if item ~= 0 then
				slider.Y = slider.Y + (item * 75 - 272 - slider.Y) / 8
			end
			local height = ceil(#list) * 75
			if Settings.getTab() == "About" then
				height = height + 140
			end
			if slider.Y < -10 then
				slider.Y = -10
				slider.V = 0
			elseif slider.Y > height - 514 then
				slider.Y = max(-10, height - 514)
				slider.V = 0
			end
		else
			if item ~= 0 then
				slider.Y = slider.Y + (item * 75 - 272 - slider.Y) / 8
			end
			if slider.Y < -10 then
				slider.Y = -10
				slider.V = 0
			elseif slider.Y > ceil(#list) * 75 - 514 then
				slider.Y = max(-10, ceil(#list) * 75 - 514)
				slider.V = 0
			end
		end
	end
	Panel.set(Panels[status] or {})
	if keyboardMode ~= "NONE" and Keyboard.getState() ~= RUNNING then
		if keyboardMode == "JUMP_PAGE" and Keyboard.getState() == FINISHED then
			local newPage = tonumber(Keyboard.getInput())
			if newPage and newPage > 0 then
				Catalogs.terminate()
				page = newPage
			end
		end
		keyboardMode = "NONE"
		Keyboard.clear()
	end
	if abs(slider.Y - prevSliderY) > 0.1 then
		Timer.reset(touchTimer)
	end
end

---@param text string
---@param maxLength integer
---@return string
---Cuts `text` to `maxLength` bytes (without breaking UTF-8 characters) and adds "..."
local function shortenText(text, maxLength)
	if #text <= maxLength then
		return text
	end
	return Utf8Prefix(text, maxLength) .. "..."
end

---Draws bar above library grid: category tabs on the left, search / filters / statistics progress on the right
local function drawLibraryHeader()
	libraryTabRects = {}
	if not isLibraryHeaderShown() then
		return
	end
	local height = LIBRARY_HEADER_HEIGHT
	Graphics.fillRect(205, 955, 0, height, COLOR_BACK)
	Graphics.fillRect(205, 955, height - 1, height, COLOR_SUBFONT)

	local info = {}
	local search = LibraryView.getSearch()
	if search ~= "" then
		info[#info + 1] = LibraryUI.getText("SEARCH") .. ": " .. shortenText(search, 24)
	end
	if LibraryView.isAnyFilterOn() then
		info[#info + 1] = LibraryUI.getText("FILTERED")
	end
	if libraryStatsReady < libraryStatsTotal then
		info[#info + 1] = string.format(LibraryUI.getText("CALCULATING"), libraryStatsReady, libraryStatsTotal)
	end
	local right = 945
	if #info > 0 then
		local infoText = table.concat(info, "  |  ")
		local infoWidth = Font.getTextWidth(FONT16, infoText)
		Font.print(FONT16, right - infoWidth, 10, infoText, COLOR_ROYAL_BLUE)
		right = right - infoWidth - 20
	end

	if #libraryTabs == 0 then
		return
	end
	local left = 215
	local current = LibraryView.getCategory()
	local labels, widths = {}, {}
	local totalWidth = 0
	local selectedLeft, selectedRight = 0, 0
	for i, tab in ipairs(libraryTabs) do
		local name = tab.Name
		if tab.ID == LibraryView.CATEGORY_ALL then
			name = LibraryUI.getText("ALL")
		elseif tab.ID == LibraryView.CATEGORY_NONE then
			name = LibraryUI.getText("UNCATEGORIZED")
		end
		labels[i] = shortenText(name, 24) .. " (" .. tab.Count .. ")"
		widths[i] = Font.getTextWidth(FONT16, labels[i]) + 24
		if tab.ID == current then
			selectedLeft = totalWidth
			selectedRight = totalWidth + widths[i]
		end
		totalWidth = totalWidth + widths[i]
	end
	local area = right - left
	if totalWidth <= area then
		libraryTabsOffset = 0
	else
		if selectedRight - libraryTabsOffset > area then
			libraryTabsOffset = selectedRight - area
		end
		if selectedLeft < libraryTabsOffset then
			libraryTabsOffset = selectedLeft
		end
		libraryTabsOffset = max(0, min(libraryTabsOffset, totalWidth - area))
	end
	local x = left - libraryTabsOffset
	for i, tab in ipairs(libraryTabs) do
		local w = widths[i]
		-- Tabs that don't fit are not drawn (there is no clipping)
		if x >= left - 1 and x + w <= right + 1 then
			local is_selected = tab.ID == current
			Font.print(FONT16, x + 12, 10, labels[i], is_selected and COLOR_FONT or COLOR_SUBFONT)
			if is_selected then
				Graphics.fillRect(x + 6, x + w - 6, height - 5, height - 1, Themes[Settings.Theme].COLOR_SELECTOR)
			end
			libraryTabRects[#libraryTabRects + 1] = {X1 = x, X2 = x + w, ID = tab.ID}
		end
		x = x + w
	end
	if libraryTabsOffset > 0 then
		Font.print(FONT16, left - 8, 10, "<", COLOR_SUBFONT)
	end
	if libraryTabsOffset < totalWidth - area then
		Font.print(FONT16, right + 4, 10, ">", COLOR_SUBFONT)
	end
end

function Catalogs.draw()
	local scrollHeight, item
	local itemHeight = 0
	local centerScreenMessage
	if status == "CATALOGS" then
		if #parsersList == 0 and not ParserManager.check("UpdateParsers") then
			if CatalogFilter.getActiveCount() > 0 and #GetParserList() > 0 then
				centerScreenMessage = CatalogFilter.getText("NO_MATCHES")
			else
				centerScreenMessage = Extensions.hasInstalled() and Language[Settings.Language].MESSAGE.NO_CATALOGS or Extensions.getText("NO_CATALOGS")
			end
		end
		local first = max(1, floor((slider.Y - 10) / 75))
		local y = first * 75 - slider.Y
		local last = min(#parsersList, first + 9)
		for i = first, last do
			local parser = parsersList[i]
			if slider.ItemID == i then
				Graphics.fillRect(215, 945, y - 75, y - 1, COLOR_SELECTED)
			end
			Font.print(FONT26, 225, y - 70, parser.Name, COLOR_FONT)
			local lang_text = Language[Settings.Language].PARSERS[parser.Lang] or parser.Lang or ""
			Font.print(FONT16, 935 - Font.getTextWidth(FONT16, lang_text), y - 15 - Font.getTextHeight(FONT16, lang_text), lang_text, COLOR_SUBFONT)
			local width = Font.getTextWidth(FONT26, parser.Name)
			if Settings.FavouriteParsers[parser.ID] then
				Graphics.drawImage(230 + width, y - 70 + 8, MiniStarIcon.e, COLOR_ROYAL_BLUE)
				width = width + 16 + 5
			end
			if parser.NSFW then
				Font.print(FONT16, 230 + width, y - 70 + Font.getTextHeight(FONT26, parser.Name) - Font.getTextHeight(FONT16, "NSFW"), "NSFW", COLOR_ROYAL_BLUE)
				width = width + Font.getTextWidth(FONT16, "NSFW") + 5
			end
			if parser.isNew then
				Font.print(FONT16, 230 + width, y - 70 + Font.getTextHeight(FONT26, parser.Name) - Font.getTextHeight(FONT16, "New"), "New", COLOR_CRIMSON)
			elseif parser.isUpdated then
				Font.print(FONT16, 230 + width, y - 70 + Font.getTextHeight(FONT26, parser.Name) - Font.getTextHeight(FONT16, "Updated"), "Updated", COLOR_CRIMSON)
			end
			Font.print(FONT16, 935 - Font.getTextWidth(FONT16, "v" .. parser.Version), y - 65, "v" .. parser.Version, COLOR_SUBFONT)
			local link_text = parser.Link .. "/"
			Font.print(FONT16, 225, y - 23 - Font.getTextHeight(FONT16, link_text), link_text, COLOR_SUBFONT)
			y = y + 75
		end
		local elementsCount = #parsersList
		if elementsCount > 7 then
			scrollHeight = elementsCount * 75 / 524
		end
		item = parserSelector:getSelected()
	elseif status == "IMPORT" then
		local list = Import.listDir()
		local start = max(1, floor((slider.Y - 10) / 75))
		local y = start * 75 - slider.Y
		for i = start, min(#list, start + 9) do
			local object = list[i]
			if slider.ItemID == i then
				Graphics.fillRect(215, 945, y - 75, y - 1, COLOR_SELECTED)
			end
			if object.active then
				Font.print(FONT26, 225, y - 70, object.name, COLOR_FONT)
			elseif object.directory then
				Font.print(FONT26, 225, y - 70, "*" .. Language[Settings.Language].IMPORT.EXTERNAL_MEMORY .. "*", COLOR_ROYAL_BLUE)
			else
				Font.print(FONT26, 225, y - 70, object.name, COLOR_SUBFONT)
			end
			Graphics.fillRect(945, 955, y - 75, y - 1, COLOR_BACK)
			if object.active and object.name ~= "..." then
				if slider.ItemID == i then
					Graphics.fillRect(925 - 16 - 12 - 34 + 10, 945, y - 75, y - 1, COLOR_SELECTED)
				else
					Graphics.fillRect(925 - 16 - 12 - 34 + 10, 945, y - 75, y - 1, COLOR_BACK)
				end
			end
			local textDis = object.name == "..." and Language[Settings.Language].IMPORT.GOBACK or object.directory and (object.active and Language[Settings.Language].IMPORT.FOLDER or Language[Settings.Language].IMPORT.DRIVE .. ' "' .. object.name .. '"') or object.active and Language[Settings.Language].IMPORT.FILE or Language[Settings.Language].IMPORT.UNSUPFILE
			Font.print(FONT16, 225, y - 23 - Font.getTextHeight(FONT16, textDis), textDis, COLOR_SUBFONT)
			if object.active and object.name ~= "..." then
				Graphics.drawImage(925 - 16 - 12, y - 38 - 14, ImportIcon.e, COLOR_ICON_EXTRACT)
			end
			y = y + 75
		end
		local elementsCount = #list
		if elementsCount > 7 then
			scrollHeight = elementsCount * 75 / 524
		end
		item = importSelector:getSelected()
	elseif status == "DOWNLOAD" then
		local list = ChapterSaver.getDownloadingList()
		if #list > 0 then
			local start = max(1, floor((slider.Y - 10) / 75))
			local y = start * 75 - slider.Y
			for i = start, min(#list, start + 9) do
				local task = list[i]
				local pageCount = task.page_count or 0
				local page = task.page or 0
				if slider.ItemID == i then
					Graphics.fillRect(215, 945, y - 75, y - 1, COLOR_SELECTED)
				end
				Font.print(FONT20, 225, y - 70, task.MangaName, COLOR_FONT)
				Font.print(FONT16, 225, y - 44, task.ChapterName, COLOR_FONT)
				if pageCount > 0 then
					local textCounter = math.ceil(page) .. "/" .. pageCount
					local w = Font.getTextWidth(FONT16, textCounter)
					downloadBarValue = page / pageCount
					Graphics.fillRect(220 + 10 + w, 220 + 10 + w + (940 - 220 - 10 - w) * downloadBarValue, y - 20, y - 8, COLOR_ROYAL_BLUE)
					Graphics.fillEmptyRect(220 + 10 + w, 940, y - 20, y - 8, COLOR_FONT)
					Font.print(FONT16, 225, y - 24, textCounter, COLOR_FONT)
				elseif i == 1 then
					downloadBarValue = 0
				end
				y = y + 75
			end
		else
			centerScreenMessage = Language[Settings.Language].MESSAGE.NO_DOWNLOADING_MANGA
		end
		local elementsCount = #list
		if elementsCount > 7 then
			scrollHeight = elementsCount * 75 / 524
		end
		item = downloadSelector:getSelected()
	elseif status == "UPDATES" then
		local list = updatesList
		if #list > 0 then
			local start = max(1, floor((slider.Y - 10) / 75))
			local y = start * 75 - slider.Y
			for i = start, min(#list, start + 9) do
				local entry = list[i]
				local chapter = Updates.getChapter(entry)
				if slider.ItemID == i then
					Graphics.fillRect(215, 945, y - 75, y - 1, COLOR_SELECTED)
				end
				local bookmark = Cache.getBookmark(chapter)
				local textColor = bookmark == true and COLOR_SUBFONT or COLOR_FONT
				Font.print(FONT20, 225, y - 70, entry.Manga.Name, textColor)
				if Updates.isNew(entry) then
					Font.print(FONT16, 230 + Font.getTextWidth(FONT20, entry.Manga.Name), y - 66, "New", COLOR_CRIMSON)
				end
				local chapterText = entry.Chapter.Name or ""
				if type(bookmark) == "number" then
					chapterText = chapterText .. "  (" .. Language[Settings.Language].DETAILS.PAGE .. bookmark .. ")"
				end
				Font.print(FONT16, 225, y - 44, chapterText, textColor)
				local dateText = (entry.Date or "") .. " " .. (entry.Time or "")
				Font.print(FONT16, 935 - Font.getTextWidth(FONT16, dateText), y - 70, dateText, COLOR_SUBFONT)
				if ChapterSaver.check(chapter) then
					local downloadedText = Language[Settings.Language].DETAILS.DOWNLOADED
					Font.print(FONT16, 935 - Font.getTextWidth(FONT16, downloadedText), y - 30, downloadedText, COLOR_ROYAL_BLUE)
				else
					local downloadInfo = ChapterSaver.is_downloading(chapter)
					if downloadInfo then
						local percentText = "0%"
						if downloadInfo.page_count and downloadInfo.page_count > 0 then
							percentText = math.ceil(100 * downloadInfo.page / downloadInfo.page_count) .. "%"
						end
						Font.print(FONT16, 935 - Font.getTextWidth(FONT16, percentText), y - 30, percentText, COLOR_FONT)
					else
						Graphics.drawImage(935 - 24, y - 36, DownloadIcon.e, COLOR_FONT)
					end
				end
				y = y + 75
			end
		else
			local progress = ParserManager.check("UpdateCounters") and Updates.getRefreshProgress()
			if progress then
				centerScreenMessage = string.format(Language[Settings.Language].MESSAGE.REFRESHING_LIBRARY, progress.Current, progress.Total)
			else
				centerScreenMessage = Language[Settings.Language].MESSAGE.NO_UPDATES
			end
		end
		local elementsCount = #list
		if elementsCount > 7 then
			scrollHeight = elementsCount * 75 / 524
		end
		item = updatesSelector:getSelected()
	elseif status == "EXTENSIONS" then
		local list = ExtensionsUI.getList()
		if #list > 0 then
			local start = max(1, floor((slider.Y - 10) / 75))
			local y = start * 75 - slider.Y
			for i = start, min(#list, start + 9) do
				if slider.ItemID == i then
					Graphics.fillRect(215, 945, y - 75, y - 1, COLOR_SELECTED)
				end
				ExtensionsUI.drawRow(list[i], y)
				y = y + 75
			end
		else
			centerScreenMessage = ExtensionsUI.getEmptyMessage()
		end
		local elementsCount = #list
		if elementsCount > 7 then
			scrollHeight = elementsCount * 75 / 524
		end
		item = extensionsSelector:getSelected()
	elseif status == "SETTINGS" then
		local list = Settings.list()
		local start = max(1, floor((slider.Y - 10) / 75))
		local y = start * 75 - slider.Y
		for i = start, min(#list, start + 9) do
			local task = list[i]
			if slider.ItemID == i then
				local dyForTranslators = list[i] == "Translators" and 145 or 0
				Graphics.fillRect(215, 945, y - 75, y - 1 + dyForTranslators, COLOR_SELECTED)
			end
			if type(task) == "table" then
				if Settings.getTab() == "DonatorsList" then
					if i == 1 then
						Font.print(FONT26, (215 + 945) / 2 - Font.getTextWidth(FONT26, task.name) / 2, y - 45 - Font.getTextHeight(FONT26, task.name) / 2, task.name, COLOR_CRIMSON)
					else
						Font.print(FONT26, (215 + 945) / 2 - Font.getTextWidth(FONT26, task.name) / 2, y - 45 - Font.getTextHeight(FONT26, task.name) / 2, task.name, COLOR_FONT)
					end
				else
					Font.print(FONT20, 225, y - 70, task.name, COLOR_FONT)
					if task.type == "savedChapter" then
						Font.print(FONT16, 225, y - 44, task.info, COLOR_SUBFONT)
					end
				end
			else
				if task == "DonatorsList" then
					Font.print(FONT20, 225, y - 70, Language[Settings.Language].SETTINGS[task] or task, Color.new(136, 0, 255))
					if Language[Settings.Language].SETTINGS_DESCRIPTION[task] then
						Font.print(FONT16, 225, y - 44, Language[Settings.Language].SETTINGS_DESCRIPTION[task], COLOR_ROYAL_BLUE)
					end
				else
					Font.print(FONT20, 225, y - 70, Language[Settings.Language].SETTINGS[task] or task, COLOR_FONT)
					if Language[Settings.Language].SETTINGS_DESCRIPTION[task] then
						Font.print(FONT16, 225, y - 44, Language[Settings.Language].SETTINGS_DESCRIPTION[task], COLOR_SUBFONT)
					end
				end
				if task == "Language" then
					Font.print(FONT16, 225, y - 44, LanguageNames[Settings.Language][Settings.Language], COLOR_FONT)
				elseif task == "ClearChapters" then
					if chaptersFolderSize == nil then
						chaptersFolderSize = 0
						local function getDirectorySize(dir)
							local d = listDirectory(dir) or {}
							for k = 1, #d do
								if d[k].directory then
									getDirectorySize(dir .. "/" .. d[k].name)
								else
									chaptersFolderSize = chaptersFolderSize + d[k].size
								end
							end
						end
						getDirectorySize("ux0:data/noboru/chapters")
						if doesDirExist("uma0:data/noboru/chapters") then
							getDirectorySize("uma0:data/noboru/chapters")
						end
					end
					Font.print(FONT16, 225, y - 44, BytesToStr(chaptersFolderSize), COLOR_SUBFONT)
					if sure_clear_chapters > 0 then
						Font.print(FONT16, 225, y - 24, Language[Settings.Language].SETTINGS.PressAgainToAccept, COLOR_CRIMSON)
					end
				elseif task == "ReaderOrientation" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].READER[Settings.Orientation] or Settings.Orientation, COLOR_SUBFONT)
				elseif task == "PreferredCatalogLanguage" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].PARSERS[Settings.ParserLanguage] or Settings.ParserLanguage or "error_type", COLOR_SUBFONT)
				elseif task == "ShowNSFW" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].NSFW[Settings.NSFW], Settings.NSFW and COLOR_CRIMSON or COLOR_ROYAL_BLUE)
				elseif task == "HideInOffline" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.HideInOffline], COLOR_ROYAL_BLUE)
				elseif task == "SkipFontLoading" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.SkipFontLoad], COLOR_ROYAL_BLUE)
				elseif task == "ZoomReader" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].READER[Settings.ZoomReader], COLOR_SUBFONT)
				elseif task == "DoubleTapReader" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.DoubleTapReader], COLOR_ROYAL_BLUE)
				elseif task == "RefreshLibAtStart" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.RefreshLibAtStart], COLOR_ROYAL_BLUE)
				elseif task == "SilentDownloads" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.SilentDownloads], COLOR_ROYAL_BLUE)
				elseif task == "ChangeUI" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].THEME[Settings.Theme] or Settings.Theme, COLOR_SUBFONT)
				elseif task == "LibrarySorting" then
					Font.print(FONT16, 225, y - 44, LibraryView.getSortingName(Settings.LibrarySorting), COLOR_SUBFONT)
				elseif task == "ChapterSorting" then
					Font.print(FONT16, 225, y - 44, Settings.ChapterSorting, COLOR_SUBFONT)
				elseif task == "ConnectionTime" then
					Font.print(FONT16, 225, y - 44, Settings.ConnectionTime, COLOR_ROYAL_BLUE)
				elseif task == "UseProxy" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.UseProxy], COLOR_ROYAL_BLUE)
				elseif task == "ProxyIP" then
					Font.print(FONT16, 225, y - 44, Settings.ProxyIP, COLOR_SUBFONT)
				elseif task == "ProxyPort" then
					Font.print(FONT16, 225, y - 44, Settings.ProxyPort, COLOR_SUBFONT)
				elseif task == "UseProxyAuth" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.UseProxyAuth], COLOR_ROYAL_BLUE)
				elseif task == "SkipCacheChapterChecking" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.SkipCacheChapterChecking], COLOR_ROYAL_BLUE)
				elseif task == "PressEdgesToChangePage" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.PressEdgesToChangePage], COLOR_ROYAL_BLUE)
				elseif task == "ProxyAuth" then
					Font.print(FONT16, 225, y - 44, Settings.ProxyAuth, COLOR_SUBFONT)
				elseif task == "ChapterSorting" then
					Font.print(FONT16, 225, y - 44, Settings.ChapterSorting, COLOR_SUBFONT)
				elseif task == "LeftStickDeadZone" then
					local x = 0
					for n = 1, #DeadZoneValues do
						Font.print(FONT16, 225 + x, y - 44, DeadZoneValues[n], DeadZoneValues[n] == Settings.LeftStickDeadZone and COLOR_CRIMSON or COLOR_SUBFONT)
						x = x + Font.getTextWidth(FONT16, DeadZoneValues[n]) + 5
					end
				elseif task == "LeftStickSensitivity" then
					local x = 0
					for n = 1, #SensitivityValues do
						Font.print(FONT16, 225 + x, y - 44, SensitivityValues[n], SensitivityValues[n] == Settings.LeftStickSensitivity and COLOR_CRIMSON or COLOR_SUBFONT)
						x = x + Font.getTextWidth(FONT16, SensitivityValues[n]) + 5
					end
				elseif task == "RightStickDeadZone" then
					local x = 0
					for n = 1, #DeadZoneValues do
						Font.print(FONT16, 225 + x, y - 44, DeadZoneValues[n], DeadZoneValues[n] == Settings.RightStickDeadZone and COLOR_CRIMSON or COLOR_SUBFONT)
						x = x + Font.getTextWidth(FONT16, DeadZoneValues[n]) + 5
					end
				elseif task == "RightStickSensitivity" then
					local x = 0
					for n = 1, #SensitivityValues do
						Font.print(FONT16, 225 + x, y - 44, SensitivityValues[n], SensitivityValues[n] == Settings.RightStickSensitivity and COLOR_CRIMSON or COLOR_SUBFONT)
						x = x + Font.getTextWidth(FONT16, SensitivityValues[n]) + 5
					end
				elseif task == "ChangingPageButtons" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].PAGINGCONTROLS[Settings.ChangingPageButtons], COLOR_SUBFONT)
				elseif task == "Translators" then
					Font.print(
						FONT16,
						225,
						y - 44,
						("@SamuEDL :- Spanish \n@nguyenmao2101 :- Vietnamese \n@theheroGAC :- Italian \n@Cimmerian_Iter :- French \n@kemalsanli :- Turkish \n@rutantan :- PortugueseBR \n@Qingyu510 :- SimplifiedChinese &- TraditionalChinese \n@tmihai20 :- Romanian \n@tof4 :- Polish \n@lukrynka :- German \n@newplicyvimeo :- Japanese "):gsub(
							"%- (.-) ",
							function(a)
								return " " .. (LanguageNames[Settings.Language][a] or a) .. " "
							end
						),
						COLOR_ROYAL_BLUE
					)
				elseif task == "ClearLibrary" then
					if sure_clear_library > 0 then
						Font.print(FONT16, 225, y - 44, Language[Settings.Language].SETTINGS.PressAgainToAccept, COLOR_CRIMSON)
					end
				elseif task == "ClearCache" then
					if sure_clear_cache > 0 then
						Font.print(FONT16, 225, y - 44, Language[Settings.Language].SETTINGS.PressAgainToAccept, COLOR_CRIMSON)
					end
				elseif task == "ClearAllCache" then
					if cacheFolderSize == nil then
						cacheFolderSize = 0
						local function getDirectorySize(dir)
							local d = listDirectory(dir) or {}
							for j = 1, #d do
								local f = d[j]
								if f.directory then
									getDirectorySize(dir .. "/" .. f.name)
								else
									cacheFolderSize = cacheFolderSize + f.size
								end
							end
						end
						getDirectorySize("ux0:data/noboru/cache")
						cacheFolderSize = cacheFolderSize + CoverCache.size()
					end
					Font.print(FONT16, 225, y - 44, BytesToStr(cacheFolderSize), COLOR_SUBFONT)
					if sure_clear_all_cache > 0 then
						Font.print(FONT16, 225, y - 24, Language[Settings.Language].SETTINGS.PressAgainToAccept, COLOR_CRIMSON)
					end
				elseif task == "CoverCacheSize" then
					-- cap, and space saved covers take now
					local text = Settings.CoverCacheSize == 0 and Language[Settings.Language].SETTINGS.CoverCacheOff or (Settings.CoverCacheSize .. " MB")
					if Settings.CoverCacheSize > 0 then
						text = text .. "  (" .. BytesToStr(CoverCache.size()) .. ")"
					end
					Font.print(FONT16, 225, y - 44, text, COLOR_SUBFONT)
				elseif task == "ShowAuthor" then
					Font.print(FONT16, 225, y - 44, "@creckeryop", COLOR_SUBFONT)
					Font.print(FONT16, 225, y - 24, "Email: didager@ya.ru", COLOR_ROYAL_BLUE)
				elseif task == "ShowVersion" then
					Font.print(FONT16, 225, y - 44, Settings.Version, COLOR_SUBFONT)
				elseif task == "ReaderDirection" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].READER[Settings.ReaderDirection], COLOR_SUBFONT)
				elseif task == "SwapXO" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].SETTINGS[Settings.KeyType], COLOR_SUBFONT)
				elseif task == "CheckUpdate" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].SETTINGS.LatestVersion .. Settings.LateVersion, tonumber(Settings.LateVersion) > tonumber(Settings.Version) and COLOR_ROYAL_BLUE or COLOR_SUBFONT)
				elseif task == "SaveDataPath" then
					Font.print(FONT16, 225, y - 44, Settings.SaveDataPath, COLOR_SUBFONT)
				elseif task == "AnimatedGif" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.AnimatedGif], COLOR_SUBFONT)
				elseif task == "LoadSummary" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.LoadSummary], COLOR_SUBFONT)
				elseif task == "DetailedLog" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.DetailedLog], COLOR_SUBFONT)
				elseif task == "UpdateSkipUnread" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.UpdateSkipUnread], COLOR_ROYAL_BLUE)
				elseif task == "UpdateSkipNotStarted" then
					Font.print(FONT16, 225, y - 44, Language[Settings.Language].YORN[Settings.UpdateSkipNotStarted], COLOR_ROYAL_BLUE)
				end
			end
			y = y + 75
		end
		local elementsCount = #list
		if elementsCount > 7 then
			scrollHeight = elementsCount * 75 / 524
		end
		item = settingSelector:getSelected()
		itemHeight = list[item] == "Translators" and 145 or 0
	elseif status == "MANGA" or status == "LIBRARY" or status == "HISTORY" then
		if #currentMangaList ~= 0 then
			local start = max(1, floor(slider.Y / (MANGA_HEIGHT + 6)) * 4 + 1)
			for i = start, min(#currentMangaList, start + 15) do
				local x = 580 + (((i - 1) % 4) - 2) * (MANGA_WIDTH + 6) + 3
				local y = -slider.Y + floor((i - 1) / 4) * (MANGA_HEIGHT + 6) + 6
				DrawManga(x + MANGA_WIDTH / 2, y + MANGA_HEIGHT / 2, currentMangaList[i])
				local c = status == "LIBRARY" and LibraryView.getUnread(currentMangaList[i])
				if c then
					if c > 0 then
						Graphics.fillRect(x, x + Font.getTextWidth(BONT16, c) + 11, y, y + 24, Themes[Settings.Theme].COLOR_LABEL)
						Font.print(BONT16, x + 5, y + 2, tostring(c), COLOR_WHITE)
					end
				end
				if status == "LIBRARY" and CuSettings.isWebtoon(currentMangaList[i]) then
					-- manga opens in webtoon mode (set with Cross in reader): label in top right corner
					local label = Language[Settings.Language].READER.WEBTOON or Language.English.READER.WEBTOON
					local w = Font.getTextWidth(BONT16, label) + 10
					Graphics.fillRect(x + MANGA_WIDTH - w, x + MANGA_WIDTH, y, y + 24, COLOR_ROYAL_BLUE)
					Font.print(BONT16, x + MANGA_WIDTH - w + 5, y + 2, label, COLOR_WHITE)
				end
			end
			local item = mangaSelector:getSelected()
			if item ~= 0 then
				local x = 580 + (((item - 1) % 4) - 2) * (MANGA_WIDTH + 6) + MANGA_WIDTH / 2 + 3
				local y = MANGA_HEIGHT / 2 - slider.Y + floor((item - 1) / 4) * (MANGA_HEIGHT + 6) + 6
				local wh = Color.new(255, 255, 255, 100 * math.abs(math.sin(Timer.getTime(GlobalTimer) / 500)))
				local ks = math.ceil(4 * math.sin(Timer.getTime(GlobalTimer) / 100))
				for i = ks + 1, ks + 3 do
					Graphics.fillEmptyRect(x - MANGA_WIDTH / 2 + i, x + MANGA_WIDTH / 2 - i + 1, y - MANGA_HEIGHT / 2 + i, y + MANGA_HEIGHT / 2 - i + 1, Themes[Settings.Theme].COLOR_SELECTOR)
					Graphics.fillEmptyRect(x - MANGA_WIDTH / 2 + i, x + MANGA_WIDTH / 2 - i + 1, y - MANGA_HEIGHT / 2 + i, y + MANGA_HEIGHT / 2 - i + 1, wh)
				end
			end
			if #currentMangaList > 4 then
				scrollHeight = ceil(#currentMangaList / 4) * (MANGA_HEIGHT + 14) / 524
			end
		else
			if status == "LIBRARY" then
				if Shelf.getCount() > 0 then
					centerScreenMessage = Language[Settings.Language].LIBRARY.NO_MATCHES
				else
					centerScreenMessage = Language[Settings.Language].MESSAGE.NO_LIBRARY_MANGA
				end
			elseif status == "MANGA" then
				if not ParserManager.check(currentMangaList) and manga_load_status == 1 then
					centerScreenMessage = Language[Settings.Language].MESSAGE.NO_CATALOG_MANGA
				end
			elseif status == "HISTORY" then
				centerScreenMessage = Language[Settings.Language].MESSAGE.NO_HISTORY_MANGA
			end
		end
		if status == "LIBRARY" then
			drawLibraryHeader()
		end
	end
	if centerScreenMessage then
		local lines = ToLines(centerScreenMessage)
		local height = 0
		for i, line in ipairs(lines) do
			local newLine = {}
			newLine.Height = Font.getTextHeight(FONT16, line)
			newLine.Width = Font.getTextWidth(FONT16, line)
			newLine.Text = line
			lines[i] = newLine
			height = height + newLine.Height + 4
		end
		local dy = 0
		for _, line in ipairs(lines) do
			Font.print(FONT16, 582 - math.floor(line.Width / 2), 272 - math.floor(height / 2) + dy, line.Text, Themes[Settings.Theme].COLOR_SUBFONT)
			dy = dy + line.Height + 4
		end
		if smile then
			Font.print(FONT26, 582 - math.floor(Font.getTextWidth(FONT26, smile) / 2), 272 - math.floor(height / 2) + dy + 6, smile, Themes[Settings.Theme].COLOR_SUBFONT)
		end
	end
	if item and item ~= 0 then
		local y = item * 75 - slider.Y
		local wh = Color.new(255, 255, 255, 100 * math.abs(math.sin(Timer.getTime(GlobalTimer) / 500)))
		local ks = math.ceil(4 * math.sin(Timer.getTime(GlobalTimer) / 100))
		for i = ks, ks + 1 do
			Graphics.fillEmptyRect(218 + i, 942 - i + 1, y - i - 5 + itemHeight, y - 71 + i + 1, Themes[Settings.Theme].COLOR_SELECTOR)
			Graphics.fillEmptyRect(218 + i, 942 - i + 1, y - i - 5 + itemHeight, y - 71 + i + 1, wh)
		end
	end
	Graphics.fillRect(955, 960, 0, 544, COLOR_BACK)
	if scrollHeight then
		Graphics.fillRect(955, 960, slider.Y / scrollHeight, (slider.Y + 524) / scrollHeight, COLOR_FONT)
	else
		Graphics.fillRect(955, 960, 0, 524, COLOR_FONT)
	end
end

---Frees all images loaded in catalog
function Catalogs.shrink()
	for _, i in ipairs(downloadedImages) do
		freeMangaImage(currentMangaList[i])
	end
	collectgarbage("collect")
	ParserManager.remove(currentMangaList)
	Loading.setStatus("NONE")
	CoverCache.save()
end

function Catalogs.terminate()
	Catalogs.shrink()
	downloadedImages = {}
	currentMangaList = {}
	librarySignature = nil
	libraryTabs = {}
	libraryTabRects = {}
	was_library_header_shown = false
	local detailsManga = Details.getStatus() ~= "END" and Details.getManga()
	for _, manga in ipairs(detailsKeptCovers) do
		if manga ~= detailsManga then
			freeMangaImage(manga)
		end
	end
	detailsKeptCovers = {}
	page = 1
	slider.Y = -100
	mangaSelector:resetSelected()
	parserSelector:resetSelected()
	downloadSelector:resetSelected()
	settingSelector:resetSelected()
	importSelector:resetSelected()
	updatesSelector:resetSelected()
	extensionsSelector:resetSelected()
	updatesListVersion = -1
	freeUpdatesCover()
end

---@param newStatus string | '"CATALOGS"' | '"MANGA"' | '"LIBRARY"' | '"DOWNLOAD"'
function Catalogs.setStatus(newStatus)
	if newStatus ~= status then
		trail:warn("Screen: " .. tostring(newStatus))
	end
	if status == "UPDATES" and newStatus ~= "UPDATES" then
		Updates.markSeen()
	end
	status = newStatus
	-- list of extensions is downloaded when tab is opened (if it wasn't downloaded in this session)
	was_extensions_refreshed = false
	chaptersFolderSize = nil
	cacheFolderSize = nil
	sure_clear_library = 0
	sure_clear_chapters = 0
	sure_clear_cache = 0
	manga_load_status = 0
	sure_clear_all_cache = 0
	local smileIdx = math.random(1, #smilesList)
	if smilesList[smileIdx] then
		smile = smilesList[smileIdx]
	end
	Catalogs.terminate()
end
