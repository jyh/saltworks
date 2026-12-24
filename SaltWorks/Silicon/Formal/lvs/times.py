#!/usr/bin/env python3
"""When a host may change the pins of the shuttle's chip, and when it may read them: the time from pad to pad, by the delay files of our tile and of the chip.
And whether each signal inside the tile is at its flip-flop in time.

pads.py says which pad is which pin of our tile. This says when, for the nine corners (process, heat, supply, wires) that the flow of the chip asks.
HOW: a delay file (SDF) gives the shortest and the longest delay of each cell and wire. For each corner four things are put into one graph: the cell of the pad on the way in, the chip's frame
with its multiplexer, the tile, and the cell of the pad on the way out. One walk from the clock's pad gives when each output begins to change and when it stands; one walk from each input's pad
gives how long before the clock's edge it must stand, and how long after it must stay. Rising and falling edges are followed apart.
WHERE THE NUMBERS COME FROM: the frame's delays, wires and reports from the release that went to the foundry; the pads' tables and the cells' from the process's files. The tile's delays are in
tile-delays.sdf.xz: nine files of OpenSTA 2.7.0, written by the flow of github.com/jyh/tt-neural-dataflow-fabric (run 51460681513), which makes the submitted layout again.
CELLS: each cell in the tile's delay files is a cell of the submitted netlist, of the same kind; the cells without a delay are fillers, capacitors, taps, diodes and ties.
IN, OUT, EDGE: the walk through the frame against the report of the chip's own run: 1,000 ways in, in the slowest corner; the one way out that each corner's report has, and its edge at the port.
INSIDE: the tile by itself, from flip-flop to flip-flop: the least room before the next edge and after this one, over every flip-flop, beyond what it needs itself. The page's two figures.
RECORD: the least room after the edge, and, with the flow's 11 ns at the pins, the least before the next one, each less the flow's 0.25 ns for a clock that is not even, against the flow's record of the
submission, metrics.csv in the shuttle's repository.
PINS: the time in which a read is right holds if the inputs change from the clock's edge on and stand 11 ns after it: no input reaches uo_out sooner than the clock does. The table, and the time in which a read is right in all nine corners, are those of the page docs/from-lean-to-the-chip.md as it stands beside this script, to 0.1 ns.
CONTROLS: twelve faults, each must move a pin by more than 0.02 ns, and one of them must bring an input to uo_out before the clock; and seven for INSIDE and RECORD, each must turn one of the two red. One of the twelve and one of the seven are to be refused instead, by
the words in REFUSED; any other refusal is BAD, for then the fault was not looked at.

usage: times.py [NAME]      with NAME, one corner's table, pin by pin. PDK: the folder sky130A of open_pdks 8afc8346, with sky130_fd_sc_hd and sky130_fd_io. FILES: a folder that has the frame's
files, their path in the run with _ for /; without it they are fetched, by parts of the archive. All are held to their hashes.
exit 0: as it should be · 1: something came out otherwise · 2: it could not look
WHAT IT IS NOT: a second model of a delay (OpenSTA worked them all out); a look at the board, the host or the package; a proof that the tile's delay files are right: the job does not make them
again; a look at two parts of one chip that came out unlike: each corner is one for the whole chip. The pads are taken with 5 and 50 pF outside and an edge of 1 ns on the way in. No report has a shortest way to a port, so "begins to change" has no second reading."""
import bisect, collections, concurrent.futures, functools, io, lzma, math, os, pathlib, re, sys, tempfile, urllib.request, zipfile
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import cells
from cells import Blind
class Fault(Exception): pass
RUN = "RUN_2026-09-07_20-20-42/"; HERE = pathlib.Path(__file__).resolve().parent; TILES = "6b6c4fbd119eb09bf6bfffdf1f5ce5bf53c31fc6a08fff117887b34f5944bc44"
# for each corner of the frame: the sha256 of its delay file and of its report
CORNERS = {
    "max_ff_n40C_1v95": ("8aebbd5b68708810c9b14c3a0237e849fa662954990209c99a0de83b0cc762d4", "c7eb1d02aa28f56038684e05dfe8659a5f1cbec74697092ab956f620dfd28084"),
    "max_ss_100C_1v60": ("7a7d3c22c530e2369187d33d03ea8c5e4a7afeeecaca2d6926c6eccb7ecf1f45", "433bedbea36b048a0fcae5c86e1730995b63d2cf84b8a6006c03cfb850aa90ea"),
    "max_tt_025C_1v80": ("521862bd41035a8d815dfa024df95537b62147137d99f1208a209db7c6fe2a81", "dbcd5090c7377381577a268a76b04a3b203bad614a45c9f022b2f70fd4e19ea7"),
    "min_ff_n40C_1v95": ("2b0d4f2aa607cbd14a97cf5c3a4179e0381f6cfada0b28fd850497af931adc4a", "2c3a0b66a273dd1b57829396a8ed41fb826500694602cecaa653da66f3473c34"),
    "min_ss_100C_1v60": ("efaf8c5717b1742d85b8763505c0631f5288fef39f1bf63382fd46ef8adf58e8", "45212dad7aed4d2910aa08c9841daf515fd0ac23dfef8268da6e2ef87bb34175"),
    "min_tt_025C_1v80": ("8eb0d736d19118df6f1389e0f7af7d05c70f1ad2c7385a3769933e13ed471926", "c3b05971b014f278eea34a251fd8719ad778b487d7479a46929dc168e861f7cc"),
    "nom_ff_n40C_1v95": ("a2397aa328108e6a3140f0728142416a49319e8e8c7858b44850aebfb52ae831", "6ed7c2fc8c02fa6d0875400296be406f06c78956a86f05dcaa97ab121de294c5"),
    "nom_ss_100C_1v60": ("2a8aced8e3479dcef22db41fb11c23a132d3c43195259f652cb1cf49dd71a908", "bf58934753bfb2f717ac05ee3e64751731612f3084d5a42c7b02eb45ebff08bf"),
    "nom_tt_025C_1v80": ("ea1292ebf1bb6573432806aeeaba9e1c7dcf86d93ccc61b90a3544f93d47b199", "e2f5a1d3790acd6f9d53fcf5688867c951ba29438245a46acb8df63653237f07"),
}
WIRES = {"max": "1ae576537ce58e0f6ae13fb57e6f562d9deb883833576cd5c320f0cda97b484d", "min": "fc3991b0330fbba9eec0b3c793ba1454fed2b401b60e17da59418c132e912da3", "nom": "4c2decf45376e195cfd25dffd64e7c48800b746fa133a1b81c4e81e4d2f06e35"}
REPORT = "8310641d52963dc55e48bbbb04eb5c3a79183c842490f41f4b29fe81bdbd7010"        # the long report of max_ss
# the process's files: the cells' tables and the pads', by corner
LIBS = {
    "sky130_ef_io__gpiov2_pad_wrapped_ff_ff_n40C_1v95_5v50.lib": "fc539a69f93bea1f6483ff2dc94d70f44ad1a45990618af2ca3237e20f5d0fdc",
    "sky130_ef_io__gpiov2_pad_wrapped_ss_ss_100C_1v60_3v00.lib": "372b1ff44fe9469cf45096c4e31ad1912af0ab03bcd6ef42188a6aaa494b9481",
    "sky130_ef_io__gpiov2_pad_wrapped_tt_tt_025C_1v80_3v30.lib": "be133676ee51e3bf700d92ccda91d0fc29b9548a02e3f08a5dde2351affee263",
    "sky130_fd_sc_hd__ff_n40C_1v95.lib": "fb61d91c55a7f85b1989e8149d040b13ba5e7f5478f5bf0c3c16c5da30720139",
    "sky130_fd_sc_hd__ss_100C_1v60.lib": "9b24f0db3967ac67b4cae1f74bb480fd47922d18d0ed577e3c121739b412c361",
    "sky130_fd_sc_hd__tt_025C_1v80.lib": "8e78e14442062dba34d414fca6490b2f6b96038d4510d1438ca44fee31487135",
}
CLOCK = {"max": .102, "min": .084, "nom": .092}        # pF: the tile's whole clock net at its pin, from the flow's report
SHOWN = ("max_ss_100C_1v60", "nom_tt_025C_1v80", "min_ff_n40C_1v95"); PERIOD = 55.
METRICS = cells.URL.rsplit("/", 1)[0] + "/stats/metrics.csv", "f18811ae6cbee6b6c92dd26673d432eb763f00104ea3390ba4a7745cabd99e04"        # the flow's record of the submission
SIDE, UNSURE = 11., .25        # ns, the flow's own limits: what it leaves to the host at each side of the tile, and for a clock that is not even
# the rows of the page's table, in its order
ROWS = ("uo_out begins to change, 5 pF", "uo_out stands, 50 pF", "uo_out follows ui_in[0] in the same clock, 50 pF", "ui_in[0] stands before the edge", "uio_in[2] stands before the edge (the longest)",
        "an input stays after the edge (the longest)")

