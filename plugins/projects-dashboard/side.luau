--!strict
-- Apple / Linear-inspired workspace dashboard UI bundle for Tern (v1.3.10).
-- Features:
--   - Clean collapsible header (slim 40px rail in horizontal tabs mode) with Search, Active, Add (+), More (⋯)
--   - macOS-style segmented host scope control (All | Local | custom hosts) + Host/Flat ↔ Group view toggle
--   - Per-project calibrated colors, working text shimmer, and 4-way tab drag-to-split overlay (folder-splitter UX)
--   - Unread Done pills, clickable Needs you / Done jump, elapsed time & async git branch badges
--   - Nested child tab context menu (Focus, Rename, Clear custom name, Close)
--   - Smooth GPU-composited resizing for both left sidebar & right-docked Files pane

type ItemState = "waiting" | "working" | "idle" | "base"

type ChildTabView = {
	tabId: number,
	paneId: number,
	label: string,
	fullLabel: string?,
	kind: string,
	state: ItemState,
	focused: boolean,
	elapsed: string?,
	done: boolean?,
	isRenamed: boolean?,
	isSplit: boolean?,
}

type GroupView = {
	id: string,
	index: number,
	name: string,
	color: string,
}

type HostView = {
	id: string,
	label: string,
	connected: boolean,
	detail: string?,
	rttMs: number?,
}

