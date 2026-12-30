/* baremetal_bev.ld -- hello/baremetal.ld for the extirq/swirq/timer tests, which run
 * with Status.BEV=1: the general exception stub (.boot.exc) goes at 0xbfc00380, the
 * BEV=1 vector (core.sv: 0xbfc00200 | 0x180), not 0xbfc00180, where no exception lands. */

ENTRY(_start)
SEARCH_DIR(.)


SECTIONS
{
  . = 0xbfc00000;
  .boot : {
    KEEP(*(.boot.reset))
    . = 0x380;
    KEEP(*(.boot.exc))	    
  }

   . = 0x80020000;
   .text : {*(.text .text.*) }
   .rodata : {*(.rodata .rodata.*) }
   .data : {
   	 *(.data .data.*)
	 *(.sdata .sdata.*)
   }
   . = ALIGN(16);
   ._bss_start = .;
   .bss : {
      *(.bss .bss.*)
      *(.sbss .sbss.*)
      *(COMMON)
   }
   . = ALIGN(16);
   _end = .;
   
   /DISCARD/ : {
     *(.MIPS.abiflags)
     *(.reginfo)
     *(.gnu.attributes)
     *(.comment)
     *(.note .note.*)
     *(.pdr)
   }
}
