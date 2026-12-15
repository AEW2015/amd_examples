/* MicroBlaze V classroom exercise. Only the transmit FIFO receives MMIO writes. */
#include <stdint.h>

#define READ32(addr) (*(volatile const uint32_t *)(uintptr_t)(addr))
#define TX_FIFO      (*(volatile uint32_t *)(uintptr_t)(UART_BASE + 4u))
#define TX_FULL      (1u << 3)

static int send_byte(char ch)
{
    for (unsigned poll = 0; poll < 100000u; ++poll) {
        if ((READ32(UART_BASE + 8u) & TX_FULL) == 0) {
            TX_FIFO = (uint8_t)ch;
            __asm__ volatile ("fence iorw, iorw" ::: "memory");
            return 1;
        }
    }
    return 0;
}

int main(void)
{
    static const char hex[] = "0123456789ABCDEF";
    unsigned previous = READ32(GPIO_BASE) & 255u;  /* Channel 1, eight inputs. */
    for (unsigned poll = 0; poll < 128u; ++poll) {
        unsigned sample = READ32(GPIO_BASE) & 255u;
        if (sample == previous) {
            for (const char *p = "GPIO=0x"; *p; ++p)
                if (!send_byte(*p))
                    return 1;
            if (!send_byte(hex[sample >> 4]) || !send_byte(hex[sample & 15u]) ||
                !send_byte('\r') || !send_byte('\n'))
                return 1;
            return 0;
        }
        previous = sample;
    }
    return 2;  /* No equal adjacent samples. */
}
