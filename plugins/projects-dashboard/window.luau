--!strict
-- Projects Dashboard plugin for Tern (v1.2.1):
-- Apple / Linear-inspired workspace dashboard with:
--   - Host scope segmented bar (All | Local | custom SSH hosts) with RTT & connection details
--   - Per-project calibrated 12-color palette (auto-assigned + manual override) & working text shimmer
--   - 4-way + center tab drag-to-split overlay (folder-splitter UX) via cx.layout:move
--   - Switchable view modes: By Host / Flat vs By Group (with custom collapsible groups)
--   - Sort mode toggle (Status vs Manual), uppercase prefix stripping toggle
--   - Unread Done indicator, clickable Needs You / Done jump, elapsed time & async git branch badges
--   - Nested child tab context menu (Focus, Rename, Clear custom name, Close)
--   - Smooth GPU-composited resizing for both left sidebar (--ho-sb-w) and right Files pane (--ho-ft-eff)

type Group = {
	id: string,
	name: string,
	color: string?,
}

type Project = {
	id: string?,
	name: string,
	host: string?,
	ssh: string?,
	cwd: string,
	group: string?,
	color: string?,
	pinned: boolean?,
	source: string?,
}

type Store = {
	version: number,
	groups: { Group },
	projects: { Project },
}

type ItemState = "waiting" | "working" | "idle" | "base"

type ChildTabView = {
	tabId: number,
	paneId: number,
	label: string,
	fullLabel: string,
	kind: string,
	state: ItemState,
	focused: boolean,
	elapsed: string,
	done: boolean,
	isRenamed: boolean,
}

type HostInfo = {
	id: string,
	label: string,
	connected: boolean,
	detail: string,
	rttMs: number?,
}

type ColorChoice = {
	id: string,
	label: string,
}

local COLOR_CHOICES: { ColorChoice } = {
	{ id = "blue", label = "Blue" },
	{ id = "indigo", label = "Indigo" },
	{ id = "violet", label = "Violet" },
	{ id = "pink", label = "Pink" },
	{ id = "rose", label = "Rose" },
	{ id = "coral", label = "Coral" },
	{ id = "amber", label = "Amber" },
	{ id = "lime", label = "Lime" },
	{ id = "green", label = "Green" },
	{ id = "teal", label = "Teal" },
	{ id = "sky", label = "Sky" },
	{ id = "slate", label = "Slate" },
}

local AUTO_PALETTE: { string } = {
	"blue", "amber", "teal", "violet", "coral", "green",
	"sky", "pink", "lime", "indigo", "rose", "slate",
}

local VALID_COLORS: { [string]: boolean } = { purple = true }
for _, c in COLOR_CHOICES do
	VALID_COLORS[c.id] = true
end

local MOUNT_ID = "projects"
local PROJECTS_FILE = "projects.json"
local DEFAULT_FT_WIDTH = 272
local MIN_FT_WIDTH = 180
local MAX_FT_WIDTH = 640
local DEFAULT_SB_WIDTH = 236
local MIN_SB_WIDTH = 184
local MAX_SB_WIDTH = 420
local GIT_TTL_MS = 15000

local mounted = false
local lastModelSig = ""
local refreshSidebar: (cx: WindowCx, force: boolean?) -> ()

-- Live pane transition & attention tracking (keyed by pane ID so split tabs track each block independently)
local lastPaneState: { [number]: ItemState } = {}
local paneStateSince: { [number]: number } = {}
local unreadDonePanes: { [number]: boolean } = {}
local lastAttentionPaneId: number? = nil

-- Non-blocking async git branch cache keyed by local cwd
local gitBranchCache: { [string]: { branch: string, ts: number, pending: boolean } } = {}

-- Persisted UI state (kept in tern.kv so projects.json stays clean)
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

local function clampFtWidth(w: number): number
	local n = math.floor(w + 0.5)
	if n < MIN_FT_WIDTH then
		return MIN_FT_WIDTH
	elseif n > MAX_FT_WIDTH then
		return MAX_FT_WIDTH
	end
	return n
end

local function clampSbWidth(w: number): number
	local n = math.floor(w + 0.5)
	if n < MIN_SB_WIDTH then
		return MIN_SB_WIDTH
	elseif n > MAX_SB_WIDTH then
		return MAX_SB_WIDTH
	end
	return n
end

local savedFt = kvGet("ft_width")
local ftWidth: number = if type(savedFt) == "number" then clampFtWidth(savedFt) else DEFAULT_FT_WIDTH
local savedSb = kvGet("sb_width")
local sbWidth: number = if type(savedSb) == "number" then clampSbWidth(savedSb) else DEFAULT_SB_WIDTH
local savedPanelTop = kvGet("panel_top_px")
local panelTopPx: number? = if type(savedPanelTop) == "number" then math.floor(savedPanelTop + 0.5) else nil
local panelCollapsed: boolean = kvGet("panel_collapsed") == true
local activeOnly: boolean = kvGet("active_only") == true
local stripPrefixes: boolean = (kvGet("strip_prefixes") ~= false)
local sortMode: string = if kvGet("sort_mode") == "manual" then "manual" else "status"
local searchOpen: boolean = false
local searchQuery: string = ""
local scope: string = if type(kvGet("scope")) == "string" then kvGet("scope") else "all"
local viewMode: string = if kvGet("view_mode") == "group" then "group" else "host"

local rawCollapsed = kvGet("collapsed_sections")
local collapsedSections: { [string]: boolean } = {}
if type(rawCollapsed) == "table" then
	for k, v in rawCollapsed do
		if type(k) == "string" and v == true then
			collapsedSections[k] = true
		end
	end
end

local function saveCollapsed()
	kvSet("collapsed_sections", collapsedSections)
end

local function applyFtWidthCss(w: number)
	local clamped = clampFtWidth(w)
	ftWidth = clamped
	tern.css(
		"ft-width",
		":root { --ho-ft-w: " .. tostring(clamped) .. "px; }"
	)
end

local function applyFtPreviewCss(dx: number, nextW: number)
	-- Only touch the isolated fixed preview nodes (never :root!), keeping drag 100% reflow-free.
	local shadeRule = ""
	if dx < 0 then
		shadeRule = ".ho-ft-grip.ho-ft-grip-drag > .ho-ft-preview-shade { display: block; right: var(--ho-ft-eff); width: "
			.. tostring(-dx)
			.. "px; }"
	elseif dx > 0 then
		shadeRule = ".ho-ft-grip.ho-ft-grip-drag > .ho-ft-preview-shade { display: block; right: "
			.. tostring(nextW)
			.. "px; width: "
			.. tostring(dx)
			.. "px; }"
	else
		shadeRule = ".ho-ft-grip.ho-ft-grip-drag > .ho-ft-preview-shade { display: none; }"
	end
	tern.css(
		"ft-drag",
		".ho-ft-grip.ho-ft-grip-drag > .ho-ft-grip-line { transform: translateX("
			.. tostring(dx)
			.. "px); }\n"
			.. ".ho-ft-grip.ho-ft-grip-drag > .ho-ft-wpill { transform: translateX("
			.. tostring(dx)
			.. "px); }\n"
			.. shadeRule
	)
end

local function clearFtPreviewCss()
	tern.css("ft-drag", "")
end

local function applySbWidthCss(w: number)
	local clamped = clampSbWidth(w)
	sbWidth = clamped
	tern.css(
		"sb-width",
		":root { --ho-sb-w: " .. tostring(clamped) .. "px; }"
	)
end

local function applySbPreviewCss(dx: number, nextW: number)
	-- GPU-composited preview line & shade for left sidebar resize (zero :root reflow during drag).
	local shadeRule = ""
	if dx > 0 then
		shadeRule = ".ho-sb-grip.ho-sb-grip-drag > .ho-sb-preview-shade { display: block; left: var(--ho-sb-w, 236px); width: "
			.. tostring(dx)
			.. "px; }"
	elseif dx < 0 then
		shadeRule = ".ho-sb-grip.ho-sb-grip-drag > .ho-sb-preview-shade { display: block; left: "
			.. tostring(nextW)
			.. "px; width: "
			.. tostring(-dx)
			.. "px; }"
	else
		shadeRule = ".ho-sb-grip.ho-sb-grip-drag > .ho-sb-preview-shade { display: none; }"
	end
	tern.css(
		"sb-drag",
		".ho-sb-grip.ho-sb-grip-drag > .ho-sb-grip-line { transform: translateX("
			.. tostring(dx)
			.. "px); }\n"
			.. ".ho-sb-grip.ho-sb-grip-drag > .ho-sb-wpill { transform: translateX("
			.. tostring(dx)
			.. "px); }\n"
			.. shadeRule
	)
end

local function clearSbPreviewCss()
	tern.css("sb-drag", "")
end

local function applyPanelHeightCss(topPx: number?)
	if type(topPx) ~= "number" then
		panelTopPx = nil
		tern.css("sp-height", "")
		return
	end
	local clamped = math.max(96, math.floor(topPx + 0.5))
	panelTopPx = clamped
	tern.css(
		"sp-height",
		"aside#sidebar > nav.tn-vt { flex: 1 1 0 !important; max-height: none !important; min-height: 44px !important; }\n"
			.. "aside#sidebar > .plugin-mount:not(:has(.ho-root-collapsed)) { "
			.. "flex: 0 0 clamp(36px, calc(100vh - "
			.. tostring(clamped)
			.. "px - 10px), calc(100vh - 104px)) !important; "
			.. "height: clamp(36px, calc(100vh - "
			.. tostring(clamped)
			.. "px - 10px), calc(100vh - 104px)) !important; "
			.. "min-height: 0 !important; }\n"
			.. "aside#sidebar > .plugin-mount:has(.ho-root-collapsed) { flex: none !important; height: auto !important; }"
	)
end

local function applyPanelPreviewCss(startY: number, dy: number)
	tern.css(
		"sp-drag",
		".ho-sp-grip.ho-sp-grip-drag > .ho-sp-grip-line { display: block; top: "
			.. tostring(math.floor(startY + 0.5))
			.. "px; transform: translateY("
			.. tostring(math.floor(dy + 0.5))
			.. "px); }"
	)
