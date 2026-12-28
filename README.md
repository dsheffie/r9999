# r9999
See https://dsheffie.github.io/henry-the-wannabe-ip22-soc/r9999-microarchitecture/#walking-the-pipeline for more details

## Acknowledgments

r9999 is our own design, but much of what it had to match came from other people's work:

- **MIPS documentation.** *MIPS R4000 Microprocessor User's Manual*, Second Edition (Joe Heinrich,
  MIPS Technologies, 1994) and *MIPS R10000 Microprocessor User's Manual*, Version 2.0 (MIPS Technologies,
  1996) define the architecture and were the uarch reference.
- **SGI documentation.** The *MC Chip Specification* and *HPC3 Chip Specification*, released by
  Silicon Graphics; our copies came from https://bukosek.si/hardware/collection/sgi-indy.html.
- **Sail CHERI-MIPS model** (University of Cambridge and SRI International): architectural ground truth for
  TLB, exception and instruction semantics.
- **cheritest** (the BERI/CHERI project, University of Cambridge and SRI International): the test suite under
  `tests/cheri`, used under its own license (see `tests/cheri/CHERITEST_LICENSE`).
- **MAME**: its SGI Indy/Indigo2 drivers (Ryan Holtz) were the golden reference for the IP22 platform the
  core boots on, and `sgi_newport.hh` is a condensed port of its Newport model (Ryan Holtz, BSD-3).
- **IRIS** (Dominik Behr), the Rust Indy emulator: behaviour reference for several devices; the IP28 EEPROM
  model in `sgi_hpc.cc` is ported from it (BSD-3).
- **Linux/MIPS and NetBSD/sgimips**: the IP22/IP28 kernel ports (David S. Miller, Ralf Baechle,
  Ladislav Michl, Andrew R. Baker, Thomas Bogendoerfer, Peter Fuerst and others) documented the
  register-level behaviour the OSes expect.
- **Berkeley SoftFloat and TestFloat** (John R. Hauser): the reference and test oracle for the FPU.
- **Tools:** Verilator, sv2v (Zachary Snow), capstone, Yosys.
- `hello/printf.c` is Marco Paland's printf (MIT) and `hello/arith64.c` is arith64 (public domain).
