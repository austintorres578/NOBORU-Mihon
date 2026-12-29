---Covers of catalog manga (not in library) saved on memory card, so they don't download again.
---
---Every cover counts how many times it was shown (`count`) and when it was last shown (`seq`,
---a number that grows with every cover shown). When covers take more than the size set in
---Settings (`CoverCacheSize` MB, 0 = off), the ones shown the fewest times are deleted first;
---between covers shown as often, the one shown longest ago goes first. Covers shown last
---(the ones a grid may have on screen) are never deleted.
---
---Files: `ux0:data/noboru/covers/<hash>.image` and `index.txt` (lines "name count seq").
CoverCache = {}

-- taken now: main.lua removes them from System (and RemoveDirectory) after all modules load
local doesFileExist = System.doesFileExist
local doesDirExist = System.doesDirExist
local createDirectory = System.createDirectory
local listDirectory = System.listDirectory
local deleteFile = System.deleteFile
local openFile = System.openFile
local readFile = System.readFile
local writeFile = System.writeFile
local sizeFile = System.sizeFile
local closeFile = System.closeFile
local removeDirectory = RemoveDirectory

local DIR = "ux0:data/noboru/covers"
local INDEX = DIR .. "/index.txt"

---Covers shown last that are never deleted (a grid keeps 20 loaded)
local PROTECT = 24

---After a trim covers take at most this part of the cap, so trimming isn't done for every cover
local TRIM_TO = 0.95

---Updates (frames) to wait before saving changed counts
local SAVE_DELAY = 300

CoverCache.SIZES = {0, 15, 30, 60}

---@type table<string, {size: integer, count: integer, seq: integer}>|nil
local entries = nil
local total = 0
local lastSeq = 0
local dirty = false
local framesDirty = 0

local function capBytes()
	local mb = Settings and Settings.CoverCacheSize
	if type(mb) ~= "number" then
		mb = 30
	end
	return mb * 1024 * 1024
end

function CoverCache.enabled()
	return capBytes() > 0
end

---@return string|nil
local function linkOf(imageLink)
	if type(imageLink) == "table" then
		imageLink = imageLink.Link
	end
	if type(imageLink) == "string" and imageLink:find("%S") then
		return imageLink
	end
	return nil
end

---File name for a cover link: two polynomial hashes (mod primes below 2^32) + length.
---Only + * % (the Vita's Lua 5.2 has no bitwise operators); numbers stay below 2^41,
---exact in doubles.
local function nameOf(link)
	local a, b = 0, 0
	for i = 1, #link do
		local c = string.byte(link, i)
		a = (a * 131 + c) % 4294967291
		b = (b * 257 + c) % 4294967279
	end
	return string.format("%08x%08x%x.image", a, b, #link % 4096)
end

local function fileSize(path)
	if not doesFileExist(path) then
		return nil
	end
	local fh = openFile(path, FREAD)
	local size = sizeFile(fh)
	closeFile(fh)
	return size
end

---Reads index and the folder once: files are the truth, index only adds counts
local function load()
	if entries then
		return
	end
	entries, total, lastSeq = {}, 0, 0
	if not doesDirExist(DIR) then
		createDirectory(DIR)
		return
	end
	local counts = {}
	if doesFileExist(INDEX) then
		local fh = openFile(INDEX, FREAD)
		local text = readFile(fh, sizeFile(fh)) or ""
		closeFile(fh)
		for name, count, seq in text:gmatch("(%S+) (%d+) (%d+)") do
			counts[name] = {tonumber(count), tonumber(seq)}
		end
	end
	for _, f in ipairs(listDirectory(DIR) or {}) do
		if not f.directory and f.name:find("%.image$") then
			local c = counts[f.name] or {0, 0}
			entries[f.name] = {size = f.size or 0, count = c[1], seq = c[2]}
			total = total + (f.size or 0)
			if c[2] > lastSeq then
				lastSeq = c[2]
			end
		end
	end
end

local function touch(entry)
	lastSeq = lastSeq + 1
	entry.count = entry.count + 1
	entry.seq = lastSeq
	dirty = true
end

---Deletes covers shown the fewest times until covers fit in the cap
function CoverCache.trim()
	load()
	local cap = capBytes()
	if total <= cap then
		return
	end
	local list = {}
	for name, e in pairs(entries) do
		if e.seq <= lastSeq - PROTECT then
			list[#list + 1] = name
		end
	end
	table.sort(
		list,
		function(a, b)
			local ea, eb = entries[a], entries[b]
			if ea.count ~= eb.count then
				return ea.count < eb.count
			end
			if ea.seq ~= eb.seq then
				return ea.seq < eb.seq
			end
			return a < b
		end
	)
	local goal = cap * TRIM_TO
	for _, name in ipairs(list) do
		if total <= goal then
			break
		end
		deleteFile(DIR .. "/" .. name)
		total = total - entries[name].size
		entries[name] = nil
		dirty = true
	end
end

---@return string|nil path where cover of `imageLink` is (or will be) saved, nil when cache is off
function CoverCache.path(imageLink)
	local link = linkOf(imageLink)
	if not link or not CoverCache.enabled() then
		return nil
	end
	load()
	return DIR .. "/" .. nameOf(link)
end

---@return boolean true when cover is saved; counts it as shown
function CoverCache.use(imageLink)
	local path = CoverCache.path(imageLink)
	if not path then
		return false
	end
	local entry = entries[nameOf(linkOf(imageLink))]
	if entry and doesFileExist(path) then
		touch(entry)
		return true
	end
	if entry then
		total = total - entry.size
		entries[nameOf(linkOf(imageLink))] = nil
		dirty = true
	end
	return false
end

---Call after a cover from `CoverCache.path(imageLink)` loaded fine (downloaded or saved before).
---A new cover counts as shown once; a saved one was counted by `CoverCache.use`, only its size
---is updated (it may have been downloaded again because the saved file was broken).
function CoverCache.added(imageLink)
	local path = CoverCache.path(imageLink)
	if not path then
		return
	end
	local size = fileSize(path)
	if not size then
		return
	end
	local name = nameOf(linkOf(imageLink))
	local entry = entries[name]
	if entry then
		total = total - entry.size
		entry.size = size
	else
		entry = {size = size, count = 0, seq = 0}
		entries[name] = entry
		touch(entry)
	end
	total = total + size
	CoverCache.trim()
end

function CoverCache.save()
	if not entries or not dirty then
		return
	end
	local lines = {}
	for name, e in pairs(entries) do
		lines[#lines + 1] = name .. " " .. e.count .. " " .. e.seq
	end
	local text = table.concat(lines, "\n")
	if doesFileExist(INDEX) then
		deleteFile(INDEX)
	end
	if not doesDirExist(DIR) then
		createDirectory(DIR)
	end
	local fh = openFile(INDEX, FCREATE)
	writeFile(fh, text, #text)
	closeFile(fh)
	dirty = false
	framesDirty = 0
end

---Call every update: saves changed counts a few seconds after the last change
function CoverCache.update()
	if dirty then
		framesDirty = framesDirty + 1
		if framesDirty >= SAVE_DELAY then
			CoverCache.save()
		end
	end
end

---Deletes all saved covers
function CoverCache.clear()
	if doesDirExist(DIR) then
		removeDirectory(DIR)
	end
	createDirectory(DIR)
	entries, total, lastSeq, dirty, framesDirty = {}, 0, 0, false, 0
end

---@return integer bytes used by saved covers
function CoverCache.size()
	load()
	return total
end

---@return string folder of saved covers
function CoverCache.folder()
	return DIR
end
