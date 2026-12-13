-- Block Studio PRE1 | Rustudio local plugin | GPL-3.0-only
-- Offline visual Luau authoring. No HTTP or AI calls.
local Http = game:GetService("HttpService")
local Selection = game:GetService("Selection")
local History = game:GetService("ChangeHistoryService")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local ATTR = "BlockStudioPRE1"
local LIMIT = 120
local colors = {
    Eventos = Color3.fromRGB(164,118,35),
    Controle = Color3.fromRGB(181,101,39),
    Dados = Color3.fromRGB(169,70,90),
    Objetos = Color3.fromRGB(55,110,181),
    Jogador = Color3.fromRGB(115,80,173),
    Interface = Color3.fromRGB(36,124,131),
    Audio = Color3.fromRGB(166,74,137),
}
local categories = {"Controle","Dados","Objetos","Jogador","Interface","Audio"}
local events = {
    {id="start", label="Ao iniciar o servidor"},
    {id="join", label="Quando jogador entrar"},
    {id="touch", label="Quando a peca for tocada"},
    {id="click", label="Quando o botao for clicado"},
}
local defs = {
    {id="print",cat="Controle",label="Exibir no Output",fields={{"Mensagem","Ola, mundo!"}}},
    {id="wait",cat="Controle",label="Esperar segundos",fields={{"Segundos","1"}}},
    {id="repeat",cat="Controle",label="Repetir vezes",nest=true,fields={{"Vezes","3"}}},
    {id="if",cat="Controle",label="Se variavel >= numero",nest=true,fields={{"Variavel","pontos"},{"Numero","5"}}},
    {id="set",cat="Dados",label="Definir variavel numerica",fields={{"Nome","pontos"},{"Valor","0"}}},
    {id="add",cat="Dados",label="Somar a variavel",fields={{"Nome","pontos"},{"Valor","1"}}},
    {id="printvar",cat="Dados",label="Exibir valor da variavel",fields={{"Nome","pontos"}}},
    {id="part",cat="Objetos",label="Criar peca ancorada",fields={{"Nome","MinhaPeca"},{"X","0"},{"Y","5"},{"Z","0"}}},
    {id="color",cat="Objetos",label="Mudar cor de peca",fields={{"Nome em Workspace","MinhaPeca"},{"R","0"},{"G","170"},{"B","255"}}},
    {id="trans",cat="Objetos",label="Mudar transparencia",fields={{"Nome em Workspace","MinhaPeca"},{"Valor 0-1","0.5"}}},
    {id="move",cat="Objetos",label="Mover peca para posicao",fields={{"Nome em Workspace","MinhaPeca"},{"X","0"},{"Y","5"},{"Z","0"}}},
    {id="speed",cat="Jogador",label="Definir velocidade",fields={{"WalkSpeed","24"}},player=true},
    {id="health",cat="Jogador",label="Definir vida",fields={{"Vida","100"}},player=true},
    {id="attribute",cat="Jogador",label="Definir atributo numerico",fields={{"Atributo","Dinheiro"},{"Valor","500"}},player=true},
    {id="text",cat="Interface",label="Alterar texto do botao",fields={{"Texto","Clicado!"}},click=true},
    {id="visible",cat="Interface",label="Mostrar / ocultar botao",fields={{"true ou false","false"}},click=true},
    {id="sound",cat="Audio",label="Reproduzir som existente",fields={{"Nome em SoundService","WelcomeSound"}}},
}
local byId = {}
for _,d in ipairs(defs) do byId[d.id]=d end
local function fresh() return {version=1,event="start",name="BlockScript",blocks={}} end
local doc = fresh()
local selected, loaded, original = nil,nil,nil
local undo, redo = {},{}
local dirty = false
local pending = nil
local function encode(v) return Http:JSONEncode(v) end
local function decode(v) return Http:JSONDecode(v) end
local function clone(v) return decode(encode(v)) end
local function checkpoint()
    table.insert(undo, clone(doc))
    if #undo>40 then table.remove(undo,1) end
    redo={}; dirty=true; pending=nil
