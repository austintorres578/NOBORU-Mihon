---Extensions is a manager of catalogs (parsers) like extensions in Mihon:
---it gets list of catalogs from repositories, installs, updates and uninstalls them one by one
---
---Repository is GitHub folder (`https://github.com/owner/repo` means folder `parsers` of default branch,
---`https://github.com/owner/repo/tree/branch/folder` means given folder) or link to index `.json` file:
---`{"name": "Repo name", "catalogs": [{"file": "[EN]Site.lua", "url": "https://...", "name": "Site", "lang": "ENG", "version": 1, "nsfw": false}]}`
---
---Files without language tag at start of name are support files (like `.autoupdate.lua` that defines `HTML_entities`
---used by catalogs), they are hidden, installed with first catalog of repository and loaded before catalogs
---
---Stored in `ux0:data/noboru/extensions.dat`
Extensions = {}

local logger = create_logger("extensions")
-- trail of user actions in noboru.log ("[action]" lines), see Logger FILE_LEVEL
local trail = create_logger("action")

local DATA_PATH = "ux0:data/noboru/extensions.dat"
local PARSERS_PATH = "ux0:data/noboru/parsers/"
local TEMP_PATH = "ux0:data/noboru/temp/"

Extensions.DEFAULT_REPO = "https://github.com/Creckeryop/NOBORU-parsers"

local writeFile = System.writeFile
local closeFile = System.closeFile
local deleteFile = System.deleteFile
local openFile = System.openFile
local readFile = System.readFile
local sizeFile = System.sizeFile
local doesFileExist = System.doesFileExist
local doesDirExist = System.doesDirExist
local listDirectory = System.listDirectory
local createDirectory = System.createDirectory
local rename = System.rename

---Language codes of catalogs from tags in file names like `[EN]Site.lua`
local TAG_LANGUAGES = {
	EN = "ENG",
	ES = "ESP",
	RU = "RUS",
	DE = "DEU",
	DF = "DIF",
	FR = "FRA",
	ID = "IDN",
	IT = "ITA",
	JP = "JAP",
	KR = "KOR",
	PL = "POL",
	PT = "PRT",
	BR = "BRA",
	RAW = "RAW",
	TR = "TUR",
	VI = "VIE",
	TH = "THA",
	AR = "ARA",
	UK = "UKR",
	CN = "CHN",
	RO = "ROU"
}

---@type table
---`Repos` - list of repository links in user order
---
---`Installed` - `[file] = {Repo, Sha, Size}` for files installed by manager
---
---`Known` - `[file] = {Name, Lang, Version, NSFW, Broken}` info got from catalog file when it was loaded last time
---
---`Remote` - `[file] = {Sha, Name, Lang, Version, NSFW, Broken}` info read (not executed) from file in GitHub repository
---
---`Language` - language filter of extensions list (`"ALL"` or language code)
local data = {
	Repos = {Extensions.DEFAULT_REPO},
	Installed = {},
	Known = {},
	Remote = {},
	Language = "ALL"
}

---Progress of reading catalogs of repository `{Current, Total}` or `nil`
local scanProgress = nil

---`[file] = size` of files that are in parsers folder
local installedFiles = {}

---`[repoLink] = {Status = "LOADING" | "READY" | "ERROR", Error = string, Name = string, Items = {...}}`
local repoStates = {}

---Queue of jobs `{F = function, Key = string}` that are executed one by one (they use network)
local jobs = {}
local currentJob = nil
local jobKeys = {}

---`[file] = "QUEUED" | "INSTALLING"`
local fileStates = {}

---Increases on every change, used by UI to rebuild list
local version = 0

