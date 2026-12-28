
#include <sys/time.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/stat.h>

#define UNW_LOCAL_ONLY
#include <libunwind.h>
#include <cxxabi.h>

#ifdef __amd64__
#include <x86intrin.h>
#endif

#include "helper.hh"
#include "interpret.hh"
#include "disassemble.hh"


#ifdef __amd64__
 __attribute__ ((target ("sse4.2")))
uint32_t update_crc(uint32_t crc, uint8_t *buf, size_t len) {
  uint32_t c = crc;
  for(size_t n=0;n<len;n++) {
    c = _mm_crc32_u8(c, buf[n]);
  }
  return c;
 }
 __attribute__ ((target ("default")))
uint32_t update_crc(uint32_t crc, uint8_t *buf, size_t len) {
  /* http://stackoverflow.com/questions/29174349/mm-crc32-u8-gives-different-result-than-reference-code */
  static const uint32_t POLY = 0x82f63b78;
  uint32_t c = crc;
  for(size_t n=0;n<len;n++) {
    uint8_t b = buf[n];
    c ^= b;
    for(int k = 0; k < 8; k++) {
      c = c & 1 ? (c>>1) ^ POLY : c>>1;
    }
  }
  return c;
}
#else
uint32_t update_crc(uint32_t crc, uint8_t *buf, size_t len) {
  /* http://stackoverflow.com/questions/29174349/mm-crc32-u8-gives-different-result-than-reference-code */
  static const uint32_t POLY = 0x82f63b78;
  uint32_t c = crc;
  for(size_t n=0;n<len;n++) {
    uint8_t b = buf[n];
    c ^= b;
    for(int k = 0; k < 8; k++) {
      c = c & 1 ? (c>>1) ^ POLY : c>>1;
    }
  }
  return c;
}
#endif


uint32_t crc32(uint8_t *buf, size_t len) {
  return update_crc(~0x0, buf, len) ^ (~0x0);
}


double timestamp() {
  struct timeval t;
  gettimeofday(&t,nullptr);
  return t.tv_sec + 1e-6*t.tv_usec;
}

void dbt_backtrace() {
#if 0
  unw_cursor_t cursor;
  unw_context_t context;
  
  // Initialize cursor to current frame for local unwinding.
  unw_getcontext(&context);
  unw_init_local(&cursor, &context);
  
  // Unwind frames one by one, going up the frame stack.
  while (unw_step(&cursor) > 0) {
    unw_word_t offset, pc;
    unw_get_reg(&cursor, UNW_REG_IP, &pc);
    if (pc == 0) {
      break;
    }
    std::printf("0x%lx:", pc);

    char sym[256];
    if (unw_get_proc_name(&cursor, sym, sizeof(sym), &offset) == 0) {
      char* nameptr = sym;
      int status;
      char* demangled = abi::__cxa_demangle(sym, nullptr, nullptr, &status);
      if (status == 0) {
        nameptr = demangled;
      }
      std::printf(" (%s+0x%lx)\n", nameptr, offset);
      std::free(demangled);
    }
    else {
      std::printf(" -- error: unable to obtain symbol name for this frame\n");
    }
  }
#endif
}
