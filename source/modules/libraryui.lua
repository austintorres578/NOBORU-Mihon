---LibraryUI is a set of menus (shown with Extra) for library options, categories management
---and choosing categories of manga
LibraryUI = {}

---Text input that is waiting for result: `nil`, `"SEARCH"`, `"ADD"` or `"RENAME"`
local keyboardMode = nil

---Category ID (for `"RENAME"`) or manga to add to new category (for `"ADD"`)
local keyboardTarget = nil

---Function that updates opened menu after text input is finished
local keyboardReopen = nil

---ID of category that will be deleted if "Delete" is pressed again
local deleteArmedID = nil

local FILTER_LABELS = {
	Unread = "FILTER_UNREAD",
	Started = "FILTER_STARTED",
	Downloaded = "FILTER_DOWNLOADED"
}

local FILTER_STATE_LABELS = {
	Off = "FILTER_OFF",
	Only = "FILTER_ONLY",
	Exclude = "FILTER_EXCLUDE"
}

---@param key string
---@return string
---Gives text from `LIBRARY` section of current language (English if it is missing)
local function getText(key)
	local section = Language[Settings.Language].LIBRARY
	return section and section[key] or Language.English.LIBRARY[key] or key
end

LibraryUI.getText = getText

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

---@param key string
---@param prefix string
---@return integer | nil
---Gives category ID from option key like `"Cat:12"`
local function parseID(key, prefix)
	local id = key:match("^" .. prefix .. ":(%d+)$")
	return id and tonumber(id)
end

---@param mode string
---@param title string
---@param default string
---@param target any
---@param reopen function | nil
local function showKeyboard(mode, title, default, target, reopen)
	keyboardMode = mode
	keyboardTarget = target
	keyboardReopen = reopen
	Keyboard.show(title, default or "", 128, TYPE_DEFAULT, MODE_TEXT, OPT_NO_AUTOCAP)
end

local openLibraryMenu, openManageMenu, openCategoryMenu, openMangaCategories