INF = float("inf"); NEVER = (INF, -INF); Z = ((0., 0.), (0., 0.)); EDGE = ((0., 0.), NEVER)
three=re.compile(r"\((-?[\d.]*):(-?[\d.]*):(-?[\d.]*)\)")
def senses(lib):
    """(cell,in,out) -> p | n | x | c, from the liberty text by its braces' depth"""
    out={}; cell=pin=None; rel=se=ty=None; depth=0; intim=None
    for l in lib.read_text().splitlines():
        s=l.strip()
        m=re.match(r'cell\s*\(\s*"?([\w]+)"?\s*\)',s)
        if m: cell=m[1].replace("sky130_fd_sc_hd__",""); pin=None
        m=re.match(r'pin\s*\(\s*"?(\w+)"?\s*\)',s)
        if m: pin=m[1]
        if re.match(r'timing\s*\(',s): intim=depth; rel=se=ty=None
        m=re.match(r'(related_pin|timing_sense|timing_type)\s*:\s*"?(\w+)"?',s)
        if m and intim is not None:
            if m[1]=="related_pin": rel=m[2]
            elif m[1]=="timing_sense": se=m[2]
            else: ty=m[2]
        depth+=l.count("{")-l.count("}")
        if intim is not None and depth<=intim:
            k={"positive_unate":"p","negative_unate":"n","non_unate":"x"}.get(se)
            if ty in("rising_edge","falling_edge"): k="c"
            if ty in(None,"combinational","rising_edge","falling_edge") and k:
                o=(cell,rel,pin); out[o]=k if out.get(o,k)==k else "x"
            intim=None
    return out
def load(f,sense,checks=True):
    """edges src -> [(dst,rise(min,max),fall(min,max),sense)], checks {(D pin,CK pin): {setup/hold: (pos,neg)}}"""
    e=collections.defaultdict(list); chk=collections.defaultdict(dict); cell=inst=None; miss=collections.Counter()
    for l in f.splitlines():
        s=l.strip()
        if s.startswith("(INTERCONNECT"):
            a=s.split(" ",3); v=three.findall(a[3]); r=[(float(x[0]),float(x[2])) for x in v]; r=r*2 if len(r)==1 else r
            e[a[1]].append((a[2],r[0],r[1],"p"))
        elif s.startswith("(CELLTYPE"): cell=s.split('"')[1].replace("sky130_fd_sc_hd__","")
        elif s.startswith("(INSTANCE"): inst=s[9:-1].strip()
        elif s.startswith("(IOPATH"):
            m=re.match(r"\(IOPATH (\(\w+ \w+\)|\S+) (\S+) (.*)\)$",s); v=three.findall(m[3]); r=[(float(x[0]),float(x[2])) for x in v if x[0]]
            if not r: continue
            r=r*2 if len(r)==1 else r; src=m[1].split()[-1].strip("()"); k=sense.get((cell,src,m[2]))
            if k is None: miss[(cell,src,m[2])]+=1; k="x"
            e[inst+"."+src].append((inst+"."+m[2],r[0],r[1],k))
        elif checks and (s.startswith("(SETUP ") or s.startswith("(HOLD ")):
            m=re.match(r"\((SETUP|HOLD) \((posedge|negedge) (\w+)\) \((posedge|negedge) (\w+)\) \((-?[\d.]+):(-?[\d.]+):(-?[\d.]+)\)",s)
            if m[4]!="posedge": raise Fault("a check at the falling edge: "+inst)
            chk[(inst+"."+m[3],inst+"."+m[5])][(m[1],m[2])]=(float(m[6]),float(m[8]))
    return e,chk,miss
