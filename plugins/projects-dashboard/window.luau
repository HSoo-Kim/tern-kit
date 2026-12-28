--!strict
-- Projects Dashboard plugin for Tern (v1.3.11):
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
	isSplit: boolean?,
}

type TopTabView = {
	id: number,
	position: number,
	paneId: number,
	paneCount: number,
	label: string,
	fullLabel: string,
	kind: string,
	state: ItemState,
	shown: boolean,
	done: boolean,
	isRenamed: boolean,
}

type ActiveSessionView = {
	id: number,
	name: string,
	color: string,
	projIdx: number?,
	tabs: { TopTabView },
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
local GIT_TTL_MS = 60000
local POLL_MS = 4000
local STORE_CACHE_MS = 5000

local mounted = false
local userHidden = false
local windowStarted = false
local startupSettleUntil = tern.now() + 5000
local remountScheduled = false
local remountAttempts = 0
local mountGen = 0
local MAX_REMOUNT_ATTEMPTS = 5
local lastModelSig = ""
local lastBuiltModel: any = nil
local refreshScheduled = false
local refreshGen = 0
local refreshDueAt = 0
local pendingForce = false
local cachedStore: Store? = nil
local cachedStoreAt = 0
local cachedColors: { [number]: string }? = nil
local shortPathCache: { [string]: string } = {}
local envUserProfile = tern.getenv("USERPROFILE") or ""
local envHome = tern.getenv("HOME") or ""
local envUserProfileEsc = if envUserProfile ~= "" then envUserProfile:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1") else ""
local envHomeEsc = if envHome ~= "" then envHome:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1") else ""
local refreshSidebar: (cx: WindowCx, force: boolean?) -> ()
local scheduleRefresh: (delayMs: number?, force: boolean?) -> ()
local mountSidebar: (cx: WindowCx) -> ()

local function optStr(v: any): string?
	if type(v) == "string" and v ~= "" then
		return v
	end
	return nil
end

-- Live pane transition & attention tracking (keyed by pane ID so split tabs track each block independently)
-- paneStateSince stores Unix epoch seconds (os.time()) so elapsed times survive window close/reopen.
local lastPaneState: { [number]: ItemState } = {}
local paneStateSince: { [number]: number } = {}
local lastPanePid: { [number]: number } = {}
local unreadDonePanes: { [number]: boolean } = {}
local paneStateDirty = false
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

local rawCollapsedProjects = kvGet("collapsed_projects")
local collapsedProjects: { [string]: boolean } = {}
if type(rawCollapsedProjects) == "table" then
	for k, v in rawCollapsedProjects do
		if type(k) == "string" and v == true then
			collapsedProjects[k] = true
		end
	end
end

local function projectFoldKey(p: Project): string
	if p.id and p.id ~= "" then
		return "id:" .. p.id
	end
	return (p.host or "local") .. ":" .. p.cwd .. ":" .. p.name
end

local function toggleProjectFold(p: Project)
	local fk = projectFoldKey(p)
	if collapsedProjects[fk] then
		collapsedProjects[fk] = nil
	else
		collapsedProjects[fk] = true
	end
	kvSet("collapsed_projects", collapsedProjects)
	scheduleRefresh(16, true)
end

-- Restore persisted per-pane state timestamps (Unix epoch seconds) across window restarts
local MAX_PANE_TIME_AGE_SEC = 7 * 86400
local rawPaneTimes = kvGet("pane_state_times")
if type(rawPaneTimes) == "table" then
	local initNow = os.time()
	for k, v in rawPaneTimes do
		local pid = tonumber(k)
		if pid and type(v) == "table" then
			local st = v.s
			local ts = v.t
			if (st == "idle" or st == "working" or st == "waiting")
				and type(ts) == "number"
				and ts > 0
				and ts <= initNow
				and (initNow - ts) <= MAX_PANE_TIME_AGE_SEC
			then
				lastPaneState[pid] = st
				paneStateSince[pid] = ts
				if type(v.p) == "number" and v.p > 0 then
					lastPanePid[pid] = v.p
				end
				if v.d == true and st == "idle" then
					unreadDonePanes[pid] = true
				end
			end
		end
	end
end

local function savePaneStateTimes()
	local out: { [string]: { s: string, t: number, d: boolean?, p: number? } } = {}
	for pid, st in lastPaneState do
		local ts = paneStateSince[pid]
		if type(ts) == "number" and ts > 0 then
			local rec: { s: string, t: number, d: boolean?, p: number? } = { s = st, t = ts }
			if unreadDonePanes[pid] == true and st == "idle" then
				rec.d = true
			end
			local osPid = lastPanePid[pid]
			if type(osPid) == "number" and osPid > 0 then
				rec.p = osPid
			end
			out[tostring(pid)] = rec
		end
	end
	kvSet("pane_state_times", out)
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
		"html.tabs-v:has(aside#sidebar .ho-root) aside#sidebar > nav.tn-vt { flex: 1 1 0 !important; max-height: none !important; min-height: 44px !important; }\n"
			.. "html.tabs-v:has(aside#sidebar .ho-root) aside#sidebar > .plugin-mount:not(:has(.ho-root-collapsed)) { "
			.. "flex: 0 0 clamp(36px, calc(100vh - "
			.. tostring(clamped)
			.. "px - 10px), calc(100vh - 104px)) !important; "
			.. "height: clamp(36px, calc(100vh - "
			.. tostring(clamped)
			.. "px - 10px), calc(100vh - 104px)) !important; "
			.. "min-height: 0 !important; }\n"
			.. "html.tabs-v:has(aside#sidebar .ho-root) aside#sidebar > .plugin-mount:has(.ho-root-collapsed) { flex: none !important; height: auto !important; }"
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
	local cached = shortPathCache[path]
	if cached ~= nil then
		return cached
	end
	local s = path
	if envUserProfileEsc ~= "" then
		s = s:gsub("^" .. envUserProfileEsc .. "\\", "~\\")
	end
	if envHomeEsc ~= "" then
		s = s:gsub("^" .. envHomeEsc .. "/", "~/")
	end
	shortPathCache[path] = s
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

type ProjectRef = {
	id: string?,
	name: string,
	host: string,
	cwd: string,
}

local function makeProjectRef(p: Project): ProjectRef
	return {
		id = p.id,
		name = p.name,
		host = p.host or "local",
		cwd = p.cwd,
	}
end

local function resolveProjectIndex(store: Store, ref: ProjectRef): number?
	if ref.id and ref.id ~= "" then
		for i, p in store.projects do
			if p.id == ref.id then
				return i
			end
		end
	end
	for i, p in store.projects do
		if p.name == ref.name and (p.host or "local") == ref.host and p.cwd == ref.cwd then
			return i
		end
	end
	return nil
end

local function resolveProjectByToken(store: Store, token: string): (Project?, number?)
	local rawId = string.match(token, "^id:(.+)$")
	if rawId then
		for i, p in store.projects do
			if p.id == rawId then
				return p, i
			end
		end
		return nil, nil
	end
	local rawIdx = string.match(token, "^idx:(%d+)$")
	if rawIdx then
		local idx = tonumber(rawIdx)
		if idx and store.projects[idx] then
			return store.projects[idx], idx
		end
		return nil, nil
	end
	if string.match(token, "^%d+$") then
		local idx = tonumber(token)
		if idx and store.projects[idx] then
			return store.projects[idx], idx
		end
	end
	return nil, nil
end

local function parseStoreFromDisk(): (Store?, string?)
	local okEx, exists = pcall(tern.fs.exists, PROJECTS_FILE)
	if not okEx then
		return nil, "Could not stat " .. PROJECTS_FILE
	end
	if not exists then
		return { version = 2, groups = {}, projects = {} }, nil
	end
	local ok, raw = pcall(tern.fs.read, PROJECTS_FILE, 512 * 1024)
	if not ok or type(raw) ~= "string" then
		return nil, "Could not read " .. PROJECTS_FILE
	end
	local okDec, decoded = pcall(tern.json.decode, raw)
	if not okDec or type(decoded) ~= "table" then
		return nil, "Invalid JSON in " .. PROJECTS_FILE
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
	}, nil
