"""Modal tilemap, animation and collision-mask tools using the shared model."""
from copy import deepcopy
from dataclasses import replace
import tkinter as tk
from tkinter import ttk, simpledialog, messagebox

from PIL import Image, ImageTk
from game_data import (KINDS, Animation, new_map, map_set, cell_index, stamp_meta,
                       render_map, asset_kind, frame_image, make_mask, render_mask)


class GameEditor(tk.Toplevel):
    def __init__(self, parent):
        super().__init__(parent)
        self.parent = parent
        self.project = replace(parent.project, tilemaps=deepcopy(parent.project.tilemaps),
                               animations=deepcopy(parent.project.animations), masks=deepcopy(parent.project.masks))
        self.title("P65 · Herní data")
        self.geometry("1040x740")
        self.minsize(760, 500)
        self.transient(parent)
        self.grab_set()
        tabs = ttk.Notebook(self)
        tabs.pack(fill="both", expand=True, padx=8, pady=8)
        self.map_panel = MapPanel(tabs, self)
        self.anim_panel = AnimationPanel(tabs, self)
        self.mask_panel = MaskPanel(tabs, self)
        for label, panel in (("Tilemapy",self.map_panel),("Animace",self.anim_panel),("Kolizní masky",self.mask_panel)):
            tabs.add(panel, text=label)
        bar = ttk.Frame(self,padding=8)
        bar.pack(fill="x")
        ttk.Label(bar, text="Změny se přenesou do projektu po kliknutí na Použít.").pack(side="left")
        ttk.Button(bar,text="Použít",command=self.apply).pack(side="right")
        ttk.Button(bar,text="Zrušit",command=self.destroy).pack(side="right",padx=4)

    def apply(self):
        try:
            self.project.validate()
        except ValueError as exc:
            messagebox.showerror("Herní data", str(exc), parent=self)
            return
        self.parent.project = self.project
        self.parent.refresh()
        self.parent.status.set("Herní data aktualizována. Uložte projekt.")
        self.destroy()


class ObjectPanel(ttk.Frame):
    def __init__(self, parent, owner, collection):
        super().__init__(parent,padding=8)
        self.owner = owner
        self.project = owner.project
        self.items = getattr(self.project, collection)
        side = ttk.Frame(self)
        side.pack(side="left",fill="y",padx=(0,8))
        self.listbox = tk.Listbox(side,width=22,exportselection=False)
        self.listbox.pack(fill="both",expand=True)
        self.listbox.bind("<<ListboxSelect>>",lambda _: self.refresh())
        for label, command in (("Nový…",self.create),("Přejmenovat…",self.rename),("Odstranit",self.remove)):
            ttk.Button(side,text=label,command=command).pack(fill="x",pady=2)
        self.body = ttk.Frame(self)
        self.body.pack(side="left",fill="both",expand=True)

    def selected(self):
        index = self.listbox.curselection()
        return self.items[index[0]] if index and index[0] < len(self.items) else None

    def rebuild(self, index=0):
        self.listbox.delete(0,"end")
        for item in self.items:
            self.listbox.insert("end",item.name)
        if self.items:
            self.listbox.selection_set(min(index,len(self.items)-1))
        self.refresh()

    def add(self,item):
        self.items.append(item)
        try:
            self.project.validate()
        except ValueError as exc:
            self.items.pop()
            messagebox.showerror("Nový objekt",str(exc),parent=self)
            return
        self.rebuild(len(self.items)-1)

    def rename(self):
        item = self.selected()
        if item is None:
            return
        name = simpledialog.askstring("Název","Identifikátor ca65:",initialvalue=item.name,parent=self)
        if name is None:
            return
        old,item.name = item.name,name
        try:
            self.project.validate()
        except ValueError as exc:
            item.name = old
            messagebox.showerror("Název",str(exc),parent=self)
        self.rebuild(self.items.index(item))

    def remove(self):
        item = self.selected()
        if item is not None and messagebox.askyesno("Odstranit",f"Odstranit {item.name}?",parent=self):
            index = self.items.index(item)
            self.items.remove(item)
            self.rebuild(index)

    def name_prompt(self):
        return simpledialog.askstring("Nový objekt","Identifikátor ca65:",parent=self)


