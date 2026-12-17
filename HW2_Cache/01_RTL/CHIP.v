module CHIP(input clk, input rst_n);
    wire req_I, ready_I, read_D, mem_wen_D, ready_D;
    wire [31:0] mem_addr_I, mem_rdata_I, mem_addr_D, mem_wdata_D, mem_rdata_D;
    wire ir, iw, idone, dr, dw, ddone;
    wire [31:4] ia, da;
    wire [127:0] iq, idata, dq, ddata;
    wire [4:0] iaddr, daddr;
    wire [31:0] iword, dword, i_in, d_in;
    wire iwen, dwen;

    core core0(
        .clk(clk), .rst_n(rst_n),
        .req_I(req_I), .ready_I(ready_I), .mem_addr_I(mem_addr_I), .mem_rdata_I(mem_rdata_I),
        .read_D(read_D), .ready_D(ready_D), .mem_wen_D(mem_wen_D),
        .mem_addr_D(mem_addr_D), .mem_wdata_D(mem_wdata_D), .mem_rdata_D(mem_rdata_D)
    );
    icache ic0(
        .clk(clk), .rst_n(rst_n), .proc_req(req_I), .proc_addr(mem_addr_I),
        .proc_rdata(mem_rdata_I), .proc_ready(ready_I), .proc_stall(),
        .mem_read(ir), .mem_write(iw), .mem_addr(ia), .mem_ready(idone),
        .mem_rdata(iq), .mem_wdata(idata)
    );
    dcache dc0(
        .clk(clk), .rst_n(rst_n), .proc_read(read_D), .proc_write(mem_wen_D),
        .proc_addr(mem_addr_D), .proc_wdata(mem_wdata_D), .proc_rdata(mem_rdata_D),
        .proc_ready(ready_D), .proc_stall(), .flush(1'b0), .flush_done(),
        .mem_read(dr), .mem_write(dw), .mem_addr(da), .mem_ready(ddone),
        .mem_rdata(dq), .mem_wdata(ddata)
    );
    line_adapter ib(
        .clk(clk), .rst_n(rst_n), .rd(ir), .wr(iw), .line_addr(ia),
        .line_in(idata), .line_out(iq), .ready(idone),
        .wen(iwen), .addr(iaddr), .wdata(i_in), .rdata(iword)
    );
    line_adapter db(
        .clk(clk), .rst_n(rst_n), .rd(dr), .wr(dw), .line_addr(da),
        .line_in(ddata), .line_out(dq), .ready(ddone),
        .wen(dwen), .addr(daddr), .wdata(d_in), .rdata(dword)
    );
    memory mem_I(.clk(clk), .wen(iwen), .a(iaddr), .d(i_in), .q(iword));
    memory mem_D(.clk(clk), .wen(dwen), .a(daddr), .d(d_in), .q(dword));
endmodule
