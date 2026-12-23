--!strict
-- Chat Emphasis plugin for Tern (v1.0.0)
-- Styles Markdown emphasis elements inside agent/ACP chat transcripts
-- (.sf-chat-reader .sf-md .md, .tn-pane.agent .sf-md .md) without touching
-- file previews, terminal PTYs, or fenced code block syntax highlighting.
-- Switch presets anytime via Command Palette: "Chat Emphasis: Choose preset…"

type Palette = {
	id: string,
	label: string,
	detail: string,
	h1: string,
	h2: string,
	h3: string,
	strong: string,
	em: string,
	code: string,
	quote: string,
	link: string,
	th: string,
	bullet: string,
}

local PRESETS: { Palette } = {
	{
		id = "ember",
		label = "Ember Editorial",
		detail = "Warm Claude/Tern ember harmony — ivory bold, mint code (default)",
		h1 = "#f0a47c",
		h2 = "#e5c07b",
		h3 = "#d6deeb",
		strong = "#ffd7a8",
		em = "#b9c0cc",
		code = "#8fd3c8",
		quote = "#e07a5f",
		link = "#7ab8ff",
		th = "#e5c07b",
		bullet = "#e07a5f",
	},
	{
		id = "omp-dark",
		label = "OMP Dark",
		detail = "Official oh-my-pi dark.json palette — gold headings, lavender code",
		h1 = "#febc38",
		h2 = "#e1dc8d",
		h3 = "#98dbff",
		strong = "#f5f7fa",
		em = "#c9d1dc",
		code = "#e0b7ff",
		quote = "#b281d6",
		link = "#67d4e8",
		th = "#febc38",
		bullet = "#febc38",
	},
	{
		id = "catppuccin",
		label = "Catppuccin Mocha",
		detail = "Top-contrast pastel favorite (min 6.6:1 on #282c34)",
		h1 = "#cba6f7",
		h2 = "#fab387",
		h3 = "#89b4fa",
		strong = "#f9e2af",
		em = "#f2cdcd",
		code = "#a6e3a1",
		quote = "#89dceb",
		link = "#89b4fa",
		th = "#f9e2af",
		bullet = "#fab387",
	},
	{
		id = "tokyo-night",
		label = "Tokyo Night",
		detail = "Cool blue-violet prose with warm peach bold for fast scanning",
		h1 = "#bb9af7",
		h2 = "#7aa2f7",
		h3 = "#7dcfff",
		strong = "#ff9e64",
		em = "#c0caf5",
		code = "#73daca",
		quote = "#7aa2f7",
		link = "#7dcfff",
		th = "#e0af68",
		bullet = "#7aa2f7",
	},
	{
		id = "one-dark",
		label = "One Dark Classic",
		detail = "Native match to Tern's #282c34 slate background",
		h1 = "#e06c75",
		h2 = "#e5c07b",
		h3 = "#61afef",
		strong = "#f5f7fa",
		em = "#c678dd",
		code = "#98c379",
		quote = "#56b6c2",
		link = "#61afef",
		th = "#e5c07b",
		bullet = "#e06c75",
	},
	{
		id = "linear-mono",
		label = "Linear Mono + Amber",
		detail = "Restrained monochrome hierarchy with amber quote & link accents",
		h1 = "#f3f4f6",
		h2 = "#e5e7eb",
		h3 = "#d1d5db",
		strong = "#ffffff",
		em = "#a1a1aa",
		code = "#93c5fd",
		quote = "#f59e0b",
		link = "#fbbf24",
		th = "#e5e7eb",
		bullet = "#f59e0b",
	},
	{
		id = "gruvbox",
		label = "Gruvbox Warm",
		detail = "Warm retro palette suited for long research/reading replies",
		h1 = "#fb4934",
		h2 = "#fabd2f",
		h3 = "#83a598",
		strong = "#fe8019",
		em = "#d3869b",
		code = "#b8bb26",
		quote = "#fabd2f",
		link = "#83a598",
		th = "#fabd2f",
		bullet = "#fe8019",
	},
	{
		id = "dracula",
		label = "Dracula",
		detail = "High-contrast purple, pink, orange, green & cyan accents",
		h1 = "#bd93f9",
		h2 = "#ff79c6",
		h3 = "#8be9fd",
		strong = "#ffb86c",
		em = "#f1fa8c",
		code = "#50fa7b",
		quote = "#bd93f9",
		link = "#8be9fd",
		th = "#ff79c6",
		bullet = "#ff79c6",
	},
}

local PRESET_BY_ID: { [string]: Palette } = {}
for _, p in PRESETS do
	PRESET_BY_ID[p.id] = p
