"""
共用 benchmark 產生器：HW2 (single-cycle / multi-cycle) 與 Final (pipeline) 跑同一份程式。

只用 10 個指令：add, sub, and, or, slt, lw, sw, beq, jal, jalr
產生：
    hw2/00_TESTBED/pattern/Bench/{I_mem.txt, D_mem.txt, golden.txt}   (HW2 RISCV_tb.v 格式，32 words)
    final/00_TESTBED/pattern/Bench/{I_mem, D_mem, D_gold}            (Final_tb.v 格式，256 words)

兩份 I_mem 內容完全相同；程式結尾不放結束指令，交給各自 testbench 補：
    - HW2 tb  : 在第一個空位補 add x0,x0,x0，PC 走到那裡就比對答案
    - Final tb: 在第一個空位補 FLUSH，core_done 後比對答案

限制（來自 HW2 testbench / memory.v）：
    - I_mem 最多 31 個指令（要留 1 格給 tb 補 add x0,x0,x0，否則 eof 找不到會 timeout）
    - D 位址只能用 0x00 ~ 0x7C（memory.v 只看 addr[6:2]）
    - 程式中間不能出現 add x0,x0,x0（0x00000033），HW2 core 會當成結束（pc=0 那條除外）
    - 沒有 addi，所有常數都從 D_mem 用 lw 讀進來

用法：python gen_bench.py
"""
import os

MASK32 = 0xFFFFFFFF
HERE = os.path.dirname(os.path.abspath(__file__))

# ---------------------------------------------------------------------------
# 資料記憶體初值（word index -> value）
# ---------------------------------------------------------------------------
N_ELEM = 8        # 陣列長度
REPEAT = 4        # 外層迴圈次數
A_BASE = 0x20     # A[0..7] : 0x20 ~ 0x3C
B_OFF = 0x20      # B[i] = A[i] 位址 + 0x20 -> 0x40 ~ 0x5C
RES_BASE = 0x60   # 結果區 0x60 ~ 0x6C

A = [5, -3, 100, -128, 0x7FFF1234, -1, 42, 0x80000000]

