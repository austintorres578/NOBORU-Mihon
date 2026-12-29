---CatalogFilter filters list of catalogs in "CATALOGS" tab: search by name, language, favourites only
---
---Language is `Settings.ParserLanguage` (same as "Preferred catalog language" setting),
---favourites only is `Settings.CatalogsFavouritesOnly`, search text is kept until app is closed
CatalogFilter = {}

local search = ""

---Text input that is waiting for result: `nil` or `"SEARCH"`
local keyboardMode = nil

---Cache of filtered list
local cachedSource, cachedKey, cachedList = nil, nil, {}

---@param key string
---@return string
---Gives text from `CATALOG_FILTER` section of current language (English if it is missing)
local function getText(key)
	local section = Language[Settings.Language].CATALOG_FILTER
	return section and section[key] or Language.English.CATALOG_FILTER[key] or key
end

CatalogFilter.getText = getText

---@return string
function CatalogFilter.getSearch()
	return search
end

---@param text string
function CatalogFilter.setSearch(text)
	search = tostring(text or ""):gsub("[\r\n\t]", " "):gsub("^%s+", ""):gsub("%s+$", "")
end

---@return integer
---Gives count of filters that are on (language isn't counted, it was in settings before)
function CatalogFilter.getActiveCount()
	local count = 0
	if search ~= "" then
		count = count + 1
	end
	if Settings.CatalogsFavouritesOnly then
		count = count + 1
	end
	return count
end

---@return string
---Gives string that changes when filters change (UI resets selection then)
function CatalogFilter.getSignature()
	return search .. "\0" .. tostring(Settings.CatalogsFavouritesOnly) .. "\0" .. tostring(Settings.ParserLanguage)
end

---@param list table list from `GetParserList()`
---@return table
---Gives catalogs from `list` that match search and favourites filter
function CatalogFilter.apply(list)
	if search == "" and not Settings.CatalogsFavouritesOnly then
		return list
	end
	local key = CatalogFilter.getSignature()
	if cachedSource == list and cachedKey == key then
		return cachedList
	end
	local needle = search:lower()
	local result = {}
	for i = 1, #list do
		local parser = list[i]
		local matches = true
		if Settings.CatalogsFavouritesOnly and not Settings.FavouriteParsers[parser.ID] then
			matches = false
		end
		if matches and needle ~= "" then
			local name = tostring(parser.Name or ""):lower()
			local link = tostring(parser.Link or ""):lower()
			matches = name:find(needle, 1, true) ~= nil or link:find(needle, 1, true) ~= nil
		end
		if matches then
			result[#result + 1] = parser
		end
	end
	cachedSource, cachedKey, cachedList = list, key, result
	return result
end

---@return string
local function getLanguageName()
	local code = Settings.ParserLanguage
	return Language[Settings.Language].PARSERS[code] or Language.English.PARSERS[code] or code
end

---@param items table
---@param key string | nil
---@return integer | nil
local function indexOf(items, key)
	for i = 1, #items do
		if items[i] == key then
			return i
		end
	end
	return nil
end

local openMenu

---@param selectedKey string | nil option to highlight
---Opens filters of catalogs list
openMenu = function(selectedKey)
	local items = {"Search"}
	if search ~= "" then
		items[#items + 1] = "ClearSearch"
	end
	items[#items + 1] = "Language"
	items[#items + 1] = "Show"
	if CatalogFilter.getActiveCount() > 0 then
		items[#items + 1] = "Reset"
	end
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				if key == "Search" then
					return search ~= "" and (getText("SEARCH") .. ": " .. search) or getText("SEARCH")
				elseif key == "ClearSearch" then
					return getText("SEARCH_CLEAR")
				elseif key == "Language" then
					return getText("LANGUAGE") .. ": " .. getLanguageName()
				elseif key == "Show" then
					return getText("SHOW") .. ": " .. (Settings.CatalogsFavouritesOnly and getText("SHOW_FAVOURITES") or getText("SHOW_ALL"))
				elseif key == "Reset" then
					return getText("RESET")
				end
				return key
			end,
			OnAction = function(key)
				if key == "Search" then
					keyboardMode = "SEARCH"
					Keyboard.show(getText("CATALOG_NAME"), search, 128, TYPE_DEFAULT, MODE_TEXT, OPT_NO_AUTOCAP)
					return "close"
				elseif key == "ClearSearch" then
					CatalogFilter.setSearch("")
					openMenu("Search")
				elseif key == "Language" then
					Settings.ParserLanguage = table.next(Settings.ParserLanguage, GetParserLanguages())
					ChangeNSFW()
					Settings.save()
				elseif key == "Show" then
					Settings.CatalogsFavouritesOnly = not Settings.CatalogsFavouritesOnly
					Settings.save()
					openMenu("Show")
				elseif key == "Reset" then
					CatalogFilter.setSearch("")
					Settings.CatalogsFavouritesOnly = false
					Settings.save()
					openMenu("Search")
				end
				return "stay"
			end
		}
	)
end

---Opens filters menu
function CatalogFilter.openMenu()
	openMenu()
end

---Handles result of text input (called every frame in menu)
function CatalogFilter.update()
	if keyboardMode and Keyboard.getState() ~= RUNNING then
		local mode = keyboardMode
		keyboardMode = nil
		if Keyboard.getState() == FINISHED and mode == "SEARCH" then
			CatalogFilter.setSearch(Keyboard.getInput())
		end
		Keyboard.clear()
	end
end