end

local function clearPanelPreviewCss()
	tern.css("sp-drag", "")
end

-- Apply persisted pane widths & Projects panel height immediately on load
clearFtPreviewCss()
clearSbPreviewCss()
clearPanelPreviewCss()
applyFtWidthCss(ftWidth)
applySbWidthCss(sbWidth)
applyPanelHeightCss(panelTopPx)

local function sanitizeColor(color: string?): string
	if color and VALID_COLORS[color] then
		return color
	end
	return "slate"
end

local function slugify(text: string): string
	local s = text:lower():gsub("%s+", "-"):gsub("[^a-z0-9_-]", "")
	if s == "" then
		s = "group"
	end
	return s
end

local function generateGroupId(groups: { Group }, name: string): string
	local existing: { [string]: boolean } = {}
	for _, g in groups do
		existing[g.id] = true
	end
	local base = "grp_" .. slugify(name)
	if not existing[base] then
		return base
	end
	local i = 2
	while existing[base .. "_" .. tostring(i)] do
		i += 1
	end
	return base .. "_" .. tostring(i)
end

local function generateProjectId(projects: { Project }, name: string): string
	local existing: { [string]: boolean } = {}
	for _, p in projects do
		if p.id then
			existing[p.id] = true
		end
	end
	local base = "sp_custom_" .. slugify(name)
	if not existing[base] then
		return base
	end
	local i = 2
	while existing[base .. "_" .. tostring(i)] do
		i += 1
	end
	return base .. "_" .. tostring(i)
end

local function shortenPath(path: string): string
	local s = path
	local userProfile = tern.getenv("USERPROFILE")
	if userProfile and userProfile ~= "" then
		local escaped = userProfile:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
		s = s:gsub("^" .. escaped .. "\\", "~\\")
	end
	local home = tern.getenv("HOME")
	if home and home ~= "" then
		local escaped = home:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
		s = s:gsub("^" .. escaped .. "/", "~/")
	end
	return s
end

local function avatarInitial(name: string): string
	local cleaned = name:gsub("^Local_", "")
	if #cleaned == 0 then
		return "?"
	end
	local firstByte = string.byte(cleaned, 1)
	if firstByte and firstByte < 128 then
		return string.upper(string.sub(cleaned, 1, 1))
	end
	if firstByte and firstByte >= 0xE0 and #cleaned >= 3 then
		return string.sub(cleaned, 1, 3)
	elseif firstByte and firstByte >= 0xC0 and #cleaned >= 2 then
		return string.sub(cleaned, 1, 2)
	end
	return string.sub(cleaned, 1, 1)
end

local function loadStore(): Store
	if not tern.fs.exists(PROJECTS_FILE) then
		return { version = 2, groups = {}, projects = {} }
	end
	local ok, raw = pcall(tern.fs.read, PROJECTS_FILE, 512 * 1024)
	if not ok or type(raw) ~= "string" then
		return { version = 2, groups = {}, projects = {} }
	end
	local okDec, decoded = pcall(tern.json.decode, raw)
	if not okDec or type(decoded) ~= "table" then
		return { version = 2, groups = {}, projects = {} }
	end

	local groups: { Group } = {}
	if type(decoded.groups) == "table" then
		for _, g in decoded.groups do
			if type(g) == "table" and type(g.id) == "string" and type(g.name) == "string" and g.name ~= "" then
				table.insert(groups, {
					id = g.id,
					name = g.name,
					color = sanitizeColor(g.color),
				})
			end
		end
	end

	local projects: { Project } = {}
	if type(decoded.projects) == "table" then
		for _, p in decoded.projects do
			if type(p) == "table" and type(p.name) == "string" and type(p.cwd) == "string" then
				table.insert(projects, {
					id = if type(p.id) == "string" then p.id else nil,
					name = p.name,
					host = if type(p.host) == "string" and p.host ~= "" then p.host else "local",
					ssh = if type(p.ssh) == "string" and p.ssh ~= "" then p.ssh else nil,
					cwd = p.cwd,
					group = if type(p.group) == "string" and p.group ~= "" then p.group else nil,
					color = if type(p.color) == "string" and VALID_COLORS[p.color] then p.color else nil,
					pinned = p.pinned == true,
					source = if type(p.source) == "string" then p.source else nil,
				})
			end
		end
	end

	return {
		version = 2,
		groups = groups,
		projects = projects,
	}
end

local function saveStore(store: Store)
	local cleanGroups = {}
	for _, g in store.groups do
		table.insert(cleanGroups, {
			id = g.id,
			name = g.name,
			color = sanitizeColor(g.color),
		})
	end

	local cleanProjects = {}
	for _, p in store.projects do
		local entry: { [string]: any } = {
			name = p.name,
			host = p.host or "local",
			cwd = p.cwd,
		}
		if p.id and p.id ~= "" then
			entry.id = p.id
		end
		if p.ssh and p.ssh ~= "" then
			entry.ssh = p.ssh
		end
		if p.group and p.group ~= "" then
			entry.group = p.group
		end
		if p.color and VALID_COLORS[p.color] then
			entry.color = p.color
		end
		if p.pinned == true then
			entry.pinned = true
		end
		if p.source and p.source ~= "" then
			entry.source = p.source
		end
		table.insert(cleanProjects, entry)
	end

	local payload = {
		version = 2,
		groups = tern.json.array(cleanGroups),
		projects = tern.json.array(cleanProjects),
	}
	tern.fs.write(PROJECTS_FILE, tern.json.encode(payload, true))
end

local function findGroupById(store: Store, gid: string?): (Group?, number?)
	if not gid or gid == "" then
		return nil, nil
	end
	for i, g in store.groups do
		if g.id == gid then
			return g, i
		end
	end
	return nil, nil
end

local function findConnectedRemoteHost(cx: WindowCx, hostName: string, sshAddr: string?): ManagedHost?
	local wantHost = hostName:lower()
	local wantSsh = (sshAddr or ""):lower()
	for _, h in cx.hosts:list() do
		if h.kind == "remote" and h.state == "connected" then
			local hName = (h.name or ""):lower()
			local hAddr = (h.address or ""):lower()
			if
				(wantHost ~= "" and (hName == wantHost or string.find(hAddr, wantHost, 1, true)))
				or (wantSsh ~= "" and (hName == wantSsh or string.find(hAddr, wantSsh, 1, true)))
			then
				return h
			end
		end
	end
	return nil
end

local function sessionNameFor(project: Project, viaSshFallback: boolean): string
	local h = project.host or "local"
	if h ~= "local" and viaSshFallback then
		return h .. "/" .. project.name
	end
	return project.name
end

local function cleanProgramName(prog: string?): string
	if not prog or prog == "" then
		return ""
	end
	local base = prog:match("([^\\/]+)$") or prog
	base = base:gsub("%.exe$", "")
	return base
end

local function cleanSessionTitle(raw: string): string
	local s = raw:match("^%s*(.-)%s*$") or raw
	while #s > 0 do
		local ok, cp = pcall(utf8.codepoint, s)
		if not ok or not cp then
			break
		end
		local isPua = (cp >= 0xE000 and cp <= 0xF8FF) or (cp >= 0xF0000 and cp <= 0x10FFFF)
		if isPua then
			local nextIdx = utf8.offset(s, 2)
			if not nextIdx then
				s = ""
				break
			end
			s = (s:sub(nextIdx)):match("^%s*(.-)%s*$") or ""
		else
			break
		end
	end
	return s
end

local function stripLeadingEmojiAndSpace(raw: string): string
	local s = raw:match("^%s*(.-)%s*$") or raw
	while #s > 0 do
		local ok, cp = pcall(utf8.codepoint, s)
		if not ok or not cp then
			break
		end
		local isIcon = (cp >= 0x1F300 and cp <= 0x1FAFF)
			or (cp >= 0x2600 and cp <= 0x27BF)
			or cp == 0xFE0F
			or cp == 0x200D
		if isIcon then
			local nextIdx = utf8.offset(s, 2)
			if not nextIdx then
				s = ""
				break
			end
			s = (s:sub(nextIdx)):match("^%s*(.-)%s*$") or ""
		else
			break
		end
	end
	return s
end

