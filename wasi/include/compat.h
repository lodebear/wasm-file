/* compat.h for WASI: declares the function of wasi/compat.c that has no POSIX
 * name. */
#ifndef LODEBEAR_WASI_COMPAT_H
#define LODEBEAR_WASI_COMPAT_H

#include <stddef.h>

/* Read the rest of a pipe into memory, after the bytes that were read before.
 * Then the descriptor works like that of a file. Returns the descriptor, or -1
 * with errno. */
int compat_pipe2file(int fd, const void *start, size_t size);

#endif