end

local function kvGet(key: string): any
	local ok, val = pcall(tern.kv.get, key)
	if ok then
		return val
	end
	return nil
end

local function kvSet(key: string, val: any)
	pcall(tern.kv.set, key, val)
end

local rawPreset = kvGet("preset")
local activePresetId: string = if type(rawPreset) == "string" and (rawPreset == "off" or PRESET_BY_ID[rawPreset] ~= nil)
	then rawPreset
	else "ember"

local rawWeight = kvGet("bold_weight")
local boldWeight: number = if rawWeight == 600 then 600 else 700

local rawCodePill = kvGet("code_pill")
local codePill: boolean = (rawCodePill ~= false)

local function buildCss(p: Palette): string
	local codePillCss = if codePill
		then "\tbackground: light-dark(color-mix(in srgb, var(--accent) 8%, transparent), color-mix(in srgb, "
			.. p.code
			.. " 12%, transparent)) !important;\n"
			.. "\tborder: 1px solid light-dark(var(--l2), color-mix(in srgb, "
			.. p.code
			.. " 26%, transparent)) !important;\n"
			.. "\tborder-radius: 4px !important;\n"
			.. "\tpadding: 0 4px !important;\n"
		else "\tbackground: transparent !important;\n\tborder: 0 !important;\n\tpadding: 0 !important;\n"

	local scope = ":is(.sf-chat-reader, .sf-chat-spine, .sf-chat-console, .tn-pane.agent) .sf-md"
	return scope
		.. " {\n"
		.. "\t--omp-mdHeading: light-dark(currentColor, " .. p.h1 .. ");\n"
		.. "\t--omp-mdCode: light-dark(currentColor, " .. p.code .. ");\n"
		.. "\t--omp-mdListBullet: light-dark(currentColor, " .. p.bullet .. ");\n"
		.. "\t--omp-mdQuote: light-dark(var(--t2), color-mix(in srgb, var(--t1) 86%, " .. p.quote .. "));\n"
		.. "\t--omp-mdQuoteBorder: light-dark(var(--l3), " .. p.quote .. ");\n"
		.. "\t--omp-mdLink: light-dark(var(--accent), " .. p.link .. ");\n"
		.. "}\n\n"
		.. scope .. " .md h1 {\n"
		.. "\tcolor: light-dark(currentColor, " .. p.h1 .. ") !important;\n"
		.. "\tfont-weight: 700 !important;\n"
		.. "\tmargin-top: 0.9em;\n"
		.. "\tmargin-bottom: 0.35em;\n"
		.. "}\n\n"
		.. scope .. " .md h2 {\n"
		.. "\tcolor: light-dark(currentColor, " .. p.h2 .. ") !important;\n"
		.. "\tfont-weight: 700 !important;\n"
		.. "\tmargin-top: 0.85em;\n"
		.. "\tmargin-bottom: 0.3em;\n"
		.. "\tpadding-bottom: 3px;\n"
		.. "\tborder-bottom: 1px solid light-dark(var(--l1), color-mix(in srgb, " .. p.h2 .. " 22%, transparent));\n"
		.. "}\n\n"
		.. scope .. " .md :is(h3, h4, h4.h5, h4.h6) {\n"
		.. "\tcolor: light-dark(currentColor, " .. p.h3 .. ") !important;\n"
		.. "\tfont-weight: 600 !important;\n"
		.. "\tmargin-top: 0.7em;\n"
		.. "\tmargin-bottom: 0.25em;\n"
		.. "}\n\n"
		.. scope .. " .md :is(strong, b) {\n"
		.. "\tcolor: light-dark(currentColor, " .. p.strong .. ") !important;\n"
		.. "\tfont-weight: " .. tostring(boldWeight) .. " !important;\n"
		.. "}\n\n"
		.. scope .. " .md :is(h1, h2, h3, h4) :is(strong, b) {\n"
		.. "\tcolor: inherit !important;\n"
		.. "}\n\n"
		.. scope .. " .md :is(em, i) {\n"
		.. "\tcolor: light-dark(currentColor, " .. p.em .. ") !important;\n"
		.. "}\n\n"
		.. scope .. " .md :not(pre):not(.code) > code {\n"
		.. "\tcolor: light-dark(currentColor, " .. p.code .. ") !important;\n"
		.. codePillCss
		.. "}\n\n"
		-- Keep wrapped inline code compact inside table cells (matches Tern content.css)
		.. scope .. " .md td code {\n"
		.. "\tdisplay: inline;\n"
		.. "\tborder: 0 !important;\n"
		.. "\tpadding: 0 3px !important;\n"
		.. "}\n\n"
		-- Protect fenced code blocks from inheriting inline code pill styles
		.. scope .. " .md :is(pre, .code) code {\n"
		.. "\tcolor: inherit;\n"
		.. "\tbackground: transparent !important;\n"
		.. "\tborder: 0 !important;\n"
		.. "\tpadding: 0 !important;\n"
		.. "}\n\n"
		.. scope .. " .md blockquote {\n"
		.. "\tborder-left: 2.5px solid light-dark(var(--l3), " .. p.quote .. ") !important;\n"
		.. "\tbackground: light-dark(transparent, color-mix(in srgb, " .. p.quote .. " 7%, transparent)) !important;\n"
		.. "\tpadding: 4px 10px !important;\n"
		.. "\tborder-radius: 0 6px 6px 0 !important;\n"
		.. "}\n\n"
		.. scope .. " .md a:not(.sf-t-path) {\n"
		.. "\tcolor: light-dark(var(--accent), " .. p.link .. ") !important;\n"
		.. "}\n\n"
		.. scope .. " .md th {\n"
		.. "\tcolor: light-dark(currentColor, " .. p.th .. ") !important;\n"
		.. "\tfont-weight: " .. tostring(boldWeight) .. " !important;\n"
		.. "}\n\n"
		.. scope .. " .md ul > li::marker {\n"
		.. "\tcolor: light-dark(var(--t3), " .. p.bullet .. ");\n"
		.. "}\n\n"
		.. scope .. " .md ol > li::marker {\n"
		.. "\tcolor: light-dark(var(--t3), color-mix(in srgb, " .. p.bullet .. " 80%, transparent));\n"
		.. "}\n\n"
		.. scope .. " .md hr {\n"
		.. "\tborder-color: light-dark(var(--l1), color-mix(in srgb, " .. p.h3 .. " 20%, transparent));\n"
		.. "}\n"
