---ExtensionsUI is list of extensions (catalogs from repositories) shown in "EXTENSIONS" tab
---and menus (shown with Extra) to install, update, uninstall catalogs and manage repositories
ExtensionsUI = {}

local getText = function(key)
	return Extensions.getText(key)
end

---Filtered and sorted list of entries shown in tab
local list = {}
local listSignature = nil

---Languages of all entries (for language filter), `"ALL"` is first
local languages = {"ALL"}

---Text input that is waiting for result: `nil` or `"ADD_REPO"`
local keyboardMode = nil

---File (uninstall) or repository link (remove) that will be removed if option is pressed again
local armedKey = nil

---Marked catalogs for actions on several catalogs at once `[file] = true` (like selection in Mihon)
local marked = {}

---Increases when marks are changed (cached counts of marked catalogs are made again)
local markVersion = 0

---Color of marked rows (drawn over selection highlight, so it is transparent)
local COLOR_MARKED = Color.new(65, 105, 225, 60)

local function getSignature()
	return Extensions.getVersion() .. ":" .. tostring(Settings.NSFW) .. ":" .. Extensions.getLanguage()
end

---@param entry table
---@return integer
local function getGroup(entry)
	if entry.Update then
		return 1
	elseif entry.Installed then
		return 2
	end
	return 3
end

