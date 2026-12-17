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

    // [Bench] cycles from reset release to end of program
    realtime t_rst_release;
    
    CHIP chip0(
        clk,
        rst_n);
       
    `ifdef SDF
        initial $sdf_annotate(`SDFFILE, chip0);
    `endif
    
    // Initialize the data memory
    initial begin
        $fsdbDumpfile("RISCV.fsdb");            
        $fsdbDumpvars(0,RISCV_tb,"+mda");

        $display("------------------------------------------------------------\n");
        $display("START!!! Simulation Start .....\n");
        $display("------------------------------------------------------------\n");
        
        clk = 1;
        rst_n = 1'b1;
        #(`CYCLE*2);
        #(0.1) rst_n = 1'b0;
        #(`CYCLE*2) rst_n = 1'b1;
        t_rst_release = $realtime;
        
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
        if (chip0.core0.mem_addr_I[6:2] >= eof) begin
            $display("[CYCLE]: %0d cycles from reset release to end (CYCLE = %0.2f ns, time = %0.2f ns)",
                     $rtoi(($realtime - t_rst_release) / `CYCLE), `CYCLE, $realtime - t_rst_release);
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
