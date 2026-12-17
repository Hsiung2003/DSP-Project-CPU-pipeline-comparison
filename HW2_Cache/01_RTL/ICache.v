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
    parameter IDLE = 2'd0; //判斷read/write, hit/miss
    parameter READ_MEM = 2'd1; //從memory讀新的block
    reg [1:0] state, state_next;
    // HW2 only fetches word-aligned 32-bit instructions.
    wire [1:0] set = proc_addr[5:4];
    wire [25:0] tag = proc_addr[31:6];
    reg [31:0] saved_addr;
    wire [1:0] saved_set = saved_addr[5:4];
    wire [25:0] saved_tag = saved_addr[31:6];
    reg valid_0 [0:3]; //每個block裡面的資料是否有效
    reg valid_1 [0:3]; 
    reg [25:0] cache_tag_0  [0:3]; 
    reg [25:0] cache_tag_1  [0:3]; 
    reg [127:0] cache_line_0 [0:3]; 
    reg [127:0] cache_line_1 [0:3]; 

    reg lru [0:3]; //LRU = 0, way0; LRU = 1, way1

    reg saved_victim_way;
    wire cur_victim_way = (!valid_0[set]) ? 1'b0 :
                          (!valid_1[set]) ? 1'b1 :
                          lru[set];
    wire hit_0 = valid_0[set] && (cache_tag_0[set] == tag);
    wire hit_1 = valid_1[set] && (cache_tag_1[set] == tag);
    wire hit   = hit_0 || hit_1;
    wire [127:0] cur_line = hit_0 ? cache_line_0[set] : cache_line_1[set];
    wire [31:0] raw_word = (state == READ_MEM)
        ? mem_rdata[32*saved_addr[3:2] +: 32] : cur_line[32*proc_addr[3:2] +: 32];
    assign proc_rdata = {raw_word[7:0], raw_word[15:8], raw_word[23:16], raw_word[31:24]};
    assign mem_write = 1'b0;
    assign mem_wdata = 128'd0;
    assign mem_read = (state == READ_MEM);
    assign mem_addr = saved_addr[31:4];
    assign proc_ready = (state == IDLE && proc_req && hit) || (mem_read && mem_ready);
    assign proc_stall = proc_req && !proc_ready;
    always @(*) begin
        state_next = state;
        case (state)
            IDLE: if (proc_req && !hit) state_next = READ_MEM;
            READ_MEM: if (mem_ready) state_next = IDLE;
            default: state_next = IDLE;
        endcase
    end
//==== sequential circuit =================================
integer i;

always@( posedge clk ) begin
    if(!rst_n) begin
        state <= IDLE;
        saved_addr <= 32'd0;
        saved_victim_way <= 1'b0;
        for(i = 0; i < 4; i = i + 1) begin
            valid_0[i]      <= 1'b0;
            cache_tag_0[i]  <= 26'd0;
            cache_line_0[i] <= 128'd0;
            valid_1[i]      <= 1'b0;
            cache_tag_1[i]  <= 26'd0;
            cache_line_1[i] <= 128'd0;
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
        //hit: 更新LRU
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
                cache_line_0[saved_set] <= mem_rdata;
                lru[saved_set] <= 1'b1; // way0 used, next replace way1
            end
            else begin
                valid_1[saved_set]     <= 1'b1;
                cache_tag_1[saved_set] <= saved_tag;
                cache_line_1[saved_set] <= mem_rdata;
                lru[saved_set] <= 1'b0; // way1 used, next replace way0
            end
        end
    end
end
endmodule
