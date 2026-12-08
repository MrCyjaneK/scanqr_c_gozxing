//go:build ignore

/* Link unit for the Apple dylib.

   `go build -buildmode=c-shared` is not supported for GOOS=ios, so each
   slice is a c-archive. This file is the object clang needs to emit a
   dylib; the Makefile force-loads the archive so Go's runtime
   constructors are included, not only the exports referenced here.
*/
#include "simple.h"

__attribute__((used)) static const void *scanqr_simple_keep[] = {
    (void *)SCANQRC_simple_init,
    (void *)SCANQRC_simple_qr_detect,
    (void *)SCANQRC_simple_qr_free,
    (void *)SCANQRC_simple_shutdown,
};
