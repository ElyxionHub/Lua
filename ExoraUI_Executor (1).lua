--[[
	Exora-style UI Library (Luau) for Roblox Studio
	Executor version: paste the whole thing into your executor and run it.
	UI only - no game-altering features are included.

	Features (matching the video):
	  - Dark glass window, draggable header
	  - Floating nav bar: drag it, it snaps to Left / Right / Top / Bottom of the window
	  - Pages with two-column sections
	  - Toggles, sliders, dropdowns (inline), color picker (SV square + hue bar), buttons
	  - Live theming: Dark / Light + custom accent color + menu opacity
	  - 3D World Pin: the whole menu becomes a SurfaceGui that floats and follows you
	  - RightShift = show / hide
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local TS = game:GetService("TweenService")
local RS = game:GetService("RunService")
local lp = Players.LocalPlayer

---------------------------------------------------------------------
-- Core helpers
---------------------------------------------------------------------
local themes = {
	Dark = {
		Bg = Color3.fromRGB(13, 13, 15), Panel = Color3.fromRGB(23, 23, 26),
		Field = Color3.fromRGB(38, 38, 43), Stroke = Color3.fromRGB(52, 52, 58),
		Text = Color3.fromRGB(240, 240, 242), Sub = Color3.fromRGB(135, 135, 145),
		Accent = Color3.fromRGB(235, 235, 240),
	},
	Light = {
		Bg = Color3.fromRGB(238, 238, 242), Panel = Color3.fromRGB(255, 255, 255),
		Field = Color3.fromRGB(226, 226, 232), Stroke = Color3.fromRGB(205, 205, 212),
		Text = Color3.fromRGB(20, 20, 24), Sub = Color3.fromRGB(105, 105, 118),
		Accent = Color3.fromRGB(30, 30, 36),
	},
}
local theme = themes.Dark
local accent = theme.Accent
local customAccent = false
local bound, accentFns = {}, {}

local function create(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	o.Parent = parent
	return o
end
local function bind(obj, prop, key)
	table.insert(bound, { obj, prop, key })
	obj[prop] = theme[key]
end
local function applyTheme()
	for _, b in ipairs(bound) do b[1][b[2]] = theme[b[3]] end
	for _, f in ipairs(accentFns) do f() end
end
local function corner(o, r) return create("UICorner", { CornerRadius = UDim.new(0, r) }, o) end
local function stroke(o)
	local s = create("UIStroke", { Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, o)
	bind(s, "Color", "Stroke")
	return s
end
local function pad(o, p)
	create("UIPadding", { PaddingTop = UDim.new(0, p), PaddingBottom = UDim.new(0, p),
		PaddingLeft = UDim.new(0, p), PaddingRight = UDim.new(0, p) }, o)
end
local function list(o, gap)
	return create("UIListLayout", { Padding = UDim.new(0, gap), SortOrder = Enum.SortOrder.LayoutOrder }, o)
end
local function ord(p) return #p:GetChildren() end
local function text(parent, str, key, size, font)
	local l = create("TextLabel", {
		BackgroundTransparency = 1, Text = str, TextSize = size or 13,
		Font = font or Enum.Font.GothamMedium, TextXAlignment = Enum.TextXAlignment.Left,
		Size = UDim2.new(1, 0, 0, 18),
	}, parent)
	bind(l, "TextColor3", key or "Text")
	return l
end
local function isPress(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end
local function isMove(i)
	return i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch
end

-- Mouse position in the coordinate space of our GUI.
-- Normal: screen space (inset removed). Pinned in 3D: ray-cast onto the SurfaceGui canvas.
local PIN_CANVAS = Vector2.new(1000, 600)
local pinPart = nil
local function mousePos()
	local m = UIS:GetMouseLocation()
	if pinPart then
		local cam = workspace.CurrentCamera
		local r = cam:ViewportPointToRay(m.X, m.Y)
		local cf = pinPart.CFrame
		local n = cf.LookVector
		local d = r.Direction:Dot(n)
		if math.abs(d) < 1e-4 then return Vector2.new(-1e5, -1e5) end
		local t = (cf.Position - r.Origin):Dot(n) / d
		local l = cf:PointToObjectSpace(r.Origin + r.Direction * t)
		local sz = pinPart.Size
		return Vector2.new((-l.X / sz.X + .5) * PIN_CANVAS.X, (-l.Y / sz.Y + .5) * PIN_CANVAS.Y)
	end
	local gi = game:GetService("GuiService"):GetGuiInset()
	return Vector2.new(m.X, m.Y - gi.Y)
end

-- generic "hold and drag inside a GuiObject" (sliders, color picker)
local function dragArea(obj, fn)
	local down = false
	obj.InputBegan:Connect(function(i)
		if isPress(i) then down = true; fn(mousePos()) end
	end)
	UIS.InputChanged:Connect(function(i)
		if down and isMove(i) then fn(mousePos()) end
	end)
	UIS.InputEnded:Connect(function(i)
		if isPress(i) then down = false end
	end)
end

-- position inside obj as 0..1
local function frac(obj, m)
	local x = (m.X - obj.AbsolutePosition.X) / obj.AbsoluteSize.X
	local y = (m.Y - obj.AbsolutePosition.Y) / obj.AbsoluteSize.Y
	return math.clamp(x, 0, 1), math.clamp(y, 0, 1)
end

---------------------------------------------------------------------
-- Library
---------------------------------------------------------------------
local Library = { Flags = {} }
local Window, Page, Tab, Section = {}, {}, {}, {}
Window.__index, Page.__index, Tab.__index, Section.__index = Window, Page, Tab, Section

function Library.new(title)
	local self = setmetatable({ pages = {}, navButtons = {}, dockSide = "Left", pinned = false, follow = true, levitate = true, showBar = true }, Window)
	local pg
	pcall(function() pg = (gethui and gethui()) or game:GetService("CoreGui") end)
	if not pg then pg = lp:WaitForChild("PlayerGui") end
	pcall(function()
		local old = pg:FindFirstChild("ExoraUI")
		if old then old:Destroy() end
	end)

	self.gui = create("ScreenGui", { Name = "ExoraUI", ResetOnSpawn = false, IgnoreGuiInset = false,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
	pcall(function() if syn and syn.protect_gui then syn.protect_gui(self.gui) end end)
	self.gui.Parent = pg

	local main = create("Frame", { Name = "Main", Size = UDim2.fromOffset(720, 430),
		AnchorPoint = Vector2.new(.5, .5), Position = UDim2.fromScale(.5, .5),
		BorderSizePixel = 0, BackgroundTransparency = .04 }, self.gui)
	bind(main, "BackgroundColor3", "Bg"); corner(main, 14); stroke(main)
	create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(205, 205, 205)) }, main)
	self.main = main

	-- header
	local header = create("Frame", { Size = UDim2.new(1, 0, 0, 40), BackgroundTransparency = 1 }, main)
	local logo = text(header, "✦  " .. title, "Text", 15, Enum.Font.GothamBold)
	logo.Position = UDim2.fromOffset(14, 11); logo.Size = UDim2.fromOffset(90, 18)
	local tag = text(header, "internal", "Sub", 11); tag.Position = UDim2.fromOffset(100, 12); tag.Size = UDim2.fromOffset(60, 16)
	local function headBtn(txt, x, cb)
		local b = create("TextButton", { Text = txt, Size = UDim2.fromOffset(28, 28), AutoButtonColor = false,
			Position = UDim2.new(1, x, 0, 6), BackgroundTransparency = 1, TextSize = 16, Font = Enum.Font.GothamBold }, header)
		bind(b, "TextColor3", "Sub")
		b.MouseEnter:Connect(function() b.TextColor3 = theme.Text end)
		b.MouseLeave:Connect(function() b.TextColor3 = theme.Sub end)
		b.MouseButton1Click:Connect(cb)
		return b
	end
	headBtn("–", -36, function() main.Visible = false end)
	headBtn("⌖", -68, function() self:SetPinned(not self.pinned) end)
	headBtn("◐", -100, function()
		self:SetTheme(theme == themes.Dark and "Light" or "Dark")
	end)

	-- window drag (screen) / world drag (pinned)
	local off, wdrag
	header.InputBegan:Connect(function(i)
		if not isPress(i) then return end
		if self.pinned then
			wdrag = UIS:GetMouseLocation()
		else
			local m = mousePos()
			off = Vector2.new(m.X - main.AbsolutePosition.X, m.Y - main.AbsolutePosition.Y)
		end
	end)
	UIS.InputChanged:Connect(function(i)
		if not isMove(i) then return end
		if off then
			local m = mousePos()
			main.Position = UDim2.fromOffset(m.X - off.X + main.AbsoluteSize.X / 2,
				m.Y - off.Y + main.AbsoluteSize.Y / 2)
		elseif wdrag then
			local cur = UIS:GetMouseLocation()
			self:_worldDrag(cur - wdrag)
			wdrag = cur
		end
	end)
	UIS.InputEnded:Connect(function(i) if isPress(i) then off = nil; wdrag = nil end end)

	-- content
	self.content = create("Frame", { Position = UDim2.new(0, 12, 0, 44), Size = UDim2.new(1, -24, 1, -56),
		BackgroundTransparency = 1 }, main)

	-- floating nav (dockable)
	local nav = create("Frame", { BorderSizePixel = 0 }, main)
	bind(nav, "BackgroundColor3", "Panel"); corner(nav, 12); stroke(nav)
	local navList = create("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = Enum.HorizontalAlignment.Center, VerticalAlignment = Enum.VerticalAlignment.Center }, nav)
	self.nav, self.navList = nav, navList

	local navOff
	nav.InputBegan:Connect(function(i)
		if isPress(i) then
			local m = mousePos()
			navOff = Vector2.new(m.X - nav.AbsolutePosition.X, m.Y - nav.AbsolutePosition.Y)
		end
	end)
	UIS.InputChanged:Connect(function(i)
		if navOff and isMove(i) then
			local m = mousePos()
			nav.Position = UDim2.fromOffset(m.X - navOff.X - main.AbsolutePosition.X,
				m.Y - navOff.Y - main.AbsolutePosition.Y)
		end
	end)
	UIS.InputEnded:Connect(function(i)
		if navOff and isPress(i) then
			navOff = nil
			local W, H = main.AbsoluteSize.X, main.AbsoluteSize.Y
			local cx = nav.AbsolutePosition.X - main.AbsolutePosition.X + nav.AbsoluteSize.X / 2
			local cy = nav.AbsolutePosition.Y - main.AbsolutePosition.Y + nav.AbsoluteSize.Y / 2
			local d = { Left = cx, Right = W - cx, Top = cy, Bottom = H - cy }
			local best, bd = "Left", math.huge
			for side, v in pairs(d) do if v < bd then best, bd = side, v end end
			self:Dock(best)
		end
	end)

	UIS.InputBegan:Connect(function(i, gp)
		if not gp and i.KeyCode == Enum.KeyCode.RightShift then main.Visible = not main.Visible end
	end)

	table.insert(accentFns, function() self:_refreshNav() end)
	return self
end

function Window:Dock(side)
	self.dockSide = side
	local vertical = side == "Left" or side == "Right"
	local n = #self.navButtons
	local len = n * 54 + 10
	self.navList.FillDirection = vertical and Enum.FillDirection.Vertical or Enum.FillDirection.Horizontal
	self.nav.Size = vertical and UDim2.fromOffset(64, len) or UDim2.fromOffset(len, 62)
	for _, b in ipairs(self.navButtons) do b.Size = UDim2.fromOffset(vertical and 56 or 50, 50) end
	local pos = ({
		Left = UDim2.new(0, -76, .5, -len / 2), Right = UDim2.new(1, 12, .5, -len / 2),
		Top = UDim2.new(.5, -len / 2, 0, -74), Bottom = UDim2.new(.5, -len / 2, 1, 12),
	})[side]
	TS:Create(self.nav, TweenInfo.new(.25, Enum.EasingStyle.Quint), { Position = pos }):Play()
end

function Window:_refreshNav()
	for i, b in ipairs(self.navButtons) do
		local sel = self.pages[i] == self.current
		b.BackgroundTransparency = sel and 0 or 1
		b.BackgroundColor3 = theme.Field
		b.Icon.TextColor3 = sel and accent or theme.Sub
		b.Name_.TextColor3 = sel and theme.Text or theme.Sub
	end
end

function Window:Select(page)
	self.current = page
	for _, p in ipairs(self.pages) do p.container.Visible = (p == page) end
	self:_refreshNav()
end

function Window:SetTheme(name)
	theme = themes[name]
	if not customAccent then accent = theme.Accent end
	applyTheme()
end

function Window:_worldDrag(d)
	local part = self.pinPart
	if not part then return end
	if self.follow then
		self.follow = false
		if self.followSet then self.followSet(false) end
		self:_refreshBar()
	end
	if UIS:IsKeyDown(Enum.KeyCode.LeftControl) then
		part.CFrame = part.CFrame * CFrame.Angles(0, math.rad(-d.X * .3), 0)
	else
		local cam = workspace.CurrentCamera
		local dist = (part.Position - cam.CFrame.Position).Magnitude
		local wpp = 2 * dist * math.tan(math.rad(cam.FieldOfView / 2)) / cam.ViewportSize.Y
		part.CFrame = part.CFrame + cam.CFrame.RightVector * (d.X * wpp) - cam.CFrame.UpVector * (d.Y * wpp)
	end
end

function Window:_refreshBar()
	if self.followBtn then self.followBtn.Text = self.follow and "Follow: on" or "Free in world" end
	if self.bar then self.bar.Visible = self.showBar end
end

function Window:SetPinned(on)
	if on == self.pinned then return end
	self.pinned = on
	local main = self.main
	if on then
		local part = create("Part", { Name = "ExoraPin", Anchored = true, CanCollide = false, CanTouch = false,
			Transparency = 1, Size = Vector3.new(PIN_CANVAS.X / 60, PIN_CANVAS.Y / 60, .1) }, workspace)
		pinPart = part
		local sg = create("SurfaceGui", { Face = Enum.NormalId.Front, CanvasSize = PIN_CANVAS, AlwaysOnTop = true,
			LightInfluence = 0, Brightness = 1, Active = true, Adornee = part, ResetOnSpawn = false })
		sg.Parent = self.gui.Parent
		main.Parent = sg
		main.Position = UDim2.fromScale(.5, .5)
		self.pinPart, self.pinGui = part, sg

		-- pin bar above the menu
		local bar = create("Frame", { Size = UDim2.fromOffset(540, 30), AnchorPoint = Vector2.new(.5, 0),
			Position = UDim2.new(.5, 0, 0, 20), BorderSizePixel = 0 }, sg)
		bind(bar, "BackgroundColor3", "Panel"); corner(bar, 8); stroke(bar)
		local info = text(bar, "Pinned  ·  drag header = move  ·  Ctrl + drag = tilt", "Sub", 11)
		info.Position = UDim2.fromOffset(12, 6); info.Size = UDim2.new(1, -230, 0, 18)
		local function pbtn(txt, x, w, cb)
			local b = create("TextButton", { Text = txt, Size = UDim2.fromOffset(w, 22), Position = UDim2.new(1, x, 0, 4),
				BorderSizePixel = 0, AutoButtonColor = false, Font = Enum.Font.GothamMedium, TextSize = 11 }, bar)
			bind(b, "BackgroundColor3", "Field"); bind(b, "TextColor3", "Text"); corner(b, 6)
			b.MouseButton1Click:Connect(cb)
			return b
		end
		self.bar = bar
		self.followBtn = pbtn("", -190, 100, function()
			self.follow = not self.follow
			if self.followSet then self.followSet(self.follow) end
			self:_refreshBar()
		end)
		pbtn("Unpin", -84, 72, function() self:SetPinned(false) end)
		self:_refreshBar()

		local cam = workspace.CurrentCamera
		local function target()
			local hrp = lp.Character and lp.Character:FindFirstChild("HumanoidRootPart")
			local base = hrp and hrp.Position or cam.CFrame.Position
			local fwd = hrp and hrp.CFrame.LookVector or cam.CFrame.LookVector
			fwd = Vector3.new(fwd.X, 0, fwd.Z)
			fwd = fwd.Magnitude > .01 and fwd.Unit or Vector3.new(0, 0, -1)
			local bob = self.levitate and math.sin(os.clock() * 1.6) * .25 or 0
			local goal = base + fwd * 13 + Vector3.new(0, 3.5 + bob, 0)
			return CFrame.lookAt(goal, Vector3.new(base.X, goal.Y, base.Z)) * CFrame.Angles(0, math.rad(-12), 0)
		end
		part.CFrame = target()
		self.pinConn = RS.RenderStepped:Connect(function()
			if self.follow then part.CFrame = part.CFrame:Lerp(target(), .12) end
		end)
	else
		if self.pinConn then self.pinConn:Disconnect() end
		pinPart = nil
		main.Parent = self.gui
		main.Position = UDim2.fromScale(.5, .5)
		self.pinPart:Destroy(); self.pinGui:Destroy()
		self.pinPart, self.pinGui, self.bar, self.followBtn = nil, nil, nil, nil
	end
end

function Window:Page(name, icon)
	local container = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false }, self.content)
	local tabbar = create("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundTransparency = 1, Visible = false }, container)
	create("UIListLayout", { FillDirection = Enum.FillDirection.Horizontal, HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, tabbar)
	local area = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, container)
	local p = setmetatable({ container = container, tabbar = tabbar, area = area, tabs = {} }, Page)
	table.insert(self.pages, p)

	local btn = create("TextButton", { Text = "", AutoButtonColor = false, BorderSizePixel = 0,
		Size = UDim2.fromOffset(56, 50), LayoutOrder = #self.pages }, self.nav)
	corner(btn, 8)
	local ic = text(btn, icon, "Sub", 18, Enum.Font.GothamBold)
	ic.Name = "Icon"; ic.Size = UDim2.new(1, 0, 0, 26); ic.Position = UDim2.fromOffset(0, 5)
	ic.TextXAlignment = Enum.TextXAlignment.Center
	local nm = text(btn, name, "Sub", 10)
	nm.Name = "Name_"; nm.Size = UDim2.new(1, 0, 0, 14); nm.Position = UDim2.fromOffset(0, 31)
	nm.TextXAlignment = Enum.TextXAlignment.Center
	table.insert(self.navButtons, btn)
	btn.MouseButton1Click:Connect(function() self:Select(p) end)

	self:Dock(self.dockSide)
	if #self.pages == 1 then self:Select(p) end
	return p
end

function Page:_refreshTabs()
	for _, t in ipairs(self.tabs) do
		local on = t == self.sel
		t.scroll.Visible = on
		t.btn.BackgroundTransparency = on and 0 or 1
		t.btn.BackgroundColor3 = theme.Field
		t.btn.TextColor3 = on and theme.Text or theme.Sub
	end
end

function Page:Tab(name)
	local scroll = create("ScrollingFrame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1,
		BorderSizePixel = 0, ScrollBarThickness = 2, AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(), Visible = false }, self.area)
	local t = setmetatable({ scroll = scroll, cols = {} }, Tab)
	for i, side in ipairs({ "Left", "Right" }) do
		local col = create("Frame", { Size = UDim2.new(.5, -5, 0, 0), Position = UDim2.new((i - 1) * .5, (i - 1) * 5, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1 }, scroll)
		list(col, 10)
		t.cols[side] = col
	end
	t.btn = create("TextButton", { Text = name, Size = UDim2.fromOffset(#name * 8 + 30, 26), AutoButtonColor = false,
		BorderSizePixel = 0, Font = Enum.Font.GothamMedium, TextSize = 12, LayoutOrder = #self.tabs + 1 }, self.tabbar)
	corner(t.btn, 13)
	table.insert(self.tabs, t)
	t.btn.MouseButton1Click:Connect(function() self.sel = t; self:_refreshTabs() end)
	if #self.tabs == 1 then self.sel = t
	else
		self.tabbar.Visible = true
		self.area.Position = UDim2.fromOffset(0, 38); self.area.Size = UDim2.new(1, 0, 1, -38)
	end
	if not self.hooked then self.hooked = true; table.insert(accentFns, function() self:_refreshTabs() end) end
	self:_refreshTabs()
	return t
end

function Page:Section(title, side)
	if not self.tabs[1] then self:Tab("Main") end
	return self.tabs[1]:Section(title, side)
end

function Tab:Section(title, side)
	local col = self.cols[side or "Left"]
	local f = create("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BorderSizePixel = 0, LayoutOrder = ord(col) }, col)
	bind(f, "BackgroundColor3", "Panel"); corner(f, 10); stroke(f); pad(f, 12); list(f, 9)
	create("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(215, 215, 215)) }, f)
	local t = text(f, title, "Text", 13, Enum.Font.GothamBold)
	t.LayoutOrder = 0
	return setmetatable({ frame = f }, Section)
end

---------------------------------------------------------------------
-- Controls
---------------------------------------------------------------------
function Section:Toggle(name, default, cb)
	local f = self.frame
	local row = create("TextButton", { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, Text = "",
		AutoButtonColor = false, LayoutOrder = ord(f) }, f)
	local box = create("Frame", { Size = UDim2.fromOffset(16, 16), Position = UDim2.new(0, 0, .5, -8),
		BorderSizePixel = 0 }, row)
	corner(box, 4); local bs = stroke(box)
	local lbl = text(row, name, "Text", 13)
	lbl.Position = UDim2.fromOffset(26, 1); lbl.Size = UDim2.new(1, -26, 1, 0)
	local state = default or false
	local function render()
		TS:Create(box, TweenInfo.new(.15), { BackgroundColor3 = state and accent or theme.Field }):Play()
	end
	table.insert(accentFns, render)
	local function set(v)
		state = v; Library.Flags[name] = v; render()
		if cb then task.spawn(cb, v) end
	end
	row.MouseButton1Click:Connect(function() set(not state) end)
	Library.Flags[name] = state; box.BackgroundColor3 = state and accent or theme.Field
	if cb and state then task.spawn(cb, state) end
	return { Set = set }
end

function Section:Slider(name, min, max, default, suffix, cb)
	local f = self.frame
	suffix = suffix or ""
	local row = create("Frame", { Size = UDim2.new(1, 0, 0, 34), BackgroundTransparency = 1, LayoutOrder = ord(f) }, f)
	local lbl = text(row, name, "Text", 13); lbl.Size = UDim2.new(1, -70, 0, 16)
	local val = text(row, "", "Sub", 12); val.Size = UDim2.new(0, 70, 0, 16)
	val.Position = UDim2.new(1, -70, 0, 0); val.TextXAlignment = Enum.TextXAlignment.Right
	local bar = create("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(1, 0, 0, 6),
		Position = UDim2.fromOffset(0, 24), BorderSizePixel = 0 }, row)
	bind(bar, "BackgroundColor3", "Field"); corner(bar, 3)
	local fill = create("Frame", { BorderSizePixel = 0, Size = UDim2.new(0, 0, 1, 0) }, bar); corner(fill, 3)
	local knob = create("Frame", { Size = UDim2.fromOffset(12, 12), AnchorPoint = Vector2.new(.5, .5),
		Position = UDim2.new(1, 0, .5, 0), BorderSizePixel = 0 }, fill); corner(knob, 6)
	local function paint() fill.BackgroundColor3 = accent; knob.BackgroundColor3 = accent end
	table.insert(accentFns, paint); paint()
	local function set(v, silent)
		v = math.clamp(math.round(v), min, max)
		fill.Size = UDim2.new((v - min) / (max - min), 0, 1, 0)
		val.Text = v .. suffix
		Library.Flags[name] = v
		if cb and not silent then task.spawn(cb, v) end
	end
	dragArea(bar, function(m)
		local x = frac(bar, m)
		set(min + (max - min) * x)
	end)
	set(default or min)
	return { Set = set }
end

function Section:Dropdown(name, options, default, cb)
	local f = self.frame
	local box = create("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, LayoutOrder = ord(f) }, f)
	list(box, 4)
	local head = create("TextButton", { Size = UDim2.new(1, 0, 0, 26), BorderSizePixel = 0, AutoButtonColor = false,
		Font = Enum.Font.GothamMedium, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = 1 }, box)
	bind(head, "BackgroundColor3", "Field"); bind(head, "TextColor3", "Text"); corner(head, 6)
	create("UIPadding", { PaddingLeft = UDim.new(0, 8) }, head)
	local opts = create("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, Visible = false, LayoutOrder = 2 }, box)
	list(opts, 2)
	local cur = default or options[1]
	local function set(v)
		cur = v; Library.Flags[name] = v
		head.Text = name .. ":  " .. v .. "   ▾"
		opts.Visible = false
		if cb then task.spawn(cb, v) end
	end
	for _, o in ipairs(options) do
		local b = create("TextButton", { Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, Text = o,
			Font = Enum.Font.Gotham, TextSize = 12, TextXAlignment = Enum.TextXAlignment.Left }, opts)
		bind(b, "TextColor3", "Sub"); create("UIPadding", { PaddingLeft = UDim.new(0, 8) }, b)
		b.MouseButton1Click:Connect(function() set(o) end)
	end
	head.MouseButton1Click:Connect(function() opts.Visible = not opts.Visible end)
	set(cur)
	return { Set = set }
end

function Section:Color(name, default, cb)
	local f = self.frame
	local box = create("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, LayoutOrder = ord(f) }, f)
	list(box, 6)
	local row = create("Frame", { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, LayoutOrder = 1 }, box)
	local lbl = text(row, name, "Text", 13); lbl.Size = UDim2.new(1, -30, 1, 0)
	local sw = create("TextButton", { Text = "", Size = UDim2.fromOffset(24, 16), Position = UDim2.new(1, -24, .5, -8),
		BorderSizePixel = 0, AutoButtonColor = false }, row)
	corner(sw, 4); stroke(sw)

	local picker = create("Frame", { Size = UDim2.new(1, 0, 0, 96), BackgroundTransparency = 1, Visible = false,
		LayoutOrder = 2 }, box)
	local sv = create("Frame", { Size = UDim2.new(1, -26, 1, 0), BorderSizePixel = 0 }, picker); corner(sv, 4)
	local white = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, sv)
	corner(white, 4)
	create("UIGradient", { Transparency = NumberSequence.new(0, 1) }, white)
	local black = create("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0 }, sv)
	corner(black, 4)
	create("UIGradient", { Rotation = 90, Transparency = NumberSequence.new(1, 0) }, black)
	local cur = create("Frame", { Size = UDim2.fromOffset(8, 8), AnchorPoint = Vector2.new(.5, .5), BackgroundTransparency = 1 }, sv)
	corner(cur, 4); create("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2 }, cur)
	local svHit = create("TextButton", { Text = "", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = 5 }, sv)

	local hue = create("TextButton", { Text = "", AutoButtonColor = false, Size = UDim2.new(0, 16, 1, 0),
		Position = UDim2.new(1, -16, 0, 0), BorderSizePixel = 0, BackgroundColor3 = Color3.new(1, 1, 1) }, picker)
	corner(hue, 4)
	local keys = {}
	for i = 0, 6 do table.insert(keys, ColorSequenceKeypoint.new(i / 6, Color3.fromHSV(i / 6, 1, 1))) end
	create("UIGradient", { Rotation = 90, Color = ColorSequence.new(keys) }, hue)
	local hcur = create("Frame", { Size = UDim2.new(1, 4, 0, 3), AnchorPoint = Vector2.new(.5, .5),
		Position = UDim2.fromScale(.5, 0), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 }, hue)

	local h, s, v = (default or Color3.new(1, 1, 1)):ToHSV()
	local function update(silent)
		local c = Color3.fromHSV(h, s, v)
		sv.BackgroundColor3 = Color3.fromHSV(h, 1, 1)
		sw.BackgroundColor3 = c
		cur.Position = UDim2.fromScale(s, 1 - v)
		hcur.Position = UDim2.fromScale(.5, h)
		Library.Flags[name] = c
		if cb and not silent then task.spawn(cb, c) end
	end
	dragArea(svHit, function(m) local x, y = frac(sv, m); s, v = x, 1 - y; update() end)
	dragArea(hue, function(m) local _, y = frac(hue, m); h = math.min(y, .999); update() end)
	sw.MouseButton1Click:Connect(function() picker.Visible = not picker.Visible end)
	update(true)
	return { Set = function(c) h, s, v = c:ToHSV(); update() end }
end

function Section:Button(name, cb)
	local b = create("TextButton", { Size = UDim2.new(1, 0, 0, 26), BorderSizePixel = 0, Text = name,
		Font = Enum.Font.GothamMedium, TextSize = 12, AutoButtonColor = false, LayoutOrder = ord(self.frame) }, self.frame)
	bind(b, "BackgroundColor3", "Field"); bind(b, "TextColor3", "Text"); corner(b, 6)
	b.MouseButton1Click:Connect(function() if cb then task.spawn(cb) end end)
end

function Section:Label(str)
	local l = text(self.frame, str, "Sub", 12); l.LayoutOrder = ord(self.frame)
	l.TextWrapped = true; l.AutomaticSize = Enum.AutomaticSize.Y; l.Size = UDim2.new(1, 0, 0, 0)
end

---------------------------------------------------------------------
-- DEMO  (harmless gameplay/visual options — swap in your own!)
---------------------------------------------------------------------
local win = Library.new("Exora")

local function humanoid()
	local c = lp.Character
	return c and c:FindFirstChildOfClass("Humanoid")
end

-- Page 1: Camera
local p1 = win:Page("Camera", "◎")
local tG = p1:Tab("General")
local tM = p1:Tab("Miscellaneous")
local s2 = tG:Section("View", "Left")
s2:Slider("Field of view", 40, 120, 70, "°", function(v) workspace.CurrentCamera.FieldOfView = v end)
s2:Dropdown("Camera mode", { "Classic", "LockFirstPerson" }, "Classic", function(v)
	lp.CameraMode = v == "LockFirstPerson" and Enum.CameraMode.LockFirstPerson or Enum.CameraMode.Classic
end)

-- Page 2: Visuals
local p2 = win:Page("Visuals", "◈")
local v1 = p2:Section("Lighting", "Left")
v1:Slider("Brightness", 0, 5, 2, "", function(v) game.Lighting.Brightness = v end)
v1:Slider("Clock time", 0, 24, 14, "h", function(v) game.Lighting.ClockTime = v end)
v1:Color("Ambient color", Color3.fromRGB(70, 70, 70), function(c) game.Lighting.Ambient = c end)
local v2 = p2:Section("Overlay", "Right")
local fpsLabel = create("TextLabel", { Visible = false, BackgroundTransparency = 1, Position = UDim2.fromOffset(12, 8),
	Size = UDim2.fromOffset(120, 20), TextXAlignment = Enum.TextXAlignment.Left, Font = Enum.Font.GothamBold,
	TextSize = 14, TextColor3 = Color3.new(1, 1, 1) }, win.gui)
local acc, n = 0, 0
RS.RenderStepped:Connect(function(dt)
	acc += dt; n += 1
	if acc >= .5 then fpsLabel.Text = ("FPS: %d"):format(n / acc); acc, n = 0, 0 end
end)
v2:Toggle("Show FPS counter", false, function(on) fpsLabel.Visible = on end)

local m1 = tM:Section("Extras", "Left")
m1:Toggle("Smooth camera hint", true)
m1:Toggle("Compact mode", false)
m1:Button("Reset FOV", function() workspace.CurrentCamera.FieldOfView = 70 end)

-- Page 3: World
local p3 = win:Page("World", "◍")
local w2 = p3:Section("Time preset", "Left")
w2:Dropdown("Preset", { "Day", "Dusk", "Night" }, "Day", function(v)
	game.Lighting.ClockTime = ({ Day = 14, Dusk = 18, Night = 0 })[v]
end)

-- Page 4: Settings (live theming + 3D pin)
local p4 = win:Page("Settings", "⚙")
local t1 = p4:Section("Appearance", "Left")
t1:Dropdown("Theme", { "Dark", "Light" }, "Dark", function(v) win:SetTheme(v) end)
t1:Color("Accent color", accent, function(c) accent = c; customAccent = true; applyTheme() end)
t1:Slider("Menu opacity", 30, 100, 96, "%", function(v) win.main.BackgroundTransparency = 1 - v / 100 end)
local t2 = p4:Section("Menu", "Right")
t2:Toggle("3D world pin", false, function(on) win:SetPinned(on) end)
local ft = t2:Toggle("Pinned menu follows you", true, function(on) win.follow = on; win:_refreshBar() end)
win.followSet = ft.Set
t2:Toggle("Pinned menu levitates", true, function(on) win.levitate = on end)
t2:Toggle("Show pin bar", true, function(on) win.showBar = on; win:_refreshBar() end)
t2:Label("Pinned: drag the header to move it in the world, Ctrl + drag to tilt. RightShift hides the menu.")

-- Page 5: Config
local p5 = win:Page("Config", "☰")
local c1 = p5:Section("Configuration", "Left")
c1:Button("Print current values", function()
	for k, val in pairs(Library.Flags) do print(k, val) end
end)