class MapPanel(ObjectPanel):
    def __init__(self,parent,owner):
        self.zoom = 2
        super().__init__(parent,owner,"tilemaps")
        self.brush = tk.StringVar(value="-")
        self.palette = tk.StringVar(value="Výchozí")
        self.collision_mode = tk.BooleanVar()
        self.flags = tk.IntVar(value=1)
        self.stamp = tk.BooleanVar()
        tiles = [a.name for a in self.project.assets if asset_kind(self.project,a) == "tile"]
        metas = [m.name for m in self.project.metas if m.kind == "tile"]
        controls = ttk.Frame(self.body)
        controls.pack(fill="x")
        ttk.Label(controls,text="Dlaždice").pack(side="left")
        self.brush_picker = ttk.Combobox(controls,textvariable=self.brush,values=["-"]+tiles,state="readonly",width=18)
        self.brush_picker.pack(side="left",padx=3)
        ttk.Checkbutton(controls,text="Metatil",variable=self.stamp,command=lambda:self.set_brush(tiles,metas)).pack(side="left")
        ttk.Label(controls,text="Paleta").pack(side="left",padx=(6,0))
        ttk.Combobox(controls,textvariable=self.palette,values=["Výchozí"]+list(range(16)),state="readonly",width=8).pack(side="left")
        ttk.Button(controls,text="Vyplnit",command=self.fill).pack(side="left",padx=4)
        line=ttk.Frame(self.body); line.pack(fill="x",pady=4)
        ttk.Checkbutton(line,text="Kreslit kolize / zobrazit",variable=self.collision_mode,command=self.refresh).pack(side="left")
        ttk.Label(line,text="Flags 0–255").pack(side="left",padx=4)
        ttk.Spinbox(line,from_=0,to=255,textvariable=self.flags,width=5).pack(side="left")
        ttk.Button(line,text="Zvětšit",command=lambda:self.change_zoom(1)).pack(side="right")
        ttk.Button(line,text="Zmenšit",command=lambda:self.change_zoom(-1)).pack(side="right")
        frame=ttk.Frame(self.body);frame.pack(fill="both",expand=True)
        self.canvas=tk.Canvas(frame,background="#252b33",highlightthickness=0)
        sx=ttk.Scrollbar(frame,orient="horizontal",command=self.canvas.xview)
        sy=ttk.Scrollbar(frame,orient="vertical",command=self.canvas.yview)
        self.canvas.configure(xscrollcommand=sx.set,yscrollcommand=sy.set)
        self.canvas.grid(row=0,column=0,sticky="nsew");sy.grid(row=0,column=1,sticky="ns");sx.grid(row=1,column=0,sticky="ew")
        frame.rowconfigure(0,weight=1);frame.columnconfigure(0,weight=1)
        self.canvas.bind("<Button-1>",lambda e:self.paint(e,False))
        self.canvas.bind("<B1-Motion>",lambda e:self.paint(e,False))
        self.canvas.bind("<Button-3>",lambda e:self.paint(e,True))
        self.canvas.bind("<B3-Motion>",lambda e:self.paint(e,True))
        self.status=ttk.Label(self.body,text="");self.status.pack(anchor="w")
        self.photo=None
        self.rebuild()

    def set_brush(self,tiles,metas):
        self.brush_picker.configure(values=metas if self.stamp.get() else ["-"]+tiles)
        self.brush.set(metas[0] if self.stamp.get() and metas else "-")

    def create(self):
        name=self.name_prompt()
        if name is None:return
        w=simpledialog.askinteger("Map","Šířka (1–64)",initialvalue=32,minvalue=1,maxvalue=64,parent=self)
        if w is None:return
        h=simpledialog.askinteger("Map","Výška (1–64)",initialvalue=24,minvalue=1,maxvalue=64,parent=self)
        if h is not None:self.add(new_map(name,w,h))

    def change_zoom(self,delta):
        self.zoom=max(1,min(4,self.zoom+delta));self.refresh()

    def refresh(self):
        self.canvas.delete("all")
        m=self.selected()
        if m is None:
            self.status.config(text="Vytvořte mapu.");return
        image=render_map(self.project,m,self.collision_mode.get())
        size=8*self.zoom
        self.photo=ImageTk.PhotoImage(image.resize((m.width*size,m.height*size),Image.Resampling.NEAREST))
        self.canvas.create_image(0,0,image=self.photo,anchor="nw")
        for x in range(m.width+1):
            self.canvas.create_line(x*size,0,x*size,m.height*size,fill="#59616b")
        for y in range(m.height+1):
            self.canvas.create_line(0,y*size,m.width*size,y*size,fill="#59616b")
        self.canvas.configure(scrollregion=(0,0,m.width*size,m.height*size))
        self.status.config(text=f"{m.name} · {m.width}×{m.height} · levé tlačítko kreslí, pravé maže")

    def brush_value(self):
        name=None if self.brush.get()=="-" else self.brush.get()
        return name, None if name is None or self.palette.get()=="Výchozí" else int(self.palette.get())

    def paint(self,event,erase):
        m=self.selected()
        if m is None:return
        x=int(self.canvas.canvasx(event.x))//(8*self.zoom);y=int(self.canvas.canvasy(event.y))//(8*self.zoom)
        if not (0<=x<m.width and 0<=y<m.height):return
        try:
            if self.collision_mode.get():
                flags=0 if erase else self.flags.get()
                if not 0<=flags<=255:raise ValueError("Flags 0–255")
                m.collision[cell_index(m,x,y)]=flags
            elif self.stamp.get() and not erase:
                meta=next((v for v in self.project.metas if v.name==self.brush.get()),None)
                if meta is None:return
                if x+meta.width>m.width or y+meta.height>m.height:return
                stamp_meta(self.project,m,meta,x,y)
            else:
                name,palette=(None,None) if erase else self.brush_value()
                map_set(m,x,y,name,palette)
        except (ValueError,tk.TclError):
            return
        self.refresh()

    def fill(self):
        m=self.selected()
        if m is None or self.stamp.get():return
        try:
            if self.collision_mode.get():
                flags=self.flags.get()
                if not 0<=flags<=255:raise ValueError("Flags 0–255")
                m.collision=[flags]*len(m.cells)
            else:
                name,palette=self.brush_value()
                m.cells=[name]*len(m.cells);m.palettes=[palette]*len(m.cells)
        except (ValueError,tk.TclError) as exc:
            messagebox.showerror("Vyplnit",str(exc),parent=self);return
        self.refresh()


