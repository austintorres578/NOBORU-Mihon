---LibraryView builds list of library manga that is shown in "LIBRARY" tab:
---selected category, filters, search and sorting (`Settings.LibrarySorting`)
---
---It also keeps small per-manga statistics (unread / total chapters, started, latest update),
---so unread badges, filters and sorting work without refreshing library first
---
---Stored in `ux0:data/noboru/library.dat`
LibraryView = {}

local logger = create_logger("libraryview")

local LIBRARY_PATH = "ux0:data/noboru/library.dat"

---Category values for `data.Category`
local CATEGORY_ALL = 0
local CATEGORY_NONE = -1
LibraryView.CATEGORY_ALL = CATEGORY_ALL
LibraryView.CATEGORY_NONE = CATEGORY_NONE

---Values of `Settings.LibrarySorting`
LibraryView.SORTINGS = {"Date added", "A-Z", "Z-A", "Last read", "Unread", "Total chapters", "Latest update"}

---Names of filters and their states
LibraryView.FILTERS = {"Unread", "Started", "Downloaded"}
LibraryView.FILTER_STATES = {"Off", "Only", "Exclude"}

local writeFile = System.writeFile
local closeFile = System.closeFile
local deleteFile = System.deleteFile
local openFile = System.openFile
local readFile = System.readFile
local sizeFile = System.sizeFile
local doesFileExist = System.doesFileExist

---@type table
---`{Category = number, Filters = {[filter] = state}, Stats = {[mangaKey] = {Unread, Total, Started, LastUpdate}}}`
local data = {
	Category = CATEGORY_ALL,
	Filters = {},
	Stats = {}
}

---Search text is not saved between launches
local search = ""

---Increases when category, filters or search are changed
local version = 0

---Increases when statistics are changed in a way that can change list
local statsVersion = 0

local is_dirty = false
local saveTimer = Timer.new()

---Counts stats computed in background since last `statsVersion` increase
local computedSinceBump = 0

---Library size when statistics were computed for all manga (`nil` if they may be missing)
local completeCount = nil

---Count of saved chapters, checked once a second while "Downloaded" filter is on
local savedCount = nil
local savedCountTimer = Timer.new()

---@param manga table
---@return string
local function getMangaKey(manga)
	return (manga.ParserID .. manga.Link):gsub("%p", "")
end

