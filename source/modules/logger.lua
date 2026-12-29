--[[
    Logger builder
]]

local os = os

---@class LoggerRecord
---@field name string
---@field level LoggerLevel
---@field message string
---@field datetime string

---@class Logger
---@field name string
local Logger = {
    limit = 40,
    ---@type LoggerRecord[]
    records = {},
}
Logger.__index = Logger

---@enum LoggerLevel
Logger.Level = {
    FATAL = 0,
    ERROR = 1,
    WARN = 2,
    INFO = 3,
    DEBUG = 4,
    TRACE = 5,
    ALL = 6
}

Logger.level = Logger.Level.DEBUG

local LOG_ANSI_COLORS = {
    [Logger.Level.FATAL] = "\27[35m",
    [Logger.Level.ERROR] = "\27[31m",
    [Logger.Level.WARN] = "\27[33m",
    [Logger.Level.INFO] = "\27[37m",
    [Logger.Level.DEBUG] = "\27[34m",
    [Logger.Level.TRACE] = "\27[90m"
}

---Creates new logger
---@param name string
---@return Logger
function Logger.new(name)
    return setmetatable({ name = name }, Logger)
end

---Returns all logger records
---
---@return LoggerRecord[]
function Logger.find_all()
    return Logger.records
end

---Sets limit for records store
---
---@param limit integer
function Logger.set_limit(limit)
    Logger.limit = limit
end

---Sets logger level
---
---@param level LoggerLevel
function Logger.set_level(level)
    Logger.level = level
end

--[[
    Log file: warnings, errors and crashes are saved to `ux0:data/noboru/noboru.log`
    so they can be copied from memory card and sent to developer.
    Records of previous sessions are kept, file is limited to `FILE_MAX_BYTES`.
    File is rewritten from memory (no appending in LuaPlayerPlus), at most once per
    `FLUSH_FRAMES` frames, crashes are written at once.
]]

local NORMAL_MAX_BYTES = 96 * 1024
local DETAILED_MAX_BYTES = 256 * 1024
local FILE_MAX_BYTES = NORMAL_MAX_BYTES
local FILE_LEVEL = Logger.Level.WARN
local FLUSH_FRAMES = 60

local LEVEL_NAMES = {
    [Logger.Level.FATAL] = "FATAL",
    [Logger.Level.ERROR] = "ERROR",
    [Logger.Level.WARN] = "WARN",
    [Logger.Level.INFO] = "INFO",
    [Logger.Level.DEBUG] = "DEBUG",
    [Logger.Level.TRACE] = "TRACE"
}

local SESSION_MARK = "===== Started "
local CRASH_MARK = "===== CRASH "

---@class LoggerFileState
local file = {
    ---System functions captured at start (`System` is reduced later by main.lua)
    fs = nil,
    path = nil,
    ---@type string[]
    lines = {},
    bytes = 0,
    dirty = false,
    frames = 0,
    last_key = nil,
    repeats = 0,
    previous_crashed = false
}

---Removes oldest lines, so file is 3/4 of `limit` (many lines at once: removing is slow)
local function trim_file(limit)
    local target = math.floor(limit * 3 / 4)
    local first = 1
    while file.bytes > target and first < #file.lines do
        file.bytes = file.bytes - #file.lines[first] - 1
        first = first + 1
    end
    if first > 1 then
        -- no table.move: the Vita runs Lua 5.2
        local count = #file.lines
        for i = first, count do
            file.lines[i - first + 1] = file.lines[i]
        end
        for i = count, count - first + 2, -1 do
            file.lines[i] = nil
        end
    end
end

