module CHIP (	clk,
				rst_n,
//----------for slow_memD------------
				mem_read_D,
				mem_write_D,
				mem_addr_D,
				mem_wdata_D,
				mem_rdata_D,
				mem_ready_D,
//----------for slow_memI------------
				mem_read_I,
				mem_write_I,
				mem_addr_I,
				mem_wdata_I,
				mem_rdata_I,
				mem_ready_I,
//----------for TestBed--------------				
				o_done
			);
input			clk, rst_n;
//--------------------------

output			mem_read_D;
output			mem_write_D;
output	[31:4]	mem_addr_D;
output	[127:0]	mem_wdata_D;
input	[127:0]	mem_rdata_D;
input			mem_ready_D;
//--------------------------
output			mem_read_I;
output			mem_write_I;
output	[31:4]	mem_addr_I;
output	[127:0]	mem_wdata_I;
input	[127:0]	mem_rdata_I;
input			mem_ready_I;
//----------for TestBed--------------
output			o_done;

// ============================================================
// Wires between core and I-Cache
// ============================================================
wire [31:0] core_imem_addr;
wire [31:0] core_imem_rdata;

wire        icache_proc_req;
wire        icache_proc_ready;
wire        icache_proc_stall;

// ============================================================
// Wires between core and D-Cache
// ============================================================
wire        core_dmem_read;
wire        core_dmem_write;
wire [31:0] core_dmem_addr;
wire [31:0] core_dmem_wdata;
wire [31:0] core_dmem_rdata;

wire        dcache_proc_ready;
wire        dcache_proc_stall;

// ============================================================
// Flush / done
// ============================================================
wire        core_done;
wire        cpu_halt;
wire        dcache_flush_done;
reg         core_flush_r;

// ============================================================
// Global stall
// ============================================================
wire        global_stall;

// ============================================================
// Wires between I-Cache and external slow_memI
// ============================================================
wire        icache_mem_read;
wire        icache_mem_write;
wire [31:4] icache_mem_addr;
wire [127:0] icache_mem_wdata;
wire [127:0] icache_mem_rdata;

// ============================================================
// Wires between D-Cache and external slow_memD
// ============================================================
wire        dcache_mem_read;
wire        dcache_mem_write;
wire [31:4] dcache_mem_addr;
wire [127:0] dcache_mem_wdata;
wire [127:0] dcache_mem_rdata;

assign global_stall = icache_proc_stall | dcache_proc_stall;
// keep fetching until CPU halts after FLUSH (do NOT tie to global_stall: comb loop)
assign icache_proc_req = !cpu_halt;

// latch flush until D-cache is idle and acknowledges (core_done is only 1 cycle)
always @(posedge clk or negedge rst_n) begin
    if(!rst_n)
        core_flush_r <= 1'b0;
    else if(core_done)
        core_flush_r <= 1'b1;
    else if(dcache_flush_done)
        core_flush_r <= 1'b0;
end

assign o_done = core_flush_r && dcache_flush_done;

`ifdef CACHE_DEBUG
    reg [31:0] dbg_cycle;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            dbg_cycle <= 32'd0;
        else begin
            dbg_cycle <= dbg_cycle + 32'd1;
            if (core_done)
                $display("[CHIP] t=%0t core_done=1 pc=%h", $time, u_core.pc);
            if (core_flush_r && !dcache_flush_done && core_done)
                $display("[CHIP] t=%0t flush_latched, waiting dcache idle", $time);
            if (o_done)
                $display("[CHIP] t=%0t *** o_done PASS handshake ***", $time);
            if (dbg_cycle[19:0] == 20'd0 && dbg_cycle != 32'd0)
                $display("[HB] cyc=%0d pc=%h halt=%b gs=%b ic_st=%b dc_st=%b ic_s=%0d dc_s=%0d flush_r=%b",
                    dbg_cycle, u_core.pc, u_core.cpu_halt, global_stall,
                    icache_proc_stall, dcache_proc_stall,
                    u_icache.state, u_dcache.state, core_flush_r);
        end
    end
`endif

assign mem_read_D   = dcache_mem_read;
assign mem_write_D  = dcache_mem_write;
assign mem_addr_D   = dcache_mem_addr;
assign mem_wdata_D  = dcache_mem_wdata;
assign mem_read_I   = icache_mem_read;
assign mem_write_I  = icache_mem_write;
assign mem_addr_I   = icache_mem_addr;
assign mem_wdata_I  = icache_mem_wdata;

assign dcache_mem_rdata = mem_rdata_D;
assign icache_mem_rdata = mem_rdata_I;

core u_core(
	.clk (clk), 
	.rst_n (rst_n), 
	.global_stall (global_stall), 

	//D-cache side
	.mem_read_D (core_dmem_read), 
	.mem_wen_D (core_dmem_write), 
	.mem_addr_D (core_dmem_addr), 
	.mem_wdata_D (core_dmem_wdata), 
	.mem_rdata_D (core_dmem_rdata), 

	//I-cache side
	.mem_addr_I (core_imem_addr), 
	.mem_rdata_I (core_imem_rdata), 
	.core_done (core_done),
	.cpu_halt (cpu_halt)
);

icache u_icache(
	.clk (clk), 
	.rst_n (rst_n),

	//core side
	.proc_req (icache_proc_req), 
	.proc_addr (core_imem_addr), 
	.proc_rdata (core_imem_rdata),
	.proc_ready (icache_proc_ready), 
	.proc_stall (icache_proc_stall),

	//memory side, first connect to internal 32-bit wires
	.mem_read (icache_mem_read), 
	.mem_write (icache_mem_write),
	.mem_addr (icache_mem_addr), 
	.mem_rdata (icache_mem_rdata),
	.mem_wdata (icache_mem_wdata), 
	.mem_ready (mem_ready_I)
);

dcache u_dcache(
	.clk (clk),
	.rst_n (rst_n),

	//core side
	.proc_read (core_dmem_read),
	.proc_write (core_dmem_write),
	.proc_addr (core_dmem_addr),
	.proc_rdata (core_dmem_rdata),
	.proc_wdata (core_dmem_wdata),
	.proc_ready (dcache_proc_ready),
	.proc_stall (dcache_proc_stall),

	//flush
	.flush (core_flush_r),
	.flush_done (dcache_flush_done),

	//memory side, first connect to internal 32-bit wires
	.mem_read (dcache_mem_read),
	.mem_write (dcache_mem_write),
	.mem_addr (dcache_mem_addr),
	.mem_rdata (dcache_mem_rdata),
	.mem_wdata (dcache_mem_wdata),
	.mem_ready (mem_ready_D)
);

endmodule
