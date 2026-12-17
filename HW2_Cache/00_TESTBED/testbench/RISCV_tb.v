// The testbench feeds initial instruction and data and checks the result of data memory.d

`timescale 1 ns/1 ps

`include "../00_TESTBED/testbench/tb_define.v"
`include "../00_TESTBED/testbench/pat_define.v"

module RISCV_tb;
    reg         clk;
    reg         rst_n;
    
    reg  [31:0] golden [0:31];


    integer i;
    integer eof;
    reg eof_find;
    integer error_num;
    
    CHIP chip0(
        clk,
        rst_n);
       
    `ifdef SDF
        initial $sdf_annotate(`SDFFILE, chip0);
    `endif
    
    `ifndef SDF
    integer cycles, retired, ia, ih, da, dh, istall, dstall;
    always @(posedge clk) begin
        if (!rst_n) begin
            cycles <= 0; retired <= 0;
            ia <= 0; ih <= 0; da <= 0; dh <= 0;
            istall <= 0; dstall <= 0;
        end else begin
            cycles <= cycles + 1;
            if (chip0.core0.state == 3'd4 && !chip0.core0.waiting)
                retired <= retired + 1;
            if (chip0.req_I && chip0.ic0.state == 0) begin
                ia <= ia + 1;
                if (chip0.ic0.hit) ih <= ih + 1;
            end
            if ((chip0.read_D || chip0.mem_wen_D) && chip0.dc0.state == 0) begin
                da <= da + 1;
                if (chip0.dc0.hit) dh <= dh + 1;
            end
            if (chip0.req_I && !chip0.ready_I) istall <= istall + 1;
            if ((chip0.read_D || chip0.mem_wen_D) && !chip0.ready_D) dstall <= dstall + 1;
        end
    end
    `endif

    // Initialize the data memory
    initial begin
        `ifdef FSDB
        $fsdbDumpfile("RISCV.fsdb");            
        $fsdbDumpvars(0,RISCV_tb,"+mda");
        `endif

        $display("------------------------------------------------------------\n");
        $display("START!!! Simulation Start .....\n");
        $display("------------------------------------------------------------\n");
        
        eof = 32;
        clk = 1;
        eof_find = 0;
        rst_n = 1'b1;
        #(`CYCLE*2);
        #(0.1) rst_n = 1'b0;
        #(`CYCLE*2) rst_n = 1'b1;
        
        for (i=0; i<32; i=i+1) chip0.mem_D.mem[i] = 32'h00_00_00_00; // reset data in mem_D
        $readmemh (`DMEM_INIT, chip0.mem_D.mem);                        // initialize data in mem_D
        for (i=0; i<32; i=i+1) golden[i] = 32'h00_00_00_00;
        $readmemh (`GOLDEN , golden);                     // answer lists
        $readmemh (`IMEM_INIT, chip0.mem_I.mem);                        // initialize data in mem_I
        eof_find = 0;
        for (i=0; i<32; i=i+1) begin
            if (chip0.mem_I.mem[i] === 32'bx) begin
                if (eof_find == 0) begin
                    eof_find = 1;
                    eof = i;
                end
                chip0.mem_I.mem[i] = 32'h33_00_00_00;
            end
        end

        #(`CYCLE*`MAX_CYCLES);
        $display("============================================================\n");
        $display("Simulation time is longer than expected.");
        $display("The test result is .....FAIL :(\n");
        $display("============================================================\n");
        $finish;
    end

    always @(negedge clk) begin
        if (rst_n && eof_find && chip0.core0.mem_addr_I[6:2] >= eof) begin
            `ifndef SDF
            $display("cycles=%0d retired=%0d CPI=%0.3f", cycles, retired, 1.0*cycles/retired);
            $display("I hits/accesses=%0d/%0d stalls=%0d", ih, ia, istall);
            $display("D hits/accesses=%0d/%0d stalls=%0d", dh, da, dstall);
            if (cycles != 1 + 4*retired + istall + dstall) begin
                $display("FAIL cycle accounting"); $finish;
            end
            `endif
            error_num = 0;
            for (i=0; i<32; i=i+1) begin
                if (chip0.mem_D.mem[i] !== golden[i]) begin
                    if (error_num == 0)
                        $display("Error!");
                    error_num = error_num + 1;
                    $display("  Addr = 0x%2h  Correct ans: 0x%h  Your ans: 0x%h", 4*i, golden[i], chip0.mem_D.mem[i]);
                end
            end
            if (error_num > 0) begin
                $display(" ");
                $display("============================================================\n");
                $display("There are total %4d errors in the data memory", error_num);
                $display("The test result is .....FAIL :(\n");
                $display("============================================================\n");
            end
            else begin
                $display("============================================================\n");
                $display("Success!");
                $display("The test result is .....PASS :)\n");
                $display("============================================================\n");
            end
            $finish;
        end
    end
        
    always #(`CYCLE*0.5) clk = ~clk;
        
endmodule
