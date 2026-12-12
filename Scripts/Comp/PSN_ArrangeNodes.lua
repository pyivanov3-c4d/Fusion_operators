-- PSN Arrange Nodes | Fusion composition script
-- START UNDERLAY RULE: the PSN_INPUTS frame holds two columns at most and nothing else.
--   column 0 = PSN_Folder (only when the comp has any), column 1 = Loader / MediaIn / PSN_Load
--   (column 0 when there is no PSN_Folder). Every other tool, router and mask junction stays
--   to the right of those columns, so every row starts inside the frame.
-- Long spans use exterior lanes. Layout scores approximate wires as line segments.
-- Rebuild all underlays and bypass existing PipeRouters before planning the flow.
local COL_STEP, ROW_STEP = 1.5, 1.5
local ISLAND_GAP, INPUTS_LEFT = 3, true
local START_GAP = 0      -- empty columns between the start underlay and the first flow column (0 = none)
-- frame margins and tile size in FILE units (the units Underlay Size uses); converted with the
-- flow-to-file ratio measured from your own nodes, so frames fit at any grid scale
local FRAME_TILE_W, FRAME_TILE_H = 96, 28
local FRAME_PAD_X, FRAME_PAD_TOP, FRAME_PAD_BOT = 16, 44, 16
local FRAME_PAD_RIGHT = 72  -- extra room so the loader column stays inside the right edge
local UND_X, UND_Y = 110, 33
local TILE_W, TILE_H = 0.87, 0.79
local owner = "PSN.ArrangeNodes.GeneratedV2"
local app = fu or fusion or Fusion()
local comp = comp or (app and app.CurrentComp)
if not comp then print("Open a Fusion composition first.") return end
local flow = comp.CurrentFrame and comp.CurrentFrame.FlowView
if not flow then print("Open the Flow view first.") return end

local function connect(input, output)
    input:ConnectTo(output)
    assert(input:GetConnectedOutput() == output, "Fusion rejected a connection")
end

