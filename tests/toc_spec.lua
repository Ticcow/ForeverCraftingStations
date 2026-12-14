local helpers = require("helpers")

describe("TOC", function()
	it("targets the Forever client", function()
		local toc = io.open(helpers.ADDON_NAME .. ".toc"):read("*a")
		assert.truthy(toc:find("## Interface: 16001", 1, true))
	end)

	it("lists only files that exist and compile", function()
		local files = helpers.tocFiles()
		assert.is_true(#files > 0)
		for _, file in ipairs(files) do
			local chunk, err = loadfile(file)
			assert(chunk, err)
		end
	end)
end)