local function rebuild()
	local entries = Extensions.getEntries()
	local lang = Extensions.getLanguage()
	local langSet = {}
	list = {}
	for i = 1, #entries do
		local entry = entries[i]
		if Settings.NSFW or not entry.NSFW then
			langSet[entry.Lang] = true
			if lang == "ALL" or entry.Lang == lang or entry.Lang == "DIF" then
				list[#list + 1] = entry
			end
		end
	end
	table.sort(
		list,
		function(a, b)
			local ga, gb = getGroup(a), getGroup(b)
			if ga ~= gb then
				return ga < gb
			end
			local na, nb = a.Name:upper(), b.Name:upper()
			if na ~= nb then
				return na < nb
			end
			return a.File < b.File
		end
	)
	langSet["DIF"] = nil
	langSet[lang] = lang ~= "ALL" or nil
	languages = {}
	for code, _ in pairs(langSet) do
		languages[#languages + 1] = code
	end
	table.sort(languages)
	table.insert(languages, 1, "ALL")
	listSignature = getSignature()
end

---@return table
---Gives list of entries shown in tab (rebuilds it if extensions were changed)
function ExtensionsUI.getList()
	if listSignature ~= getSignature() then
		rebuild()
	end
	return list
end

---File of selected entry and list it was selected in (to keep selection on same entry when list is sorted again)
local trackedFile = nil
local trackedSignature = nil

---@param index integer index selected by selector
---@return integer
---Gives index of entry that was selected before list was rebuilt (installed catalog moves to other group)
---
---Call every frame with current selected index, set selector to result if it is different
function ExtensionsUI.fixSelection(index)
	local current = ExtensionsUI.getList()
	if index > 0 and trackedFile and trackedSignature ~= listSignature then
		local found = nil
		for i = 1, #current do
			if current[i].File == trackedFile then
				found = i
				break
			end
		end
		index = found or math.min(index, #current)
	end
	trackedFile = current[index] and current[index].File or nil
	trackedSignature = listSignature
	return index
end

---@param code string
---@return string
local function getLanguageName(code)
	if code == "ALL" then
		return getText("ALL_LANGUAGES")
	end
	return Language[Settings.Language].PARSERS[code] or Language.English.PARSERS[code] or code
end

---@return string
---Gives label of language filter
function ExtensionsUI.getLanguageLabel()
	return getText("LANGUAGE") .. ": " .. getLanguageName(Extensions.getLanguage())
end

---Switches language filter to next language
function ExtensionsUI.nextLanguage()
	ExtensionsUI.getList()
	Extensions.setLanguage(table.next(Extensions.getLanguage(), languages))
end

---@return string | nil
---Gives message that is shown when list is empty
function ExtensionsUI.getEmptyMessage()
	if #ExtensionsUI.getList() > 0 then
		return nil
	end
	if Extensions.isLoading() then
		return getText("LOADING")
	end
	local err = Extensions.getError()
	if err then
		return string.format(getText("LOAD_ERROR"), err)
	end
	if #Extensions.getRepos() == 0 then
		return getText("NO_REPOS")
	end
	return getText("NO_EXTENSIONS")
end

---@param text string
---@param font any
---@param maxWidth number
---@return string
local shortenCache = {}
local shortenCacheSize = 0

local function shortenText(text, font, maxWidth)
	local cacheKey = text .. "\0" .. maxWidth
	if shortenCache[cacheKey] then
		return shortenCache[cacheKey]
	end
	if shortenCacheSize > 300 then
		shortenCache = {}
		shortenCacheSize = 0
	end
	shortenCacheSize = shortenCacheSize + 1
	if Font.getTextWidth(font, text) <= maxWidth then
		shortenCache[cacheKey] = text
		return text
	end
	local chars = {}
	for c in it_utf8(text) do
		chars[#chars + 1] = c
	end
	local count = #chars
	while count > 0 and Font.getTextWidth(font, table.concat(chars, "", 1, count) .. "...") > maxWidth do
		count = count - 1
	end
	local result = table.concat(chars, "", 1, count) .. "..."
	shortenCache[cacheKey] = result
	return result
end

---@param entry table
---@param y number bottom of row
---Draws one row of extensions list (row is 75 pixels high, like catalogs list)
function ExtensionsUI.drawRow(entry, y)
	if marked[entry.File] then
		Graphics.fillRect(215, 945, y - 75, y - 1, COLOR_MARKED)
		Graphics.fillRect(215, 220, y - 75, y - 1, COLOR_ROYAL_BLUE)
	end
	local versionText = ""
	if entry.Installed and entry.InstalledVersion then
		versionText = "v" .. entry.InstalledVersion
		if entry.Update then
			local is_newer = entry.Version and entry.Version > entry.InstalledVersion
			versionText = versionText .. " > " .. (is_newer and ("v" .. entry.Version) or getText("VERSION_NEW"))
		end
	elseif entry.Version then
		versionText = "v" .. entry.Version
	end
	local versionWidth = Font.getTextWidth(FONT16, versionText)
	local name = shortenText(entry.Name, FONT26, 600 - versionWidth)
	Font.print(FONT26, 225, y - 70, name, entry.Installed and COLOR_FONT or COLOR_SUBFONT)
	local width = Font.getTextWidth(FONT26, name)
	local tagY = y - 70 + Font.getTextHeight(FONT26, name) - Font.getTextHeight(FONT16, "A")
	local function tag(text, color)
		Font.print(FONT16, 232 + width, tagY, text, color)
		width = width + Font.getTextWidth(FONT16, text) + 7
	end
	if entry.NSFW then
		tag("NSFW", COLOR_ROYAL_BLUE)
	end
	if entry.Broken then
		tag(getText("BROKEN_TAG"), COLOR_CRIMSON)
	end
	Font.print(FONT16, 935 - versionWidth, y - 65, versionText, COLOR_SUBFONT)
	local langText = getLanguageName(entry.Lang)
	Font.print(FONT16, 935 - Font.getTextWidth(FONT16, langText), y - 15 - Font.getTextHeight(FONT16, langText), langText, COLOR_SUBFONT)
	local statusText, statusColor
	if entry.State == "INSTALLING" then
		statusText, statusColor = getText("INSTALLING"), COLOR_ROYAL_BLUE
	elseif entry.State == "QUEUED" then
		statusText, statusColor = getText("QUEUED"), COLOR_ROYAL_BLUE
	elseif entry.Update then
		statusText, statusColor = getText("UPDATE_TAG"), COLOR_CRIMSON
	elseif entry.Installed then
		statusText, statusColor = entry.Repo and getText("INSTALLED_TAG") or getText("LOCAL_TAG"), COLOR_FONT
	else
		statusText, statusColor = getText("NOT_INSTALLED_TAG"), COLOR_SUBFONT
	end
	Font.print(FONT16, 225, y - 23 - Font.getTextHeight(FONT16, statusText), statusText, statusColor)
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

---@param file string
---@return table | nil
local function findEntry(file)
	local entries = Extensions.getEntries()
	for i = 1, #entries do
		if entries[i].File == file then
			return entries[i]
		end
	end
	return nil
end

local openEntryMenu, openOptionsMenu, openReposMenu, openRepoMenu, openMarkedMenu

---@return table
---Gives marked entries that still exist (marks of catalogs that are gone are removed)
local function getMarkedEntries()
	local result = {}
	local entries = Extensions.getEntries()
	local present = {}
	for i = 1, #entries do
		local entry = entries[i]
		present[entry.File] = true
		if marked[entry.File] then
			result[#result + 1] = entry
		end
	end
	for file, _ in pairs(marked) do
		if not present[file] then
			marked[file] = nil
			markVersion = markVersion + 1
		end
	end
	return result
end

---@return integer
---Gives count of marked catalogs
function ExtensionsUI.getMarkedCount()
	local count = 0
	for _, _ in pairs(marked) do
		count = count + 1
	end
	return count
end

---@return boolean
---Checks if some catalogs are marked (then Cross and touch mark catalogs instead of opening them)
function ExtensionsUI.isMarking()
	return next(marked) ~= nil
end

---@param entry table | nil
---Marks `entry` or removes its mark
function ExtensionsUI.toggleMark(entry)
	if not entry then
		return
	end
	armedKey = nil
	marked[entry.File] = not marked[entry.File] or nil
	markVersion = markVersion + 1
end

---Removes all marks
function ExtensionsUI.clearMarks()
	armedKey = nil
	marked = {}
	markVersion = markVersion + 1
end

---Marks all catalogs shown in tab (with current language filter)
function ExtensionsUI.markAll()
	local current = ExtensionsUI.getList()
	for i = 1, #current do
		marked[current[i].File] = true
	end
	markVersion = markVersion + 1
end

---@param filter function
---@return table
---Gives files of marked entries that `filter(entry)` accepts
local function markedFiles(filter)
	local files = {}
	local entries = getMarkedEntries()
	for i = 1, #entries do
		if filter(entries[i]) then
			files[#files + 1] = entries[i].File
		end
	end
	return files
end

local function canInstall(entry)
	return entry.Repo ~= nil and not entry.Installed and not entry.State
end

local function canUpdate(entry)
	return entry.Repo ~= nil and entry.Update and not entry.State
end

local function canUninstall(entry)
	return entry.Installed and not entry.State
end

---@param file string
---@param selectedKey string | nil
---Opens actions of installed catalog
openEntryMenu = function(file, selectedKey)
	local entry = findEntry(file)
	if not entry then
		Extra.close()
		return
	end
	local items = {"Close"}
	if entry.Repo and not entry.State then
		items[#items + 1] = entry.Update and "Update" or "Reinstall"
	end
	if not entry.State then
		items[#items + 1] = "Uninstall"
	end
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey) or (#items > 1 and 2 or 1),
			GetLabel = function(key)
				if key == "Close" then
					return "< " .. entry.Name
				elseif key == "Update" then
					return getText("UPDATE")
				elseif key == "Reinstall" then
					return getText("REINSTALL")
				elseif key == "Uninstall" then
					if armedKey == file then
						return string.format(getText("UNINSTALL_CONFIRM"), entry.Name)
					end
					return getText("UNINSTALL")
				end
				return key
			end,
			OnAction = function(key)
				if key ~= "Uninstall" then
					armedKey = nil
				end
				if key == "Close" then
					return "close"
				elseif key == "Update" or key == "Reinstall" then
					Extensions.install(file)
					return "close"
				elseif key == "Uninstall" then
					if armedKey == file then
						armedKey = nil
						Extensions.uninstall(file)
						return "close"
					end
					armedKey = file
				end
				return "stay"
			end
		}
	)
end

---@param entry table
---Installs catalog of `entry` or opens its actions if it is installed
function ExtensionsUI.select(entry)
	if entry and ExtensionsUI.isMarking() then
		ExtensionsUI.toggleMark(entry)
		return
	end
	if not entry or entry.State then
		return
	end
	armedKey = nil
	if entry.Installed then
		openEntryMenu(entry.File)
	else
		Extensions.install(entry.File)
	end
end

---@param selectedKey string | nil
---Opens options of extensions tab
openOptionsMenu = function(selectedKey)
	armedKey = nil
	local items = {"UpdateAll", "Refresh", "Language", "MarkAll", "Repos"}
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				if key == "UpdateAll" then
					return string.format(getText("UPDATE_ALL"), Extensions.getUpdatesCount())
				elseif key == "MarkAll" then
					return string.format(getText("MARK_ALL"), #ExtensionsUI.getList())
				elseif key == "Refresh" then
					return getText("REFRESH")
				elseif key == "Language" then
					return ExtensionsUI.getLanguageLabel()
				elseif key == "Repos" then
					return getText("MANAGE_REPOS")
				end
				return key
			end,
			OnAction = function(key)
				if key == "UpdateAll" then
					Extensions.updateAll()
					return "close"
				elseif key == "Refresh" then
					Extensions.refresh()
					return "close"
				elseif key == "Language" then
					ExtensionsUI.nextLanguage()
				elseif key == "MarkAll" then
					ExtensionsUI.markAll()
					if ExtensionsUI.isMarking() then
						openMarkedMenu()
					end
				elseif key == "Repos" then
					openReposMenu()
				end
				return "stay"
			end
		}
	)
end

---@param selectedKey string | nil
---Opens list of repositories
openReposMenu = function(selectedKey)
	armedKey = nil
	local items = {"Back", "AddRepo"}
	local repos = Extensions.getRepos()
	local has_default = false
	for i = 1, #repos do
		items[#items + 1] = "Repo:" .. i
		if repos[i] == Extensions.DEFAULT_REPO then
			has_default = true
		end
	end
	if not has_default then
		items[#items + 1] = "RestoreDefault"
	end
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				if key == "Back" then
					return "< " .. getText("BACK")
				elseif key == "AddRepo" then
					return "+ " .. getText("ADD_REPO")
				elseif key == "RestoreDefault" then
					return "+ " .. getText("RESTORE_DEFAULT")
				end
				local index = tonumber(key:match("^Repo:(%d+)$") or "")
				local repoUrl = index and Extensions.getRepos()[index]
				if repoUrl then
					local info = Extensions.getRepoInfo(repoUrl)
					local count = info.Status == "READY" and (" (" .. info.Count .. ")") or ""
					return info.Name .. count
				end
				return key
			end,
			OnAction = function(key)
				if key == "Back" then
					openOptionsMenu("Repos")
				elseif key == "AddRepo" then
					keyboardMode = "ADD_REPO"
					Keyboard.show(getText("REPO_LINK"), "https://github.com/", 256, TYPE_DEFAULT, MODE_TEXT, OPT_NO_AUTOCAP)
				elseif key == "RestoreDefault" then
					Extensions.addRepo(Extensions.DEFAULT_REPO)
					openReposMenu("AddRepo")
				else
					local index = tonumber(key:match("^Repo:(%d+)$") or "")
					local repoUrl = index and Extensions.getRepos()[index]
					if repoUrl then
						openRepoMenu(repoUrl)
					end
				end
				return "stay"
			end
		}
	)
end

---@param repoUrl string
---@param selectedKey string | nil
---Opens options of one repository: move, remove
openRepoMenu = function(repoUrl, selectedKey)
	local repos = Extensions.getRepos()
	local position = indexOf(repos, repoUrl)
	if not position then
		openReposMenu()
		return
	end
	local items = {"Back"}
	if position > 1 then
		items[#items + 1] = "MoveUp"
	end
	if position < #repos then
		items[#items + 1] = "MoveDown"
	end
	items[#items + 1] = "Remove"
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey),
			GetLabel = function(key)
				if key == "Back" then
					return "< " .. Extensions.getRepoInfo(repoUrl).Name
				elseif key == "MoveUp" then
					return getText("MOVE_UP")
				elseif key == "MoveDown" then
					return getText("MOVE_DOWN")
				elseif key == "Remove" then
					return armedKey == repoUrl and getText("REMOVE_REPO_CONFIRM") or getText("REMOVE_REPO")
				end
				return key
			end,
			OnAction = function(key)
				if key ~= "Remove" then
					armedKey = nil
				end
				if key == "Back" then
					openReposMenu("Repo:" .. position)
				elseif key == "MoveUp" or key == "MoveDown" then
					Extensions.moveRepo(repoUrl, key == "MoveUp" and -1 or 1)
					openRepoMenu(repoUrl, key)
				elseif key == "Remove" then
					if armedKey == repoUrl then
						armedKey = nil
						Extensions.removeRepo(repoUrl)
						openReposMenu("AddRepo")
					else
						armedKey = repoUrl
					end
				end
				return "stay"
			end
		}
	)
end

---@param selectedKey string | nil
---Opens actions for marked catalogs
openMarkedMenu = function(selectedKey)
	local items = {"Close", "Install", "Update", "Uninstall", "MarkAll", "ClearMarks"}
	-- labels are asked every frame, counts are made again only when catalogs or marks change
	local cache = {}
	local function counts()
		local signature = Extensions.getVersion() .. ":" .. markVersion
		if cache.Signature ~= signature then
			cache.Signature = signature
			cache[1], cache[2], cache[3] = #markedFiles(canInstall), #markedFiles(canUpdate), #markedFiles(canUninstall)
		end
		return cache[1], cache[2], cache[3]
	end
	Extra.openMenu(
		{
			Items = items,
			Selected = indexOf(items, selectedKey) or 2,
			GetLabel = function(key)
				local installCount, updateCount, uninstallCount = counts()
				if key == "Close" then
					return "< " .. string.format(getText("MARKED"), ExtensionsUI.getMarkedCount())
				elseif key == "Install" then
					return string.format(getText("INSTALL_MARKED"), installCount)
				elseif key == "Update" then
					return string.format(getText("UPDATE_MARKED"), updateCount)
				elseif key == "Uninstall" then
					if armedKey == "MARKED" then
						return string.format(getText("UNINSTALL_MARKED_CONFIRM"), uninstallCount)
					end
					return string.format(getText("UNINSTALL_MARKED"), uninstallCount)
				elseif key == "MarkAll" then
					return string.format(getText("MARK_ALL"), #ExtensionsUI.getList())
				elseif key == "ClearMarks" then
					return getText("CLEAR_MARKS")
				end
				return key
			end,
			OnAction = function(key)
				if key ~= "Uninstall" then
					armedKey = nil
				end
				if key == "Close" then
					return "close"
				elseif key == "Install" or key == "Update" then
					local files = markedFiles(key == "Install" and canInstall or canUpdate)
					if #files > 0 then
						Extensions.installMany(files, key == "Install" and "INSTALLED_COUNT" or "UPDATED_COUNT")
						ExtensionsUI.clearMarks()
						return "close"
					end
				elseif key == "Uninstall" then
					local files = markedFiles(canUninstall)
					if #files > 0 then
						if armedKey == "MARKED" then
							Extensions.uninstallMany(files)
							ExtensionsUI.clearMarks()
							return "close"
						end
						armedKey = "MARKED"
					end
				elseif key == "MarkAll" then
					ExtensionsUI.markAll()
				elseif key == "ClearMarks" then
					ExtensionsUI.clearMarks()
					return "close"
				end
				return "stay"
			end
		}
	)
end

---Opens options menu of extensions tab (actions for marked catalogs if some are marked)
function ExtensionsUI.openOptions()
	if ExtensionsUI.isMarking() then
		armedKey = nil
		openMarkedMenu()
	else
		openOptionsMenu()
	end
end

---Handles result of text input (called every frame in menu)
function ExtensionsUI.update()
	if keyboardMode and Keyboard.getState() ~= RUNNING then
		local mode = keyboardMode
		keyboardMode = nil
		if Keyboard.getState() == FINISHED and mode == "ADD_REPO" then
			local text = Keyboard.getInput() or ""
			local suc, reason = Extensions.addRepo(text)
			if suc then
				Notifications.push(getText("REPO_ADDED"))
			elseif reason == "exists" then
				Notifications.push(getText("REPO_EXISTS"))
			elseif text ~= "" and text ~= "https://github.com/" then
				Notifications.push(getText("REPO_BAD"))
			end
		end
		Keyboard.clear()
		if mode == "ADD_REPO" and Extra.getStatus() ~= "END" then
			openReposMenu("AddRepo")
		end
	end
end