def add(a,d): return (a[0]+d[0],a[1]+d[1])
def mix(a,b): return (min(a[0],b[0]),max(a[1],b[1]))
def walk(e,src,cut=()):
    """arrivals [rise(min,max),fall(min,max)] from the pins src {pin:(rise,fall)}; arcs into cut are not followed"""
    order=[]; seen={}
    for s0 in src:
        if s0 in seen: continue
        st=[(s0,iter(e.get(s0,())))]; seen[s0]=1
        while st:
            u,it=st[-1]
            for x in it:
                v=x[0]
                if v in cut: continue
                if seen.get(v)==1: raise Fault("a loop at "+v)
                if v not in seen: seen[v]=1; st.append((v,iter(e.get(v,())))); break
            else: seen[u]=2; order.append(u); st.pop()
    at=dict(src)
    for u in reversed(order):
        if u not in at: continue
        R,F=at[u]
        for v,dr,df,k in e.get(u,()):
            if v in cut: continue
            a,b=(R,F) if k=="p" else (F,R) if k=="n" else (R,R) if k=="c" else (mix(R,F),)*2
            n=(add(a,dr),add(b,df)); at[v]=(mix(at[v][0],n[0]),mix(at[v][1],n[1])) if v in at else n
    return at
def parse(t):
    """liberty -> nested (name,arg,items)"""
    t=re.sub(r"/\*.*?\*/","",t,flags=re.S).replace("\\\n","")
    tok=re.compile(r'\s*([\w]+)\s*(?:\(([^)]*)\)\s*(\{|;)?|:\s*("[^"]*"|[^;]+);)|\s*(\})',re.S)
    st=[("root","",[])]; i=0
    while i<len(t):
        m=tok.match(t,i)
        if not m:
            if t[i:].strip()=="": break
            raise Fault("cannot parse at %r"%t[i:i+80])
        i=m.end()
        if m[5]: st.pop(); continue
        if m[4] is not None: st[-1][2].append((m[1],m[4].strip(' "'),None)); continue
        g=(m[1],m[2].strip(' "'),[]); st[-1][2].append(g)
        if m[3]=="{": st.append(g)
    return st[0]
def kids(g,n): return [x for x in g[2] if x[0]==n]
def attr(g,n): return next((x[1] for x in g[2] if x[0]==n),None)
def table(grp):
    ix=[[float(x) for x in re.findall(r"-?[\d.]+(?:e-?\d+)?",a[1])] for a in grp[2] if a[0] in("index_1","index_2")]
    rows=[[float(x) for x in re.findall(r"-?[\d.]+(?:[eE][-+]?\d+)?",r)] for a in grp[2] if a[0]=="values" for r in [a[1]]]
    return ix,rows[0]
def caps(f):
    nm={}; unit=None; tot={}; conn={}; cur=None; inmap=False; inc=False
    for l in f.splitlines():
        if l.startswith("*C_UNIT"): unit=l.split()[1:]
        elif l.startswith("*NAME_MAP"): inmap=True
        elif inmap and re.match(r"\*\d+ ",l): a=l.split(); nm[a[0]]=a[1].replace("\\","")
        elif l.startswith("*D_NET"): inmap=False; a=l.split(); cur=nm[a[1]]; tot[cur]=float(a[2]); conn[cur]=[]
        elif l.startswith("*CONN"): inc=True
        elif l.startswith("*CAP"): inc=False
        elif inc and cur and l[:2] in("*I","*P"):
            a=l.split(); q=a[1].split(":"); conn[cur].append((l[:2],(nm.get(q[0],q[0])+(":"+q[1] if len(q)>1 else "")),a[2]))
    k=float(unit[0])*{"PF":1,"FF":1e-3}[unit[1]]
    return {n:v*k for n,v in tot.items()},conn
INF=INF; IN={"clk":14,"rst_n":15,**{"ui_in[%d]"%i:i for i in range(7)},"ui_in[7]":13,**{"uio_in[%d]"%i:16+i for i in range(8)}}
OUT={**{"uo_out[%d]"%i:24+i for i in range(8)},**{"uio_out[%d]"%i:16+i for i in range(8)}}
BLOCK=r"top_I\.branch\[1\]\.check_mask\.block\[14\]\.um_I\.block_1_14\.tt_um_I."
PADLIB={"ss":"ss_ss_100C_1v60_3v00","tt":"tt_tt_025C_1v80_3v30","ff":"ff_ff_n40C_1v95_5v50"}
def look(ix,v,x,y,far=1.):
    """a table's value at (x,y), linear inside and refused outside; far=1.3 lets x go on by the last line to 1.3 times the table's end"""
    a,b=ix
    if not(a[0]<=x<=far*a[-1] and b[0]<=y<=b[-1]): raise Fault("outside the pad's table: %s %s"%(x,y))
    i=min(max(bisect.bisect_right(a,x)-1,0),len(a)-2); j=min(max(bisect.bisect_right(b,y)-1,0),len(b)-2)
    s=(x-a[i])/(a[i+1]-a[i]); t=(y-b[j])/(b[j+1]-b[j]); w=len(b); g=lambda p,q:v[p*w+q]
    return (1-s)*(1-t)*g(i,j)+s*(1-t)*g(i+1,j)+(1-s)*t*g(i,j+1)+s*t*g(i+1,j+1)
