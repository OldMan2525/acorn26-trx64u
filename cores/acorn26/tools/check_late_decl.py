#!/usr/bin/env python3
"""Finds names used in an instance's port list before their declaration (D34). Verilog makes a new 1 bit wire of such a name; inside a generate block it stays a wire of that block and
nothing drives it (Vivado, iverilog), while Verilator and Quartus take the later declaration: simulation passes and the hardware does not work.
Usage: check_late_decl.py [files]; without files: this core's RTL. Exit 1 when there is one."""
import os,re,sys,glob
C=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..')
bad=0
for f in sys.argv[1:] or sorted(glob.glob(C+'/rtl/**/*.*v',recursive=True)+[C+'/layer2_acorn26.v']):
    s=open(f,errors='replace').read()
    s=re.sub(r'/\*.*?\*/',lambda m:re.sub(r'[^\n]',' ',m.group()),s,flags=re.S); s=re.sub(r'//[^\n]*','',s)
    decl={}
    for m in re.finditer(r'\b(?:input|output|inout|wire|reg|logic|integer|genvar)\b([^;()]*?)(?=[;)=]|\binput\b|\boutput\b)',s):
        for n in re.findall(r'[A-Za-z_]\w*',re.sub(r'\[[^\]]*\]','',m.group(1))): decl.setdefault(n,m.start())
    for m in re.finditer(r'\b(?:wire|reg|logic)\b([^;]*);',s):
        for part in re.sub(r'\[[^\]]*\]','',m.group(1)).split(','):
            n=re.match(r'\s*(?:signed\s+)?([A-Za-z_]\w*)',part)
            if n: decl.setdefault(n.group(1),m.start())
    gens=[(m.start(),s.find('endgenerate',m.start())) for m in re.finditer(r'\bgenerate\b',s)]
    for m in re.finditer(r'\.\s*(\w+)\s*\(',s):     # every name in the port's expression, also in "a && b == i"
        e=m.end(); d=1
        while d and e<len(s): d+={'(':1,')':-1}.get(s[e],0); e+=1
        x=re.sub(r"\d*'[sS]?[bodhBODH][0-9a-fA-FxXzZ_?]+",' ',s[m.end():e-1])
        ing=any(a<m.start()<b for a,b in gens)
        for n in sorted(set(re.findall(r'(?<![\w$.`])[A-Za-z_]\w*',x))):
            line=s.count('\n',0,m.start())+1
            if n in decl and decl[n]>m.start(): bad+=1; print(f"{os.path.relpath(f,C)}:{line} .{m.group(1)}({n}) declared at line {s.count(chr(10),0,decl[n])+1}{'  IN GENERATE' if ing else ''}")
print('check_late_decl: %d found'%bad); sys.exit(bad>0)
