--!strict
-- Loads expanded folder, compound extension, exact filename, and light-theme Material icon sheets.

local function loadSheet(name: string, file: string)
	if tern.fs.exists(file) then
		local ok, css = pcall(tern.fs.read, file, 512 * 1024)
		if ok and type(css) == "string" and #css > 0 then
			tern.css(name, css)
		end
	end
end

loadSheet("folders-open", "icons-folders-open.css")
loadSheet("extra", "icons-extra.css")
loadSheet("light", "icons-light.css")