local function arrange()
    local old = {}
    for _, t in pairs(comp:GetToolList(false) or {}) do
        local reg = t:GetAttrs().TOOLS_RegID
        if reg == "Underlay" then t:Delete() end
        if reg == "PipeRouter" then old[#old+1] = t end
    end
    -- Bypass each router before deleting it, including any user-added fan-out.
    for _, t in ipairs(old) do
        local original = t:FindMainInput(1):GetConnectedOutput()
        local output = t:FindMainOutput(1)
        local consumers = output:GetConnectedInputs() or {}
        for _, input in pairs(consumers) do connect(input, original) end
        assert(not next(output:GetConnectedInputs() or {}), "Router still has consumers")
        t:Delete()
    end
-- ---------------------------------------------------------------- collect

local names, toolByName, regidOf = {}, {}, {}
local posY, minX, minY = {}, math.huge, math.huge
for _, t in pairs(comp:GetToolList(false) or {}) do
	local a = t:GetAttrs()
	local name, regid = a.TOOLS_Name, a.TOOLS_RegID
	-- modifiers, splines and other sub-operators share the tool list but have no flow
	-- tile of their own, so they must stay out of the lattice
	local ok, x, y = pcall(function() return flow:GetPos(t) end)
	if name and name ~= "" and regid ~= "Underlay" and regid ~= "Note" and regid ~= "StickyNote" and ok and type(x) == "number" and type(y) == "number" then
		toolByName[name] = t
		regidOf[name] = regid
		names[#names + 1] = name
		posY[name] = y
		if x < minX then minX = x end
		if y < minY then minY = y end
	end
end
table.sort(names)
local n = #names
if n == 0 then print("PSN_ArrangeNodes: no nodes to arrange") return end
if minX == math.huge then minX = 0 end
if minY == math.huge then minY = 0 end

-- Measure how many file units one flow unit is (per axis) by comparing flow:GetPos with the Pos
-- saved in each tool's settings. UND_X/UND_Y are only the fallback when that is unavailable.
do
    local pts={}
    for _,name in ipairs(names) do
        if #pts>=80 then break end
        local ok,saved=pcall(function()
            local vi=toolByName[name]:SaveSettings().Tools[name].ViewInfo
            return {tonumber(vi.Pos[1]),tonumber(vi.Pos[2])}
        end)
        local okP,fx,fy=pcall(function() return flow:GetPos(toolByName[name]) end)
        if ok and saved and saved[1] and saved[2] and okP and type(fx)=="number" then
            pts[#pts+1]={fx,fy,saved[1],saved[2]}
        end
    end
    local function ratio(fi,si)
        local bestSpan,k=0,nil
        for i=1,#pts do for j=i+1,#pts do
            local span=math.abs(pts[i][fi]-pts[j][fi])
            if span>bestSpan then bestSpan=span; k=(pts[i][si]-pts[j][si])/(pts[i][fi]-pts[j][fi]) end
        end end
        if bestSpan>=0.5 and k and k>=15 and k<=1000 then return k end
    end
    local kx,ky=ratio(1,3),ratio(2,4)
    if kx then UND_X=kx end
    if ky then UND_Y=ky end
    print(string.format("Flow scale: %.1f x %.1f file units per flow unit (%s)",UND_X,UND_Y,(kx and ky) and "measured" or "fallback"))
end


-- ---------------------------------------------------------------- graph

local preds, succs = {}, {}
for _, name in ipairs(names) do preds[name], succs[name] = {}, {} end

local function srcNameOf(inp)
	local okOut, out = pcall(function() return inp:GetConnectedOutput() end)
	if not okOut or not out then return nil end
	local okT, st = pcall(function() return out:GetTool() end)
	if not okT or not st then return nil end
	local okA, a = pcall(function() return st:GetAttrs() end)
	return okA and a and a.TOOLS_Name or nil
end

local wires = {}
local seen = {}
local function addEdge(src, dst, order)
	if src == nil or src == dst or toolByName[src] == nil then return end
	local key = src .. "\0" .. dst
	if seen[key] then return end
	seen[key] = true
	preds[dst][#preds[dst] + 1] = { name = src, idx = order }
	succs[src][#succs[src] + 1] = { name = dst, idx = order }
end

for _, name in ipairs(names) do
	local t = toolByName[name]
	local mainIDs = {}
    local hasPrimary=false
	local i = 1
	while true do
		local ok, inp = pcall(function() return t:FindMainInput(i) end)
		if not ok or inp == nil then break end
		local okID, id = pcall(function() return inp:GetAttrs().INPS_ID end)
		if okID and id then mainIDs[id] = i end
		local source=srcNameOf(inp)
        if source and toolByName[source] then
            -- An empty Background must not break a foreground-only Merge chain.
            addEdge(source,name,hasPrimary and i or 1)
            hasPrimary=true
        end
		i = i + 1
	end
	-- mask / effect inputs: still wires, ordered after the main ones
	local side = 0
    local inputs = {}
    for _, inp in pairs(t:GetInputList() or {}) do
        local out = inp:GetConnectedOutput()
        if out then
            local source = out:GetTool():GetAttrs().TOOLS_Name
            if toolByName[source] then
                inputs[#inputs+1] = {id=inp:GetAttrs().INPS_ID, src=source, dst=name, input=inp, output=out}
            end
        end
    end
    table.sort(inputs, function(a,b) return tostring(a.id)<tostring(b.id) end)
    for _,w in ipairs(inputs) do
        wires[#wires+1]=w
        if not mainIDs[w.id] and not seen[w.src .. "\0" .. name] then
            side=side+1
            addEdge(w.src,name,100+side)
        end
    end
end

-- weakly connected islands (mask connections included)
local parent = {}
local function find(a)
	while parent[a] ~= a do
		parent[a] = parent[parent[a]] or parent[a]
		a = parent[a]
	end
	return a
end
for _, name in ipairs(names) do parent[name] = name end
for _, name in ipairs(names) do
	for _, e in ipairs(preds[name]) do
		local ra, rb = find(name), find(e.name)
		if ra ~= rb then parent[ra] = rb end
	end
end

-- tools with no wires at all are parked separately
local loose = {}
for _, name in ipairs(names) do
	if #preds[name] == 0 and #succs[name] == 0 then loose[#loose + 1] = name end
end

local islands, islandOf = {}, {}
for _, name in ipairs(names) do
	if #preds[name] > 0 or #succs[name] > 0 then
		local root = find(name)
		local isl = islandOf[root]
		if not isl then
			isl = { root = root, names = {}, top = math.huge }
			islandOf[root] = isl
			islands[#islands + 1] = isl
		end
		isl.names[#isl.names + 1] = name
		local y = posY[name] or 0
		if y < isl.top then isl.top = y end
	end
end
table.sort(islands, function(a, b)
	if a.top ~= b.top then return a.top < b.top end
	return a.root < b.root
end)


-- An overlap counts even on adjacent wires if they double back along one another.
local function hit(a,b,c,d)
    local function cross(p,q,r)
        return (q.x-p.x)*(r.y-p.y)-(q.y-p.y)*(r.x-p.x)
    end
    local function on(p,q,r)
        return cross(p,q,r)==0 and r.x>=math.min(p.x,q.x) and r.x<=math.max(p.x,q.x)
            and r.y>=math.min(p.y,q.y) and r.y<=math.max(p.y,q.y)
    end
    if cross(a,b,c)*cross(a,b,d)<0 and cross(c,d,a)*cross(c,d,b)<0 then return 1 end
    if cross(a,b,c)==0 and cross(a,b,d)==0 then
        local k = a.x==b.x and "y" or "x"
        if math.min(math.max(a[k],b[k]),math.max(c[k],d[k])) >
           math.max(math.min(a[k],b[k]),math.min(c[k],d[k])) then return 1 end
    end
    if a==c or a==d or b==c or b==d then return 0 end
    return (on(a,b,c) or on(a,b,d) or on(c,d,a) or on(c,d,b)) and 1 or 0
end

local function scoreSegment(a,b,points,segments)
    local cost = 0
    for _, p in pairs(points) do
        if p~=a and p~=b then
            -- Clip the segment against the node rectangle in grid units.
            local lo,hi=0,1
            for _,k in ipairs({"x","y"}) do
                local r = k=="x" and TILE_W/(2*COL_STEP) or TILE_H/(2*ROW_STEP)
                local delta=b[k]-a[k]
                if delta==0 then
                    if math.abs(a[k]-p[k])>r then hi=-1 end
                else
                    local t,u=(p[k]-r-a[k])/delta,(p[k]+r-a[k])/delta
                    lo,hi=math.max(lo,math.min(t,u)),math.min(hi,math.max(t,u))
                end
            end
            if lo<=hi then cost=cost+100 end
        end
    end
    for _,s in ipairs(segments) do cost=cost+hit(a,b,s[1],s[2]) end
    return cost
end
-- ---------------------------------------------------------------- columns + lanes

local col, lane, place = {}, {}, {}
local inputNames,endNames,inputSet,endSet,folderSet={},{},{},{},{}
-- a tool is a PSN kind when its RegID or its name starts with the kind (macros / groups)
local FOLDER_KIND,LOAD_KIND="PSN_Folder","PSN_Load"
local function kindIs(v,kind)
    local k=kind:lower()
    return tostring(regidOf[v] or ""):lower():sub(1,#k)==k or v:lower():sub(1,#k)==k
end
local function folder(v) return kindIs(v,FOLDER_KIND) end
local function media(v)
    return regidOf[v]=="Loader" or regidOf[v]=="MediaIn" or (kindIs(v,LOAD_KIND) and not folder(v))
end
-- F = number of columns in front of the loaders: 1 when the comp has PSN_Folder nodes
local F=0
for _,v in ipairs(names) do
    if folder(v) then folderSet[v]=true; F=1
    elseif media(v) then inputSet[v]=true end
end
for _,isl in ipairs(islands) do
    for _,v in ipairs(isl.names) do
        if #succs[v]==0 and not folderSet[v] then endSet[v]=true end
    end
end
local IC=F+1+START_GAP   -- first column a non-input tool or router may use
-- only these kinds may sit inside the start underlay; generators and other roots do not
for _,v in ipairs(names) do
    if folderSet[v] or inputSet[v] then inputNames[#inputNames+1]=v end
    if endSet[v] then endNames[#endNames+1]=v end
end
-- the start underlay owns its members: they must not also be framed as outputs
local startSet={}
for _,v in ipairs(inputNames) do startSet[v]=true end
do
    local kept={}
    for _,v in ipairs(endNames) do if not startSet[v] then kept[#kept+1]=v end end
    endNames=kept
end

-- Partition the connected graph into paths, starting with the longest path
-- to a terminal. Prefer main inputs when paths have the same length.
local right=2
for _,isl in ipairs(islands) do
    local taken={}
    isl.lines={}
    while true do
        local memo,visiting={},{}
        local function upstream(v)
            if taken[v] or visiting[v] then return {} end
            if memo[v] then return memo[v] end
            visiting[v]=true
            local longest,first={},math.huge
            if not inputSet[v] then
                for _,e in ipairs(preds[v]) do
                    if not folderSet[e.name] then
                        local path=upstream(e.name)
                        if #path>#longest or (#path==#longest and e.idx<first) then longest,first=path,e.idx end
                    end
                end
            end
            visiting[v]=nil
            local line={}
            for _,n in ipairs(longest) do line[#line+1]=n end
            line[#line+1]=v
            memo[v]=line
            return line
        end
        local best={}
        for _,v in ipairs(isl.names) do
            if not taken[v] and not folderSet[v] and (#isl.lines>0 or endSet[v]) then
                local line=upstream(v)
                if #line>#best then best=line end
            end
        end
        if #best==0 then
            for _,v in ipairs(isl.names) do if not taken[v] and not folderSet[v] then best=upstream(v);break end end
        end
        if #best==0 then break end
        for _,v in ipairs(best) do taken[v]=true end
        isl.lines[#isl.lines+1]=best
        right=math.max(right,#best+1-(inputSet[best[1]] and 1 or 0)-(endSet[best[#best]] and 1 or 0))
    end
    isl.sink=isl.lines[1] and isl.lines[1][#isl.lines[1]]
end
right=right+F+START_GAP   -- folder column + gap push every path to the right

local pinned={}
local offsetLane=0
for _,isl in ipairs(islands) do
    local points,segments={},{}
    local edges={}
    local member={}
    for _,v in ipairs(isl.names) do member[v]=true end
    for _,w in ipairs(wires) do if member[w.dst] then edges[#edges+1]=w end end
    local function cell(x,y) return x..":"..y end
    local occupied={}
    for index,line in ipairs(isl.lines) do
        local tip=line[#line]
        local anchorY=0
        for _,e in ipairs(succs[tip]) do
            local dest=points[e.name]
            if dest then anchorY=dest.y;break end
        end
        local vertical=index>1 and #line<=2
        local best,chosen
        local function try(x,y,dy)
            local trial={}
            for i,v in ipairs(line) do
                local cx=inputSet[v] and F or endSet[v] and right or (vertical and x or x+i-1)
                if cx<0 or cx>right or (not inputSet[v] and not endSet[v] and (cx<IC or cx>=right)) then return end
                local cy=y+(i-1)*dy
                if occupied[cell(cx,cy)] then return end
                trial[v]={x=cx,y=cy}
            end
            local cost=math.abs(y)*.1
            for _,w in ipairs(edges) do
                local a,b=trial[w.src] or points[w.src],trial[w.dst] or points[w.dst]
                if a and b and (trial[w.src] or trial[w.dst]) then
                    cost=cost+math.abs(a.x-b.x)+math.abs(a.y-b.y)+6*math.max(0,a.x-b.x)
                    cost=cost+20*scoreSegment(a,b,points,segments)+20*scoreSegment(a,b,trial,{})
                end
            end
            if not best or cost<best then best,chosen=cost,trial end
        end
        if index==1 then try(inputSet[line[1]] and IC-1 or IC,0,0) end
        if not chosen then
            for distance=1,#isl.names+1 do
                for _,sign in ipairs({-1,1}) do
                    for x=IC,right-1 do
                        local dy=vertical and -sign or 0
                        try(x,anchorY+sign*distance-(#line-1)*dy,dy)
                    end
                end
                if chosen and distance>=4 then break end
            end
        end
        assert(chosen,"Could not place calculation branch")
        for _,v in ipairs(line) do
            local p=chosen[v]
            points[v]=p
            occupied[cell(p.x,p.y)]=true
            if #line>1 or inputSet[v] or endSet[v] then pinned[v]=true end
        end
        for _,w in ipairs(edges) do
            if (chosen[w.src] or chosen[w.dst]) and points[w.src] and points[w.dst] then
                segments[#segments+1]={points[w.src],points[w.dst]}
            end
        end
    end

    -- PSN_Folder column: each folder stands on the row of the load it feeds
    for _,v in ipairs(isl.names) do
        if folderSet[v] then
            local want
            for _,e in ipairs(succs[v]) do
                local dest=points[e.name]
                if dest and (want==nil or dest.y<want) then want=dest.y end   -- top row of its loads
            end
            want=want or 0
            local y
            for d=0,#isl.names+2 do
                for _,sign in ipairs(d==0 and {0} or {-1,1}) do
                    if y==nil and not occupied[cell(0,want+sign*d)] then y=want+sign*d end
                end
                if y~=nil then break end
            end
            points[v]={x=0,y=y}
            occupied[cell(0,y)]=true
            pinned[v]=true
            for _,w in ipairs(edges) do
                if (w.src==v or w.dst==v) and points[w.src] and points[w.dst] then
                    segments[#segments+1]={points[w.src],points[w.dst]}
                end
            end
        end
    end

    local top,bottom=math.huge,-math.huge
    for _,p in pairs(points) do top,bottom=math.min(top,p.y),math.max(bottom,p.y) end
    local low,high=top,bottom
    segments={}
    local long={}
    for _,w in ipairs(edges) do
        local a,b=points[w.src],points[w.dst]
        if math.abs(b.x-a.x)>=3 and (a.y~=b.y or scoreSegment(a,b,points,{})>0) then long[#long+1]=w
        else segments[#segments+1]={a,b} end
    end
    local obstacles={}
    for _,p in pairs(points) do obstacles[#obstacles+1]=p end
    for _,w in ipairs(long) do
        local a,b=points[w.src],points[w.dst]
        local dir=b.x>a.x and 1 or -1
        local best,chosen
        local function consider(bends)
            -- Compare direct, one-bend and outer routes. Reserve enough room
            -- for both router sockets and Flow grid snapping.
            for _,bend in ipairs(bends) do
                if bend.x<IC then return end   -- never inside the start columns
                for _,q in ipairs(obstacles) do
                    if math.abs(q.x-bend.x)<1 and math.abs(q.y-bend.y)<1 then return end
                end
            end
            if #bends==2 and math.abs(bends[1].x-bends[2].x)<1 and math.abs(bends[1].y-bends[2].y)<1 then return end
            local cost,last=#bends*3,a
            for j=1,#bends+1 do
                local p=bends[j] or b
                if last.x==p.x and last.y==p.y then return end
                cost=cost+100*scoreSegment(last,p,obstacles,segments)+math.abs(last.x-p.x)+math.abs(last.y-p.y)
                if last.y~=p.y and math.abs(last.x-p.x)>1 then cost=cost+2*math.abs(last.x-p.x) end
                last=p
            end
            if not best or cost<best then best,chosen=cost,bends end
        end
        consider({})
        for step=1,2 do
            consider({{x=math.max(a.x+dir*step,IC),y=b.y}})
            consider({{x=b.x-dir*step,y=a.y}})
        end
        for depth=1,#long+1 do
            local previous=best
            for _,y in ipairs({top-depth,bottom+depth}) do
                consider({{x=math.max(a.x+dir,IC),y=y},{x=b.x-dir,y=y}})
            end
            if depth>=3 and best==previous then break end
        end
        w.bends=chosen
        pinned[w.src],pinned[w.dst]=true,true
        local prev=a
        for _,p in ipairs(chosen) do
            segments[#segments+1]={prev,p}
            obstacles[#obstacles+1]=p
            prev=p
            low,high=math.min(low,p.y),math.max(high,p.y)
        end
        segments[#segments+1]={prev,b}
    end
    local shift=offsetLane-low
    for v,p in pairs(points) do place[v]={x=p.x*COL_STEP,y=(p.y+shift)*ROW_STEP} end
    for _,w in ipairs(long) do for _,p in ipairs(w.bends) do p.y=p.y+shift end end
    offsetLane=high+shift+ISLAND_GAP
end
local freeInputs,freeNodes=0,0
for _,v in ipairs(loose) do
    if inputSet[v] or folderSet[v] then
        place[v]={x=(inputSet[v] and F or 0)*COL_STEP,y=(offsetLane+freeInputs)*ROW_STEP}
        freeInputs=freeInputs+1
    else
        local span=math.max(1,right-IC)
        place[v]={x=(IC+freeNodes%span)*COL_STEP,y=(offsetLane+math.floor(freeNodes/span))*ROW_STEP}
        freeNodes=freeNodes+1
    end
end

local firstX=0
for _,p in pairs(place) do firstX=math.min(firstX,p.x) end
minX=minX-firstX
local firstY=math.huge
for _,p in pairs(place) do firstY=math.min(firstY,p.y) end
local originY=minY-firstY
for _,name in ipairs(names) do
    flow:SetPos(toolByName[name],minX+place[name].x,originY+place[name].y)
end
local hubs,groups={},{}
for _,w in ipairs(wires) do
    local a=w.input:GetAttrs()
    if a.INPS_DataType=="Mask" or a.INPS_ID=="EffectMask" then
        local key=w.src.."\0"..tostring(w.output:GetAttrs().OUTS_ID)
        if not groups[key] then groups[key]={}; hubs[#hubs+1]=groups[key] end
        table.insert(groups[key],w)
    end
end
local taken,existing={},{}
for _,v in ipairs(names) do
    local x,y=flow:GetPos(toolByName[v])
    taken[v]={x=(x-minX)/COL_STEP,y=(y-originY)/ROW_STEP}
end
for _,g in ipairs(hubs) do
    if #g>=3 then for _,w in ipairs(g) do w.hub=g;w.bends=nil end end
end
for _,w in ipairs(wires) do
    if not w.hub then
        local prev=taken[w.src]
        for _,p in ipairs(w.bends or {}) do
            existing[#existing+1]={prev,p}
            taken[#taken+1]=p
            prev=p
        end
        existing[#existing+1]={prev,taken[w.dst]}
    end
end
local protected={}
local count=0
for _,g in ipairs(hubs) do
    if #g>=3 then
        local src=taken[g[1].src]
        local best,chosen
        local function segmentCost(a,b)
            return 50*scoreSegment(a,b,taken,existing)+math.abs(a.x-b.x)+math.abs(a.y-b.y)
        end
        for radius=1,#names+2 do
            for dx=-radius,radius do
                for _,sign in ipairs({-1,1}) do
                    local p={x=src.x+dx,y=src.y+sign*radius}
                    local free=p.x>=IC
                    for _,q in pairs(taken) do
                        if math.abs(p.x-q.x)<.9 and math.abs(p.y-q.y)<.9 then free=false;break end
                    end
                    if free then
                        local cost=segmentCost(src,p)+4*(dx*dx+radius*radius)
                        for _,w in ipairs(g) do cost=cost+segmentCost(p,taken[w.dst]) end
                        if not best or cost<best then best,chosen=cost,p end
                    end
                end
            end
            if chosen and radius>=2 then break end
        end
        assert(chosen,"No free cell for mask junction")
        local x,y=minX+chosen.x*COL_STEP,originY+chosen.y*ROW_STEP
        local r=assert(comp:AddTool("PipeRouter",x,y))
        r:SetData(owner,"router")
        flow:SetPos(r,x,y)
        connect(r:FindMainInput(1),g[1].output)
        g.output=assert(r:FindMainOutput(1))
        protected[r:GetAttrs().TOOLS_Name]=true
        count=count+1
        taken[#taken+1]=chosen
        existing[#existing+1]={src,chosen}
        for _,w in ipairs(g) do existing[#existing+1]={chosen,taken[w.dst]} end
    end
end

for _,w in ipairs(wires) do
    local prev=w.hub and w.hub.output or w.output
    for _,p in ipairs(w.bends or {}) do
        -- Explicit coordinates suppress interactive insertion on the selected wire.
        local r=assert(comp:AddTool("PipeRouter",minX+p.x*COL_STEP,originY+p.y*ROW_STEP))
        r:SetData(owner,"router")
        local routerY=originY+p.y*ROW_STEP
        if p.y*ROW_STEP==place[w.dst].y then
            local _,snappedY=flow:GetPos(toolByName[w.dst])
            routerY=snappedY
        end
        flow:SetPos(r,minX+p.x*COL_STEP,routerY)
        connect(r:FindMainInput(1),prev)
        prev=assert(r:FindMainOutput(1))
        count=count+1
    end
    if prev~=w.output then connect(w.input,prev) end
    w.expected=prev
end
for _,w in ipairs(wires) do assert(w.input:GetConnectedOutput()==w.expected,"Wire verification failed") end

-- Refine the wires after Fusion has snapped every tile to the Flow grid.
local function refine()
    local points,byName,paths,segments={},{},{},{}
    local function read(p)
        p.x,p.y=flow:GetPos(p.tool)
    end
    local function point(t)
        local name=t:GetAttrs().TOOLS_Name
        if not byName[name] then
            local p={tool=t}
            read(p)
            points[#points+1]=p
            byName[name]=p
        end
        return byName[name]
    end
    for _,name in ipairs(names) do point(toolByName[name]) end
    local function rebuild()
        segments={}
        local seen={}
        for _,path in ipairs(paths) do
            for i=2,#path do
                local a,b=path[i-1],path[i]
                seen[a]=seen[a] or {}
                if not seen[a][b] then segments[#segments+1]={a,b};seen[a][b]=true end
            end
        end
    end
    for _,w in ipairs(wires) do
        local path={byName[w.dst]}
        local out=w.input:GetConnectedOutput()
        while out~=w.output do
            local router=out:GetTool()
            assert(router:GetData(owner)=="router","Unexpected wire while measuring layout")
            table.insert(path,1,point(router))
            out=router:FindMainInput(1):GetConnectedOutput()
        end
        table.insert(path,1,byName[w.src])
        paths[#paths+1]=path
    end
    rebuild()
    local function score()
        local length,crossings,blocks,parallel=0,0,0,0
        for i,p in ipairs(points) do
            if not p.removed then
                for j=1,i-1 do
                    local q=points[j]
                    if not q.removed and math.abs(p.x-q.x)<TILE_W and math.abs(p.y-q.y)<TILE_H then blocks=blocks+1 end
                end
            end
        end
        for i,s in ipairs(segments) do
            local a,b=s[1],s[2]
            local dx,dy=b.x-a.x,b.y-a.y
            length=length+math.sqrt((dx*UND_X)^2+(dy*UND_Y)^2)
            if math.abs(dy)<0.1 and math.abs(dx)>=COL_STEP*.9 then parallel=parallel+1 end
            for j=1,i-1 do crossings=crossings+hit(a,b,segments[j][1],segments[j][2]) end
            for _,p in ipairs(points) do
                if not p.removed and p~=a and p~=b then
                    local lo,hi=0,1
                    if dx==0 then
                        if math.abs(a.x-p.x)>TILE_W/2 then hi=-1 end
                    else
                        local t,u=(p.x-TILE_W/2-a.x)/dx,(p.x+TILE_W/2-a.x)/dx
                        lo,hi=math.max(lo,math.min(t,u)),math.min(hi,math.max(t,u))
                    end
                    if dy==0 then
                        if math.abs(a.y-p.y)>TILE_H/2 then hi=-1 end
                    else
                        local t,u=(p.y-TILE_H/2-a.y)/dy,(p.y+TILE_H/2-a.y)/dy
                        lo,hi=math.max(lo,math.min(t,u)),math.min(hi,math.max(t,u))
                    end
                    if lo<=hi then blocks=blocks+1 end
                end
            end
        end
        return {length=length,cross=crossings,blocks=blocks,parallel=parallel}
    end
    local function improves(s,b)
        return s.cross<=b.cross and s.blocks<=b.blocks and s.parallel>=b.parallel and s.length<b.length-.1
    end
    local best=score()
    local initial=best.length
    local interiorX=minX+IC*COL_STEP
    local function allowed(group,d)
        for _,p in ipairs(group) do
            local nm=p.tool:GetAttrs().TOOLS_Name
            if not inputSet[nm] and not folderSet[nm] and p.x+d[1]<interiorX-0.26 then return false end
        end
        return true
    end
    local function move(group,deltas)
        local old={}
        for i,p in ipairs(group) do old[i]={p.x,p.y} end
        local target,choice=best,nil
        for _,d in ipairs(deltas) do
            if allowed(group,d) then
                for i,p in ipairs(group) do p.x,p.y=old[i][1]+d[1],old[i][2]+d[2] end
                local s=score()
                if improves(s,target) then target,choice=s,d end
            end
        end
        for i,p in ipairs(group) do p.x,p.y=old[i][1],old[i][2] end
        if choice then
            for _,p in ipairs(group) do flow:SetPos(p.tool,p.x+choice[1],p.y+choice[2]); read(p) end
            local measured=score()
            if improves(measured,best) then best=measured
            else
                for i,p in ipairs(group) do flow:SetPos(p.tool,old[i][1],old[i][2]); read(p) end
                best=score()
            end
        end
    end
    local vertical={{0,-1},{0,1},{0,-2},{0,2}}
    local neighbors={{0,-1},{0,1},{-.5,0},{.5,0}}
    for _,isl in ipairs(islands) do
        local trunk,cur={},isl.sink
        while cur and not trunk[cur] do
            trunk[cur]=true
            local up
            for _,e in ipairs(preds[cur]) do if e.idx==1 then up=e.name; break end end
            cur=up
        end
        local function movable(name)
            return not pinned[name] and not trunk[name] and not inputSet[name] and not folderSet[name]
        end
        -- Pass 1: move unshared upstream branches as a unit.
        for _,dst in ipairs(isl.names) do
            for _,e in ipairs(preds[dst]) do
                if e.idx~=1 and movable(e.name) and #succs[e.name]==1 then
                    local group,seen={},{}
                    local function collect(v)
                        if seen[v] or not movable(v) or #succs[v]~=1 then return end
                        seen[v]=true
                        group[#group+1]=byName[v]
                        for _,input in ipairs(preds[v]) do collect(input.name) end
                    end
                    collect(e.name)
                    if #group>1 then move(group,vertical) end
                end
            end
        end
        -- Pass 2: shorten individual side connections in neighboring grid cells.
        for _,v in ipairs(isl.names) do if movable(v) then move({byName[v]},neighbors) end end
    end
    -- Pass 3: bypass a router only when the direct wire earns its place.
    for k,path in ipairs(paths) do
        for j=#path-1,2,-1 do
            if not protected[path[j].tool:GetAttrs().TOOLS_Name] then
            local p=table.remove(path,j)
            p.removed=true
            rebuild()
            local s=score()
            if improves(s,best) and (math.abs(path[j-1].y-path[j].y)<.1 or math.abs(path[j-1].x-path[j].x)<.1) then
                local w=wires[k]
                local input=j==#path and w.input or path[j].tool:FindMainInput(1)
                local out=p.tool:FindMainInput(1):GetConnectedOutput()
                connect(input,out)
                assert(not next(p.tool:FindMainOutput(1):GetConnectedInputs() or {}))
                p.tool:Delete()
                count=count-1
                best=s
            else
                p.removed=false
                table.insert(path,j,p)
                rebuild()
            end
            end
        end
    end
    print(string.format("Three-pass refinement: estimated wire length %.0f -> %.0f Flow pixels",initial,best.length))
end
refine()

local fallback=0
local function frameGroup(label,members,tint)
    if #members==0 then return end
    local l,t,r,b=math.huge,math.huge,-math.huge,-math.huge
    for _,name in ipairs(members) do
        local x,y=flow:GetPos(toolByName[name])
        l,t,r,b=math.min(l,x),math.min(t,y),math.max(r,x),math.max(b,y)
    end
    -- the frame is the bounding box of the tile CENTRES plus half a tile and a margin, all
    -- converted from file units with the measured scale; the top margin holds the title bar
    local hw,hh=FRAME_TILE_W/2/UND_X,FRAME_TILE_H/2/UND_Y
    local left,right=l-hw-FRAME_PAD_X/UND_X,r+hw+FRAME_PAD_RIGHT/UND_X
    local top,bottom=t-hh-FRAME_PAD_TOP/UND_Y,b+hh+FRAME_PAD_BOT/UND_Y
    local id=label
    local suffix=1
    while comp:FindTool(id) do suffix=suffix+1; id=label.."_"..suffix end
    local function paste(px,py)
        local data=string.format("{Tools=ordered(){%s=Underlay{ViewInfo=UnderlayInfo{Pos={%g,%g},Size={%g,%g}}}}}",
            id,px,py,(right-px)*UND_X,(bottom-py)*UND_Y)
        flow:Select()
        comp:Paste(assert(bmd.readstring(data)))
        local f=assert(comp:FindTool(id),"Could not identify pasted underlay "..id)
        f:SetData(owner,"frame")
        f.TileColor=tint
        return f
    end
    -- Fusion snaps the corner to its grid: find the slot at or up-left of the wanted corner,
    -- then size the frame from where it really sits so the far edges stay exact
    local frame=paste(left,top)
    local bx,by,bd
    for _,dx in ipairs({0,-0.25,-0.5,-0.75,-1}) do
        for _,dy in ipairs({0,-0.25,-0.5,-0.75,-1}) do
            flow:SetPos(frame,left+dx,top+dy)
            local x,y=flow:GetPos(frame)
            if type(x)=="number" and x<=left+1e-6 and y<=top+1e-6 then
                local d=(left-x)+(top-y)
                if not bd or d<bd-1e-9 then bd,bx,by=d,x,y end
            end
        end
    end
    if not bx then bx,by=flow:GetPos(frame) end
    if math.abs(bx-left)>0.01 or math.abs(by-top)>0.01 then
        frame:Delete()
        frame=paste(bx,by)
    end
    flow:SetPos(frame,bx,by)
end
-- start block sits well left of the rest of the graph
for _,n in ipairs(inputNames) do
    local x,y=flow:GetPos(toolByName[n])
    flow:SetPos(toolByName[n],x-3*COL_STEP,y)
end
frameGroup("PSN_START_1",inputNames,{R=.72,G=.58,B=.86})
frameGroup("PSN_OUTPUTS_1",endNames,{R=.93,G=.55,B=.13})
print(string.format("Arranged %d operators with %d waypoints. %d frame members used standard tile dimensions.",n,count,fallback))
-- audit: the start underlay may hold only PSN_Folder / Loader / MediaIn / PSN_Load
do
    local inSet={}
    for _,v in ipairs(inputNames) do inSet[v]=true end
    local maxX,top,bottom=-math.huge,math.huge,-math.huge
    for _,v in ipairs(inputNames) do
        local x,y=flow:GetPos(toolByName[v])
        maxX,top,bottom=math.max(maxX,x),math.min(top,y),math.max(bottom,y)
    end
    local intruders={}
    if maxX>-math.huge then
        for _,t in pairs(comp:GetToolList(false) or {}) do
            local nm=t:GetAttrs().TOOLS_Name
            if t:GetAttrs().TOOLS_RegID~="Underlay" and not inSet[nm] then
                local ok,x,y=pcall(function() return flow:GetPos(t) end)
                if ok and type(x)=="number" and x<=maxX+TILE_W/2 and y>=top-TILE_H/2 and y<=bottom+TILE_H/2 then
                    intruders[#intruders+1]=nm
                end
            end
        end
    end
    print(string.format("Start underlay: %d member(s), %d column(s), %d foreign tool(s) inside%s",
        #inputNames,F+1,#intruders,#intruders>0 and (": "..table.concat(intruders,", ")) or ""))
end
end

print("PSN Arrange Nodes: arranging "..tostring(comp:GetAttrs().COMPS_Name)..". Please wait.")
comp:Lock()
local started=false
local ok,err=xpcall(function()
    comp:StartUndo("PSN Arrange Nodes")
    started=true
    arrange()
end,debug.traceback)
if started then comp:EndUndo(true) end
comp:Unlock()
if ok then pcall(function() flow:FrameAll(); flow:Refresh() end)
else print("PSN Arrange Nodes stopped. Undo 'PSN Arrange Nodes' to restore the previous state.\n"..tostring(err)) end