D_INIT = {
    0x00 // 4: 1,          # x1  : 常數 1
    0x04 // 4: 4,          # x2  : word stride
    0x08 // 4: N_ELEM,     # x3  : 內層計數
    0x0C // 4: A_BASE,     # x4  : 陣列指標
    0x10 // 4: 0x0000FFFF, # x10 : mask
    0x14 // 4: REPEAT,     # x9  : 外層計數
}
for i, v in enumerate(A):
    D_INIT[A_BASE // 4 + i] = v & MASK32

# ---------------------------------------------------------------------------
# 程式（label 用字串，組譯時換成 offset）
# ---------------------------------------------------------------------------
PROGRAM = [
    ("add",  0, 0, 0),             # 0x00 HW2 慣例的開頭 NOP（pc=0，HW2 不會當結束）
    ("lw",   1, 0, 0x00),          # x1  = 1
    ("lw",   2, 0, 0x04),          # x2  = 4
    ("lw",  10, 0, 0x10),          # x10 = 0x0000FFFF
    ("lw",   9, 0, 0x14),          # x9  = REPEAT
    ("label", "outer"),
    ("lw",   3, 0, 0x08),          # x3  = N
    ("lw",   4, 0, 0x0C),          # x4  = &A[0]
    ("label", "inner"),
    ("lw",   7, 4, 0),             # x7  = A[i]
    ("add",  5, 5, 7),             # sum += a          (load-use hazard)
    ("jal", 11, "func"),           # x12 = f(a)        (jal / jalr)
    ("sw",  12, 4, B_OFF),         # B[i] = x12
    ("slt",  8, 7, 0),             # neg = (a < 0)
    ("add",  6, 6, 8),             # neg_cnt += neg    (EX->EX forwarding)
    ("add",  4, 4, 2),             # ptr += 4
    ("sub",  3, 3, 1),             # n--
    ("beq",  3, 0, "inner_done"),  # 分支依賴前一條
    ("beq",  0, 0, "inner"),       # 無條件跳回（taken branch）
    ("label", "inner_done"),
    ("sub",  9, 9, 1),             # repeat--
    ("beq",  9, 0, "done"),
    ("jal",  0, "outer"),
    ("label", "func"),             # f(a) = ((a & mask) | 1) - a
    ("and", 12, 7, 10),
    ("or",  12, 12, 1),
    ("sub", 12, 12, 7),
    ("jalr", 0, 11, 0),
    ("label", "done"),
    ("sw",   5, 0, RES_BASE + 0x0),   # sum
    ("sw",   6, 0, RES_BASE + 0x4),   # neg_cnt
    ("sw",   4, 0, RES_BASE + 0x8),   # 最後的指標
    ("sw",  12, 0, RES_BASE + 0xC),   # 最後一次 f(a)
]

# ---------------------------------------------------------------------------
# 組譯器
# ---------------------------------------------------------------------------
R_FUNCT = {"add": (0, 0x00), "sub": (0, 0x20), "and": (7, 0x00),
           "or": (6, 0x00), "slt": (2, 0x00)}


def resolve_labels(prog):
    labels, insts, pc = {}, [], 0
    for item in prog:
        if item[0] == "label":
            labels[item[1]] = pc
        else:
            insts.append((pc, item))
            pc += 4
    return labels, insts


def enc(pc, ins, labels):
    op = ins[0]
    if op in R_FUNCT:
        _, rd, rs1, rs2 = ins
        f3, f7 = R_FUNCT[op]
        return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | 0x33
    if op in ("lw", "jalr"):
        _, rd, rs1, imm = ins
        assert -2048 <= imm < 2048
        opc, f3 = (0x03, 2) if op == "lw" else (0x67, 0)
        return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | opc
    if op == "sw":
        _, rs2, rs1, imm = ins
        imm &= 0xFFF
        return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (2 << 12) | ((imm & 0x1F) << 7) | 0x23
    if op == "beq":
        _, rs1, rs2, lab = ins
        off = labels[lab] - pc
        assert -4096 <= off < 4096 and off % 2 == 0
        o = off & 0x1FFF
        return (((o >> 12) & 1) << 31) | (((o >> 5) & 0x3F) << 25) | (rs2 << 20) | (rs1 << 15) | \
               (0 << 12) | (((o >> 1) & 0xF) << 8) | (((o >> 11) & 1) << 7) | 0x63
    if op == "jal":
        _, rd, lab = ins
        off = labels[lab] - pc
        o = off & 0x1FFFFF
        return (((o >> 20) & 1) << 31) | (((o >> 1) & 0x3FF) << 21) | (((o >> 11) & 1) << 20) | \
               (((o >> 12) & 0xFF) << 12) | (rd << 7) | 0x6F
    raise ValueError(op)


def disasm(ins):
    op = ins[0]
    if op in R_FUNCT:
        return f"{op:<4} x{ins[1]}, x{ins[2]}, x{ins[3]}"
    if op == "lw":
        return f"lw   x{ins[1]}, {ins[3]:#x}(x{ins[2]})"
    if op == "jalr":
        return f"jalr x{ins[1]}, {ins[3]}(x{ins[2]})"
    if op == "sw":
        return f"sw   x{ins[1]}, {ins[3]:#x}(x{ins[2]})"
    if op == "beq":
        return f"beq  x{ins[1]}, x{ins[2]}, {ins[3]}"
    if op == "jal":
        return f"jal  x{ins[1]}, {ins[2]}"


# ---------------------------------------------------------------------------
# 指令集參考模型（算 golden + 動態指令數）
# ---------------------------------------------------------------------------
def s32(x):
    x &= MASK32
    return x - (1 << 32) if x & 0x80000000 else x


def run_iss(code, dmem_words):
    rf = [0] * 32
    mem = dict(dmem_words)
    pc, n_exec = 0, 0
    mix = {}
    end_pc = 4 * len(code)
    while pc != end_pc:
        assert 0 <= pc < end_pc and n_exec < 100000, f"bad pc {pc:#x}"
        ins = code[pc // 4]
        op = ins[0]
        mix[op] = mix.get(op, 0) + 1
        n_exec += 1
        nxt = pc + 4
        if op in R_FUNCT:
            _, rd, a, b = ins
            x, y = rf[a], rf[b]
            r = {"add": x + y, "sub": x - y, "and": x & y, "or": x | y,
                 "slt": int(s32(x) < s32(y))}[op]
            if rd:
                rf[rd] = r & MASK32
        elif op == "lw":
            _, rd, rs1, imm = ins
            addr = (rf[rs1] + imm) & MASK32
            assert addr % 4 == 0 and addr < 0x80, f"lw addr {addr:#x}"
            if rd:
                rf[rd] = mem.get(addr // 4, 0)
        elif op == "sw":
            _, rs2, rs1, imm = ins
            addr = (rf[rs1] + imm) & MASK32
            assert addr % 4 == 0 and addr < 0x80, f"sw addr {addr:#x}"
            mem[addr // 4] = rf[rs2]
        elif op == "beq":
            _, a, b, lab = ins
            if rf[a] == rf[b]:
                nxt = LABELS[lab]
        elif op == "jal":
            _, rd, lab = ins
            if rd:
                rf[rd] = pc + 4
            nxt = LABELS[lab]
        elif op == "jalr":
            _, rd, rs1, imm = ins
            t = (rf[rs1] + imm) & ~1 & MASK32
            if rd:
                rf[rd] = pc + 4
            nxt = t
        pc = nxt
    return mem, n_exec, mix


# ---------------------------------------------------------------------------
# 輸出
# ---------------------------------------------------------------------------
def le_bytes(v):
    """值 -> 記憶體檔案的 byte 順序（與 testbench / core 的 bswap 一致）"""
    v &= MASK32
    b = [(v >> (8 * k)) & 0xFF for k in range(4)]
    return "_".join(f"{x:02X}" for x in b)


def be_bytes(v):
    v &= MASK32
    return "_".join(f"{(v >> (8 * k)) & 0xFF:02X}" for k in (3, 2, 1, 0))


def write_data(path, words, n):
    with open(path, "w", newline="\n") as f:
        for i in range(n):
            v = words.get(i, 0)
            f.write(f"{le_bytes(v)} // {be_bytes(v)} //0x{4 * i:02X}//\n")


def write_imem(path, code_words, code):
    with open(path, "w", newline="\n") as f:
        for i, (w, ins) in enumerate(zip(code_words, code)):
            f.write(f"{le_bytes(w)} // 0x{w:08X} //0x{4 * i:02X}// {disasm(ins)}\n")


LABELS, INSTS = resolve_labels(PROGRAM)

if __name__ == "__main__":
    code = [ins for _, ins in INSTS]
    words = [enc(pc, ins, LABELS) for pc, ins in INSTS]

    # ---- 共用限制檢查 ----
    assert len(words) <= 31, f"HW2 testbench 最多 31 個指令，現在 {len(words)}"
    for pc, w in zip(range(0, 4 * len(words), 4), words):
        assert not (w == 0x00000033 and pc != 0), f"{pc:#x}: add x0,x0,x0 會讓 HW2 提早結束"
    for k in D_INIT:
        assert k < 32

    gold, n_exec, mix = run_iss(code, D_INIT)

    hw2_dir = os.path.join(HERE, "hw2", "00_TESTBED", "pattern", "Bench")
    fin_dir = os.path.join(HERE, "final", "00_TESTBED", "pattern", "Bench")
    os.makedirs(hw2_dir, exist_ok=True)
    os.makedirs(fin_dir, exist_ok=True)

    write_imem(os.path.join(hw2_dir, "I_mem.txt"), words, code)
    write_data(os.path.join(hw2_dir, "D_mem.txt"), D_INIT, 32)
    write_data(os.path.join(hw2_dir, "golden.txt"), gold, 32)

    write_imem(os.path.join(fin_dir, "I_mem"), words, code)
    write_data(os.path.join(fin_dir, "D_mem"), D_INIT, 256)
    write_data(os.path.join(fin_dir, "D_gold"), gold, 256)

    print(f"static instructions : {len(words)}")
    print(f"dynamic instructions: {n_exec}")
    print("instruction mix     : " + ", ".join(f"{k}={v}" for k, v in sorted(mix.items())))
    print("results (0x60~0x6C) :",
          [hex(gold.get(RES_BASE // 4 + k, 0)) for k in range(4)])
    print("B[0..7] (0x40~0x5C) :", [hex(gold.get(0x40 // 4 + k, 0)) for k in range(8)])