end

local function loadStore(): Store
	local nowMs = tern.now()
	if cachedStore ~= nil and (nowMs - cachedStoreAt) < STORE_CACHE_MS then
		return cachedStore
	end
	local parsed, _err = parseStoreFromDisk()
	if parsed ~= nil then
		cachedStore = parsed
		cachedStoreAt = nowMs
		cachedColors = nil
		return parsed
	end
	-- Never cache a read/parse failure as an empty store
	if cachedStore ~= nil then
		return cachedStore
	end
	return { version = 2, groups = {}, projects = {} }
end

local function loadStoreFresh(cx: WindowCx?): Store?
	local parsed, err = parseStoreFromDisk()
	if parsed == nil then
		if cx then
			cx:toast("warning", "Cannot save projects", tostring(err))
		end
		return nil
	end
	return parsed
end

local function saveStore(store: Store, cx: WindowCx?): boolean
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
	local okWrite, errWrite = pcall(tern.fs.write, PROJECTS_FILE, tern.json.encode(payload, true))
	if not okWrite then
		tern.log.warn("projects-dashboard saveStore failed:", tostring(errWrite))
		if cx then
			cx:toast("warning", "Could not save projects", tostring(errWrite))
		end
		return false
	end
	cachedStore = nil
	cachedColors = nil
	return true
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
		local isPua = (cp >= 0xE000 and cp <= 0xF8FF)
			or (cp >= 0xF0000 and cp <= 0x10FFFF)
			or (cp >= 0x2800 and cp <= 0x28FF) -- braille spinners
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
	local agCmd = if ag then optStr(ag.command) else nil
	if agCmd then
		local cmd = cleanProgramName(agCmd)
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

local function buildSessionDetails(
	cx: WindowCx,
	curSessionId: number,
	allPanes: { PaneInfo },
	allAgents: { AgentBlock },
	allTabs: { TabInfo },
	focusedPane: number?,
	okAgents: boolean
): (
	{ [number]: { state: ItemState, hasDone: boolean, children: { ChildTabView } } },
	{ [number]: PaneInfo },
	{ [number]: AgentBlock }
)
	local bySession: { [number]: { state: ItemState, hasDone: boolean, children: { ChildTabView } } } = {}
	local paneById: { [number]: PaneInfo } = {}
	local panesByTab: { [number]: { number } } = {}
	local agentByPane: { [number]: AgentBlock } = {}

	for _, p in allPanes do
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
	for _, a in allAgents do
		agentByPane[a.pane] = a
	end

	local nowSec = os.time()
	local isSettling = (tern.now() < startupSettleUntil)
	local seenPaneIds: { [number]: boolean } = {}
	local rank: { [ItemState]: number } = { base = 0, idle = 1, working = 2, waiting = 3 }

	for _, t in allTabs do
		local entry = bySession[t.session]
		if not entry then
			entry = { state = "idle", hasDone = false, children = {} }
			bySession[t.session] = entry
		end

		-- Collect every tiled pane inside this tab in visual tree order.
		-- Avoid expensive cx.session:layout() IPC for single-pane tabs.
		local paneIds: { number } = {}
		if (t.panes or 1) > 1 then
			local okLay, lay = pcall(function()
				return cx.session:layout(t.id)
			end)
			if okLay and lay and lay.root then
				collectTreePanes(lay.root, paneIds)
			end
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
			local fallbackProg = (if pInfo then optStr(pInfo.program) else nil) or optStr(t.program) or ""
			local agCmd = if ag then optStr(ag.command) else nil
			local prog = cleanProgramName(agCmd or fallbackProg)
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

			-- Track state transitions per pane (persisted via os.time() so timers survive window close/reopen)
			local prev = lastPaneState[pid]
			local prevDone = (unreadDonePanes[pid] == true)
			local curPid: number? = if ag and type((ag :: any).pid) == "number" and (ag :: any).pid > 0
				then (ag :: any).pid
				else nil
			if not okAgents then
				-- Transient cx.agents:list() failure: never overwrite persisted state/timestamps or emit false Done
				if (prev == "working" or prev == "waiting") and st == "idle" then
					st = prev
				end
			elseif prev == nil then
				if not isSettling or st ~= "idle" then
					lastPaneState[pid] = st
					paneStateSince[pid] = nowSec
					if curPid then
						lastPanePid[pid] = curPid
					end
					paneStateDirty = true
				end
			elseif prev ~= st then
				if isSettling and (prev == "working" or prev == "waiting") and st == "idle" then
					-- Hold restored active state while agent list hydrates right after daemon attach
					st = prev
				else
					if (prev == "working" or prev == "waiting") and st == "idle" and not isFocused then
						unreadDonePanes[pid] = true
					end
					lastPaneState[pid] = st
					paneStateSince[pid] = nowSec
					lastPanePid[pid] = curPid
					paneStateDirty = true
				end
			else
				-- Guard against pane ID reuse after daemon/PC reboot via OS child PID (not pInfo.running.ms, which resets on window reattach)
				local savedSec = paneStateSince[pid]
				local ageSec = if savedSec then (nowSec - savedSec) else -1
				local savedPid = lastPanePid[pid]
				if savedSec == nil or ageSec < 0 or ageSec > MAX_PANE_TIME_AGE_SEC then
					paneStateSince[pid] = nowSec
					if curPid then
						lastPanePid[pid] = curPid
					end
					paneStateDirty = true
				elseif savedPid ~= nil and curPid ~= nil and savedPid ~= curPid then
					paneStateSince[pid] = nowSec
					lastPanePid[pid] = curPid
					paneStateDirty = true
				elseif savedPid == nil and curPid ~= nil then
					lastPanePid[pid] = curPid
					paneStateDirty = true
				end
			end
			if isFocused or (okAgents and (st == "working" or st == "waiting")) then
				unreadDonePanes[pid] = nil
			end
			if prevDone ~= (unreadDonePanes[pid] == true) then
				paneStateDirty = true
			end
			local isDone = (unreadDonePanes[pid] == true and st == "idle")

			local elapsed = ""
			local sinceMs = math.max(0, (nowSec - (paneStateSince[pid] or nowSec)) * 1000)
			if st == "working" then
				-- For agents, pInfo.running.ms is omp.exe uptime (and resets on window reattach); for plain shells take max to survive reattach
				local runMs = if not ag and pInfo and pInfo.running and pInfo.running.ms > 0
					then math.max(pInfo.running.ms, sinceMs)
					else sinceMs
				elapsed = formatElapsed(runMs)
			elseif st == "waiting" or isDone then
				elapsed = formatElapsed(sinceMs)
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
				isSplit = isSplit,
			})

			if isDone then
				entry.hasDone = true
			end
			if (rank[st] or 0) > (rank[entry.state] or 0) then
				entry.state = st
			end
		end
	end

	-- Prune closed panes only after startup settles with a complete snapshot
	if okAgents and not isSettling and #allTabs > 0 and #allPanes > 0 then
		for id, _ in lastPaneState do
			if not seenPaneIds[id] then
				lastPaneState[id] = nil
				paneStateSince[id] = nil
				lastPanePid[id] = nil
				unreadDonePanes[id] = nil
				paneStateDirty = true
			end
		end
	end

	if paneStateDirty then
		paneStateDirty = false
		savePaneStateTimes()
	end

	return bySession, paneById, agentByPane
