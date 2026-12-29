--[[
RotText draws text turned by an angle (Font.print can't rotate).
Text is built once into a picture from glyphs baked from FONT16 (rotfont.lua, ASCII only)
with Graphics.createImage + Graphics.drawPixel, and drawn with Graphics.drawImageExtended.
Text with other characters isn't supported: RotText.draw gives false, so caller prints it as usual.
]]
RotText = {}

local logger = create_logger("rottext")

local FontData = require("rotfont")
local GLYPHS = FontData.Glyphs
local HEIGHT = FontData.Height
local MARGIN = 2
---Pictures not drawn for this many updates are freed
local KEEP_UPDATES = 120
local MAX_CACHED = 24

local cache = {}
local cachedCount = 0
local tick = 0
local broken = false

---@param text string
---@return table | nil
---Gives `{W, H, A}` (A[y * W + x + 1] = alpha 0-255) of `text`, or nil if it has characters without glyph
function RotText.compose(text)
	text = tostring(text)
	local n = #text
	local pen, width = MARGIN, 0
	local placed = {}
	for i = 1, n do
		local glyph = GLYPHS[string.byte(text, i)]
		if not glyph then
			return nil
		end
		if glyph.W > 0 then
			local x0 = math.floor(pen + glyph.X + 0.5)
			placed[#placed + 1] = {glyph, x0}
			width = math.max(width, x0 + glyph.W)
		end
		pen = pen + glyph.Adv
	end
	width = math.max(width, math.ceil(pen)) + MARGIN
	local height = HEIGHT + MARGIN * 2
	local alpha = {}
	for _, item in ipairs(placed) do
		local glyph, x0 = item[1], item[2]
		local data, w = glyph.A, glyph.W
		for gy = 0, HEIGHT - 1 do
			local row = (gy + MARGIN) * width + x0 + 1
			for gx = 0, w - 1 do
				local level = tonumber(string.char(string.byte(data, gy * w + gx + 1)), 16)
				if level > 0 then
					local index = row + gx
					local value = level * 17
					if (alpha[index] or 0) < value then
						alpha[index] = value
					end
				end
			end
		end
	end
	return {W = width, H = height, A = alpha}
end

---@param text string
---@return table | nil
local function build(text)
	local composed = RotText.compose(text)
	if not composed then
		return nil
	end
	local image = Graphics.createImage(composed.W, composed.H, 0)
	if not image then
		return nil
	end
	local width = composed.W
	for index, value in pairs(composed.A) do
		local i = index - 1
		Graphics.drawPixel(i % width, math.floor(i / width), Color.new(255, 255, 255, value), image)
	end
	Graphics.setImageFilters(image, FILTER_LINEAR, FILTER_LINEAR)
	return {Image = image, W = composed.W, H = composed.H, Used = tick}
end

---@param text string
---@param x number
---@param y number
---@param rad number
---@param color number
---@return boolean
---Draws `text` centred on `x`, `y` turned by `rad`, gives `false` if it can't (then print text as usual)
function RotText.draw(text, x, y, rad, color)
	if broken or not Graphics.createImage then
		return false
	end
	text = tostring(text)
	local entry = cache[text]
	if entry == nil then
		if cachedCount >= MAX_CACHED then
			return false
		end
		local ok, result = pcall(build, text)
		if not ok then
			broken = true
			logger:error("Can't build rotated text, printing it as usual: " .. tostring(result))
			return false
		end
		entry = result or false
		cache[text] = entry
		if entry then
			cachedCount = cachedCount + 1
		end
	end
	if not entry then
		return false
	end
	entry.Used = tick
	Graphics.drawImageExtended(x, y, entry.Image, 0, 0, entry.W, entry.H, rad, 1, 1, color)
	return true
end

---Frees pictures of text that wasn't drawn for a while; call outside drawing (GPU may still use pictures drawn this frame)
function RotText.update()
	tick = tick + 1
	for text, entry in pairs(cache) do
		if not entry then
			cache[text] = nil
		elseif tick - entry.Used > KEEP_UPDATES then
			Graphics.freeImage(entry.Image)
			cache[text] = nil
			cachedCount = cachedCount - 1
		end
	end
end

---Frees all pictures (call outside drawing)
function RotText.clear()
	for text, entry in pairs(cache) do
		if entry then
			Graphics.freeImage(entry.Image)
		end
		cache[text] = nil
	end
	cachedCount = 0
end