def pads(lib):
    """(slew,load) -> (rise,fall) of PAD->IN and of OUT->PAD in the wrapper's setting"""
    c,=kids(kids(parse(lib.read_text()),"library")[0],"cell"); pins={p[1]:p for p in kids(c,"pin")}; r={}
    for pin,rel,want in(("IN","PAD","!IB_MODE_SEL&!VTRIP_SEL"),("PAD","OUT","!OE_N&DM[2]&DM[1]&!DM[0]&!SLOW")):
        a=[a for a in kids(pins[pin],"timing") if attr(a,"related_pin")==rel and attr(a,"timing_type") in(None,"combinational") and re.sub(r"[\s()]","",attr(a,"when") or "")==want]
        if len(a)!=1: raise Fault("%d arcs %s->%s with %s"%(len(a),rel,pin,want))
        tb=[table(kids(a[0],k)[0]) for k in("cell_rise","cell_fall")]
        r[pin]=lambda x,y,far=1.,tb=tb: tuple(look(*q,x,y,far) for q in tb)
    r["end"]=tb[0][0][0][-1]
    return r
def join(fr,tl,pin=IN,pout=OUT,block=BLOCK):
    """the frame's and the tile's edges in one graph; the frame's stand-in buffers for the tile are taken out"""
    e={}; n=0
    for u,x in fr.items():
        if u.startswith(block): x=[a for a in x if not a[0].startswith(block)]
        e[u]=x
    for u,x in tl.items(): e["T:"+u]=[("T:"+a[0],*a[1:]) for a in x]
    w=((0.,0.),(0.,0.),"p"); f=lambda s:s.replace("[","_").replace("]","")
    for p in pin:
        q=block+"buf_in_"+f(p)+".A"; hit=[u for u in fr if any(a[0]==q for a in fr[u])]
        if not hit: raise Fault("the frame does not reach "+q)
        e.setdefault(q,[]).append(("T:"+p,*w)); n+=1
    for p in pout:
        q=block+"buf_out_"+f(p)+".X"
        if q not in fr: raise Fault("the frame does not leave from "+q)
        if any(a[0]=="T:"+p for x in tl for a in e["T:"+x]): e.setdefault("T:"+p,[]).append((q,*w)); n+=1
    return e,n
@functools.lru_cache(None)
def kinds(sdf):
    """instance -> cell of one delay file"""
    r={}; k=None
    for l in sdf.splitlines():
        s=l.strip()
        if s.startswith("(CELLTYPE"): k=s.split('"')[1].replace("sky130_fd_sc_hd__","")
        elif s.startswith("(INSTANCE "): r[s[10:-1]]=k
    return r
def edge(e,q,sdf,hdlib,load,slew=.1):
    """the edge that the last cell gives to the port q, ((rise least,most),(fall least,most)): least = at the cell (its own table at the net's load),
    most = with the wire's part, hypot(cell, 2.2 x the wire's delay): over the report's figure on the one way that has one (way_out)"""
    drv=[(u,a) for u in e for a in e[u] if a[0]==q]; 
    if len(drv)!=1: raise Fault("%d cells drive %s"%(len(drv),q))
    (u,a),=drv; inst,pin=u.rsplit(".",1); r=[]
    for k,w in(("rise_transition",a[1][1]),("fall_transition",a[2][1])):
        v=[look(*table(kids(t,k)[0]),slew,load) for t in kids(cellpins(hdlib,kinds(sdf)[inst])[pin],"timing") if kids(t,k)]; r.append((min(v),math.hypot(max(v),2.2*w)))
    return tuple(r)
NOSENSE={"TE_B","RESET_B"}   # the frame's inputs whose arcs may stand without a sense: a three-state enable and a reset, not on a way of ours
@functools.lru_cache(None)
def cellpins(lib,name):
    """one cell of the big library, cut out by its braces and parsed"""
    t=lib.read_text(); i=t.index('cell ("sky130_fd_sc_hd__%s")'%name); n=0; j=t.index("{",i)
    for k in range(j,len(t)):
        n+=(t[k]=="{")-(t[k]=="}")
        if n==0: break
    c=kids(parse(t[i:k+1]),"cell")[0]; return {p[1]:p for p in kids(c,"pin")}
def joints(e,c,sdf,spef,hdlib,block):
    """The delay files take a stand-in driver at each open end and put its delay on the end's wire. Two ends matter:
    a port gpio_in: the pad cell drives it, so the stand-in goes, and the wire's own delay with it: the whole edge is set to 0 (the report prints 0.000 for it);
    the tile's clk: the multiplexer's last cell drives the tile's whole clock net, not the stand-in buffer's pin."""
    cap,con=caps(spef); bear={}
    for i in IN.values():
        g="gpio_in[%d]"%i; bear[g]=cap[g]+.01
        e[g]=[(a[0],(0.,0.),(0.,0.),a[3]) for a in e[g]]
    q=block+"buf_in_clk.A"; drv=[u for u in e if any(a[0]==q for a in e[u])]; 
    if len(drv)!=1: raise Fault("%d cells drive %s"%(len(drv),q))
    inst,pin=drv[0].rsplit(".",1); kind=kinds(sdf).get(inst)
    if not kind: raise Fault("no cell "+inst)
    p=cellpins(hdlib,kind)[pin]; have,need=.002,CLOCK[c.split("_")[0]]; d=[]
    for k in("cell_rise","cell_fall"):
        v=[(lambda ix,v:look(ix,v,.1,need)-look(ix,v,.1,have))(*table(kids(a,k)[0])) for a in kids(p,"timing")]; d.append((min(v),max(v)))
    old=e["T:clk"]; e["T:clk"]=[(a[0],d[0],d[1],a[3]) for a in old]; note=("sky130_fd_sc_hd__"+kind,need,old[0][1][1],d[0][1]); return bear,note,cap
def padcap(lib):
    """the load that a pad cell's OUT pin puts on its net, pF"""
    c,=kids(kids(parse(lib.read_text()),"library")[0],"cell"); return next(float(attr(p,"capacitance")) for p in kids(c,"pin") if p[1]=="OUT")
