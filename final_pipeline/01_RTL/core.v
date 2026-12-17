// flush & cache的連結：
// 如果你開始做 Cache 了：這時候 wb_is_flush 會去戳你寫在 Cache 裡的「狀態機（FSM）」。
// 狀態機被戳醒後，就會暫停 CPU，開始默默把 Cache 裡所有標記為 Dirty 的資料，從第 0 個 Block 開始一路倒回慢速記憶體。
// 倒完之後，狀態機才把 o_done 拉高。


module core (
    input clk,
    input rst_n,
    input global_stall,

    // for mem_D
    output mem_read_D,
    output mem_wen_D,          // high: writes data to D-mem, low: reads data from D-mem
    output [31:0] mem_addr_D,  // the specific address to fetch/store data
    output [31:0] mem_wdata_D, // data writing to D-mem
    input  [31:0] mem_rdata_D, // data reading from D-mem

    // for mem_I
    output [31:0] mem_addr_I,  // the fetching address of next instruction (PC)
    input  [31:0] mem_rdata_I,  // instruction reading from I-mem (inst)

    output core_done,
    output cpu_halt
);

//***Global***
reg [31:0] rf [0:31];       // Register File (暫存器堆)
reg [31:0] pc;              // 當前的 PC 暫存器
wire [31:0] pc_next;        // 下一個周期的 PC 線路
integer i;                  // 用於 reset 暫存器的迴圈變數

// =========================================================================
// 支援指令集（與 HW2 single-cycle core 對齊，用於 pipeline vs. non-pipeline 比較）
//   R-type : add, sub, and, or, slt
//   I/S    : lw, sw
//   B      : beq
//   J      : jal, jalr
//   (另保留 FLUSH 指令，僅供 testbench 結束時觸發 cache write-back)
// 其他指令（addi/andi/ori/xori/slti/slli/srli/srai、xor、bne...）一律視為 NOP。
// =========================================================================
localparam ALU_ADD = 3'd0;
localparam ALU_SUB = 3'd1;
localparam ALU_SLT = 3'd2;
localparam ALU_OR  = 3'd3;
localparam ALU_AND = 3'd4;

// Byte swap helper (endianness conversion for memory layout)
function automatic [31:0] bswap32(input [31:0] in);
    begin
        bswap32 = {in[7:0], in[15:8], in[23:16], in[31:24]};
    end
endfunction

// =========================================================================
// 1. IF 階段 (Instruction Fetch)
// =========================================================================
assign mem_addr_I  = pc; // 丟給 I-Mem/I-Cache 的地址
wire [31:0] f_inst = bswap32(mem_rdata_I);

// ---- [IF/ID 管線暫存器] ----
reg [31:0] id_pc;
reg [31:0] id_inst;

// FLUSH in IMEM file as 07_20_20_00 -> 0x07202000; after bswap -> 0x00202007
wire dec_is_flush_inst = (id_inst == 32'h00202007) || (id_inst == 32'h07202000);

// =========================================================================
// 2. ID 階段 (Instruction Decode)
// =========================================================================
// 讀取暫存器堆改成吃解碼階段 (d_) 的暫存器編號，d是即時運算的意思
wire [6:0] d_opcode = id_inst[6:0];
wire [4:0] d_rd = id_inst[11:7];
wire [2:0] d_func3 = id_inst[14:12];
wire [4:0] d_rs1 = id_inst[19:15];
wire [4:0] d_rs2 = id_inst[24:20];
wire [6:0] d_func7 = id_inst[31:25];

// 組合邏輯線路：ID 階段解碼出的控制訊號與數值
reg         d_RegWrite;
reg         d_MemWrite;
reg         d_MemToReg; // 1: 寫回 mem_rdata_D（lw）；0: 寫回 alu_out（R-type）
reg  [2:0]  d_alu_op;
reg  [31:0] d_imm;
reg         d_is_flush;

