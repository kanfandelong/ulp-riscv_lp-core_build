/*
 * Minimal ULP-RISC-V example.
 *
 * SPDX-License-Identifier: Apache-2.0
 *
 * Every time the ULP core is started it increments "wakeup_count" and samples
 * the level of BUTTON_GPIO.  After WAKEUPS_PER_WAKE starts the main CPU is
 * woken up.
 *
 * "wakeup_count" and "button_level" are plain globals: they live in RTC memory,
 * so they keep their value between wakeups, and esp32ulp_mapgen.py exports them
 * to the main program as ulp_wakeup_count / ulp_button_level
 * (see build/ulp-riscv.h and build/ulp-riscv.ld).
 */

#include "sdkconfig.h"

#if !CONFIG_ULP_COPROC_TYPE_RISCV
#error "This example targets ULP-RISC-V (esp32s2 / esp32s3). For LP core use the ulp_lp_core_* API."
#endif

#include <stdint.h>

#include "ulp_riscv.h"
#include "ulp_riscv_gpio.h"
#include "ulp_riscv_utils.h"

#define BUTTON_GPIO       0
#define WAKEUPS_PER_WAKE  5

uint32_t wakeup_count;
uint32_t button_level;

int main(void)
{
    wakeup_count++;

    ulp_riscv_gpio_input_enable(BUTTON_GPIO);
    button_level = ulp_riscv_gpio_get_level(BUTTON_GPIO);

    if (wakeup_count >= WAKEUPS_PER_WAKE) {
        wakeup_count = 0;
        ulp_riscv_wakeup_main_processor();
    }

    ulp_riscv_halt();
    return 0;
}
