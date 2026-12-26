/*
 * Corrections for libc functions whose answer file cannot use on WASI.
 *
 * A wrong answer from one of the libc functions gives no error: file only
 * recognizes less. The build script passes --wrap=read and so on to the linker:
 * calls to read() go to __wrap_read(), and __real_read() is the function in
 * libc.
 */

#include <sys/stat.h>
#include <unistd.h>

ssize_t __real_read(int fd, void *buf, size_t size);
ssize_t __real_pread(int fd, void *buf, size_t size, off_t offset);
ssize_t __real_write(int fd, const void *buf, size_t size);
int __real_fstat(int fd, struct stat *st);

/* A read from a file. WASI returns only as much as the host gives for one
 * request, which is 4 KiB in the sandbox. file asks once for the first MiB of
 * a file, and once for the whole database. Ask again until the end of the file.
 * A pipe has no position: return what it has, as POSIX says. */
ssize_t __wrap_read(int fd, void *buf, size_t size) {
	size_t done = 0;
	ssize_t count;

	do {
		count = __real_read(fd, (char *)buf + done, size - done);
		if (count > 0)
			done += count;
	} while (count > 0 && done < size && lseek(fd, 0, SEEK_CUR) != -1);
	return done > 0 ? (ssize_t)done : count;
}

/* A read at a position. file asks once for the end of a file, up to 1 MiB, and
 * does not look at the count. */
ssize_t __wrap_pread(int fd, void *buf, size_t size, off_t offset) {
	size_t done = 0;
	ssize_t count;

	do {
		count = __real_pread(fd, (char *)buf + done, size - done, offset + done);
		if (count > 0)
			done += count;
	} while (count > 0 && done < size);
	return done > 0 ? (ssize_t)done : count;
}

/* A write. file writes all entries of a new database at once and reports an
 * error when the host takes only a part of them. */
ssize_t __wrap_write(int fd, const void *buf, size_t size) {
	size_t done = 0;
	ssize_t count;

	do {
		count = __real_write(fd, (const char *)buf + done, size - done);
		if (count > 0)
			done += count;
	} while (count > 0 && done < size);
	return done > 0 ? (ssize_t)done : count;
}

/* WASI does not tell the type of a standard stream. file reads a pipe to its
 * end, but takes only the first piece from a stream of unknown type. */
int __wrap_fstat(int fd, struct stat *st) {
	int result = __real_fstat(fd, st);

	if (result == 0 && (st->st_mode & S_IFMT) == 0)
		st->st_mode |= S_IFIFO;
	return result;
}
