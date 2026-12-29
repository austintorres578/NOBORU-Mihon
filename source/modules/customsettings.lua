CuSettings = {}

local customSettings = {}

local writeFile = System.writeFile
local closeFile = System.closeFile
local deleteFile = System.deleteFile
local openFile = System.openFile
local readFile = System.readFile
local sizeFile = System.sizeFile
local doesFileExist = System.doesFileExist

---All custom settings with their default values
---`"Default"` means "use global setting" for reader options and "off" for chapter filters
local DEFAULTS = {
	Orientation = "Default",
	ReaderDirection = "Default",
	-- reading direction to go back to when webtoon mode is turned off with Cross in reader
	WebtoonPrev = "Default",
	ZoomReader = "Default",
	ChapterSorting = "Default",
	HideRead = "Default",
	DownloadedOnly = "Default",
	StarredOnly = "Default"
}

---@param settings table | nil
---@return table
---Fills missing values in `settings` (for example from files saved by older versions) with defaults
local function withDefaults(settings)
	settings = type(settings) == "table" and settings or {}
	for k, v in pairs(DEFAULTS) do
		if settings[k] == nil then
			settings[k] = v
		end
	end
	return settings
end

---@param manga table
---@return string
---Gives key for specific `manga`
local keyCache = setmetatable({}, {__mode = "k"})
local function getKey(manga)
	local cached = keyCache[manga]
	if cached and cached.ParserID == manga.ParserID and cached.Link == manga.Link then
		return cached.Key
	end
	local key = (manga.ParserID .. manga.Link):gsub("%p", "")
	keyCache[manga] = {ParserID = manga.ParserID, Link = manga.Link, Key = key}
	return key
end

---@param manga table
---@param key string | nil
---Saves custom settings for specific `manga`
local function save(manga, key)
	key = key or getKey(manga)
	if customSettings[key] then
		if doesFileExist("ux0:data/noboru/cusettings/" .. key .. ".ini") then
			deleteFile("ux0:data/noboru/cusettings/" .. key .. ".ini")
		end
		local file = openFile("ux0:data/noboru/cusettings/" .. key .. ".ini", FCREATE)
		local saveData = table.serialize(customSettings[key])
		writeFile(file, saveData, #saveData)
		closeFile(file)
	end
end

---@param manga table
---@param key string | nil
---@return boolean
---Deletes save file for `manga` if all settings are set to defaults gives `false` if file was deleted
local function resetToDefault(manga, key)
	key = key or getKey(manga)
	for _, v in pairs(customSettings[key]) do
		if v ~= "Default" then
			return true
		end
	end
	if doesFileExist("ux0:data/noboru/cusettings/" .. key .. ".ini") then
		deleteFile("ux0:data/noboru/cusettings/" .. key .. ".ini")
	end
	return false
end

---@param manga table
---@return table
---Gives `manga` custom settings `{Orientation, ReaderDirection, ZoomReader, ChapterSorting, HideRead, DownloadedOnly, StarredOnly}`
function CuSettings.load(manga)
	local key = getKey(manga)
	if customSettings[key] then
		return customSettings[key]
	end
	if doesFileExist("ux0:data/noboru/cusettings/" .. key .. ".ini") then
		local file = openFile("ux0:data/noboru/cusettings/" .. key .. ".ini", FREAD)
		local loadSettingsFunction = load("return " .. readFile(file, sizeFile(file)))
		closeFile(file)
		if loadSettingsFunction then
			local suc, settings = pcall(loadSettingsFunction)
			customSettings[key] = withDefaults(suc and settings or nil)
			return customSettings[key]
		end
	end
	customSettings[key] = withDefaults()
	return customSettings[key]
end

---@param manga table
---@return boolean
---Gives `true` if reader opens `manga` in webtoon mode (its own setting, or global one when it uses default)
function CuSettings.isWebtoon(manga)
	if type(manga) ~= "table" or not manga.ParserID or not manga.Link then
		return false
	end
	local direction = CuSettings.load(manga).ReaderDirection
	if direction == "Default" then
		direction = Settings.ReaderDirection
	end
	return direction == "WEBTOON"
end

---@param manga table
---@param name string
---@param value any
---Sets custom setting `name` to `value` for `manga` and saves it
function CuSettings.set(manga, name, value)
	local key = getKey(manga)
	CuSettings.load(manga)
	customSettings[key][name] = value
	if resetToDefault(manga, key) then
		save(manga, key)
	end
end

---@param manga table
---Changes orientation settings for `manga`
function CuSettings.changeOrientation(manga)
	local key = getKey(manga)
	customSettings[key].Orientation = table.next(customSettings[key].Orientation, {"Vertical", "Horizontal", "Auto", "Default"})
	if resetToDefault(manga, key) then
		save(manga, key)
	end
end

---@param manga table
---Changes readDirection settings for `manga`
function CuSettings.changeDirection(manga)
	local key = getKey(manga)
	customSettings[key].ReaderDirection = table.next(customSettings[key].ReaderDirection, {"RIGHT", "LEFT", "DOWN", "WEBTOON", "Default"})
	if resetToDefault(manga, key) then
		save(manga, key)
	end
end

---@param manga table
---Changes zoom settings for `manga`
function CuSettings.changeZoom(manga)
	local key = getKey(manga)
	customSettings[key].ZoomReader = table.next(customSettings[key].ZoomReader, {"Smart", "Width", "Height", "Default"})
	if resetToDefault(manga, key) then
		save(manga, key)
	end
end
