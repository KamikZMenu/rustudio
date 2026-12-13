-- Block Studio PRE2 | Rustudio local plugin | GPL-3.0-only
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
    local out={"-- Block Studio PRE2 | generated Luau","-- Edite os blocos pelo plugin."}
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

-- No TextBox, CaptureFocus or native IME: the editor owns every input surface.
local toolbar=plugin:CreateToolbar("Block Studio")
local toggle=toolbar:CreateButton("BlockStudio","Programacao visual em blocos","","Block Studio")
toggle.ClickableWhenViewportHidden=true
local widget=plugin:CreateDockWidgetPluginGui("BlockStudioPRE1",DockWidgetPluginGuiInfo.new(Enum.InitialDockState.Float,false,false,650,470,320,240))
widget.Title="Block Studio | PRE2"
local C={
 bg=Color3.fromRGB(21,23,30),canvas=Color3.fromRGB(29,32,41),panel=Color3.fromRGB(37,40,50),
 line=Color3.fromRGB(52,55,66),text=Color3.fromRGB(245,246,250),muted=Color3.fromRGB(170,179,196),
 accent=Color3.fromRGB(116,91,199),green=Color3.fromRGB(40,139,97),red=Color3.fromRGB(156,60,76)
}
colors.Eventos=Color3.fromRGB(211,151,43)
colors.Controle=Color3.fromRGB(205,119,43)
colors.Dados=Color3.fromRGB(195,83,111)
colors.Objetos=Color3.fromRGB(63,125,205)
colors.Jogador=Color3.fromRGB(133,87,202)
colors.Interface=Color3.fromRGB(44,148,156)
colors.Audio=Color3.fromRGB(187,83,147)
local function make(class,parent,props)
    local o=Instance.new(class)
    for k,v in pairs(props or {}) do o[k]=v end
    o.Parent=parent
    return o
end
local function rounded(o,r) make("UICorner",o,{CornerRadius=UDim.new(0,r or 7)}) end
local function rect(parent,pos,size,color,z)
    return make("Frame",parent,{Position=pos,Size=size,BackgroundColor3=color,BorderSizePixel=0,ZIndex=z or 1})
end
local function label(parent,txt,pos,size,fs,z)
    return make("TextLabel",parent,{Position=pos,Size=size,BackgroundTransparency=1,Text=txt,TextColor3=C.text,TextSize=fs or 14,Font=Enum.Font.SourceSans,TextXAlignment=Enum.TextXAlignment.Left,TextTruncate=Enum.TextTruncate.AtEnd,ZIndex=z or 2})
end
local function button(parent,txt,pos,size,color,callback,z,fs)
    local o=make("TextButton",parent,{Position=pos,Size=size,Text=txt,TextColor3=C.text,TextSize=fs or 15,Font=Enum.Font.SourceSansSemibold,BackgroundColor3=color or C.panel,BorderSizePixel=0,AutoButtonColor=true,ZIndex=z or 3})
    rounded(o,6);o.Activated:Connect(callback);return o
end
local function scroll(parent,pos,size,dir,z)
    return make("ScrollingFrame",parent,{Position=pos,Size=size,CanvasSize=UDim2.fromOffset(0,0),BackgroundTransparency=1,BorderSizePixel=0,ScrollBarThickness=4,ScrollingDirection=dir or Enum.ScrollingDirection.Y,ZIndex=z or 2})