end

local function findAnyRemoteHost(cx: WindowCx, hostName: string, sshAddr: string?, hostList: { ManagedHost }?): ManagedHost?
	local wantHost = hostName:lower()
	local wantSsh = (sshAddr or ""):lower()
	local list = hostList or cx.hosts:list()
	for _, h in list do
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

local function collectHosts(store: Store, cx: WindowCx, hostList: { ManagedHost }?): { HostInfo }
	local seen: { [string]: boolean } = { ["local"] = true }
	local hosts: { HostInfo } = {
		{ id = "local", label = "Local", connected = true, detail = "This computer", rttMs = nil },
	}
	local list = hostList or cx.hosts:list()
	for _, p in store.projects do
		local h = p.host or "local"
		if not seen[h] then
			seen[h] = true
			local mh = findAnyRemoteHost(cx, h, p.ssh, list)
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
				scheduleRefresh(120, false)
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

	-- Fetch session/pane/agent/tab/host snapshots once per model build (shared with activeSession)
	local allPanes = cx.session:panes()
	local allTabs = cx.session:tabs()
	local focusedPane = cx.session:focused()
	local allHosts = cx.hosts:list()
	local allAgents: { AgentBlock } = {}
	local okAgents, agList = pcall(function()
		return cx.agents:list()
	end)
	if okAgents and type(agList) == "table" then
		allAgents = agList
	end

	local details, paneById, agentByPane = buildSessionDetails(cx, curId, allPanes, allAgents, allTabs, focusedPane, okAgents and type(agList) == "table")
	local hosts = collectHosts(store, cx, allHosts)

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
	for _, h in allHosts do
		if h.kind == "remote" and h.state == "connected" then
			remoteConn = true
			break
		end
	end

	local curProjIdx: number? = nil
	local curProjColor = "slate"
	if cachedColors == nil then
		cachedColors = assignProjectColors(store.projects)
	end
	local projectColors = cachedColors :: { [number]: string }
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
			if isSelected then
				curProjIdx = i
				curProjColor = projectColors[i] or "slate"
			end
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
			collapsed = collapsedProjects[projectFoldKey(p)] == true,
			children = tern.json.array(children),
		})
	end

	-- Build active session top tab bar view (works for both registered projects and ad-hoc sessions)
	local activeSession: ActiveSessionView? = nil
	if cur then
		local curDetail = details[cur.id]
		local childByTab: { [number]: { ChildTabView } } = {}
		if curDetail then
			for _, ch in curDetail.children do
				local bucket = childByTab[ch.tabId]
				if not bucket then
					bucket = {}
					childByTab[ch.tabId] = bucket
				end
				table.insert(bucket, ch)
			end
		end

		local activeTabId: number? = nil
		if focusedPane then
			local okTabOf, fTab = pcall(function()
				return cx.session:tab_of(focusedPane)
			end)
			if okTabOf and fTab then
				activeTabId = fTab
			end
		end

		local rawTabs: { TabInfo } = {}
		for _, t in allTabs do
			if t.session == cur.id then
				table.insert(rawTabs, t)
			end
		end
		table.sort(rawTabs, function(a, b)
			return a.position < b.position
		end)
		if activeTabId == nil and #rawTabs > 0 then
			activeTabId = rawTabs[1].id
		end

		local stateRank: { [ItemState]: number } = { base = 0, idle = 1, working = 2, waiting = 3 }
		local topTabs: { TopTabView } = {}
		for _, t in rawTabs do
			local kids = childByTab[t.id] or {}
			local st: ItemState = if t.busy then "working" else "idle"
			local isDone = false
			local primaryPaneId = t.pane
			local kind = "term"
			if #kids > 0 then
				st = "idle"
				for _, ch in kids do
					if (stateRank[ch.state] or 0) > (stateRank[st] or 0) then
						st = ch.state
					end
					if ch.done then
						isDone = true
					end
					if ch.focused then
						primaryPaneId = ch.paneId
					end
					if ch.kind == "agent" then
						kind = "agent"
					end
				end
			else
				local pTop = paneById[t.pane]
				local agTop = agentByPane[t.pane]
				local agTopCmd = if agTop then optStr(agTop.command) else nil
				local progTop = cleanProgramName(agTopCmd or optStr(t.program) or "")
				if agTop or isAgentProgram(progTop) then
					kind = "agent"
				elseif pTop and pTop.kind and pTop.kind ~= "terminal" and pTop.kind ~= "agent" then
					kind = "other"
				end
			end

			local pInfoTop = paneById[primaryPaneId]
			local agInfoTop = agentByPane[primaryPaneId]
			local agInfoCmd = if agInfoTop then optStr(agInfoTop.command) else nil
			local progInfoTop = cleanProgramName(agInfoCmd or optStr(t.program) or "")
			local label, fullLabel, isRenamed = resolveChildLabel(t, pInfoTop, agInfoTop, progInfoTop, false, 1)
			local pCount = if #kids > 0 then #kids else (t.panes or 1)

			table.insert(topTabs, {
				id = t.id,
				position = t.position,
				paneId = primaryPaneId,
				paneCount = pCount,
				label = label,
				fullLabel = fullLabel,
				kind = kind,
				state = st,
				shown = (t.id == activeTabId),
				done = isDone,
				isRenamed = isRenamed,
			})
		end

		activeSession = {
			id = cur.id,
			name = cur.name,
			color = curProjColor,
			projIdx = curProjIdx,
			tabs = tern.json.array(topTabs),
		}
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
		activeSession = activeSession,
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

