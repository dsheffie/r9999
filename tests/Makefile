# Makefile for R4000 bare-metal test programs
# Target: big-endian MIPS-III ELF32 for the r9999 simulator

CROSS   := mips-linux-gnu
CC      := $(CROSS)-gcc
AS      := $(CROSS)-as
LD      := $(CROSS)-ld
OBJDUMP := $(CROSS)-objdump
OBJCOPY := $(CROSS)-objcopy

COMMON  := common
SIM     := ../ooo_core

# Flags common to C and assembly
ARCH    := -march=mips3 -mabi=32 -EB
NOABI   := -mno-abicalls -fno-pic -G 0

CFLAGS  := $(ARCH) $(NOABI) -O1 -nostdlib -nostartfiles -I$(COMMON) \
           -Wall -Wno-unused-function
ASFLAGS := $(ARCH) $(NOABI) -I$(COMMON)
LDFLAGS := -T $(COMMON)/link.ld -nostdlib -G 0 -static

STARTUP := $(COMMON)/crt0.o

# All test binaries
TESTS := hello/hello.elf \
         cp0/test_cp0.elf \
         tlb/test_tlb.elf \
         dside_tlb/test_dside_tlb.elf \
         dside_tlb/test_uncached_tlb_load.elf \
         memlat/l2lat.elf \
         except/test_except.elf \
         except/test_bgezall_ds_fault.elf \
         except/test_regimm_link.elf \
         except/test_likely_nullify.elf \
         except/test_after_ds_epc.elf \
         irqshadow/test_irq_shadow.elf \
         except/test_overflow.elf \
         except/test_traps.elf \
         except/test_ifetch_adel.elf \
         atomic/test_atomic.elf \
         unaligned/test_unaligned.elf \
         xtlb/test_xtlb64.elf \
         xtlb/test_xtlb32.elf \
         xtlb/test_xtlb_nested.elf \
         xtlb/test_eret.elf \
         xtlb/test_cache.elf \
         xtlb/test_prid.elf \
         cache/test_smc_hit.elf \
         cache/test_smc_index.elf \
         cache/test_inval_nowb.elf \
         cache/test_cache_priv.elf \
         cache/test_flush_full.elf \
         cache/test_flush_l2_full.elf \
         cache/test_l2_evict.elf \
         cache/test_l1i_probe.elf \
         cache/test_l1_synonym.elf \
         cache/test_uc_wb_alias.elf \
         cache/test_cache_oneline.elf \
         cache/test_index_oneline.elf \
         devregs/test_devregs.elf \
         addr64/test_badvaddr.elf

DISASMS := $(TESTS:.elf=.dis)

.PHONY: all clean run-hello run-cp0 run-tlb run-dside-tlb run-except run-unaligned run-xtlb run-cache run-overflow run-traps run-ifetch-adel run-atomic run-fpu

all: $(STARTUP) $(TESTS) $(DISASMS)

$(COMMON)/crt0.o: $(COMMON)/crt0.S $(COMMON)/sim.h
	$(CC) $(CFLAGS) -c $< -o $@

# -----------------------------------------------------------------------
# hello world
# -----------------------------------------------------------------------
hello/hello.elf: hello/hello.c $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -c hello/hello.c -o hello/hello.o
	$(LD) $(LDFLAGS) $(STARTUP) hello/hello.o -o $@

# -----------------------------------------------------------------------
# IRIX-boot device-register check (run via the Henry SoC harness for the
# RTL device models: henry_tb --kernel devregs/test_devregs.elf)
# -----------------------------------------------------------------------
devregs/test_devregs.elf: devregs/test_devregs.c $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -c devregs/test_devregs.c -o devregs/test_devregs.o
	$(LD) $(LDFLAGS) $(STARTUP) devregs/test_devregs.o -o $@

# -----------------------------------------------------------------------
# BadVAddr-on-64-bit-store regression (self-contained, own vectors, no crt0).
# Reproduces the IRIX-boot blocker: sdl/sd/sdr to a 64-bit kseg2 address must
# report BadVAddr = the store EA.  Run on the RTL via henry_tb, or co-sim:
#   ooo_core --file addr64/test_badvaddr.elf -c 1
# -----------------------------------------------------------------------
addr64/test_badvaddr.elf: addr64/test_badvaddr.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c addr64/test_badvaddr.S -o addr64/test_badvaddr.o
	$(LD) $(LDFLAGS) addr64/test_badvaddr.o -o $@

