---Updates is a list of new chapters found while refreshing library
---
---Entries are stored in `ux0:data/noboru/updates.dat`, newest first
Updates = {}

local logger = create_logger("updates")

local UPDATES_PATH = "ux0:data/noboru/updates.dat"

---Maximum count of entries that are kept
local MAX_ENTRIES = 300

local writeFile = System.writeFile
local closeFile = System.closeFile
local deleteFile = System.deleteFile
local openFile = System.openFile
local readFile = System.readFile
local sizeFile = System.sizeFile
local doesFileExist = System.doesFileExist
local getDate = System.getDate
local getTime = System.getTime

---@type table
---`{Entries = {entry...}, LastSeq = number, LastSeenSeq = number}`
---
---entry = `{Seq, MangaKey, Manga, Chapter, Date}`
local data = {
	Entries = {},
	LastSeq = 0,
	LastSeenSeq = 0
}

---Increases every time list changes (used by UI to know when to rebuild)
local version = 0

---Refresh progress `{Current, Total}` or nil if library refresh isn't running
local refreshProgress = nil

---Chapter tables built for entries (kept outside of entries so they are not saved to file)
local chapterObjects = setmetatable({}, {__mode = "k"})

---@param manga table
---@return string
local function getMangaKey(manga)
	return (manga.ParserID .. manga.Link):gsub("%p", "")
end

---@param link string
---@return string
local function getChapterKey(link)
	return (link:gsub("%p", ""))
end

---@return string
---Gives current date in `YYYY.MM.DD` format
local function getDateString()
	local _, d, mo, y = getDate()
	return string.format("%04d.%02d.%02d", tonumber(y) or 0, tonumber(mo) or 0, tonumber(d) or 0)
end

---@return string
---Gives current time in `HH:MM` format
local function getTimeString()
	local h, mn = getTime()
	return string.format("%02d:%02d", tonumber(h) or 0, tonumber(mn) or 0)
end

---Saves updates list
function Updates.save()
	if doesFileExist(UPDATES_PATH) then
		deleteFile(UPDATES_PATH)
	end
	local fh = openFile(UPDATES_PATH, FCREATE)
	local serializedData = "return " .. table.serialize(data, true)
	writeFile(fh, serializedData, #serializedData)
	closeFile(fh)
end

---Loads updates list
function Updates.load()
	if doesFileExist(UPDATES_PATH) then
		local fh = openFile(UPDATES_PATH, FREAD)
		local loadFunction = load(readFile(fh, sizeFile(fh)))
		closeFile(fh)
		if loadFunction then
			local suc, newData = pcall(loadFunction)
			if suc and type(newData) == "table" and type(newData.Entries) == "table" then
				data = newData
				data.LastSeq = tonumber(data.LastSeq) or 0
				data.LastSeenSeq = tonumber(data.LastSeenSeq) or 0
			else
				logger:error("Can't load updates list")
			end
		end
	end
	version = version + 1
end

---@param manga table
---@param oldChapters table chapters list that was in cache before refresh
---@param newChapters table chapters list that was just received from parser (in reading order 1 -> N)
---@return integer
---Adds chapters from `newChapters` that are not in `oldChapters` to updates list, gives count of added chapters
---
---Nothing is added if `oldChapters` is empty (first time manga is refreshed)
---or if none of old chapters is found in `newChapters` (parser changed links), to avoid flooding the list
function Updates.registerNewChapters(manga, oldChapters, newChapters)
	if #oldChapters == 0 or #newChapters == 0 then
		return 0
	end
	local oldKeys = {}
	for i = 1, #oldChapters do
		oldKeys[getChapterKey(oldChapters[i].Link)] = true
	end
	local mangaKey = getMangaKey(manga)
	local existing = {}
	for i = 1, #data.Entries do
		local entry = data.Entries[i]
		if entry.MangaKey == mangaKey then
			existing[getChapterKey(entry.Chapter.Link)] = true
		end
	end
	local found = {}
	local matched = 0
	for i = 1, #newChapters do
		local chapter = newChapters[i]
		local chapterKey = getChapterKey(chapter.Link)
		if oldKeys[chapterKey] then
			matched = matched + 1
		elseif not existing[chapterKey] then
			found[#found + 1] = chapter
		end
	end
	if matched == 0 or #found == 0 then
		return 0
	end
	local storedManga = CreateManga(manga.Name, manga.Link, manga.ImageLink or "", manga.ParserID, manga.RawLink, manga.BrowserLink)
	if not storedManga then
		return 0
	end
	local date = getDateString()
	local time = getTimeString()
	for i = 1, #found do
		local chapter = {}
		for k, v in pairs(found[i]) do
			if k ~= "Manga" and type(v) ~= "function" then
				chapter[k] = v
			end
		end
		data.LastSeq = data.LastSeq + 1
		table.insert(
			data.Entries,
			1,
			{
				Seq = data.LastSeq,
				MangaKey = mangaKey,
				Manga = storedManga,
				Chapter = chapter,
				Date = date,
				Time = time
			}
		)
	end
	while #data.Entries > MAX_ENTRIES do
		data.Entries[#data.Entries] = nil
	end
	version = version + 1
	LibraryView.setLatestUpdate(manga, data.LastSeq)
	return #found
end

---@return table
---Gives list of entries for manga that are in library (newest first)
function Updates.getList()
	local list = {}
	for i = 1, #data.Entries do
		local entry = data.Entries[i]
		if Shelf.checkByKey(entry.MangaKey) then
			list[#list + 1] = entry
		end
	end
	return list
end

---@param entry table
---@return table
---Gives chapter table (with `Manga` field) for `entry`, that can be used by Reader and ChapterSaver
function Updates.getChapter(entry)
	local chapter = chapterObjects[entry]
	if not chapter then
		chapter = {}
		for k, v in pairs(entry.Chapter) do
			chapter[k] = v
		end
		chapter.Manga = entry.Manga
		chapterObjects[entry] = chapter
	end
	return chapter
end

---@return integer
---Gives count of entries user hasn't seen yet
function Updates.getNewCount()
	local count = 0
	for i = 1, #data.Entries do
		local entry = data.Entries[i]
		if entry.Seq > data.LastSeenSeq and Shelf.checkByKey(entry.MangaKey) then
			count = count + 1
		end
	end
	return count
end

---Marks all entries as seen
function Updates.markSeen()
	if data.LastSeenSeq ~= data.LastSeq then
		data.LastSeenSeq = data.LastSeq
		Updates.save()
		version = version + 1
	end
end

---@param entry table
---@return boolean
---Checks if `entry` wasn't seen by user
function Updates.isNew(entry)
	return entry.Seq > data.LastSeenSeq
end

---Removes all entries
function Updates.clear()
	data.Entries = {}
	data.LastSeenSeq = data.LastSeq
	Updates.save()
	version = version + 1
end

---@return integer
---Gives version of list (changes every time list is changed)
function Updates.getVersion()
	return version
end

---@param current integer | nil
---@param total integer | nil
---Sets library refresh progress (`nil` when refresh is finished)
function Updates.setRefreshProgress(current, total)
	if current and total then
		refreshProgress = {Current = current, Total = total}
	else
		refreshProgress = nil
	end
end

---@return table | nil
---Gives `{Current, Total}` if library refresh is running
function Updates.getRefreshProgress()
	return refreshProgress
end