def corner(c,sense,tile,sdf,spef,hd,padlib,slew=1.0,cout=(5.,50.),pins=IN,outs=OUT,block=BLOCK,edit=None):
    fr,_,fm=load(sdf,sense,checks=False); tl,chk,miss=load(tile,sense)
    if {a[1] for a in fm}-NOSENSE: raise Fault("arcs without a sense in the frame: %s"%sorted(a for a in fm if a[1] not in NOSENSE)[:4])
    if miss: raise Fault("arcs without a sense in the tile: %s"%miss)
    e,_=join(fr,tl,pins,outs,block)
    pd=pads(padlib); r={}
    bear,r["clk"],cap=joints(e,c,sdf,spef,hd,block); own=padcap(padlib)
    if edit: edit(e)
    pin={g:pd["IN"](slew,v) for g,v in bear.items()}; pi=(max(v[0] for v in pin.values()),max(v[1] for v in pin.values()))
    past=set()
    @functools.lru_cache(None)
    def out(i):
        """one uo or uio pad cell, ((rise least,most),(fall least,most)): its own edge at the pin, the light load for the least and the heavy one for the most"""
        q="gpio_out[%d]"%i; s=edge(e,q,sdf,hd,cap[q]+own); f=lambda j,l:[pd["PAD"](x,l,1. if i>23 else 1.3)[j] for x in s[j]]; past.update([i] if max(s[0]+s[1])>pd["end"] else []); return tuple((min(f(j,cout[0])),max(f(j,cout[1]))) for j in(0,1)),s
    for lab,on in(("ports",0),("pads",1)):
        eo=lambda i,on=on: out(i)[0] if on else ((0.,0.),)*2
        src=lambda p,clk=False,on=on:(lambda g:{g:((on*pin[g][0],)*2,NEVER if clk else (on*pin[g][1],)*2)})("gpio_in[%d]"%pins[p])
        at=walk(e,src("clk",True)); g={}
        for p,i in outs.items():
            x=at.get("gpio_out[%d]"%i)
            if x and x[0][1]>-INF: o=eo(i); g[p]=(min(x[0][0]+o[0][0],x[1][0]+o[1][0]),max(x[0][1]+o[0][1],x[1][1]+o[1][1]))
        lost=[q for _,q in chk if "T:"+q not in at]
        if lost: raise Fault("%d flops that the clock's pad does not reach"%len(lost))
        ck={d:at["T:"+q][0] for d,q in chk}
        g["thru"]=(-INF,""); g["soon"]=INF
        for p in pins:
            if p=="clk": continue
            a=walk(e,src(p)); st=sy=-INF
            for o,i in outs.items():
                x=a.get("gpio_out[%d]"%i)
                if x and o[:3]=="uo_": g["thru"]=max(g["thru"],(max(x[0][1]+eo(i)[0][1],x[1][1]+eo(i)[1][1]),p+" to "+o)); g["soon"]=min(g["soon"],x[0][0]+eo(i)[0][0],x[1][0]+eo(i)[1][0])
            for (d,q),m in chk.items():
                if "T:"+d not in a: continue
                for i,w in((0,"posedge"),(1,"negedge")):
                    x=a["T:"+d][i]
                    if x[1]>-INF: st=max(st,x[1]+m[("SETUP",w)][1]-ck[d][0]); sy=max(sy,m[("HOLD",w)][1]+ck[d][1]-x[0])
            if st>-INF: g[p]=(st,sy)
        r[lab]=g
    uo=[out(i) for p,i in outs.items() if p[:3]=="uo_"]; r["pad in"]=pi; r["pad out"]=(tuple(min(o[0][j][0] for o in uo) for j in(0,1)),tuple(max(o[0][j][1] for o in uo) for j in(0,1)))
    r["past"]=[p for p,i in outs.items() if i in past]; r["edge"]=(min(min(o[1][0][0],o[1][1][0]) for o in uo),max(max(o[1][0][1],o[1][1][1]) for o in uo)); return r
# --- the files
def member(name, sha): return cells.held((pathlib.Path(os.environ["FILES"]) / name.replace("/", "_")).read_bytes(), sha, name)
def fetch(folder):
    """the files of the shuttle's run, each once, into the folder"""
    import pads as P
    run = "21-openroad-stapostpnr/%s/"; want = [n for c in CORNERS for n in ((run + "openframe_project_wrapper__%s.sdf") % (c, c), (run + "checks.rpt") % c)] + [(run + "max.rpt") % SHOWN[0]]
    want += ["20-openroad-rcx/%s/openframe_project_wrapper.%s.spef" % (w, w) for w in WIRES]
    def one(n): (folder / n.replace("/", "_")).write_bytes(zipfile.ZipFile(io.BufferedReader(P.Remote(P.REL + "GDS.zip"), 1 << 20)).read(RUN + n))
    with concurrent.futures.ThreadPoolExecutor(6) as e: list(e.map(one, want))
def tiles():
    t = cells.held(lzma.decompress((HERE / "tile-delays.sdf.xz").read_bytes()), TILES, "tile-delays.sdf.xz, unpacked,").split("(DELAYFILE")[1:]
    if len(t) != 9: raise Blind("%d delay files of the tile" % len(t))
    return dict(zip(sorted(CORNERS), t))
def page():
    """the page's own table, row by row, and the two times between which a read is right"""
    s = (HERE.parents[3] / "docs/from-lean-to-the-chip.md").read_text(); s = s[s.index("[`times.py`]"):]; w = re.search(r"in all nine corners only between ([\d.]+) and ([\d.]+) ns", s)
    t = [tuple(float(x.strip(" *")) for x in l.split("|")[2:5]) for l in s.split("\n\n")[1].splitlines()[2:]]
    v = re.search(r"at least ([\d.]+) ns before the next edge and stays at least ([\d.]+) ns after this one", s.replace("\n", " "))
    if len(t) != len(ROWS) or not w or not v: raise Blind("the page has %d rows, not %d, or not its two times or its two rooms" % (len(t), len(ROWS)))
    return dict(zip(ROWS, t)), (float(w[1]), float(w[2])), (float(v[1]), float(v[2]))
