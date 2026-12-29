package.path = "app0:?.lua;app0:libs/?.lua;app0:modules/?.lua"

local Logger = require("logger")
local logger = Logger.new("index")

if not System.doesDirExist("ux0:data/noboru") then
	System.createDirectory("ux0:data/noboru")
end

-- Warnings, errors and crashes are saved to this file (main.lua removes most of System later, so functions are given now)
Logger.start_file(
	"ux0:data/noboru/noboru.log",
	{
		openFile = System.openFile,
		readFile = System.readFile,
		writeFile = System.writeFile,
		closeFile = System.closeFile,
		sizeFile = System.sizeFile,
		doesFileExist = System.doesFileExist
	}
)

local doesDirExist = System.doesDirExist
local listDirectory = System.listDirectory
local deleteFile = System.deleteFile
local deleteDirectory = System.deleteDirectory

DRAW_PHASE = false

local oldInit = Graphics.initBlend
local oldTerm = Graphics.termBlend

function Graphics.initBlend()
	DRAW_PHASE = true
	oldInit()
end

function Graphics.termBlend()
	DRAW_PHASE = false
	oldTerm()
end

---@param path string
---DFS directory removing
local function removeDirectory(path)
	if doesDirExist(path) then
		local dir = listDirectory(path) or {}
		for i = 1, #dir do
			local f = dir[i]
			if f.directory then
				removeDirectory(path .. "/" .. f.name)
			else
				deleteFile(path .. "/" .. f.name)
				logger:info("Delete " .. path .. "/" .. f.name)
			end
		end
		deleteDirectory(path)
		logger:info("Delete " .. path)
	end
end

RemoveDirectory = removeDirectory

if System.checkApp("NOBORUPDT") then
	System.removeApp("NOBORUPDT")
	removeDirectory("ux0:data/noboru/NOBORU")
end

System.removeApp = nil
System.checkApp = nil

local suc, err = xpcall(dofile, debug.traceback, "app0:main.lua")
if not suc then
	pcall(Logger.crash, err)
	if DRAW_PHASE then
		oldTerm()
	end
	error(err)
end
