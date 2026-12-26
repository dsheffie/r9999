UNAME_S = $(shell uname -s)

OBJ = top.o verilated.o verilated_vcd_c.o loadelf.o interpret.o disassemble.o helper.o saveState.o sparse_mem.o sgi_hpc.o sgi_mc.o sgi_scc.o sgi_scsi.o sgi_seeq.o sgi_ps2.o qcow2_reader.o sgi_shim.o

SV_SRC = core_l1d_l1i.sv core.sv exec.sv decode_mips.sv shiftregbit.sv shift_right.sv mul.sv fpu.sv fpu_add.sv fpu_mul.sv fpu_compare.sv fpu_f2i.sv fpu_i2f.sv fpu_f2f.sv fp_regfile.sv find_first_set.sv divider.sv nu_divider.sv uni_divider.sv l1d.sv l1i.sv machine.vh rob.vh uop.vh fp_compare.vh ram1r1w.sv ram2r1w.sv popcount.sv count_leading_zeros.sv unsigned_divider.sv fair_sched.sv ppa32.sv csa.sv rf4r2w.sv rf7r3w.sv reg_ram1rw.sv l2.sv mipsseg.sv tlb.sv vivt_key.sv predecode.sv

ifeq ($(UNAME_S),Linux)
	CXX = clang++-16 -flto
	MAKE = make
	VERILATOR_SRC = /home/dsheffie/local/share/verilator/include/verilated.cpp
	VERILATOR_VCD = /home/dsheffie/local/share/verilator/include/verilated_vcd_c.cpp
	VERILATOR_INC = /home/dsheffie/local/share/verilator/include
	VERILATOR_DPI_INC = /home/dsheffie/local/share/verilator/include/vltstd/
	VERILATOR = /home/dsheffie/local/bin/verilator
	EXTRA_LD = -lcapstone -lboost_program_options  -lboost_serialization
endif

ifeq ($(UNAME_S),FreeBSD)
	CXX = CC -march=native
	VERILATOR_SRC = /opt/local/share/verilator/include/verilated.cpp
	VERILATOR_INC = /opt/local/share/verilator/include
	VERILATOR_VCD = /opt/local/share/verilator/include/verilated_vcd_c.cpp
        EXTRA_LD = -L/usr/local/lib -lcapstone -lboost_program_options  -lboost_serialization
	MAKE = gmake
endif

ifeq ($(UNAME_S),Darwin)
	CXX = clang++ -I/opt/local/include -flto
	VERILATOR_SRC = /Users/dsheffie/local/share/verilator/include/verilated.cpp
	VERILATOR_INC = /Users/dsheffie/local/share/verilator/include
	VERILATOR_VCD = /Users/dsheffie/local/share/verilator/include/verilated_vcd_c.cpp
	VERILATOR_DPI_INC = /Users/dsheffie/local/share/verilator/include/vltstd/
	VERILATOR = /Users/dsheffie/local/bin/verilator
	EXTRA_LD = -L/opt/local/lib -lboost_program_options-mt -lboost_serialization-mt -lcapstone
endif


OPT = -O3 -g -std=c++14 #-fomit-frame-pointer
CXXFLAGS = -std=c++11 -g  $(OPT) -I$(VERILATOR_INC) -I$(VERILATOR_DPI_INC) #-DLINUX_SYSCALL_EMULATION=1
# EL=1: little-endian build (RTL +define+MIPS_EL, embedded ISS + ELF loader -DMIPS_EL).  make clean when switching.
ifeq ($(EL),1)
CXXFLAGS += -DMIPS_EL
VFLAGS_EXTRA += +define+MIPS_EL
endif
LIBS =  $(EXTRA_LD) -lpthread

# keep the C++ ISS/checker in step with machine.vh's CPU-model and MIPS IV knobs
# (ENABLE_R10000 implies ENABLE_MIPS4; interpret.hh derives N_TLB_ENTRIES from it)
ifneq ($(shell grep -c '^`define ENABLE_R10000' machine.vh),0)
CXXFLAGS += -DENABLE_R10000 -DENABLE_MIPS4
else ifneq ($(shell grep -c '^`define ENABLE_MIPS4' machine.vh),0)
CXXFLAGS += -DENABLE_MIPS4
endif
# those flags come from a grep, not an #include, and they change state_t's layout: every
# C++ object that uses state_t must rebuild when machine.vh does
$(filter-out verilated.o verilated_vcd_c.o,$(OBJ)): machine.vh

# TRACE=1: a --trace model, for top.cc's --vcd FILE --vcdstart CYCLE --vcdlen N
ifeq ($(TRACE),1)
CXXFLAGS += -DVM_TRACE=1
VFLAGS_EXTRA += --trace
endif

# STORE_CHECK=1: the co-sim store check (l1d.sv wr_log vs the ISS's store stream, top.cc)
ifeq ($(STORE_CHECK),1)
CXXFLAGS += -DSTORE_CHECK
VFLAGS_EXTRA += +define+ENABLE_STORE_CHECK
endif

DEP = $(OBJ:.o=.d)

EXE = ooo_core

.PHONY : all clean

all: $(EXE)

$(EXE) : $(OBJ) obj_dir/Vcore_l1d_l1i__ALL.a
	$(CXX) $(CXXFLAGS) $(OBJ) obj_dir/*.o $(LIBS) -o $(EXE)

top.o: top.cc obj_dir/Vcore_l1d_l1i__ALL.a
	$(CXX) -MMD $(CXXFLAGS) -Iobj_dir -c $< 

verilated.o: $(VERILATOR_SRC)
	$(CXX) -MMD $(CXXFLAGS) -c $< 

verilated_vcd_c.o: $(VERILATOR_VCD)
	$(CXX) -MMD $(CXXFLAGS) -c $< 

%.o: %.cc
	$(CXX) -MMD $(CXXFLAGS) -c $< 

obj_dir/Vcore_l1d_l1i__ALL.a : $(SV_SRC)
	$(VERILATOR) -cc core_l1d_l1i.sv +define+PIPETRACE +define+ENABLE_TLB_MIRROR $(VFLAGS_EXTRA)
	$(MAKE) OPT_FAST="-O3 -flto" -C obj_dir -f Vcore_l1d_l1i.mk

gen_html : gen_html.cc pipeline_record.hh
	$(CXX) -MMD $(CXXFLAGS) gen_html.cc $(LIBS) -o gen_html

-include $(DEP)



clean:
	rm -rf $(EXE) $(OBJ) $(DEP) obj_dir
