/*
 * Minimal newlib system-call stubs for the STM32F103 bare-metal build.
 *
 * This project is an STM32Cube/HAL project, so printf() retargeting is done
 * differently from the ARMCC build:
 *   - ARMCC uses fputc() (already implemented in BSP/src/bsp_uart.c);
 *   - newlib-nano (GNU) goes printf -> _write_r -> _write(), so _write() has
 *     to exist. It is implemented here with direct USART1 register access to
 *     avoid pulling HAL into the syscall layer.
 *
 * Everything else exists only to satisfy symbols that newlib's printf/exit
 * paths reference; there is no filesystem and no process model here.
 */
#include <sys/stat.h>
#include <sys/types.h>
#include <errno.h>
#include <stdint.h>

#include "stm32f1xx.h"

/* printf -> _write_r -> _write -> USART1 (polling, same port as the AT CLI). */
int _write(int fd, const void *buf, size_t len)
{
    const uint8_t *p = (const uint8_t *) buf;
    size_t i;

    (void) fd;
    for (i = 0; i < len; i++) {
        while ((USART1->SR & USART_SR_TXE) == 0u) {
        }
        USART1->DR = (uint8_t) p[i];
    }
    while ((USART1->SR & USART_SR_TC) == 0u) {
    }
    return (int) len;
}

int _close(int fd)
{
    (void) fd;
    return -1;
}

int _fstat(int fd, struct stat *st)
{
    (void) fd;
    if (st != 0) {
        st->st_mode = S_IFCHR;
    }
    return 0;
}

int _isatty(int fd)
{
    (void) fd;
    return 1;
}

int _lseek(int fd, off_t offset, int whence)
{
    (void) fd;
    (void) offset;
    (void) whence;
    return 0;
}

int _read(int fd, void *buf, size_t len)
{
    (void) fd;
    (void) buf;
    (void) len;
    return 0;
}

int _getpid(void)
{
    return 1;
}

int _kill(int pid, int sig)
{
    (void) pid;
    (void) sig;
    errno = EINVAL;
    return -1;
}

void _exit(int status)
{
    (void) status;
    while (1) {
        __asm volatile ("wfi");
    }
}

/* crti/crtn equivalents: the ST GCC startup calls __libc_init_array(), which
 * calls _init()/_fini() and walks .init_array/.fini_array. A bare-metal build
 * has no crti.o/crtn.o, so provide real (Thumb) no-op functions here. */
void _init(void)
{
}

void _fini(void)
{
}

/* _sbrk is required as soon as anything in newlib touches malloc/free. */
extern char end;            /* provided by the linker script */
static char *heap_end = 0;

void *_sbrk(ptrdiff_t incr)
{
    extern char _estack;    /* top of RAM, from the linker script */
    char *prev;

    if (heap_end == 0) {
        heap_end = &end;
    }
    prev = heap_end;

    if (heap_end + incr > &_estack) {
        errno = ENOMEM;
        return (void *) -1;
    }
    heap_end += incr;
    return (void *) prev;
}