# -----------------------------------------------------------------------
# CP0 register access test
# -----------------------------------------------------------------------
cp0/test_cp0.elf: cp0/test_cp0.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cp0/test_cp0.S -o cp0/test_cp0.o
	$(LD) $(LDFLAGS) $(STARTUP) cp0/test_cp0.o -o $@

# -----------------------------------------------------------------------
# TLB instruction test (TLBWI / TLBR / TLBP)
# -----------------------------------------------------------------------
tlb/test_tlb.elf: tlb/test_tlb.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c tlb/test_tlb.S -o tlb/test_tlb.o
	$(LD) $(LDFLAGS) $(STARTUP) tlb/test_tlb.o -o $@

# -----------------------------------------------------------------------
# Exception / ERET test (self-contained: own vectors, no crt0)
# -----------------------------------------------------------------------
except/test_except.elf: except/test_except.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_except.S -o except/test_except.o
	$(LD) $(LDFLAGS) except/test_except.o -o $@

# REGIMM branch-and-link family: taken/not-taken, delay-slot execute-vs-nullify, link
except/test_regimm_link.elf: except/test_regimm_link.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_regimm_link.S -o except/test_regimm_link.o
	$(LD) $(LDFLAGS) except/test_regimm_link.o -o $@

except/test_after_ds_epc.elf: except/test_after_ds_epc.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_after_ds_epc.S -o except/test_after_ds_epc.o
	$(LD) $(LDFLAGS) except/test_after_ds_epc.o -o $@

# mtc0 Status[IE] interrupt shadow (R4K_HAZARD_BEHAV builds).  Self-contained (own
# vectors, no crt0), RTL-only: the TB holds ip2, which the ISS checker does not model.
irqshadow/test_irq_shadow.elf: irqshadow/test_irq_shadow.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c irqshadow/test_irq_shadow.S -o irqshadow/test_irq_shadow.o
	$(LD) $(LDFLAGS) irqshadow/test_irq_shadow.o -o $@

run-irqshadow: irqshadow/test_irq_shadow.elf
	cd .. && R9999_ASSERT_IP=2 R9999_ASSERT_CYCLE=0 $(SIM) --file tests/$< --checker false 2>&1

# bgezall whose delay slot takes a TLB refill: the target must not commit twice
except/test_likely_nullify.elf: except/test_likely_nullify.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_likely_nullify.S -o except/test_likely_nullify.o
	$(LD) $(LDFLAGS) except/test_likely_nullify.o -o $@

except/test_bgezall_ds_fault.elf: except/test_bgezall_ds_fault.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_bgezall_ds_fault.S -o except/test_bgezall_ds_fault.o
	$(LD) $(LDFLAGS) except/test_bgezall_ds_fault.o -o $@

except/test_overflow.elf: except/test_overflow.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_overflow.S -o except/test_overflow.o
	$(LD) $(LDFLAGS) except/test_overflow.o -o $@

atomic/test_atomic.elf: atomic/test_atomic.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c atomic/test_atomic.S -o atomic/test_atomic.o
	$(LD) $(LDFLAGS) $(STARTUP) atomic/test_atomic.o -o $@

atomic/test_ll_intervening.elf: atomic/test_ll_intervening.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c atomic/test_ll_intervening.S -o atomic/test_ll_intervening.o
	$(LD) $(LDFLAGS) $(STARTUP) atomic/test_ll_intervening.o -o $@

except/test_traps.elf: except/test_traps.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_traps.S -o except/test_traps.o
	$(LD) $(LDFLAGS) except/test_traps.o -o $@

except/test_ifetch_adel.elf: except/test_ifetch_adel.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_ifetch_adel.S -o except/test_ifetch_adel.o
	$(LD) $(LDFLAGS) except/test_ifetch_adel.o -o $@

# -----------------------------------------------------------------------
# Unaligned load test (lwl / lwr)
# -----------------------------------------------------------------------
unaligned/test_unaligned.elf: unaligned/test_unaligned.c $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -c unaligned/test_unaligned.c -o unaligned/test_unaligned.o
	$(LD) $(LDFLAGS) $(STARTUP) unaligned/test_unaligned.o -o $@