local function scheduleRemount(delayMs: number?)
	if userHidden or remountScheduled then
		return
	end
	if remountAttempts >= MAX_REMOUNT_ATTEMPTS then
		tern.log.warn("projects-dashboard reached max remount attempts:", remountAttempts)
		return
	end
	local waitMs = delayMs or math.min(10000, 600 * (2 ^ remountAttempts))
	remountAttempts += 1
	remountScheduled = true
	tern.timer(waitMs, function(freshCx)
		remountScheduled = false
		if freshCx and not mounted and not userHidden then
			local ok, err = pcall(mountSidebar, freshCx)
			if not ok then
				tern.log.warn("projects-dashboard remount error:", tostring(err))
				mounted = false
				lastModelSig = ""
				lastBuiltModel = nil
				scheduleRemount()
			end
		end
	end)
end

refreshSidebar = function(cx: WindowCx, force: boolean?)
	if not mounted then
		return
	end
	local model = buildModel(cx)
	lastBuiltModel = model
	local sig = tern.json.encode(model)
	if not force and sig == lastModelSig then
		return
	end
	lastModelSig = sig
	local ok, err = pcall(tern.ui.update, MOUNT_ID, model)
	if not ok then
		tern.log.warn("projects-dashboard ui.update failed:", tostring(err))
		mounted = false
		lastModelSig = ""
		lastBuiltModel = nil
		scheduleRemount()
	end
end

scheduleRefresh = function(delayMs: number?, force: boolean?)
	if force then
		pendingForce = true
	end
	local waitMs = delayMs or 150
	local nowMs = tern.now()
	local targetAt = nowMs + waitMs
	-- Let urgent requests (e.g. 16ms click) preempt an already-queued slower refresh (e.g. 150ms title burst)
	if refreshScheduled and targetAt >= refreshDueAt then
		return
	end
	refreshGen += 1
	local myGen = refreshGen
	refreshScheduled = true
	refreshDueAt = targetAt
	tern.timer(waitMs, function(freshCx)
		if myGen ~= refreshGen then
			return
		end
		local doForce = pendingForce
		refreshScheduled = false
		refreshDueAt = 0
		pendingForce = false
		if freshCx and mounted then
			pcall(refreshSidebar, freshCx, doForce)
		end
	end)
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
		scheduleRefresh(16, false)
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
		scheduleRefresh(16, false)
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
		scheduleRefresh(16, false)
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
	scheduleRefresh(16, false)
end

local function focusProjectPane(cx: WindowCx, project: Project, paneId: number)
	openProject(cx, project, false)
	pcall(function()
		cx.layout:focus(paneId)
	end)
	scheduleRefresh(16, false)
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
	scheduleRefresh(16, true)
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
	local paneCount = if t then (t.panes or 1) else 1
	local items: { any } = {}
	if paneCount > 1 then
		table.insert(items, { label = "Close this pane", detail = "Closes only the selected pane; sibling panes stay open", icon = "trash", act = "pane" })
		table.insert(items, { label = "Close all " .. tostring(paneCount) .. " panes in tab", detail = "Closes the entire split tab", icon = "trash", act = "tab" })
		table.insert(items, { label = "Cancel", detail = "Keep tab open", icon = "x", act = "no" })
	else
		table.insert(items, { label = "Close \"" .. label .. "\"", detail = "Closes the tab and stops its process", icon = "trash", act = "pane" })
		table.insert(items, { label = "Cancel", detail = "Keep tab open", icon = "x", act = "no" })
	end
	cx:pick({
		items = items,
		placeholder = if paneCount > 1 then ("Close pane or tab \"" .. label .. "\"?") else ("Close tab \"" .. label .. "\"?"),
		icon = "trash",
		action = "confirm",
	}):next(function(choice, _err, cx1)
		if not choice or not cx1 or choice.act == "no" then
			return
		end
		if choice.act == "tab" then
			local leaves: { number } = {}
			local seenPane: { [number]: boolean } = {}
			local function addPane(pid: number?)
				if pid and not seenPane[pid] then
					seenPane[pid] = true
					table.insert(leaves, pid)
				end
			end
			local okLay, lay = pcall(function()
				return cx1.session:layout(tabId)
			end)
			if not okLay or not lay or not lay.root then
				cx1:toast("warning", "Could not read tab layout", "Nothing closed; try closing individual panes")
				return
			end
			collectTreePanes(lay.root, leaves)
			for _, pid in leaves do
				seenPane[pid] = true
			end
			if type(lay.floats) == "table" then
				for _, fl in lay.floats do
					if fl and type(fl.pane) == "number" then
						addPane(fl.pane)
					end
				end
			end
			if #leaves == 0 then
				addPane(paneId)
			end
			for _, pid in leaves do
				pcall(function()
					cx1.layout:close(pid)
				end)
				unreadDonePanes[pid] = nil
			end
		else
			local ok, err = pcall(function()
				cx1.layout:close(paneId)
			end)
			if not ok then
				cx1:toast("warning", "Could not close pane", tostring(err))
				return
			end
			unreadDonePanes[paneId] = nil
		end
		scheduleRefresh(16, true)
	end)
end

local function jumpNextAttention(cx: WindowCx)
	local store = loadStore()
	local model = if mounted and lastBuiltModel then lastBuiltModel else buildModel(cx)
	local queue: { { projRef: ProjectRef, projIdx: number, paneId: number, tabId: number, priority: number } } = {}
	for _, p in model.projects do
		for _, ch in p.children do
			if ch.state == "waiting" then
				table.insert(queue, { projRef = { id = if p.id ~= "" then p.id else nil, name = p.name, host = p.host, cwd = p.cwd }, projIdx = p.index, paneId = ch.paneId, tabId = ch.tabId, priority = 1 })
			elseif ch.done then
				table.insert(queue, { projRef = { id = if p.id ~= "" then p.id else nil, name = p.name, host = p.host, cwd = p.cwd }, projIdx = p.index, paneId = ch.paneId, tabId = ch.tabId, priority = 2 })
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
	local resolvedIdx = resolveProjectIndex(store, target.projRef)
	local proj = if resolvedIdx then store.projects[resolvedIdx] else nil
	if not proj then
		cx:toast("warning", "Project list changed", "Could not find \"" .. target.projRef.name .. "\"")
		return
	end
	lastAttentionPaneId = target.paneId
	if unreadDonePanes[target.paneId] then
		unreadDonePanes[target.paneId] = nil
		paneStateDirty = true
	end
	focusProjectPane(cx, proj, target.paneId)
end