type ProjectView = {
	index: number,
	id: string,
	name: string,
	avatar: string,
	color: string,
	host: string,
	groupId: string,
	groupName: string,
	pinned: boolean,
	shortPath: string,
	cwd: string,
	branch: string?,
	selected: boolean,
	state: ItemState,
	hasDone: boolean?,
	collapsed: boolean?,
	children: { ChildTabView },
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

type SidebarModel = {
	groups: { GroupView },
	projects: { ProjectView },
	hosts: { HostView },
	activeSession: ActiveSessionView?,
	panelCollapsed: boolean,
	activeOnly: boolean,
	stripPrefixes: boolean?,
	sortMode: string?,
	searchOpen: boolean,
	searchQuery: string,
	scope: string,
	viewMode: string,
	collapsed: { [string]: boolean },
	remoteConnected: boolean,
	workingCount: number,
	waitingCount: number,
	doneCount: number?,
	openCount: number,
	totalCount: number,
	ftWidth: number,
	sbWidth: number?,
	hasCustomHeight: boolean?,
}

local MIN_FT_WIDTH = 180
local MAX_FT_WIDTH = 640
local DEFAULT_SB_WIDTH = 236
local MIN_SB_WIDTH = 184
local MAX_SB_WIDTH = 420

type SlotMeta = {
	projIdx: number,
	prefix: string,
	showHostTag: boolean,
	enableDrag: boolean,
}

type SectionMeta = {
	kind: "host" | "group" | "pinned" | "flat",
	secKey: string,
	wrapKey: string,
	prefix: string,
	hostId: string?,
	itemIndices: { number },
}

local dynamicNodes: { string } = {}
local segNodes: { string } = {}
local topNodes: { string } = {}
local projectIndexMap: { [number]: ProjectView } = {}
local childByKey: { [string]: { projIdx: number, ch: ChildTabView, draggable: boolean } } = {}
local topTabByKey: { [string]: { tab: TopTabView, draggable: boolean } } = {}
local topTabNodes: { [number]: string } = {}
local topTabSigs: { [number]: string } = {}
local topOrderSig = ""
local lastTopSessSig = ""
local lastShownTabId: number? = nil
local lastHasAnySplit = false
local groupById: { [string]: GroupView } = {}
local totalGroups = 0
local lastSegSig = ""
local lastLayoutSig = ""
local lastFootSig = ""
local lastProjectSigs: { [string]: string } = {}
local slotMetas: { [string]: SlotMeta } = {}
local slotRootNodes: { [string]: string } = {}
local slotOwnedChildren: { [string]: { string } } = {}
local slotOwnedElapsed: { [string]: { string } } = {}
local slotOwnedDrag: { [string]: { string } } = {}
local sectionMetas: { [string]: SectionMeta } = {}
local sectionBadgeSigs: { [string]: string } = {}
local lastModel: SidebarModel? = nil
local liveElapsedKeys: { [string]: { projIdx: number, paneId: number, lastText: string, tipBase: string, rowKey: string } } = {}
local liveRttKeys: { [string]: { hostId: string, lastText: string } } = {}
local liveHostDotKeys: { [string]: { hostId: string, lastDetail: string, lastConnected: boolean } } = {}
local liveSegTitleKeys: { [string]: { hostId: string, lastDetail: string } } = {}
local projDragKeys: { [string]: boolean } = {}
local lastSearchOpen = false
local currentViewMode = "host"
local currentSortMode = "status"
local currentStripPrefixes = true
local currentScope = "all"
local localSearchText = ""

-- Horizontal Files pane resize drag state
local currentFtWidth = 272
local draggingFt = false
local dragStartX = 0
local dragStartW = 272
local lastDragW = 272
local lastDragDx = 0

-- Horizontal left sidebar resize drag state
local currentSbWidth = DEFAULT_SB_WIDTH
local draggingSb = false
local sbStartX = 0
local sbStartW = DEFAULT_SB_WIDTH
local lastSbW = DEFAULT_SB_WIDTH
local lastSbDx = 0

-- Vertical Projects panel resize drag state
local draggingSp = false
local spStartY = 0
local spLastDy = 0
local hasCustomPanelHeight = false

-- Tab drag render deferral state (UI-VM local so background polls cannot destroy dragged .ho-child DOM mid-drag)
local tabDragPressed = false
local tabDragSeq = 0
local tabDragTimerId: number? = nil
local tabPressStartX: number? = nil
local tabPressStartY: number? = nil
local pendingModel: SidebarModel? = nil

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

local function projectToken(p: ProjectView): string
	if p.id and p.id ~= "" then
		return "id:" .. p.id
	end
	return "idx:" .. tostring(p.index)
end

local function makeMemberSig(items: { ProjectView }): string
	local sorted = table.create(#items)
	for i, p in items do
		sorted[i] = p.index
	end
	table.sort(sorted)
	local parts = table.create(#sorted)
	for i, idx in sorted do
		parts[i] = tostring(idx)
	end
	return table.concat(parts, ",")
end

local function clearList(ui: PaneUI, list: { string })
	for _, key in list do
		ui.remove(key)
	end
	table.clear(list)
end

local function addDynamic(ui: PaneUI, key: string, parent: string, tag: string)
	ui.el(key, parent, tag)
	table.insert(dynamicNodes, key)
end

local function addSegNode(ui: PaneUI, key: string, parent: string, tag: string)
	ui.el(key, parent, tag)
	table.insert(segNodes, key)
end

local function matchesQuery(p: ProjectView, qLower: string): boolean
	if qLower == "" then
		return true
	end
	if string.find(p.name:lower(), qLower, 1, true) then
		return true
	end
	if string.find(p.shortPath:lower(), qLower, 1, true) then
		return true
	end
	if string.find(p.host:lower(), qLower, 1, true) then
		return true
	end
	if p.groupName ~= "" and string.find(p.groupName:lower(), qLower, 1, true) then
		return true
	end
	return false
end

local function openGroupMenu(ui: PaneUI, anchorKey: string, gid: string, opts: { x: number?, y: number? }?)
	if gid == "__none__" then
		ui.menu(anchorKey, {
			{ id = "grp:addproj:__none__", label = "Add project here…" },
		}, opts)
		return
	end
	local g = groupById[gid]
	if not g then
		return
	end
	local rows: { any } = {
		{ id = "grp:addproj:" .. gid, label = "Add project to group…" },
		{ id = "grp:rename:" .. gid, label = "Rename group…" },
		{ id = "grp:color:" .. gid, label = "Change color…" },
		"-",
		{ id = "grp:up:" .. gid, label = "Move group up", disabled = (g.index <= 1) },
		{ id = "grp:down:" .. gid, label = "Move group down", disabled = (g.index >= totalGroups) },
		"-",
		{ id = "grp:delete:" .. gid, label = "Delete group…", destructive = true },
	}
	ui.menu(anchorKey, rows, opts)
end

local function renderChildRow(
	ui: PaneUI,
	parentKey: string,
	keyPrefix: string,
	projIdx: number,
	ci: number,
	ch: ChildTabView,
	isSelectedProject: boolean,
	ownedChildren: { string },
	ownedElapsed: { string }
)
	local cKey = keyPrefix .. "ch_" .. tostring(projIdx) .. "_" .. tostring(ch.paneId) .. "_" .. tostring(ci)
	local icKey = cKey .. "_ic"
	local nmKey = cKey .. "_nm"
	local elKey = cKey .. "_el"
	local stKey = cKey .. "_st"

	childByKey[cKey] = { projIdx = projIdx, ch = ch, draggable = isSelectedProject }
	table.insert(ownedChildren, cKey)

	local tip = if ch.fullLabel and ch.fullLabel ~= "" then ch.fullLabel else ch.label
	local tipParts = { tip }
	if ch.state == "waiting" then
		table.insert(tipParts, "Needs you")
	elseif ch.state == "working" then
		table.insert(tipParts, "Working")
	elseif ch.done then
		table.insert(tipParts, "Done")
	end
	local tipBase = table.concat(tipParts, " · ")
	local fullTip = if ch.elapsed and ch.elapsed ~= "" then (tipBase .. " · " .. ch.elapsed) else tipBase

	ui.el(cKey, parentKey, "div")
	local chCls = if ch.focused then "ho-child ho-child-on" else "ho-child"
	-- Mark ho-is-split only on draggable (selected project) rows so unselected splits never reserve top-bar detach space
	if ch.isSplit and isSelectedProject then
		chCls = chCls .. " ho-is-split"
	end
	ui.classes(cKey, chCls)
	ui.attr(cKey, "role", "button")
	ui.attr(cKey, "title", fullTip)
	ui.bind(cKey, "click")
	ui.bind(cKey, "contextmenu")
	if isSelectedProject then
		ui.bind(cKey, "pointerdown")
		ui.bind(cKey, "pointerup")
		ui.bind(cKey, "pointercancel")
		ui.drag(cKey, "tab:" .. tostring(projIdx) .. ":" .. tostring(ch.paneId) .. ":" .. tostring(ch.tabId), { threshold = 6, axis = "both" })
	end

	ui.el(icKey, cKey, "span")
	if ch.kind == "agent" then
		ui.classes(icKey, "ho-child-ic ho-child-ic-agent")
		ui.icon(icKey, "sparkle")
	elseif ch.kind == "term" then
		ui.classes(icKey, "ho-child-ic ho-child-ic-term")
		ui.icon(icKey, "terminal")
	else
		ui.classes(icKey, "ho-child-ic")
		ui.icon(icKey, "box")
	end

	ui.el(nmKey, cKey, "span")
	ui.classes(nmKey, if ch.focused then "ho-child-name ho-child-name-on" else "ho-child-name")
	ui.text(nmKey, ch.label)

	if ch.state == "working" or ch.state == "waiting" or ch.done then
		local txt = ch.elapsed or ""
		ui.el(elKey, cKey, "span")
		ui.classes(elKey, "ho-elapsed")
		ui.text(elKey, txt)
		liveElapsedKeys[elKey] = { projIdx = projIdx, paneId = ch.paneId, lastText = txt, tipBase = tipBase, rowKey = cKey }
		table.insert(ownedElapsed, elKey)
	end

	ui.el(stKey, cKey, "span")
	if ch.state == "waiting" then
		ui.classes(stKey, "ho-need")
		ui.text(stKey, "Needs you")
	elseif ch.state == "working" then
		ui.classes(stKey, "ho-ring-work")
	elseif ch.done then
		ui.classes(stKey, "ho-done")
		ui.text(stKey, "Done")
	else
		ui.classes(stKey, "ho-dot-ok")
	end
end

local function renderProject(
	ui: PaneUI,
	slotKey: string,
	p: ProjectView,
	keyPrefix: string,
	showHostTag: boolean,
	enableDrag: boolean
)
	local isOpen = p.state ~= "base"
	local rowKey = keyPrefix .. "proj_" .. tostring(p.index)
	local avKey = rowKey .. "_av"
	local nmKey = rowKey .. "_nm"
	local plusKey = keyPrefix .. "plus_" .. tostring(p.index)
	local colorAttr = if p.color ~= "" then p.color else "slate"
	local ownedChildren: { string } = {}
	local ownedElapsed: { string } = {}
	local ownedDrag: { string } = {}
	slotOwnedChildren[slotKey] = ownedChildren
	slotOwnedElapsed[slotKey] = ownedElapsed
	slotOwnedDrag[slotKey] = ownedDrag

	if isOpen then
		local cardKey = keyPrefix .. "card_" .. tostring(p.index)
		local hasChildren = #p.children > 0
		local isFolded = (p.collapsed == true) and hasChildren
		slotRootNodes[slotKey] = cardKey
		local cardCls = "ho-proj-card"
		if p.selected then
			cardCls = cardCls .. " ho-proj-card-sel"
		end
		if p.state == "working" then
			cardCls = cardCls .. " ho-proj-card-work"
		elseif p.state == "waiting" then
			cardCls = cardCls .. " ho-proj-card-wait"
		end
		if isFolded then
			cardCls = cardCls .. " ho-proj-card-fold"
		end
		ui.el(cardKey, slotKey, "div")
		ui.classes(cardKey, cardCls)
		ui.attr(cardKey, "data-color", colorAttr)

		ui.el(rowKey, cardKey, "div")
		ui.classes(rowKey, "ho-proj-row")
		ui.attr(rowKey, "role", "button")
		ui.attr(rowKey, "title", p.host .. " · " .. p.shortPath)
		ui.bind(rowKey, "click")
		ui.bind(rowKey, "contextmenu")
		if enableDrag and keyPrefix == "" then
			ui.drag(rowKey, "proj:" .. projectToken(p), { threshold = 6, axis = "y" })
			ui.bind(rowKey, "pointerdown")
			ui.bind(rowKey, "pointerup")
			ui.bind(rowKey, "pointercancel")
			projDragKeys[rowKey] = true
			table.insert(ownedDrag, rowKey)
		end

		if hasChildren then
			local pfoldKey = keyPrefix .. "pfold_" .. tostring(p.index)
			ui.el(pfoldKey, rowKey, "span")
			ui.classes(pfoldKey, "ho-pfold")
			ui.attr(pfoldKey, "role", "button")
			ui.attr(pfoldKey, "title", if isFolded then ("Expand " .. tostring(#p.children) .. " tabs") else ("Collapse " .. tostring(#p.children) .. " tabs"))
			ui.attr(pfoldKey, "aria-label", if isFolded then ("Expand " .. p.name) else ("Collapse " .. p.name))
			ui.icon(pfoldKey, if isFolded then "chev-r" else "chev")
			ui.bind(pfoldKey, "click")
		end

		ui.el(avKey, rowKey, "span")
		ui.classes(avKey, "ho-av ho-av-open")
		ui.attr(avKey, "data-color", colorAttr)
		ui.text(avKey, p.avatar)

		local nmCls = "ho-pname ho-pname-open"
		if p.state == "working" then
			nmCls = nmCls .. " ho-pname-work"
		elseif p.state == "waiting" then
			nmCls = nmCls .. " ho-pname-wait"
		end
		ui.el(nmKey, rowKey, "span")
		ui.classes(nmKey, nmCls)
		ui.attr(nmKey, "data-color", colorAttr)
		ui.text(nmKey, p.name)

		if p.branch and p.branch ~= "" then
			local brKey = rowKey .. "_br"
			ui.el(brKey, rowKey, "span")
			ui.classes(brKey, "ho-branch")
			ui.attr(brKey, "title", "Git branch: " .. p.branch)
			ui.text(brKey, p.branch)
		end

		if showHostTag and p.host ~= "local" then
			local htKey = rowKey .. "_ht"
			ui.el(htKey, rowKey, "span")
			ui.classes(htKey, "ho-host-tag")
			ui.text(htKey, p.host)
		end

		if p.pinned then
			local pnKey = rowKey .. "_pn"
			ui.el(pnKey, rowKey, "span")
			ui.classes(pnKey, "ho-pin-ic")
			ui.icon(pnKey, "pin")
		end

		if isFolded then
			local cntKey = rowKey .. "_pcnt"
			ui.el(cntKey, rowKey, "span")
			ui.classes(cntKey, "ho-pcount")
			ui.text(cntKey, tostring(#p.children))
		end

		if (not hasChildren) or isFolded then
			local stKey = rowKey .. "_st"
			ui.el(stKey, rowKey, "span")
			if p.state == "waiting" then
				ui.classes(stKey, "ho-need")
				ui.text(stKey, "Needs you")
			elseif p.state == "working" then
				ui.classes(stKey, if isFolded then "ho-ring-work ho-ring-sm" else "ho-ring-work")
			elseif isFolded and p.hasDone then
				ui.classes(stKey, "ho-done")
				ui.text(stKey, "Done")
			else
				ui.classes(stKey, "ho-dot-ok")
			end
		end

		ui.el(plusKey, rowKey, "span")
		ui.classes(plusKey, "ho-plus")
		ui.attr(plusKey, "role", "button")
		ui.attr(plusKey, "aria-label", "New tab in " .. p.name)
		ui.icon(plusKey, "plus")
		ui.bind(plusKey, "click")

		if hasChildren and not isFolded then
			local treeKey = cardKey .. "_tree"
			ui.el(treeKey, cardKey, "div")
			ui.classes(treeKey, "ho-tree")
			for ci, ch in p.children do
				renderChildRow(ui, treeKey, keyPrefix, p.index, ci, ch, p.selected, ownedChildren, ownedElapsed)
			end
		end
	else
		slotRootNodes[slotKey] = rowKey
		ui.el(rowKey, slotKey, "div")
		ui.classes(rowKey, "ho-proj-sleep")
		ui.attr(rowKey, "role", "button")
		ui.attr(rowKey, "title", p.host .. " · " .. p.shortPath)
		ui.bind(rowKey, "click")
		ui.bind(rowKey, "contextmenu")
		if enableDrag and keyPrefix == "" then
			ui.drag(rowKey, "proj:" .. projectToken(p), { threshold = 6, axis = "y" })
			ui.bind(rowKey, "pointerdown")
			ui.bind(rowKey, "pointerup")
			ui.bind(rowKey, "pointercancel")
			projDragKeys[rowKey] = true
			table.insert(ownedDrag, rowKey)
		end

		ui.el(avKey, rowKey, "span")
		ui.classes(avKey, "ho-av ho-av-sleep")
		ui.attr(avKey, "data-color", colorAttr)
		ui.text(avKey, p.avatar)

		ui.el(nmKey, rowKey, "span")
		ui.classes(nmKey, "ho-pname ho-pname-sleep")
		ui.text(nmKey, p.name)

		if p.branch and p.branch ~= "" then
			local brKey = rowKey .. "_br"
			ui.el(brKey, rowKey, "span")
			ui.classes(brKey, "ho-branch")
			ui.attr(brKey, "title", "Git branch: " .. p.branch)
			ui.text(brKey, p.branch)
		end

		if showHostTag and p.host ~= "local" then
			local htKey = rowKey .. "_ht"
			ui.el(htKey, rowKey, "span")
			ui.classes(htKey, "ho-host-tag")
			ui.text(htKey, p.host)
		end

		if p.pinned then
			local pnKey = rowKey .. "_pn"
			ui.el(pnKey, rowKey, "span")
			ui.classes(pnKey, "ho-pin-ic")
			ui.icon(pnKey, "pin")
		end

		ui.el(plusKey, rowKey, "span")
		ui.classes(plusKey, "ho-plus ho-plus-hover")
		ui.attr(plusKey, "role", "button")
		ui.attr(plusKey, "aria-label", "New tab in " .. p.name)
		ui.icon(plusKey, "plus")
		ui.bind(plusKey, "click")
	end
end

local function sortProjects(list: { ProjectView })
	if currentSortMode == "manual" then
		table.sort(list, function(a, b)
			return a.index < b.index
		end)
		return
	end
	local function rankOf(p: ProjectView): number
		if p.state == "waiting" then
			return 1
		elseif p.state == "working" then
			return 2
		elseif p.hasDone then
			return 3
		elseif p.state == "idle" then
			return 4
		else
			return 5
		end
	end
	table.sort(list, function(a, b)
		local ra = rankOf(a)
		local rb = rankOf(b)
		if ra ~= rb then
			return ra < rb
		end
		return a.index < b.index
	end)
end

local function clearSlot(ui: PaneUI, slotKey: string)
	lastProjectSigs[slotKey] = ""
	local rootNode = slotRootNodes[slotKey]
	if rootNode then
		ui.remove(rootNode)
		slotRootNodes[slotKey] = nil
	end
	local oc = slotOwnedChildren[slotKey]
	if oc then
		for _, k in oc do
			childByKey[k] = nil
		end
		slotOwnedChildren[slotKey] = nil
	end
	local oe = slotOwnedElapsed[slotKey]
	if oe then
		for _, k in oe do
			liveElapsedKeys[k] = nil
		end
		slotOwnedElapsed[slotKey] = nil
	end
	local od = slotOwnedDrag[slotKey]
	if od then
		for _, k in od do
			projDragKeys[k] = nil
		end
		slotOwnedDrag[slotKey] = nil
	end
end

local function buildProjectSig(p: ProjectView, meta: SlotMeta): string
	local parts = {
		tostring(p.index),
		p.id,
		p.name,
		p.avatar,
		p.color,
		p.host,
		p.groupId,
		if p.pinned then "1" else "0",
		if p.collapsed then "1" else "0",
		p.shortPath,
		p.branch or "",
		if p.selected then "1" else "0",
		p.state,
		if p.hasDone then "1" else "0",
		if meta.showHostTag then "1" else "0",
		if meta.enableDrag then "1" else "0",
	}
	for _, ch in p.children do
		-- Omit volatile ch.elapsed string (patched in place via ui.text + title)
		table.insert(parts, table.concat({
			"C",
			tostring(ch.tabId),
			tostring(ch.paneId),
			ch.label,
			ch.fullLabel or "",
			ch.kind,
			ch.state,
			if ch.focused then "1" else "0",
			if ch.done then "1" else "0",
			if ch.isRenamed then "1" else "0",
			if ch.isSplit then "1" else "0",
		}, "\2"))
	end
	return table.concat(parts, "\1")
end

local function rebuildProjectSlot(ui: PaneUI, slotKey: string, p: ProjectView, meta: SlotMeta)
	local pSig = buildProjectSig(p, meta)
	if lastProjectSigs[slotKey] == pSig then
		return
	end
	clearSlot(ui, slotKey)
	renderProject(ui, slotKey, p, meta.prefix, meta.showHostTag, meta.enableDrag)
	lastProjectSigs[slotKey] = pSig
end

local function patchSectionBadge(ui: PaneUI, meta: SectionMeta, items: { ProjectView })
	local waitingHere = 0
	local workingHere = 0
	for _, p in items do
		if p.state == "waiting" then
			waitingHere += 1
		elseif p.state == "working" then
			workingHere += 1
		end
	end
	local bSig = tostring(waitingHere) .. ":" .. tostring(workingHere) .. ":" .. tostring(#items)
	if sectionBadgeSigs[meta.secKey] == bSig then
		return
	end
	sectionBadgeSigs[meta.secKey] = ""
	local barKey = "mbar_" .. meta.secKey
	local bdgKey = barKey .. "_bdg"
	local wnKey = barKey .. "_wn"
	local wkKey = barKey .. "_wk"
	ui.remove(wnKey)
	ui.remove(wkKey)
	if waitingHere > 0 then
		ui.el(wnKey, bdgKey, "span")
		ui.classes(wnKey, "ho-sbadge-warn")
		ui.text(wnKey, tostring(waitingHere))
	elseif workingHere > 0 then
		ui.el(wkKey, bdgKey, "span")
		ui.classes(wkKey, "ho-ring-work ho-ring-sm")
	end
	if meta.kind ~= "pinned" then
		ui.text(barKey .. "_cnt", tostring(#items))
	end
	sectionBadgeSigs[meta.secKey] = bSig
end

local function renderSection(
	ui: PaneUI,
	secKey: string,
	title: string,
	items: { ProjectView },
	collapsed: boolean,
	opts: {
		kind: "host" | "group" | "pinned",
		hostId: string?,
		hostDetail: string?,
		rttMs: number?,
		groupId: string?,
		color: string?,
		connected: boolean?,
		showHostTag: boolean,
		withDivider: boolean,
		enableDrag: boolean,
	}
)
	if opts.withDivider then
		local ruleKey = "rule_" .. secKey
		addDynamic(ui, ruleKey, "scroll", "div")
		ui.classes(ruleKey, "ho-srule")
	end

	local itemIndices: { number } = {}
	for _, p in items do
		table.insert(itemIndices, p.index)
	end
	local secMeta: SectionMeta = {
		kind = opts.kind,
		secKey = secKey,
		wrapKey = "sec_" .. secKey,
		prefix = if opts.kind == "pinned" then "pin_" else "",
		hostId = opts.hostId,
		itemIndices = itemIndices,
	}
	sectionMetas[secKey] = secMeta

	local barKey = "mbar_" .. secKey
	local mainKey = if opts.kind == "pinned" then barKey else (barKey .. "_main")
	addDynamic(ui, barKey, "scroll", "div")
	ui.classes(barKey, if opts.kind == "pinned" then "ho-sbar ho-sbar-pinned" else "ho-sbar")
	if opts.kind == "group" and opts.groupId then
		ui.bind(barKey, "contextmenu")
		ui.bind(barKey, "drop")
		ui.attr(barKey, "data-drop-accept", "proj:")
	end

	-- Split clickable collapse area from trailing ⋯ menu button so clicking ⋯ never bubbles into collapse
	local bodyParent = barKey
	if opts.kind ~= "pinned" then
		ui.el(mainKey, barKey, "div")
		ui.classes(mainKey, "ho-sbar-main")
		ui.attr(mainKey, "role", "button")
		ui.bind(mainKey, "click")
		bodyParent = mainKey

		local chKey = barKey .. "_ch"
		ui.el(chKey, bodyParent, "span")
		ui.classes(chKey, "ho-chev")
		ui.icon(chKey, if collapsed then "chev-r" else "chev")
	end

	if opts.kind == "host" then
		local icKey = barKey .. "_ic"
		ui.el(icKey, bodyParent, "span")
		ui.classes(icKey, "ho-sec-ic")
		ui.icon(icKey, if opts.hostId == "local" then "monitor" else "server")
	elseif opts.kind == "group" then
		local dtKey = barKey .. "_dt"
		ui.el(dtKey, bodyParent, "span")
		ui.classes(dtKey, "ho-gdot")
		ui.attr(dtKey, "data-color", opts.color or "slate")
	end

	local nmKey = barKey .. "_nm"
	ui.el(nmKey, bodyParent, "span")
	ui.classes(nmKey, if opts.kind == "pinned" then "ho-eyebrow" else "ho-sname")
	ui.text(nmKey, title)

	-- Dedicated badge container keeps DOM order stable during in-place updates
	local bdgKey = barKey .. "_bdg"
	ui.el(bdgKey, bodyParent, "span")
	ui.classes(bdgKey, "ho-sbar-bdg")

	if opts.kind ~= "pinned" then
		local cntKey = barKey .. "_cnt"
		ui.el(cntKey, bodyParent, "span")
		ui.classes(cntKey, "ho-scount")
		ui.text(cntKey, tostring(#items))
	end

	patchSectionBadge(ui, secMeta, items)

	if opts.kind == "host" and opts.hostId ~= "local" then
		if type(opts.rttMs) == "number" and opts.hostId then
			local rttKey = barKey .. "_rtt"
			local txt = tostring(opts.rttMs) .. "ms"
			ui.el(rttKey, bodyParent, "span")
			ui.classes(rttKey, "ho-rtt")
			ui.text(rttKey, txt)
			liveRttKeys[rttKey] = { hostId = opts.hostId, lastText = txt }
		end
		local dotKey = barKey .. "_conn"
		local isConn = opts.connected == true
		local detail = opts.hostDetail or (if isConn then "Connected" else "SSH fallback")
		ui.el(dotKey, bodyParent, "span")
		ui.classes(dotKey, if isConn then "ho-cd-on" else "ho-cd-off")
		ui.attr(dotKey, "title", detail)
		if opts.hostId then
			liveHostDotKeys[dotKey] = { hostId = opts.hostId, lastDetail = detail, lastConnected = isConn }
		end
	end

	if opts.kind == "group" and opts.groupId and opts.groupId ~= "__none__" then
		local mrKey = "gmore:" .. opts.groupId
		ui.el(mrKey, barKey, "span")
		ui.classes(mrKey, "ho-gmore")
		ui.attr(mrKey, "role", "button")
		ui.attr(mrKey, "aria-label", "Group options for " .. title)
		ui.icon(mrKey, "more")
		ui.bind(mrKey, "click")
	end

	if opts.kind == "pinned" or not collapsed then
		local grpWrap = "sec_" .. secKey
		addDynamic(ui, grpWrap, "scroll", "div")
		ui.classes(grpWrap, "ho-group")
		if #items == 0 then
			local emKey = grpWrap .. "_em"
			ui.el(emKey, grpWrap, "div")
			ui.classes(emKey, "ho-group-empty")
			ui.text(emKey, if opts.kind == "group" then "Drop projects here" else "No projects")
		else
			local prefix = if opts.kind == "pinned" then "pin_" else ""
			for _, p in items do
				local slotKey = prefix .. "pslot_" .. tostring(p.index)
				ui.el(slotKey, grpWrap, "div")
				ui.classes(slotKey, "ho-pslot")
				local meta: SlotMeta = {
					projIdx = p.index,
					prefix = prefix,
					showHostTag = opts.showHostTag,
					enableDrag = opts.enableDrag,
				}
				slotMetas[slotKey] = meta
				rebuildProjectSlot(ui, slotKey, p, meta)
			end
		end
	end
end

local function buildSegSig(model: SidebarModel): string
	local parts = { model.scope }
	for _, h in model.hosts do
		table.insert(parts, h.id)
		table.insert(parts, h.label)
		table.insert(parts, if h.connected then "1" else "0")
	end
	return table.concat(parts, "\1")
end

local function buildLayoutSig(
	model: SidebarModel,
	activeQuery: string,
	sectionPlans: { { sig: string } }
): string
	local parts = {
		if model.panelCollapsed then "1" else "0",
		if model.activeOnly then "1" else "0",
		if model.stripPrefixes ~= false then "1" else "0",
		model.sortMode or "status",
		activeQuery,
		model.scope,
		model.viewMode,
	}
	local ck = {}
	for k, v in model.collapsed do
		if v then
			table.insert(ck, k)
		end
	end
	table.sort(ck)
	table.insert(parts, table.concat(ck, ","))
	for _, h in model.hosts do
		-- Omit volatile rttMs/detail (patched in place via ui.text/ui.attr)
		local hasRtt = if type(h.rttMs) == "number" then "1" else "0"
		table.insert(parts, "H:" .. h.id .. ":" .. h.label .. ":" .. (if h.connected then "1" else "0") .. ":" .. hasRtt)
	end
	for _, g in model.groups do
		table.insert(parts, "G:" .. g.id .. ":" .. tostring(g.index) .. ":" .. g.name .. ":" .. g.color)
	end
	for _, sp in sectionPlans do
		table.insert(parts, sp.sig)
	end
	return table.concat(parts, "\1")
end

local function patchLiveMetrics(ui: PaneUI, model: SidebarModel)
	if model.panelCollapsed then
		return
	end
	local elByProjPane: { [string]: string } = {}
	for _, p in model.projects do
		for _, ch in p.children do
			if ch.state == "working" or ch.state == "waiting" or ch.done then
				elByProjPane[tostring(p.index) .. ":" .. tostring(ch.paneId)] = ch.elapsed or ""
			end
		end
	end
	for elKey, meta in liveElapsedKeys do
		local nextTxt = elByProjPane[tostring(meta.projIdx) .. ":" .. tostring(meta.paneId)]
		if nextTxt ~= nil and nextTxt ~= meta.lastText then
			meta.lastText = nextTxt
			ui.text(elKey, nextTxt)
			ui.attr(meta.rowKey, "title", if nextTxt ~= "" then (meta.tipBase .. " · " .. nextTxt) else meta.tipBase)
		end
	end
	local rttByHost: { [string]: string } = {}
	local hostById: { [string]: HostView } = {}
	for _, h in model.hosts do
		hostById[h.id] = h
		if type(h.rttMs) == "number" then
			rttByHost[h.id] = tostring(h.rttMs) .. "ms"
		end
	end
	for rttKey, meta in liveRttKeys do
		local nextTxt = rttByHost[meta.hostId]
		if nextTxt ~= nil and nextTxt ~= meta.lastText then
			meta.lastText = nextTxt
			ui.text(rttKey, nextTxt)
		end
	end
	for dotKey, meta in liveHostDotKeys do
		local h = hostById[meta.hostId]
		if h then
			local isConn = h.connected == true
			local nextDetail = h.detail or (if isConn then "Connected" else "SSH fallback")
			if nextDetail ~= meta.lastDetail then
				meta.lastDetail = nextDetail
				ui.attr(dotKey, "title", nextDetail)
			end
			if isConn ~= meta.lastConnected then
				meta.lastConnected = isConn
				ui.classes(dotKey, if isConn then "ho-cd-on" else "ho-cd-off")
			end
		end
	end
	for sKey, meta in liveSegTitleKeys do
		local h = hostById[meta.hostId]
		if h then
			local nextDetail = h.detail or ""
			if nextDetail ~= meta.lastDetail then
				meta.lastDetail = nextDetail
				ui.attr(sKey, "title", nextDetail)
			end
		end
	end
end

local function buildSingleTopTabSig(tab: TopTabView, canDragTop: boolean): string
	return table.concat({
		tostring(tab.id),
		tostring(tab.position),
		tostring(tab.paneId),
		tostring(tab.paneCount),
		tab.label,
		tab.fullLabel or "",
		tab.kind,
		tab.state,
		if tab.shown then "1" else "0",
		if tab.done then "1" else "0",
		if tab.isRenamed then "1" else "0",
		if canDragTop then "1" else "0",
	}, "\2")
end

local function applyTopTabContent(ui: PaneUI, tKey: string, tab: TopTabView, canDragTop: boolean, refreshDrag: boolean)
	local icWrapKey = tKey .. "_icw"
	local icKey = tKey .. "_ic"
	local nmKey = tKey .. "_nm"
	local cntKey = tKey .. "_cnt"
	local isSplitTab = (tab.paneCount > 1)

	local tCls = if tab.shown then "ho-ttab ho-ttab-on" else "ho-ttab"
	if isSplitTab then
		tCls = tCls .. " ho-is-split"
	end
	ui.classes(tKey, tCls)
	ui.attr(tKey, "aria-selected", if tab.shown then "true" else "false")
	local tip = if tab.fullLabel and tab.fullLabel ~= "" then tab.fullLabel else tab.label
	if isSplitTab then
		tip = tip .. " · Drag to bar to separate or down to re-split"
	elseif canDragTop then
		tip = tip .. " · Drag to reorder or pull down to split"
	end
	ui.attr(tKey, "title", tip)

	-- Rebuild icon node inside its dedicated wrapper so icon<->dot<->ring swaps never reorder children
	ui.remove(icKey)
	ui.el(icKey, icWrapKey, "span")
	if tab.state == "waiting" then
		ui.classes(icKey, "ho-ttab-dot-wait")
	elseif tab.state == "working" then
		ui.classes(icKey, "ho-ring-work ho-ring-sm")
	elseif tab.done then
		ui.classes(icKey, "ho-ttab-dot-done")
	elseif tab.kind == "agent" then
		ui.classes(icKey, "ho-ttab-ic ho-child-ic-agent")
		ui.icon(icKey, "sparkle")
	elseif tab.kind == "term" then
		ui.classes(icKey, "ho-ttab-ic")
		ui.icon(icKey, "terminal")
	else
		ui.classes(icKey, "ho-ttab-ic")
		ui.icon(icKey, "box")
	end

	ui.text(nmKey, tab.label)

	if tab.paneCount > 1 then
		ui.classes(cntKey, "ho-ttab-cnt")
		ui.attr(cntKey, "title", tostring(tab.paneCount) .. " split panes")
		ui.text(cntKey, tostring(tab.paneCount))
	else
		ui.classes(cntKey, "ho-ttab-cnt ho-hidden")
	end

	-- Keep drag payload paneId fresh on single-tab updates without rebuilding the whole strip
	if refreshDrag and canDragTop then
		ui.drag(
			tKey,
			"tab:top:" .. tostring(tab.position) .. ":" .. tostring(tab.paneId) .. ":" .. tostring(tab.id),
			{ threshold = 6, axis = "both" }
		)
	end
end

local function renderTopTabbar(ui: PaneUI, model: SidebarModel)
	local sess = model.activeSession
	if not sess then
		if topOrderSig ~= "none" then
			table.clear(topTabByKey)
			table.clear(topTabNodes)
			table.clear(topTabSigs)
			clearList(ui, topNodes)
			topOrderSig = "none"
			lastTopSessSig = ""
			lastShownTabId = nil
			lastHasAnySplit = false
		end
		ui.classes("tbar", "ho-tbar ho-hidden")
		return
	end
	ui.classes("tbar", "ho-tbar")

	-- Re-scroll active tab into view when the 116px split-detach slot appears or disappears
	local hasAnySplit = false
	for _, tab in sess.tabs do
		if tab.paneCount > 1 then
			hasAnySplit = true
			break
		end
	end
	if not hasAnySplit then
		for _, p in model.projects do
			if p.selected then
				for _, ch in p.children do
					if ch.isSplit then
						hasAnySplit = true
						break
					end
				end
				break
			end
		end
	end
	if hasAnySplit ~= lastHasAnySplit then
		lastHasAnySplit = hasAnySplit
		lastShownTabId = nil
	end

	-- Session pill (persistent nodes; patch only when id/name/color change)
	local sessSig = tostring(sess.id) .. "\1" .. sess.name .. "\1" .. sess.color
	if sessSig ~= lastTopSessSig then
		lastTopSessSig = ""
		ui.attr("tbar_sess_dot", "data-color", if sess.color ~= "" then sess.color else "slate")
		ui.text("tbar_sess_nm", sess.name)
		lastTopSessSig = sessSig
	end

	-- Order/drag-capability signature keeps persistent tbar_tabs (and scrollLeft) intact across updates;
	-- paneId is excluded so inner split-pane focus changes only update that single tab's drag payload.
	local orderParts = { tostring(sess.id) }
	local shownTabId: number? = nil
	for _, tab in sess.tabs do
		local isSplitTab = (tab.paneCount > 1)
		local canDragTop = (#sess.tabs > 1) or isSplitTab
		table.insert(orderParts, tostring(tab.id) .. ":" .. tostring(tab.position) .. ":" .. (if canDragTop then "1" else "0"))
		if tab.shown then
			shownTabId = tab.id
		end
	end
	local orderSig = table.concat(orderParts, ",")

	if orderSig ~= topOrderSig then
		topOrderSig = ""
		table.clear(topTabByKey)
		table.clear(topTabNodes)
		table.clear(topTabSigs)
		clearList(ui, topNodes)

		for _, tab in sess.tabs do
			local tKey = "ttab_" .. tostring(tab.position) .. "_" .. tostring(tab.id)
			local icWrapKey = tKey .. "_icw"
			local nmKey = tKey .. "_nm"
			local cntKey = tKey .. "_cnt"
			local clsKey = "tcls_" .. tostring(tab.id)
			local isSplitTab = (tab.paneCount > 1)
			local canDragTop = (#sess.tabs > 1) or isSplitTab

			topTabByKey[tKey] = { tab = tab, draggable = canDragTop }
			topTabNodes[tab.id] = tKey

			ui.el(tKey, "tbar_tabs", "div")
			table.insert(topNodes, tKey)
			ui.attr(tKey, "role", "tab")
			ui.bind(tKey, "click")
			ui.bind(tKey, "contextmenu")
			if canDragTop then
				ui.bind(tKey, "pointerdown")
				ui.bind(tKey, "pointerup")
				ui.bind(tKey, "pointercancel")
				ui.drag(
					tKey,
					"tab:top:" .. tostring(tab.position) .. ":" .. tostring(tab.paneId) .. ":" .. tostring(tab.id),
					{ threshold = 6, axis = "both" }
				)
			end
			ui.attr(tKey, "data-drop-accept", "tab:")
			ui.bind(tKey, "drop")

			ui.el(icWrapKey, tKey, "span")
			ui.classes(icWrapKey, "ho-ttab-icw")

			ui.el(nmKey, tKey, "span")
			ui.classes(nmKey, "ho-ttab-nm")

			ui.el(cntKey, tKey, "span")
			ui.classes(cntKey, "ho-ttab-cnt ho-hidden")

			ui.el(clsKey, tKey, "span")
			ui.classes(clsKey, "ho-ttab-x")
			ui.attr(clsKey, "role", "button")
			ui.attr(clsKey, "aria-label", "Close tab")
			ui.icon(clsKey, "x")
			ui.bind(clsKey, "click")

			local tSig = buildSingleTopTabSig(tab, canDragTop)
			topTabSigs[tab.id] = ""
			applyTopTabContent(ui, tKey, tab, canDragTop, false)
			topTabSigs[tab.id] = tSig
		end
		topOrderSig = orderSig
		-- Force scroll_into_view after rebuilding the strip
		lastShownTabId = nil
	else
		for _, tab in sess.tabs do
			local tKey = topTabNodes[tab.id]
			if tKey then
				local isSplitTab = (tab.paneCount > 1)
				local canDragTop = (#sess.tabs > 1) or isSplitTab
				topTabByKey[tKey] = { tab = tab, draggable = canDragTop }
				local tSig = buildSingleTopTabSig(tab, canDragTop)
				if tSig ~= topTabSigs[tab.id] then
					topTabSigs[tab.id] = ""
					applyTopTabContent(ui, tKey, tab, canDragTop, true)
					topTabSigs[tab.id] = tSig
				end
			end
		end
	end

	if shownTabId ~= nil and shownTabId ~= lastShownTabId and topTabNodes[shownTabId] then
		lastShownTabId = shownTabId
		ui.scroll_into_view(topTabNodes[shownTabId], "nearest")
	end
end

local function renderFooter(
	ui: PaneUI,
	model: SidebarModel,
	activeQuery: string,
	filteredCount: number,
	effectiveGroupView: boolean
)
	local footSig = table.concat({
		tostring(model.openCount),
		tostring(model.workingCount),
		tostring(model.waitingCount),
		tostring(model.doneCount or 0),
		tostring(model.totalCount),
		tostring(#model.hosts),
		tostring(filteredCount),
		model.scope,
		if activeQuery ~= "" then "1" else "0",
		if model.activeOnly then "1" else "0",
		if effectiveGroupView then "1" else "0",
	}, "\1")
	if footSig == lastFootSig then
		return
	end
	lastFootSig = ""
	ui.remove("ft_stat")
	ui.remove("ft_warn")
	ui.remove("ft_mode")

	ui.el("ft_stat", "foot", "span")
	ui.classes("ft_stat", "ho-foot-stat")
	if model.openCount > 0 then
		local parts = { tostring(model.openCount) .. " open" }
		if model.workingCount > 0 then
			table.insert(parts, tostring(model.workingCount) .. " working")
		end
		ui.text("ft_stat", table.concat(parts, " · "))
	elseif model.scope ~= "all" or activeQuery ~= "" or model.activeOnly then
		ui.text("ft_stat", tostring(filteredCount) .. " of " .. tostring(model.totalCount) .. " projects")
	else
		ui.text("ft_stat", tostring(model.totalCount) .. " projects · " .. tostring(#model.hosts) .. " hosts")
	end

	local doneCnt = model.doneCount or 0
	if model.waitingCount > 0 then
		ui.el("ft_warn", "foot", "span")
		ui.classes("ft_warn", "ho-foot-warn ho-foot-warn-btn")
		ui.attr("ft_warn", "role", "button")
		ui.attr("ft_warn", "title", "Jump to next agent needing attention (Alt+Shift+N)")
		local label = tostring(model.waitingCount) .. " need you"
		if doneCnt > 0 then
			label = label .. " · " .. tostring(doneCnt) .. " done"
		end
		ui.text("ft_warn", label)
		ui.bind("ft_warn", "click")
	elseif doneCnt > 0 then
		ui.el("ft_warn", "foot", "span")
		ui.classes("ft_warn", "ho-foot-done ho-foot-warn-btn")
		ui.attr("ft_warn", "role", "button")
		ui.attr("ft_warn", "title", "Jump to unread completed tab (Alt+Shift+N)")
		ui.text("ft_warn", tostring(doneCnt) .. " done")
		ui.bind("ft_warn", "click")
	end

	ui.el("ft_mode", "foot", "span")
	ui.classes("ft_mode", "ho-foot-mode")
	ui.attr("ft_mode", "role", "button")
	ui.text("ft_mode", if effectiveGroupView then "By group" else (if model.scope == "all" then "By host" else "Flat"))
	ui.bind("ft_mode", "click")

	lastFootSig = footSig
end

local function render(ui: PaneUI, model: SidebarModel)
	lastModel = model
	renderTopTabbar(ui, model)
	currentViewMode = model.viewMode
	currentSortMode = if model.sortMode == "manual" then "manual" else "status"
	currentStripPrefixes = (model.stripPrefixes ~= false)
	currentScope = model.scope
	if not draggingFt and type(model.ftWidth) == "number" then
		currentFtWidth = clampFtWidth(model.ftWidth)
	end
	if not draggingSb and type(model.sbWidth) == "number" then
		currentSbWidth = clampSbWidth(model.sbWidth)
	end
	hasCustomPanelHeight = (model.hasCustomHeight == true)

	-- Panel collapse state
	ui.classes("root", if model.panelCollapsed then "ho-root ho-root-collapsed" else "ho-root")
	ui.classes("ho_clip", if model.panelCollapsed then "ho-clip ho-clip-collapsed" else "ho-clip")
	ui.classes(
		"btn_collapse",
		if model.panelCollapsed and model.waitingCount > 0
			then "ho-head-toggle ho-head-toggle-warn"
			else "ho-head-toggle"
	)
	ui.icon("head_chev", if model.panelCollapsed then "chev-r" else "chev")
	ui.classes("toolbar", if model.panelCollapsed then "ho-toolbar ho-hidden" else "ho-toolbar")
	ui.classes("search_bar", if (not model.panelCollapsed and model.searchOpen) then "ho-search" else "ho-search ho-hidden")
	ui.classes("scroll", if model.panelCollapsed then "ho-scroll ho-hidden" else "ho-scroll")
	ui.classes("foot", if model.panelCollapsed then "ho-foot ho-hidden" else "ho-foot")

	ui.remove("head_summary")
	if model.panelCollapsed then
		local parts = { tostring(model.openCount) .. " open" }
		if model.workingCount > 0 then
			table.insert(parts, tostring(model.workingCount) .. "w")
		end
		if model.waitingCount > 0 then
			table.insert(parts, tostring(model.waitingCount) .. "!")
		end
		ui.el("head_summary", "btn_collapse", "span")
		ui.classes("head_summary", "ho-head-summary")
		ui.text("head_summary", table.concat(parts, " · "))
	end

	-- Header icon buttons state
	ui.classes(
		"btn_active",
		if model.activeOnly
			then "ho-icbtn ho-icbtn-on"
			elseif model.waitingCount > 0 then "ho-icbtn ho-icbtn-warn"
			else "ho-icbtn"
	)
	ui.classes(
		"btn_active_badge",
		if model.waitingCount > 0 then "ho-icbtn-badge" else "ho-icbtn-badge ho-hidden"
	)

	-- Inline search bar sync (keep localSearchText authoritative while typing)
	local activeQuery = localSearchText
	if not model.searchOpen and model.searchQuery == "" and localSearchText ~= "" then
		localSearchText = ""
		activeQuery = ""
		ui.field("search_input", "")
	end
	local hasQuery = (activeQuery ~= "")
	ui.classes("btn_search", if (model.searchOpen or hasQuery) then "ho-icbtn ho-icbtn-on" else "ho-icbtn")
	ui.classes("search_clear", if hasQuery then "ho-search-clear" else "ho-search-clear ho-hidden")
	if model.searchOpen and not lastSearchOpen and not model.panelCollapsed then
		ui.focus("search_input")
	end
	lastSearchOpen = model.searchOpen and not model.panelCollapsed

	-- Segmented host scope control (rebuild only when scope/hosts change)
	local segSig = buildSegSig(model)
	if segSig ~= lastSegSig then
		lastSegSig = ""
		table.clear(liveSegTitleKeys)
		clearList(ui, segNodes)
		local segs: { { id: string, label: string, showDot: boolean, connected: boolean, detail: string? } } = {
			{ id = "all", label = "All", showDot = false, connected = true, detail = "All hosts" },
		}
		for _, h in model.hosts do
			table.insert(segs, {
				id = h.id,
				label = h.label,
				showDot = (h.id ~= "local"),
				connected = h.connected,
				detail = h.detail,
			})
		end
		for _, s in segs do
			local sKey = "seg:" .. s.id
			addSegNode(ui, sKey, "seg_track", "div")
			ui.classes(sKey, if model.scope == s.id then "ho-seg ho-seg-on" else "ho-seg")
			ui.attr(sKey, "role", "button")
			if s.detail and s.detail ~= "" then
				ui.attr(sKey, "title", s.detail)
			end
			if s.id ~= "all" then
				liveSegTitleKeys[sKey] = { hostId = s.id, lastDetail = s.detail or "" }
			end
			ui.bind(sKey, "click")

			if s.showDot then
				local dKey = sKey .. "_dot"
				ui.el(dKey, sKey, "span")
				ui.classes(dKey, if s.connected then "ho-seg-dot ho-seg-dot-on" else "ho-seg-dot")
			end

			local lKey = sKey .. "_lbl"
			ui.el(lKey, sKey, "span")
			ui.classes(lKey, "ho-seg-lbl")
			ui.text(lKey, s.label)
		end
		lastSegSig = segSig
	end

	-- View mode button beside segmented track: works consistently across All / Local / Remote!
	local effectiveGroupView = (model.viewMode == "group")
	local altViewLabel = if model.scope == "all" then "By host" else "Flat list"
	ui.icon("btn_viewmode_ic", if effectiveGroupView then "layers" else (if model.scope == "all" then "server" else "list"))
	ui.classes("btn_viewmode", if effectiveGroupView then "ho-mode-btn ho-mode-btn-on" else "ho-mode-btn")
	ui.attr(
		"btn_viewmode",
		"title",
		if effectiveGroupView
			then "Viewing by custom group (click for " .. altViewLabel .. ")"
			else "Viewing " .. altViewLabel .. " (click for By group)"
	)

	-- Always refresh lookup maps for context menus even on incremental updates
	local projByIdx: { [number]: ProjectView } = {}
	table.clear(projectIndexMap)
	table.clear(groupById)
	for _, p in model.projects do
		projectIndexMap[p.index] = p
		projByIdx[p.index] = p
	end
	for _, g in model.groups do
		groupById[g.id] = g
	end
	totalGroups = #model.groups

	if model.panelCollapsed then
		if lastLayoutSig ~= "collapsed" then
			lastLayoutSig = ""
			table.clear(childByKey)
			table.clear(liveElapsedKeys)
			table.clear(liveRttKeys)
			table.clear(liveHostDotKeys)
			table.clear(projDragKeys)
			table.clear(lastProjectSigs)
			table.clear(slotMetas)
			table.clear(slotRootNodes)
			table.clear(slotOwnedChildren)
			table.clear(slotOwnedElapsed)
			table.clear(slotOwnedDrag)
			table.clear(sectionMetas)
			table.clear(sectionBadgeSigs)
			clearList(ui, dynamicNodes)
			lastFootSig = ""
			ui.remove("ft_stat")
			ui.remove("ft_warn")
			ui.remove("ft_mode")
			lastLayoutSig = "collapsed"
		end
		return
	end

	-- Compute ordered section plan first so layoutSig detects any membership/order change
	local qLower = activeQuery:lower()
	local filtered: { ProjectView } = {}
	local pinnedItems: { ProjectView } = {}
	for _, p in model.projects do
		local inScope = (model.scope == "all") or (p.host == model.scope)
		if inScope and (not model.activeOnly or p.state ~= "base") and matchesQuery(p, qLower) then
			table.insert(filtered, p)
			if p.pinned then
				table.insert(pinnedItems, p)
			end
		end
	end

	type SectionPlan = {
		sig: string,
		kind: "host" | "group" | "pinned" | "empty" | "flat",
		secKey: string,
		title: string,
		items: { ProjectView },
		collapsed: boolean,
		hostId: string?,
		hostDetail: string?,
		rttMs: number?,
		groupId: string?,
		color: string?,
		connected: boolean?,
		showHostTag: boolean,
		withDivider: boolean,
		enableDrag: boolean,
	}
	local plans: { SectionPlan } = {}
	local hasDivider = false
	if #pinnedItems > 0 and qLower == "" then
		sortProjects(pinnedItems)
		table.insert(plans, {
			sig = "pinned:" .. makeMemberSig(pinnedItems),
			kind = "pinned",
			secKey = "pinned",
			title = "Pinned",
			items = pinnedItems,
			collapsed = false,
			showHostTag = (model.scope == "all"),
			withDivider = false,
			enableDrag = false,
		})
		hasDivider = true
	end

	if #filtered == 0 and (model.activeOnly or qLower ~= "") then
		local emptyText = if model.activeOnly then "No active projects in this view" else "No matching projects"
		table.insert(plans, {
			sig = "empty:" .. emptyText,
			kind = "empty",
			secKey = "empty",
			title = emptyText,
			items = {},
			collapsed = false,
			showHostTag = false,
			withDivider = false,
			enableDrag = false,
		})
	elseif effectiveGroupView then
		local byGroup: { [string]: { ProjectView } } = {}
		local ungrouped: { ProjectView } = {}
		for _, g in model.groups do
			byGroup[g.id] = {}
		end
		for _, p in filtered do
			if p.groupId ~= "" and byGroup[p.groupId] then
				table.insert(byGroup[p.groupId], p)
			else
				table.insert(ungrouped, p)
			end
		end

		local anyRendered = false
		for _, g in model.groups do
			local items = byGroup[g.id]
			local hideEmpty = (model.activeOnly or qLower ~= "" or model.scope ~= "all")
			if #items > 0 or not hideEmpty then
				sortProjects(items)
				local sKey = "grp:" .. g.id
				local isCol = model.collapsed[sKey] == true
				table.insert(plans, {
					sig = "sec:" .. sKey .. ":" .. (if isCol then "c" else "o") .. ":" .. makeMemberSig(items),
					kind = "group",
					secKey = sKey,
					title = g.name,
					items = items,
					collapsed = isCol,
					groupId = g.id,
					color = g.color,
					showHostTag = (model.scope == "all"),
					withDivider = hasDivider,
					enableDrag = true,
				})
				hasDivider = true
				anyRendered = true
			end
		end

		if #ungrouped > 0 or not anyRendered then
			sortProjects(ungrouped)
			local sKey = "grp:__none__"
			local isCol = model.collapsed[sKey] == true
			table.insert(plans, {
				sig = "sec:" .. sKey .. ":" .. (if isCol then "c" else "o") .. ":" .. makeMemberSig(ungrouped),
				kind = "group",
				secKey = sKey,
				title = "Ungrouped",
				items = ungrouped,
				collapsed = isCol,
				groupId = "__none__",
				color = "slate",
				showHostTag = (model.scope == "all"),
				withDivider = hasDivider,
				enableDrag = true,
			})
		end
	elseif model.scope ~= "all" then
		sortProjects(filtered)
		table.insert(plans, {
			sig = "flat:" .. (if hasDivider then "d:" else "") .. makeMemberSig(filtered),
			kind = "flat",
			secKey = "flat",
			title = "",
			items = filtered,
			collapsed = false,
			showHostTag = false,
			withDivider = hasDivider,
			enableDrag = false,
		})
	else
		local byHost: { [string]: { ProjectView } } = {}
		for _, h in model.hosts do
			byHost[h.id] = {}
		end
		for _, p in filtered do
			if not byHost[p.host] then
				byHost[p.host] = {}
			end
			table.insert(byHost[p.host], p)
		end

		for _, h in model.hosts do
			local items = byHost[h.id] or {}
			if #items > 0 or (not model.activeOnly and qLower == "") then
				sortProjects(items)
				local sKey = "host:" .. h.id
				local title = if h.id == "local" then "This computer" else h.label
				local isCol = model.collapsed[sKey] == true
				table.insert(plans, {
					sig = "sec:" .. sKey .. ":" .. (if isCol then "c" else "o") .. ":" .. makeMemberSig(items),
					kind = "host",
					secKey = sKey,
					title = title,
					items = items,
					collapsed = isCol,
					hostId = h.id,
					hostDetail = h.detail,
					rttMs = h.rttMs,
					connected = h.connected,
					showHostTag = false,
					withDivider = hasDivider,
					enableDrag = false,
				})
				hasDivider = true
			end
		end
	end

	local layoutSig = buildLayoutSig(model, activeQuery, plans)
	if layoutSig ~= lastLayoutSig then
		lastLayoutSig = ""
		table.clear(childByKey)
		table.clear(liveElapsedKeys)
		table.clear(liveRttKeys)
		table.clear(liveHostDotKeys)
		table.clear(projDragKeys)
		table.clear(lastProjectSigs)
		table.clear(slotMetas)
		table.clear(slotRootNodes)
		table.clear(slotOwnedChildren)
		table.clear(slotOwnedElapsed)
		table.clear(slotOwnedDrag)
		table.clear(sectionMetas)
		table.clear(sectionBadgeSigs)
		clearList(ui, dynamicNodes)

		for _, pl in plans do
			if pl.kind == "empty" then
				addDynamic(ui, "empty_msg", "scroll", "div")
				ui.classes("empty_msg", "ho-empty")
				ui.text("empty_msg", pl.title)
			elseif pl.kind == "flat" then
				if pl.withDivider then
					addDynamic(ui, "rule_flat", "scroll", "div")
					ui.classes("rule_flat", "ho-srule")
				end
				addDynamic(ui, "sec_flat", "scroll", "div")
				ui.classes("sec_flat", "ho-group")
				local flatIndices: { number } = {}
				for _, p in pl.items do
					table.insert(flatIndices, p.index)
					local slotKey = "pslot_" .. tostring(p.index)
					ui.el(slotKey, "sec_flat", "div")
					ui.classes(slotKey, "ho-pslot")
					local meta: SlotMeta = {
						projIdx = p.index,
						prefix = "",
						showHostTag = false,
						enableDrag = false,
					}
					slotMetas[slotKey] = meta
					rebuildProjectSlot(ui, slotKey, p, meta)
				end
				sectionMetas["flat"] = {
					kind = "flat",
					secKey = "flat",
					wrapKey = "sec_flat",
					prefix = "",
					hostId = nil,
					itemIndices = flatIndices,
				}
			else
				renderSection(ui, pl.secKey, pl.title, pl.items, pl.collapsed, {
					kind = pl.kind,
					hostId = pl.hostId,
					hostDetail = pl.hostDetail,
					rttMs = pl.rttMs,
					groupId = pl.groupId,
					color = pl.color,
					connected = pl.connected,
					showHostTag = pl.showHostTag,
					withDivider = pl.withDivider,
					enableDrag = pl.enableDrag,
				})
			end
		end
		lastLayoutSig = layoutSig
	else
		-- Incremental hot path: reorder changed slots via ui.insert, update only changed cards & badges
		for _, pl in plans do
			local secMeta = sectionMetas[pl.secKey]
			if secMeta then
				if not pl.collapsed and #pl.items > 0 then
					local changed = (#pl.items ~= #secMeta.itemIndices)
					if not changed then
						for i, p in pl.items do
							if p.index ~= secMeta.itemIndices[i] then
								changed = true
								break
							end
						end
					end
					if changed then
						local nextKey: string? = nil
						local newOrder: { number } = table.create(#pl.items)
						for i = #pl.items, 1, -1 do
							local idx = pl.items[i].index
							newOrder[i] = idx
							local sKey = secMeta.prefix .. "pslot_" .. tostring(idx)
							ui.insert(sKey, secMeta.wrapKey, nextKey)
							nextKey = sKey
						end
						secMeta.itemIndices = newOrder
					end
				end
				if secMeta.kind ~= "flat" then
					patchSectionBadge(ui, secMeta, pl.items)
				end
			end
		end
		for slotKey, meta in slotMetas do
			local pv = projByIdx[meta.projIdx]
			if pv then
				rebuildProjectSlot(ui, slotKey, pv, meta)
			end
		end
	end

	patchLiveMetrics(ui, model)
	renderFooter(ui, model, activeQuery, #filtered, effectiveGroupView)
end

local function flushPendingModel(ui: PaneUI)
	if pendingModel ~= nil then
		local pm = pendingModel
		pendingModel = nil
		render(ui, pm)
	end
end

local function cancelTabDragTimer(ui: PaneUI)
	if tabDragTimerId ~= nil then
		ui.cancel(tabDragTimerId)
		tabDragTimerId = nil
	end
end

local function beginTabPress(ui: PaneUI)
	tabDragPressed = true
	tabDragSeq += 1
	local seq = tabDragSeq
	cancelTabDragTimer(ui)
	-- Safety auto-release if drag cancels via Escape without pointercancel
	tabDragTimerId = ui.after(15000, function(u)
		if seq == tabDragSeq and tabDragPressed then
			tabDragTimerId = nil
			tabDragPressed = false
			flushPendingModel(u)
		end
	end)
end

local function releaseTabPress(ui: PaneUI, delayMs: number?)
	tabDragSeq += 1
	local seq = tabDragSeq
	cancelTabDragTimer(ui)
	local waitMs = delayMs or 50
	if waitMs <= 0 then
		tabDragPressed = false
		flushPendingModel(ui)
		return
	end
	tabDragTimerId = ui.after(waitMs, function(u)
		if seq == tabDragSeq then
			tabDragTimerId = nil
			tabDragPressed = false
			flushPendingModel(u)
		end
	end)
end

return {
	mount = function(ui: PaneUI, model: SidebarModel)
		tabDragPressed = false
		tabDragSeq = 0
		tabDragTimerId = nil
		tabPressStartX = nil
		tabPressStartY = nil
		lastSearchOpen = model.searchOpen and not model.panelCollapsed
		pendingModel = nil
		lastSegSig = ""
		topOrderSig = ""
		lastTopSessSig = ""
		lastShownTabId = nil
		lastHasAnySplit = false
		lastLayoutSig = ""
		lastFootSig = ""
		lastModel = nil
		localSearchText = model.searchQuery or ""
		table.clear(topTabNodes)
		table.clear(topTabSigs)
		table.clear(lastProjectSigs)
		table.clear(slotMetas)
		table.clear(slotRootNodes)
		table.clear(slotOwnedChildren)
		table.clear(slotOwnedElapsed)
		table.clear(slotOwnedDrag)
		table.clear(sectionMetas)
		table.clear(sectionBadgeSigs)
		table.clear(liveElapsedKeys)
		table.clear(liveRttKeys)
		table.clear(liveHostDotKeys)
		table.clear(liveSegTitleKeys)
		table.clear(projDragKeys)

		ui.el("root", "", "div")
		ui.classes("root", "ho-root")
		ui.bind("root", "pointerup")
		ui.bind("root", "pointercancel")

		-- Top horizontal split grabber (drag up/down to resize Projects panel, double-click to reset)
		ui.el("sp_grip", "root", "div")
		ui.classes("sp_grip", "ho-sp-grip")
		ui.attr("sp_grip", "role", "separator")
		ui.attr("sp_grip", "aria-orientation", "horizontal")
		ui.attr("sp_grip", "aria-label", "Resize Projects panel height (double-click to reset)")
		ui.bind("sp_grip", "pointerdown")
		ui.bind("sp_grip", "pointermove")
		ui.bind("sp_grip", "pointerup")
		ui.bind("sp_grip", "pointercancel")
		ui.bind("sp_grip", "dblclick")

		ui.el("sp_grip_pill", "sp_grip", "div")
		ui.classes("sp_grip_pill", "ho-sp-grip-pill")

		ui.el("sp_grip_line", "sp_grip", "div")
		ui.classes("sp_grip_line", "ho-sp-grip-line")

		-- Inner clipped shell (keeps Projects panel cleanly clipped when resized small,
		-- while leaving fixed drag grips ft_grip / sp_grip outside overflow:hidden)
		ui.el("ho_clip", "root", "div")
		ui.classes("ho_clip", "ho-clip")

		-- Header
		ui.el("head", "ho_clip", "div")
		ui.classes("head", "ho-head")

		ui.el("btn_collapse", "head", "div")
		ui.classes("btn_collapse", "ho-head-toggle")
		ui.attr("btn_collapse", "role", "button")
		ui.attr("btn_collapse", "aria-label", "Collapse or expand Projects dashboard")
		ui.bind("btn_collapse", "click")

		ui.el("head_chev", "btn_collapse", "span")
		ui.classes("head_chev", "ho-chev")
		ui.icon("head_chev", "chev")

		ui.el("head_title", "btn_collapse", "span")
		ui.classes("head_title", "ho-head-title")
		ui.text("head_title", "Projects")

		ui.el("head_actions", "head", "div")
		ui.classes("head_actions", "ho-head-actions")

		ui.el("btn_search", "head_actions", "div")
		ui.classes("btn_search", "ho-icbtn")
		ui.attr("btn_search", "role", "button")
		ui.attr("btn_search", "title", "Filter projects")
		ui.attr("btn_search", "aria-label", "Filter projects")
		ui.icon("btn_search", "search")
		ui.bind("btn_search", "click")

		ui.el("btn_active", "head_actions", "div")
		ui.classes("btn_active", "ho-icbtn")
		ui.attr("btn_active", "role", "button")
		ui.attr("btn_active", "title", "Active sessions only")
		ui.attr("btn_active", "aria-label", "Toggle active sessions only")
		ui.icon("btn_active", "activity")
		ui.bind("btn_active", "click")

		ui.el("btn_active_badge", "btn_active", "span")
		ui.classes("btn_active_badge", "ho-icbtn-badge ho-hidden")

		ui.el("btn_add", "head_actions", "div")
		ui.classes("btn_add", "ho-icbtn")
		ui.attr("btn_add", "role", "button")
		ui.attr("btn_add", "title", "New project or group")
		ui.attr("btn_add", "aria-label", "New project or group")
		ui.icon("btn_add", "plus")
		ui.bind("btn_add", "click")

		ui.el("btn_more", "head_actions", "div")
		ui.classes("btn_more", "ho-icbtn")
		ui.attr("btn_more", "role", "button")
		ui.attr("btn_more", "title", "Dashboard options")
		ui.attr("btn_more", "aria-label", "Dashboard options")
		ui.icon("btn_more", "more")
		ui.bind("btn_more", "click")

		-- Toolbar: segmented host scope + view toggle
		ui.el("toolbar", "ho_clip", "div")
		ui.classes("toolbar", "ho-toolbar")

		ui.el("seg_track", "toolbar", "div")
		ui.classes("seg_track", "ho-seg-track")

		ui.el("btn_viewmode", "toolbar", "div")
		ui.classes("btn_viewmode", "ho-mode-btn")
		ui.attr("btn_viewmode", "role", "button")
		ui.attr("btn_viewmode", "aria-label", "Switch between Host and Group view")
		ui.bind("btn_viewmode", "click")

		ui.el("btn_viewmode_ic", "btn_viewmode", "span")
		ui.classes("btn_viewmode_ic", "ho-mode-ic")
		ui.icon("btn_viewmode_ic", "server")

		-- Inline filter input (persistent node, hidden when closed)
		ui.el("search_bar", "ho_clip", "div")
		ui.classes("search_bar", "ho-search ho-hidden")

		ui.el("search_ic", "search_bar", "span")
		ui.classes("search_ic", "ho-search-ic")
		ui.icon("search_ic", "search")

		ui.el("search_input", "search_bar", "input")
		ui.classes("search_input", "ho-search-input")
		ui.attr("search_input", "type", "text")
		ui.attr("search_input", "placeholder", "Filter projects…")
		ui.debounce("search_input", 80)
		ui.bind("search_input", "input")

		ui.el("search_clear", "search_bar", "span")
		ui.classes("search_clear", "ho-search-clear ho-hidden")
		ui.attr("search_clear", "role", "button")
		ui.attr("search_clear", "aria-label", "Clear filter")
		ui.icon("search_clear", "x")
		ui.bind("search_clear", "click")

		-- Scrollable project & group area
		ui.el("scroll", "ho_clip", "div")
		ui.classes("scroll", "ho-scroll")

		-- Footer
		ui.el("foot", "ho_clip", "div")
		ui.classes("foot", "ho-foot")

		-- Full-height fixed resize grip positioned along left border of right-docked Files pane
		ui.el("ft_grip", "root", "div")
		ui.classes("ft_grip", "ho-ft-grip")
		ui.attr("ft_grip", "role", "separator")
		ui.attr("ft_grip", "aria-orientation", "vertical")
		ui.attr("ft_grip", "aria-label", "Resize Files pane (double-click to reset)")
		ui.bind("ft_grip", "pointerdown")
		ui.bind("ft_grip", "pointermove")
		ui.bind("ft_grip", "pointerup")
		ui.bind("ft_grip", "pointercancel")
		ui.bind("ft_grip", "dblclick")

		ui.el("ft_preview_shade", "ft_grip", "div")
		ui.classes("ft_preview_shade", "ho-ft-preview-shade")

		ui.el("ft_grip_line", "ft_grip", "div")
		ui.classes("ft_grip_line", "ho-ft-grip-line")

		ui.el("ft_width_pill", "ft_grip", "div")
		ui.classes("ft_width_pill", "ho-ft-wpill")
		ui.text("ft_width_pill", tostring(currentFtWidth) .. " px")

		-- Full-height fixed resize grip positioned along right edge of left Projects sidebar (tabs-h mode)
		ui.el("sb_grip", "root", "div")
		ui.classes("sb_grip", "ho-sb-grip")
		ui.attr("sb_grip", "role", "separator")
		ui.attr("sb_grip", "aria-orientation", "vertical")
		ui.attr("sb_grip", "aria-label", "Resize Projects sidebar (double-click to reset)")
		ui.bind("sb_grip", "pointerdown")
		ui.bind("sb_grip", "pointermove")
		ui.bind("sb_grip", "pointerup")
		ui.bind("sb_grip", "pointercancel")
		ui.bind("sb_grip", "dblclick")

		ui.el("sb_preview_shade", "sb_grip", "div")
		ui.classes("sb_preview_shade", "ho-sb-preview-shade")

		ui.el("sb_grip_line", "sb_grip", "div")
		ui.classes("sb_grip_line", "ho-sb-grip-line")

		ui.el("sb_width_pill", "sb_grip", "div")
		ui.classes("sb_width_pill", "ho-sb-wpill")
		ui.text("sb_width_pill", tostring(currentSbWidth) .. " px")

		-- Custom Orca-style horizontal top tab strip (tabs-h mode only; persistent scroll container preserves scrollLeft)
		ui.el("tbar", "root", "div")
		ui.classes("tbar", "ho-tbar ho-hidden")

		ui.el("tbar_sess", "tbar", "div")
		ui.classes("tbar_sess", "ho-tsess")
		ui.attr("tbar_sess", "role", "button")
		ui.attr("tbar_sess", "title", "Switch session or project (Ctrl+Alt+P)")
		ui.bind("tbar_sess", "click")

		ui.el("tbar_sess_dot", "tbar_sess", "span")
		ui.classes("tbar_sess_dot", "ho-tsess-dot")

		ui.el("tbar_sess_nm", "tbar_sess", "span")
		ui.classes("tbar_sess_nm", "ho-tsess-nm")

		ui.el("tbar_sep", "tbar", "div")
		ui.classes("tbar_sep", "ho-tbar-sep")

		ui.el("tbar_tabs", "tbar", "div")
		ui.classes("tbar_tabs", "ho-ttabs")
		ui.attr("tbar_tabs", "role", "tablist")

		ui.el("tbar_add", "tbar", "div")
		ui.classes("tbar_add", "ho-tadd")
		ui.attr("tbar_add", "role", "button")
		ui.attr("tbar_add", "title", "New tab (Ctrl+Shift+T)")
		ui.attr("tbar_add", "aria-label", "New tab")
		ui.icon("tbar_add", "plus")
		ui.bind("tbar_add", "click")

		-- Inline detach zone placed to the RIGHT of "+" (never overlaps existing tabs)
		ui.el("tbar_drop", "tbar", "div")
		ui.classes("tbar_drop", "ho-tbar-drop")
		ui.attr("tbar_drop", "data-drop-accept", "tab:")
		ui.bind("tbar_drop", "drop")
		ui.text("tbar_drop", "+ Separate tab")

		-- 4-way + center docking overlay shown while dragging a sidebar tab row or top tab bar pill
		ui.el("split_stage", "root", "div")
		ui.classes("split_stage", "ho-split-stage")

		ui.el("split_hint", "split_stage", "div")
		ui.classes("split_hint", "ho-split-hint")
		ui.text("split_hint", "Drop near an edge to split · Top bar to separate or reorder · Esc cancels")

		for _, spec in {
			{ key = "split_prev_left", cls = "ho-split-prev ho-prev-left", text = "Split left" },
			{ key = "split_prev_right", cls = "ho-split-prev ho-prev-right", text = "Split right" },
			{ key = "split_prev_up", cls = "ho-split-prev ho-prev-up", text = "Split top" },
			{ key = "split_prev_down", cls = "ho-split-prev ho-prev-down", text = "Split bottom" },
			{ key = "split_prev_center", cls = "ho-split-prev ho-prev-center", text = "Swap / Split" },
		} do
			ui.el(spec.key, "split_stage", "div")
			ui.classes(spec.key, spec.cls)
			ui.text(spec.key, spec.text)
		end

		for _, dz in {
			{ key = "dz_left", cls = "ho-dz ho-dz-left" },
			{ key = "dz_right", cls = "ho-dz ho-dz-right" },
			{ key = "dz_up", cls = "ho-dz ho-dz-up" },
			{ key = "dz_down", cls = "ho-dz ho-dz-down" },
			{ key = "dz_center", cls = "ho-dz ho-dz-center" },
		} do
			ui.el(dz.key, "split_stage", "div")
			ui.classes(dz.key, dz.cls)
			ui.attr(dz.key, "data-drop-accept", "tab:")
			ui.bind(dz.key, "drop")
		end

		if localSearchText ~= "" then
			ui.field("search_input", localSearchText)
		end

		render(ui, model)
	end,

	update = function(ui: PaneUI, model: SidebarModel)
		if tabDragPressed then
			pendingModel = model
			return
		end
		render(ui, model)
	end,

	event = function(ui: PaneUI, ev: PaneEvent)
		-- Right Files pane resize grip: GPU-composited preview during drag, single commit on release
		if ev.key == "ft_grip" then
			if ev.ev == "pointerdown" then
				draggingFt = true
				dragStartX = ev.clientX
				dragStartW = currentFtWidth
				lastDragW = currentFtWidth
				lastDragDx = 0
				ui.classes("ft_grip", "ho-ft-grip ho-ft-grip-drag")
				ui.text("ft_width_pill", tostring(lastDragW) .. " px")
				ui.send("ft_grip", "ft_preview", "0:" .. tostring(lastDragW))
			elseif ev.ev == "pointermove" then
				if not draggingFt then
					return
				end
				local nextW = clampFtWidth(dragStartW + (dragStartX - ev.clientX))
				local dx = math.floor((dragStartW - nextW) + 0.5)
				if dx ~= lastDragDx or nextW ~= lastDragW then
					lastDragW = nextW
					lastDragDx = dx
					ui.text("ft_width_pill", tostring(nextW) .. " px")
					ui.send("ft_grip", "ft_preview", tostring(dx) .. ":" .. tostring(nextW))
				end
			elseif ev.ev == "pointerup" or ev.ev == "pointercancel" then
				if not draggingFt then
					return
				end
				draggingFt = false
				ui.classes("ft_grip", "ho-ft-grip")
				currentFtWidth = lastDragW
				lastDragDx = 0
				ui.send("ft_grip", "ft_resize_end", tostring(lastDragW))
			elseif ev.ev == "dblclick" then
				draggingFt = false
				ui.classes("ft_grip", "ho-ft-grip")
				currentFtWidth = 272
				lastDragDx = 0
				ui.text("ft_width_pill", "272 px")
				ui.send("ft_grip", "ft_reset", "272")
			end
			return
		end

		-- Left Projects sidebar resize grip: GPU-composited preview during drag, single commit on release
		if ev.key == "sb_grip" then
			if ev.ev == "pointerdown" then
				draggingSb = true
				sbStartX = ev.clientX
				sbStartW = currentSbWidth
				lastSbW = currentSbWidth
				lastSbDx = 0
				ui.classes("sb_grip", "ho-sb-grip ho-sb-grip-drag")
				ui.text("sb_width_pill", tostring(lastSbW) .. " px")
				ui.send("sb_grip", "sb_preview", "0:" .. tostring(lastSbW))
			elseif ev.ev == "pointermove" then
				if not draggingSb then
					return
				end
				local nextW = clampSbWidth(sbStartW + (ev.clientX - sbStartX))
				local dx = math.floor((nextW - sbStartW) + 0.5)
				if dx ~= lastSbDx or nextW ~= lastSbW then
					lastSbW = nextW
					lastSbDx = dx
					ui.text("sb_width_pill", tostring(nextW) .. " px")
					ui.send("sb_grip", "sb_preview", tostring(dx) .. ":" .. tostring(nextW))
				end
			elseif ev.ev == "pointerup" or ev.ev == "pointercancel" then
				if not draggingSb then
					return
				end
				draggingSb = false
				ui.classes("sb_grip", "ho-sb-grip")
				currentSbWidth = lastSbW
				lastSbDx = 0
				ui.send("sb_grip", "sb_resize_end", tostring(lastSbW))
			elseif ev.ev == "dblclick" then
				draggingSb = false
				ui.classes("sb_grip", "ho-sb-grip")
				currentSbWidth = DEFAULT_SB_WIDTH
				lastSbDx = 0
				ui.text("sb_width_pill", tostring(DEFAULT_SB_WIDTH) .. " px")
				ui.send("sb_grip", "sb_reset", tostring(DEFAULT_SB_WIDTH))
			end
			return
		end

		-- Projects panel vertical resize grip: GPU-composited guide line during drag, single commit on release
		if ev.key == "sp_grip" then
			if ev.ev == "pointerdown" then
				draggingSp = true
				spStartY = math.floor(ev.clientY + 0.5)
				spLastDy = 0
				ui.classes("sp_grip", "ho-sp-grip ho-sp-grip-drag")
				ui.send("sp_grip", "sp_preview", tostring(spStartY) .. ":0")
			elseif ev.ev == "pointermove" then
				if not draggingSp then
					return
				end
				local nextTop = math.max(96, math.floor(ev.clientY + 0.5))
				local dy = nextTop - spStartY
				if dy ~= spLastDy then
					spLastDy = dy
					ui.send("sp_grip", "sp_preview", tostring(spStartY) .. ":" .. tostring(dy))
				end
			elseif ev.ev == "pointerup" or ev.ev == "pointercancel" then
				if not draggingSp then
					return
				end
				draggingSp = false
				ui.classes("sp_grip", "ho-sp-grip")
				local finalTop = math.max(96, spStartY + spLastDy)
				spLastDy = 0
				ui.send("sp_grip", "sp_resize_end", tostring(finalTop))
			elseif ev.ev == "dblclick" then
				draggingSp = false
				ui.classes("sp_grip", "ho-sp-grip")
				spLastDy = 0
				ui.send("sp_grip", "sp_reset", "")
			end
			return
		end

		-- Focus for search_input is triggered in render() right when model.searchOpen becomes true

		-- Header Add (+) menu
		if ev.key == "btn_add" and ev.ev == "click" then
			ui.menu("btn_add", {
				{ id = "add:project", label = "New project…" },
				{ id = "add:group", label = "New group…" },
			})
			return
		end

		-- Header More (⋯) menu
		if ev.key == "btn_more" and ev.ev == "click" then
			local nonGroupLabel = if currentScope == "all" then "View by host" else "View flat list"
			ui.menu("btn_more", {
				{ id = "view:host", label = if currentViewMode == "host" then "✓ " .. nonGroupLabel else nonGroupLabel },
				{ id = "view:group", label = if currentViewMode == "group" then "✓ View by group" else "View by group" },
				"-",
				{ id = "app:togglesort", label = if currentSortMode == "status" then "✓ Sort by status" else "Sort by status (currently manual)" },
				{ id = "app:toggleprefix", label = if currentStripPrefixes then "✓ Strip title prefixes" else "Strip title prefixes" },
				"-",
				{ id = "add:group", label = "New group…" },
				{ id = "grp:deletepick", label = "Delete group…", disabled = (totalGroups == 0) },
				{ id = "add:project", label = "New project…" },
				"-",
				{ id = "sec:expandall", label = "Expand all sections" },
				{ id = "sec:collapseall", label = "Collapse all sections" },
				{ id = "app:resetsbwidth", label = "Reset sidebar width", disabled = (currentSbWidth == DEFAULT_SB_WIDTH) },
				{ id = "app:resetheight", label = "Reset panel height", disabled = not hasCustomPanelHeight },
				"-",
				{ id = "app:edit", label = "Edit projects.json" },
			})
			return
		end

		-- Group options button (⋯) — anchor menu to persistent mbar_grp:<gid> so leaving hover never cancels it
		if ev.ev == "click" then
			local gId = string.match(ev.key, "^gmore:(.+)$")
			if gId then
				openGroupMenu(ui, "mbar_grp:" .. gId, gId, { x = math.max(16, ev.clientX - 135), y = ev.clientY + 6 })
				return
			end
		end

		-- Delete group & Remove project go straight to window.luau for native cx:pick confirmation
		-- (ui.confirm is unreliable on sidebar.panel window mounts in Tern 0.9.61)

		-- Context menus (top tabs, nested child tabs, project rows & group headers)
		if ev.ev == "contextmenu" then
			local ttInfo = topTabByKey[ev.key]
			if ttInfo then
				local t = ttInfo.tab
				local rows: { any } = {
					{ id = "ttab:focus:" .. tostring(t.paneId), label = "Focus tab" },
					{ id = "ttab:rename:" .. tostring(t.id), label = "Rename tab…" },
				}
				if t.isRenamed then
					table.insert(rows, { id = "ttab:clearname:" .. tostring(t.id), label = "Clear custom name" })
				end
				if ttInfo.draggable then
					table.insert(rows, "-")
					if t.paneCount > 1 then
						table.insert(rows, { id = "ttab:detach:" .. tostring(t.paneId) .. ":" .. tostring(t.id), label = "Separate pane to new tab" })
					end
					table.insert(rows, { id = "ttab:split:right:" .. tostring(t.paneId) .. ":" .. tostring(t.id), label = "Split right with tab" })
					table.insert(rows, { id = "ttab:split:down:" .. tostring(t.paneId) .. ":" .. tostring(t.id), label = "Split down with tab" })
				end
				table.insert(rows, "-")
				table.insert(rows, { id = "ttab:close:" .. tostring(t.paneId) .. ":" .. tostring(t.id), label = "Close tab…", destructive = true })
				ui.menu(ev.key, rows, { x = ev.clientX, y = ev.clientY })
				return
			end

			local chInfo = childByKey[ev.key]
			if chInfo then
				local pIdx = tostring(chInfo.projIdx)
				local ch = chInfo.ch
				local rows: { any } = {
					{ id = "ch:focus:" .. pIdx .. ":" .. tostring(ch.paneId) .. ":" .. tostring(ch.tabId), label = "Focus tab" },
					{ id = "ch:rename:" .. pIdx .. ":" .. tostring(ch.tabId), label = "Rename tab…" },
				}
				if ch.isRenamed then
					table.insert(rows, { id = "ch:clearname:" .. pIdx .. ":" .. tostring(ch.tabId), label = "Clear custom name" })
				end
				if ch.isSplit and chInfo.draggable then
					table.insert(rows, { id = "ch:detach:" .. tostring(ch.paneId) .. ":" .. tostring(ch.tabId), label = "Separate pane to new tab" })
				end
				table.insert(rows, "-")
				table.insert(rows, { id = "ch:close:" .. pIdx .. ":" .. tostring(ch.paneId) .. ":" .. tostring(ch.tabId), label = if ch.isSplit then "Close pane…" else "Close tab…", destructive = true })
				ui.menu(ev.key, rows, { x = ev.clientX, y = ev.clientY })
				return
			end

			local idxStr = string.match(ev.key, "^pin_proj_(%d+)$") or string.match(ev.key, "^proj_(%d+)$")
			if idxStr then
				local idx = tonumber(idxStr)
				local p = if idx then projectIndexMap[idx] else nil
				if p then
					local tok = projectToken(p)
					local rows: { any } = {
						{ id = "open:" .. tok, label = if p.state == "base" then "Open session" else "Switch to session" },
						{ id = "newtab:" .. tok, label = "New tab in project" },
					}
					if p.state ~= "base" and #p.children > 0 then
						table.insert(rows, {
							id = "fold:" .. tok,
							label = if p.collapsed then ("Expand tabs (" .. tostring(#p.children) .. ")") else ("Collapse tabs (" .. tostring(#p.children) .. ")"),
						})
					end
					table.insert(rows, "-")
					table.insert(rows, { id = "pin:" .. tok, label = if p.pinned then "Unpin from top" else "Pin to top" })
					table.insert(rows, { id = "move:" .. tok, label = "Move to group…" })
					table.insert(rows, { id = "color:" .. tok, label = "Change color…" })
					table.insert(rows, { id = "rename:" .. tok, label = "Rename…" })
					table.insert(rows, { id = "copy:" .. tok, label = "Copy path" })
					if p.state ~= "base" then
						table.insert(rows, "-")
						table.insert(rows, { id = "close:" .. tok, label = "Close session", destructive = true })
					end
					table.insert(rows, "-")
					table.insert(rows, { id = "remove:" .. tok, label = "Remove from list…", destructive = true })
					ui.menu(ev.key, rows, { x = ev.clientX, y = ev.clientY })
				end
				return
			end

			local gId = string.match(ev.key, "^mbar_grp:(.+)$")
			if gId then
				openGroupMenu(ui, ev.key, gId, { x = ev.clientX, y = ev.clientY })
				return
			end
			return
		end

		-- Defer UI-VM renders locally while any draggable sidebar tab, top tab, or project row is pressed/dragged
		if ev.key == "root" and (ev.ev == "pointerup" or ev.ev == "pointercancel") then
			if ev.ev == "pointercancel" then
				tabPressStartX = nil
				tabPressStartY = nil
			end
			if tabDragPressed then
				releaseTabPress(ui, 50)
			end
			return
		end
		local chDragInfo = childByKey[ev.key]
		local ttDragInfo = topTabByKey[ev.key]
		local isProjDrag = projDragKeys[ev.key] == true
		if chDragInfo or ttDragInfo or isProjDrag then
			local isDraggable = (chDragInfo ~= nil and chDragInfo.draggable) or (ttDragInfo ~= nil and ttDragInfo.draggable) or isProjDrag
			if ev.ev == "pointerdown" and (ev.button == nil or ev.button == "primary") then
				if isDraggable then
					if type(ev.clientX) == "number" and type(ev.clientY) == "number" then
						tabPressStartX = ev.clientX
						tabPressStartY = ev.clientY
					else
						tabPressStartX = nil
						tabPressStartY = nil
					end
					beginTabPress(ui)
				end
				return
			elseif ev.ev == "pointerup" or ev.ev == "pointercancel" then
				-- Keep start coords across pointerup so a subsequent drop event still runs the 24px deadzone
				if ev.ev == "pointercancel" then
					tabPressStartX = nil
					tabPressStartY = nil
				end
				if tabDragPressed then
					releaseTabPress(ui, 50)
				end
				return
			elseif ev.ev == "click" and tabDragPressed then
				tabPressStartX = nil
				tabPressStartY = nil
				releaseTabPress(ui, 0)
			end
		end
		if ev.ev == "drop" then
			local sx, sy = tabPressStartX, tabPressStartY
			tabPressStartX = nil
			tabPressStartY = nil
			-- Ignore tiny (<24px) releases on top-bar targets to prevent accidental detach/reorder
			local isTopBarDrop = (ev.key == "tbar_drop" or string.sub(ev.key, 1, 5) == "ttab_")
			if isTopBarDrop and sx ~= nil and sy ~= nil and type(ev.clientX) == "number" and type(ev.clientY) == "number" then
				local dx = ev.clientX - sx
				local dy = ev.clientY - sy
				if (dx * dx + dy * dy) < (24 * 24) then
					if tabDragPressed then
						releaseTabPress(ui, 0)
					end
					return
				end
			end
			ui.send(ev.key, "drop", ev.value or "")
			if tabDragPressed then
				releaseTabPress(ui, 0)
			end
			return
		end

		-- Strip "pin_" prefix on project/plus clicks and "_main" suffix on section header clicks
		local sendKey = ev.key
		if string.sub(sendKey, 1, 4) == "pin_" then
			sendKey = string.sub(sendKey, 5)
		end
		if string.sub(sendKey, -5) == "_main" and string.sub(sendKey, 1, 5) == "mbar_" then
			sendKey = string.sub(sendKey, 1, -6)
		end

		local pfoldIdxStr = string.match(sendKey, "^pfold_(%d+)$")
		if pfoldIdxStr and ev.ev == "click" then
			local pIdx = tonumber(pfoldIdxStr)
			local pv = if pIdx then projectIndexMap[pIdx] else nil
			if pv then
				ui.send("pfold:" .. projectToken(pv), "click", "")
			end
			return
		end

		-- Normalize search_clear click & instant local search filtering (no window buildModel needed)
		if ev.key == "search_clear" and ev.ev == "click" then
			localSearchText = ""
			ui.field("search_input", "")
			if lastModel then
				render(ui, lastModel)
			end
		end
		if ev.key == "search_input" and ev.ev == "input" then
			localSearchText = ev.value or ""
			if lastModel then
				render(ui, lastModel)
			end
		end

		ui.send(sendKey, ev.ev, ev.value or "")
	end,
}