# -----------------------------------------------------------------------
# TLB-refill vs XTLB-refill vector test (self-contained: no crt0, own vectors)
#   64-bit variant faults in 64-bit mode -> must take the XTLB vector (0x080)
#   32-bit variant faults in 32-bit mode -> must take the TLB  vector (0x000)
# -----------------------------------------------------------------------
# MTC0 Index/EntryLo/PageMask is oldest_first, not serializing: wrong-path / delay-slot /
# branch-likely mtc0 + mtc0->tlbwi->tlbr ordering.  Self-contained; expect 'P' (-c 0 and -c 1).
tlb/test_mtc0_tlb_spec.elf: tlb/test_mtc0_tlb_spec.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c tlb/test_mtc0_tlb_spec.S -o tlb/test_mtc0_tlb_spec.o
	$(LD) $(LDFLAGS) tlb/test_mtc0_tlb_spec.o -o $@

# exception hammers (self-contained: own _start + vectors, no crt0)
exchammer/%.elf: exchammer/%.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c exchammer/$*.S -o exchammer/$*.o
	$(LD) $(LDFLAGS) exchammer/$*.o -o $@

xtlb/test_xtlb64.elf: xtlb/test_xtlb.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -DMODE64 -x assembler-with-cpp -c xtlb/test_xtlb.S -o xtlb/test_xtlb64.o
	$(LD) $(LDFLAGS) xtlb/test_xtlb64.o -o $@

# ENABLE_R10000 only (44-bit VAs): not in the default list -- on an R4400 build its
# second page is an Address Error by design
tlb/test_va44.elf: tlb/test_va44.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c tlb/test_va44.S -o tlb/test_va44.o
	$(LD) $(LDFLAGS) tlb/test_va44.o -o $@

xtlb/test_xtlb32.elf: xtlb/test_xtlb.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c xtlb/test_xtlb.S -o xtlb/test_xtlb32.o
	$(LD) $(LDFLAGS) xtlb/test_xtlb32.o -o $@

# Nested refill: EXL already set -> must fall through to the general vector.
xtlb/test_xtlb_nested.elf: xtlb/test_xtlb.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -DMODE_NESTED -x assembler-with-cpp -c xtlb/test_xtlb.S -o xtlb/test_xtlb_nested.o
	$(LD) $(LDFLAGS) xtlb/test_xtlb_nested.o -o $@

# EXL-based exception/ERET round trip (exception sets EXL; ERET clears it).
xtlb/test_eret.elf: xtlb/test_eret.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c xtlb/test_eret.S -o xtlb/test_eret.o
	$(LD) $(LDFLAGS) xtlb/test_eret.o -o $@

# CACHE instruction decoded as NOP (must not trap).
xtlb/test_cache.elf: xtlb/test_cache.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c xtlb/test_cache.S -o xtlb/test_cache.o
	$(LD) $(LDFLAGS) xtlb/test_cache.o -o $@

# PRId reads the R4000-family value and is read-only.
xtlb/test_prid.elf: xtlb/test_prid.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c xtlb/test_prid.S -o xtlb/test_prid.o
	$(LD) $(LDFLAGS) xtlb/test_prid.o -o $@

# -----------------------------------------------------------------------
# CACHE instruction coherence tests (tests/cache/)
#   smc_*  : self-modifying-code coherence -- co-sim safe (interp is coherent)
#   inval_nowb : D-Hit-Invalidate no-writeback -- RTL self-check ONLY (-c 0)
# -----------------------------------------------------------------------
cache/test_smc_hit.elf: cache/test_smc_hit.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_smc_hit.S -o cache/test_smc_hit.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_smc_hit.o -o $@

cache/test_smc_index.elf: cache/test_smc_index.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_smc_index.S -o cache/test_smc_index.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_smc_index.o -o $@

cache/test_inval_nowb.elf: cache/test_inval_nowb.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_inval_nowb.S -o cache/test_inval_nowb.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_inval_nowb.o -o $@

# CACHE decode tables (RTL-only, -c 0): the R4400 expectations, and -DR10K for an
# ENABLE_R10000 build of ooo_core.
cache/test_cache_act.elf: cache/test_cache_act.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_cache_act.S -o cache/test_cache_act.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_cache_act.o -o $@

cache/test_cache_act_r10k.elf: cache/test_cache_act.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -DR10K -x assembler-with-cpp -c cache/test_cache_act.S -o cache/test_cache_act_r10k.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_cache_act_r10k.o -o $@

