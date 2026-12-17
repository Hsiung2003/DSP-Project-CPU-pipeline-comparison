########################################################
# TESTBED                                              #
########################################################
../00_TESTBED/testbench/Final_tb.v

########################################################
# Memory                                               #
########################################################
../00_MEMORY/slow_memory_random_latency.v
../00_MEMORY/slow_memory.v
../00_MEMORY/fast_memory.v

########################################################
# Flush Instruction Definition                         #
########################################################
../00_TESTBED/testbench/flush_inst_define.v

########################################################
# DUT                                                  #
########################################################
CHIP.v
core.v
ICache.v
DCache.v


########################################################
# Standard cell library                                #
########################################################
// -y /usr/cad/synopsys/synthesis/cur/dw/sim_ver +libext+.v
// +incdir+/usr/cad/synopsys/synthesis/cur/dw/sim_ver/+

########################################################
# Dump FSDB                                            #
########################################################
// +define+FSDB

########################################################
# Defines for debug                                    #
########################################################
// +define+CACHE_DEBUG


########################################################
# Pattern Definition                                   #
########################################################
+define+noHazard
//+define+hasHazard
// +define+BrPred
// +define+Scaling
// +define+compression
// +define+compression_uncompressed

// +define+QSort_uncompressed
// +define+QSort
// +define+Conv
// +define+Conv_uncompressed
// +define+Mul

// +define+LFSR_HIST
// +define+LFSR_HIST_short