module dcache(
    clk,
    rst_n,
    proc_read,
    proc_write,
    proc_addr,
    proc_rdata,
    proc_wdata,
    proc_ready,
    proc_stall,
    flush, 
    flush_done,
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
    input          proc_read, proc_write;
    input   [31:0] proc_addr;
    input   [31:0] proc_wdata;
    output  [31:0] proc_rdata;
    output         proc_ready;
    output         proc_stall;
    
    //flush
    input          flush;
    output         flush_done;

    // memory interface
    input  [127:0] mem_rdata;
    input          mem_ready;
    output         mem_read, mem_write;
    output [31:4] mem_addr;
    output [127:0] mem_wdata;
//==== parameter definition ================================
    parameter IDLE = 2'd0; //判斷read/write, hit/miss
    parameter READ_MEM = 2'd1; 
    parameter WRITE_MEM = 2'd2;

    reg [1:0] state, state_next;
// ============================================================
// address decode
// 4 words/line, 4 sets, 2 ways, 26-bit tags. HW2 uses aligned lw/sw.
    wire [1:0] word_off = proc_addr[3:2];
    wire [1:0] set = proc_addr[5:4];
    wire [25:0] tag = proc_addr[31:6]; 

    reg[31:0] saved_addr;
    reg[31:0] saved_wdata;
    reg saved_victim_way;

    wire [1:0] saved_set = saved_addr[5:4];
    wire [25:0] saved_tag = saved_addr[31:6];
    wire [1:0] saved_word_off = saved_addr[3:2];
    wire [31:0] mem_word = mem_rdata[32*saved_word_off +: 32];

    // 1 while IDLE accepts sw; cleared when line-read finishes (before WRITE_MEM)
    reg        store_rmw;
    //reg        store_complete;  // hold proc_ready until core drops proc_write
    reg [127:0] write_line;

    wire [127:0] line_src = (state == READ_MEM && mem_ready && store_rmw) ?
                            mem_rdata : write_line;
    reg [127:0] merged_line;
    always @(*) begin
        merged_line = line_src;
        merged_line[32*saved_word_off +: 32] = saved_wdata;
    end

// ============================================================
// cache storage
// ============================================================
    reg valid_0 [0:3]; //每個block裡面的資料是否有效
    reg valid_1 [0:3];
    reg [25:0] cache_tag_0  [0:3]; // 128-bit line tag
    reg [25:0] cache_tag_1  [0:3];
    reg [127:0] cache_data_0 [0:3]; 
    reg [127:0] cache_data_1 [0:3]; 

    reg lru [0:3]; //LRU = 0, way0; LRU = 1, way1

    wire hit_0 = valid_0[set] && (cache_tag_0[set] == tag);
    wire hit_1 = valid_1[set] && (cache_tag_1[set] == tag);
    wire hit = hit_0 || hit_1;
    
    wire cur_victim_way = (!valid_0[set]) ? 1'b0 :
                          (!valid_1[set]) ? 1'b1 :
                          lru[set];
    wire request_valid = proc_read || proc_write;
// ============================================================
// output logic
// ============================================================
    assign mem_read  = (state == READ_MEM);
    assign mem_write = (state == WRITE_MEM);
    assign mem_addr  = saved_addr[31:4];
    assign mem_wdata = merged_line;

    assign proc_rdata = (state == IDLE && proc_read && hit_0) ? cache_data_0[set][32*word_off +: 32] :
                        (state == IDLE && proc_read && hit_1) ? cache_data_1[set][32*word_off +: 32] :
                        (state == READ_MEM && mem_ready && !store_rmw) ? mem_word :
                                                                             32'd0;

    assign proc_ready = (state == IDLE && proc_read  && hit) ||
                        (state == READ_MEM  && mem_ready && !store_rmw) ||
                        (state == WRITE_MEM && mem_ready) ||
                        //(store_complete && proc_write) ||
                        (state == IDLE && flush);

    // A load can retire directly on refill. A store waits for write completion.
    assign proc_stall = (state == READ_MEM && !(mem_ready && !store_rmw)) ||
                        (state == WRITE_MEM && !mem_ready) ||
                        (state == IDLE && request_valid && !proc_ready);

    // This design is write-through. There is no dirty data in cache.
    // Therefore FLUSH does not need to write back anything.
    assign flush_done = (state == IDLE) && flush;
//==== combinational circuit ==============================
//FSM
always@(*) begin
    state_next = state;

    case(state)
        IDLE: begin
            if(flush) begin
                state_next = IDLE;
            end
            else if(proc_read)begin
                if(hit) begin
                    state_next = IDLE;
                end
                else begin
                    state_next = READ_MEM;
                end
            end
            else if(proc_write) begin
                // Store hit can merge with the cached line immediately.
                // Store miss still needs a memory line read before write-through.
                if(hit) begin
                    state_next = WRITE_MEM;
                end
                else begin
                    state_next = READ_MEM;
                end
            end
            else begin
                state_next = IDLE;
            end
        end
        READ_MEM: begin
            if(mem_ready) begin
                state_next = store_rmw ? WRITE_MEM : IDLE;
            end
            else begin
                state_next = READ_MEM;
            end
        end
        WRITE_MEM: begin
            if(mem_ready) begin
                state_next = IDLE;
            end
            else begin
                state_next = WRITE_MEM;
            end
        end
        default: begin
            state_next = IDLE;
        end
    endcase
end



//==== sequential circuit =================================
integer i;

always@( posedge clk ) begin
    if(!rst_n) begin
        state <= IDLE;
        saved_addr <= 32'd0;
        saved_wdata <=32'd0;
        saved_victim_way <= 1'b0;
        store_rmw <= 1'b0;
        //store_complete <= 1'b0;
        write_line <= 128'd0;
        for(i = 0; i < 4; i = i + 1) begin
            valid_0[i]      <= 1'b0;
            cache_tag_0[i]  <= 26'd0;
            cache_data_0[i] <= 128'd0;
            valid_1[i]      <= 1'b0;
            cache_tag_1[i]  <= 26'd0;
            cache_data_1[i] <= 128'd0;
            lru[i] <= 1'b0;
        end
    end
    else begin
        state <= state_next;
        //save request when a memory operation starts
        if(state == IDLE && !flush && request_valid) begin
            saved_addr <= proc_addr;
            saved_wdata <= proc_wdata;
            saved_victim_way <= hit_0 ? 1'b0 :
                                hit_1 ? 1'b1 :
                                        cur_victim_way;
            if(proc_write && hit_0) begin
                write_line <= cache_data_0[set];
                store_rmw  <= 1'b0;
            end
            else if(proc_write && hit_1) begin
                write_line <= cache_data_1[set];
                store_rmw  <= 1'b0;
            end
            else if(proc_write) begin
                store_rmw <= 1'b1;
            end
            else begin
                store_rmw <= 1'b0;
            end
        end
        if(state == READ_MEM && mem_ready && store_rmw) begin
            write_line <= mem_rdata;
            store_rmw  <= 1'b0;
        end
        /*if(state == WRITE_MEM && mem_ready)
            store_complete <= 1'b1;
        else if(!proc_write)
            store_complete <= 1'b0;*/
        //load hit: update LRU
        if(state == IDLE && proc_read && hit) begin
            if(hit_0) begin
                lru[set] <= 1'b1; // next replace way1
            end
            else if(hit_1) begin
                lru[set]          <= 1'b0; // next replace way0
            end
        end
        //store request: write-through to mem
        //if store hits in cache, also update cached data to keep it coherent
        if(state == WRITE_MEM && mem_ready) begin   
            if(saved_victim_way == 1'b0) begin
                valid_0[saved_set] <= 1'b1;
                cache_tag_0[saved_set] <= saved_tag;
                cache_data_0[saved_set] <= merged_line;
                lru[saved_set] <= 1'b1; 
            end
            else if(saved_victim_way == 1'b1) begin
                valid_1[saved_set] <= 1'b1;
                cache_tag_1[saved_set] <= saved_tag;
                cache_data_1[saved_set] <= merged_line;
                lru[saved_set] <= 1'b0; 
            end
        end
        //load miss refill: allocate one line into selected victim way
        if(state == READ_MEM && mem_ready && !store_rmw) begin
            if(saved_victim_way == 1'b0) begin
                valid_0[saved_set]     <= 1'b1;
                cache_tag_0[saved_set] <= saved_tag;
                cache_data_0[saved_set] <= mem_rdata;
                lru[saved_set] <= 1'b1; 
            end
            else begin
                valid_1[saved_set]     <= 1'b1;
                cache_tag_1[saved_set] <= saved_tag;
                cache_data_1[saved_set] <= mem_rdata;
                lru[saved_set] <= 1'b0; // way1 used, next replace way0
            end
        end
    end
end 
endmodule