# R10000 block CACHE ops (0x17/0x13/0x03): complete and retire once, in and out of
# delay slots; co-sim (--checker true).
cache/test_cache_blk.elf: cache/test_cache_blk.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_cache_blk.S -o cache/test_cache_blk.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_cache_blk.o -o $@

# R10000 block-op effects (L2 sequencer); RTL-only (-c 0), ENABLE_R10000 ooo_core.
cache/test_cache_blk_fx.elf: cache/test_cache_blk_fx.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_cache_blk_fx.S -o cache/test_cache_blk_fx.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_cache_blk_fx.o -o $@

cache/test_coherent_l1i.elf: cache/test_coherent_l1i.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_coherent_l1i.S -o cache/test_coherent_l1i.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_coherent_l1i.o -o $@

cache/test_cache_blk_ifx.elf: cache/test_cache_blk_ifx.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_cache_blk_ifx.S -o cache/test_cache_blk_ifx.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_cache_blk_ifx.o -o $@

cache/test_uc_l1d_alias.elf: cache/test_uc_l1d_alias.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_uc_l1d_alias.S -o cache/test_uc_l1d_alias.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_uc_l1d_alias.o -o $@

# R10000 TLBR keeps the architectural EntryLo; self-contained (own vectors), ENABLE_R10000.
tlb/test_tlbr_pfn.elf: tlb/test_tlbr_pfn.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c tlb/test_tlbr_pfn.S -o tlb/test_tlbr_pfn.o
	$(LD) $(LDFLAGS) tlb/test_tlbr_pfn.o -o $@

# user-mode CACHE -> CpU. Self-contained (own vectors, no crt0), RTL-only.
cache/test_cache_priv.elf: cache/test_cache_priv.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_cache_priv.S -o cache/test_cache_priv.o
	$(LD) $(LDFLAGS) cache/test_cache_priv.o -o $@

cache/test_flush_full.elf: cache/test_flush_full.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_flush_full.S -o cache/test_flush_full.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_flush_full.o -o $@

cache/test_flush_l2_full.elf: cache/test_flush_l2_full.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_flush_l2_full.S -o cache/test_flush_l2_full.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_flush_l2_full.o -o $@

cache/test_l2_evict.elf: cache/test_l2_evict.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_l2_evict.S -o cache/test_l2_evict.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_l2_evict.o -o $@

# VIPT synonym single-copy.  Only MEANINGFUL at LG_L1D_NUM_SETS > 8: at <=4KB both
# VAs pick the same set and it passes trivially.  See the header for the three
# configurations it is meant to distinguish.
cache/test_l1_synonym.elf: cache/test_l1_synonym.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_l1_synonym.S -o cache/test_l1_synonym.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_l1_synonym.o -o $@

cache/test_l1i_probe.elf: cache/test_l1i_probe.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_l1i_probe.S -o cache/test_l1i_probe.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_l1i_probe.o -o $@

cache/test_uc_wb_alias.elf: cache/test_uc_wb_alias.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_uc_wb_alias.S -o cache/test_uc_wb_alias.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_uc_wb_alias.o -o $@

# one CACHE op touches exactly its own 16B line (Config DB=0). Self-contained (own
# vectors, no crt0), RTL-only; oracle via ooo_core --memdump (see the .S headers).
cache/test_cache_oneline.elf: cache/test_cache_oneline.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_cache_oneline.S -o cache/test_cache_oneline.o
	$(LD) $(LDFLAGS) cache/test_cache_oneline.o -o $@

cache/test_index_oneline.elf: cache/test_index_oneline.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_index_oneline.S -o cache/test_index_oneline.o
	$(LD) $(LDFLAGS) cache/test_index_oneline.o -o $@