---@param link string
---@return table | nil
---Gives repository description from user link (`nil` if link isn't supported)
---
---`{Type = "GITHUB" | "INDEX", Url = normalized link, ListLink = link to get list of files, Name = string, Base = link of folder (INDEX)}`
local function parseRepo(link)
	link = tostring(link or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if link == "" then
		return nil
	end
	if link:find("%.json$") or link:find("%.json%?") then
		if not link:find("^https?://") then
			link = "https://" .. link
		end
		return {
			Type = "INDEX",
			Url = link,
			ListLink = link,
			Base = link:match("^(.*/)[^/]*$") or link,
			Name = link:match("^https?://([^/]+)") or link
		}
	end
	local owner, repo, rest = link:match("^https?://github%.com/([^/]+)/([^/%?#]+)(.*)$")
	if not owner then
		owner, repo, rest = link:match("^github%.com/([^/]+)/([^/%?#]+)(.*)$")
	end
	if not owner then
		owner, repo = link:match("^([%w%-_%.]+)/([%w%-_%.]+)$")
		rest = ""
	end
	if not owner then
		return nil
	end
	repo = repo:gsub("%.git$", "")
	local branch, path = rest:match("^/tree/([^/]+)/?(.*)$")
	if path then
		path = path:gsub("/+$", "")
	end
	if not path or path == "" then
		path = "parsers"
	end
	local normalized = "https://github.com/" .. owner .. "/" .. repo
	local listLink = "https://api.github.com/repos/" .. owner .. "/" .. repo .. "/contents/" .. path
	if branch then
		normalized = normalized .. "/tree/" .. branch .. "/" .. path
		listLink = listLink .. "?ref=" .. branch
	elseif path ~= "parsers" then
		normalized = normalized .. "/tree/HEAD/" .. path
	end
	return {
		Type = "GITHUB",
		Url = normalized,
		ListLink = listLink,
		Name = owner .. "/" .. repo .. (path ~= "parsers" and ("/" .. path) or "")
	}
end

Extensions.parseRepo = parseRepo

---@param file string
---@return boolean
---Checks if `file` is safe name of catalog file (no folders in it)
local function isValidFileName(file)
	-- `string.sub` works with UTF-8 characters in this app, so patterns are used to check name
	return type(file) == "string" and #file > 4 and #file < 128 and file:find("%.lua$") ~= nil and not file:find("[/\\:%c]") and not file:find("%.%.")
end

---@param file string
---@return boolean
---Checks if `file` is support file (not catalog): catalogs have language tag at start (`[EN]Site.lua`),
---support files are like `.autoupdate.lua` (upstream) or `00_NoboruSupport.lua` (Golden-dreamer fork)
local function isSupportFile(file)
	return file:find("^%.") ~= nil or file:find("^%[") == nil
end

Extensions.isSupportFile = isSupportFile

---@param file string
---@return string name, string lang
---Gives catalog name and language from file name like `[EN]Site.lua` or `[ES EN]Site.lua`
local function parseFileName(file)
	local base = file:gsub("%.lua$", "")
	local codes = {}
	for tag in base:gmatch("%[([^%]]*)%]") do
		for code in tag:gmatch("[^%s,]+") do
			codes[#codes + 1] = code:upper()
		end
	end
	local name = base:gsub("%b[]", ""):gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then
		name = base
	end
	local lang = "DIF"
	if #codes == 1 then
		lang = TAG_LANGUAGES[codes[1]] or codes[1]
	end
	return name, lang
end

---@param path string
---@return string | nil
local function readAll(path)
	if not doesFileExist(path) then
		return nil
	end
	local fh = openFile(path, FREAD)
	local content = readFile(fh, sizeFile(fh))
	closeFile(fh)
	return content
end

---@param path string
---@param content string
---Writes `content` to `path.new` first and replaces `path` only after file is written,
---so power loss never leaves `path` half-written (`path.new` is picked up on next start, see `recoverFile`)
local function writeAll(path, content)
	local newPath = path .. ".new"
	if doesFileExist(newPath) then
		deleteFile(newPath)
	end
	local fh = openFile(newPath, FCREATE)
	writeFile(fh, content, #content)
	closeFile(fh)
	if doesFileExist(path) then
		deleteFile(path)
	end
	rename(newPath, path)
end

---@param path string
---Finishes write that was interrupted between deleting old file and renaming new one
local function recoverFile(path)
	local newPath = path .. ".new"
	if doesFileExist(newPath) then
		if doesFileExist(path) then
			-- old file is still complete, new one may be not
			deleteFile(newPath)
		else
			rename(newPath, path)
		end
	end
end

local function bump()
	version = version + 1
end

---Saves extensions data
function Extensions.save()
	local serializedData = "return " .. table.serialize(data, true)
	writeAll(DATA_PATH, serializedData)
end

---Loads extensions data
function Extensions.load()
	recoverFile(DATA_PATH)
	local content = readAll(DATA_PATH)
	if content then
		local loadFunction = load(content)
		if loadFunction then
			local suc, newData = pcall(loadFunction)
			if suc and type(newData) == "table" then
				if type(newData.Repos) == "table" then
					data.Repos = {}
					for i = 1, #newData.Repos do
						local repo = parseRepo(newData.Repos[i])
						if repo then
							data.Repos[#data.Repos + 1] = repo.Url
						end
					end
				end
				data.Installed = type(newData.Installed) == "table" and newData.Installed or {}
				data.Known = type(newData.Known) == "table" and newData.Known or {}
				data.Remote = type(newData.Remote) == "table" and newData.Remote or {}
				data.Language = type(newData.Language) == "string" and newData.Language or "ALL"
			else
				logger:error("Can't load extensions data")
			end
		end
	end
	bump()
end

---Finds files that are in parsers folder
function Extensions.scanInstalled()
	installedFiles = {}
	if not doesDirExist(PARSERS_PATH) then
		createDirectory(PARSERS_PATH)
	end
	local list = listDirectory(PARSERS_PATH) or {}
	local recovered = false
	for i = 1, #list do
		local v = list[i]
		if not v.directory and v.name:find("%.lua%.new$") then
			recoverFile(PARSERS_PATH .. v.name:gsub("%.new$", ""))
			recovered = true
		end
	end
	if recovered then
		list = listDirectory(PARSERS_PATH) or {}
	end
	for i = 1, #list do
		local v = list[i]
		if not v.directory and v.name:find("%.lua$") then
			installedFiles[v.name] = tonumber(v.size) or 0
		end
	end
	for file, _ in pairs(data.Installed) do
		if not installedFiles[file] then
			data.Installed[file] = nil
		end
	end
	bump()
end

---@return table
---Gives list of installed file names, support files first and others in alphabet order (order of loading)
function Extensions.getInstalledFiles()
	local list = {}
	for file, _ in pairs(installedFiles) do
		list[#list + 1] = file
	end
	table.sort(
		list,
		function(a, b)
			local sa, sb = isSupportFile(a), isSupportFile(b)
			if sa ~= sb then
				return sa
			end
			return a < b
		end
	)
	return list
end

---@param file string
---@return boolean success, string | nil error
---Executes catalog `file` from parsers folder and remembers info about catalogs created by it
function Extensions.loadFile(file)
	local path = PARSERS_PATH .. file
	SetParserLoadingFile(file)
	local suc, err = pcall(dofile, path)
	SetParserLoadingFile(nil)
	if not suc then
		logger:error("Can't load " .. path .. ":" .. tostring(err))
	end
	if not isSupportFile(file) then
		local parsers = GetParsersByFile(file)
		if #parsers > 0 then
			local names = {}
			local info = {Version = 0, NSFW = false, Broken = true}
			for i = 1, #parsers do
				local p = parsers[i]
				names[#names + 1] = p.Name
				info.Version = math.max(info.Version, tonumber(p.Version) or 0)
				info.NSFW = info.NSFW or p.NSFW == true
				info.Broken = info.Broken and p.Disabled == true
				if info.Lang == nil then
					info.Lang = p.Lang
				elseif info.Lang ~= p.Lang then
					info.Lang = "DIF"
				end
			end
			table.sort(names)
			info.Name = table.concat(names, ", ")
			data.Known[file] = info
		end
	end
	bump()
	return suc, err
end

---Loads all installed catalogs (called once at start)
function Extensions.loadAll()
	Extensions.scanInstalled()
	local files = Extensions.getInstalledFiles()
	for i = 1, #files do
		Extensions.loadFile(files[i])
	end
	pcall(Extensions.save)
end

---@param text string
---@return string | nil
---Waits for string from `link` (must be called inside job)
local function requestString(link)
	local t = {}
	Threads.insertTask(
		t,
		{
			Type = "StringRequest",
			Link = link,
			Table = t,
			Index = "text"
		}
	)
	while Threads.check(t) do
		coroutine.yield()
	end
	return t.text
end

---@param key string
---@param f function
---@param first boolean | nil put job at start of queue
---@return boolean
---Adds job to queue (if job with same `key` isn't there)
local function addJob(key, f, first)
	if jobKeys[key] then
		return false
	end
	local job = {Key = key, F = f}
	jobKeys[key] = job
	if first then
		table.insert(jobs, 1, job)
	else
		jobs[#jobs + 1] = job
	end
	return true
end

---@return boolean
local function isWifiEnabled()
	return Threads.netActionUnSafe(Network.isWifiEnabled)
end

---@param content string
---@return table | nil
---Reads info about catalogs from text of catalog file without executing it
---
---`{Name, Lang, Version, NSFW, Broken}` or `nil` if `Parser:new` with constant arguments isn't found
local function readCatalogInfo(content)
	local names = {}
	local info = {Version = 0}
	local pattern = 'Parser:new%(%s*"([^"]*)"%s*,%s*"[^"]*"%s*,%s*"([^"]*)"%s*,%s*"[^"]*"%s*,?%s*([%d%.]*)'
	for name, lang, ver in content:gmatch(pattern) do
		names[#names + 1] = name
		info.Version = math.max(info.Version, tonumber(ver) or 0)
		if info.Lang == nil then
			info.Lang = lang
		elseif info.Lang ~= lang then
			info.Lang = "DIF"
		end
	end
	if #names == 0 then
		return nil
	end
	table.sort(names)
	info.Name = table.concat(names, ", ")
	info.NSFW = content:find("%.NSFW%s*=%s*true") ~= nil
	-- catalog is broken if all its catalogs are disabled by author
	local disabledCount = 0
	for _ in content:gmatch("%.Disabled%s*=%s*true") do
		disabledCount = disabledCount + 1
	end
	info.Broken = disabledCount >= #names
	return info
end

Extensions.readCatalogInfo = readCatalogInfo

---@param repoUrl string
---@param file string
---@return string
---Gives key of `data.Remote` (same file name can be in several repositories)
local function remoteKey(repoUrl, file)
	return repoUrl .. "|" .. file
end

---@return boolean
---Checks if jobs other than reading catalogs (install, update, list download) are waiting
local function hasWaitingUserJobs()
	for i = 1, #jobs do
		if not jobs[i].Key:find("^Scan:") then
			return true
		end
	end
	return false
end

---@param repoUrl string
---@return string | nil `"AGAIN"` if reading was paused because other jobs are waiting
---Downloads catalogs of GitHub repository that weren't read yet to know their names, versions and NSFW flags
local function scanRepo(repoUrl)
	local state = repoStates[repoUrl]
	if not state or state.Status ~= "READY" then
		return
	end
	local todo = {}
	for i = 1, #state.Items do
		local item = state.Items[i]
		local remote = data.Remote[remoteKey(repoUrl, item.File)]
		if not isSupportFile(item.File) and item.Sha and not (remote and remote.Sha == item.Sha) then
			todo[#todo + 1] = item
		end
	end
	local changed = 0
	for i = 1, #todo do
		if hasWaitingUserJobs() then
			-- user wants to install something, continue reading after that
			if changed > 0 then
				Extensions.save()
			end
			scanProgress = nil
			return "AGAIN"
		end
		scanProgress = {Current = i, Total = #todo}
		local item = todo[i]
		local content = requestString(item.Link)
		if content and content ~= "" then
			local info = readCatalogInfo(content) or {}
			info.Sha = item.Sha
			data.Remote[remoteKey(repoUrl, item.File)] = info
			changed = changed + 1
			bump()
			if changed % 10 == 0 then
				Extensions.save()
			end
		end
	end
	scanProgress = nil
	if changed > 0 then
		Extensions.save()
	end
	bump()
end

---@return table | nil
---Gives progress of reading catalogs `{Current, Total}` or `nil`
function Extensions.getScanProgress()
	return scanProgress
end

---@param repoUrl string
---Downloads list of files of repository
local function fetchRepo(repoUrl)
	local repo = parseRepo(repoUrl)
	local state = repoStates[repoUrl] or {Items = {}}
	repoStates[repoUrl] = state
	if not repo then
		state.Status = "ERROR"
		state.Error = "Bad link"
		bump()
		return
	end
	state.Name = state.Name or repo.Name
	state.Status = "LOADING"
	state.Error = nil
	bump()
	local text = requestString(repo.ListLink)
	if not text or text == "" then
		state.Status = "ERROR"
		state.Error = "No response"
		bump()
		return
	end
	local suc, json = pcall(decode_json, text)
	if not suc or type(json) ~= "table" then
		state.Status = "ERROR"
		state.Error = "Bad answer"
		bump()
		return
	end
	local items = {}
	if repo.Type == "GITHUB" then
		if json.message then
			state.Status = "ERROR"
			state.Error = tostring(json.message)
			bump()
			return
		end
		for i = 1, #json do
			local v = json[i]
			if type(v) == "table" and v.type == "file" and isValidFileName(v.name) and type(v.download_url) == "string" then
				local name, lang = parseFileName(v.name)
				items[#items + 1] = {
					File = v.name,
					Name = name,
					Lang = lang,
					Sha = type(v.sha) == "string" and v.sha or nil,
					Size = tonumber(v.size),
					Link = v.download_url
				}
			end
		end
	else
		if type(json.name) == "string" and json.name ~= "" then
			state.Name = json.name
		end
		local list = type(json.catalogs) == "table" and json.catalogs or json
		for i = 1, #list do
			local v = list[i]
			if type(v) == "table" and isValidFileName(v.file) then
				local name, lang = parseFileName(v.file)
				local link = type(v.url) == "string" and v.url or (repo.Base .. v.file)
				items[#items + 1] = {
					File = v.file,
					Name = type(v.name) == "string" and v.name or name,
					Lang = type(v.lang) == "string" and v.lang or lang,
					Version = tonumber(v.version),
					NSFW = v.nsfw == true,
					Sha = type(v.sha) == "string" and v.sha or nil,
					Link = link
				}
			end
		end
	end
	state.Items = items
	state.Status = "READY"
	-- forget info about files that are not in repository anymore
	if repo.Type == "GITHUB" then
		local present = {}
		for i = 1, #items do
			present[remoteKey(repoUrl, items[i].File)] = true
		end
		local prefix = repoUrl .. "|"
		for key, _ in pairs(data.Remote) do
			if (key:find(prefix, 1, true) == 1 and not present[key]) or not key:find("|", 1, true) then
				data.Remote[key] = nil
			end
		end
		addJob(
			"Scan:" .. repoUrl,
			function()
				return scanRepo(repoUrl)
			end
		)
	end
	bump()
end

---@param entry table
---@return boolean
---Checks if newer version of installed `entry` is in repository
local function hasUpdate(entry)
	local size = installedFiles[entry.File]
	if not size or not entry.Repo then
		return false
	end
	local installed = data.Installed[entry.File]
	local known = data.Known[entry.File]
	if entry.Sha and installed and installed.Sha then
		return entry.Sha ~= installed.Sha
	elseif entry.Size then
		-- file was downloaded by old updater (byte copy of file in repository), so sizes are equal if it is same
		return entry.Size ~= size
	elseif entry.Version and known and known.Version then
		return entry.Version > known.Version
	end
	return false
end

---@param item table repository item
---@param repoUrl string
---@return table
---Gives entry of extensions list for repository `item`
---
---Entry is `{File, Name, Lang, Version, InstalledVersion, NSFW, Repo, Sha, Size, Installed, Update, Broken, State}`
local function makeEntry(item, repoUrl)
	local known = data.Known[item.File]
	local is_installed = installedFiles[item.File] ~= nil
	local loaded = is_installed and known or nil
	-- info read from current version of file in repository
	local remote = data.Remote[remoteKey(repoUrl, item.File)]
	if remote and (remote.Sha ~= item.Sha or remote.Name == nil) then
		remote = nil
	end
	local broken
	if loaded then
		broken = loaded.Broken
	elseif remote then
		broken = remote.Broken
	else
		broken = known and known.Broken
	end
	local entry = {
		File = item.File,
		Name = (loaded and loaded.Name) or (remote and remote.Name) or item.Name,
		Lang = (loaded and loaded.Lang) or (remote and remote.Lang) or item.Lang,
		Version = item.Version or (remote and remote.Version),
		NSFW = item.NSFW or (remote and remote.NSFW) or (known and known.NSFW) or false,
		Repo = repoUrl,
		Sha = item.Sha,
		Size = item.Size,
		Installed = is_installed,
		Broken = broken or false,
		State = fileStates[item.File]
	}
	entry.InstalledVersion = loaded and loaded.Version or nil
	entry.Update = hasUpdate(entry)
	return entry
end

---@param file string
---@return table entry
---Gives info about `file` from repositories (`nil` if file isn't in any repository)
local function findRepoItem(file)
	for i = 1, #data.Repos do
		local state = repoStates[data.Repos[i]]
		if state and state.Items then
			for j = 1, #state.Items do
				if state.Items[j].File == file then
					return state.Items[j], data.Repos[i]
				end
			end
		end
	end
	return nil
end

---@param item table repository item
---@param repoUrl string
---Downloads, checks and loads catalog file (must be called inside job)
local function installItem(item, repoUrl)
	local file = item.File
	fileStates[file] = "INSTALLING"
	bump()
	local tempPath = TEMP_PATH .. "ext_" .. file
	local key = {}
	Threads.addTask(
		key,
		{
			Type = "FileDownload",
			Link = item.Link,
			Path = tempPath
		}
	)
	while Threads.check(key) do
		coroutine.yield()
	end
	local content = readAll(tempPath)
	if doesFileExist(tempPath) then
		deleteFile(tempPath)
	end
	fileStates[file] = nil
	if not content or #content == 0 then
		logger:error("Can't download " .. file)
		bump()
		return false
	end
	-- Check that file is Lua code (not error page) before replacing old version
	local chunk = load(content, "=" .. file, "t")
	if not chunk or not (isSupportFile(file) or content:find("Parser:new", 1, true)) then
		logger:error("Downloaded file " .. file .. " isn't catalog")
		bump()
		return false
	end
	local path = PARSERS_PATH .. file
	local was_installed = installedFiles[file] ~= nil
	local oldContent = was_installed and readAll(path) or nil
	local oldRecord = data.Installed[file]
	if was_installed and not isSupportFile(file) then
		-- catalogs can be removed in new version of file
		DisableParsersByFile(file)
	end
	writeAll(path, content)
	installedFiles[file] = #content
	data.Installed[file] = {
		Repo = repoUrl,
		Sha = item.Sha,
		Size = #content
	}
	local loaded = Extensions.loadFile(file)
	if not loaded and oldContent then
		-- new version doesn't work, return old one
		logger:error("New version of " .. file .. " can't be loaded, old version is restored")
		writeAll(path, oldContent)
		installedFiles[file] = #oldContent
		data.Installed[file] = oldRecord
		if not isSupportFile(file) then
			DisableParsersByFile(file)
		end
		Extensions.loadFile(file)
		Extensions.save()
		return false, was_installed
	elseif not loaded then
		-- new catalog doesn't work, don't keep it
		logger:error("Catalog " .. file .. " can't be loaded, it is removed")
		if not isSupportFile(file) then
			DisableParsersByFile(file)
		end
		if doesFileExist(path) then
			deleteFile(path)
		end
		installedFiles[file] = nil
		data.Installed[file] = nil
		Extensions.save()
		bump()
		return false, was_installed
	end
	Extensions.save()
	return true, was_installed
end

---@param repoUrl string
---Installs support files of repository if they are not installed or outdated (must be called inside job)
local function installSupportFiles(repoUrl)
	local state = repoStates[repoUrl]
	if not state or not state.Items then
		return
	end
	for i = 1, #state.Items do
		local item = state.Items[i]
		if isSupportFile(item.File) then
			if not installedFiles[item.File] or makeEntry(item, repoUrl).Update then
				installItem(item, repoUrl)
			end
		end
	end
end

---@param repoUrl string
---@return boolean
local function isRepoReady(repoUrl)
	return repoStates[repoUrl] and repoStates[repoUrl].Status == "READY"
end

---@param silent boolean | nil don't show notification if there is no connection
---Downloads lists of all repositories
function Extensions.refresh(silent)
	if not isWifiEnabled() then
		if not silent then
			Notifications.push(Language[Settings.Language].NOTIFICATIONS.NET_PROBLEM)
		end
		return
	end
	for i = 1, #data.Repos do
		local repoUrl = data.Repos[i]
		addJob(
			"Fetch:" .. repoUrl,
			function()
				fetchRepo(repoUrl)
			end
		)
	end
end

---Downloads lists of repositories that weren't downloaded in this session
function Extensions.refreshIfNeeded()
	for i = 1, #data.Repos do
		local state = repoStates[data.Repos[i]]
		if not state or state.Status == nil then
			Extensions.refresh(true)
			return
		end
	end
end

---@param file string
---Installs or updates catalog `file` from repository
---@param batch table | nil `{Remaining, Count, Failed, Text}` of `Extensions.installMany` (one notification for all files)
---@return boolean queued
function Extensions.install(file, batch)
	if fileStates[file] then
		return false
	end
	trail:warn("Install catalog: " .. tostring(file))
	if not batch and not isWifiEnabled() then
		Notifications.push(Language[Settings.Language].NOTIFICATIONS.NET_PROBLEM)
		return false
	end
	local item, repoUrl = findRepoItem(file)
	if not item then
		return false
	end
	fileStates[file] = "QUEUED"
	bump()
	addJob(
		-- key must be "Install:" .. file: queued state of files without such job is cleared
		"Install:" .. file,
		function()
			if not batch then
				installSupportFiles(repoUrl)
				local suc, was_installed = installItem(item, repoUrl)
				local known = data.Known[file]
				local name = known and known.Name or item.Name
				local text = Extensions.getText(suc and (was_installed and "UPDATED" or "INSTALLED") or "INSTALL_FAILED")
				Notifications.push(string.format(text, name))
				return
			end
			-- pcall can be yielded through in Lua 5.3, so download still waits for its task
			local ok, suc = pcall(function()
				installSupportFiles(repoUrl)
				return installItem(item, repoUrl)
			end)
			if not ok then
				logger:error("Install of " .. file .. " failed: " .. tostring(suc))
			end
			if ok and suc then
				batch.Count = batch.Count + 1
			else
				batch.Failed = batch.Failed + 1
			end
			batch.Remaining = batch.Remaining - 1
			if batch.Remaining == 0 then
				local text = string.format(Extensions.getText(batch.Text), batch.Count)
				if batch.Failed > 0 then
					text = text .. "\n" .. string.format(Extensions.getText("FAILED_COUNT"), batch.Failed)
				end
				Notifications.push(text)
			end
		end
	)
	return true
end

---@param files table list of files
---@param text string | nil key of summary text with count (`"INSTALLED_COUNT"` by default)
---@return integer count of queued files
---Installs (or updates) several catalogs, shows one notification when all of them are done
function Extensions.installMany(files, text)
	if #files == 0 then
		return 0
	end
	if not isWifiEnabled() then
		Notifications.push(Language[Settings.Language].NOTIFICATIONS.NET_PROBLEM)
		return 0
	end
	local batch = {Remaining = 0, Count = 0, Failed = 0, Text = text or "INSTALLED_COUNT"}
	for i = 1, #files do
		if Extensions.install(files[i], batch) then
			batch.Remaining = batch.Remaining + 1
		end
	end
	return batch.Remaining
end

---@param files table list of files
---@return integer count of removed catalogs
---Deletes several catalogs, shows one notification
function Extensions.uninstallMany(files)
	local count = 0
	for i = 1, #files do
		if Extensions.uninstall(files[i], true) then
			count = count + 1
		end
	end
	if count > 0 then
		Notifications.push(string.format(Extensions.getText("UNINSTALLED_COUNT"), count))
	end
	return count
end

---@param file string
---@param silent boolean | nil don't show notification
---@return boolean removed
---Deletes catalog `file` and hides its catalogs
function Extensions.uninstall(file, silent)
	if fileStates[file] or isSupportFile(file) then
		return false
	end
	trail:warn("Uninstall catalog: " .. tostring(file))
	local path = PARSERS_PATH .. file
	if doesFileExist(path) then
		deleteFile(path)
	end
	DisableParsersByFile(file)
	installedFiles[file] = nil
	data.Installed[file] = nil
	Extensions.save()
	bump()
	if not silent then
		local known = data.Known[file]
		Notifications.push(string.format(Extensions.getText("UNINSTALLED"), known and known.Name or parseFileName(file)))
	end
	return true
end

---@param silent boolean | nil don't show notification when everything is up to date
---Downloads lists of repositories and updates all installed catalogs that have newer version
function Extensions.updateAll(silent)
	if not isWifiEnabled() then
		Notifications.push(Language[Settings.Language].NOTIFICATIONS.NET_PROBLEM)
		return
	end
	Extensions.refresh()
	addJob(
		"UpdateAll",
		function()
			local count, failed = 0, 0
			local supportRepos = {}
			for i = 1, #data.Repos do
				local repoUrl = data.Repos[i]
				local state = repoStates[repoUrl]
				if isRepoReady(repoUrl) then
					for j = 1, #state.Items do
						local item = state.Items[j]
						-- first repository that has file is used
						local _, ownerRepo = findRepoItem(item.File)
						if ownerRepo == repoUrl and not isSupportFile(item.File) and makeEntry(item, repoUrl).Update and not fileStates[item.File] then
							if not supportRepos[repoUrl] then
								supportRepos[repoUrl] = true
								installSupportFiles(repoUrl)
							end
							if installItem(item, repoUrl) then
								count = count + 1
							else
								failed = failed + 1
							end
						end
					end
				end
			end
			if count > 0 or failed > 0 then
				Notifications.push(string.format(Extensions.getText("UPDATED_COUNT"), count) .. (failed > 0 and ("\n" .. string.format(Extensions.getText("FAILED_COUNT"), failed)) or ""))
			elseif not silent then
				Notifications.push(Extensions.getText("UP_TO_DATE"))
			end
		end
	)
end

---@param link string
---@return boolean success, string | nil reason `"bad"` or `"exists"`
---Adds repository by user link
function Extensions.addRepo(link)
	local repo = parseRepo(link)
	if not repo then
		return false, "bad"
	end
	for i = 1, #data.Repos do
		if data.Repos[i] == repo.Url then
			return false, "exists"
		end
	end
	data.Repos[#data.Repos + 1] = repo.Url
	Extensions.save()
	bump()
	if isWifiEnabled() then
		addJob(
			"Fetch:" .. repo.Url,
			function()
				fetchRepo(repo.Url)
			end
		)
	end
	return true
end

---@param repoUrl string
---Removes repository (installed catalogs from it stay installed)
function Extensions.removeRepo(repoUrl)
	for i = #data.Repos, 1, -1 do
		if data.Repos[i] == repoUrl then
			table.remove(data.Repos, i)
		end
	end
	repoStates[repoUrl] = nil
	local prefix = repoUrl .. "|"
	for key, _ in pairs(data.Remote) do
		if key:find(prefix, 1, true) == 1 then
			data.Remote[key] = nil
		end
	end
	Extensions.save()
	bump()
end

---@param repoUrl string
---@param delta integer
---Moves repository up or down (repositories that are higher are used first if they have same files)
function Extensions.moveRepo(repoUrl, delta)
	for i = 1, #data.Repos do
		if data.Repos[i] == repoUrl then
			local j = i + delta
			if j >= 1 and j <= #data.Repos then
				data.Repos[i], data.Repos[j] = data.Repos[j], data.Repos[i]
				Extensions.save()
				bump()
			end
			return
		end
	end
end

---@return table
---Gives list of repository links
function Extensions.getRepos()
	return data.Repos
end

---@param repoUrl string
---@return table `{Name, Status, Error, Count}`
function Extensions.getRepoInfo(repoUrl)
	local state = repoStates[repoUrl]
	local repo = parseRepo(repoUrl)
	local count = 0
	if state and state.Items then
		for i = 1, #state.Items do
			if not isSupportFile(state.Items[i].File) then
				count = count + 1
			end
		end
	end
	return {
		Name = state and state.Name or (repo and repo.Name) or repoUrl,
		Status = state and state.Status,
		Error = state and state.Error,
		Count = count
	}
end

---@return boolean
---Checks if any repository list is downloading
function Extensions.isLoading()
	for i = 1, #data.Repos do
		local state = repoStates[data.Repos[i]]
		if state and state.Status == "LOADING" then
			return true
		end
	end
	return currentJob ~= nil and currentJob.Key:find("^Fetch:") ~= nil or (jobs[1] ~= nil and jobs[1].Key:find("^Fetch:") ~= nil)
end

---@return boolean
---Checks if manager has jobs (downloads) to do
function Extensions.isBusy()
	return currentJob ~= nil or #jobs > 0
end

---@return string | nil
---Gives error of first repository that failed to load
function Extensions.getError()
	for i = 1, #data.Repos do
		local state = repoStates[data.Repos[i]]
		if state and state.Status == "ERROR" then
			return (state.Name or data.Repos[i]) .. ": " .. (state.Error or "?")
		end
	end
	return nil
end

---@return integer
function Extensions.getVersion()
	return version
end

---@return boolean
---Checks if any catalog file (not support file) is installed
function Extensions.hasInstalled()
	for file, _ in pairs(installedFiles) do
		if not isSupportFile(file) then
			return true
		end
	end
	return false
end

---@return string
function Extensions.getLanguage()
	return data.Language
end

---@param lang string
function Extensions.setLanguage(lang)
	data.Language = lang or "ALL"
	pcall(Extensions.save)
	bump()
end

---@return table
---Gives all entries: catalogs from repositories and installed catalogs (not filtered)
---
---Entry is `{File, Name, Lang, Version, InstalledVersion, NSFW, Repo, Installed, Update, Broken, State}`
function Extensions.getEntries()
	local entries = {}
	local seen = {}
	for i = 1, #data.Repos do
		local repoUrl = data.Repos[i]
		local state = repoStates[repoUrl]
		if state and state.Items then
			for j = 1, #state.Items do
				local item = state.Items[j]
				if not seen[item.File] and not isSupportFile(item.File) then
					seen[item.File] = true
					entries[#entries + 1] = makeEntry(item, repoUrl)
				end
			end
		end
	end
	for file, _ in pairs(installedFiles) do
		if not seen[file] and not isSupportFile(file) then
			local known = data.Known[file]
			local name, lang = parseFileName(file)
			entries[#entries + 1] = {
				File = file,
				Name = known and known.Name or name,
				Lang = known and known.Lang or lang,
				InstalledVersion = known and known.Version,
				NSFW = known and known.NSFW or false,
				Installed = true,
				Update = false,
				Broken = known and known.Broken or false,
				State = fileStates[file]
			}
		end
	end
	return entries
end

---@return integer
---Gives count of installed catalogs that have updates
function Extensions.getUpdatesCount()
	local count = 0
	local entries = Extensions.getEntries()
	for i = 1, #entries do
		if entries[i].Update then
			count = count + 1
		end
	end
	return count
end

---@param key string
---@return string
---Gives text from `EXTENSIONS` section of current language (English if it is missing)
function Extensions.getText(key)
	local section = Language[Settings.Language].EXTENSIONS
	return section and section[key] or Language.English.EXTENSIONS[key] or key
end

---Executes jobs (called every frame)
function Extensions.update()
	if not currentJob then
		currentJob = table.remove(jobs, 1)
		if not currentJob then
			return
		end
		currentJob.Co = coroutine.create(currentJob.F)
	end
	local suc, result = coroutine.resume(currentJob.Co)
	if not suc then
		logger:error("Job " .. currentJob.Key .. " failed: " .. tostring(result))
		scanProgress = nil
	end
	if not suc or coroutine.status(currentJob.Co) == "dead" then
		local finishedJob = currentJob
		jobKeys[finishedJob.Key] = nil
		currentJob = nil
		if suc and result == "AGAIN" then
			-- job was paused to let other jobs go first
			addJob(finishedJob.Key, finishedJob.F)
		end
		for file, fileState in pairs(fileStates) do
			if fileState == "INSTALLING" then
				fileStates[file] = nil
			end
		end
		-- files that are queued for install, but their jobs are gone
		for file, _ in pairs(fileStates) do
			if not jobKeys["Install:" .. file] then
				fileStates[file] = nil
			end
		end
		bump()
	end
end