---Saves view settings and statistics
function LibraryView.save()
	if doesFileExist(LIBRARY_PATH) then
		deleteFile(LIBRARY_PATH)
	end
	local fh = openFile(LIBRARY_PATH, FCREATE)
	local serializedData = "return " .. table.serialize(data, true)
	writeFile(fh, serializedData, #serializedData)
	closeFile(fh)
	is_dirty = false
end

---Loads view settings and statistics
function LibraryView.load()
	if doesFileExist(LIBRARY_PATH) then
		local fh = openFile(LIBRARY_PATH, FREAD)
		local loadFunction = load(readFile(fh, sizeFile(fh)))
		closeFile(fh)
		if loadFunction then
			local suc, newData = pcall(loadFunction)
			if suc and type(newData) == "table" then
				data.Category = tonumber(newData.Category) or CATEGORY_ALL
				data.Filters = type(newData.Filters) == "table" and newData.Filters or {}
				data.Stats = type(newData.Stats) == "table" and newData.Stats or {}
			else
				logger:error("Can't load library view")
			end
		end
	end
	for i = 1, #LibraryView.FILTERS do
		local filter = LibraryView.FILTERS[i]
		if data.Filters[filter] ~= "Only" and data.Filters[filter] ~= "Exclude" then
			data.Filters[filter] = "Off"
		end
	end
	version = version + 1
	statsVersion = statsVersion + 1
end

---Removes statistics of manga that are not in library
function LibraryView.cleanup()
	local changed = false
	for key, _ in pairs(data.Stats) do
		if not Shelf.checkByKey(key) then
			data.Stats[key] = nil
			changed = true
		end
	end
	if changed then
		LibraryView.save()
	end
end

---Saves changes some time after they were made (called every frame)
function LibraryView.update()
	if is_dirty and Timer.getTime(saveTimer) > 3000 then
		LibraryView.save()
	end
end

---Marks data as changed, it will be saved by `LibraryView.update`
local function markDirty()
	if not is_dirty then
		is_dirty = true
		Timer.reset(saveTimer)
	end
end

---@return boolean
---Checks if current sorting or filters use statistics
local function doesViewUseStats()
	local sorting = Settings.LibrarySorting
	return sorting == "Unread" or sorting == "Total chapters" or sorting == "Latest update" or data.Filters.Unread ~= "Off" or data.Filters.Started ~= "Off"
end

---@param manga table
---@return table | nil
---Gives statistics `{Unread, Total, Started, LastUpdate}` of `manga`
function LibraryView.getStats(manga)
	return data.Stats[getMangaKey(manga)]
end

---@param manga table
---@return integer | nil
---Gives unread chapters count for `manga` (saved statistics or counter from last refresh)
---
---Statistics are updated every time counter is computed, so they are preferred
function LibraryView.getUnread(manga)
	local stats = data.Stats[getMangaKey(manga)]
	if stats and stats.Unread then
		return stats.Unread
	end
	return manga.Counter
end

---@param manga table
---@param unread integer
---@param total integer
---@param silent boolean | nil `true` to not rebuild library list now (caller does it later)
---Saves statistics for library `manga`, bookmarks of `manga` should be loaded
function LibraryView.setStats(manga, unread, total, silent)
	local key = getMangaKey(manga)
	if not Shelf.checkByKey(key) then
		return
	end
	local stats = data.Stats[key]
	if not stats then
		stats = {}
		data.Stats[key] = stats
	end
	local started = Cache.getLatestBookmark(manga) ~= nil
	if stats.Unread ~= unread or stats.Total ~= total or stats.Started ~= started then
		stats.Unread = unread
		stats.Total = total
		stats.Started = started
		markDirty()
		if not silent and doesViewUseStats() then
			statsVersion = statsVersion + 1
		end
	end
end

---@param manga table
---@param seq integer sequence number of newest update (from Updates)
---Remembers when new chapters were found for `manga`
function LibraryView.setLatestUpdate(manga, seq)
	local key = getMangaKey(manga)
	if not Shelf.checkByKey(key) then
		return
	end
	local stats = data.Stats[key]
	if not stats then
		stats = {}
		data.Stats[key] = stats
	end
	stats.LastUpdate = seq
	markDirty()
	if Settings.LibrarySorting == "Latest update" then
		statsVersion = statsVersion + 1
	end
end

---@param manga table
---Removes statistics of `manga` (called when it is removed from library)
function LibraryView.removeManga(manga)
	local key = getMangaKey(manga)
	if data.Stats[key] then
		data.Stats[key] = nil
		completeCount = nil
		markDirty()
	end
end

---Removes all statistics (called when library is cleared)
function LibraryView.clearStats()
	data.Stats = {}
	completeCount = nil
	markDirty()
	statsVersion = statsVersion + 1
end

---@param manga table
---@param chapters table chapter list in reading order (1 -> N)
---@return integer
---Counts chapters after latest bookmark, bookmarks of `manga` should be loaded
function LibraryView.countUnread(manga, chapters)
	if #chapters == 0 then
		return 0
	end
	local latest = Cache.getLatestBookmark(manga)
	if not latest then
		return #chapters
	end
	for i = 1, #chapters do
		if chapters[i].Link:gsub("%p", "") == latest then
			if Cache.getBookmark(chapters[i]) == true then
				return #chapters - i
			end
			return #chapters - i + 1
		end
	end
	return #chapters
end

---@return integer, integer
---Computes statistics for one library manga that doesn't have them (called every frame in "LIBRARY" tab)
---
---Gives count of manga that have statistics and count of all manga in library
function LibraryView.computeMissing()
	local count = Shelf.getCount()
	if completeCount == count then
		return count, count
	end
	local list = Shelf.getMangaList(true)
	local ready = 0
	local computed = false
	for i = 1, #list do
		local manga = list[i]
		local key = getMangaKey(manga)
		local stats = data.Stats[key]
		if stats and stats.Total then
			ready = ready + 1
		elseif not computed then
			computed = true
			local chapters = {}
			if Cache.isCached(manga) then
				if not Cache.BookmarksLoaded(manga) then
					Cache.loadBookmarks(manga)
				end
				chapters = Cache.loadChapters(manga, true)
			end
			LibraryView.setStats(manga, LibraryView.countUnread(manga, chapters), #chapters, true)
			ready = ready + 1
			computedSinceBump = computedSinceBump + 1
		end
	end
	if computed and (computedSinceBump >= 10 or ready == #list) then
		computedSinceBump = 0
		if doesViewUseStats() then
			statsVersion = statsVersion + 1
		end
	end
	if ready == #list then
		completeCount = count
	end
	return ready, #list
end

---@return integer
---Gives selected category (`CATEGORY_ALL`, `CATEGORY_NONE` or category ID)
function LibraryView.getCategory()
	if data.Category > 0 and not Categories.get(data.Category) then
		data.Category = CATEGORY_ALL
	elseif data.Category == CATEGORY_NONE and Categories.count() == 0 then
		data.Category = CATEGORY_ALL
	end
	return data.Category
end

---@param id integer
function LibraryView.setCategory(id)
	if data.Category ~= id then
		data.Category = id
		version = version + 1
		markDirty()
	end
end

---@param filter string
---@return string
---Gives state of `filter` (`"Off"`, `"Only"` or `"Exclude"`)
function LibraryView.getFilter(filter)
	return data.Filters[filter] or "Off"
end

---@param filter string
---Switches `filter` to next state
function LibraryView.toggleFilter(filter)
	data.Filters[filter] = table.next(LibraryView.getFilter(filter), LibraryView.FILTER_STATES)
	version = version + 1
	markDirty()
end

---Turns off all filters and clears search
function LibraryView.resetFilters()
	for i = 1, #LibraryView.FILTERS do
		data.Filters[LibraryView.FILTERS[i]] = "Off"
	end
	search = ""
	version = version + 1
	markDirty()
end

---@return boolean
---Checks if any filter is on
function LibraryView.isAnyFilterOn()
	for i = 1, #LibraryView.FILTERS do
		if LibraryView.getFilter(LibraryView.FILTERS[i]) ~= "Off" then
			return true
		end
	end
	return false
end

---@return string
function LibraryView.getSearch()
	return search
end

---@param text string
function LibraryView.setSearch(text)
	text = tostring(text or ""):gsub("[\r\n]", " "):gsub("^%s+", ""):gsub("%s+$", "")
	if text ~= search then
		search = text
		version = version + 1
	end
end

---Switches to next sorting
function LibraryView.nextSorting()
	Settings.LibrarySorting = table.next(Settings.LibrarySorting, LibraryView.SORTINGS)
	Settings.save()
end

---@param sorting string
---@return string
---Gives translated name of `sorting`
function LibraryView.getSortingName(sorting)
	local names = Language[Settings.Language].LIBRARY_SORTING or Language.English.LIBRARY_SORTING
	return names[sorting] or Language.English.LIBRARY_SORTING[sorting] or sorting
end

---@return string
---Gives string that changes every time list that `LibraryView.build` gives can change
function LibraryView.getSignature()
	local signature = version .. ":" .. Categories.getVersion() .. ":" .. Shelf.getCount() .. ":" .. Settings.LibrarySorting
	if doesViewUseStats() then
		signature = signature .. ":" .. statsVersion
	end
	if Settings.LibrarySorting == "Last read" then
		signature = signature .. ":" .. tostring(Cache.getHistory())
	end
	if LibraryView.getFilter("Downloaded") ~= "Off" then
		-- Counting saved chapters walks all of them, so it is done at most once a second
		if savedCount == nil or Timer.getTime(savedCountTimer) > 1000 then
			savedCount = ChapterSaver.getSavedCount()
			Timer.reset(savedCountTimer)
		end
		signature = signature .. ":" .. savedCount
	end
	return signature
end

---@param state string filter state
---@param value boolean
---@return boolean
local function passFilter(state, value)
	if state == "Only" then
		return value
	elseif state == "Exclude" then
		return not value
	end
	return true
end

---@return table, table
---Builds list of manga for "LIBRARY" tab and list of category tabs `{{ID, Name, Count}...}`
---
---Tab `Name` is `nil` for "All" and "Uncategorized" (UI translates them)
function LibraryView.build()
	local source = Shelf.getMangaList()
	local category = LibraryView.getCategory()
	local unreadFilter = LibraryView.getFilter("Unread")
	local startedFilter = LibraryView.getFilter("Started")
	local downloadedFilter = LibraryView.getFilter("Downloaded")
	local downloadedKeys = downloadedFilter ~= "Off" and ChapterSaver.getDownloadedMangaKeys() or {}
	local searchText = search:lower()
	local categoriesList = Categories.getList()

	-- Manga that pass filters and search (category is checked later)
	local passed = {}
	for i = 1, #source do
		local manga = source[i]
		local key = getMangaKey(manga)
		local stats = data.Stats[key]
		local ok = true
		if searchText ~= "" and not manga.Name:lower():find(searchText, 1, true) then
			ok = false
		end
		if ok and unreadFilter ~= "Off" then
			local unread = LibraryView.getUnread(manga) or 0
			ok = passFilter(unreadFilter, unread > 0)
		end
		if ok and startedFilter ~= "Off" then
			local started = stats and stats.Started
			if Cache.BookmarksLoaded(manga) then
				started = Cache.getLatestBookmark(manga) ~= nil
			end
			ok = passFilter(startedFilter, started == true)
		end
		if ok and downloadedFilter ~= "Off" then
			ok = passFilter(downloadedFilter, downloadedKeys[key] == true)
		end
		if ok then
			passed[#passed + 1] = {Manga = manga, Key = key, Index = i, Stats = stats}
		end
	end

	-- Tabs with counts
	local tabs = {}
	if #categoriesList > 0 then
		tabs[1] = {ID = CATEGORY_ALL, Count = #passed}
		local counts = {}
		local uncategorized, uncategorizedAll = 0, 0
		for i = 1, #passed do
			if not Categories.hasAnyByKey(passed[i].Key) then
				uncategorized = uncategorized + 1
			end
		end
		for i = 1, #source do
			if not Categories.hasAnyByKey(getMangaKey(source[i])) then
				uncategorizedAll = uncategorizedAll + 1
			end
		end
		for j = 1, #categoriesList do
			local id = categoriesList[j].ID
			local count = 0
			for i = 1, #passed do
				if Categories.isKeyIn(passed[i].Key, id) then
					count = count + 1
				end
			end
			counts[id] = count
			tabs[#tabs + 1] = {ID = id, Name = categoriesList[j].Name, Count = count}
		end
		if uncategorizedAll > 0 or category == CATEGORY_NONE then
			tabs[#tabs + 1] = {ID = CATEGORY_NONE, Count = uncategorized}
		end
	end

	-- Category
	local entries = {}
	for i = 1, #passed do
		local entry = passed[i]
		if category == CATEGORY_ALL or (category == CATEGORY_NONE and not Categories.hasAnyByKey(entry.Key)) or (category > 0 and Categories.isKeyIn(entry.Key, category)) then
			entries[#entries + 1] = entry
		end
	end

	-- Sorting (ties are kept in "Date added" order)
	local sorting = Settings.LibrarySorting
	local compare
	if sorting == "A-Z" or sorting == "Z-A" then
		for i = 1, #entries do
			entries[i].SortName = entries[i].Manga.Name:lower()
		end
		local direction = sorting == "A-Z"
		compare = function(a, b)
			if a.SortName ~= b.SortName then
				return (a.SortName < b.SortName) == direction
			end
			return a.Index < b.Index
		end
	elseif sorting == "Last read" then
		local rank = {}
		local history = Cache.getHistory()
		for i = 1, #history do
			rank[getMangaKey(history[i])] = i
		end
		for i = 1, #entries do
			entries[i].SortValue = rank[entries[i].Key] or math.huge
		end
		compare = function(a, b)
			if a.SortValue ~= b.SortValue then
				return a.SortValue < b.SortValue
			end
			return a.Index < b.Index
		end
	elseif sorting == "Unread" or sorting == "Total chapters" or sorting == "Latest update" then
		for i = 1, #entries do
			local entry = entries[i]
			if sorting == "Unread" then
				entry.SortValue = LibraryView.getUnread(entry.Manga) or 0
			elseif sorting == "Total chapters" then
				entry.SortValue = entry.Stats and entry.Stats.Total or 0
			else
				entry.SortValue = entry.Stats and entry.Stats.LastUpdate or 0
			end
		end
		compare = function(a, b)
			if a.SortValue ~= b.SortValue then
				return a.SortValue > b.SortValue
			end
			return a.Index < b.Index
		end
	end
	if compare then
		table.sort(entries, compare)
	end

	local list = {}
	for i = 1, #entries do
		list[i] = entries[i].Manga
	end
	return list, tabs
end

---@param tabs table tabs given by `LibraryView.build`
---@param delta integer `1` for next tab, `-1` for previous
---Selects next or previous category tab
function LibraryView.switchCategory(tabs, delta)
	if #tabs == 0 then
		return
	end
	local current = LibraryView.getCategory()
	local index = 1
	for i = 1, #tabs do
		if tabs[i].ID == current then
			index = i
			break
		end
	end
	index = (index - 1 + delta) % #tabs + 1
	LibraryView.setCategory(tabs[index].ID)
end
