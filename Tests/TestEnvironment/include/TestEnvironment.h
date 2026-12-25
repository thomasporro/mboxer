#include <time.h>

/// Processor seconds this thread has used: what a speed limit should measure, since other programs don't change it.
static inline double threadSeconds(void) { return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) / 1e9; }