def record():
    """the flow's record: corner -> its least room after the edge, and before the next one"""
    d = dict(l.rsplit(",", 1) for l in cells.held(urllib.request.urlopen(METRICS[0], timeout=60).read(), METRICS[1], "the flow's record").splitlines())
    return {c: (float(d["timing__hold_r2r__ws__corner:" + c]), float(d["timing__setup__ws__corner:" + c])) for c in CORNERS}
def paths(c):
    p = pathlib.Path(os.environ.get("PDK") or "") / "libs.ref"; h = p / "sky130_fd_sc_hd/lib"
    r = h / "sky130_fd_sc_hd__tt_025C_1v80.lib", h / ("sky130_fd_sc_hd__%s.lib" % c.split("_", 1)[1]), p / "sky130_fd_io/lib" / ("sky130_ef_io__gpiov2_pad_wrapped_%s.lib" % PADLIB[c.split("_")[1]])
    for f in r: cells.held(f.read_bytes(), LIBS[f.name], f.name)
    return r
# --- the questions
def plain(x): return x.replace("\\", "").replace("/", ".")
def same(tile, net):
    """the cells of a delay file against the netlist's"""
    mine = {(plain(i), "sky130_fd_sc_hd__" + k) for i, k in kinds(tile).items() if i}; want = {(plain(b), a) for a, b in re.findall(r"^\s*(sky130_\w+)\s+(\\\S+|\w+)\s*\(", net, re.M)}
    rest = {k for _, k in want - mine if not re.search(r"__(decap|fill|tapvpwrvgnd|diode|conb)_\d+$|__(decap|fill|tapvpwrvgnd|diode|conb)$", k)}
    if mine - want or rest or not mine: raise Fault("not the netlist's: %d; of it without a delay: %s" % (len(mine - want), sorted(rest)[:3]))
    return len(mine)
def ways_in(e, report):
    """each way from a port to a tile that the report has: the walk less the report, ns"""
    rep = []; s = t = None
    for l in report.splitlines():
        if l.startswith("Startpoint"): s = l.split()[1]
        elif l.startswith("Endpoint"): t = l.split()[1]; last = None; ext = 0.
        elif "input external delay" in l: ext = float(l.split()[1])
        elif re.search(r"\s[v^] .*/A \(", l): last = re.search(r"(-?[\d.]+) ([v^]) (\S+)/A \(", l)
        elif "data arrival time" in l and t: rep.append((s, last[3], last[2], float(l.split()[0]) - ext)); t = None
    at = {s: {plain(k): v for k, v in walk(e, {s: Z}).items()} for s in {r[0] for r in rep}}
    return [at[s][plain(t) + ".A"]["^v".index(x)][1] - v for s, t, x, v in rep]
def way_out(e, c, sdf, hd, report):
    """the one way from a tile to a port that the report has: the walk less the report, and the report's edge at the port between the two ends of edge()"""
    i = report.index("Path Group: io_outward"); b = report[report.rfind("Startpoint", 0, i):]; b = b[:b.index("data arrival")]; rows = [x for x in b.splitlines() if re.search(r" [v^] ", x)]
    first = re.search(r"(-?[\d.]+) ([v^]) ", rows[0])[2]; port = re.search(r"Endpoint: (\S+)", b)[1]; slew, time, way = re.search(r"(-?[\d.]+)\s+-?[\d.]+\s+(-?[\d.]+) ([v^]) gpio_out", rows[-1]).groups()
    start, = [u for u in e if plain(u) == plain(b.split()[1])]; at = walk(e, {start: (Z[0], NEVER) if first == "^" else (NEVER, Z[0])})[port]["^v".index(way)][1]
    lo, hi = edge(e, port, sdf, hd, float(rows[-2].split()[1]))["^v".index(way)]; return at - float(time), lo <= float(slew) <= hi
def inside(tile, sense, edit=None):
    """the tile by itself: its flip-flops, the least room before the next edge and after this one from flip-flop to flip-flop, and the least before the next edge under the flow's own limits, ns"""
    e, chk, _ = load(tile, sense); ff = {i for i, k in kinds(tile).items() if re.match(r"s?e?df|dl[^y]", k)}
    if edit: edit(e, chk)
    if {q.rsplit(".", 1)[0] for _, q in chk} != ff or any(len(m) != 4 for m in chk.values()): raise Fault("%d flip-flops, and figures for %d" % (len(ff), len(chk)))
    near = walk(e, {"clk": EDGE}); far = walk(e, {**{p: ((SIDE, SIDE),) * 2 for p in e if "." not in p}, "clk": EDGE})
    lost = [q for d, q in chk if d not in near or q not in near or near[q][0][1] == -INF]
    if lost: raise Fault("%d flip-flops that the clock or no other flip-flop reaches" % len(lost))
    both = (0, "posedge"), (1, "negedge"); room = lambda at: min(PERIOD + at[q][0][0] - at[d][i][1] - m["SETUP", w][1] for (d, q), m in chk.items() for i, w in both)
    after = min(near[d][i][0] - near[q][0][1] - m["HOLD", w][1] for (d, q), m in chk.items() for i, w in both)
    return len(ff), room(near), after, min(room(far), *(PERIOD - SIDE - v[1] for p, x in far.items() if "." not in p and p not in e for v in x))
def in_time(x): return x[1] > 0 and x[2] > 0
def as_record(x, rec): return abs(x[2] - UNSURE - rec[0]) < .01 and -.1 < x[3] - UNSURE - rec[1] < .01
def planted(name, tile):
    try: return inside(tile[INNER[name][0]], senses(paths(SHOWN[0])[0]), INNER[name][1])
    except Fault as e: return str(e)