# Code-coherence tests run under the co-sim checker (RTL must match the
# coherent interpreter). inval_nowb is RTL-only (-c 0): the coherent interp
# cannot model dirty-discard, so it is NOT checker-compatible.
# NB: the binary lives at ../ooo_core relative to this dir; after `cd ..` it is
# ./ooo_core (the pre-existing run-* targets above use ../ooo_core post-cd and
# are broken -- run the sim from r9999/ by hand or via this target).
run-cache: cache/test_smc_hit.elf cache/test_smc_index.elf cache/test_inval_nowb.elf
	@echo "== SMC Hit-form (expect PASS; red = 'does not match') =="
	cd .. && ./ooo_core --file tests/cache/test_smc_hit.elf --checker true 2>&1 | grep -iE "PASS|FAIL|does not match"
	@echo "== SMC Index-form (expect PASS; red = 'does not match') =="
	cd .. && ./ooo_core --file tests/cache/test_smc_index.elf --checker true 2>&1 | grep -iE "PASS|FAIL|does not match"
	@echo "== D-Hit-Inval no-WB, RTL-only (expect PASS) =="
	cd .. && ./ooo_core --file tests/cache/test_inval_nowb.elf -c 0 2>&1 | grep -iE "PASS|FAIL|does not match"
	@echo "== user-mode CACHE -> CpU, RTL-only (expect PASS) =="
	cd .. && ./ooo_core --file tests/cache/test_cache_priv.elf -c 0 2>&1 | grep -iE "PASS|FAIL|does not match"

# -----------------------------------------------------------------------
# FP (COP1) directed tests — run under the co-sim checker (RTL must match
# the interpreter).  Each prints 'P' on the functional self-check; a co-sim
# divergence prints 'does not match'.
# -----------------------------------------------------------------------
# FP-exception tests are self-contained (own vectors, no crt0); specific rules win.
fpu/fp_fpe.elf: fpu/fp_fpe.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c fpu/fp_fpe.S -o fpu/fp_fpe.o
	$(LD) $(LDFLAGS) fpu/fp_fpe.o -o $@

fpu/fp_divsqrt.elf: fpu/fp_divsqrt.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c fpu/fp_divsqrt.S -o fpu/fp_divsqrt.o
	$(LD) $(LDFLAGS) fpu/fp_divsqrt.o -o $@

fpu/fp_cu1.elf: fpu/fp_cu1.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c fpu/fp_cu1.S -o fpu/fp_cu1.o
	$(LD) $(LDFLAGS) fpu/fp_cu1.o -o $@

fpu/fp_unimpl.elf: fpu/fp_unimpl.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c fpu/fp_unimpl.S -o fpu/fp_unimpl.o
	$(LD) $(LDFLAGS) fpu/fp_unimpl.o -o $@

fpu/fp_fr0.elf: fpu/fp_fr0.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c fpu/fp_fr0.S -o fpu/fp_fr0.o
	$(LD) $(LDFLAGS) fpu/fp_fr0.o -o $@

fpu/%.elf: fpu/%.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c fpu/$*.S -o fpu/$*.o
	$(LD) $(LDFLAGS) $(STARTUP) fpu/$*.o -o $@

run-fpu: fpu/fp_move.elf fpu/fp_load.elf fpu/fp_store.elf fpu/fp_sext.elf fpu/fp_cfc1.elf fpu/fp_dmove.elf fpu/fp_dldst.elf fpu/fp_arith.elf fpu/fp_arith_d.elf fpu/fp_cvt.elf fpu/fp_signop.elf fpu/fp_cmp.elf fpu/fp_cvtf.elf fpu/fp_cvtw.elf fpu/fp_cvtl.elf fpu/fp_cvtdw.elf fpu/fp_capacity.elf
	@for t in fp_move fp_load fp_store fp_sext fp_cfc1 fp_dmove fp_dldst fp_arith fp_arith_d fp_cvt fp_signop fp_cmp fp_cvtf fp_cvtw fp_cvtl fp_cvtdw fp_capacity; do \
	  echo "== fpu/$$t (co-sim; expect 'P' and no 'does not match') =="; \
	  ( cd .. && ./ooo_core --file tests/fpu/$$t.elf --checker true 2>&1 \
	      | grep -iE "does not match|FAIL" ) || echo "  ok (no divergence)"; \
	done

# FCSR.RM directed-rounding test: self-check only (the checker ignores FCSR.RM).
run-fpu-rm: fpu/fp_round.elf
	@echo "== fpu/fp_round (FCSR.RM self-check; expect 'P') =="
	cd .. && $(SIM) --file tests/fpu/fp_round.elf -c 0 2>&1 | grep -aoE '[PF]' | head -1