local function stripTitlePrefix(s: string): string
	-- Match short uppercase tag like "HYUN: ", "CRC: ", "3D: ", "MOBILE: " (optionally after a leading status emoji).
	local candidate = stripLeadingEmojiAndSpace(s)
	local prefix = candidate:match("^([A-Z0-9][A-Z0-9_%-]*):%s+")
	if prefix and #prefix <= 8 then
		local rest = candidate:sub(#prefix + 2):match("^%s*(.-)%s*$") or ""
		if rest ~= "" then
			return rest
		end
	end
	return s
end

local function formatElapsed(ms: number): string
	local sec = math.floor(ms / 1000)
	if sec < 5 then
		return ""
	elseif sec < 60 then
		return tostring(sec) .. "s"
	elseif sec < 3600 then
		return tostring(math.floor(sec / 60)) .. "m"
	elseif sec < 86400 then
		return tostring(math.floor(sec / 3600)) .. "h"
	else
		return tostring(math.floor(sec / 86400)) .. "d"
	end
end

local function collectTreePanes(node: TabTree?, out: { number })
	if not node then
		return
	end
	if type(node.pane) == "number" then
		table.insert(out, node.pane)
		return
	end
	for i = 1, #node do
		collectTreePanes(node[i], out)
	end
end

local function resolveChildLabel(
	t: TabInfo,
	pInfo: PaneInfo?,
	ag: AgentBlock?,
	prog: string,
	isSplit: boolean,
	paneIdx: number
): (string, string, boolean)
	local hasCustomName = (t.name ~= nil and t.name ~= "")
	-- 1. For single-pane tabs, explicit user tab rename always wins and is never stripped
	if not isSplit and hasCustomName then
		local nm = t.name :: string
		return nm, nm, true
	end
	-- 2. Live pane/session title (for split tabs, prefer each pane's own title so siblings stay distinct)
	local rawTitle = if isSplit
		then (if pInfo and pInfo.title and pInfo.title ~= "" then pInfo.title else "")
		else (if t.title and t.title ~= ""
			then t.title
			elseif pInfo and pInfo.title and pInfo.title ~= "" then pInfo.title
			else "")
	if rawTitle ~= "" then
		local cleaned = cleanSessionTitle(rawTitle)
		if cleaned ~= "" then
			local low = cleaned:lower()
			local isExePath = cleaned:match("^[A-Za-z]:\\.+%.exe$") ~= nil or cleaned:match("^/.+%.exe$") ~= nil
			local isBareShell = (
				low == "pwsh"
				or low == "pwsh.exe"
				or low == "powershell"
				or low == "powershell.exe"
				or low == "bash"
				or low == "zsh"
				or low == "cmd"
				or low == "cmd.exe"
			)
			if isExePath then
				cleaned = cleanProgramName(cleaned)
			elseif isBareShell then
				cleaned = if isSplit then ("Shell " .. tostring(paneIdx)) else "Shell"
			end
			if cleaned ~= "" then
				local display = if stripPrefixes then stripTitlePrefix(cleaned) else cleaned
				return display, cleaned, hasCustomName
			end
		end
	end
	-- 3. Fallback to agent command / program name / tab name
	if ag and ag.command and ag.command ~= "" then
		local cmd = cleanProgramName(ag.command)
		if isSplit then
			local full = cmd .. " " .. tostring(paneIdx)
			return full, full, hasCustomName
		end
		return cmd, cmd, hasCustomName
	end
	if prog ~= "" then
		local low = prog:lower()
		if low == "pwsh" or low == "powershell" or low == "bash" or low == "zsh" then
			local sh = if isSplit then ("Shell " .. tostring(paneIdx)) else "Shell"
			return sh, sh, hasCustomName
		end
		if isSplit then
			local full = prog .. " " .. tostring(paneIdx)
			return full, full, hasCustomName
		end
		return prog, prog, hasCustomName
	end
	local fallback = if isSplit
		then ((if hasCustomName then (t.name :: string) else ("Tab " .. tostring(t.position))) .. " · " .. tostring(paneIdx))
		else ("Tab " .. tostring(t.position))
	return fallback, fallback, hasCustomName
end

local function isAgentProgram(name: string): boolean
	local low = name:lower()
	return low == "omp"
		or low == "omo"
		or low == "agy"
		or low == "antigravity"
		or low == "claude"
		or low == "codex"
		or low == "opencode"
		or string.find(low, "agent", 1, true) ~= nil
end

local function buildSessionDetails(cx: WindowCx, curSessionId: number): {
	[number]: { state: ItemState, hasDone: boolean, children: { ChildTabView } },
}
	local bySession: { [number]: { state: ItemState, hasDone: boolean, children: { ChildTabView } } } = {}
	local paneById: { [number]: PaneInfo } = {}
	local panesByTab: { [number]: { number } } = {}
	local agentByPane: { [number]: AgentBlock } = {}

	for _, p in cx.session:panes() do
		paneById[p.pane] = p
		if p.tab and not p.floating and not p.parked then
			local bucket = panesByTab[p.tab]
			if not bucket then
				bucket = {}
				panesByTab[p.tab] = bucket
			end
			table.insert(bucket, p.pane)
		end
	end
	local okAgents, agents = pcall(function()
		return cx.agents:list()
	end)
	if okAgents and type(agents) == "table" then
		for _, a in agents do
			agentByPane[a.pane] = a
		end
	end

	local focusedPane = cx.session:focused()
	local nowMs = tern.now()
	local seenPaneIds: { [number]: boolean } = {}
	local rank: { [ItemState]: number } = { base = 0, idle = 1, working = 2, waiting = 3 }

	for _, t in cx.session:tabs() do
		local entry = bySession[t.session]
		if not entry then
			entry = { state = "idle", hasDone = false, children = {} }
			bySession[t.session] = entry
		end

		-- Collect every tiled pane inside this tab in visual tree order
		local paneIds: { number } = {}
		local okLay, lay = pcall(function()
			return cx.session:layout(t.id)
		end)
		if okLay and lay and lay.root then
			collectTreePanes(lay.root, paneIds)
		end
		if #paneIds == 0 and panesByTab[t.id] then
			for _, pid in panesByTab[t.id] do
				table.insert(paneIds, pid)
			end
		end
		if #paneIds == 0 then
			table.insert(paneIds, t.pane)
		end

		local isSplit = (#paneIds > 1)
		for paneIdx, pid in paneIds do
			seenPaneIds[pid] = true
			local pInfo = paneById[pid]
			local ag = agentByPane[pid]

			local st: ItemState = "idle"
			local fallbackProg = if pInfo and pInfo.program and pInfo.program ~= "" then pInfo.program else t.program
			local prog = cleanProgramName(if ag and ag.command then ag.command else fallbackProg)
			local kind = "term"

			if ag or isAgentProgram(prog) then
				kind = "agent"
			elseif pInfo and pInfo.kind and pInfo.kind ~= "terminal" and pInfo.kind ~= "agent" then
				kind = "other"
			end

			if ag then
				-- Agent state is authoritative; do NOT override idle agents with shell pInfo.running (foreground omp.exe wrapper)
				if ag.state == "waiting_input" then
					st = "waiting"
				elseif ag.state == "working" then
					st = "working"
				else
					st = "idle"
				end
				if pInfo and pInfo.alert then
					st = "waiting"
				end
			elseif pInfo then
				if pInfo.alert then
					st = "waiting"
				elseif pInfo.busy then
					st = "working"
				elseif pInfo.running ~= nil and not pInfo.at_prompt and kind ~= "agent" then
					st = "working"
				end
			elseif pid == t.pane and t.busy then
				st = "working"
			end

			local isFocused = (t.session == curSessionId and focusedPane ~= nil and pid == focusedPane)

			-- Track state transitions per pane to surface unread Done pills and elapsed times
			local prev = lastPaneState[pid]
			if prev == nil then
				lastPaneState[pid] = st
				paneStateSince[pid] = nowMs
			elseif prev ~= st then
				if (prev == "working" or prev == "waiting") and st == "idle" and not isFocused then
					unreadDonePanes[pid] = true
				end
				lastPaneState[pid] = st
				paneStateSince[pid] = nowMs
			end
			if isFocused or st == "working" or st == "waiting" then
				unreadDonePanes[pid] = nil
			end
			local isDone = (unreadDonePanes[pid] == true and st == "idle")

			local elapsed = ""
			if st == "working" then
				-- For agents, pInfo.running.ms is omp.exe's total uptime, not the current turn duration
				local runMs = if not ag and pInfo and pInfo.running and pInfo.running.ms > 0
					then pInfo.running.ms
					else (nowMs - (paneStateSince[pid] or nowMs))
				elapsed = formatElapsed(runMs)
			elseif st == "waiting" or isDone then
				elapsed = formatElapsed(nowMs - (paneStateSince[pid] or nowMs))
			end

			local label, fullLabel, isRenamed = resolveChildLabel(t, pInfo, ag, prog, isSplit, paneIdx)

			table.insert(entry.children, {
				tabId = t.id,
				paneId = pid,
				label = label,
				fullLabel = fullLabel,
				kind = kind,
				state = st,
				focused = isFocused,
				elapsed = elapsed,
				done = isDone,
				isRenamed = isRenamed,
			})

			if isDone then
				entry.hasDone = true
			end
			if (rank[st] or 0) > (rank[entry.state] or 0) then
				entry.state = st
			end
		end
	end

	-- Prune closed panes so state tables never grow unbounded
	for id, _ in lastPaneState do
		if not seenPaneIds[id] then
			lastPaneState[id] = nil
			paneStateSince[id] = nil
			unreadDonePanes[id] = nil
		end
	end

	return bySession
end

local function findAnyRemoteHost(cx: WindowCx, hostName: string, sshAddr: string?): ManagedHost?
	local wantHost = hostName:lower()
	local wantSsh = (sshAddr or ""):lower()
	for _, h in cx.hosts:list() do
		if h.kind == "remote" then
			local hName = (h.name or ""):lower()
			local hAddr = (h.address or ""):lower()
			if
				(wantHost ~= "" and (hName == wantHost or string.find(hAddr, wantHost, 1, true)))
				or (wantSsh ~= "" and (hName == wantSsh or string.find(hAddr, wantSsh, 1, true)))
			then
				return h
			end
		end
	end
	return nil
end

local function collectHosts(store: Store, cx: WindowCx): { HostInfo }
	local seen: { [string]: boolean } = { ["local"] = true }
	local hosts: { HostInfo } = {
		{ id = "local", label = "Local", connected = true, detail = "This computer", rttMs = nil },
	}
	for _, p in store.projects do
		local h = p.host or "local"
		if not seen[h] then
			seen[h] = true
			local mh = findAnyRemoteHost(cx, h, p.ssh)
			local conn = (mh ~= nil and mh.state == "connected")
			local rtt: number? = if mh and type(mh.rtt_ms) == "number" then math.floor(mh.rtt_ms + 0.5) else nil
			local detail = ""
			if conn then
				detail = if rtt ~= nil
					then "Native remote · " .. tostring(rtt) .. " ms"
					else "Native remote · connected"
			elseif mh then
				detail = "Remote " .. mh.state .. " (SSH fallback)"
			else
				detail = "SSH fallback (not attached)"
			end
			table.insert(hosts, { id = h, label = h, connected = conn, detail = detail, rttMs = rtt })
		end
	end
	return hosts
end

local function getGitBranchAsync(cx: WindowCx, cwd: string): string
	if cwd == "" then
		return ""
	end
	local nowMs = tern.now()
	local entry = gitBranchCache[cwd]
	if entry and (entry.pending or (nowMs - entry.ts) < GIT_TTL_MS) then
		return entry.branch
	end
	local prevBranch = if entry then entry.branch else ""
	gitBranchCache[cwd] = { branch = prevBranch, ts = nowMs, pending = true }

	local ok, awaitable = pcall(function()
		return cx.git:repo(cwd)
	end)
	if ok and awaitable then
		local cwdKey = cwd
		awaitable:next(function(repo, _err, freshCx)
			local branch = ""
			if repo and type(repo.branch) == "string" and repo.branch ~= "" then
				branch = repo.branch
			end
			local old = gitBranchCache[cwdKey]
			local changed = (not old) or (old.branch ~= branch)
			gitBranchCache[cwdKey] = { branch = branch, ts = tern.now(), pending = false }
			if changed and freshCx and mounted then
				refreshSidebar(freshCx)
			end
		end)
	else
		gitBranchCache[cwd] = { branch = prevBranch, ts = nowMs, pending = false }
	end
	return prevBranch
end

local function assignProjectColors(projects: { Project }): { [number]: string }
	local used: { [string]: number } = {}
	for _, cid in AUTO_PALETTE do
		used[cid] = 0
	end
	local assigned: { [number]: string } = {}
	-- Reserve explicit user overrides first
	for i, p in projects do
		if p.color and VALID_COLORS[p.color] then
			local c = if p.color == "purple" then "violet" else p.color
			assigned[i] = c
			used[c] = (used[c] or 0) + 1
		end
	end
	-- Assign remaining projects deterministically, picking the least-used hue from their hash slot
	for i, p in projects do
		if not assigned[i] then
			local key = (if p.id and p.id ~= "" then p.id else p.name) .. "\0" .. p.cwd
			local h = 5381
			for bi = 1, #key do
				h = ((h * 33) + string.byte(key, bi)) % 2147483647
			end
			local startIdx = (h % #AUTO_PALETTE) + 1
			local bestColor = AUTO_PALETTE[startIdx]
			local bestCount = used[bestColor] or 0
			for step = 1, #AUTO_PALETTE - 1 do
				local cand = AUTO_PALETTE[((startIdx + step - 1) % #AUTO_PALETTE) + 1]
				local cnt = used[cand] or 0
				if cnt < bestCount then
					bestColor = cand
					bestCount = cnt
				end
			end
			assigned[i] = bestColor
			used[bestColor] = bestCount + 1
		end
	end
	return assigned
end

local function buildModel(cx: WindowCx)
	local store = loadStore()
	local sessions = cx.sessions:list()
	local cur = cx.sessions:current()
	local curId = if cur then cur.id else -1

	local sessionByName: { [string]: ManagedSession } = {}
	for _, s in sessions do
		sessionByName[s.name] = s
	end

	local details = buildSessionDetails(cx, curId)
	local hosts = collectHosts(store, cx)

	-- Validate scope still exists
	local validScope = (scope == "all")
	if not validScope then
		for _, h in hosts do
			if h.id == scope then
				validScope = true
				break
			end
		end
	end
	if not validScope then
		scope = "all"
	end

	local groupMap: { [string]: Group } = {}
	local groupViews = {}
	for gi, g in store.groups do
		groupMap[g.id] = g
		table.insert(groupViews, {
			id = g.id,
			index = gi,
			name = g.name,
			color = sanitizeColor(g.color),
		})
	end

	local views = {}
	local workingCount = 0
	local waitingCount = 0
	local doneCount = 0
	local openCount = 0
	local remoteConn = false
	for _, h in cx.hosts:list() do
		if h.kind == "remote" and h.state == "connected" then
			remoteConn = true
			break
		end
	end

	local projectColors = assignProjectColors(store.projects)
	for i, p in store.projects do
		local host = p.host or "local"
		local altName = host .. "/" .. p.name
		local matched: ManagedSession? = sessionByName[p.name]
		if not matched and host ~= "local" then
			matched = sessionByName[altName]
		end

		local state: ItemState = "base"
		local hasDone = false
		local children: { ChildTabView } = {}
		local isSelected = false
		local branch = ""

		if matched then
			isSelected = (matched.id == curId)
			local d = details[matched.id]
			if d then
				state = d.state
				hasDone = d.hasDone
				children = d.children
			else
				state = "idle"
			end
			openCount += 1
			if state == "working" then
				workingCount += 1
			elseif state == "waiting" then
				waitingCount += 1
			end
			if hasDone and state ~= "waiting" and state ~= "working" then
				doneCount += 1
			end
			if host == "local" then
				branch = getGitBranchAsync(cx, p.cwd)
			end
		end

		local grp = if p.group then groupMap[p.group] else nil
		local color = projectColors[i] or "slate"

		table.insert(views, {
			index = i,
			id = p.id or "",
			name = p.name,
			avatar = avatarInitial(p.name),
			color = color,
			host = host,
			groupId = if grp then grp.id else "",
			groupName = if grp then grp.name else "",
			pinned = p.pinned == true,
			shortPath = shortenPath(p.cwd),
			cwd = p.cwd,
			branch = branch,
			selected = isSelected,
			state = state,
			hasDone = hasDone,
			children = tern.json.array(children),
		})
	end

	local collapsedList: { [string]: boolean } = {}
	for k, v in collapsedSections do
		if v then
			collapsedList[k] = true
		end
	end

	return {
		groups = tern.json.array(groupViews),
		projects = tern.json.array(views),
		hosts = tern.json.array(hosts),
		panelCollapsed = panelCollapsed,
		activeOnly = activeOnly,
		stripPrefixes = stripPrefixes,
		sortMode = sortMode,
		searchOpen = searchOpen,
		searchQuery = searchQuery,
		scope = scope,
		viewMode = viewMode,
		collapsed = collapsedList,
		remoteConnected = remoteConn,
		workingCount = workingCount,
		waitingCount = waitingCount,
		doneCount = doneCount,
		openCount = openCount,
		totalCount = #store.projects,
		ftWidth = ftWidth,
		sbWidth = sbWidth,
		hasCustomHeight = (panelTopPx ~= nil),
	}
end

refreshSidebar = function(cx: WindowCx, force: boolean?)
	if not mounted then
		return
	end
	local model = buildModel(cx)
	local sig = tern.json.encode(model)
	if not force and sig == lastModelSig then
		return
	end
	lastModelSig = sig
	local ok = pcall(tern.ui.update, MOUNT_ID, model)
	if not ok then
		mounted = false
		lastModelSig = ""
	end
end

local function unlockProjectSessions(cx: WindowCx)
	local store = loadStore()
	local known: { [string]: boolean } = {}
	for _, p in store.projects do
		known[p.name] = true
		if (p.host or "local") ~= "local" then
			known[(p.host or "") .. "/" .. p.name] = true
		end
	end
	for _, s in cx.sessions:list() do
		if s.locked and known[s.name] then
			pcall(function()
				cx.sessions:unlock(s.id)
			end)
		end
	end
end

local function findSessionByName(cx: WindowCx, name: string, hostId: number?): ManagedSession?
	for _, s in cx.sessions:list() do
		if s.name == name and (hostId == nil or s.host == hostId) then
			return s
		end
	end
	return nil
end

local function makeSshCmd(project: Project): string
	local sshTarget = project.ssh or (project.host or "ssh-host")
	local safeCwd = project.cwd:gsub("'", "'\\''")
	return 'ssh -t ' .. sshTarget .. ' "cd \'' .. safeCwd .. '\' && exec \\$SHELL -l"'
end

local function openProject(cx: WindowCx, project: Project, forceNewTab: boolean?)
	local host = project.host or "local"

	if host == "local" then
		local curHost = cx.hosts:current()
		if curHost and curHost.kind ~= "local" then
			pcall(function()
				cx.hosts:switch("local")
			end)
		end

		local localHostId: number? = nil
		for _, h in cx.hosts:list() do
			if h.kind == "local" then
				localHostId = h.id
				break
			end
		end

		local existing = findSessionByName(cx, project.name, localHostId)
		if existing then
			cx.sessions:switch(existing.id)
			if forceNewTab or (existing.tabs or 0) == 0 then
				cx.layout:new_tab({ cwd = project.cwd })
			end
		else
			cx.sessions:create({ name = project.name, cwd = project.cwd })
		end
		refreshSidebar(cx)
		return
	end

	local remoteHost = findConnectedRemoteHost(cx, host, project.ssh)
	if remoteHost then
		cx.hosts:switch(remoteHost.id)
		local existing = findSessionByName(cx, project.name, remoteHost.id)
		if existing then
			cx.sessions:switch(existing.id)
			if forceNewTab or (existing.tabs or 0) == 0 then
				cx.layout:new_tab({ cwd = project.cwd })
			end
		else
			cx.sessions:create({ name = project.name, cwd = project.cwd })
		end
		refreshSidebar(cx)
		return
	end

	local curHost = cx.hosts:current()
	if curHost and curHost.kind ~= "local" then
		pcall(function()
			cx.hosts:switch("local")
		end)
	end

	local sName = sessionNameFor(project, true)
	local existing = findSessionByName(cx, sName, nil)
	if existing then
		cx.sessions:switch(existing.id)
		if forceNewTab then
			cx.layout:tab({
				name = project.name,
				launch = { command = makeSshCmd(project) },
			})
		end
		refreshSidebar(cx)
		return
	end

	cx.sessions:create({ name = sName })
	local initialPane = cx.session:focused()
	local tabId = cx.layout:tab({
		name = project.name,
		launch = { command = makeSshCmd(project) },
	})
	if tabId and initialPane then
		pcall(function()
			cx.layout:close(initialPane)
		end)
	end
	refreshSidebar(cx)
end

local function focusProjectPane(cx: WindowCx, project: Project, paneId: number)
	openProject(cx, project, false)
	pcall(function()
		cx.layout:focus(paneId)
	end)
	refreshSidebar(cx)
end

local function findTabInfo(cx: WindowCx, tabId: number): TabInfo?
	for _, t in cx.session:tabs() do
		if t.id == tabId then
			return t
		end
	end
	return nil
end

local function applyTabName(cx: WindowCx, projIdx: number?, tabId: number, name: string?)
	local ok, err = pcall(function()
		cx.layout:name_tab(tabId, name)
	end)
	if not ok and projIdx then
		local store = loadStore()
		local proj = store.projects[projIdx]
		if proj then
			openProject(cx, proj, false)
			ok, err = pcall(function()
				cx.layout:name_tab(tabId, name)
			end)
		end
	end
	if not ok then
		cx:toast("error", "Could not rename tab", tostring(err))
		return
	end
	refreshSidebar(cx, true)
end

local function promptRenameTab(cx: WindowCx, projIdx: number?, tabId: number)
	local t = findTabInfo(cx, tabId)
	local initial = if t and t.name and t.name ~= "" then t.name else ""
	cx:prompt({
		value = initial,
		placeholder = "Custom tab name (blank restores auto title)",
		icon = "pen",
		action = "rename tab",
	}):next(function(name, _err, cx1)
		if name == nil or not cx1 then
			return
		end
		local trimmed = name:match("^%s*(.-)%s*$") or ""
		applyTabName(cx1, projIdx, tabId, if trimmed == "" then nil else trimmed)
	end)
end

local function promptConfirmCloseTab(cx: WindowCx, projIdx: number?, paneId: number, tabId: number)
	local t = findTabInfo(cx, tabId)
	local label = if t and t.name and t.name ~= ""
		then t.name
		elseif t and t.title and t.title ~= "" then cleanSessionTitle(t.title)
		else ("Tab " .. tostring(tabId))
	cx:pick({
		items = {
			{ label = "Close \"" .. label .. "\"", detail = "Closes the tab's pane", icon = "trash", act = "yes" },
			{ label = "Cancel", detail = "Keep tab open", icon = "x", act = "no" },
		},
		placeholder = "Close tab \"" .. label .. "\"?",
		icon = "trash",
		action = "confirm",
	}):next(function(choice, _err, cx1)
		if not choice or not cx1 or choice.act ~= "yes" then
			return
		end
		local ok, err = pcall(function()
			cx1.layout:close(paneId)
		end)
		if not ok then
			cx1:toast("warning", "Could not close tab", tostring(err))
			return
		end
		unreadDonePanes[paneId] = nil
		refreshSidebar(cx1, true)
	end)
end

local function jumpNextAttention(cx: WindowCx)
	local store = loadStore()
	local model = buildModel(cx)
	local queue: { { projIdx: number, paneId: number, tabId: number, priority: number } } = {}
	for _, p in model.projects do
		for _, ch in p.children do
			if ch.state == "waiting" then
				table.insert(queue, { projIdx = p.index, paneId = ch.paneId, tabId = ch.tabId, priority = 1 })
			elseif ch.done then
				table.insert(queue, { projIdx = p.index, paneId = ch.paneId, tabId = ch.tabId, priority = 2 })
			end
		end
	end
	if #queue == 0 then
		cx:toast("info", "All caught up", "No agents waiting or unread completions")
		return
	end
	table.sort(queue, function(a, b)
		if a.priority ~= b.priority then
			return a.priority < b.priority
		end
		if a.projIdx ~= b.projIdx then
			return a.projIdx < b.projIdx
		end
		return a.tabId < b.tabId
	end)
	local pickIdx = 1
	if lastAttentionPaneId ~= nil then
		for i, item in queue do
			if item.paneId == lastAttentionPaneId then
				pickIdx = (i % #queue) + 1
				break
			end
		end
	end
	local target = queue[pickIdx]
	local proj = store.projects[target.projIdx]
	if not proj then
		return
	end
	lastAttentionPaneId = target.paneId
	unreadDonePanes[target.paneId] = nil
	focusProjectPane(cx, proj, target.paneId)
end

local function splitTabByDrag(cx: WindowCx, projIdx: number, draggedPaneId: number, draggedTabId: number, dir: string)
	local store = loadStore()
	local proj = store.projects[projIdx]
	local projName = if proj then proj.name else "this project"

	local draggedTab = findTabInfo(cx, draggedTabId)
	if not draggedTab then
		cx:toast("warning", "Cannot split tab", "Tab is no longer open")
		return
	end
	local cur = cx.sessions:current()
	if not cur or draggedTab.session ~= cur.id then
		cx:toast("info", "Switch project first", "Open " .. projName .. " to split its tabs")
		return
	end

	local targetPane: number? = nil
	local targetTabId: number? = nil

	-- 1. First look for a sibling tiled pane inside the SAME tab (supports re-splitting & swapping already-split tabs)
	local okLay, lay = pcall(function()
		return cx.session:layout(draggedTabId)
	end)
	if okLay and lay and lay.root then
		local siblings: { number } = {}
		local leaves: { number } = {}
		collectTreePanes(lay.root, leaves)
		for _, pid in leaves do
			if pid ~= draggedPaneId then
				table.insert(siblings, pid)
			end
		end
		if #siblings > 0 then
			local pickSibling: number? = nil
			if lay.focus and lay.focus ~= draggedPaneId then
				for _, pid in siblings do
					if pid == lay.focus then
						pickSibling = pid
						break
					end
				end
			end
			targetPane = pickSibling or siblings[1]
			targetTabId = draggedTabId
		end
	end

	-- 2. Otherwise fall back to another tab in the same session (preferring the currently focused pane if it's in another tab)
	if targetPane == nil then
		local focusedPane = cx.session:focused()
		if focusedPane and focusedPane ~= draggedPaneId then
			local okTabOf, fTabId = pcall(function()
				return cx.session:tab_of(focusedPane)
			end)
			if okTabOf and fTabId and fTabId ~= draggedTabId then
				local fTab = findTabInfo(cx, fTabId)
				if fTab and fTab.session == cur.id then
					targetPane = focusedPane
					targetTabId = fTabId
				end
			end
		end
	end
	if targetPane == nil then
		for _, t in cx.session:tabs() do
			if t.session == cur.id and t.id ~= draggedTabId then
				targetPane = t.pane
				targetTabId = t.id
				break
			end
		end
	end

	if targetPane == nil or targetTabId == nil then
		cx:toast("info", "Nothing to split with", "Open another tab in " .. projName .. " first")
		return
	end

	-- Center drop swaps within a split tab, or splits side-by-side when coming from a different tab
	local moveDir: any = dir
	if dir == "swap" and targetTabId ~= draggedTabId then
		moveDir = "right"
	end

	local ok, moved = pcall(function()
		return cx.layout:move(draggedPaneId, targetPane :: number, moveDir, { focus = true })
	end)
	if not ok then
		cx:toast("warning", "Could not split tab", tostring(moved))
		return
	end
	if moved == false then
		cx:toast("info", "Could not move tab", projName)
		return
	end
	refreshSidebar(cx, true)
end

local function closeProjectSession(cx: WindowCx, project: Project)
	local host = project.host or "local"
	local existing = findSessionByName(cx, project.name, nil)
	if not existing and host ~= "local" then
		existing = findSessionByName(cx, host .. "/" .. project.name, nil)
	end
	if not existing then
		return
	end
	if existing.locked then
		pcall(function()
			cx.sessions:unlock(existing.id)
		end)
	end
	cx.sessions:close(existing.id)
	refreshSidebar(cx)
end

-- Interactive Group & Project Management flows
local function promptNewGroup(cx: WindowCx, assignProjectIdx: number?)
	cx:prompt({
		placeholder = "New group name (e.g. Research, Infra, Clients)",
		icon = "folder-plus",
		action = "create group",
	}):next(function(name, _err, cx1)
		if not name or not cx1 then
			return
		end
		local trimmed = name:match("^%s*(.-)%s*$") or ""
		if trimmed == "" then
			return
		end
		local colorItems = {}
		for _, c in COLOR_CHOICES do
			table.insert(colorItems, {
				label = c.label,
				detail = "Accent dot & monogram tint",
				icon = "tag",
				colorId = c.id,
			})
		end
		cx1:pick({
			items = colorItems,
			placeholder = "Color for \"" .. trimmed .. "\"",
			icon = "palette",
			action = "choose color",
		}):next(function(choice, _err2, cx2)
			if not cx2 then
				return
			end
			local color = if choice and type(choice.colorId) == "string" then choice.colorId else "blue"
			local store = loadStore()
			local gid = generateGroupId(store.groups, trimmed)
			table.insert(store.groups, {
				id = gid,
				name = trimmed,
				color = color,
			})
			if assignProjectIdx and store.projects[assignProjectIdx] then
				store.projects[assignProjectIdx].group = gid
			end
			saveStore(store)
			-- Switch to Group view so the user immediately sees the new group
			if scope == "all" and viewMode ~= "group" then
				viewMode = "group"
				kvSet("view_mode", viewMode)
			end
			collapsedSections["grp:" .. gid] = nil
			saveCollapsed()
			refreshSidebar(cx2, true)
			cx2:toast("success", "Group created", trimmed)
		end)
	end)
end

local function promptRenameGroup(cx: WindowCx, groupId: string)
	local store = loadStore()
	local g = findGroupById(store, groupId)
	if not g then
		return
	end
	cx:prompt({
		value = g.name,
		placeholder = "Rename group",
		icon = "pen",
		action = "rename",
	}):next(function(name, _err, cx1)
		if not name or not cx1 then
			return
		end
		local trimmed = name:match("^%s*(.-)%s*$") or ""
		if trimmed == "" then
			return
		end
		local fresh = loadStore()
		local fg = findGroupById(fresh, groupId)
		if not fg then
			return
		end
		fg.name = trimmed
		saveStore(fresh)
		refreshSidebar(cx1, true)
	end)
end

local function promptRecolorGroup(cx: WindowCx, groupId: string)
	local store = loadStore()
	local g = findGroupById(store, groupId)
	if not g then
		return
	end
	local items = {}
	for _, c in COLOR_CHOICES do
		table.insert(items, {
			label = c.label,
			icon = "tag",
			current = (sanitizeColor(g.color) == c.id),
			colorId = c.id,
		})
	end
	cx:pick({
		items = items,
		placeholder = "Color for \"" .. g.name .. "\"",
		icon = "palette",
		action = "set color",
	}):next(function(choice, _err, cx1)
		if not choice or not cx1 or type(choice.colorId) ~= "string" then
			return
		end
		local fresh = loadStore()
		local fg = findGroupById(fresh, groupId)
		if not fg then
			return
		end
		fg.color = choice.colorId
		saveStore(fresh)
		refreshSidebar(cx1, true)
	end)
end

local function moveGroupOrder(cx: WindowCx, groupId: string, delta: number)
	local store = loadStore()
	local _, idx = findGroupById(store, groupId)
	if not idx then
		return
	end
	local target = idx + delta
	if target < 1 or target > #store.groups then
		return
	end
	local tmp = store.groups[idx]
	store.groups[idx] = store.groups[target]
	store.groups[target] = tmp
	saveStore(store)
	refreshSidebar(cx, true)
end

local function deleteGroup(cx: WindowCx, groupId: string)
	local store = loadStore()
	local g, idx = findGroupById(store, groupId)
	if not g or not idx then
		return
	end
	local name = g.name
	table.remove(store.groups, idx)
	for _, p in store.projects do
		if p.group == groupId then
			p.group = nil
		end
	end
	saveStore(store)
	refreshSidebar(cx, true)
	cx:toast("info", "Group removed", "\"" .. name .. "\" projects moved to Ungrouped")
end

local function promptConfirmDeleteGroup(cx: WindowCx, groupId: string)
	local store = loadStore()
	local g = findGroupById(store, groupId)
	if not g then
		return
	end
	local count = 0
	for _, p in store.projects do
		if p.group == groupId then
			count += 1
		end
	end
	local detail = if count > 0
		then tostring(count) .. " projects stay intact (moved to Ungrouped)"
		else "Empty group"
	cx:pick({
		items = {
			{ label = "Delete group \"" .. g.name .. "\"", detail = detail, icon = "trash", act = "yes" },
			{ label = "Cancel", detail = "Keep group unchanged", icon = "x", act = "no" },
		},
		placeholder = "Delete group \"" .. g.name .. "\"?",
		icon = "trash",
		action = "confirm",
	}):next(function(choice, _err, cx1)
		if choice and cx1 and choice.act == "yes" then
			deleteGroup(cx1, groupId)
		end
	end)
end

local function promptDeleteGroupPicker(cx: WindowCx)
	local store = loadStore()
	if #store.groups == 0 then
		cx:toast("info", "No custom groups", "Create a group first with + → New group…")
		return
	end
	local items = {}
	for _, g in store.groups do
		local count = 0
		for _, p in store.projects do
			if p.group == g.id then
				count += 1
			end
		end
		table.insert(items, {
			label = g.name,
			detail = tostring(count) .. " projects (kept in Ungrouped)",
			icon = "trash",
			groupId = g.id,
		})
	end
	cx:pick({
		items = items,
		placeholder = "Delete which group?",
		icon = "trash",
		action = "delete group",
	}):next(function(choice, _err, cx1)
		if choice and cx1 and type(choice.groupId) == "string" then
			deleteGroup(cx1, choice.groupId)
		end
	end)
end

local function moveProjectToGroup(cx: WindowCx, projIdx: number, groupId: string?)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	if groupId and groupId ~= "" then
		p.group = groupId
	else
		p.group = nil
	end
	saveStore(store)
	refreshSidebar(cx, true)
end

local function promptMoveProjectGroup(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	local items: { any } = {}
	for _, g in store.groups do
		table.insert(items, {
			label = g.name,
			icon = "folder",
			current = (p.group == g.id),
			kind = "existing",
			groupId = g.id,
		})
	end
	table.insert(items, {
		label = "Ungrouped",
		detail = "No custom group",
		icon = "minus",
		current = (p.group == nil or p.group == ""),
		kind = "none",
	})
	table.insert(items, {
		label = "+ New group…",
		detail = "Create a group and move \"" .. p.name .. "\" into it",
		icon = "folder-plus",
		kind = "create",
	})
	cx:pick({
		items = items,
		placeholder = "Move \"" .. p.name .. "\" to group…",
		icon = "folder-go",
		action = "move",
	}):next(function(choice, _err, cx1)
		if not choice or not cx1 then
			return
		end
		if choice.kind == "existing" and type(choice.groupId) == "string" then
			moveProjectToGroup(cx1, projIdx, choice.groupId)
		elseif choice.kind == "none" then
			moveProjectToGroup(cx1, projIdx, nil)
		elseif choice.kind == "create" then
			promptNewGroup(cx1, projIdx)
		end
	end)
end

local function promptNewProject(cx: WindowCx, defaultGroupId: string?)
	local hosts = collectHosts(loadStore(), cx)
	local hostItems = {}
	for _, h in hosts do
		table.insert(hostItems, {
			label = if h.id == "local" then "Local (This computer)" else h.id,
			detail = if h.id == "local" then "Windows filesystem" else "Remote SSH host",
			icon = if h.id == "local" then "monitor" else "server",
			hostId = h.id,
		})
	end
	table.insert(hostItems, {
		label = "+ Other SSH host…",
		detail = "Enter SSH alias or IP",
		icon = "globe",
		hostId = "__custom__",
	})

	local function askPathAndSave(cxA: WindowCx, hostId: string, sshTarget: string?)
		local placeholder = if hostId == "local"
			then "Folder path (e.g. C:\\Users\\you\\Projects\\app)"
			else "Remote folder path (e.g. /home/you/project)"
		cxA:prompt({
			placeholder = placeholder,
			icon = "folder",
			action = "next",
		}):next(function(path, _errP, cxB)
			if not path or not cxB then
				return
			end
			local cleanPath = path:match("^%s*(.-)%s*$") or ""
			if cleanPath == "" then
				return
			end
			local baseName = cleanPath:match("([^\\/]+)[\\/]?$") or cleanPath
			cxB:prompt({
				value = baseName,
				placeholder = "Display name",
				icon = "tag",
				action = "add project",
			}):next(function(name, _errN, cxC)
				if not name or not cxC then
					return
				end
				local cleanName = name:match("^%s*(.-)%s*$") or ""
				if cleanName == "" then
					cleanName = baseName
				end
				local store = loadStore()
				table.insert(store.projects, {
					id = generateProjectId(store.projects, cleanName),
					name = cleanName,
					host = hostId,
					ssh = sshTarget,
					cwd = cleanPath,
					group = if defaultGroupId and defaultGroupId ~= "" then defaultGroupId else nil,
					source = "custom",
				})
				saveStore(store)
				refreshSidebar(cxC, true)
				cxC:toast("success", "Project added", cleanName .. " (" .. hostId .. ")")
			end)
		end)
	end

	cx:pick({
		items = hostItems,
		placeholder = "Where does the project live?",
		icon = "server",
		action = "choose host",
	}):next(function(choice, _err, cx1)
		if not choice or not cx1 or type(choice.hostId) ~= "string" then
			return
		end
		if choice.hostId == "__custom__" then
			cx1:prompt({
				placeholder = "SSH host alias or address (e.g. gpu-box or user@host)",
				icon = "globe",
				action = "next",
			}):next(function(hName, _errH, cx2)
				if not hName or not cx2 then
					return
				end
				local cleanHost = hName:match("^%s*(.-)%s*$") or ""
				if cleanHost == "" then
					return
				end
				askPathAndSave(cx2, cleanHost, cleanHost)
			end)
		else
			local sshAddr: string? = if choice.hostId ~= "local" then choice.hostId else nil
			askPathAndSave(cx1, choice.hostId, sshAddr)
		end
	end)
end

local function promptRecolorProject(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	local items: { any } = {
		{
			label = "Auto (unique color)",
			detail = "Automatically assign a distinct hue",
			icon = "sparkle",
			current = (p.color == nil or p.color == ""),
			colorId = "__auto__",
		},
	}
	for _, c in COLOR_CHOICES do
		table.insert(items, {
			label = c.label,
			icon = "tag",
			current = (p.color == c.id),
			colorId = c.id,
		})
	end
	cx:pick({
		items = items,
		placeholder = "Color for \"" .. p.name .. "\"",
		icon = "palette",
		action = "set color",
	}):next(function(choice, _err, cx1)
		if not choice or not cx1 or type(choice.colorId) ~= "string" then
			return
		end
		local fresh = loadStore()
		local fp = fresh.projects[projIdx]
		if not fp then
			return
		end
		fp.color = if choice.colorId == "__auto__" then nil else choice.colorId
		saveStore(fresh)
		refreshSidebar(cx1, true)
	end)
end

local function promptRenameProject(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	cx:prompt({
		value = p.name,
		placeholder = "Project display name",
		icon = "pen",
		action = "rename",
	}):next(function(name, _err, cx1)
		if not name or not cx1 then
			return
		end
		local trimmed = name:match("^%s*(.-)%s*$") or ""
		if trimmed == "" then
			return
		end
		local fresh = loadStore()
		if not fresh.projects[projIdx] then
			return
		end
		fresh.projects[projIdx].name = trimmed
		saveStore(fresh)
		refreshSidebar(cx1, true)
	end)
end

local function removeProject(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	local name = p.name
	table.remove(store.projects, projIdx)
	saveStore(store)
	refreshSidebar(cx, true)
	cx:toast("info", "Project removed from list", name)
end

local function promptConfirmRemoveProject(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	cx:pick({
		items = {
			{ label = "Remove \"" .. p.name .. "\" from list", detail = "Files & running terminals stay untouched", icon = "trash", act = "yes" },
			{ label = "Cancel", detail = "Keep project in list", icon = "x", act = "no" },
		},
		placeholder = "Remove \"" .. p.name .. "\"?",
		icon = "trash",
		action = "confirm",
	}):next(function(choice, _err, cx1)
		if choice and cx1 and choice.act == "yes" then
			removeProject(cx1, projIdx)
		end
	end)
end

local function togglePinProject(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	p.pinned = not (p.pinned == true)
	saveStore(store)
	refreshSidebar(cx, true)
end

local function setAllSectionsCollapsed(cx: WindowCx, collapsed: boolean)
	local store = loadStore()
	if not collapsed then
		table.clear(collapsedSections)
	else
		collapsedSections["host:local"] = true
		for _, h in collectHosts(store, cx) do
			collapsedSections["host:" .. h.id] = true
		end
		for _, g in store.groups do
			collapsedSections["grp:" .. g.id] = true
		end
		collapsedSections["grp:__none__"] = true
	end
	saveCollapsed()
	refreshSidebar(cx, true)
end

local function openProjectsFile(cx: WindowCx)
	local p = tern.plugin.dir .. "\\projects.json"
	cx.docs:open(p)
end

local function schedulePoll()
	tern.timer(2000, function(cx)
		if cx and mounted then
			refreshSidebar(cx)
		end
		schedulePoll()
	end)
end

local function handleEvent(ev: PaneEvent, evCx: WindowCx)
	-- Live GPU-composited preview resize events from right Files pane drag grip
	if ev.ev == "ft_preview" then
		local dxStr, wStr = string.match(ev.value or "", "^(-?%d+):(%d+)$")
		local dx = if dxStr then tonumber(dxStr) else nil
		local w = if wStr then tonumber(wStr) else nil
		if dx and w then
			applyFtPreviewCss(dx, w)
		end
		return
	elseif ev.ev == "ft_resize_end" then
		clearFtPreviewCss()
		local w = tonumber(ev.value)
		if w then
			applyFtWidthCss(w)
			kvSet("ft_width", ftWidth)
			refreshSidebar(evCx, true)
		end
		return
	elseif ev.ev == "ft_reset" then
		clearFtPreviewCss()
		applyFtWidthCss(DEFAULT_FT_WIDTH)
		kvSet("ft_width", DEFAULT_FT_WIDTH)
		refreshSidebar(evCx, true)
		return
	-- Live GPU-composited preview resize events from left sidebar drag grip
	elseif ev.ev == "sb_preview" then
		local dxStr, wStr = string.match(ev.value or "", "^(-?%d+):(%d+)$")
		local dx = if dxStr then tonumber(dxStr) else nil
		local w = if wStr then tonumber(wStr) else nil
		if dx and w then
			applySbPreviewCss(dx, w)
		end
		return
	elseif ev.ev == "sb_resize_end" then
		clearSbPreviewCss()
		local w = tonumber(ev.value)
		if w then
			applySbWidthCss(w)
			kvSet("sb_width", sbWidth)
			refreshSidebar(evCx, true)
		end
		return
	elseif ev.ev == "sb_reset" then
		clearSbPreviewCss()
		applySbWidthCss(DEFAULT_SB_WIDTH)
		kvSet("sb_width", DEFAULT_SB_WIDTH)
		refreshSidebar(evCx, true)
		return
	-- Live GPU-composited vertical resize events for Projects panel top divider
	elseif ev.ev == "sp_preview" then
		local syStr, dyStr = string.match(ev.value or "", "^(-?%d+):(-?%d+)$")
		local sy = if syStr then tonumber(syStr) else nil
		local dy = if dyStr then tonumber(dyStr) else nil
		if sy and dy then
			applyPanelPreviewCss(sy, dy)
		end
		return
	elseif ev.ev == "sp_resize_end" then
		clearPanelPreviewCss()
		local topY = tonumber(ev.value)
		if topY then
			if panelCollapsed then
				panelCollapsed = false
				kvSet("panel_collapsed", false)
			end
			applyPanelHeightCss(topY)
			kvSet("panel_top_px", panelTopPx)
			refreshSidebar(evCx, true)
		end
		return
	elseif ev.ev == "sp_reset" then
		clearPanelPreviewCss()
		panelCollapsed = false
		kvSet("panel_collapsed", false)
		applyPanelHeightCss(nil)
		kvSet("panel_top_px", nil)
		refreshSidebar(evCx, true)
		return
	end

	-- Search input updates
	if ev.key == "search_input" and ev.ev == "input" then
		searchQuery = ev.value or ""
		refreshSidebar(evCx, true)
		return
	end

	-- Drag-and-drop: project onto group header, OR nested tab onto 4-way/center split overlay
	if ev.ev == "drop" and type(ev.value) == "string" then
		local payload = ev.value:match("^([^\t]+)") or ""
		local dirMap: { [string]: string } = {
			dz_left = "left",
			dz_right = "right",
			dz_up = "up",
			dz_down = "down",
			dz_center = "swap",
		}
		local splitDir = dirMap[ev.key]
		if splitDir then
			local pIdxStr, paneStr, tabStr = string.match(payload, "^tab:(%d+):(%d+):(%d+)$")
			local pIdx = if pIdxStr then tonumber(pIdxStr) else nil
			local paneId = if paneStr then tonumber(paneStr) else nil
			local tabId = if tabStr then tonumber(tabStr) else nil
			if pIdx and paneId and tabId then
				splitTabByDrag(evCx, pIdx, paneId, tabId, splitDir)
			end
			return
		end

		local idxStr = string.match(payload, "^proj:(%d+)$")
		local projIdx = if idxStr then tonumber(idxStr) else nil
		if projIdx then
			local targetGid = string.match(ev.key, "^mbar_grp:(.+)$")
			if targetGid then
				if targetGid == "__none__" then
					moveProjectToGroup(evCx, projIdx, nil)
				else
					moveProjectToGroup(evCx, projIdx, targetGid)
				end
			end
		end
		return
	end

	-- Host/Menu actions from ui.menu
	if ev.ev == "menu" and type(ev.value) == "string" and ev.value ~= "" then
		-- Header Add menu
		if ev.value == "add:project" then
			promptNewProject(evCx, nil)
			return
		elseif ev.value == "add:group" then
			promptNewGroup(evCx, nil)
			return
		-- Header More menu
		elseif ev.value == "view:toggle" then
			viewMode = if viewMode == "host" then "group" else "host"
			kvSet("view_mode", viewMode)
			refreshSidebar(evCx, true)
			return
		elseif ev.value == "view:host" then
			viewMode = "host"
			kvSet("view_mode", viewMode)
			refreshSidebar(evCx, true)
			return
		elseif ev.value == "view:group" then
			viewMode = "group"
			kvSet("view_mode", viewMode)
			refreshSidebar(evCx, true)
			return
		elseif ev.value == "sec:expandall" then
			setAllSectionsCollapsed(evCx, false)
			return
		elseif ev.value == "sec:collapseall" then
			setAllSectionsCollapsed(evCx, true)
			return
		elseif ev.value == "app:resetheight" then
			clearPanelPreviewCss()
			panelCollapsed = false
			kvSet("panel_collapsed", false)
			applyPanelHeightCss(nil)
			kvSet("panel_top_px", nil)
			refreshSidebar(evCx, true)
			return
		elseif ev.value == "app:resetsbwidth" then
			clearSbPreviewCss()
			applySbWidthCss(DEFAULT_SB_WIDTH)
			kvSet("sb_width", DEFAULT_SB_WIDTH)
			refreshSidebar(evCx, true)
			return
		elseif ev.value == "app:toggleprefix" then
			stripPrefixes = not stripPrefixes
			kvSet("strip_prefixes", stripPrefixes)
			refreshSidebar(evCx, true)
			return
		elseif ev.value == "app:togglesort" then
			sortMode = if sortMode == "status" then "manual" else "status"
			kvSet("sort_mode", sortMode)
			refreshSidebar(evCx, true)
			return
		elseif ev.value == "app:edit" then
			openProjectsFile(evCx)
			return
		elseif ev.value == "grp:deletepick" then
			promptDeleteGroupPicker(evCx)
			return
		end

		-- Nested child tab actions: "ch:<act>:..."
		local chFocusProj, chFocusPane, chFocusTab = string.match(ev.value, "^ch:focus:(%d+):(%d+):(%d+)$")
		if chFocusProj and chFocusPane and chFocusTab then
			local pIdx = tonumber(chFocusProj)
			local paneId = tonumber(chFocusPane)
			local tabId = tonumber(chFocusTab)
			local store = loadStore()
			if pIdx and paneId and store.projects[pIdx] then
				unreadDonePanes[paneId] = nil
				focusProjectPane(evCx, store.projects[pIdx], paneId)
			end
			return
		end
		local chRenProj, chRenTab = string.match(ev.value, "^ch:rename:(%d+):(%d+)$")
		if chRenProj and chRenTab then
			promptRenameTab(evCx, tonumber(chRenProj), tonumber(chRenTab) :: number)
			return
		end
		local chClrProj, chClrTab = string.match(ev.value, "^ch:clearname:(%d+):(%d+)$")
		if chClrProj and chClrTab then
			applyTabName(evCx, tonumber(chClrProj), tonumber(chClrTab) :: number, nil)
			return
		end
		local chClsProj, chClsPane, chClsTab = string.match(ev.value, "^ch:close:(%d+):(%d+):(%d+)$")
		if chClsProj and chClsPane and chClsTab then
			promptConfirmCloseTab(evCx, tonumber(chClsProj), tonumber(chClsPane) :: number, tonumber(chClsTab) :: number)
			return
		end

		-- Group menu actions: "grp:<act>:<groupId>"
		local gAct, gId = string.match(ev.value, "^grp:(%a+):(.+)$")
		if gAct and gId then
			if gAct == "rename" then
				promptRenameGroup(evCx, gId)
			elseif gAct == "color" then
				promptRecolorGroup(evCx, gId)
			elseif gAct == "up" then
				moveGroupOrder(evCx, gId, -1)
			elseif gAct == "down" then
				moveGroupOrder(evCx, gId, 1)
			elseif gAct == "addproj" then
				promptNewProject(evCx, if gId == "__none__" then nil else gId)
			elseif gAct == "delete" then
				promptConfirmDeleteGroup(evCx, gId)
			end
			return
		end

		-- Project menu actions: "proj:<act>:<idx>"
		local act, idxStr = string.match(ev.value, "^(%a+):(%d+)$")
		local idx = if idxStr then tonumber(idxStr) else nil
		local store = loadStore()
		local proj = if idx then store.projects[idx] else nil
		if proj and idx then
			if act == "open" then
				openProject(evCx, proj, false)
			elseif act == "newtab" then
				openProject(evCx, proj, true)
			elseif act == "move" then
				promptMoveProjectGroup(evCx, idx)
			elseif act == "color" then
				promptRecolorProject(evCx, idx)
			elseif act == "pin" then
				togglePinProject(evCx, idx)
			elseif act == "rename" then
				promptRenameProject(evCx, idx)
			elseif act == "copy" then
				evCx:copy(proj.cwd)
				evCx:toast("info", "Copied path", proj.cwd)
			elseif act == "remove" then
				promptConfirmRemoveProject(evCx, idx)
			elseif act == "close" then
				closeProjectSession(evCx, proj)
			end
		end
		return
	end

	-- Confirmed destructive action forwarded from persistent confirm_host anchor
	if ev.ev == "confirm_exec" and type(ev.value) == "string" then
		local gId = string.match(ev.value, "^delgrp:(.+)$")
		if gId then
			deleteGroup(evCx, gId)
			return
		end
		local pIdxStr = string.match(ev.value, "^remproj:(%d+)$")
		if pIdxStr then
			local idx = tonumber(pIdxStr)
			if idx then
				removeProject(evCx, idx)
			end
			return
		end
		return
	end

	if ev.ev ~= "click" then
		return
	end

	-- Header controls
	if ev.key == "btn_collapse" or ev.key == "head_chev" or ev.key == "head_title" or ev.key == "head_summary" then
		panelCollapsed = not panelCollapsed
		kvSet("panel_collapsed", panelCollapsed)
		refreshSidebar(evCx, true)
		return
	elseif ev.key == "btn_search" then
		searchOpen = not searchOpen
		if not searchOpen then
			searchQuery = ""
		end
		refreshSidebar(evCx, true)
		return
	elseif ev.key == "search_clear" then
		searchQuery = ""
		refreshSidebar(evCx, true)
		return
	elseif ev.key == "btn_active" then
		activeOnly = not activeOnly
		kvSet("active_only", activeOnly)
		refreshSidebar(evCx, true)
		return
	elseif ev.key == "btn_viewmode" or ev.key == "foot_mode" then
		viewMode = if viewMode == "host" then "group" else "host"
		kvSet("view_mode", viewMode)
		refreshSidebar(evCx, true)
		return
	elseif ev.key == "ft_warn" then
		jumpNextAttention(evCx)
		return
	end

	-- Segmented scope switcher: "seg:<hostId>"
	local segId = string.match(ev.key, "^seg:(.+)$")
	if segId then
		scope = segId
		kvSet("scope", scope)
		refreshSidebar(evCx, true)
		return
	end

	-- Section collapse toggle: "mbar_<key>" (where key is "host:<id>" or "grp:<id>")
	local secKey = string.match(ev.key, "^mbar_(.+)$")
	if secKey then
		if collapsedSections[secKey] then
			collapsedSections[secKey] = nil
		else
			collapsedSections[secKey] = true
		end
		saveCollapsed()
		refreshSidebar(evCx, true)
		return
	end

	-- Quick "+" new tab on project row
	local plusIdxStr = string.match(ev.key, "^plus_(%d+)$")
	if plusIdxStr then
		local idx = tonumber(plusIdxStr)
		local store = loadStore()
		if idx and store.projects[idx] then
			openProject(evCx, store.projects[idx], true)
		end
		return
	end

	-- Nested live tab/agent click
	local chProjStr, chPaneStr = string.match(ev.key, "^ch_(%d+)_(%d+)_%d+$")
	if chProjStr and chPaneStr then
		local pIdx = tonumber(chProjStr)
		local paneId = tonumber(chPaneStr)
		local store = loadStore()
		if pIdx and paneId and store.projects[pIdx] then
			focusProjectPane(evCx, store.projects[pIdx], paneId)
		end
		return
	end

	-- Project row click
	local projIdxStr = string.match(ev.key, "^proj_(%d+)$")
	if projIdxStr then
		local idx = tonumber(projIdxStr)
		local store = loadStore()
		if idx and store.projects[idx] then
			openProject(evCx, store.projects[idx], false)
		end
		return
	end
end

local function mountSidebar(cx: WindowCx)
	applyFtWidthCss(ftWidth)
	applySbWidthCss(sbWidth)
	applyPanelHeightCss(panelTopPx)
	unlockProjectSessions(cx)
	if mounted then
		refreshSidebar(cx)
		return
	end
	mounted = true
	local initialModel = buildModel(cx)
	lastModelSig = tern.json.encode(initialModel)
	tern.ui.mount(MOUNT_ID, {
		ui = "sidebar",
		slot = "sidebar.panel",
		model = initialModel,
		event = handleEvent,
		closed = function()
			mounted = false
		end,
	})
end

tern.on("window_start", function(cx)
	mountSidebar(cx)
end)

tern.timer(80, function(cx)
	if cx and not mounted then
		mountSidebar(cx)
	end
end)

schedulePoll()

for _, evName in { "focus", "pane_created", "pane_closed", "tab_created", "tab_closed", "command_started", "command_finished", "title" } do
	tern.on(evName :: any, function(_ev, cx)
		refreshSidebar(cx)
	end)
end

-- Commands & shortcuts
tern.command({
	id = "open",
	title = "Open project…",
	icon = "folder",
	keys = { "ctrl+alt+p" },
	run = function(cx)
		local model = buildModel(cx)
		local store = loadStore()
		if #store.projects == 0 then
			cx:toast("warning", "No projects configured", "Use + → New project… to add one")
			return
		end
		local items = {}
		for _, v in model.projects do
			local badge = if v.state == "waiting"
				then "[Needs you] "
				elseif v.state == "working" then "[working] "
				elseif v.state == "idle" then "[open] "
				else ""
			local groupLabel = if v.groupName ~= "" then v.groupName else (if v.host == "local" then "Local" else v.host)
			table.insert(items, {
				label = v.name,
				detail = badge .. v.host .. " · " .. v.shortPath,
				group = groupLabel,
				icon = if v.host == "local" then "folder" else "server",
				current = v.selected,
				index = v.index,
			})
		end
		cx:pick({
			items = items,
			placeholder = "Jump to project…",
			icon = "folder",
			action = "open",
		}):next(function(choice, _err, freshCx)
			if choice and freshCx and type(choice.index) == "number" then
				local p = store.projects[choice.index]
				if p then
					openProject(freshCx, p, false)
				end
			end
		end)
	end,
})

tern.command({
	id = "new-group",
	title = "New project group…",
	icon = "folder-plus",
	run = function(cx)
		promptNewGroup(cx, nil)
	end,
})

tern.command({
	id = "delete-group",
	title = "Delete project group…",
	icon = "trash",
	run = function(cx)
		promptDeleteGroupPicker(cx)
	end,
})

tern.command({
	id = "new-project",
	title = "Add project…",
	icon = "plus",
	run = function(cx)
		promptNewProject(cx, nil)
	end,
})

tern.command({
	id = "toggle-view",
	title = "Toggle dashboard view (By host / By group)",
	icon = "layers",
	run = function(cx)
		viewMode = if viewMode == "host" then "group" else "host"
		kvSet("view_mode", viewMode)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "next-attention",
	title = "Next agent needing attention",
	icon = "bell",
	keys = { "alt+shift+n" },
	run = function(cx)
		jumpNextAttention(cx)
	end,
})

tern.command({
	id = "toggle-sort",
	title = "Toggle project sort (Status / Manual)",
	icon = "sort",
	run = function(cx)
		sortMode = if sortMode == "status" then "manual" else "status"
		kvSet("sort_mode", sortMode)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "toggle-strip-prefixes",
	title = "Toggle stripping title prefixes (e.g. HYUN:)",
	icon = "type",
	run = function(cx)
		stripPrefixes = not stripPrefixes
		kvSet("strip_prefixes", stripPrefixes)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "sidebar-wider",
	title = "Projects sidebar: Wider (+24px)",
	icon = "sidebar",
	run = function(cx)
		applySbWidthCss(sbWidth + 24)
		kvSet("sb_width", sbWidth)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "sidebar-narrower",
	title = "Projects sidebar: Narrower (-24px)",
	icon = "sidebar",
	run = function(cx)
		applySbWidthCss(sbWidth - 24)
		kvSet("sb_width", sbWidth)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "sidebar-reset-width",
	title = "Projects sidebar: Reset width (236px)",
	icon = "sidebar",
	run = function(cx)
		applySbWidthCss(DEFAULT_SB_WIDTH)
		kvSet("sb_width", DEFAULT_SB_WIDTH)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "files-wider",
	title = "Files pane: Wider (+32px)",
	icon = "dock-right",
	keys = { "alt+shift+]" },
	run = function(cx)
		applyFtWidthCss(ftWidth + 32)
		kvSet("ft_width", ftWidth)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "files-narrower",
	title = "Files pane: Narrower (-32px)",
	icon = "dock-right",
	keys = { "alt+shift+[" },
	run = function(cx)
		applyFtWidthCss(ftWidth - 32)
		kvSet("ft_width", ftWidth)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "files-reset-width",
	title = "Files pane: Reset width (272px)",
	icon = "dock-right",
	run = function(cx)
		applyFtWidthCss(DEFAULT_FT_WIDTH)
		kvSet("ft_width", DEFAULT_FT_WIDTH)
		refreshSidebar(cx, true)
	end,
})

tern.command({
	id = "toggle-sidebar",
	title = "Toggle projects dashboard",
	icon = "sidebar",
	run = function(cx)
		if mounted then
			tern.ui.unmount(MOUNT_ID)
			mounted = false
		else
			mountSidebar(cx)
		end
	end,
})

tern.command({
	id = "edit",
	title = "Edit projects list (projects.json)",
	icon = "file",
	run = function(cx)
		openProjectsFile(cx)
	end,
})
