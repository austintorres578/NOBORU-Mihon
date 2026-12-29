---Categories are user made groups of library manga (one manga can be in several categories)
---
---Stored in `ux0:data/noboru/categories.dat`
Categories = {}

local logger = create_logger("categories")

local CATEGORIES_PATH = "ux0:data/noboru/categories.dat"

---Maximum length of category name
local MAX_NAME_LENGTH = 40

local writeFile = System.writeFile
local closeFile = System.closeFile
local deleteFile = System.deleteFile
local openFile = System.openFile
local readFile = System.readFile
local sizeFile = System.sizeFile
local doesFileExist = System.doesFileExist

---@type table
---`{List = {{ID = number, Name = string}...}, NextID = number, Manga = {[mangaKey] = {[ID] = true}}}`
---
---`List` is in user defined order
local data = {
	List = {},
	NextID = 1,
	Manga = {}
}

---Increases every time categories or manga in them are changed (used by UI to know when to rebuild)
local version = 0

---@param manga table
---@return string
local function getMangaKey(manga)
	return (manga.ParserID .. manga.Link):gsub("%p", "")
end

---@param name string
---@return string
---Removes spaces at start and end of `name` and line breaks, cuts it to `MAX_NAME_LENGTH`
local function cleanName(name)
	name = tostring(name or ""):gsub("[\r\n\t]", " "):gsub("^%s+", ""):gsub("%s+$", "")
	-- Don't leave broken UTF-8 character at the end
	return Utf8Prefix(name, MAX_NAME_LENGTH)
end

---@param id integer
---@return integer | nil
---Gives position of category with `id` in `data.List`
local function getIndex(id)
	for i = 1, #data.List do
		if data.List[i].ID == id then
			return i
		end
	end
	return nil
end