# int->double (cvt.d.w) leading-one exponent regression: (double)116 must be 116.0,
# not 4.0.  Guards the fpu_i2f find_lowest_set_bit -> count_leading_zeros fix (the
# IRIX-reconfigure FP hash-capacity crash).  Self-checking; expect 'P'.
run-fpu-i2f: fpu/fp_cvtdw.elf fpu/fp_capacity.elf
	@for t in fp_cvtdw fp_capacity; do \
	  echo "== fpu/$$t (cvt.d.w/i2f self-check; expect 'P') =="; \
	  $(SIM) --file fpu/$$t.elf -c 0 2>&1 | grep -aoE '[PF][0-9]?' | head -1; \
	done

# FP-exception (ExcCode 15) directed test: self-check only (the checker models
# neither FPE nor FCSR enables).
run-fpu-fpe: fpu/fp_fpe.elf
	@echo "== fpu/fp_fpe (FPE/ExcCode-15 self-check; expect 'P') =="
	$(SIM) --file fpu/fp_fpe.elf -c 0 2>/dev/null | grep -aoE '[PF]' | head -1

# DIV/SQRT punt-to-soft-float: each must fault E (ExcCode 15, Cause.E). -c0 only.
run-fpu-divsqrt: fpu/fp_divsqrt.elf
	@echo "== fpu/fp_divsqrt (div/sqrt -> FPE.E self-check; expect 'P') =="
	$(SIM) --file fpu/fp_divsqrt.elf -c 0 2>/dev/null | grep -aoE '[PF]' | head -1

# lazy-FPU CpU path: CP1 with CU1=0 -> ExcCode 11, Cause.CE=1. -c0 only.
run-fpu-cu1: fpu/fp_cu1.elf
	@echo "== fpu/fp_cu1 (CU1=0 -> CpU CE=1 self-check; expect 'P') =="
	$(SIM) --file fpu/fp_cu1.elf -c 0 2>/dev/null | grep -aoE '[PF]' | head -1

# MIPS IV ops: interp_mips --cpu r5000 executes them, the default R4400 traps (RI / FPE).
# Self-contained like fp_unimpl; reads PRId, so one ELF expects 'P' under both models.
fpu/fp_mips4.elf: fpu/fp_mips4.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c fpu/fp_mips4.S -o fpu/fp_mips4.o
	$(LD) $(LDFLAGS) fpu/fp_mips4.o -o $@

# FR=0 odd-register FP-compute -> Reserved Instruction. -c0 only.
run-fpu-unimpl: fpu/fp_unimpl.elf
	@echo "== fpu/fp_unimpl (unimpl COP1 -> FPE.E self-check; expect 'P') =="
	$(SIM) --file fpu/fp_unimpl.elf -c 0 2>/dev/null | grep -aoE '[PF]' | head -1

run-fpu-fr0: fpu/fp_fr0.elf
	@echo "== fpu/fp_fr0 (FR=0 odd-reg arith -> RI self-check; expect 'P') =="
	$(SIM) --file fpu/fp_fr0.elf -c 0 2>/dev/null | grep -aoE '[PF]' | head -1

# -----------------------------------------------------------------------
# Generic disassembly rule
# -----------------------------------------------------------------------
%.dis: %.elf
	$(OBJDUMP) -d $< > $@

# -----------------------------------------------------------------------
# Run targets (require ooo_core to be built in parent dir)
# -----------------------------------------------------------------------
run-hello: hello/hello.elf
	cd .. && $(SIM) --file tests/$< --checker true 2>&1

run-cp0: cp0/test_cp0.elf
	cd .. && $(SIM) --file tests/$< --checker true 2>&1

run-tlb: tlb/test_tlb.elf
	cd .. && $(SIM) --file tests/$< -c 0 2>&1

# -----------------------------------------------------------------------
# D-side TLB translation test
# -----------------------------------------------------------------------
dside_tlb/test_dside_tlb.elf: dside_tlb/test_dside_tlb.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c dside_tlb/test_dside_tlb.S -o dside_tlb/test_dside_tlb.o
	$(LD) $(LDFLAGS) $(STARTUP) dside_tlb/test_dside_tlb.o -o $@

run-dside-tlb: dside_tlb/test_dside_tlb.elf
	cd .. && $(SIM) --file tests/$< --checker true 2>&1

memlat/l2lat.elf: memlat/l2lat.c $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -c memlat/l2lat.c -o memlat/l2lat.o
	$(LD) $(LDFLAGS) $(STARTUP) memlat/l2lat.o -o memlat/l2lat.elf

