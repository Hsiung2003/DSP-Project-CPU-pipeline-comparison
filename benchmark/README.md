# 共用 Benchmark：HW2 (non-pipeline) vs. Final (pipeline)

同一份程式、同一份 D_mem 初值、同一份答案，只用 10 個指令：
`add, sub, and, or, slt, lw, sw, beq, jal, jalr`。

## 資料夾內容

```
benchmark/
├── gen_bench.py                       # 組譯器 + 指令集參考模型，產生下面所有測資
├── final/00_TESTBED/                  # 直接合併進 final project 的 00_TESTBED
│   ├── pattern/Bench/I_mem, D_mem, D_gold     (256 words)
│   └── testbench/Final_tb.v, pat_define.v     (加了 Bench pattern + cycle 數輸出)
└── hw2/00_TESTBED/                    # 直接合併進 HW2 的 00_TESTBED
    ├── pattern/Bench/I_mem.txt, D_mem.txt, golden.txt   (32 words)
    └── testbench/RISCV_tb.v, pat_define.v      (加了 Bench pattern + cycle 數輸出)
```

兩份 `I_mem` 的指令完全一樣。程式結尾沒有放結束指令，由各自的 testbench 補上：

- HW2 testbench 會補 `add x0,x0,x0`，PC 走到那裡就比對答案。
- Final testbench 會補 FLUSH，`done` 拉起後比對答案。

修改過的 testbench 只有「新增」，原本的 pattern（noHazard、HW2 原本的 I_mem.txt 等）照樣能跑。

## 程式內容（28 個靜態指令，472 個動態指令）

對陣列 `A[0..7]`（0x20~0x3C）重複處理 4 次：

- `sum += A[i]`：lw 後馬上用，有 load-use hazard。
- `B[i] = ((A[i] & 0xFFFF) | 1) - A[i]`：用 `jal` 呼叫副程式，再用 `jalr` 返回。B 存在 0x40~0x5C。
- `neg_cnt += (A[i] < 0)`：slt，加上 EX→EX forwarding。
- 迴圈用 `beq` 判斷結束，另一條 `beq x0,x0` 當無條件跳回。

最後把 sum、neg_cnt、最後的指標、最後一次 f(a) 存到 0x60~0x6C。
常數（1、4、N、陣列位址、mask、重複次數）放在 D_mem 的 0x00~0x14，用 lw 讀進來，因為沒有 addi。

指令分布：add=97, sub=68, beq=64, lw=44, sw=36, jal=35, and=32, or=32, slt=32, jalr=32

## 怎麼跑（在工作站上）

先 source 環境（跟平常一樣）：

```
source /usr/cad/synopsys/CIC/vcs.cshrc
source /usr/cad/synopsys/CIC/verdi.cshrc
```

### Final（pipeline）

1. 把 `benchmark/final/00_TESTBED/` 整個複製到 final project 的 `00_TESTBED/`，覆蓋同名的 `Final_tb.v`、`pat_define.v`。
2. 打開 `01_RTL/01_rtl.f`，把 `+define+noHazard` 註解掉，改成 `+define+Bench`。
3. 執行：
   ```
   cd 01_RTL
   make run
   ```
4. 在 `vcs_sim.log` 裡找這兩行：
   - `[CYCLE]: xxx cycles from reset release to done ...`
   - `CONGRATULATIONS!! The simulation result is PASS!!!`

### HW2（non-pipeline）

1. 把 `benchmark/hw2/00_TESTBED/` 整個複製到 HW2 的 `00_TESTBED/`，覆蓋同名的 `RISCV_tb.v`、`pat_define.v`。
2. 執行（多了 `+define+Bench`；不加的話就是跑 HW2 原本的 pattern）：
   ```
   cd 01_RTL
   vcs -f 01_rtl.f +define+Bench -full64 -R +v2k -debug_access+all | tee vcs_sim.log
   ```
3. 在 `vcs_sim.log` 裡找 `[CYCLE]: xxx cycles ...` 和 `The test result is .....PASS :)`。

Gate-level 也一樣，在 `03_GATE` 多加 `+define+Bench`：

```
vcs -f 03_gate.f +define+SDF +define+Bench -full64 -R +v2k -debug_access+all | tee vcs_sim.log
```

### 比較方式

執行時間 = `[CYCLE]` 印出的 cycle 數 × 合成後能跑的 clock period。
兩邊 testbench 的 `CYCLE` 預設不同（HW2 是 10 ns，Final 是 3.5 ns），所以比較的是 cycle 數和各自的 period，不是直接比 log 裡的 ns。

HW2 的 multi-cycle core 每個指令要 4 個 cycle（IF/DEC/EXE/WB），推估約 4 × 472 ≈ 1,890 cycles；實際以模擬結果為準。

## 修改程式 / 重新產生

改 `gen_bench.py` 裡的 `A`、`REPEAT`、`PROGRAM` 後執行：

```
python gen_bench.py
```

腳本會自動檢查 HW2 testbench 的限制：

- 指令數不能超過 31 個。
- D 位址只能用 0x00~0x7C。
- 程式中間不能出現 `add x0,x0,x0`。