local function detachPaneToNewTab(cx: WindowCx, paneId: number, srcTabId: number, targetPos: number?)
	local cur = cx.sessions:current()
	local srcTab = findTabInfo(cx, srcTabId)
	if not cur or not srcTab or srcTab.session ~= cur.id then
		cx:toast("info", "Switch project first", "Open that project to separate its split panes")
		return
	end

	-- Only detach when the containing tab actually holds 2+ tiled panes
	local paneCount = srcTab.panes or 1
	local okLay, lay = pcall(function()
		return cx.session:layout(srcTabId)
	end)
	if okLay and lay and lay.root then
		local leaves: { number } = {}
		collectTreePanes(lay.root, leaves)
		if #leaves > 0 then
			paneCount = #leaves
		end
	end
	if paneCount < 2 then
		return
	end

	local ok, newTabId, err = pcall(function()
		return cx.layout:move_to_new_tab(paneId, cur.id, { focus = true })
	end)
	if not ok or type(newTabId) ~= "number" then
		cx:toast("warning", "Could not separate tab", tostring(err or newTabId))
		return
	end
	if targetPos then
		pcall(function()
			cx.layout:order_tab(newTabId, targetPos)
		end)
	end
	scheduleRefresh(16, true)
end

local function splitTabByDrag(cx: WindowCx, projIdx: number?, draggedPaneId: number, draggedTabId: number, dir: string)
	local store = loadStore()
	local proj = if projIdx then store.projects[projIdx] else nil
	local cur = cx.sessions:current()
	local projName = if proj then proj.name elseif cur then cur.name else "this session"

	local draggedTab = findTabInfo(cx, draggedTabId)
	if not draggedTab then
		cx:toast("warning", "Cannot split tab", "Tab is no longer open")
		return
	end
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
	scheduleRefresh(16, true)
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
	scheduleRefresh(16, true)
end

-- Interactive Group & Project Management flows
local function promptNewGroup(cx: WindowCx, assignProjRef: ProjectRef?)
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
			local store = loadStoreFresh(cx2)
			if not store then
				return
			end
			local gid = generateGroupId(store.groups, trimmed)
			table.insert(store.groups, {
				id = gid,
				name = trimmed,
				color = color,
			})
			local assignedMsg = trimmed
			local missingAssign = false
			if assignProjRef then
				local aIdx = resolveProjectIndex(store, assignProjRef)
				if aIdx and store.projects[aIdx] then
					store.projects[aIdx].group = gid
				else
					missingAssign = true
					assignedMsg = trimmed .. " (could not move \"" .. assignProjRef.name .. "\" — list changed)"
				end
			end
			if not saveStore(store, cx2) then
				return
			end
			if missingAssign and assignProjRef then
				cx2:toast("warning", "Project list changed", "Created group, but could not assign \"" .. assignProjRef.name .. "\"")
			end
			-- Switch to Group view so the user immediately sees the new group
			if scope == "all" and viewMode ~= "group" then
				viewMode = "group"
				kvSet("view_mode", viewMode)
			end
			collapsedSections["grp:" .. gid] = nil
			saveCollapsed()
			scheduleRefresh(16, true)
			cx2:toast("success", "Group created", assignedMsg)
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
		local fresh = loadStoreFresh(cx1)
		if not fresh then
			return
		end
		local fg = findGroupById(fresh, groupId)
		if not fg then
			return
		end
		fg.name = trimmed
		if not saveStore(fresh, cx1) then
			return
		end
		scheduleRefresh(16, true)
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
		local fresh = loadStoreFresh(cx1)
		if not fresh then
			return
		end
		local fg = findGroupById(fresh, groupId)
		if not fg then
			return
		end
		fg.color = choice.colorId
		if not saveStore(fresh, cx1) then
			return
		end
		scheduleRefresh(16, true)
	end)
end

local function moveGroupOrder(cx: WindowCx, groupId: string, delta: number)
	local store = loadStoreFresh(cx)
	if not store then
		return
	end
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
	if not saveStore(store, cx) then
		return
	end
	scheduleRefresh(16, true)
end

local function deleteGroup(cx: WindowCx, groupId: string)
	local store = loadStoreFresh(cx)
	if not store then
		return
	end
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
	if not saveStore(store, cx) then
		return
	end
	scheduleRefresh(16, true)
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

local function moveProjectToGroup(cx: WindowCx, projRef: ProjectRef, groupId: string?)
	local store = loadStoreFresh(cx)
	if not store then
		return
	end
	local projIdx = resolveProjectIndex(store, projRef)
	if not projIdx then
		cx:toast("warning", "Project list changed", "Please retry moving \"" .. projRef.name .. "\"")
		return
	end
	local p = store.projects[projIdx]
	if groupId and groupId ~= "" then
		p.group = groupId
	else
		p.group = nil
	end
	if not saveStore(store, cx) then
		return
	end
	scheduleRefresh(16, true)
end

local function promptMoveProjectGroup(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	local projRef = makeProjectRef(p)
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
			moveProjectToGroup(cx1, projRef, choice.groupId)
		elseif choice.kind == "none" then
			moveProjectToGroup(cx1, projRef, nil)
		elseif choice.kind == "create" then
			promptNewGroup(cx1, projRef)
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
				local store = loadStoreFresh(cxC)
				if not store then
					return
				end
				table.insert(store.projects, {
					id = generateProjectId(store.projects, cleanName),
					name = cleanName,
					host = hostId,
					ssh = sshTarget,
					cwd = cleanPath,
					group = if defaultGroupId and defaultGroupId ~= "" then defaultGroupId else nil,
					source = "custom",
				})
				if not saveStore(store, cxC) then
					return
				end
				scheduleRefresh(16, true)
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
	local projRef = makeProjectRef(p)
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
		local fresh = loadStoreFresh(cx1)
		if not fresh then
			return
		end
		local freshIdx = resolveProjectIndex(fresh, projRef)
		if not freshIdx then
			cx1:toast("warning", "Project list changed", "Please retry changing color for \"" .. projRef.name .. "\"")
			return
		end
		fresh.projects[freshIdx].color = if choice.colorId == "__auto__" then nil else choice.colorId
		if not saveStore(fresh, cx1) then
			return
		end
		scheduleRefresh(16, true)
	end)
end

local function promptRenameProject(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	local projRef = makeProjectRef(p)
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
		local fresh = loadStoreFresh(cx1)
		if not fresh then
			return
		end
		local freshIdx = resolveProjectIndex(fresh, projRef)
		if not freshIdx then
			cx1:toast("warning", "Project list changed", "Please retry renaming \"" .. projRef.name .. "\"")
			return
		end
		fresh.projects[freshIdx].name = trimmed
		if not saveStore(fresh, cx1) then
			return
		end
		scheduleRefresh(16, true)
	end)
end

local function removeProject(cx: WindowCx, projRef: ProjectRef)
	local store = loadStoreFresh(cx)
	if not store then
		return
	end
	local freshIdx = resolveProjectIndex(store, projRef)
	if not freshIdx then
		cx:toast("warning", "Project list changed", "Could not find \"" .. projRef.name .. "\"")
		return
	end
	local name = store.projects[freshIdx].name
	table.remove(store.projects, freshIdx)
	if not saveStore(store, cx) then
		return
	end
	scheduleRefresh(16, true)
	cx:toast("info", "Project removed from list", name)
end

local function promptConfirmRemoveProject(cx: WindowCx, projIdx: number)
	local store = loadStore()
	local p = store.projects[projIdx]
	if not p then
		return
	end
	local projRef = makeProjectRef(p)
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
			removeProject(cx1, projRef)
		end
	end)
