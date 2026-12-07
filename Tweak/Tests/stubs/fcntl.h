#ifndef GMF_STUB_FCNTL_H
#define GMF_STUB_FCNTL_H
#define O_WRONLY 1
#define O_CREAT 512
#define O_TRUNC 1024
int open(const char *path, int oflag, ...);
#endif