// immediates (from decoded instruction)
wire [31:0] imm_i  = { {20{id_inst[31]}}, id_inst[31:20] };
wire [31:0] imm_s  = { {20{id_inst[31]}}, id_inst[31:25], id_inst[11:7] };
wire [31:0] imm_sb = { {19{id_inst[31]}}, id_inst[31], id_inst[7], id_inst[30:25], id_inst[11:8], 1'b0 };
wire [31:0] imm_uj = { {11{id_inst[31]}}, id_inst[31], id_inst[19:12], id_inst[20], id_inst[30:21], 1'b0 };

// ---- [ID/EX 管線暫存器] ----
reg         ex_RegWrite;
reg         ex_MemWrite;
reg         ex_MemToReg;
reg  [2:0]  ex_alu_op;
reg  [31:0] ex_pc;
reg  [31:0] ex_rdata1;
reg  [31:0] ex_rdata2;
reg  [31:0] ex_imm;
reg  [4:0]  ex_rs1;
reg  [4:0]  ex_rs2;
reg  [4:0]  ex_rd;
reg [6:0] ex_opcode;
reg [2:0] ex_func3;
reg ex_is_flush;
reg ex_is_beq, ex_is_jal, ex_is_jalr;

// =========================================================================
// 3. EX 階段 (Execute)
// =========================================================================
reg [31:0] ex_alu_out;
reg [31:0] ex_alu_in_b ;

// ---- [EX/MEM 管線暫存器] ----
reg         mem_RegWrite;
reg         mem_MemWrite;
reg         mem_MemToReg;
reg  [31:0] mem_alu_out;
reg  [31:0] mem_rdata2;
reg  [4:0]  mem_rd;
reg mem_is_flush;

// =========================================================================
// 4. MEM 階段 (Data Memory Access)
// =========================================================================
// 🚨 補上讀取訊號：只有當管線的 MEM 階段是一條 LW (MemToReg==1) 時，才要求讀取
assign mem_read_D  = mem_MemToReg & ~mem_MemWrite;

// D-Mem：位址與寫資料先接到資料路徑（lw/sw 時 ALU 算位址、rs2 為 store 資料；R-type 時 wen=0 僅多一次 read）
assign mem_wen_D   = mem_MemWrite;
assign mem_addr_D  = mem_alu_out; // 吃 EX 階算完、鎖進 MEM 階的 alu_out
assign mem_wdata_D = bswap32(mem_rdata2); // D-mem file byte order (same as I-mem)

`ifdef CACHE_DEBUG
    always @(posedge clk) begin
        if (mem_MemWrite)
            $display("[CORE] MEM sw addr=%h wdata=%h", mem_alu_out, mem_rdata2);
        if (mem_MemToReg && !mem_MemWrite)
            $display("[CORE] MEM lw addr=%h", mem_alu_out);
    end
`endif

// ---- [MEM/WB 管線暫存器] ----
reg         wb_RegWrite;
reg         wb_MemToReg;
reg  [31:0] wb_alu_out;
reg  [31:0] wb_mem_rdata_D;
reg  [4:0]  wb_rd;
reg wb_is_flush;

// =========================================================================
// 5. WB 階段 (Write Back)
// =========================================================================
wire [31:0] wb_data = wb_MemToReg ? wb_mem_rdata_D : wb_alu_out;
assign core_done = wb_is_flush;

// stop fetching / advancing after FLUSH reaches WB (include wb_is_flush: same-cycle halt)
reg halt_r;
assign cpu_halt = halt_r || wb_is_flush;

// forwarding
reg [1:0] forwardA;
reg [1:0] forwardB;
reg [31:0] forwarded_rdata1;
reg [31:0] forwarded_rdata2;

// Latch load data when lw sits in MEM (after cache returns, before WB retires)
reg [31:0] load_rdata_r;

// =========================================================================
// 1. ID 階段組合邏輯 (Decode)
// =========================================================================
wire id_is_beq   = (d_opcode == 7'h63 && d_func3 == 3'b000);
wire id_is_jal  = (d_opcode == 7'h6F);
wire id_is_jalr  = (d_opcode == 7'h67);

// Load-Use Hazard Detection Unit (Stall Logic)
// 判斷條件：前一條指令 (EX 階) 是 LW (opcode == 7'h03)，
// 且它要寫回的暫存器 (ex_rd) 剛好是當前 ID 階指令要用到的 (d_rs1 或 d_rs2)。
// d_rs1/d_rs2 不能是 0 號暫存器
wire is_load_use_hazard = (ex_opcode == 7'h03) && 
                          (ex_rd != 5'd0) && 
                          ((ex_rd == d_rs1) || (ex_rd == d_rs2));

//wire mem_load_use_hazard = mem_MemToReg && mem_RegWrite && (mem_rd != 5'd0) &&
                          // ((mem_rd == d_rs1) || (mem_rd == d_rs2));

// Branch resolved in EX with MEM/WB forwarding; no extra ID-stage branch stall
// (extra stall would bubble EX twice and overwrite MEM with NOP, corrupting slt->beq)
//wire stall = is_load_use_hazard || mem_load_use_hazard;
wire stall = is_load_use_hazard;
wire [31:0] d_rdata1 = (d_rs1 == 5'd0) ? 32'd0 :
                       (wb_RegWrite && (wb_rd != 5'd0) && (wb_rd == d_rs1)) ? wb_data :
                       rf[d_rs1];
wire [31:0] d_rdata2 = (d_rs2 == 5'd0) ? 32'd0 :
                       (wb_RegWrite && (wb_rd != 5'd0) && (wb_rd == d_rs2)) ? wb_data :
                       rf[d_rs2];

always@(*) begin
    d_RegWrite = 1'b0;
    d_MemWrite = 1'b0;
    d_MemToReg = 1'b0;
    d_alu_op = ALU_ADD;
    d_imm = 32'd0;
    d_is_flush = 1'b0;

    if (dec_is_flush_inst) begin
        d_RegWrite = 1'b0;
        d_MemWrite = 1'b0;
        d_MemToReg = 1'b0;
        d_alu_op   = ALU_ADD;
        d_imm      = 32'd0;
        d_is_flush = 1'b1;
    end
    else case (d_opcode) //synopsys parallel_case
        7'h03: begin
            case (d_func3) // synopsys parallel_case
                3'b010: begin // lw I
                    d_RegWrite = 1'b1;
                    d_MemToReg = 1'b1;
                    d_imm = imm_i;
                    //alu_in_b = imm_i;
                    d_alu_op   = ALU_ADD;
                end
                default: ;
            endcase
        end
        7'h23: begin
            case (d_func3) // synopsys parallel_case
                3'b010: begin // sw S
                    d_MemWrite = 1'b1;
                    d_imm = imm_s;
                    //alu_in_b = imm_s;
                    d_alu_op   = ALU_ADD;
                end
                default: ;
            endcase
        end
        // (已移除) 7'h13 I-type 運算 ADDI/ANDI/ORI/XORI/SLTI/SLLI/SRLI/SRAI：
        //          不支援，落入 default 當 NOP（bubble 0x00000013 也因此自然是 NOP）
        7'h33:begin // R-type 運算 (ADD, SUB, AND, OR, SLT)
            d_imm = 32'd0;
            case(d_func3) //synopsys parallel_case
                3'b000: begin d_RegWrite = 1'b1; d_alu_op = (d_func7 == 7'h20) ? ALU_SUB : ALU_ADD; end // SUB 或 ADD
                3'b111: begin d_RegWrite = 1'b1; d_alu_op = ALU_AND; end // AND
                3'b110: begin d_RegWrite = 1'b1; d_alu_op = ALU_OR;  end // OR
                3'b010: begin d_RegWrite = 1'b1; d_alu_op = ALU_SLT; end // SLT
                default: ; // XOR/SLL/SRL/SRA/SLTU 不支援 -> NOP
            endcase
        end
        7'h63: begin // SB type BEQ（BNE 不支援，由 id_is_beq 只認 func3=000）
            d_imm   = imm_sb;
            d_alu_op = ALU_SUB;
        end
        7'h6F: begin // UJ type JAL
            d_RegWrite = 1'b1; // 要把 PC+4 寫回 rd , R[rd] = PC+4
            d_imm      = imm_uj;
            d_alu_op   = ALU_ADD; // PC = PC+{imm,1'b0} = PC +imm_uj;
        end
        7'h67: begin // I type JALR
            d_RegWrite = 1'b1; // 要把 PC+4 寫回 rd, R[rd] = PC+4
            d_imm      = imm_i;
            d_alu_op   = ALU_ADD; // PC = R[rs1] + imm
            // rd <- pc+4, pc <- (rs1 + imm_i) & ~1 ????
        end
        7'b0000111: begin //Flush
            // 檢查 funct3 是否為 3'b010，且最高 12 位元是否符合 cbo.flush 的 12'h002
`ifdef CACHE_DEBUG
            if (id_pc >= 32'hBC && id_pc <= 32'hC8)
                $display("[CORE] FLUSH? id_pc=%h inst=%h f3=%b imm20=%h",
                    id_pc, id_inst, d_func3, id_inst[31:20]);
`endif
            if (d_func3 == 3'b010 && id_inst[31:20] == 12'h002) begin
`ifdef CACHE_DEBUG
                $display("[CORE] FLUSH id_pc=%h inst=%h", id_pc, id_inst);
`endif
                d_RegWrite = 1'b0; // 不寫回暫存器
                d_MemWrite = 1'b0; // 這不是一般的 SW
                d_MemToReg = 1'b0;
                d_alu_op   = ALU_ADD;
                d_imm      = 32'd0;
                
                d_is_flush = 1'b1; 
                // 用來告訴整顆晶片：「我們收到結束指令了，準備啟動快取同步程序！」
            end
        end
        default: ;
    endcase

`ifdef CACHE_DEBUG
    if (dec_is_flush_inst)
        $display("[CORE] FLUSH id_pc=%h inst=%h", id_pc, id_inst);
`endif
end

`ifdef CACHE_DEBUG
always @(posedge clk) begin
    if (pc == 32'h48 && !cpu_halt)
        $display("[CORE] IF @48 ic_rdata=%h f_inst=%h", mem_rdata_I, f_inst);
    if (id_pc == 32'h48)
        $display("[CORE] ID @48 inst=%h op=%h mw=%b", id_inst, d_opcode, d_MemWrite);
    if (id_pc == 32'hC0)
        $display("[CORE] ID @C0 inst=%h op=%h flush=%b", id_inst, d_opcode, dec_is_flush_inst);
end
`endif


// =========================================================================
// 2. EX 階段組合邏輯 (Execute) & forwarding
// =========================================================================
//  EX: 目標：輸入只吃 ex_*，輸出 ex_alu_out
//  1.決定 ALU 的 B 輸入端要吃什麼（是暫存器值 ex_rdata2 還是立即值 ex_imm）。
//  2.根據 ex_alu_op 進行算術、邏輯運算（add/sub/and/or/slt）。


// forwarding control
always @(*) begin
    if (mem_RegWrite && (!mem_MemToReg) && (mem_rd != 5'd0) && (mem_rd == ex_rs1))
        forwardA = 2'b10; // 優先級 1：前一條指令剛好算出最新結果，從 MEM 階拿
    else if (wb_RegWrite && (wb_rd != 5'd0) && (wb_rd == ex_rs1))
        forwardA = 2'b01; // 優先級 2：前兩條指令算完準備寫回，從 WB 階拿
    else
        forwardA = 2'b00; // 沒人搶，吃原本從暫存器讀出來的舊值

    // 檢查 rs2 的相依性 (邏輯一模一樣，只是對象換成 rs2)
    if (mem_RegWrite && (!mem_MemToReg) &&(mem_rd != 5'd0) && (mem_rd == ex_rs2))
        forwardB = 2'b10; 
    else if (wb_RegWrite && (wb_rd != 5'd0) && (wb_rd == ex_rs2))
        forwardB = 2'b01; 
    else
        forwardB = 2'b00; 
end

wire [31:0] mem_forward_val = mem_MemToReg ? load_rdata_r : mem_alu_out;

// forwarding data MUX
always @(*) begin
    case (forwardA)
        2'b10:   forwarded_rdata1 = mem_forward_val;
        2'b01:   forwarded_rdata1 = wb_data;
        default: forwarded_rdata1 = ex_rdata1;
    endcase

    case (forwardB)
        2'b10:   forwarded_rdata2 = mem_forward_val;
        2'b01:   forwarded_rdata2 = wb_data;
        default: forwarded_rdata2 = ex_rdata2;
    endcase
end

//哪些的ALU的B要imm（用ex_imm）: lw, sw, jalr
//用ex_rdata2的：R-type, BEQ, JAL, Flush
wire ex_ALUSrc = (ex_opcode == 7'h03) || (ex_opcode == 7'h23) || (ex_opcode == 7'h67);
always @(*) begin
    if (ex_ALUSrc)
        ex_alu_in_b = ex_imm;
    else
        ex_alu_in_b = forwarded_rdata2; // R-type 或 Branch 指令吃暫存器值
end

// ALU 核心運算電路
always@(*)begin
    ex_alu_out = 32'd0;

    // 特殊處理：如果是 Jump 指令 (JAL 或 JALR)，ALU 直接輸出返回地址 (PC + 4)
    if (ex_opcode == 7'h6F || ex_opcode == 7'h67) begin
        ex_alu_out = ex_pc + 4; // 將當前指令的 PC + 4 往後傳，準備寫回 $rd 
    end
    else begin
        case(ex_alu_op)
            ALU_ADD: ex_alu_out = $signed(forwarded_rdata1) + $signed(ex_alu_in_b); // ADD, LW, SW
            ALU_SUB: ex_alu_out = $signed(forwarded_rdata1) - $signed(ex_alu_in_b); // SUB, BEQ
            ALU_AND: ex_alu_out = forwarded_rdata1 & ex_alu_in_b;                  // AND
            ALU_OR : ex_alu_out = forwarded_rdata1 | ex_alu_in_b;                  // OR
            ALU_SLT: ex_alu_out = ($signed(forwarded_rdata1) < $signed(ex_alu_in_b)) ? 32'd1 : 32'd0; // SLT
            default: ex_alu_out = 32'd0;
        endcase
    end
end

// Branch / jump resolved in EX (with MEM/WB forwarding)
wire ex_branch_taken = ex_is_beq && (ex_alu_out == 32'd0);
wire ex_jump_taken   = ex_is_jal | ex_is_jalr;
wire ex_redirect     = ex_branch_taken | ex_jump_taken;
wire [31:0] ex_pc_target = ex_is_jalr ? ((forwarded_rdata1 + ex_imm) & ~32'd1) :
                                         (ex_pc + ex_imm);
wire ctrl_flush      = ex_redirect;

// Branch target wins over load-use stall (beq/jal/jalr in EX must still redirect PC)
assign pc_next = cpu_halt ? pc :
                 ex_redirect ? ex_pc_target :
                 stall ? pc : (pc + 4);

// =========================================================================
// 區塊二：時脈同步區 (Pipeline Registers Update)
// =========================================================================
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        // 1. 系統硬體復位 (Active Low Reset) 
        pc             <= 32'd0; // PC 復位到 0 
        halt_r         <= 1'b0;
        
        // 2. 復位 IF/ID 暫存器
        id_pc          <= 32'd0;
        id_inst        <= 32'h00000013; // 預設為 NOP 指令 (addi x0, x0, 0)
        
        // 3. 復位 ID/EX 暫存器
        ex_RegWrite    <= 1'b0;
        ex_MemWrite    <= 1'b0;
        ex_MemToReg    <= 1'b0;
        ex_alu_op      <= 3'd0;
        ex_pc          <= 32'd0;
        ex_rdata1      <= 32'd0;
        ex_rdata2      <= 32'd0;
        ex_imm         <= 32'd0;
        ex_rs1         <= 5'd0;
        ex_rs2         <= 5'd0;
        ex_rd          <= 5'd0;
        ex_opcode      <= 7'd0;
        ex_func3       <= 3'd0;
        ex_is_flush    <= 1'b0;
        ex_is_beq      <= 1'b0;
        ex_is_jal      <= 1'b0;
        ex_is_jalr     <= 1'b0;
        
        // 4. 復位 EX/MEM 暫存器
        mem_RegWrite   <= 1'b0;
        mem_MemWrite   <= 1'b0;
        mem_MemToReg   <= 1'b0;
        mem_alu_out    <= 32'd0;
        mem_rdata2     <= 32'd0;
        mem_rd         <= 5'd0;
        mem_is_flush <= 1'b0;
        
        // 5. 復位 MEM/WB 暫存器
        wb_RegWrite    <= 1'b0;
        wb_MemToReg    <= 1'b0;
        wb_alu_out     <= 32'd0;
        wb_mem_rdata_D <= 32'd0;
        wb_rd          <= 5'd0;
        wb_is_flush  <= 1'b0;
        load_rdata_r <= 32'd0;
        
        // 6. 初始化 Register File (x0~x31 清零)
        for (i = 0; i < 32; i = i + 1) begin
            rf[i] <= 32'd0;
        end
        
    end
    else if (global_stall) begin
        pc <= pc;

        id_pc   <= id_pc;
        id_inst <= id_inst;

        ex_RegWrite <= ex_RegWrite;
        ex_MemWrite <= ex_MemWrite;
        ex_MemToReg <= ex_MemToReg;
        ex_alu_op   <= ex_alu_op;
        ex_pc       <= ex_pc;
        ex_rdata1   <= ex_rdata1;
        ex_rdata2   <= ex_rdata2;
        ex_imm      <= ex_imm;
        ex_rs1      <= ex_rs1;
        ex_rs2      <= ex_rs2;
        ex_rd       <= ex_rd;
        ex_opcode   <= ex_opcode;
        ex_func3    <= ex_func3;
        ex_is_flush <= ex_is_flush;

        mem_RegWrite <= mem_RegWrite;
        mem_MemWrite <= mem_MemWrite;
        mem_MemToReg <= mem_MemToReg;
        mem_alu_out  <= mem_alu_out;
        mem_rdata2   <= mem_rdata2;
        mem_rd       <= mem_rd;
        mem_is_flush <= mem_is_flush;

        wb_RegWrite    <= wb_RegWrite;
        wb_MemToReg    <= wb_MemToReg;
        wb_alu_out     <= wb_alu_out;
        wb_mem_rdata_D <= wb_mem_rdata_D;
        wb_rd          <= wb_rd;
        wb_is_flush    <= wb_is_flush;
    end

    else begin
        if (wb_is_flush)
            halt_r <= 1'b1;

        // Capture architectural load data while lw is in MEM and D-cache is ready
        if (mem_MemToReg && !global_stall)
            load_rdata_r <= bswap32(mem_rdata_D);

        if (wb_RegWrite && (wb_rd != 5'd0))
            rf[wb_rd] <= wb_data;

        // 只有在 !global_stall 且未 halt 時，管線才往前推（wb_is_flush 當拍即停）
        if (!global_stall && !cpu_halt) begin
            pc <= pc_next;

            // IF/ID
            if (stall) begin
                id_pc   <= id_pc;
                id_inst <= id_inst;
            end else if (ctrl_flush) begin
                id_pc   <= pc;
                id_inst <= 32'h00000013;
            end else begin
                id_pc   <= pc;
                id_inst <= f_inst;
            end

            // ID/EX: stall or branch flush -> bubble; else latch decode
            if (stall || ctrl_flush) begin
                ex_RegWrite <= 1'b0;
                ex_MemWrite <= 1'b0;
                ex_MemToReg <= 1'b0;
                ex_alu_op   <= 3'd0;
                ex_pc       <= 32'd0;
                ex_rdata1   <= 32'd0;
                ex_rdata2   <= 32'd0;
                ex_imm      <= 32'd0;
                ex_rs1      <= 5'd0;
                ex_rs2      <= 5'd0;
                ex_rd       <= 5'd0;
                ex_opcode   <= 7'd0;
                ex_func3    <= 3'd0;
                ex_is_flush <= 1'b0;
                ex_is_beq   <= 1'b0;
                ex_is_jal   <= 1'b0;
                ex_is_jalr  <= 1'b0;
            end else begin
                ex_RegWrite <= d_RegWrite;
                ex_MemWrite <= d_MemWrite;
                ex_MemToReg <= d_MemToReg;
                ex_alu_op   <= d_alu_op;
                ex_pc       <= id_pc;
                ex_rdata1   <= d_rdata1;
                ex_rdata2   <= d_rdata2;
                ex_imm      <= d_imm;
                ex_rs1      <= d_rs1;
                ex_rs2      <= d_rs2;
                ex_rd       <= d_rd;
                ex_opcode   <= d_opcode;
                ex_func3    <= d_func3;
                ex_is_flush <= d_is_flush;
                ex_is_beq   <= id_is_beq;
                ex_is_jal   <= id_is_jal;
                ex_is_jalr  <= id_is_jalr;
            end

            // EX/MEM & MEM/WB: always advance (NBA uses pre-clock ex/mem values)
            mem_RegWrite <= ex_RegWrite;
            mem_MemWrite <= ex_MemWrite;
            mem_MemToReg <= ex_MemToReg;
            mem_alu_out  <= ex_alu_out;
            mem_rdata2   <= forwarded_rdata2;
            mem_rd       <= ex_rd;
            mem_is_flush <= ex_is_flush;

            wb_RegWrite    <= mem_RegWrite;
            wb_MemToReg    <= mem_MemToReg;
            wb_alu_out     <= mem_alu_out;
            //wb_mem_rdata_D <= mem_MemToReg ? load_rdata_r : mem_alu_out;
            wb_mem_rdata_D <= mem_MemToReg ? bswap32(mem_rdata_D) : mem_alu_out;
            wb_rd          <= mem_rd;
            wb_is_flush    <= mem_is_flush;
        end
    end
end
endmodule