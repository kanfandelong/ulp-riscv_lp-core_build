config = {
    'toolchain_subdir': 'esp-15.2.0_20251204',
    'idf_path': r'D:\Espressif\v6.0.2\esp-idf',

    # ========== 通用包含路径（增量方式） ==========
    'include_paths': {
        # 默认基础列表（包含所有通用目录）
        'default': [
            '{sdk_root}/ulp/ulp_common/include',
            '{sdk_root}/riscv/include',
            '{sdk_root}/soc/include',
            '{sdk_root}/soc/{chip}/include',
            '{sdk_root}/soc/{chip}/register',            # 默认寄存器目录
            '{sdk_root}/hal/include',
            '{sdk_root}/hal/{chip}/include',
            '{sdk_root}/hal/platform_port/include',
            '{sdk_root}/esp_hal_gpio/include',
            '{sdk_root}/esp_hal_gpio/{chip}/include',
            '{sdk_root}/esp_hal_ana_conv/include',
            '{sdk_root}/esp_hal_ana_conv/{chip}/include',
            '{sdk_root}/esp_hal_i2c/include',
            '{sdk_root}/esp_hal_i2c/{chip}/include',
            '{sdk_root}/esp_hal_uart/include',
            '{sdk_root}/esp_hal_uart/{chip}/include',
            '{sdk_root}/esp_hal_rtc_timer/include',
            '{sdk_root}/esp_hal_rtc_timer/{chip}/include',
            '{sdk_root}/esp_hal_clock/include',
            '{sdk_root}/esp_hal_clock/{chip}/include',
            '{sdk_root}/esp_hal_pmu/include',
            '{sdk_root}/esp_hal_pmu/{chip}/include',
            '{sdk_root}/esp_hal_i2s/include',
            '{sdk_root}/esp_hal_i2s/{chip}/include',
            '{sdk_root}/esp_common/include',
            '{sdk_root}/esp_rom/include',
            '{sdk_root}/esp_rom/{chip}',
            '{sdk_root}/esp_rom/{chip}/include',
            '{sdk_root}/esp_rom/{chip}/include/{chip}',
            '{sdk_root}/esp_driver_uart/include',
            '{sdk_root}/esp_driver_i2s/include',
            '{sdk_root}/esp_hw_support/include',
            '{sdk_root}/esp_hw_support/port/{chip}/include',
            '{sdk_root}/esp_adc/include',
            '{sdk_root}/esp_adc/{chip}/include',
            '{sdk_root}/log/include',
            '{project_root}/include',
        ],
        # ESP32-P4 增量：添加硬件版本子目录
        'esp32p4_add': [
            '{sdk_root}/esp_hal_touch_sens/include',
            '{sdk_root}/esp_hal_touch_sens/{chip}/include',
            '{sdk_root}/soc/{chip}/register/hw_ver{hw_ver}',
        ],
        # ESP32-P4 增量：移除不需要的目录
        'esp32p4_sub': [
            '{sdk_root}/soc/{chip}/register',            # 被 hw_ver 替换
        ],
        'esp32s3_add': [
            '{sdk_root}/esp_hal_touch_sens/include',
            '{sdk_root}/esp_hal_touch_sens/{chip}/include',
        ],
        'esp32s2_add': [
            '{sdk_root}/esp_hal_touch_sens/include',
            '{sdk_root}/esp_hal_touch_sens/{chip}/include',
        ],
    },

    # ========== ULP 核心头文件（按 ULP 类型） ==========
    'ulp_include_paths': {
        'riscv': {
            'default': [
                '{sdk_root}/ulp/ulp_riscv/include',
                '{sdk_root}/ulp/ulp_riscv/ulp_core/include',
                '{sdk_root}/ulp/ulp_riscv/shared/include',
            ],
        },
        'lp_core': {
            'default': [
                '{sdk_root}/ulp/lp_core/lp_core/include',
                '{sdk_root}/ulp/lp_core/shared/include',
            ],
        }
    },

    # ========== SDK 核心源文件 ==========
    'sdk_core_sources': {
        'riscv': [
            '{sdk_root}/ulp/ulp_riscv/ulp_core/start.S',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_vectors.S',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_adc.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_lock.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_uart.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_print.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_i2c.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_utils.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_touch.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_gpio.c',
            '{sdk_root}/ulp/ulp_riscv/ulp_core/ulp_riscv_interrupt.c',
        ],
        'lp_core': {
            'default': [
                '{sdk_root}/ulp/lp_core/lp_core/start.S',
                '{sdk_root}/ulp/lp_core/lp_core/vector.S',
                '{sdk_root}/ulp/lp_core/lp_core/port/{chip}/vector_table.S',
                '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_memory_shared.c',
                '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_lp_uart_shared.c',
                '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_lp_timer_shared.c',
                '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_lp_adc_shared.c',
                '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_critical_section_shared.c',
                '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_lp_vad_shared.c',   # 新增
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_startup.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_utils.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_uart.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_print.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_panic.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_interrupt.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_i2c.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_spi.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_ubsan.c',
                '{sdk_root}/ulp/lp_core/lp_core/lp_core_mailbox.c',           # 新增
                '{sdk_root}/ulp/lp_core/lp_core/port/lp_core_mailbox_impl_sw.c',
                # UART 源文件路径更新
                '{sdk_root}/esp_hal_uart/uart_hal_iram.c',
                '{sdk_root}/esp_hal_uart/uart_hal.c',
                # 新增 UART 唤醒
                '{sdk_root}/esp_driver_uart/src/uart_wakeup.c',
            ],
            'esp32p4_add': [
                '{sdk_root}/ulp/lp_core/lp_core/port/lp_core_mailbox_impl_hw.c',
            ],
            # 如果有需要移除的默认路径（例如默认的 register），可添加 sub
            'esp32p4_sub': [
                '{sdk_root}/ulp/lp_core/lp_core/port/lp_core_mailbox_impl_sw.c',
            ]
        }
    },

    # ========== 链接脚本搜索路径 ==========
    'ld_template_search': [
        '{project_root}/sdk/ld',
        '{sdk_root}/ulp/ld',
    ],
    'periph_ld_search': [
        '{project_root}/sdk/ld',
        '{sdk_root}/ulp/ld',
        '{sdk_root}/soc/{chip}/ld'
    ],
    'rom_ld_search': [
        '{sdk_root}/esp_rom/{chip}/ld'
    ],

    'extra_compile_flags': '',
    'extra_link_flags': '',
    'preprocessor_defs': '',    
    
    'ld_include': {
        'default': [
            '{sdk_root}/esp_common/include',
            '{sdk_root}/soc/{chip}/register',
            '{sdk_root}/soc/{chip}/include',
        ],
        'last': ['{sdk_root}/esp_system/ld'],
        # ESP32-P4 额外添加硬件版本相关路径
        'esp32p4_add': [
            '{sdk_root}/soc/{chip}/register/hw_ver{hw_ver}',
        ],
        # 如果有需要移除的默认路径（例如默认的 register），可添加 sub
        'esp32p4_sub': [
            '{sdk_root}/soc/{chip}/register',
        ]
    },

    'mapgen_path': 'components/ulp/esp32ulp_mapgen.py',
}