def look_at(c, tile, net, plant=None):
    """one corner; with a PLANT, only its table"""
    hd0, hd, pad = paths(c); sdf = member("21-openroad-stapostpnr/%s/openframe_project_wrapper__%s.sdf" % (c, c), CORNERS[c][0]); w = c.split("_")[0]; sense = senses(hd0)
    spef = member("20-openroad-rcx/%s/openframe_project_wrapper.%s.spef" % (w, w), WIRES[w])
    if plant is not None:
        global edge
        k = PLANTS[plant](); real = edge; edge = k.pop("edge", real)
        try: r = corner(c, k.pop("sense", lambda s: s)(sense), tile, sdf, spef, hd, pad, **k)
        except Fault as e: return str(e)
        finally: edge = real
        return r
    r = corner(c, sense, tile, sdf, spef, hd, pad); r["cells"] = same(tile, net); r["inside"] = inside(tile, sense); e, _, _ = load(sdf, sense, checks=False)
    r["out"] = way_out(e, c, sdf, hd, member("21-openroad-stapostpnr/%s/checks.rpt" % c, CORNERS[c][1]))
    if c == SHOWN[0]: r["in"] = ways_in(e, member("21-openroad-stapostpnr/%s/max.rpt" % c, REPORT))
    return r
def row(r):
    p = r["pads"]; uo = [p[x] for x in p if x.startswith("uo_out[")]; i = [p[x] for x in IN if x in p]
    return min(x[0] for x in uo), max(x[1] for x in uo), p["thru"][0], p["ui_in[0]"][0], max(x[0] for x in i), max(x[1] for x in i)
def flat(r): return {(l, p, i): v for l in ("ports", "pads") for p, x in r[l].items() if p not in ("thru", "soon") for i, v in enumerate(x)}
def sooner(r): """by how much an input reaches uo_out later than the clock does, at the least"""; return r["pads"]["soon"] - row(r)[0]
# --- the faults
def scale(hit, by):
    def change(e):
        n = 0
        for u in e:
            for j, x in enumerate(e[u]):
                if hit(u, x): e[u][j] = (x[0], tuple(v * by for v in x[1]), tuple(v * by for v in x[2]), x[3]); n += 1
        if not n: raise Blind("the fault hit nothing")
    return change
def swap(d, p, q): return {**d, p: d[q], q: d[p]}
INPIN = (".A", ".B", ".C", ".D", ".A1", ".A2", ".A3", ".B1", ".CLK"); EDGES = edge
PLANTS = {"another address, 34, which is in use": lambda: dict(block=BLOCK.replace("block\\[14\\]", "block\\[2\\]").replace("block_1_14", "block_1_2")),
          "two inputs have changed places": lambda: dict(pins=swap(IN, "ui_in[0]", "ui_in[7]")), "two outputs have changed places": lambda: dict(outs=swap(OUT, "uo_out[3]", "uo_out[7]")),
          "the clock comes in at the reset's pad": lambda: dict(pins=swap(IN, "clk", "rst_n")), "one cell before uo_out[0] is twice as slow": lambda: dict(edit=scale(lambda u, x: u.startswith("T:_09683_."), 2.)),
          "the tile's wires take no time": lambda: dict(edit=scale(lambda u, x: u.startswith("T:") and x[3] == "p" and not u.endswith(INPIN), 0.)),
          "each inverting cell is taken for one that does not invert": lambda: dict(sense=lambda s: {k: "p" if v == "n" else v for k, v in s.items()}), "100 pF at the pads for 50": lambda: dict(cout=(5., 100.)),
          "an edge of 3 ns at the pads for 1": lambda: dict(slew=3.), "one edge of 0.26 ns at every output pad": lambda: dict(edge=lambda *x: ((.26, .26),) * 2),
          "the edge at an output pad without its wire": lambda: dict(edge=lambda *x: tuple((v[0], v[0]) for v in EDGES(*x)))}
def late(pin, by):
    """every way through this pin of a cell takes so much longer"""
    def change(e, chk):
        if not e.get(pin): raise Blind("the fault hit nothing")
        e[pin] = [(x[0], tuple(v + by for v in x[1]), tuple(v + by for v in x[2]), x[3]) for x in e[pin]]
    return change
def need(which):
    """the flip-flops need no time before the edge (SETUP), or after it (HOLD)"""
    def change(e, chk):
        for m in chk.values(): m.update({k: (0., 0.) for k in m if k[0] == which})
    return change
def nowire(e, chk): scale(lambda u, x: x[3] == "p" and not u.endswith(INPIN), 0.)(e)
QUICK = "ui_in[0] comes in 3 ns sooner"; PLANTS[QUICK] = lambda: dict(edit=lambda e: late("gpio_in[%d]" % IN["ui_in[0]"], -3.)(e, None))
INNER = {"one gate before a flip-flop is 16 ns slower": (SHOWN[0], late("ser1\\.g129.A1", 16.)), "one buffer of the clock is 2 ns late": (SHOWN[0], late("clkbuf_leaf_81_clk.A", 2.)),
         "the flip-flops need nothing before the edge": (SHOWN[0], need("SETUP")), "the flip-flops need nothing after the edge": (SHOWN[0], need("HOLD")), "the wires take no time": (SHOWN[0], nowire),
         "the delays of another corner": ("nom_ss_100C_1v60", None), "one flip-flop has no figures": (SHOWN[0], lambda e, chk: chk.pop(min(chk)))}
# the faults that are to be refused, and by what words
REFUSED = {"the clock comes in at the reset's pad": "1469 flops that the clock's pad does not reach", "one flip-flop has no figures": "1469 flip-flops, and figures for 1468"}
def refusal(t, x):
    """of a fault that was refused, or should have been: is it as it should be, and what to print"""
    return isinstance(x, str) and x == REFUSED.get(t), ("refused: " + x[:80]) if isinstance(x, str) else "NOT REFUSED"
def show(r):
    for p in [*OUT, *IN]:
        if p in r["pads"]: print("  %-11s %-26s %7.2f %7.2f" % (p, "changes from, stands at" if p in OUT else "stands before, stays after", *r["pads"][p]))
