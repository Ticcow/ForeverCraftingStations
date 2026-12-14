-- Test helpers: load addon modules the way the WoW client does, with
-- (addonName, ns) as the chunk's varargs.
local helpers = {}

helpers.ADDON_NAME = "ForeverCraftingStations"

-- Load one module file into the given namespace table (a fresh one if nil).
function helpers.load(file, ns)
	ns = ns or {}
	local chunk = assert(loadfile(file))
	chunk(helpers.ADDON_NAME, ns)
	return ns
end

-- Load several modules, in order, into one shared namespace.
function helpers.loadAll(files)
	local ns = {}
	for _, file in ipairs(files) do
		helpers.load(file, ns)
	end
	return ns
end

-- A controllable clock for modules that take a time source.
function helpers.clock(start)
	local now = start or 1000
	return {
		now = function()
			return now
		end,
		advance = function(seconds)
			now = now + seconds
		end,
	}
end

-- Files listed in the TOC, skipping comments, directives and libraries.
function helpers.tocFiles()
	local files = {}
	for line in io.lines(helpers.ADDON_NAME .. ".toc") do
		line = line:gsub("\r$", "")
		if line ~= "" and not line:find("^#") and not line:find("^Libs\\") then
			table.insert(files, line)
		end
	end
	return files
end

return helpers