end
local root=rect(widget,UDim2.fromOffset(0,0),UDim2.fromScale(1,1),C.bg)
local header=rect(root,UDim2.fromOffset(0,0),UDim2.new(1,0,0,36),C.bg)
local title=label(header,"Block Studio",UDim2.fromOffset(8,0),UDim2.new(1,-190,1,0),17)
title.Font=Enum.Font.SourceSansSemibold
local status=label(root,"Escolha uma categoria para montar o script.",UDim2.new(0,8,1,-22),UDim2.new(1,-16,0,22),12)
status.TextColor3=C.muted
local function notice(s) status.Text=tostring(s) end
local body=rect(root,UDim2.fromOffset(4,38),UDim2.new(1,-8,1,-62),C.bg)
local page="Montagem"
local paletteOpen=false
local category="Controle"
local zoom=1
local render
local modal
local closeModal
local drag
local ghost
local rows={}
local canvas
local scrollPos=Vector2.new(0,0)
local suppressUntil=0
local function updateTitle() title.Text="Block Studio"..(dirty and " *" or "") end
local function safeRender() if render then render() end end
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
    scrollPos=Vector2.new(0,0)
    doc=fresh();selected=nil;loaded=nil;original=nil;dirty=false;undo={};redo={};page="Montagem";paletteOpen=false;render();notice("Novo projeto de blocos.")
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
    scrollPos=Vector2.new(0,0);doc=v;loaded=s;original=s.Source;selected=nil;dirty=false;undo={};redo={};page="Montagem";paletteOpen=false;render();notice("Blocos carregados: "..s.Name)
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
local function add(d, dropIndex, inside)
    if #doc.blocks>=LIMIT then notice("Limite de 120 blocos.");return end
    if d.player and doc.event~="join" then notice("Escolha evento de entrada de jogador.");return end
    if d.click and doc.event~="click" then notice("Escolha evento de clique.");return end
    checkpoint()
    local b={id=d.id,depth=0,args={}}
    for _,f in ipairs(d.fields) do table.insert(b.args,f[2]) end
    local at=#doc.blocks+1
    local anchor=dropIndex or selected
    if anchor and doc.blocks[anchor] then
        local s=doc.blocks[anchor]
        if byId[s.id].nest and s.depth<5 and inside~=false then b.depth=s.depth+1;at=anchor+1
        else b.depth=s.depth;at=finish(anchor)+1 end
    end
    table.insert(doc.blocks,at,b);selected=at;page="Montagem";paletteOpen=false;render();notice("Bloco adicionado.")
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

-- A persistent, in-plugin keyboard. Only buttons and labels are used.
-- Input is committed explicitly, never by FocusLost or a native keyboard event.
closeModal=function()
    if modal then modal:Destroy();modal=nil end