---@param selectedKey string | nil option to highlight
---Opens library options: search, sorting, filters and categories
openLibraryMenu = function(selectedKey)
	deleteArmedID = nil
	local items = {"Search"}
	if LibraryView.getSearch() ~= "" then
		items[#items + 1] = "ClearSearch"
	end
	items[#items + 1] = "Sort"
	for i = 1, #LibraryView.FILTERS do
		items[#items + 1] = "Filter:" .. LibraryView.FILTERS[i]
	end
	if LibraryView.isAnyFilterOn() or LibraryView.getSearch() ~= "" then
		items[#items + 1] = "ResetFilters"
	end
	items[#items + 1] = "ManageCategories"
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				if key == "Search" then
					local search = LibraryView.getSearch()
					return search ~= "" and (getText("SEARCH") .. ": " .. search) or getText("SEARCH")
				elseif key == "ClearSearch" then
					return getText("SEARCH_CLEAR")
				elseif key == "Sort" then
					return getText("SORT") .. ": " .. LibraryView.getSortingName(Settings.LibrarySorting)
				elseif key == "ResetFilters" then
					return getText("RESET_FILTERS")
				elseif key == "ManageCategories" then
					return getText("MANAGE_CATEGORIES")
				end
				local filter = key:match("^Filter:(.+)$")
				if filter then
					return getText(FILTER_LABELS[filter]) .. ": " .. getText(FILTER_STATE_LABELS[LibraryView.getFilter(filter)])
				end
				return key
			end,
			OnAction = function(key)
				if key == "Search" then
					showKeyboard("SEARCH", getText("SEARCH"), LibraryView.getSearch())
					return "close"
				elseif key == "ClearSearch" then
					LibraryView.setSearch("")
					openLibraryMenu("Search")
				elseif key == "Sort" then
					LibraryView.nextSorting()
				elseif key == "ResetFilters" then
					LibraryView.resetFilters()
					openLibraryMenu("Search")
				elseif key == "ManageCategories" then
					openManageMenu()
				else
					local filter = key:match("^Filter:(.+)$")
					if filter then
						LibraryView.toggleFilter(filter)
						openLibraryMenu(key)
					end
				end
				return "stay"
			end
		}
	)
end

---@param selectedKey string | nil option to highlight
---Opens list of categories with "Add category" option
openManageMenu = function(selectedKey)
	deleteArmedID = nil
	local items = {"Back", "AddCategory"}
	local list = Categories.getList()
	for i = 1, #list do
		items[#items + 1] = "Cat:" .. list[i].ID
	end
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				if key == "Back" then
					return "< " .. getText("BACK")
				elseif key == "AddCategory" then
					return "+ " .. getText("ADD_CATEGORY")
				end
				local id = parseID(key, "Cat")
				local category = id and Categories.get(id)
				if category then
					return category.Name .. " (" .. Categories.getMangaCount(id) .. ")"
				end
				return key
			end,
			OnAction = function(key)
				if key == "Back" then
					openLibraryMenu("ManageCategories")
				elseif key == "AddCategory" then
					showKeyboard(
						"ADD",
						getText("CATEGORY_NAME"),
						"",
						nil,
						function(newID)
							openManageMenu(newID and ("Cat:" .. newID) or "AddCategory")
						end
					)
				else
					local id = parseID(key, "Cat")
					if id and Categories.get(id) then
						openCategoryMenu(id)
					end
				end
				return "stay"
			end
		}
	)
end

---@param id integer category ID
---@param selectedKey string | nil option to highlight
---Opens options of one category: rename, move, delete
openCategoryMenu = function(id, selectedKey)
	local category = Categories.get(id)
	if not category then
		openManageMenu()
		return
	end
	local list = Categories.getList()
	local position = 1
	for i = 1, #list do
		if list[i].ID == id then
			position = i
			break
		end
	end
	local items = {"Back", "Rename"}
	if position > 1 then
		items[#items + 1] = "MoveUp"
	end
	if position < #list then
		items[#items + 1] = "MoveDown"
	end
	items[#items + 1] = "Delete"
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				local current = Categories.get(id)
				local name = current and current.Name or ""
				if key == "Back" then
					return "< " .. name
				elseif key == "Rename" then
					return getText("RENAME_CATEGORY")
				elseif key == "MoveUp" then
					return getText("MOVE_UP")
				elseif key == "MoveDown" then
					return getText("MOVE_DOWN")
				elseif key == "Delete" then
					if deleteArmedID == id then
						return string.format(getText("DELETE_CONFIRM"), name)
					end
					return getText("DELETE_CATEGORY")
				end
				return key
			end,
			OnAction = function(key)
				if key ~= "Delete" then
					deleteArmedID = nil
				end
				if key == "Back" then
					openManageMenu("Cat:" .. id)
				elseif key == "Rename" then
					local current = Categories.get(id)
					showKeyboard(
						"RENAME",
						getText("CATEGORY_NAME"),
						current and current.Name or "",
						id,
						function()
							openCategoryMenu(id, "Rename")
						end
					)
				elseif key == "MoveUp" or key == "MoveDown" then
					Categories.move(id, key == "MoveUp" and -1 or 1)
					openCategoryMenu(id, key)
				elseif key == "Delete" then
					if deleteArmedID == id then
						deleteArmedID = nil
						Categories.remove(id)
						openManageMenu("AddCategory")
					else
						deleteArmedID = id
					end
				end
				return "stay"
			end
		}
	)
end

---@param manga table
---@param selectedKey string | nil option to highlight
---Opens list of categories with checkboxes for `manga`
openMangaCategories = function(manga, selectedKey)
	local items = {}
	local list = Categories.getList()
	for i = 1, #list do
		items[#items + 1] = "MCat:" .. list[i].ID
	end
	items[#items + 1] = "AddCategory"
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				if key == "AddCategory" then
					return "+ " .. getText("ADD_CATEGORY")
				end
				local id = parseID(key, "MCat")
				local category = id and Categories.get(id)
				if category then
					return (Categories.isMangaIn(manga, id) and "[x] " or "[  ] ") .. category.Name
				end
				return key
			end,
			OnAction = function(key)
				if key == "AddCategory" then
					showKeyboard(
						"ADD",
						getText("CATEGORY_NAME"),
						"",
						manga,
						function(newID)
							openMangaCategories(manga, newID and ("MCat:" .. newID) or "AddCategory")
						end
					)
				else
					local id = parseID(key, "MCat")
					if id and Categories.get(id) then
						Categories.setManga(manga, id, not Categories.isMangaIn(manga, id))
					end
				end
				return "stay"
			end
		}
	)
end

---Opens library options menu
function LibraryUI.openLibraryMenu()
	openLibraryMenu()
end

---@param manga table
---Opens menu where categories of library `manga` can be chosen
function LibraryUI.openMangaCategories(manga)
	openMangaCategories(manga)
end

---@return boolean
---Checks if text input started by LibraryUI is not finished
function LibraryUI.isWaitingInput()
	return keyboardMode ~= nil
end

---Handles result of text input (called every frame in menu)
function LibraryUI.update()
	if keyboardMode and Keyboard.getState() ~= RUNNING then
		local mode, target, reopen = keyboardMode, keyboardTarget, keyboardReopen
		keyboardMode, keyboardTarget, keyboardReopen = nil, nil, nil
		local newID = nil
		if Keyboard.getState() == FINISHED then
			local text = Keyboard.getInput() or ""
			if mode == "SEARCH" then
				LibraryView.setSearch(text)
			elseif mode == "ADD" then
				local reason
				newID, reason = Categories.add(text)
				if newID and target then
					Categories.setManga(target, newID, true)
				elseif reason == "exists" then
					Notifications.push(string.format(getText("CATEGORY_EXISTS"), text))
				end
			elseif mode == "RENAME" then
				local _, reason = Categories.rename(target, text)
				if reason == "exists" then
					Notifications.push(string.format(getText("CATEGORY_EXISTS"), text))
				end
			end
		end
		Keyboard.clear()
		if reopen then
			reopen(newID)
		end
	end
end