end
local function indexOfEvent(id)
    for i,e in ipairs(events) do if e.id==id then return i end end
end
local function validate(v)
    assert(type(v)=="table" and v.version==1 and indexOfEvent(v.event),"Formato de blocos invalido")
    assert(type(v.name)=="string" and #v.name>0 and #v.name<=80,"Nome invalido")
    assert(type(v.blocks)=="table" and #v.blocks<=LIMIT,"Muitos blocos")
    local lastDepth=0
    for i,b in ipairs(v.blocks) do
        assert(type(b)=="table" and byId[b.id],"Bloco desconhecido: "..i)
        local d=byId[b.id]
        assert(type(b.depth)=="number" and b.depth%1==0 and b.depth>=0 and b.depth<=5,"Nivel invalido")
        if i==1 then assert(b.depth==0,"Primeiro bloco deve estar na raiz")
        else assert(b.depth<=lastDepth or (b.depth==lastDepth+1 and byId[v.blocks[i-1].id].nest),"Encaixe invalido: "..i) end
        lastDepth=b.depth
        assert(type(b.args)=="table" and #b.args==#d.fields,"Campos invalidos")
        for _,a in ipairs(b.args) do assert(type(a)=="string" and #a<=240,"Campo muito longo") end
        assert(not d.player or v.event=="join","Bloco de jogador exige evento de entrada")
        assert(not d.click or v.event=="click","Bloco de interface exige evento de clique")
    end
end
local function num(v,lo,hi,integer)
    local n=tonumber(v)
    assert(n and n==n and n>=lo and n<=hi and (not integer or n%1==0),"Numero invalido: "..v)
    return tostring(n)
end
local function q(v) return string.format("%q",v) end
local function key(v) assert(#v>0,"Nome vazio");return q(v) end
local function generate(v)
    validate(v)
    local out={"-- Block Studio PRE1 | generated Luau","-- Edite os blocos pelo plugin."}
    local offset=0
    if v.event=="join" then table.insert(out,'game:GetService("Players").PlayerAdded:Connect(function(player)');offset=1
    elseif v.event=="touch" then table.insert(out,"script.Parent.Touched:Connect(function(hit)");offset=1
    elseif v.event=="click" then table.insert(out,"script.Parent.Activated:Connect(function()");offset=1 end
    local function emit(depth,s) table.insert(out,string.rep("    ",depth+offset)..s) end
    emit(0,"local vars = {}")
    local function value(a) return "(vars["..key(a).."] or 0)" end
    local function pos(a,i) return "Vector3.new("..num(a[i],-1000000,1000000)..", "..num(a[i+1],-1000000,1000000)..", "..num(a[i+2],-1000000,1000000)..")" end
    local open=0
    for i,b in ipairs(v.blocks) do
        local ok,err=pcall(function()
            while open>b.depth do open-=1;emit(open,"end") end
            local id,a,d=b.id,b.args,b.depth
            if id=="print" then emit(d,"print("..q(a[1])..")")
            elseif id=="wait" then emit(d,"task.wait("..num(a[1],0,600)..")")
            elseif id=="repeat" then emit(d,"for _ = 1, "..num(a[1],1,1000,true).." do");open=d+1
            elseif id=="if" then emit(d,"if "..value(a[1]).." >= "..num(a[2],-1e12,1e12).." then");open=d+1
            elseif id=="set" then emit(d,"vars["..key(a[1]).."] = "..num(a[2],-1e12,1e12))
            elseif id=="add" then emit(d,"vars["..key(a[1]).."] = "..value(a[1]).." + "..num(a[2],-1e12,1e12))
            elseif id=="printvar" then emit(d,"print("..value(a[1])..")")
            elseif id=="part" then
                emit(d,"do");emit(d+1,'local part = Instance.new("Part")');emit(d+1,"part.Name = "..key(a[1]));emit(d+1,"part.Anchored = true");emit(d+1,"part.Position = "..pos(a,2));emit(d+1,"part.Parent = workspace");emit(d,"end")
            elseif id=="color" or id=="trans" or id=="move" then
                local s
                if id=="color" then s="Color = Color3.fromRGB("..num(a[2],0,255,true)..", "..num(a[3],0,255,true)..", "..num(a[4],0,255,true)..")"
                elseif id=="trans" then s="Transparency = "..num(a[2],0,1)
                else s="Position = "..pos(a,2) end
                emit(d,"do");emit(d+1,"local part = workspace:FindFirstChild("..key(a[1])..")");emit(d+1,'if part and part:IsA("BasePart") then part.'..s.." end");emit(d,"end")
            elseif id=="speed" or id=="health" then
                local prop=id=="speed" and "WalkSpeed" or "Health"
                emit(d,"do");emit(d+1,"local character = player.Character or player.CharacterAdded:Wait()");emit(d+1,'local humanoid = character:WaitForChild("Humanoid", 10)');emit(d+1,"if humanoid then humanoid."..prop.." = "..num(a[1],0,id=="speed" and 200 or 100000).." end");emit(d,"end")
            elseif id=="attribute" then emit(d,"player:SetAttribute("..key(a[1])..", "..num(a[2],-1e12,1e12)..")")
            elseif id=="text" then emit(d,'if script.Parent:IsA("TextButton") then script.Parent.Text = '..q(a[1]).." end")
            elseif id=="visible" then assert(a[1]=="true" or a[1]=="false","Use true ou false");emit(d,"script.Parent.Visible = "..a[1])
            elseif id=="sound" then emit(d,"do");emit(d+1,'local sound = game:GetService("SoundService"):FindFirstChild('..key(a[1])..")");emit(d+1,'if sound and sound:IsA("Sound") then sound:Play() end');emit(d,"end") end
        end)
        if not ok then error("Bloco "..i..": "..tostring(err),0) end
    end
    while open>0 do open-=1;emit(open,"end") end
    if offset==1 then table.insert(out,"end)") end
    return table.concat(out,"\n").."\n"
end
local function finish(i)
    local depth=doc.blocks[i].depth
    local j=i+1
    while doc.blocks[j] and doc.blocks[j].depth>depth do j+=1 end
    return j-1
end
local function previous(i)
    local d=doc.blocks[i].depth
    for j=i-1,1,-1 do
        if doc.blocks[j].depth<d then return nil end
        if doc.blocks[j].depth==d then return j end
    end
end
local function relocate(from,to)
    if from==to then return end
    local last=finish(from)
    local d=doc.blocks[from].depth
    if to>=from and to<=last then return end
    if not doc.blocks[to] or doc.blocks[to].depth~=d then return end
    -- Only reorder siblings, not blocks belonging to another container.
    local function parent(i)
        for j=i-1,1,-1 do if doc.blocks[j].depth<d then return j end end
        return 0
    end
    if parent(from)~=parent(to) then return end
    local dest=to>from and finish(to)+1 or to
    checkpoint()
    local group={}
    for _=from,last do table.insert(group,table.remove(doc.blocks,from)) end
    if dest>last then dest-=#group end
    for i,b in ipairs(group) do table.insert(doc.blocks,dest+i-1,b) end
    selected=dest
end
local toolbar=plugin:CreateToolbar("Block Studio")
local toggle=toolbar:CreateButton("BlockStudio","Programacao visual em blocos","", "Block Studio")
toggle.ClickableWhenViewportHidden=true
local widget=plugin:CreateDockWidgetPluginGui("BlockStudioPRE1",DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float,false,false,520,600,280,300))
widget.Title="Block Studio | PRE1"
local C={bg=Color3.fromRGB(24,26,34),panel=Color3.fromRGB(35,39,50),text=Color3.fromRGB(243,245,250),muted=Color3.fromRGB(170,181,201),accent=Color3.fromRGB(79,99,178),green=Color3.fromRGB(45,132,97),red=Color3.fromRGB(152,62,76)}
local function make(class,parent,props)
    local o=Instance.new(class)
    for k,v in pairs(props or {}) do o[k]=v end
    o.Parent=parent
    return o
end
local function rounded(o,r) make("UICorner",o,{CornerRadius=UDim.new(0,r or 6)}) end
local function frame(parent,x,y,w,h,color)
    return make("Frame",parent,{Position=x,Size=y,BackgroundColor3=w or C.panel,BorderSizePixel=0})
end
local root=make("Frame",widget,{Size=UDim2.fromScale(1,1),BackgroundColor3=C.bg,BorderSizePixel=0})
local function label(parent,txt,pos,size,fs)
    return make("TextLabel",parent,{Position=pos,Size=size,BackgroundTransparency=1,Text=txt,TextColor3=C.text,TextSize=fs or 14,Font=Enum.Font.SourceSans,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd})
end
local function button(parent,txt,pos,size,color,callback)
    local o=make("TextButton",parent,{Position=pos,Size=size,Text=txt,TextColor3=C.text,TextSize=15,Font=Enum.Font.SourceSansSemibold,BackgroundColor3=color or C.panel,BorderSizePixel=0,AutoButtonColor=true})
    rounded(o);o.Activated:Connect(callback);return o
end
local function input(parent,txt,pos,size,callback)
    local o=make("TextBox",parent,{Position=pos,Size=size,Text=txt,TextColor3=C.text,TextSize=16,Font=Enum.Font.SourceSans,BackgroundColor3=C.bg,BorderSizePixel=0,ClearTextOnFocus=false,TextXAlignment=Enum.TextXAlignment.Left})
    rounded(o)
    o.FocusLost:Connect(function() callback(o.Text) end)
    return o
end
local function rowButtons(parent,y,items)
    for i,item in ipairs(items) do
        button(parent,item[1],UDim2.new((i-1)/#items,3,0,y),UDim2.new(1/#items,-6,0,32),item[3],item[2])
    end
end
local title=label(root,"BLOCK STUDIO  |  PRE1",UDim2.fromOffset(9,2),UDim2.new(1,-18,0,26),19)
local status=label(root,"Pronto. Monte os blocos e salve um Script.",UDim2.new(0,8,1,-30),UDim2.new(1,-16,0,28),13)
status.TextWrapped=true;status.TextTruncate=Enum.TextTruncate.None
local function notice(s) status.Text=tostring(s) end
local page="Montagem"
local cat=1
local render
local body=make("Frame",root,{Position=UDim2.fromOffset(5,106),Size=UDim2.new(1,-10,1,-140),BackgroundTransparency=1})
local function setPage(p) page=p;render() end
local function protect(fn)
    local ok,err=pcall(fn)
    if not ok then notice(tostring(err)) end
end
local function confirm(action)
    if dirty and pending~=action then pending=action;notice("Alteracoes nao salvas. Toque novamente para descartar.");return false end
    pending=nil;return true
end
local function reset()
    if not confirm("new") then return end
    doc=fresh();selected=nil;loaded=nil;original=nil;dirty=false;undo={};redo={};page="Montagem";render();notice("Novo projeto de blocos.")
end
local function getSelection()
    local s=Selection:Get()
    assert(#s==1,"Selecione exatamente um objeto no Explorer")
    return s[1]
end
local function loadSelected()
    if not confirm("load") then return end
    local s=getSelection()
    assert(s:IsA("Script") or s:IsA("LocalScript"),"Selecione um Script criado pelo Block Studio")
    local raw=s:GetAttribute(ATTR)
    assert(type(raw)=="string","Este script nao contem blocos salvos")
    local v=decode(raw);validate(v);generate(v)
    doc=v;loaded=s;original=s.Source;selected=nil;dirty=false;undo={};redo={};page="Montagem";render();notice("Blocos carregados: "..s.Name)
end
local function targetFor()
    if doc.event=="touch" or doc.event=="click" then
        local p=loaded and loaded.Parent or getSelection()
        if doc.event=="touch" then assert(p and p:IsA("BasePart") and p:IsDescendantOf(workspace),"Selecione uma peca do Workspace")
        else assert(p and p:IsA("GuiButton") and p:IsDescendantOf(game:GetService("StarterGui")),"Selecione um TextButton ou ImageButton em StarterGui") end
        return p,doc.event=="click" and "LocalScript" or "Script"
    end
    return game:GetService("ServerScriptService"),"Script"
end
local function save()
    assert(not RunService:IsRunning(),"Pare o Play antes de salvar")
    local src=generate(doc)
    local data=encode(doc)
    local parent,class=targetFor()
    if loaded then
        assert(loaded.Parent==parent and loaded.ClassName==class,"Evento mudou de destino. Crie um novo script.")
        assert(loaded.Source==original,"O codigo mudou fora do plugin. Reabra o script ou salve em novo.")
    end
    local existing=loaded
    local rec
    pcall(function() rec=History:TryBeginRecording("BlockStudioSave","Save Block Studio script") end)
    local made
    local oldName,oldSource,oldData
    if existing then oldName=existing.Name;oldSource=existing.Source;oldData=existing:GetAttribute(ATTR) end
    local ok,err=pcall(function()
        local s=existing or Instance.new(class)
        if not existing then made=s end
        s.Name=doc.name;s.Source=src;s:SetAttribute(ATTR,data);s.Parent=parent
        loaded=s;original=src
    end)
    if not ok then
        if made then pcall(function() made:Destroy() end) end
        if existing then pcall(function() existing.Name=oldName;existing.Source=oldSource;existing:SetAttribute(ATTR,oldData) end) end
        if rec then pcall(function() History:FinishRecording(rec,Enum.FinishRecordingOperation.Cancel) end) end
        error(err,0)
    end
    if rec then pcall(function() History:FinishRecording(rec,Enum.FinishRecordingOperation.Commit) end)
    else pcall(function() History:SetWaypoint("Block Studio save") end) end
    pcall(function() Selection:Set({loaded}) end)
    dirty=false;pending=nil;notice("Salvo: "..loaded:GetFullName().." | use Play para testar.")
end
rowButtons(root,29,{{"Novo",reset},{"Abrir",function() protect(loadSelected) end},{"Salvar",function() protect(save) end,C.green}})
rowButtons(root,67,{{"Blocos",function() setPage("Blocos") end,C.accent},{"Montagem",function() setPage("Montagem") end,C.accent},{"Luau",function() setPage("Luau") end,C.accent}})
local function add(d)
    if #doc.blocks>=LIMIT then notice("Limite de 120 blocos.");return end
    if d.player and doc.event~="join" then notice("Escolha evento de entrada de jogador.");return end
    if d.click and doc.event~="click" then notice("Escolha evento de clique.");return end
    checkpoint()
    local b={id=d.id,depth=0,args={}}
    for _,f in ipairs(d.fields) do table.insert(b.args,f[2]) end
    local at=#doc.blocks+1
    if selected and doc.blocks[selected] then
        local s=doc.blocks[selected]
        if byId[s.id].nest and s.depth<5 then b.depth=s.depth+1;at=selected+1
        else b.depth=s.depth;at=finish(selected)+1 end
    end
    table.insert(doc.blocks,at,b);selected=at;page="Montagem";render();notice("Bloco adicionado.")
end
local function changeEvent()
    local n=indexOfEvent(doc.event)%#events+1
    checkpoint();doc.event=events[n].id;render()
    notice("Evento alterado. Confira a compatibilidade dos blocos.")
end
local function historyMove(from,to)
    if #from==0 then return end
    table.insert(to,clone(doc));doc=table.remove(from);selected=nil;dirty=true;pending=nil;render()
end
local function editDepth(delta)
    if not selected then return end
    local i=selected;local b=doc.blocks[i];local last=finish(i)
    if delta==1 then
        local p=previous(i)
        if not p or not byId[doc.blocks[p].id].nest then notice("Selecione um bloco depois de Se ou Repetir.");return end
        for j=i,last do if doc.blocks[j].depth>=5 then notice("Limite de encaixe atingido.");return end end
    else
        if b.depth==0 then return end
        if doc.blocks[last+1] and doc.blocks[last+1].depth>=b.depth then notice("Mova para o fim do grupo antes de retirar o encaixe.");return end
    end
    checkpoint();for j=i,last do doc.blocks[j].depth+=delta end;render()
end
local function removeSelected()
    if not selected then return end
    local i=selected;local last=finish(i);checkpoint()
    for _=i,last do table.remove(doc.blocks,i) end
    selected=nil;render();notice("Bloco e filhos removidos. Use Desfazer para restaurar.")
end
local function scroll(parent,y,h)
    local s=make("ScrollingFrame",parent,{Position=UDim2.fromOffset(0,y),Size=h,CanvasSize=UDim2.fromOffset(0,0),BackgroundColor3=C.bg,BorderSizePixel=0,ScrollBarThickness=6,ScrollingDirection=Enum.ScrollingDirection.Y})
    return s
end
local rows={}
local drag=nil
local canvas=nil
local scrollY=0
local function beginDrag(i,o)
    o.InputBegan:Connect(function(inputObject)
        local t=inputObject.UserInputType
        if t==Enum.UserInputType.MouseButton1 or t==Enum.UserInputType.Touch then
            drag={index=i,input=inputObject,startY=inputObject.Position.Y}
        end
    end)
    o.InputEnded:Connect(function(io)
        if not drag then return end
        if io.UserInputType~=Enum.UserInputType.Touch and io.UserInputType~=Enum.UserInputType.MouseButton1 then return end
        local start=drag;drag=nil
        if math.abs(io.Position.Y-start.startY)<12 then return end
        for j,r in pairs(rows) do
            local y=r.AbsolutePosition.Y
            if io.Position.Y>=y and io.Position.Y<=y+r.AbsoluteSize.Y then
                relocate(start.index,j);render();return
            end
        end
    end)
end
render=function()
    if canvas and canvas.Parent then scrollY=canvas.CanvasPosition.Y end
    canvas=nil;rows={};drag=nil
    body:ClearAllChildren()
    title.Text="BLOCK STUDIO  |  PRE1"..(dirty and " *" or "")
    if page=="Blocos" then
        label(body,"Toque em um bloco para adicionar",UDim2.fromOffset(3,0),UDim2.new(1,-6,0,25),15)
        rowButtons(body,28,{{"<",function() cat=(cat-2)%#categories+1;render() end},{categories[cat],function() cat=cat%#categories+1;render() end,colors[categories[cat]]},{">",function() cat=cat%#categories+1;render() end}})
        local s=scroll(body,66,UDim2.new(1,0,1,-66))
        local y=4
        for _,d in ipairs(defs) do
            if d.cat==categories[cat] then
                local desc=d.label..(d.nest and "  [grupo]" or "")
                button(s,desc,UDim2.fromOffset(4,y),UDim2.new(1,-14,0,42),colors[d.cat],function() add(d) end)
                y+=48
            end
        end
        s.CanvasSize=UDim2.fromOffset(0,y+5)
    elseif page=="Luau" then
        local ok,src=pcall(generate,doc)
        label(body,ok and "Previa do codigo gerado" or "Corrija os campos indicados",UDim2.fromOffset(4,0),UDim2.new(1,-8,0,25),15)
        local s=scroll(body,28,UDim2.new(1,0,1,-28))
        local h=math.max(160, (select(2,tostring(src):gsub("\n",""))+2)*22)
        local t=make("TextBox",s,{Position=UDim2.fromOffset(5,4),Size=UDim2.new(1,-15,0,h),BackgroundColor3=C.panel,TextColor3=ok and C.text or Color3.fromRGB(255,145,145),Text=tostring(src),TextSize=15,Font=Enum.Font.Code,TextXAlignment=Enum.TextXAlignment.Left,TextYAlignment=Enum.TextYAlignment.Top,MultiLine=true,TextEditable=false,ClearTextOnFocus=false,TextWrapped=true,BorderSizePixel=0})
        s.CanvasSize=UDim2.fromOffset(0,h+10)
    else
        local ev=events[indexOfEvent(doc.event)]
        local name=input(body,doc.name,UDim2.fromOffset(4,0),UDim2.new(1,-8,0,31),function(t)
            if #t>0 and #t<=80 and t~=doc.name then checkpoint();doc.name=t;title.Text="BLOCK STUDIO  |  PRE1 *" end
        end)
        name.PlaceholderText="Nome do script"
        button(body,ev.label.."  >",UDim2.fromOffset(4,36),UDim2.new(1,-8,0,36),colors.Eventos,changeEvent)
        rowButtons(body,77,{{"Desfazer",function() historyMove(undo,redo) end},{"Refazer",function() historyMove(redo,undo) end},{"+ Bloco",function() setPage("Blocos") end,C.green}})
        rowButtons(body,114,{{"Subir",function() if selected then local p=previous(selected);if p then relocate(selected,p);render() end end end},{"Descer",function() if selected then local n=finish(selected)+1;if doc.blocks[n] then relocate(selected,n);render() end end end},{"Encaixar",function() editDepth(1) end},{"Retirar",function() editDepth(-1) end}})
        local s=scroll(body,151,UDim2.new(1,0,1,-151));canvas=s
        local y=4
        if #doc.blocks==0 then label(s,"Toque em + Bloco para comecar.",UDim2.fromOffset(6,y),UDim2.new(1,-12,0,36),15);y+=42 end
        for i,b in ipairs(doc.blocks) do
            local d=byId[b.id]
            local indent=b.depth*12
            local r=make("Frame",s,{Position=UDim2.fromOffset(4+indent,y),Size=UDim2.new(1,-14-indent,0,42),BackgroundColor3=colors[d.cat],BorderSizePixel=0})
            rounded(r);rows[i]=r
            local grip=button(r,"::",UDim2.fromOffset(3,4),UDim2.fromOffset(29,34),C.panel,function() selected=i;render() end)
            beginDrag(i,grip)
            local text=(selected==i and "> " or "")..i..". "..d.label
            button(r,text,UDim2.fromOffset(35,4),UDim2.new(1,-39,0,34),colors[d.cat],function() selected=i;render() end)
            y+=46
            if selected==i then
                for k,f in ipairs(d.fields) do
                    label(s,f[1],UDim2.fromOffset(9+indent,y),UDim2.new(1,-20-indent,0,19),13)
                    local box=input(s,b.args[k],UDim2.fromOffset(9+indent,y+20),UDim2.new(1,-25-indent,0,33),function(t)
                        if doc.blocks[i]==b and #t<=240 and t~=b.args[k] then checkpoint();b.args[k]=t;title.Text="BLOCK STUDIO  |  PRE1 *" end
                    end)
                    y+=58
                end
                button(s,"Excluir bloco / grupo",UDim2.fromOffset(9+indent,y),UDim2.new(1,-25-indent,0,32),C.red,removeSelected);y+=38
            end
        end
        s.CanvasSize=UDim2.fromOffset(0,y+8)
        s.CanvasPosition=Vector2.new(0,math.min(scrollY,math.max(0,y+8-s.AbsoluteSize.Y)))
    end
end
-- Global release fallback for desktop/touch events that leave the drag handle.
local release=UIS.InputEnded:Connect(function(io)
    if not drag then return end
    if io.UserInputType~=Enum.UserInputType.Touch and io.UserInputType~=Enum.UserInputType.MouseButton1 then return end
    local start=drag;drag=nil
    if math.abs(io.Position.Y-start.startY)<12 then return end
    for j,r in pairs(rows) do
        local y=r.AbsolutePosition.Y
        if io.Position.Y>=y and io.Position.Y<=y+r.AbsoluteSize.Y then relocate(start.index,j);render();return end
    end
end)
toggle.Click:Connect(function() widget.Enabled=not widget.Enabled;toggle:SetActive(widget.Enabled) end)
widget:GetPropertyChangedSignal("Enabled"):Connect(function() toggle:SetActive(widget.Enabled) end)
plugin.Unloading:Connect(function() release:Disconnect();root:Destroy() end)
render()