local function add_file_line(line)
    file.lines[#file.lines + 1] = line
    file.bytes = file.bytes + #line + 1
    -- file is cut to its size when it is written (settings, that say what size is, are loaded after log is read),
    -- here only memory is kept from growing too much
    if file.bytes > DETAILED_MAX_BYTES then
        trim_file(DETAILED_MAX_BYTES)
    end
    file.dirty = true
end

---Detailed log: info records (every request, picture, reader step) are written to file too, file can be bigger
---
---@param on boolean
function Logger.set_detailed(on)
    FILE_LEVEL = on and Logger.Level.INFO or Logger.Level.WARN
    FILE_MAX_BYTES = on and DETAILED_MAX_BYTES or NORMAL_MAX_BYTES
    -- writing bigger file takes longer, so it is written less often
    FLUSH_FRAMES = on and 180 or 60
end

---@return boolean
function Logger.is_detailed()
    return FILE_LEVEL >= Logger.Level.INFO
end

local function close_repeats()
    if file.repeats > 0 then
        add_file_line(("    (same message repeated %s more times)"):format(file.repeats))
        file.repeats = 0
    end
end

---Writes log file now if something changed
---
---@param force boolean | nil if false writes at most once per `FLUSH_FRAMES` calls
function Logger.flush(force)
    if not file.fs then
        return
    end
    file.frames = file.frames + 1
    if not file.dirty or (not force and file.frames < FLUSH_FRAMES) then
        return
    end
    file.frames = 0
    file.dirty = false
    if force then
        close_repeats()
        file.last_key = nil
    elseif file.bytes > FILE_MAX_BYTES then
        -- forced writes (start, crash) keep everything: size from settings may not be known yet
        trim_file(FILE_MAX_BYTES)
    end
    local text = table.concat(file.lines, "\n") .. "\n"
    pcall(function()
        local fh = file.fs.openFile(file.path, FCREATE)
        file.fs.writeFile(fh, text, #text)
        file.fs.closeFile(fh)
    end)
end

---Starts writing warnings and errors to log file
---
---@param path string
---@param fs table `System` functions: openFile, readFile, writeFile, closeFile, sizeFile, doesFileExist
---@param header string | nil text added to session start line (app version)
function Logger.start_file(path, fs, header)
    file.path = path
    file.fs = fs
    file.lines = {}
    file.bytes = 0
    pcall(function()
        if fs.doesFileExist(path) then
            local fh = fs.openFile(path, FREAD)
            local size = fs.sizeFile(fh)
            local text = size > 0 and fs.readFile(fh, size) or ""
            fs.closeFile(fh)
            local crashed = false
            for line in text:gmatch("([^\n]*)\n?") do
                if line ~= "" then
                    add_file_line(line)
                    if line:find(SESSION_MARK, 1, true) == 1 then
                        crashed = false
                    elseif line:find(CRASH_MARK, 1, true) == 1 then
                        crashed = true
                    end
                end
            end
            file.previous_crashed = crashed
        end
    end)
    add_file_line("")
    add_file_line(SESSION_MARK .. os.date("%Y-%m-%d %H:%M:%S") .. (header and (" " .. header) or "") .. " =====")
    Logger.flush(true)
end

---Sets text added to session start line (called when app version is known)
---
---@param header string
function Logger.set_file_header(header)
    for i = #file.lines, 1, -1 do
        if file.lines[i]:find(SESSION_MARK, 1, true) == 1 then
            file.bytes = file.bytes - #file.lines[i]
            file.lines[i] = SESSION_MARK .. os.date("%Y-%m-%d %H:%M:%S") .. " " .. header .. " ====="
            file.bytes = file.bytes + #file.lines[i]
            file.dirty = true
            return
        end
    end
end

---Checks if app closed because of error last time
---
---@return boolean
function Logger.previous_session_crashed()
    return file.previous_crashed
end

---Writes crash `message` (with traceback) and latest records of all levels to log file at once
---
---@param message any
function Logger.crash(message)
    if not file.fs then
        return
    end
    close_repeats()
    file.last_key = nil
    add_file_line(CRASH_MARK .. os.date("%Y-%m-%d %H:%M:%S") .. " =====")
    for line in (tostring(message) .. "\n"):gmatch("([^\n]*)\n") do
        add_file_line(line)
    end
    add_file_line("Latest records before crash (oldest first):")
    for i = #Logger.records, 1, -1 do
        local record = Logger.records[i]
        add_file_line(("  %s [%s] [%s] %s"):format(record.datetime, LEVEL_NAMES[record.level] or record.level, record.name, tostring(record.message)))
    end
    add_file_line("===== END OF CRASH =====")
    Logger.flush(true)
end

---@param name string
---@param level LoggerLevel
---@param message string
local function write_file_record(name, level, message)
    if not file.fs or level > FILE_LEVEL then
        return
    end
    local key = name .. "\0" .. level .. "\0" .. message
    if key == file.last_key then
        -- same error every frame shouldn't fill whole file
        file.repeats = file.repeats + 1
        return
    end
    close_repeats()
    file.last_key = key
    local first = true
    for line in (message .. "\n"):gmatch("([^\n]*)\n") do
        if first then
            add_file_line(("%s [%s] [%s] %s"):format(os.date("%H:%M:%S"), LEVEL_NAMES[level] or level, name, line))
            first = false
        else
            add_file_line("    " .. line)
        end
    end
    if level <= Logger.Level.ERROR then
        file.frames = FLUSH_FRAMES
    end
end

local function to_iterator(_table)
    local i = 1
    return function()
        local value = _table[i]
        i = i + 1
        return value
    end
end

local function format_pattern(pattern, ...)
    local vararg_iterator = to_iterator({ ... })
    return (pattern:gsub("{}", function()
        local value = vararg_iterator()
        if type(value) == "table" then
            return encode_json(value)
        end
        return tostring(value)
    end))
end

---@param _logger Logger
---@param level LoggerLevel
---@param message any
---@overload fun(_logger: Logger, level: LoggerLevel, message: string, ...: any)
local function insert(_logger, level, message, ...)
    if level > Logger.level then
        return
    end

    if type(message) == "string" and select("#", ...) > 0 then
        local is_success, formatted_message = pcall(format_pattern, message, ...)
        if is_success then
            message = formatted_message
        end
    elseif type(message) ~= "string" then
        message = encode_json(message)
    end

    local clock = os.clock()
    local milliseconds = math.ceil((clock - math.ceil(clock)) * 1000) % 1000

    table.insert(Logger.records, 1, {
        name = _logger.name,
        level = level,
        message = message,
        datetime = os.date("%x %X") .. "." .. string.format("%03i", milliseconds)
    })

    for i = #Logger.records, Logger.limit + 1, -1 do
        Logger.records[i] = nil
    end

    pcall(write_file_record, _logger.name, level, tostring(message))

    if love ~= nil then
        local ansi = LOG_ANSI_COLORS[level] or ""
        print(ansi .. ("[%s] [%s] [%s] %s"):format(os.date("%x %X"), level, _logger.name, message) .. "\27[0m")
    end
end

---Creates fatal record
---
---@param message any
function Logger:fatal(message, ...)
    insert(self, Logger.Level.FATAL, message, ...)
end

---Creates error record
---
---@param message any
function Logger:error(message, ...)
    insert(self, Logger.Level.ERROR, message, ...)
end

---Creates warn record
---
---@param message any
function Logger:warn(message, ...)
    insert(self, Logger.Level.WARN, message, ...)
end

---Creates info record
---
---@param message any
function Logger:info(message, ...)
    insert(self, Logger.Level.INFO, message, ...)
end

---Creates debug record
---
---@param message any
function Logger:debug(message, ...)
    insert(self, Logger.Level.DEBUG, message, ...)
end

---Creates trace record
---
---@param message any
function Logger:trace(message, ...)
    insert(self, Logger.Level.TRACE, message, ...)
end

return Logger