class AnimationPanel(ObjectPanel):
    def __init__(self,parent,owner):
        super().__init__(parent,owner,"animations")
        self.frame=tk.StringVar()
        self.ticks=tk.IntVar(value=6)
        self.loop=tk.BooleanVar(value=True)
        self.timer=None
        self.play_index=0
        self.photo=None
        bar=ttk.Frame(self.body);bar.pack(fill="x")
        self.selector=ttk.Combobox(bar,textvariable=self.frame,state="readonly",width=22)
        self.selector.pack(side="left")
        ttk.Label(bar,text="Ticků").pack(side="left",padx=4)
        ttk.Spinbox(bar,from_=1,to=65535,textvariable=self.ticks,width=7).pack(side="left")
        for label,command in (("Přidat",lambda:self.change_frame(False)),("Nahradit",lambda:self.change_frame(True)),("Odebrat",self.drop)):
            ttk.Button(bar,text=label,command=command).pack(side="left",padx=2)
        tools=ttk.Frame(self.body);tools.pack(fill="x",pady=5)
        ttk.Checkbutton(tools,text="Opakovat",variable=self.loop,command=self.set_loop).pack(side="left")
        ttk.Button(tools,text="Přehrát (60 tick/s)",command=self.play).pack(side="left",padx=5)
        ttk.Button(tools,text="Stop",command=self.stop).pack(side="left")
        self.frames=tk.Listbox(self.body,height=8,exportselection=False);self.frames.pack(fill="x")
        self.frames.bind("<<ListboxSelect>>",lambda _:self.select_frame())
        self.preview=ttk.Label(self.body,anchor="center");self.preview.pack(fill="both",expand=True)
        self.bind("<Destroy>",lambda e:self.stop() if e.widget is self else None)
        self.rebuild()

    def choices(self,kind):
        if kind.startswith("meta"):return [m.name for m in self.project.metas if "meta"+m.kind==kind]
        return [a.name for a in self.project.assets if asset_kind(self.project,a)==kind]

    def create(self):
        name=self.name_prompt()
        if name is None:return
        kind=simpledialog.askstring("Typ","tile / sprite / metatile / metasprite",initialvalue="sprite",parent=self)
        if kind is None:return
        if kind not in KINDS or not self.choices(kind):
            messagebox.showerror("Animace","Vybraný typ nemá žádné assety.",parent=self);return
        self.add(Animation(name,kind,True,[[self.choices(kind)[0],6]]))

    def refresh(self,index=0):
        self.stop()
        anim=self.selected();self.frames.delete(0,"end")
        if anim is None:
            self.selector.configure(values=[]);self.preview.configure(image="",text="Vytvořte animaci.");return
        names=self.choices(anim.kind);self.selector.configure(values=names)
        self.loop.set(anim.loop)
        for name,ticks in anim.frames:self.frames.insert("end",f"{name} · {ticks} ticků")
        self.frames.selection_set(min(index,len(anim.frames)-1));self.select_frame()

    def select_frame(self):
        anim=self.selected();selected=self.frames.curselection()
        if anim is None or not selected:return
        i=selected[0]
        self.frame.set(anim.frames[i][0]);self.ticks.set(anim.frames[i][1]);self.show_frame(anim,i)

    def show_frame(self,anim,i):
        image=frame_image(self.project,anim,i)
        scale=max(1,min(8,320//max(image.size)))
        if max(image.size)>320:
            image.thumbnail((320,320),Image.Resampling.NEAREST)
        else:
            image=image.resize((image.width*scale,image.height*scale),Image.Resampling.NEAREST)
        self.photo=ImageTk.PhotoImage(image)
        self.preview.configure(image=self.photo,text="")

    def change_frame(self,replace_frame):
        anim=self.selected()
        if anim is None:return
        try:
            ticks=self.ticks.get()
            if not 1<=ticks<=65535 or self.frame.get() not in self.choices(anim.kind):raise ValueError("Neplatný snímek.")
            selected=self.frames.curselection()
            index=selected[0] if replace_frame and selected else len(anim.frames)
            if index==len(anim.frames):
                if len(anim.frames)>=255:raise ValueError("Max. 255 snímků")
                anim.frames.append([self.frame.get(),ticks])
            else:anim.frames[index]=[self.frame.get(),ticks]
            self.refresh(index)
        except (ValueError,tk.TclError) as exc:messagebox.showerror("Animace",str(exc),parent=self)

    def drop(self):
        anim=self.selected();selected=self.frames.curselection()
        if anim and selected and len(anim.frames)>1:
            anim.frames.pop(selected[0]);self.refresh(selected[0])

    def set_loop(self):
        anim=self.selected()
        if anim:anim.loop=self.loop.get()

    def stop(self):
        if self.timer is not None:
            self.after_cancel(self.timer);self.timer=None

    def play(self):
        self.stop();self.play_index=0;self.next_frame()

    def next_frame(self):
        anim=self.selected()
        if anim is None:return
        i=self.play_index
        self.show_frame(anim,i)
        delay=max(1,round(anim.frames[i][1]*1000/60))
        if i+1==len(anim.frames) and not anim.loop:self.timer=None;return
        self.play_index=(i+1)%len(anim.frames)
        self.timer=self.after(delay,self.next_frame)


class MaskPanel(ObjectPanel):
    SCALE=24
    def __init__(self,parent,owner):
        super().__init__(parent,owner,"masks")
        self.asset=tk.StringVar()
        bar=ttk.Frame(self.body);bar.pack(fill="x")
        ttk.Label(bar,text="Asset pro novou masku").pack(side="left")
        names=[a.name for a in self.project.assets]
        ttk.Combobox(bar,textvariable=self.asset,values=names,state="readonly",width=24).pack(side="left",padx=5)
        if names:self.asset.set(names[0])
        for mode,label in (("alpha","Podle alfa"),("full","Plná"),("empty","Prázdná")):
            ttk.Button(bar,text=label,command=lambda m=mode:self.reset(m)).pack(side="left",padx=2)
        self.canvas=tk.Canvas(self.body,background="#252b33",highlightthickness=0)
        self.canvas.pack(fill="both",expand=True,pady=4)
        for event,value in (("<Button-1>",1),("<B1-Motion>",1),("<Button-3>",0),("<B3-Motion>",0)):
            self.canvas.bind(event,lambda e,v=value:self.paint(e,v))
        self.info=ttk.Label(self.body);self.info.pack(anchor="w")
        self.photo=None;self.rebuild()

    def create(self):
        asset=next((a for a in self.project.assets if a.name==self.asset.get()),None)
        if asset is None:return
        name=self.name_prompt()
        if name is not None:self.add(make_mask(self.project,name,asset))

    def reset(self,mode):
        mask=self.selected()
        if mask is None:return
        asset=next(a for a in self.project.assets if a.name==mask.asset)
        mask.pixels=make_mask(self.project,mask.name,asset,mode).pixels;self.refresh()

    def refresh(self):
        self.canvas.delete("all");mask=self.selected()
        if mask is None:self.info.configure(text="Vyberte asset a vytvořte masku.");return
        image=render_mask(self.project,mask);size=image.width
        self.photo=ImageTk.PhotoImage(image.resize((size*self.SCALE,size*self.SCALE),Image.Resampling.NEAREST))
        self.canvas.create_image(0,0,anchor="nw",image=self.photo)
        for i in range(size+1):
            self.canvas.create_line(i*self.SCALE,0,i*self.SCALE,size*self.SCALE,fill="#59616b")
            self.canvas.create_line(0,i*self.SCALE,size*self.SCALE,i*self.SCALE,fill="#59616b")
        self.info.configure(text=f"{mask.asset} · {size}×{size} · červená = kolize · levé přidává, pravé maže")

    def paint(self,event,value):
        mask=self.selected()
        if mask is None:return
        size=int(len(mask.pixels)**0.5);x=event.x//self.SCALE;y=event.y//self.SCALE
        if 0<=x<size and 0<=y<size:
            mask.pixels[y*size+x]=value;self.refresh()