end

local function togglePinProject(cx: WindowCx, projRef: ProjectRef)
	local store = loadStoreFresh(cx)
	if not store then
		return
	end
	local freshIdx = resolveProjectIndex(store, projRef)
	if not freshIdx then
		cx:toast("warning", "Project list changed", "Please retry pinning \"" .. projRef.name .. "\"")
		return
	end
	local p = store.projects[freshIdx]
	p.pinned = not (p.pinned == true)
	if not saveStore(store, cx) then
		return
	end
	scheduleRefresh(16, true)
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
	scheduleRefresh(16, true)
end

local function openProjectsFile(cx: WindowCx)
	cachedStore = nil
	cachedColors = nil
	local p = tern.plugin.dir .. "\\projects.json"
	cx.docs:open(p)
end

local function schedulePoll()
	tern.timer(POLL_MS, function(cx)
		-- Reschedule FIRST so a single error or 50ms budget raise can never permanently kill polling
		schedulePoll()
		if cx and mounted and not refreshScheduled then
			pcall(refreshSidebar, cx)
		end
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
			scheduleRefresh(16, true)
		end
		return
	elseif ev.ev == "ft_reset" then
		clearFtPreviewCss()
		applyFtWidthCss(DEFAULT_FT_WIDTH)
		kvSet("ft_width", DEFAULT_FT_WIDTH)
		scheduleRefresh(16, true)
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
			scheduleRefresh(16, true)
		end
		return
	elseif ev.ev == "sb_reset" then
		clearSbPreviewCss()
		applySbWidthCss(DEFAULT_SB_WIDTH)
		kvSet("sb_width", DEFAULT_SB_WIDTH)
		scheduleRefresh(16, true)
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
			scheduleRefresh(16, true)
		end
		return
	elseif ev.ev == "sp_reset" then
		clearPanelPreviewCss()
		panelCollapsed = false
		kvSet("panel_collapsed", false)
		applyPanelHeightCss(nil)
		kvSet("panel_top_px", nil)
		scheduleRefresh(16, true)
		return
	end

	-- Search input updates are filtered locally inside side.luau; just persist query without triggering buildModel
	if ev.key == "search_input" and ev.ev == "input" then
		searchQuery = ev.value or ""
		return
	end

	-- Drag-and-drop: project onto group header, tab onto 4-way/center split overlay, OR top tab onto another top tab to reorder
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
			local topSrcPos, topPaneStr, topTabStr = string.match(payload, "^tab:top:(%d+):(%d+):(%d+)$")
			if topSrcPos and topPaneStr and topTabStr then
				local paneId = tonumber(topPaneStr)
				local tabId = tonumber(topTabStr)
				if paneId and tabId then
					splitTabByDrag(evCx, nil, paneId, tabId, splitDir)
				end
				return
			end
			local pIdxStr, paneStr, tabStr = string.match(payload, "^tab:(%d+):(%d+):(%d+)$")
			local pIdx = if pIdxStr then tonumber(pIdxStr) else nil
			local paneId = if paneStr then tonumber(paneStr) else nil
			local tabId = if tabStr then tonumber(tabStr) else nil
			if pIdx and paneId and tabId then
				splitTabByDrag(evCx, pIdx, paneId, tabId, splitDir)
			end
			return
		end

		-- Dropped onto empty space / "+" of the top tab bar -> separate a split pane into its own single tab
		if ev.key == "tbar_drop" then
			local _, topPaneStr, topTabStr = string.match(payload, "^tab:top:(%d+):(%d+):(%d+)$")
			if topPaneStr and topTabStr then
				detachPaneToNewTab(evCx, tonumber(topPaneStr) :: number, tonumber(topTabStr) :: number, nil)
				return
			end
			local _, sidePaneStr, sideTabStr = string.match(payload, "^tab:(%d+):(%d+):(%d+)$")
			if sidePaneStr and sideTabStr then
				detachPaneToNewTab(evCx, tonumber(sidePaneStr) :: number, tonumber(sideTabStr) :: number, nil)
				return
			end
			return
		end

		-- Dropped onto a specific top tab:
		--   - Top tab -> horizontal reorder (always resolve fresh dstPos from live tab info)
		--   - Sidebar split pane -> separate into its own single tab at dstPos (or reorder if already single-pane)
		local dstPosStr, dstTabStr = string.match(ev.key, "^ttab_(%d+)_(%d+)$")
		if dstPosStr and dstTabStr then
			local dstTabId = tonumber(dstTabStr)
			local dstTab = if dstTabId then findTabInfo(evCx, dstTabId) else nil
			local dstPos = if dstTab then dstTab.position else tonumber(dstPosStr)
			local _, _, srcTopTabStr = string.match(payload, "^tab:top:(%d+):(%d+):(%d+)$")
			if srcTopTabStr then
				local srcTabId = tonumber(srcTopTabStr)
				if srcTabId and dstPos and dstTabId and srcTabId ~= dstTabId then
					local ok, err = pcall(function()
						evCx.layout:order_tab(srcTabId, dstPos)
					end)
					if not ok then
						evCx:toast("warning", "Could not reorder tab", tostring(err))
					else
						scheduleRefresh(16, true)
					end
				end
				return
			end
			local _, sidePaneStr, sideTabStr = string.match(payload, "^tab:(%d+):(%d+):(%d+)$")
			if sidePaneStr and sideTabStr and dstPos and dstTabId then
				local sidePaneId = tonumber(sidePaneStr) :: number
				local sideTabId = tonumber(sideTabStr) :: number
				local srcTab = findTabInfo(evCx, sideTabId)
				if srcTab and (srcTab.panes or 1) >= 2 then
					detachPaneToNewTab(evCx, sidePaneId, sideTabId, dstPos)
				elseif sideTabId ~= dstTabId then
					local ok, err = pcall(function()
						evCx.layout:order_tab(sideTabId, dstPos)
					end)
					if not ok then
						evCx:toast("warning", "Could not reorder tab", tostring(err))
					else
						scheduleRefresh(16, true)
					end
				end
			end
			return
		end

		local projTok = string.match(payload, "^proj:(.+)$")
		if projTok then
			local targetGid = string.match(ev.key, "^mbar_grp:(.+)$")
			if targetGid then
				local store = loadStoreFresh(evCx)
				if not store then
					return
				end
				local proj = resolveProjectByToken(store, projTok)
				if proj then
					local projRef = makeProjectRef(proj)
					if targetGid == "__none__" then
						moveProjectToGroup(evCx, projRef, nil)
					else
						moveProjectToGroup(evCx, projRef, targetGid)
					end
				else
					evCx:toast("warning", "Project list changed", "Please retry moving that project")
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
		elseif ev.value == "view:host" then
			viewMode = "host"
			kvSet("view_mode", viewMode)
			scheduleRefresh(16, true)
			return
		elseif ev.value == "view:group" then
			viewMode = "group"
			kvSet("view_mode", viewMode)
			scheduleRefresh(16, true)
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
			scheduleRefresh(16, true)
			return
		elseif ev.value == "app:resetsbwidth" then
			clearSbPreviewCss()
			applySbWidthCss(DEFAULT_SB_WIDTH)
			kvSet("sb_width", DEFAULT_SB_WIDTH)
			scheduleRefresh(16, true)
			return
		elseif ev.value == "app:toggleprefix" then
			stripPrefixes = not stripPrefixes
			kvSet("strip_prefixes", stripPrefixes)
			scheduleRefresh(16, true)
			return
		elseif ev.value == "app:togglesort" then
			sortMode = if sortMode == "status" then "manual" else "status"
			kvSet("sort_mode", sortMode)
			scheduleRefresh(16, true)
			return
		elseif ev.value == "app:edit" then
			openProjectsFile(evCx)
			return
		elseif ev.value == "grp:deletepick" then
			promptDeleteGroupPicker(evCx)
			return
		end

		-- Top tab bar context menu actions: "ttab:<act>:..."
		local ttFocusPane = string.match(ev.value, "^ttab:focus:(%d+)$")
		if ttFocusPane then
			local paneId = tonumber(ttFocusPane)
			if paneId then
				if unreadDonePanes[paneId] then
					unreadDonePanes[paneId] = nil
					paneStateDirty = true
				end
				pcall(function()
					evCx.layout:focus(paneId)
				end)
				scheduleRefresh(16, true)
			end
			return
		end
		local ttRenTab = string.match(ev.value, "^ttab:rename:(%d+)$")
		if ttRenTab then
			promptRenameTab(evCx, nil, tonumber(ttRenTab) :: number)
			return
		end
		local ttClrTab = string.match(ev.value, "^ttab:clearname:(%d+)$")
		if ttClrTab then
			applyTabName(evCx, nil, tonumber(ttClrTab) :: number, nil)
			return
		end
		local ttDetPane, ttDetTab = string.match(ev.value, "^ttab:detach:(%d+):(%d+)$")
		if ttDetPane and ttDetTab then
			detachPaneToNewTab(evCx, tonumber(ttDetPane) :: number, tonumber(ttDetTab) :: number, nil)
			return
		end
		local ttSplitDir, ttSplitPane, ttSplitTab = string.match(ev.value, "^ttab:split:(%a+):(%d+):(%d+)$")
		if ttSplitDir and ttSplitPane and ttSplitTab then
			splitTabByDrag(evCx, nil, tonumber(ttSplitPane) :: number, tonumber(ttSplitTab) :: number, ttSplitDir)
			return
		end
		local ttClsPane, ttClsTab = string.match(ev.value, "^ttab:close:(%d+):(%d+)$")
		if ttClsPane and ttClsTab then
			promptConfirmCloseTab(evCx, nil, tonumber(ttClsPane) :: number, tonumber(ttClsTab) :: number)
			return
		end

		-- Nested child tab actions: "ch:<act>:..."
		local chDetPane, chDetTab = string.match(ev.value, "^ch:detach:(%d+):(%d+)$")
		if chDetPane and chDetTab then
			detachPaneToNewTab(evCx, tonumber(chDetPane) :: number, tonumber(chDetTab) :: number, nil)
			return
		end
		local chFocusProj, chFocusPane, chFocusTab = string.match(ev.value, "^ch:focus:(%d+):(%d+):(%d+)$")
		if chFocusProj and chFocusPane and chFocusTab then
			local pIdx = tonumber(chFocusProj)
			local paneId = tonumber(chFocusPane)
			local tabId = tonumber(chFocusTab)
			local store = loadStore()
			if pIdx and paneId and store.projects[pIdx] then
				if unreadDonePanes[paneId] then
					unreadDonePanes[paneId] = nil
					paneStateDirty = true
				end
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

		-- Project menu actions: "<act>:id:<id>" or "<act>:idx:<idx>" (never falls back from id: to index)
		local act, tok = string.match(ev.value, "^(%a+):(.+)$")
		if act and tok then
			local store = loadStore()
			local proj, idx = resolveProjectByToken(store, tok)
			if not proj or not idx then
				evCx:toast("warning", "Project list changed", "Please refresh and try again")
				return
			end
			if act == "open" then
				openProject(evCx, proj, false)
			elseif act == "newtab" then
				openProject(evCx, proj, true)
			elseif act == "move" then
				promptMoveProjectGroup(evCx, idx)
			elseif act == "color" then
				promptRecolorProject(evCx, idx)
			elseif act == "pin" then
				togglePinProject(evCx, makeProjectRef(proj))
			elseif act == "fold" then
				toggleProjectFold(proj)
			elseif act == "rename" then
				promptRenameProject(evCx, idx)
			elseif act == "copy" then
				evCx:copy(proj.cwd)
				evCx:toast("info", "Copied path", proj.cwd)
			elseif act == "remove" then
				promptConfirmRemoveProject(evCx, idx)
			elseif act == "close" then
				-- Resolve against fresh disk store before destructive session close
				local fresh = loadStoreFresh(evCx)
				if not fresh then
					return
				end
				local freshProj = resolveProjectByToken(fresh, tok)
				if freshProj then
					closeProjectSession(evCx, freshProj)
				else
					evCx:toast("warning", "Project list changed", "Session was not closed")
				end
			end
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
		scheduleRefresh(16, true)
		return
	elseif ev.key == "btn_search" then
		searchOpen = not searchOpen
		if not searchOpen then
			searchQuery = ""
		end
		scheduleRefresh(16, true)
		return
	elseif ev.key == "search_clear" then
		searchQuery = ""
		scheduleRefresh(16, true)
		return
	elseif ev.key == "btn_active" then
		activeOnly = not activeOnly
		kvSet("active_only", activeOnly)
		scheduleRefresh(16, true)
		return
	elseif ev.key == "btn_viewmode" or ev.key == "ft_mode" then
		viewMode = if viewMode == "host" then "group" else "host"
		kvSet("view_mode", viewMode)
		scheduleRefresh(16, true)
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
		scheduleRefresh(16, true)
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
		scheduleRefresh(16, true)
		return
	end

	-- Project card fold/unfold toggle: "pfold:<token>"
	local pfoldTok = string.match(ev.key, "^pfold:(.+)$")
	if pfoldTok then
		local store = loadStore()
		local proj = resolveProjectByToken(store, pfoldTok)
		if proj then
			toggleProjectFold(proj)
		end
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

	-- Top tab bar session pill click -> open project/session switcher (reuse lastBuiltModel only while mounted)
	if ev.key == "tbar_sess" then
		local model = if mounted and lastBuiltModel then lastBuiltModel else buildModel(evCx)
		local store = loadStore()
		local items = {}
		local seenSess: { [number]: boolean } = {}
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
				projRef = { id = if v.id ~= "" then v.id else nil, name = v.name, host = v.host, cwd = v.cwd },
			})
			if v.selected then
				local cur = evCx.sessions:current()
				if cur then
					seenSess[cur.id] = true
				end
			end
		end
		for _, s in evCx.sessions:list() do
			local matchedProj = false
			for _, p in store.projects do
				if s.name == p.name or ((p.host or "local") ~= "local" and s.name == ((p.host or "") .. "/" .. p.name)) then
					matchedProj = true
					break
				end
			end
			if not matchedProj and not seenSess[s.id] then
				table.insert(items, {
					label = s.name,
					detail = "Open session",
					group = "Sessions",
					icon = "terminal",
					sessionId = s.id,
				})
			end
		end
		evCx:pick({
			items = items,
			placeholder = "Switch session or project…",
			icon = "layers",
			action = "switch",
		}):next(function(choice, _err, freshCx)
			if not choice or not freshCx then
				return
			end
			if type(choice.sessionId) == "number" then
				freshCx.sessions:switch(choice.sessionId)
				refreshSidebar(freshCx, true)
			elseif type(choice.projRef) == "table" then
				local freshStore = loadStore()
				local rIdx = resolveProjectIndex(freshStore, choice.projRef)
				if rIdx and freshStore.projects[rIdx] then
					openProject(freshCx, freshStore.projects[rIdx], false)
				else
					freshCx:toast("warning", "Project list changed", "Please retry switching project")
				end
			end
		end)
		return
	end

	-- Top tab bar "+" new tab button
	if ev.key == "tbar_add" then
		local cur = evCx.sessions:current()
		local cwd: string? = nil
		if cur then
			local store = loadStore()
			for _, p in store.projects do
				if cur.name == p.name or ((p.host or "local") ~= "local" and cur.name == ((p.host or "") .. "/" .. p.name)) then
					cwd = p.cwd
					break
				end
			end
		end
		evCx.layout:new_tab(if cwd then { cwd = cwd } else nil)
		scheduleRefresh(16, true)
		return
	end

	-- Top tab bar close button ("×") — only close idle plain terminal panes immediately;
	-- confirm for split, busy, agent, editor/notebook/file/other, or uninspectable tabs.
	local tclsStr = string.match(ev.key, "^tcls_(%d+)$")
	if tclsStr then
		local tabId = tonumber(tclsStr)
		local t = if tabId then findTabInfo(evCx, tabId) else nil
		if t then
			local pInfo: PaneInfo? = nil
			local okPane, resPane = pcall(function()
				return evCx.session:pane(t.pane)
			end)
			if okPane then
				pInfo = resPane
			end
			local isAgent = false
			local okAg, agList = pcall(function()
				return evCx.agents:list()
			end)
			if okAg and type(agList) == "table" then
				for _, ag in agList do
					if ag and ag.pane == t.pane then
						isAgent = true
						break
					end
				end
			end
			local isIdlePlainTerminal = (t.panes or 1) <= 1
				and t.busy ~= true
				and pInfo ~= nil
				and pInfo.kind == "terminal"
				and pInfo.busy ~= true
				and okAg
				and not isAgent
			if not isIdlePlainTerminal then
				promptConfirmCloseTab(evCx, nil, t.pane, t.id)
			else
				local ok, err = pcall(function()
					evCx.layout:close(t.pane)
				end)
				if not ok then
					evCx:toast("warning", "Could not close tab", tostring(err))
				else
					unreadDonePanes[t.pane] = nil
					scheduleRefresh(16, true)
				end
			end
		end
		return
	end

	-- Top tab bar tab click -> focus tab
	local _, ttTabStr = string.match(ev.key, "^ttab_(%d+)_(%d+)$")
	if ttTabStr then
		local tabId = tonumber(ttTabStr)
		local t = if tabId then findTabInfo(evCx, tabId) else nil
		if t then
			if unreadDonePanes[t.pane] then
				unreadDonePanes[t.pane] = nil
				paneStateDirty = true
			end
			pcall(function()
				evCx.layout:focus(t.pane)
			end)
			scheduleRefresh(16, true)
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

