local yOffset = 544
local yFinal = 0
local str
Changes = {}

local easingFunction = EaseInOutCubic
local animationTimer = Timer.new()

local is_active = false
local is_app_updating = false

---Text area of window
local TEXT_WIDTH = 820
local MAX_WINDOW_HEIGHT = 524

---@param text string
---@param maxWidth number
---@return string[]
---Splits `text` to lines that fit `maxWidth` (by words, so UTF-8 text isn't cut)
local function wrapLines(text, maxWidth)
	local lines = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		line = line:gsub("\r", "")
		if Font.getTextWidth(FONT20, line) <= maxWidth then
			lines[#lines + 1] = line
		else
			local current = ""
			for word in line:gmatch("%S+") do
				local candidate = current == "" and word or (current .. " " .. word)
				if current ~= "" and Font.getTextWidth(FONT20, candidate) > maxWidth then
					lines[#lines + 1] = current
					current = word
				else
					current = candidate
				end
			end
			lines[#lines + 1] = current
		end
	end
	return lines
end

---@param text string
---@param footer string
---@return string
---Wraps long lines of update description and cuts it, so window fits screen
local function fitText(text, footer)
	local lines = wrapLines(text, TEXT_WIDTH)
	local result = table.concat(lines, "\n") .. footer
	local cut = false
	while #lines > 3 and Font.getTextHeight(FONT20, result) + 20 > MAX_WINDOW_HEIGHT do
		lines[#lines] = nil
		cut = true
		result = table.concat(lines, "\n") .. "\n..." .. footer
	end
	if cut then
		-- remove empty lines before "..."
		while #lines > 3 and lines[#lines]:find("^%s*$") do
			lines[#lines] = nil
		end
		result = table.concat(lines, "\n") .. "\n..." .. footer
	end
	return result
end

function Changes.load(string)
	str = fitText(string, "\n\n" .. Language[Settings.Language].MESSAGE.PRESS_TO_UPDATE)
	is_active = true
	yFinal = (544 - (Font.getTextHeight(FONT20, str) + 20)) / 2
	Timer.reset(animationTimer)
end

function Changes.close(pad)
	if not is_app_updating then
		if Controls.check(pad, SCE_CTRL_REAL_CIRCLE) then
			if math.ceil(yOffset - yFinal) < 10 then
				is_active = false
				Timer.reset(animationTimer)
				return SCE_CTRL_REAL_CIRCLE
			end
		elseif Controls.check(pad, SCE_CTRL_REAL_CROSS) then
			Settings.updateApp()
			is_app_updating = true
		end
	end
end

function Changes.update()
	local time = Timer.getTime(animationTimer)
	if is_active then
		time = math.max(1 - time / 800, 0)
	else
		time = math.min(time / 800, 1)
	end
	yOffset = yFinal + 544 * easingFunction(time)
	if is_app_updating and not Settings.isAppUpdating() then
		is_app_updating = false
		is_active = false
	end
end

function Changes.draw()
	if str and yOffset < 544 then
		Graphics.fillRect(60, 900, yOffset, yOffset + Font.getTextHeight(FONT20, str) + 20, Color.new(0, 0, 0, 220))
		local s = str
		if is_app_updating then
			s = (str:match("(.+)\n(.-)\n(.-)$") .. "\n" .. "(" .. BytesToStr(Network.getDownloadedBytes()) .. "/" .. SettingsFunctions.GetLastVpkSize() .. ") " .. Language[Settings.Language].SETTINGS.PleaseWait)
		end
		Font.print(FONT20, 80, yOffset + 10, s, COLOR_WHITE)
	end
end

function Changes.isActive()
	return is_active
end
