#ifndef GMF_STUB_STRING_H
#define GMF_STUB_STRING_H
char *strncpy(char *dst, const char *src, unsigned long n);
unsigned long strlen(const char *s);
int strncmp(const char *a, const char *b, unsigned long n);
int strcmp(const char *a, const char *b);
char *strchr(const char *s, int c);
char *strstr(const char *h, const char *n);
void *memcpy(void *dst, const void *src, unsigned long n);
#endif