end

local function applyActive()
	if activePresetId == "off" then
		tern.css("palette", "")
		return
	end
	local p = PRESET_BY_ID[activePresetId] or PRESETS[1]
	tern.css("palette", buildCss(p))
end

local function setPreset(id: string, cx: WindowCx?)
	activePresetId = id
	kvSet("preset", id)
	applyActive()
	if cx then
		if id == "off" then
			cx:toast("info", "Chat Emphasis", "Disabled (native Tern colors)")
		else
			local p = PRESET_BY_ID[id]
			cx:toast("success", "Chat Emphasis", if p then p.label else id)
		end
	end
end

-- Apply immediately on plugin load and window start
applyActive()
tern.on("window_start", function(_cx)
	applyActive()
end)

tern.command({
	id = "choose-preset",
	title = "Chat Emphasis: Choose preset…",
	icon = "palette",
	run = function(cx)
		local items: { any } = {}
		for _, p in PRESETS do
			table.insert(items, {
				label = p.label,
				detail = p.detail,
				icon = "palette",
				current = (activePresetId == p.id),
				presetId = p.id,
			})
		end
		table.insert(items, {
			label = "Off (Native Tern)",
			detail = "Remove all chat emphasis overrides",
			icon = "x",
			current = (activePresetId == "off"),
			presetId = "off",
		})
		cx:pick({
			items = items,
			placeholder = "Choose chat emphasis palette…",
			icon = "palette",
			action = "apply",
		}):next(function(choice, _err, freshCx)
			if choice and type(choice.presetId) == "string" then
				setPreset(choice.presetId, freshCx)
			end
		end)
	end,
})

tern.command({
	id = "cycle-preset",
	title = "Chat Emphasis: Next preset",
	icon = "repeat",
	run = function(cx)
		local nextIdx = 1
		for i, p in PRESETS do
			if p.id == activePresetId then
				nextIdx = (i % #PRESETS) + 1
				break
			end
		end
		setPreset(PRESETS[nextIdx].id, cx)
	end,
})

tern.command({
	id = "toggle-bold-weight",
	title = "Chat Emphasis: Toggle bold weight (600 / 700)",
	icon = "bold",
	run = function(cx)
		boldWeight = if boldWeight == 700 then 600 else 700
		kvSet("bold_weight", boldWeight)
		applyActive()
		cx:toast("info", "Chat Emphasis bold weight", tostring(boldWeight))
	end,
})

tern.command({
	id = "toggle-code-pill",
	title = "Chat Emphasis: Toggle inline code pill",
	icon = "code",
	run = function(cx)
		codePill = not codePill
		kvSet("code_pill", codePill)
		applyActive()
		cx:toast("info", "Chat Emphasis inline code pill", if codePill then "On" else "Off")
	end,
})
