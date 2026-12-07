#ifndef GMF_STUB_SIGNAL_H
#define GMF_STUB_SIGNAL_H
typedef void (*sighandler_t)(int);
#define SIGSEGV 11
#define SIGBUS 10
#define SIGABRT 6
#define SIGILL 4
#define SIGFPE 8
#define SIGTRAP 5
#define SIG_DFL ((sighandler_t)0)
sighandler_t signal(int sig, sighandler_t handler);
int raise(int sig);
#endif
