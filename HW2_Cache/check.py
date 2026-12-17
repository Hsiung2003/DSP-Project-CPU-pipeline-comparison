"""HW2 subset reference model and simple named-port check. No HDL simulation."""
from pathlib import Path
import re
root = Path(__file__).resolve().parent
rtl = root/'01_RTL'
pattern = root/'00_TESTBED/pattern'
def clean(path):
    return re.sub(r'//[^\n]*|/\*.*?\*/', '', path.read_text(), flags=re.S)
top = clean(rtl/'CHIP.v')
for file, mod, names in [('core','core',['core0']), ('ICache','icache',['ic0']),
                         ('DCache','dcache',['dc0']), ('line_adapter','line_adapter',['ib','db']),
                         ('../00_MEMORY/memory','memory',['mem_I','mem_D'])]:
    src = clean(rtl/(file+'.v'))
    header = src.split(');',1)[0].split('(')[-1]
    header = re.sub(r'\[[^]]+\]|\b(input|output|wire|reg)\b','',header)
    ports = {v.strip() for v in header.split(',')}
    for name in names:
        wiring = re.search(r'\b'+mod+r'\s+'+name+r'\s*\((.*?)\);',top,re.S)[1]
        used = re.findall(r'\.(\w+)\s*\(',wiring)
        assert len(used)==len(ports) and set(used)==ports, (name,ports^set(used))
print('Named ports OK (7 instances)')
def words(name):
    return [int.from_bytes(bytes.fromhex(t.replace('_','')), 'little')
            for t in clean(pattern/(name+'.txt')).split()]
def signed(x,n):
    return x-(1<<n) if x>>(n-1) else x
prog = words('I_mem')
def run(data,expected):
    ram = data + [0]*(32-len(data))
    regs = [0]*32
    pc = count = dcount = writes = 0
    ilines, dlines = set(), set()
    # No evictions within HW2's 128-byte address space.
    while pc != 4*len(prog):
        assert 0 <= pc < 128 and pc%4==0 and count < 10000
        ins = prog[pc//4]
        ilines.add(pc//16)
        count += 1
        op, rd, f = ins&127, (ins>>7)&31, (ins>>12)&7
        a,b = regs[(ins>>15)&31], regs[(ins>>20)&31]
        nxt = pc+4
        imm = signed(ins>>20,12)
        s = ((ins>>25)<<5)|rd
        if op==51:
            regs[rd] = {0:a-b if ins>>30&1 else a+b, 2:int(signed(a,32)<signed(b,32)),6:a|b,7:a&b}[f]&0xffffffff
        elif op in (3,35):
            addr = a+(imm if op==3 else signed(s,12))
            assert f==2 and 0<=addr<128 and addr%4==0
            dlines.add(addr//16)
            dcount += 1
            if op==3:
                regs[rd] = ram[addr//4]
            else:
                ram[addr//4] = b
                writes += 1
        elif op==99 and f==0:
            if a==b:
                nxt = pc+signed((s&2046)|((s&1)<<11)|((s&2048)<<1),13)
        elif op==111:
            nxt = pc+signed(((ins>>31)<<20)|(ins&0xff000)|((ins>>20&1)<<11)|((ins>>21&1023)<<1),21)
            regs[rd] = pc+4
        elif op==103:
            regs[rd], nxt = pc+4, (a+imm)&~1
        else:
            raise ValueError(hex(ins))
        regs[0] = 0
        pc = nxt
    assert ram == expected+[0]*(32-len(expected)), ram
    return dict(retired=count, I_hits=count-len(ilines), D_accesses=dcount,
                D_hits=dcount-len(dlines), I_stalls=4*len(ilines),
                D_stalls=4*(len(dlines)+writes), cycles=1+4*(count+len(ilines)+len(dlines)+writes))
print('Golden matches reference. Model estimates:',run(words('D_mem'),words('golden')))
for x in range(1,101):
    for y in range(1,101):
        run([x,y],[x,y,x&y,x|y,int(x<y),2*x,x])
print('Reference checked all 10000 positive input pairs in pattern_gen range.')