---Saves categories
function Categories.save()
	if doesFileExist(CATEGORIES_PATH) then
		deleteFile(CATEGORIES_PATH)
	end
	local fh = openFile(CATEGORIES_PATH, FCREATE)
	local serializedData = "return " .. table.serialize(data, true)
	writeFile(fh, serializedData, #serializedData)
	closeFile(fh)
end

---Loads categories
function Categories.load()
	if doesFileExist(CATEGORIES_PATH) then
		local fh = openFile(CATEGORIES_PATH, FREAD)
		local loadFunction = load(readFile(fh, sizeFile(fh)))
		closeFile(fh)
		if loadFunction then
			local suc, newData = pcall(loadFunction)
			if suc and type(newData) == "table" and type(newData.List) == "table" then
				data.List = {}
				local maxID = 0
				for i = 1, #newData.List do
					local category = newData.List[i]
					if type(category) == "table" and tonumber(category.ID) and type(category.Name) == "string" then
						data.List[#data.List + 1] = {ID = tonumber(category.ID), Name = category.Name}
						maxID = math.max(maxID, tonumber(category.ID))
					end
				end
				data.NextID = math.max(tonumber(newData.NextID) or 1, maxID + 1)
				data.Manga = type(newData.Manga) == "table" and newData.Manga or {}
			else
				logger:error("Can't load categories")
			end
		end
	end
	version = version + 1
end

---Removes data of manga that are not in library anymore and of deleted categories
function Categories.cleanup()
	local changed = false
	for key, set in pairs(data.Manga) do
		if type(set) ~= "table" or not Shelf.checkByKey(key) then
			data.Manga[key] = nil
			changed = true
		else
			for id, _ in pairs(set) do
				if not getIndex(id) then
					set[id] = nil
					changed = true
				end
			end
			if next(set) == nil then
				data.Manga[key] = nil
				changed = true
			end
		end
	end
	if changed then
		Categories.save()
		version = version + 1
	end
end

---@return integer
function Categories.getVersion()
	return version
end

---@return table
---Gives list of categories `{{ID, Name}...}` in user order (don't modify it)
function Categories.getList()
	return data.List
end

---@return integer
function Categories.count()
	return #data.List
end

---@param id integer
---@return table | nil
---Gives category `{ID, Name}` with `id`
function Categories.get(id)
	local index = getIndex(id)
	return index and data.List[index]
end

---@param name string
---@param exceptID integer | nil
---@return boolean
---Checks if there is category with same `name` (case insensitive), category with `exceptID` is ignored
function Categories.exists(name, exceptID)
	name = cleanName(name):lower()
	for i = 1, #data.List do
		local category = data.List[i]
		if category.ID ~= exceptID and category.Name:lower() == name then
			return true
		end
	end
	return false
end

---@param name string
---@return integer | nil, string | nil
---Creates new category at the end of list, gives its ID or `nil` and reason (`"empty"` or `"exists"`)
function Categories.add(name)
	name = cleanName(name)
	if name == "" then
		return nil, "empty"
	end
	if Categories.exists(name) then
		return nil, "exists"
	end
	local id = data.NextID
	data.NextID = id + 1
	data.List[#data.List + 1] = {ID = id, Name = name}
	Categories.save()
	version = version + 1
	return id
end

---@param id integer
---@param name string
---@return boolean, string | nil
---Renames category, gives `false` and reason (`"empty"`, `"exists"` or `"missing"`) if it can't be done
function Categories.rename(id, name)
	local category = Categories.get(id)
	if not category then
		return false, "missing"
	end
	name = cleanName(name)
	if name == "" then
		return false, "empty"
	end
	if Categories.exists(name, id) then
		return false, "exists"
	end
	category.Name = name
	Categories.save()
	version = version + 1
	return true
end

---@param id integer
---Deletes category (manga stay in library)
function Categories.remove(id)
	local index = getIndex(id)
	if index then
		table.remove(data.List, index)
		for key, set in pairs(data.Manga) do
			set[id] = nil
			if next(set) == nil then
				data.Manga[key] = nil
			end
		end
		Categories.save()
		version = version + 1
	end
end

---@param id integer
---@param delta integer `-1` to move up, `1` to move down
---Moves category in list
function Categories.move(id, delta)
	local index = getIndex(id)
	local newIndex = index and index + delta
	if newIndex and newIndex >= 1 and newIndex <= #data.List then
		data.List[index], data.List[newIndex] = data.List[newIndex], data.List[index]
		Categories.save()
		version = version + 1
	end
end

---@param mangaKey string
---@param id integer
---@return boolean
function Categories.isKeyIn(mangaKey, id)
	local set = data.Manga[mangaKey]
	return set ~= nil and set[id] == true
end

---@param mangaKey string
---@return boolean
---Checks if manga with `mangaKey` is at least in one category
function Categories.hasAnyByKey(mangaKey)
	local set = data.Manga[mangaKey]
	return set ~= nil and next(set) ~= nil
end

---@param manga table
---@param id integer
---@return boolean
function Categories.isMangaIn(manga, id)
	return Categories.isKeyIn(getMangaKey(manga), id)
end

---@param manga table
---@param id integer
---@param value boolean
---Adds `manga` to category or removes it from category
function Categories.setManga(manga, id, value)
	if not getIndex(id) then
		return
	end
	local key = getMangaKey(manga)
	local set = data.Manga[key]
	if value then
		if not set then
			set = {}
			data.Manga[key] = set
		end
		set[id] = true
	elseif set then
		set[id] = nil
		if next(set) == nil then
			data.Manga[key] = nil
		end
	end
	Categories.save()
	version = version + 1
end

---@param id integer
---@return integer
---Gives count of library manga in category
function Categories.getMangaCount(id)
	local count = 0
	for key, set in pairs(data.Manga) do
		if set[id] and Shelf.checkByKey(key) then
			count = count + 1
		end
	end
	return count
end

---@param manga table
---Removes `manga` from all categories (called when manga is removed from library)
function Categories.removeManga(manga)
	local key = getMangaKey(manga)
	if data.Manga[key] then
		data.Manga[key] = nil
		Categories.save()
		version = version + 1
	end
end

---Removes all manga from all categories (called when library is cleared), categories are kept
function Categories.clearManga()
	data.Manga = {}
	Categories.save()
	version = version + 1
end