def main(only=None):
    net = cells.held(urllib.request.urlopen(cells.URL, timeout=60).read(), cells.NETLIST, "the netlist"); tile = tiles(); good = True; PAGE, WINDOW, ROOM = page()
    if only:
        if only not in tile: raise Blind("the corners are " + " ".join(tile))
        show(look_at(only, tile[only], net)); return 0
    def tell(ok, title, what):
        nonlocal good; good &= ok; print("%s %-66s %s" % ("ok " if ok else "BAD", title, what), flush=True)
    with concurrent.futures.ProcessPoolExecutor(min(5, os.cpu_count() or 1)) as pool:
        first = {c: pool.submit(look_at, c, tile[c], net) for c in [SHOWN[0], *(c for c in tile if c != SHOWN[0])]}; bad = {t: pool.submit(look_at, SHOWN[0], tile[SHOWN[0]], net, t) for t in PLANTS}; inner = {t: pool.submit(planted, t, tile) for t in INNER}
        r = {c: f.result() for c, f in first.items()}; bad = {t: f.result() for t, f in bad.items()}; inner = {t: f.result() for t, f in inner.items()}
    tell(len({x["cells"] for x in r.values()}) == 1, "CELLS: THE TILE'S DELAY FILES ARE THE SUBMITTED NETLIST'S", "%d cells in each of %d corners" % (r[SHOWN[0]]["cells"], len(r)))
    d = r[SHOWN[0]]["in"]; tell(len(d) == 1000 and max(map(abs, d)) < .01, "IN: THE WALK IS THE REPORT OF THE CHIP'S RUN", "%d ways, %+.3f to %+.3f ns" % (len(d), min(d), max(d)))
    d = [x["out"][0] for x in r.values()]; tell(max(map(abs, d)) < .01, "OUT: AND ON THE WAY OUT, ONE WAY A CORNER", "%d ways, %+.3f to %+.3f ns" % (len(d), min(d), max(d)))
    n = sum(x["out"][1] for x in r.values()); tell(n == len(r), "EDGE: THE REPORT'S EDGE AT THE PORT IS BETWEEN THE TWO ENDS", "%d of %d corners" % (n, len(r)))
    x = {c: v["inside"] for c, v in r.items()}; rec = record(); a, b = (min(v[i] for v in x.values()) for i in (1, 2))
    tell(all(map(in_time, x.values())) and 0 <= a - ROOM[0] < .1 and 0 <= b - ROOM[1] < .1, "INSIDE: EACH FLIP-FLOP HAS ITS VALUE IN TIME, FROM EACH OTHER", "%d of them; least room %.2f ns before the next edge, %.2f after this one; the page: %.1f and %.1f" % (x[SHOWN[0]][0], a, b, *ROOM))
    d, h = [v[3] - UNSURE - rec[c][1] for c, v in x.items()], [v[2] - UNSURE - rec[c][0] for c, v in x.items()]
    tell(all(as_record(v, rec[c]) for c, v in x.items()), "RECORD: THE FLOW'S OWN LEAST ROOM, IN EACH CORNER", "after the edge %+.3f to %+.3f ns; before the next %+.3f to %+.3f" % (min(h), max(h), min(d), max(d)))
    rows = {c: row(x) for c, x in r.items()}; print("\nns after the clock's rising edge at its pad" + " " * 29 + "slowest  typical  fastest   (%s)" % ", ".join(SHOWN))
    for i, (title, want) in enumerate(PAGE.items()):
        have = tuple(rows[c][i] for c in SHOWN); tell(all(abs(a - b) <= .0501 for a, b in zip(have, want)), title, "    %7.2f  %7.2f  %7.2f   the page: %s" % (*have, " ".join("%.1f" % x for x in want)))
    tell(all(max(x[i] for x in rows.values()) == rows[SHOWN[0]][i] for i in range(1, 6)) and min(x[0] for x in rows.values()) == rows[SHOWN[2]][0], "no other corner is slower than the first or faster than the last", "")
    a, b = max(x[1] for x in rows.values()), PERIOD + min(x[0] for x in rows.values())
    tell(abs(a - WINDOW[0]) <= .0501 and abs(b - WINDOW[1]) <= .0501, "a read of uo_out is right in all nine corners, clock of %.0f ns" % PERIOD, "from %.2f to %.2f ns; the page: %.1f to %.1f" % (a, b, *WINDOW))
    late_ = max(x[1] for x in rows.values()) - max(x[2] for x in rows.values()); soon = min(map(sooner, r.values())); tell(soon > 0 and late_ > SIDE, "the same if the inputs change from the edge on and stand %.0f ns after it" % SIDE, "none reaches uo_out before the clock, by %.2f ns; they have %.2f ns" % (soon, late_)); print()
    base = flat(r[SHOWN[0]])
    for t, x in bad.items():
        if isinstance(x, str) or t in REFUSED: ok, what = refusal(t, x); tell(ok, "fault: " + t, what); continue
        x = flat(x); w = max(base, key=lambda q: abs(x.get(q, 1e9) - base[q])); m = abs(x.get(w, 1e9) - base[w]); tell(m > .02, "fault: " + t, "moves %s by %.3f" % (w[1], m))
        if t == QUICK: tell(sooner(bad[t]) < 0, "fault: " + t, "reaches uo_out %.2f ns before the clock" % -sooner(bad[t]))
    for t, x in inner.items():
        if isinstance(x, str) or t in REFUSED: ok, what = refusal(t, x); tell(ok, "fault inside: " + t, what); continue
        tell(not in_time(x) or not as_record(x, rec[SHOWN[0]]), "fault inside: " + t, "room %.2f and %.2f ns; from the record %+.3f and %+.3f" % (*x[1:3], x[2] - UNSURE - rec[SHOWN[0]][0], x[3] - UNSURE - rec[SHOWN[0]][1]))
    print("AS IT SHOULD BE" if good else "NOT AS IT SHOULD BE"); return 0 if good else 1
if __name__ == "__main__":
    try:
        if os.environ.get("FILES"): rc = main(*sys.argv[1:2])
        else:
            with tempfile.TemporaryDirectory() as d: fetch(pathlib.Path(d)); os.environ["FILES"] = d; rc = main(*sys.argv[1:2])
    except Exception as e: print("COULD NOT LOOK: %s: %s" % (type(e).__name__, e)); rc = 2
    sys.exit(rc)
