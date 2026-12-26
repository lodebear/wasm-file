/*
 * Corrections for libc functions whose answer file cannot use on WASI, and one
 * function for data from a pipe.
 *
 * A wrong answer from one of the libc functions gives no error: file only
 * recognizes less. The build script passes --wrap=read and so on to the linker:
 * calls to read() go to __wrap_read(), and __real_read() is the function in
 * libc.
 */

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "compat.h"

ssize_t __real_read(int fd, void *buf, size_t size);
ssize_t __real_pread(int fd, void *buf, size_t size, off_t offset);
ssize_t __real_write(int fd, const void *buf, size_t size);
off_t __real_lseek(int fd, off_t offset, int whence);
int __real_fstat(int fd, struct stat *st);

/* Data from a pipe. file reads the parts of an ELF program in any order. On
 * other systems it copies a pipe to a temporary file and deletes the name of
 * that file at once. The sandbox opens a file by its name for each access, so
 * keep the data in memory. There is only one such pipe: standard input. */

static struct {
	int fd;
	char *data;
	off_t size;
	off_t position;
} copy = {.fd = -1};

int compat_pipe2file(int fd, const void *start, size_t size) {
	size_t room = size + 65536;
	char *data = malloc(room);
	ssize_t count = 1;

	if (data == NULL)
		return -1;
	memcpy(data, start, size);
	while (count > 0) {
		if (size == room) {
			char *larger = realloc(data, room *= 2);

			if (larger == NULL)
				break;
			data = larger;
		}
		count = __real_read(fd, data + size, room - size);
		if (count > 0)
			size += count;
	}
	if (count != 0) {
		free(data);
		return -1;
	}
	copy.fd = fd;
	copy.data = data;
	copy.size = size;
	copy.position = 0;
	return fd;
}

static ssize_t read_copy(void *buf, size_t size, off_t offset) {
	if (offset >= copy.size)
		return 0;
	if ((off_t)size > copy.size - offset)
		size = copy.size - offset;
	memcpy(buf, copy.data + offset, size);
	return size;
}

off_t __wrap_lseek(int fd, off_t offset, int whence) {
	if (fd != copy.fd)
		return __real_lseek(fd, offset, whence);
	if (whence == SEEK_CUR)
		offset += copy.position;
	else if (whence == SEEK_END)
		offset += copy.size;
	if (offset < 0) {
		errno = EINVAL;
		return -1;
	}
	return copy.position = offset;
}

/* A read from a file. WASI returns only as much as the host gives for one
 * request, which is 4 KiB in the sandbox. file asks once for the first MiB of
 * a file, and once for the whole database. Ask again until the end of the file.
 * A pipe has no position: return what it has, as POSIX says. */
ssize_t __wrap_read(int fd, void *buf, size_t size) {
	size_t done = 0;
	ssize_t count;

	if (fd == copy.fd) {
		count = read_copy(buf, size, copy.position);
		copy.position += count;
		return count;
	}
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

	if (fd == copy.fd)
		return read_copy(buf, size, offset);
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

	if (result == 0 && fd == copy.fd) {
		st->st_mode = S_IFREG;
		st->st_size = copy.size;
	} else if (result == 0 && (st->st_mode & S_IFMT) == 0) {
		st->st_mode |= S_IFIFO;
	}
	return result;
}
