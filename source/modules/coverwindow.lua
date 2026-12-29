---Which covers of a manga grid (catalog, library, history) are loaded, and in what order.
---
---The grid has 4 covers in a row. The 3 rows from the top of the screen (12 covers) are what
---can be seen, so they are loaded first. Then the row below the screen is loaded early, so
---covers are already there when the list is scrolled down, and then the row above it.
---Covers are loaded one at a time (one download queue), so order matters.
CoverWindow = {}

local ROW = 4
local SCREEN = 12

---Most covers kept loaded: the ones on screen, the row below and the row above
CoverWindow.KEEP = SCREEN + 2 * ROW

---@param start integer index of first cover of the top row on screen
---@param total integer covers in list
---@return integer first, integer last indexes of covers that may stay loaded
function CoverWindow.range(start, total)
	return math.max(1, start - ROW), math.min(total, start + SCREEN + ROW - 1)
end

local lastStart, lastTotal, lastList

---@param start integer index of first cover of the top row on screen
---@param total integer covers in list
---@return table indexes of covers to load, in order: screen, row below, row above
---(same table is given again while `start` and `total` stay the same: it is asked every frame)
function CoverWindow.order(start, total)
	if start == lastStart and total == lastTotal then
		return lastList
	end
	local list = {}
	for i = start, math.min(total, start + SCREEN + ROW - 1) do
		list[#list + 1] = i
	end
	for i = math.max(1, start - ROW), math.min(total, start - 1) do
		list[#list + 1] = i
	end
	lastStart, lastTotal, lastList = start, total, list
	return list
end