end
local function editValue(caption,value,limit,onApply,mode)
    closeModal()
    local buffer=value
    local upper=false
    local layout=mode=="number" and "numbers" or "letters"
    modal=rect(root,UDim2.fromOffset(0,0),UDim2.fromScale(1,1),C.bg,30)
    modal.Active=true
    local top=label(modal,caption,UDim2.fromOffset(8,0),UDim2.new(1,-16,0,24),16,31)
    local preview=label(modal,"",UDim2.fromOffset(8,25),UDim2.new(1,-16,0,30),17,32)
    preview.BackgroundColor3=C.panel;preview.BackgroundTransparency=0;rounded(preview)
    local function refresh() preview.Text=buffer.." |" end
    local keys=rect(modal,UDim2.fromOffset(5,58),UDim2.new(1,-10,1,-98),C.bg,31)
    local function append(c)
        if #buffer+#c<=limit then buffer..=c;refresh() end
    end
    local redraw
    redraw=function()
        keys:ClearAllChildren()
        local grid
        if layout=="numbers" then
            grid={{"1","2","3","4","5"},{"6","7","8","9","0"},{"-","+","." ,"e","<-"},{"ABC","Limpar","Espaco"}}
        elseif layout=="symbols" then
            grid={{"!","?","@", "#","$","%","&","*","(",")"},{"_","-","=","+","/",":",";",",",".","'"},{"a","e","i","o","u","ç","á","é","ã","<-"},{"ABC","123","Limpar","Espaco"}}
        else
            grid={{"q","w","e","r","t","y","u","i","o","p"},{"a","s","d","f","g","h","j","k","l"},{"^","z","x","c","v","b","n","m","<-"},{"123","!?#","Limpar","Espaco"}}
        end
        for j,line in ipairs(grid) do
            for i,k in ipairs(line) do
                local special=k=="^" or k=="<-" or k=="ABC" or k=="123" or k=="!?#" or k=="Limpar" or k=="Espaco"
                local shown=(upper and not special) and string.upper(k) or k
                button(keys,shown,UDim2.new((i-1)/#line,2,(j-1)/#grid,2),UDim2.new(1/#line,-4,1/#grid,-4),special and C.line or C.panel,function()
                    if k=="<-" then local p=utf8.offset(buffer,-1);if p then buffer=string.sub(buffer,1,p-1) end;refresh()
                    elseif k=="Limpar" then buffer="";refresh()
                    elseif k=="Espaco" then append(" ")
                    elseif k=="^" then upper=not upper;redraw()
                    elseif k=="ABC" then layout="letters";redraw()
                    elseif k=="123" then layout="numbers";redraw()
                    elseif k=="!?#" then layout="symbols";redraw()
                    else append(shown) end
                end,33,14)
            end
        end
    end
    button(modal,"Cancelar",UDim2.new(0,5,1,-36),UDim2.new(.5,-8,0,32),C.panel,closeModal,34)
    button(modal,"Aplicar",UDim2.new(.5,3,1,-36),UDim2.new(.5,-8,0,32),C.green,function()
        local ok,err=pcall(onApply,buffer)
        if not ok then notice(err);top.Text=tostring(err);return end
        closeModal();render()
    end,34)
    refresh();redraw()
end
local function editName()
    editValue("Nome do script",doc.name,80,function(t)
        assert(#t>0,"Nome nao pode ficar vazio")
        if t~=doc.name then checkpoint();doc.name=t end
    end)
end
local function editArg(b,k,d)
    local mode=tonumber(d.fields[k][2]) and "number" or nil
    editValue(d.fields[k][1],b.args[k],240,function(t)
        if t~=b.args[k] then checkpoint();b.args[k]=t end
    end,mode)
end
local function chooseEvent(id)
    if doc.event~=id then checkpoint();doc.event=id end
    paletteOpen=false;page="Montagem";render()
end
local function darken(c) return Color3.new(c.R*.70,c.G*.70,c.B*.70) end
local function pointIn(o,x,y)
    local p,s=o.AbsolutePosition,o.AbsoluteSize
    return x>=p.X and y>=p.Y and x<=p.X+s.X and y<=p.Y+s.Y
end
local function cancelDrag()
    drag=nil
    if ghost then ghost:Destroy();ghost=nil end
    if canvas and canvas.Parent then canvas.ScrollingEnabled=true end
end
local function handleMove(io)
    if not drag then return end
    local t=io.UserInputType
    if t~=Enum.UserInputType.MouseMovement and t~=Enum.UserInputType.Touch then return end
    if t==Enum.UserInputType.Touch and drag.input~=io then return end
    local x,y=io.Position.X,io.Position.Y
    if not drag.moving and math.abs(x-drag.x)+math.abs(y-drag.y)<10 then return end
    drag.moving=true
    if canvas then canvas.ScrollingEnabled=false end
    if not ghost then
        ghost=label(root,drag.label,UDim2.fromOffset(0,0),UDim2.fromOffset(155,30),13,25)
        ghost.BackgroundColor3=drag.color;ghost.BackgroundTransparency=.12;rounded(ghost)
    end
    local p=root.AbsolutePosition
    ghost.Position=UDim2.fromOffset(x-p.X+8,y-p.Y-35)
end
local function releaseDrag(io)
    if not drag then return end
    local t=io.UserInputType
    if t~=Enum.UserInputType.Touch and t~=Enum.UserInputType.MouseButton1 then return end
    if t==Enum.UserInputType.Touch and io~=drag.input then return end
    local d=drag
    local x,y=io.Position.X,io.Position.Y
    local moved=d.moving or math.abs(x-d.x)+math.abs(y-d.y)>=12
    local target=nil
    if moved and canvas and pointIn(canvas,x,y) then
        for i,r in pairs(rows) do if pointIn(r,x,y) then target=i;break end end
    end
    local overCanvas=canvas and pointIn(canvas,x,y)
    cancelDrag()
    if not moved then return end
    suppressUntil=os.clock()+.25
    if not overCanvas then return end
    if d.def then add(d.def,target,false)
    elseif d.index and target then relocate(d.index,target);render() end
end
local function bindDrag(o,def,index,txt,color)
    o.InputBegan:Connect(function(io)
        local t=io.UserInputType
        if t~=Enum.UserInputType.MouseButton1 and t~=Enum.UserInputType.Touch then return end
        cancelDrag()
        drag={input=io,def=def,index=index,x=io.Position.X,y=io.Position.Y,label=txt,color=color}
    end)
    o.InputChanged:Connect(handleMove)
    o.InputEnded:Connect(releaseDrag)
end
local function tapAllowed() return os.clock()>=suppressUntil and not (drag and drag.moving) end
local function topButton(text,x,width,fn,color)
    return button(header,text,UDim2.new(1,x,0,4),UDim2.fromOffset(width,28),color or C.panel,fn,3,13)
end
topButton("Novo",-185,42,reset)
topButton("Abrir",-140,43,function() protect(loadSelected) end)
topButton("Salvar",-94,47,function() protect(save);updateTitle() end,C.green)
topButton("Luau",-44,41,function() page=page=="Luau" and "Montagem" or "Luau";paletteOpen=false;render() end,C.accent)
local catList={"Eventos","Controle","Dados","Objetos","Jogador","Interface","Audio"}
local catNames={Eventos="Eventos",Controle="Controle",Dados="Variaveis",Objetos="Objetos",Jogador="Jogadores",Interface="Interface",Audio="Audio"}
local function scaled(v) return math.floor(v*zoom+.5) end
local function blockShape(parent,x,y,w,h,color,event,z)
    z=z or 3
    local f=rect(parent,UDim2.fromOffset(x,y),UDim2.fromOffset(w,h),color,z)
    rounded(f,event and 10 or 5)
    local shadow=rect(f,UDim2.new(0,0,1,-3),UDim2.new(1,0,0,3),darken(color),z+1);rounded(shadow,2)
    if not event then
        local notch=rect(f,UDim2.fromOffset(scaled(19),0),UDim2.fromOffset(scaled(17),scaled(5)),C.canvas,z+2);rounded(notch,2)
    end
    local tab=rect(f,UDim2.new(0,scaled(19),1,-2),UDim2.fromOffset(scaled(17),scaled(7)),color,z+1);rounded(tab,2)
    return f
end
local function openPalette(cat)
    if paletteOpen and category==cat then paletteOpen=false else category=cat;paletteOpen=true end
    page="Montagem";render()
end
local function renderPalette(sideWidth)
    if not paletteOpen then return end
    local width=math.min(198,math.max(126,body.AbsoluteSize.X-sideWidth-25))
    local p=rect(body,UDim2.fromOffset(sideWidth+4,0),UDim2.new(0,width,1,-35),C.panel,12);rounded(p,8);p.Active=true
    label(p,catNames[category],UDim2.fromOffset(8,2),UDim2.new(1,-37,0,26),16,13)
    button(p,"x",UDim2.new(1,-30,0,3),UDim2.fromOffset(26,25),C.line,function() paletteOpen=false;render() end,14)
    local s=scroll(p,UDim2.fromOffset(4,32),UDim2.new(1,-8,1,-38),Enum.ScrollingDirection.Y,13)
    local y=4
    if category=="Eventos" then
        for _,e in ipairs(events) do
            button(s,e.label,UDim2.fromOffset(1,y),UDim2.new(1,-7,0,38),colors.Eventos,function() chooseEvent(e.id) end,14,12);y+=43
        end
    else
        for _,d in ipairs(defs) do
            if d.cat==category then
                local b=button(s,"+ "..d.label,UDim2.fromOffset(1,y),UDim2.new(1,-7,0,38),colors[d.cat],function() if tapAllowed() then add(d) end end,14,12)
                bindDrag(b,d,nil,d.label,colors[d.cat]);y+=43
            end
        end
    end
    s.CanvasSize=UDim2.fromOffset(0,y+4)
end
render=function()
    if canvas and canvas.Parent then scrollPos=canvas.CanvasPosition end
    cancelDrag();canvas=nil;rows={}
    body:ClearAllChildren();updateTitle()
    local bw=body.AbsoluteSize.X
    local sideWidth=bw<380 and 84 or 108
    if page=="Luau" then
        local ok,src=pcall(generate,doc);src=tostring(src)
        label(body,ok and "Codigo Luau gerado" or "Corrija o bloco indicado",UDim2.fromOffset(6,0),UDim2.new(1,-12,0,24),15)
        local sc=scroll(body,UDim2.fromOffset(4,27),UDim2.new(1,-8,1,-27),Enum.ScrollingDirection.XY)
        local lines,maxChars=0,0
        for line in (src.."\n"):gmatch("(.-)\n") do lines+=1;maxChars=math.max(maxChars,#line) end
        local w=math.max(bw-25,maxChars*8+24)
        local h=math.max(50,lines*19+18)
        local text=label(sc,src,UDim2.fromOffset(7,5),UDim2.fromOffset(w,h),14)
        text.Font=Enum.Font.Code;text.TextYAlignment=Enum.TextYAlignment.Top;text.TextTruncate=Enum.TextTruncate.None
        if not ok then text.TextColor3=Color3.fromRGB(255,145,145) end
        sc.CanvasSize=UDim2.fromOffset(w+12,h+10)
        return
    end
    local side=rect(body,UDim2.fromOffset(0,0),UDim2.new(0,sideWidth,1,0),C.bg)
    local cats=scroll(side,UDim2.fromOffset(0,0),UDim2.fromScale(1,1))
    for i,cat in ipairs(catList) do
        local b=button(cats,"",UDim2.fromOffset(1,(i-1)*34),UDim2.new(1,-6,0,30),paletteOpen and category==cat and C.accent or C.panel,function() openPalette(cat) end)
        local dot=rect(b,UDim2.fromOffset(6,11),UDim2.fromOffset(8,8),colors[cat],4);rounded(dot,4)
        label(b,catNames[cat],UDim2.fromOffset(19,0),UDim2.new(1,-21,1,0),12,4)
    end
    cats.CanvasSize=UDim2.fromOffset(0,#catList*34+3)
    local area=rect(body,UDim2.fromOffset(sideWidth+4,0),UDim2.new(1,-sideWidth-4,1,0),C.canvas);rounded(area,7)
    local name=button(area,doc.name.."  [editar]",UDim2.fromOffset(5,3),UDim2.new(1,-10,0,25),C.panel,editName,4,12)
    local actions=rect(area,UDim2.new(0,0,1,-34),UDim2.new(1,0,0,34),C.panel,8)
    local items={
        {"Undo",function() historyMove(undo,redo) end},
        {"Redo",function() historyMove(redo,undo) end},
        {"↑",function() if selected then local p=previous(selected);if p then relocate(selected,p);render() end end end},
        {"↓",function() if selected then local n=finish(selected)+1;if doc.blocks[n] then relocate(selected,n);render() end end end},
        {">",function() editDepth(1) end},
        {"<",function() editDepth(-1) end},
        {"X",removeSelected}
    }
    for i,it in ipairs(items) do
        button(actions,it[1],UDim2.new((i-1)/#items,2,0,3),UDim2.new(1/#items,-4,0,28),i==7 and C.red or C.line,it[2],9,12)
    end
    canvas=scroll(area,UDim2.fromOffset(0,32),UDim2.new(1,0,1,-68),Enum.ScrollingDirection.XY,2)
    local width=scaled(math.max(184,math.min(262,bw-sideWidth-18)))
    local indent=scaled(18)
    local h=scaled(36)
    local y=8
    local endHeight=scaled(14)
    local open={}
    local function closeTo(depth)
        while #open>depth do
            local g=table.remove(open)
            local spine=rect(canvas,UDim2.fromOffset(g.x,g.y),UDim2.fromOffset(scaled(10),y-g.y+endHeight),g.color,3);rounded(spine,3)
            local endcap=blockShape(canvas,g.x,y,width,endHeight,g.color,false,3)
            y+=endHeight+scaled(3)
        end
    end
    -- Lightweight dot pattern, fixed count, no per-frame work.
    local gridW=math.max(width+indent*5+25,math.max(1,bw-sideWidth))
    local gridH=math.min(420,math.max(150,body.AbsoluteSize.Y))
    for gx=12,math.min(gridW,450),24 do
        for gy=12,gridH,24 do rect(canvas,UDim2.fromOffset(gx,gy),UDim2.fromOffset(2,2),C.line,2) end
    end
    local ev=events[indexOfEvent(doc.event)]
    local hat=blockShape(canvas,8,y,width,scaled(38),colors.Eventos,true)
    local eventBtn=button(hat,ev.label,UDim2.fromOffset(7,3),UDim2.new(1,-14,1,-6),colors.Eventos,function() openPalette("Eventos") end,6,scaled(14))
    eventBtn.TextXAlignment=Enum.TextXAlignment.Left
    y+=scaled(38)
    for i,b in ipairs(doc.blocks) do
        closeTo(b.depth)
        local d=byId[b.id]
        local x=8+b.depth*indent
        local fieldRows=math.ceil(#d.fields/2)
        local bh=h+fieldRows*scaled(29)
        local f=blockShape(canvas,x,y,width,bh,colors[d.cat],false);rows[i]=f
        if selected==i then make("UIStroke",f,{Color=Color3.fromRGB(255,230,150),Thickness=2}) end
        local grip=button(f,"::",UDim2.fromOffset(3,scaled(7)),UDim2.fromOffset(scaled(26),scaled(25)),darken(colors[d.cat]),function()
            if tapAllowed() then selected=i;render() end
        end,6,scaled(14))
        bindDrag(grip,nil,i,d.label,colors[d.cat])
        local head=button(f,d.label,UDim2.fromOffset(scaled(33),scaled(6)),UDim2.new(1,-scaled(39),0,scaled(26)),colors[d.cat],function() if tapAllowed() then selected=i;render() end end,6,scaled(14))
        head.TextXAlignment=Enum.TextXAlignment.Left
        bindDrag(head,nil,i,d.label,colors[d.cat])
        for k,field in ipairs(d.fields) do
            local col=(k-1)%2
            local row=math.floor((k-1)/2)
            local s=field[1]..": "..b.args[k]
            local pill=button(f,s,UDim2.new(col*.5,scaled(6),0,h+row*scaled(29)),UDim2.new(.5,-scaled(12),0,scaled(25)),darken(colors[d.cat]),function() selected=i;editArg(b,k,d) end,6,scaled(12))
            pill.TextTruncate=Enum.TextTruncate.AtEnd
            local corner=pill:FindFirstChildOfClass("UICorner");if corner then corner.CornerRadius=UDim.new(0,scaled(12)) end
        end
        y+=bh
        if d.nest then table.insert(open,{x=x,y=y-2,color=colors[d.cat]}) end
    end
    closeTo(0)
    if #doc.blocks==0 then
        local hint=label(canvas,"Escolha uma categoria e toque num bloco.",UDim2.fromOffset(12,y+13),UDim2.fromOffset(width,42),13)
        hint.TextWrapped=true;hint.TextColor3=C.muted;y+=56
    end
    local maxDepth=0;for _,b in ipairs(doc.blocks) do maxDepth=math.max(maxDepth,b.depth) end
    local contentW=width+indent*maxDepth+30
    canvas.CanvasSize=UDim2.fromOffset(contentW,y+35)
    canvas.CanvasPosition=Vector2.new(math.min(scrollPos.X,math.max(0,contentW-canvas.AbsoluteSize.X)),math.min(scrollPos.Y,math.max(0,y+35-canvas.AbsoluteSize.Y)))
    button(area,"+",UDim2.new(1,-37,1,-105),UDim2.fromOffset(31,30),C.panel,function() zoom=math.min(1.4,zoom+.1);render() end,10,19)
    button(area,"-",UDim2.new(1,-37,1,-71),UDim2.fromOffset(31,30),C.panel,function() zoom=math.max(.65,zoom-.1);render() end,10,19)
    renderPalette(sideWidth)
end
local connections={}
table.insert(connections,UIS.InputChanged:Connect(handleMove))
table.insert(connections,UIS.InputEnded:Connect(releaseDrag))
-- Resizing never destroys the input modal. Reflow only when the main panel changes size.
local lastWidth=0
table.insert(connections,body:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
    local w=body.AbsoluteSize.X
    if math.abs(w-lastWidth)>15 and not modal then lastWidth=w;render() end
end))
toggle.Click:Connect(function() widget.Enabled=not widget.Enabled;toggle:SetActive(widget.Enabled) end)
widget:GetPropertyChangedSignal("Enabled"):Connect(function()
    toggle:SetActive(widget.Enabled)
    if not widget.Enabled then closeModal();cancelDrag() else render() end
end)
plugin.Unloading:Connect(function()
    for _,c in ipairs(connections) do c:Disconnect() end
    closeModal();cancelDrag();root:Destroy()
end)
-- Generator smoke test without creating or running any scripts.
local ok,err=pcall(function()
    local v=fresh()
    v.blocks={{id="repeat",depth=0,args={"2"}},{id="print",depth=1,args={"test"}},{id="wait",depth=0,args={"1"}}}
    local s=generate(v)
    assert(string.find(s,"for _ = 1, 2 do",1,true))
    assert(string.find(s,'print("test")',1,true))
    assert(string.find(s,"task.wait(1)",1,true))
end)
render()
if not ok then notice("Teste do gerador: "..tostring(err)) end