mountSidebar = function(cx: WindowCx)
	userHidden = false
	applyFtWidthCss(ftWidth)
	applySbWidthCss(sbWidth)
	applyPanelHeightCss(panelTopPx)
	unlockProjectSessions(cx)
	if mounted then
		refreshSidebar(cx)
		return
	end
	mounted = true
	mountGen += 1
	local myMountGen = mountGen
	local initialModel = buildModel(cx)
	lastBuiltModel = initialModel
	lastModelSig = tern.json.encode(initialModel)
	local okMount, errMount = pcall(tern.ui.mount, MOUNT_ID, {
		ui = "sidebar",
		slot = "sidebar.panel",
		model = initialModel,
		event = handleEvent,
		closed = function(reason, err)
			mounted = false
			lastModelSig = ""
			lastBuiltModel = nil
			tern.log.warn("projects-dashboard sidebar closed:", tostring(reason), tostring(err))
			if not userHidden then
				scheduleRemount()
			end
		end,
	})
	if not okMount then
		mounted = false
		lastModelSig = ""
		lastBuiltModel = nil
		tern.log.warn("projects-dashboard mount failed:", tostring(errMount))
		if not userHidden then
			scheduleRemount()
		end
	else
		-- Only reset backoff once this specific mount generation stays alive for 5s
		tern.timer(5000, function()
			if myMountGen == mountGen and mounted and not userHidden then
				remountAttempts = 0
			end
		end)
	end
