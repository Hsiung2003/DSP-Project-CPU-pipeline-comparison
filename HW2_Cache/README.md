# HW2 多週期 RISC-V + I-cache / D-cache

以 DSD_HW2 的 CHIP、memory、測試與合成環境整合。兩個壓縮檔的 core.v 逐位元相同。未使用 RISCV 裡舊的合成結果，也未加入 pipeline。

## 執行

在解壓後的 HW2_Cache 目錄執行

```sh
python3 check.py
sh 01_RTL/01_run
```

第一行獨立檢查頂層具名連接埠與 HW2 指令參考模型，使用原始 I_mem 和 golden 資料。第二行優先用 VCS，否則用 Icarus Verilog 和 vvp。請確認 01_RTL/vcs_sim.log 最後有 PASS。預設關閉 FSDB，若有 Verdi PLI，可在 VCS 編譯時加 +define+FSDB。合成需在課程環境進入 02_SYN 跑 sh 02_run，重新產生 netlist 後才能跑 03_GATE。請核對課程機器的 library 路徑。

## 介面與時序

- 01_RTL/CHIP.v 保留 CHIP(clk, rst_n)、core0、mem_I、mem_D。沿用 00_MEMORY/memory.v 的組合讀、正緣寫。每個 RAM 只有 32 個 word，合法 byte address 為 0 到 127。請勿使用更高位址，原 RAM 會發生位址重疊。
- core.v 在 IF 發出 req_I，EXE 後在 WB 使用 read_D 或 mem_wen_D。請求有效且 ready 為低時，狀態及資料暫存器都保持。完成當拍直接取資料或完成 store。
- ICache.v 與 DCache.v 各 128 B，4 sets × 2 ways × 16 B，LRU。tag [31:6]、set [5:4]、word [3:2]。I-cache 專用於 HW2 的 4-byte 對齊指令，移除跨 line 半字取指，並只在 cache 內反轉指令 byte order。D-cache 保留原核心做 lw/sw 的 byte 轉換。
- D-cache 使用 write-through 和 write-allocate。store hit 仍要寫完整 line，store miss 先讀完整 line 再合併寫回。無 dirty line，flush 拉低。
- line_adapter.v 將每條 128-bit line 按位址遞增拆成四次 32-bit 存取，第 4 拍送 ready。讀取最後一個 word 時直接取 RAM 輸出。每次 refill 或整行寫入各多等待 4 拍。
- 00_TESTBED/testbench/RISCV_tb.v 依原作業在 PC 到達首個未填指令位置時比較全部 32 個資料字。保留末尾 0x00000033 結束指令，程式需留至少一個空位。統計從解除 reset 起算，包含一拍 IDLE 和終止指令。store 命中計入 D hits，仍會等待寫入。

## 驗證狀態與預期值

已執行 check.py，原測資與 golden 一致，也檢查了產生器範圍 x、y 各 1 到 100 的所有組合。這是指令層參考模型，沒有執行 RTL。整合環境缺少 HDL 模擬器，尚未完成 RTL 模擬、合成或 gate-level 驗證。

| 原始測資的預估值 | 結果 |
|---|---:|
| 完成指令數 | 22 |
| I hits / accesses | 16 / 22 |
| D hits / accesses | 6 / 8 |
| I / D stall cycles | 24 / 28 |
| 總 cycles | 141 |
| CPI（含 IDLE） | 6.409 |

計算方式為 1 + 4 × 22 + 4 × (6 次指令填入 + 2 次資料填入 + 5 次寫入)。原版直接接零等待 RAM，依相同口徑約 89 cycles。這組實驗可以檢查整合正確性。要分析 cache 效益，需讓各版本使用相同的主記憶體延遲與頻寬，並用各自合成後的 clock period 計算執行時間。原 RAM 和 cache 容量相同，這份測資無法測試容量淘汰或 LRU 替換。