dside_tlb/test_uncached_tlb_load.elf: dside_tlb/test_uncached_tlb_load.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c dside_tlb/test_uncached_tlb_load.S -o dside_tlb/test_uncached_tlb_load.o
	$(LD) $(LDFLAGS) $(STARTUP) dside_tlb/test_uncached_tlb_load.o -o $@

dside_tlb/test_vipt_alias.elf: dside_tlb/test_vipt_alias.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c dside_tlb/test_vipt_alias.S -o dside_tlb/test_vipt_alias.o
	$(LD) $(LDFLAGS) $(STARTUP) dside_tlb/test_vipt_alias.o -o $@

tlb/test_iside_alias.elf: tlb/test_iside_alias.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c tlb/test_iside_alias.S -o tlb/test_iside_alias.o
	$(LD) $(LDFLAGS) $(STARTUP) tlb/test_iside_alias.o -o $@

# 32-bit addressing mode sign-extends EA[31:0] (NT 3.1 TEB idiom: lui 0x8000; lw -0xb58)
tlb/test_sext32_kuseg.elf: tlb/test_sext32_kuseg.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c tlb/test_sext32_kuseg.S -o tlb/test_sext32_kuseg.o
	$(LD) $(LDFLAGS) $(STARTUP) tlb/test_sext32_kuseg.o -o $@

# VIPT L1 alias tests (D-side synonym + I-side false-hit).  Run at >=8KB L1 to
# actually exercise aliasing via a deliberately mis-colored TLB -- the 1:1-va2pa
# co-sim golden can't model that, so run -c 0 self-check and grep the console.
run-vipt-alias: dside_tlb/test_vipt_alias.elf tlb/test_iside_alias.elf
	cd .. && $(SIM) --file tests/dside_tlb/test_vipt_alias.elf -c 0 2>&1 | grep -aE "passed|FAIL" | head -1
	cd .. && $(SIM) --file tests/tlb/test_iside_alias.elf -c 0 2>&1 | grep -aE "alias OK|FAIL" | head -1

run-except: except/test_except.elf
	cd .. && $(SIM) --file tests/$< -c 0 2>&1

run-overflow: except/test_overflow.elf
	@echo "== add/addi/sub signed overflow, self-check (expect P) =="
	cd .. && $(SIM) --file tests/except/test_overflow.elf -c 0 2>&1 | grep -aoE '[PF]' | head -1
	@echo "== same under co-sim (expect no 'does not match') =="
	cd .. && $(SIM) --file tests/except/test_overflow.elf --checker true 2>&1 | grep -i 'does not match' || echo "  ok (no divergence)"

run-traps: except/test_traps.elf
	@echo "== traps + branch-and-link, self-check (expect P) =="
	cd .. && $(SIM) --file tests/except/test_traps.elf -c 0 2>&1 | grep -aoE '[PF]' | head -1
	@echo "== same under co-sim (expect no 'does not match') =="
	cd .. && $(SIM) --file tests/except/test_traps.elf --checker true 2>&1 | grep -i 'does not match' || echo "  ok (no divergence)"

run-ifetch-adel: except/test_ifetch_adel.elf
	@echo "== i-side fetch Address Error (OOR target), self-check (expect PASS) =="
	$(SIM) --file $< -c 0 2>&1 | grep -aiE 'PASS|FAIL' | head -1

run-atomic: atomic/test_atomic.elf
	@echo "== LL/SC + LLD/SCD round-trip, self-check (expect P) =="
	cd .. && $(SIM) --file tests/atomic/test_atomic.elf -c 0 2>&1 | grep -aoE '[PF]' | head -1
	@echo "== same under co-sim (expect no 'does not match') =="
	cd .. && $(SIM) --file tests/atomic/test_atomic.elf --checker true 2>&1 | grep -i 'does not match' || echo "  ok (no divergence)"

run-atomic-intervening: atomic/test_ll_intervening.elf
	@echo "== LL/SC intervening load/store breaks the link (expect P) =="
	cd .. && $(SIM) --file tests/atomic/test_ll_intervening.elf -c 0 2>&1 | grep -aoE '[PF]' | head -1
	@echo "== same under co-sim (expect no 'does not match') =="
	cd .. && $(SIM) --file tests/atomic/test_ll_intervening.elf --checker true 2>&1 | grep -i 'does not match' || echo "  ok (no divergence)"

