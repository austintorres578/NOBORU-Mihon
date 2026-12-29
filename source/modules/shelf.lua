Shelf = {}

---@type table
---Local table that stores all mangas that is in database
local shelf = {}

local writeFile = System.writeFile
local closeFile = System.closeFile
local deleteFile = System.deleteFile
local openFile = System.openFile
local readFile = System.readFile
local sizeFile = System.sizeFile
local doesFileExist = System.doesFileExist
local doesDirExist = System.doesDirExist

---@param Manga table
---@return string
---Gives key for a given `manga`
local function getKey(Manga)
	return (Manga.ParserID .. Manga.Link):gsub("%p", "")
end

---@param unsorted boolean | nil `true` to keep "Date added" order
---@return table
---Gets Library manga list
function Shelf.getMangaList(unsorted)
	local mangaList = {}
	local uma0_flag = doesDirExist("uma0:data/noboru")
	for i = 1, #shelf do
		local m = shelf[i]
		if m.Location ~= "uma0" or uma0_flag then
			mangaList[#mangaList + 1] = m
		end
	end
	if unsorted then
		return mangaList
	end
	if Settings.LibrarySorting == "A-Z" then
		table.sort(
			mangaList,
			function(a, b)
				return a.Name < b.Name
			end
		)
	elseif Settings.LibrarySorting == "Z-A" then
		table.sort(
			mangaList,
			function(a, b)
				return a.Name > b.Name
			end
		)
	end
	return mangaList
end

---uma0 check for `Shelf.getCount` (it is called every frame, so the check is done at most once a second)
local uma0_cached_flag = nil
local uma0_timer = Timer.new()

---@return integer
---Gives count of manga in library (same manga as in `Shelf.getMangaList`, without sorting)
function Shelf.getCount()
	if uma0_cached_flag == nil or Timer.getTime(uma0_timer) > 1000 then
		uma0_cached_flag = doesDirExist("uma0:data/noboru")
		Timer.reset(uma0_timer)
	end
	local uma0_flag = uma0_cached_flag
	local count = 0
	for i = 1, #shelf do
		if shelf[i].Location ~= "uma0" or uma0_flag then
			count = count + 1
		end
	end
	return count
end

---@param manga table
---Adds `manga` to database
function Shelf.addManga(manga)
	local key = getKey(manga)
	if not shelf[key] then
		shelf[#shelf + 1] = manga
		shelf[key] = #shelf
		Shelf.save()
	end
end

---@param manga table
---@return boolean
---Checks if `manga` is in library
function Shelf.check(manga)
	return shelf[getKey(manga)] ~= nil
end

---@param key string
---@return boolean
function Shelf.checkByKey(key)
	return shelf[key] ~= nil
end

---@param manga table
---Removes `manga` from library
function Shelf.removeManga(manga)
	local key = getKey(manga)
	if shelf[key] then
		local n = shelf[key]
		table.remove(shelf, n)
		shelf[key] = nil
		for i = n, #shelf do
			local k = getKey(shelf[i])
			shelf[k] = shelf[k] - 1
		end
		Shelf.save()
		Categories.removeManga(manga)
		LibraryView.removeManga(manga)
	end
end

---Saves library to `ux0:data/noboru/save.dat`
function Shelf.save()
	local mangaTable = {}
	for k = 1, #shelf do
		local m = shelf[k]
		local key = getKey(m)
		mangaTable[k] = CreateManga(m.Name, m.Link, m.ImageLink, m.ParserID, m.RawLink, m.BrowserLink)
		mangaTable[k].Data = m.Data
		mangaTable[k].Path = "cache/" .. key .. "/cover.image"
		mangaTable[k].Location = m.Location or "ux0"
		mangaTable[key] = k
	end
	local save = "return " .. table.serialize(mangaTable, true)
	if doesFileExist("ux0:data/noboru/save.dat") then
		deleteFile("ux0:data/noboru/save.dat")
	end
	local f = openFile("ux0:data/noboru/save.dat", FCREATE)
	writeFile(f, save, #save)
	closeFile(f)
end

---Loads library from `ux0:data/noboru/save.dat`
function Shelf.load()
	if doesFileExist("ux0:data/noboru/save.dat") then
		local f = openFile("ux0:data/noboru/save.dat", FREAD)
		local loadDataFunction = load(readFile(f, sizeFile(f)))
		closeFile(f)
		if loadDataFunction then
			shelf = loadDataFunction() or {}
		end
	end
	Shelf.save()
end

---Resets library
function Shelf.clear()
	shelf = {}
	Shelf.save()
	Categories.clearManga()
	LibraryView.clearStats()
end
