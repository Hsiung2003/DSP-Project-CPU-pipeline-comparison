//read only cache
module icache(
    clk,
    rst_n,

    proc_req,
    proc_addr,
    proc_rdata,
    proc_ready,
    proc_stall,

    mem_read,
    mem_write,
    mem_addr,
    mem_rdata,
    mem_wdata,
    mem_ready
);
    
//==== input/output definition ============================
    input          clk;
    input          rst_n;
    // processor interface
    input          proc_req;
    input   [31:0] proc_addr;
    output   [31:0] proc_rdata;
    output         proc_ready;
    output         proc_stall;
    // memory interface
    input  [127:0]  mem_rdata;
    input          mem_ready;
    output         mem_read, mem_write;
    output [31:4]  mem_addr;
    output [127:0]  mem_wdata;
//==== parameter definition ================================
    parameter IDLE = 1'b0; //判斷read/write, hit/miss
    parameter READ_MEM = 1'b1; //從memory讀新的block

    reg state, state_next;    
// ============================================================
// Address decode
// 1 word per line, 4 sets:
//   proc_addr[1:0]  : byte offset, ignored because instruction is word-aligned
//   proc_addr[3:2]  : set index
//   proc_addr[31:4] : tag
// ============================================================
    wire [1:0]  set = proc_addr[3:2];
    wire [27:0] tag = proc_addr[31:4];
    reg [31:0] saved_addr;
    wire [1:0]  saved_set = saved_addr[3:2];
    wire [27:0] saved_tag = saved_addr[31:4];
    wire [1:0]  saved_word_off = saved_addr[3:2];
    wire [31:0] mem_word = mem_rdata[32*saved_word_off +: 32];

// ============================================================
// Cache storage
// ============================================================
    reg valid_0 [0:3]; //每個block裡面的資料是否有效
    reg valid_1 [0:3]; 
    reg [27:0] cache_tag_0  [0:3]; //有8個tag，每個tag有25bits
    reg [27:0] cache_tag_1  [0:3]; 
    reg [31:0] cache_data_0 [0:3]; 
    reg [31:0] cache_data_1 [0:3]; 

    reg lru [0:3]; //LRU = 0, way0; LRU = 1, way1

    wire hit_0 = valid_0[set] && (cache_tag_0[set] == tag);
    wire hit_1 = valid_1[set] && (cache_tag_1[set] == tag);
    wire hit = hit_0 || hit_1;

    reg saved_victim_way;
    wire cur_victim_way = (!valid_0[set]) ? 1'b0 :
                          (!valid_1[set]) ? 1'b1 :
                          lru[set];

// ============================================================
// Output logic
// ============================================================
    assign mem_write = 1'b0;       // I-cache never writes instruction memory
    assign mem_wdata = 32'd0;
    assign mem_read  = (state == READ_MEM);
    assign mem_addr  = saved_addr[31:4];

    // On hit, return cache data. On miss refill completion, bypass mem_rdata directly.
    assign proc_rdata = (state == IDLE && proc_req && hit_0) ? cache_data_0[set] :
                        (state == IDLE && proc_req && hit_1) ? cache_data_1[set] :
                        (state == READ_MEM && mem_ready)     ? mem_word :
                                                            32'd0;

    assign proc_ready = (state == IDLE && proc_req && hit) ||
                        (state == READ_MEM && mem_ready);

    // Stall entire READ_MEM (incl. refill-done cycle) so cache updates before core samples
    assign proc_stall = (state == READ_MEM) ||
                        (proc_req && !proc_ready);
//==== combinational circuit ==============================
//FSM
always@(*) begin
    state_next = state;

    case(state)
        IDLE: begin
            if(proc_req && (!hit)) begin
                state_next = READ_MEM;
            end
            else begin
                state_next = IDLE;
            end
        end
        READ_MEM: begin
            if(mem_ready) begin
                state_next = IDLE;
            end
            else begin
                state_next = READ_MEM;
            end
        end
        default: begin
            state_next = IDLE;
        end
    endcase
end

//==== debug (enable with +define+CACHE_DEBUG in 01_rtl.f) ====
`ifdef CACHE_DEBUG
    reg dbg_state_r;
    always @(posedge clk) begin
        if (!rst_n)
            dbg_state_r <= IDLE;
        else if (state != dbg_state_r) begin
            $display("[ICACHE] t=%0t %0d->%0d addr=%h hit=%b mr=%b pr=%b ps=%b",
                $time, dbg_state_r, state, proc_addr, hit, mem_ready, proc_ready, proc_stall);
            dbg_state_r <= state;
        end
    end
`endif

//==== sequential circuit =================================
integer i;

always@( posedge clk ) begin
    if(!rst_n) begin
        state <= IDLE;
        saved_addr <= 32'd0;
        saved_victim_way <= 1'b0;
        for(i = 0; i < 4; i = i + 1) begin
            valid_0[i]      <= 1'b0;
            cache_tag_0[i]  <= 28'd0;
            cache_data_0[i] <= 32'd0;
            valid_1[i]      <= 1'b0;
            cache_tag_1[i]  <= 28'd0;
            cache_data_1[i] <= 32'd0;
            lru[i] <= 1'b0;
        end
    end
    else begin
        state <= state_next;
        //miss happens, store proc_req first
        if(state == IDLE && proc_req && !hit) begin
            saved_addr <= proc_addr;
            saved_victim_way <= cur_victim_way;
        end
        if(state == IDLE && proc_req && hit) begin
            if(hit_0) begin
                lru[set]          <= 1'b1; // next replace way1
            end
            else if(hit_1) begin
                lru[set]          <= 1'b0; // next replace way0
            end
        end
        //mem read done, update cache
        if(state == READ_MEM && mem_ready) begin
            if(saved_victim_way == 1'b0) begin
                valid_0[saved_set]     <= 1'b1;
                cache_tag_0[saved_set] <= saved_tag;
                cache_data_0[saved_set] <= mem_word;
                lru[saved_set] <= 1'b1; // way0 used, next replace way1
            end
            else begin
                valid_1[saved_set]     <= 1'b1;
                cache_tag_1[saved_set] <= saved_tag;
                cache_data_1[saved_set] <= mem_word;
                lru[saved_set] <= 1'b0; // way1 used, next replace way0
            end
        end
    end
end
endmodule