run-unaligned: unaligned/test_unaligned.elf
	cd .. && $(SIM) --file tests/$< --checker true 2>&1

run-xtlb: xtlb/test_xtlb64.elf xtlb/test_xtlb32.elf xtlb/test_xtlb_nested.elf
	@echo "== 64-bit refill (expect VEC=XTLB) =="
	cd .. && $(SIM) --file tests/xtlb/test_xtlb64.elf -c 0 2>&1 | grep -E "VEC=|NO"
	@echo "== 32-bit refill (expect VEC=TLB) =="
	cd .. && $(SIM) --file tests/xtlb/test_xtlb32.elf -c 0 2>&1 | grep -E "VEC=|NO"
	@echo "== nested refill, EXL=1 (expect VEC=GEN) =="
	cd .. && $(SIM) --file tests/xtlb/test_xtlb_nested.elf -c 0 2>&1 | grep -E "VEC=|NO"
	@echo "== exception/ERET round trip (expect H1 R0) =="
	cd .. && $(SIM) --file tests/xtlb/test_eret.elf -c 0 2>&1 | grep -E "H|R"
	@echo "== CACHE decoded as NOP (expect CACHE-OK) =="
	cd .. && $(SIM) --file tests/xtlb/test_cache.elf -c 0 2>&1 | grep -E "CACHE"
	@echo "== PRId read-only R4000 value (expect PRID-OK) =="
	cd .. && $(SIM) --file tests/xtlb/test_prid.elf -c 0 2>&1 | grep -E "PRID"

run-all: run-hello run-cp0 run-tlb run-dside-tlb run-except run-unaligned

clean:
	rm -f $(COMMON)/crt0.o \
	      hello/hello.o hello/hello.elf hello/hello.dis \
	      cp0/test_cp0.o cp0/test_cp0.elf cp0/test_cp0.dis \
	      tlb/test_tlb.o tlb/test_tlb.elf tlb/test_tlb.dis \
	      dside_tlb/test_dside_tlb.o dside_tlb/test_dside_tlb.elf dside_tlb/test_dside_tlb.dis \
	      except/test_except.o except/test_except.elf except/test_except.dis \
	      unaligned/test_unaligned.o unaligned/test_unaligned.elf unaligned/test_unaligned.dis

atomic/test_ll_tight.elf: atomic/test_ll_tight.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c atomic/test_ll_tight.S -o atomic/test_ll_tight.o
	$(LD) $(LDFLAGS) $(STARTUP) atomic/test_ll_tight.o -o $@

atomic/test_ll_chain.elf: atomic/test_ll_chain.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c atomic/test_ll_chain.S -o atomic/test_ll_chain.o
	$(LD) $(LDFLAGS) $(STARTUP) atomic/test_ll_chain.o -o $@

atomic/test_ll_fwd.elf: atomic/test_ll_fwd.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c atomic/test_ll_fwd.S -o atomic/test_ll_fwd.o
	$(LD) $(LDFLAGS) $(STARTUP) atomic/test_ll_fwd.o -o $@

except/test_nested_epc.elf: except/test_nested_epc.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c except/test_nested_epc.S -o except/test_nested_epc.o
	$(LD) $(LDFLAGS) except/test_nested_epc.o -o $@

# cached accesses to I/O PA space (machine.vh IS_IO_PA): IP22 build, self-check (-c 0);
# run with --watch-va 0xffffffff9f000040 and expect no mem-fill of the wrong-path line
cache/test_io_cached_r4k.elf: cache/test_io_cached_r4k.S $(STARTUP) $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_io_cached_r4k.S -o cache/test_io_cached_r4k.o
	$(LD) $(LDFLAGS) $(STARTUP) cache/test_io_cached_r4k.o -o $@

# IP28 build (ENABLE_R10000): cached I/O access -> precise DBE; speculative -> none.
# Self-contained (own vectors), self-check (-c 0).
cache/test_io_cached_r10k.elf: cache/test_io_cached_r10k.S $(COMMON)/sim.h $(COMMON)/link.ld
	$(CC) $(CFLAGS) -x assembler-with-cpp -c cache/test_io_cached_r10k.S -o cache/test_io_cached_r10k.o
	$(LD) $(LDFLAGS) cache/test_io_cached_r10k.o -o $@