end

tern.on("window_start", function(cx)
	windowStarted = true
	startupSettleUntil = tern.now() + 2500
	mountSidebar(cx)
	tern.timer(2700, function(freshCx)
		if freshCx and mounted then
			pcall(refreshSidebar, freshCx, false)
		end
	end)
end)

tern.timer(80, function(cx)
	if cx and not mounted and not userHidden then
		mountSidebar(cx)
	end
end)

tern.timer(5200, function(freshCx)
	if freshCx and mounted and not windowStarted then
		pcall(refreshSidebar, freshCx, false)
	end
end)

schedulePoll()

for _, evName in {
	"focus",
	"pane_created",
	"pane_closed",
	"tab_created",
	"tab_closed",
	"command_started",
	"command_finished",
	"title",
	"agent_state",
	"agent_finished",
	"session_ended",
} do
	tern.on(evName :: any, function(_ev, _cx)
		scheduleRefresh(150, false)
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
				projRef = { id = if v.id ~= "" then v.id else nil, name = v.name, host = v.host, cwd = v.cwd },
			})
		end
		cx:pick({
			items = items,
			placeholder = "Jump to project…",
			icon = "folder",
			action = "open",
		}):next(function(choice, _err, freshCx)
			if choice and freshCx and type(choice.projRef) == "table" then
				local freshStore = loadStore()
				local rIdx = resolveProjectIndex(freshStore, choice.projRef)
				if rIdx and freshStore.projects[rIdx] then
					openProject(freshCx, freshStore.projects[rIdx], false)
				else
					freshCx:toast("warning", "Project list changed", "Please retry opening that project")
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
			userHidden = true
			remountAttempts = 0
			tern.ui.unmount(MOUNT_ID)
			mounted = false
			lastModelSig = ""
			lastBuiltModel = nil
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
