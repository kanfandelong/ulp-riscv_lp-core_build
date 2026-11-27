import os
import sys
import json
import time
import importlib.util
from SCons.Action import Action

_start_time = time.time()

def print_elapsed():
    elapsed = time.time() - _start_time
    try:
        from SCons.Script import GetBuildFailures
        failures = GetBuildFailures()
        status = "FAILURE" if failures else "SUCCESS"
    except ImportError:
        status = "SUCCESS"

    color = "\033[92m" if status == "SUCCESS" else "\033[91m"
    reset = "\033[0m"
    print(f"[{color}{status}{reset}] Took {elapsed:.2f} seconds")

# ========== 命令行参数 ==========
TARGET_CHIP = ARGUMENTS.get('CHIP', 'esp32s3')
SDK_VERSION = ARGUMENTS.get('SDK_VERSION', 'v5.5.4')
VERBOSE = ARGUMENTS.get('VERBOSE', '0') == '1'
ULP_APP_NAME = ARGUMENTS.get('APPNAME', 'ulp-riscv')
print(f"Building for target chip: {TARGET_CHIP}, SDK version: {SDK_VERSION}")

HW_VERSION = None
if TARGET_CHIP == 'esp32p4':
    HW_VERSION = ARGUMENTS.get('HW_VERSION', '3')
    print(f"ESP32-P4 hardware version: {HW_VERSION}")

PROJECT_ROOT = os.getcwd()

# ---------- 根据 HW_VERSION 定义宏 ----------
if TARGET_CHIP == 'esp32p4':
    if HW_VERSION == '1':
        version_def = "-DCONFIG_ESP32P4_SELECTS_REV_LESS_V3=1 -DCONFIG_ESP_REV_MIN_FULL=100"
    else:
        version_def = "-DCONFIG_ESP32P4_SELECTS_REV_LESS_V3=0 -DCONFIG_ESP_REV_MIN_FULL=300"
else:
    version_def = ""

# ========== 默认配置（后备） ==========
DEFAULT_CONFIG = {
    'toolchain_subdir': None,
    'idf_path': '',
    # 通用包含路径（支持增量配置）
    'include_paths': {
        'default': [
            '{sdk_root}/ulp/ulp_common/include',
            '{sdk_root}/riscv/include',
            '{sdk_root}/soc/include',
            '{sdk_root}/soc/{chip}/include',
            '{sdk_root}/soc/{chip}/register',
            '{sdk_root}/hal/include',
            '{sdk_root}/hal/{chip}/include',
            '{sdk_root}/hal/platform_port/include',
            '{sdk_root}/esp_common/include',
            '{sdk_root}/esp_rom/include',
            '{sdk_root}/esp_rom/{chip}',
            '{sdk_root}/esp_rom/{chip}/include',
            '{sdk_root}/esp_rom/{chip}/include/{chip}',
            '{sdk_root}/esp_driver_uart/include',
            '{sdk_root}/esp_adc/include',
            '{sdk_root}/esp_adc/{chip}/include',
            '{sdk_root}/esp_hw_support/include',
            '{sdk_root}/esp_hw_support/port/{chip}/include',
            '{project_root}/include',
        ]
    },
    # ULP 核心头文件路径（按 ULP 类型，也支持增量）
    'ulp_include_paths': {
        'riscv': {
            'default': [
                '{sdk_root}/ulp/ulp_riscv/include',
                '{sdk_root}/ulp/ulp_riscv/ulp_core/include',
                '{sdk_root}/ulp/ulp_riscv/shared/include',
            ]
        },
        'lp_core': {
            'default': [
                '{sdk_root}/ulp/lp_core/lp_core/include',
                '{sdk_root}/ulp/lp_core/shared/include',
            ]
        }
    },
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
        'lp_core': [
            '{sdk_root}/ulp/lp_core/lp_core/start.S',
            '{sdk_root}/ulp/lp_core/lp_core/vector.S',
            '{sdk_root}/ulp/lp_core/lp_core/port/{chip}/vector_table.S',
            '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_memory_shared.c',
            '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_lp_uart_shared.c',
            '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_lp_timer_shared.c',
            '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_lp_adc_shared.c',
            '{sdk_root}/ulp/lp_core/shared/ulp_lp_core_critical_section_shared.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_startup.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_utils.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_uart.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_print.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_panic.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_interrupt.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_i2c.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_spi.c',
            '{sdk_root}/ulp/lp_core/lp_core/lp_core_ubsan.c',
            '{sdk_root}/hal/uart_hal_iram.c',
            '{sdk_root}/hal/uart_hal.c',
        ]
    },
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
    'mapgen_path': 'components/ulp/esp32ulp_mapgen.py',
}

# ========== 加载配置文件 ==========
def load_sdk_config(sdk_version):
    config_path = os.path.join(PROJECT_ROOT, 'sdkconfig', f'{sdk_version}.py')
    if not os.path.exists(config_path):
        print(f"警告: 未找到 SDK 版本 {sdk_version} 的配置文件，使用内置默认值")
        return {}
    spec = importlib.util.spec_from_file_location(f"sdkconfig_{sdk_version}", config_path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return getattr(module, 'config', {})

user_config = load_sdk_config(SDK_VERSION)
config = DEFAULT_CONFIG.copy()
config.update(user_config)

# ========== 工具链路径 ==========
TOOLCHAIN_SUBDIR = config.get('toolchain_subdir')
if not TOOLCHAIN_SUBDIR:
    TOOLCHAIN_MAP = {
        'v5.5.4': 'esp-14.2.0_20260121',
        'v6.0.2': 'esp-15.2.0_20251204',
    }
    TOOLCHAIN_SUBDIR = TOOLCHAIN_MAP.get(SDK_VERSION)
    if not TOOLCHAIN_SUBDIR:
        print(f"错误: 未找到工具链子目录")
        sys.exit(1)

SDK_ROOT = os.path.join(PROJECT_ROOT, "sdk", SDK_VERSION)
if not os.path.exists(SDK_ROOT):
    print(f"ERROR: SDK 路径不存在: {SDK_ROOT}")
    sys.exit(1)

TOOLCHAIN_BASE = os.path.join(PROJECT_ROOT, "riscv32-esp-elf")
TOOLCHAIN_PATH = os.path.join(TOOLCHAIN_BASE, TOOLCHAIN_SUBDIR, "riscv32-esp-elf", "bin")
if not os.path.exists(TOOLCHAIN_PATH):
    print(f"ERROR: 工具链路径不存在: {TOOLCHAIN_PATH}")
    sys.exit(1)

gcc_exe = os.path.join(TOOLCHAIN_PATH, "riscv32-esp-elf-gcc")
if sys.platform == 'win32':
    gcc_exe += '.exe'
if not os.path.exists(gcc_exe):
    print(f"ERROR: 找不到 riscv32-esp-elf-gcc")
    sys.exit(1)

IDF_PATH = config.get('idf_path', '')
if IDF_PATH and not os.path.exists(IDF_PATH):
    print(f"警告: IDF 路径不存在: {IDF_PATH}")

# ========== 辅助函数 ==========
def resolve_path(path, sdk_root=SDK_ROOT, project_root=PROJECT_ROOT,
                 chip=TARGET_CHIP, hw_ver=HW_VERSION):
    path = path.replace('{sdk_root}', sdk_root)
    path = path.replace('{project_root}', project_root)
    path = path.replace('{chip}', chip)
    if hw_ver is not None:
        path = path.replace('{hw_ver}', hw_ver)
    else:
        path = path.replace('{hw_ver}', '')
    return os.path.normpath(path)

def resolve_list(path_config, **kwargs):
    """
    解析路径配置，支持：
    - 列表：直接解析每个路径
    - 字典：
        - 若有键等于 TARGET_CHIP，则使用该全量列表
        - 否则取 'default' 作为基础
        - 若有 '{chip}_add'，追加路径
        - 若有 '{chip}_sub'，移除路径
    """
    chip = kwargs.get('chip', TARGET_CHIP)
    if isinstance(path_config, list):
        return [resolve_path(p, **kwargs) for p in path_config]
    elif isinstance(path_config, dict):
        # 优先全量覆盖
        if chip in path_config:
            base_list = path_config[chip]
        else:
            base_list = path_config.get('default', [])
        # 复制基础列表并解析
        result = [resolve_path(p, **kwargs) for p in base_list]
        # 应用 add
        add_key = f'{chip}_add'
        if add_key in path_config:
            add_paths = [resolve_path(p, **kwargs) for p in path_config[add_key]]
            result.extend(add_paths)
        # 应用 sub（移除）
        sub_key = f'{chip}_sub'
        if sub_key in path_config:
            sub_paths = [resolve_path(p, **kwargs) for p in path_config[sub_key]]
            result = [p for p in result if p not in sub_paths]
        return result
    else:
        return []

# ========== 判断 ULP 类型 ==========
def get_ulp_type(chip):
    riscv_chips = ['esp32s2', 'esp32s3']
    lp_core_chips = ['esp32c6', 'esp32h2', 'esp32p4', 'esp32c5', 'esp32c61', 'esp32s31']
    if chip in riscv_chips:
        return 'riscv'
    elif chip in lp_core_chips:
        return 'lp_core'
    else:
        print(f"警告: 芯片 {chip} 的 ULP 类型未知，默认使用 riscv")
        return 'riscv'

ULP_TYPE = get_ulp_type(TARGET_CHIP)
print(f"ULP 类型: {ULP_TYPE}")

# ========== 构建包含路径 ==========
# 通用包含路径（支持增量）
include_raw = config.get('include_paths', {})
include_paths = resolve_list(include_raw, chip=TARGET_CHIP, hw_ver=HW_VERSION)
# ULP 核心包含路径（按 ULP 类型，同样支持增量）
ulp_include_raw = config.get('ulp_include_paths', {}).get(ULP_TYPE, [])
ulp_include_paths = resolve_list(ulp_include_raw, chip=TARGET_CHIP, hw_ver=HW_VERSION)

# 合并
include_paths.extend(ulp_include_paths)
# 确保项目根目录在包含路径中（用于 sdkconfig.h）
if PROJECT_ROOT not in include_paths:
    include_paths.append(PROJECT_ROOT)

SRC_DIR = os.path.join(PROJECT_ROOT, "src")


if SRC_DIR not in include_paths:
    include_paths.append(SRC_DIR)

# 去重并检查存在性
seen = set()
include_paths = [p for p in include_paths if p and os.path.exists(p) and not (p in seen or seen.add(p))]
if not include_paths:
    print("警告: 未找到任何有效的包含目录")
include_flags = ' '.join([f'-I{p}' for p in include_paths])

# ========== 收集用户源码 ==========
def collect_sources(src_dir, extensions=('.c', '.S', '.s')):
    sources = []
    for root, _, files in os.walk(src_dir):
        for f in files:
            if f.endswith(extensions):
                sources.append(os.path.join(root, f))
    return sources

user_sources = collect_sources(SRC_DIR)
if not user_sources:
    print("警告: src 目录下没有找到任何 .c/.S/.s 源文件")

# ========== SDK 核心源文件 ==========
sdk_sources_raw = config.get('sdk_core_sources', {}).get(ULP_TYPE, [])
sdk_sources = resolve_list(sdk_sources_raw, chip=TARGET_CHIP, hw_ver=HW_VERSION)
sdk_sources = [p for p in sdk_sources if os.path.exists(p)]
if not sdk_sources:
    print("警告: 未找到任何 SDK 核心源文件")

all_sources = user_sources + sdk_sources

# ========== 生成 sdkconfig.h ==========
target_upper = TARGET_CHIP.upper()

# ---------- 解析函数 ----------
def parse_sdkconfig_file(filepath):
    """解析 CONFIG_XXX=value 格式的配置文件"""
    config = {}
    if not os.path.isfile(filepath):
        return config
    with open(filepath, 'r', encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            if '=' in line and line.startswith('CONFIG_'):
                key, value = line.split('=', 1)
                config[key] = value
    return config

def parse_header_file(filepath):
    """解析 #define CONFIG_XXX value 格式的头文件"""
    config = {}
    if not os.path.isfile(filepath):
        return config
    with open(filepath, 'r', encoding='utf-8') as f:
        for line in f:
            line = line.strip()
            if not line or not line.startswith('#define'):
                continue
            parts = line.split(maxsplit=2)
            if len(parts) >= 3 and parts[1].startswith('CONFIG_'):
                key = parts[1]
                value = parts[2]
                config[key] = value
    return config

def parse_header_string(content):
    """解析多行头文件格式的字符串"""
    config = {}
    for line in content.strip().splitlines():
        line = line.strip()
        if not line or not line.startswith('#define'):
            continue
        parts = line.split(maxsplit=2)
        if len(parts) >= 3 and parts[1].startswith('CONFIG_'):
            key = parts[1]
            value = parts[2]
            config[key] = value
    return config

# ---------- 优先级合并 ----------
merged_config = {}

# 1. 基础配置（硬编码，最低优先级）
sdkconfig_content = f"""
#define CONFIG_ULP_COPROC_ENABLED 1
#define CONFIG_ULP_COPROC_TYPE_LP_CORE 1
#define CONFIG_ULP_COPROC_RESERVE_MEM 6144
#define CONFIG_ULP_SHARED_MEM 0x10
#define CONFIG_ULP_NORESET_UNDER_DEBUG 1

#define CONFIG_ULP_RISCV_UART_BAUDRATE 115200
#define CONFIG_ULP_RISCV_I2C_RW_TIMEOUT 500

#define CONFIG_SOC_LP_TIMER_SUPPORTED 1
#define CONFIG_SOC_LP_AON_SUPPORTED 1
#define CONFIG_SOC_LP_PERIPHERALS_SUPPORTED 1
#define CONFIG_SOC_LP_I2C_SUPPORTED 1
#define CONFIG_SOC_ULP_LP_UART_SUPPORTED 1

#define CONFIG_LOG_VERSION_1 1
#define CONFIG_LOG_VERSION 1
#define CONFIG_LOG_DEFAULT_LEVEL_ERROR 1
#define CONFIG_LOG_DEFAULT_LEVEL 1
#define CONFIG_LOG_MAXIMUM_EQUALS_DEFAULT 1
#define CONFIG_LOG_MAXIMUM_LEVEL 1
#define CONFIG_LOG_DYNAMIC_LEVEL_CONTROL 1
#define CONFIG_LOG_TAG_LEVEL_IMPL_CACHE_AND_LINKED_LIST 1
#define CONFIG_LOG_TAG_LEVEL_CACHE_BINARY_MIN_HEAP 1
#define CONFIG_LOG_TAG_LEVEL_IMPL_CACHE_SIZE 31
#define CONFIG_LOG_TIMESTAMP_SOURCE_RTOS 1
#define CONFIG_LOG_MODE_TEXT_EN 1
#define CONFIG_LOG_MODE_TEXT 1
#define CONFIG_LOG_IN_IRAM 1

#define CONFIG_IDF_TARGET_{target_upper} 1
#define CONFIG_IDF_TARGET "{target_upper}"
"""
merged_config.update(parse_header_string(sdkconfig_content))

# 2. 全局默认配置（sdkconfig.defaults）
defaults_path = os.path.join(PROJECT_ROOT, 'sdkconfig.defaults')
if os.path.isfile(defaults_path):
    merged_config.update(parse_sdkconfig_file(defaults_path))

# 3. 芯片特定默认（sdkconfig.defaults.{TARGET_CHIP}）
chip_defaults_path = os.path.join(PROJECT_ROOT, f'sdkconfig.defaults.{target_upper}')
if os.path.isfile(chip_defaults_path):
    merged_config.update(parse_sdkconfig_file(chip_defaults_path))

# 4. 用户配置（二选一：sdkconfig 或 sdkconfig.h.defaults）
sdkconfig_path = os.path.join(PROJECT_ROOT, 'sdkconfig')
header_defaults_path = os.path.join(PROJECT_ROOT, 'sdkconfig.h.defaults')

has_sdkconfig = os.path.isfile(sdkconfig_path)
has_header_defaults = os.path.isfile(header_defaults_path)

if has_sdkconfig and has_header_defaults:
    raise RuntimeError(
        "Both 'sdkconfig' and 'sdkconfig.h.defaults' exist. "
        "Please remove one of them."
    )
elif has_sdkconfig:
    merged_config.update(parse_sdkconfig_file(sdkconfig_path))
elif has_header_defaults:
    merged_config.update(parse_header_file(header_defaults_path))

# ---------- 生成 sdkconfig.h ----------
output_path = os.path.join(PROJECT_ROOT, 'sdkconfig.h')
with open(output_path, 'w', encoding='utf-8') as f:
    f.write('// Auto-generated sdkconfig.h - DO NOT EDIT\n\n')
    for key in sorted(merged_config.keys()):
        value = merged_config[key]
        f.write(f'#define {key} {value}\n')

# ========== SCons 环境 ==========
env = Environment(ENV=os.environ, tools=['gcc', 'gnulink', 'ar'])

def find_tool(name):
    exe = os.path.join(TOOLCHAIN_PATH, name)
    if sys.platform == 'win32':
        exe += '.exe'
    return exe if os.path.exists(exe) else name

env.Replace(
    CC=find_tool("riscv32-esp-elf-gcc"),
    AS=find_tool("riscv32-esp-elf-gcc"),
    OBJCOPY=find_tool("riscv32-esp-elf-objcopy"),
    READELF=find_tool("riscv32-esp-elf-readelf"),
    PYTHON="python"
)

SIZE = find_tool("riscv32-esp-elf-size")
env['SIZE'] = SIZE
env['PROJECT_ROOT'] = PROJECT_ROOT
env['CCCOM'] = '$CC -c -o $TARGET $CFLAGS $CCFLAGS $_CPPDEFFLAGS $_CPPINCFLAGS $SOURCES'
env['SHCCCOM'] = '$SHCC -c -o $TARGET $SHCFLAGS $SHCCFLAGS $_CPPDEFFLAGS $_CPPINCFLAGS $SOURCES'
env['LINKCOM'] = '$LINK -o $TARGET $LINKFLAGS $SOURCES $_LIBDIRFLAGS $_LIBFLAGS'
env['CCCOMSTR'] = "Compiling $TARGET"
env['ASCOMSTR'] = "Assembling $TARGET"
env['LINKCOMSTR'] = "Linking $TARGET"
env['OBJCOPYCOMSTR'] = "Generating binary $TARGET"

# ========== 编译标志 ==========
if ULP_TYPE == 'riscv':
    MARCH = 'rv32imc_zicsr_zifencei'
else:
    MARCH = 'rv32imac_zicsr_zifencei'

common_flags = f"-march={MARCH} -mdiv -Os -fdata-sections -ffunction-sections -nostdlib -std=gnu11"
if version_def:
    common_flags += f" {version_def}"
common_flags += f" {config.get('extra_compile_flags', '')}"

link_flags = f"-march={MARCH} -nostartfiles -Wl,--gc-sections -Wl,--no-warn-rwx-segments -Wl,--undefined=reset_vector -Wl,-e,reset_vector"
link_flags += f" {config.get('extra_link_flags', '')}"

preprocessor_defs = config.get('preprocessor_defs', '')

# ========== 构建目录 ==========
BUILD_DIR = os.path.join(PROJECT_ROOT, "build")
OBJ_DIR = os.path.join(BUILD_DIR, "obj")
SDK_OBJ_DIR = os.path.join(BUILD_DIR, "sdk", "ulp_riscv" if ULP_TYPE == 'riscv' else "lp_core")
for d in [BUILD_DIR, OBJ_DIR, SDK_OBJ_DIR]:
    os.makedirs(d, exist_ok=True)

# ========== 编译 ==========
compile_entries = []

def record_compilation(target, source, command, cwd=None):
    compile_entries.append({
        "directory": cwd or PROJECT_ROOT,
        "command": command,
        "file": str(source),
        "output": str(target)
    })

objects = []
for src in all_sources:
    if not os.path.exists(src):
        continue
    if os.path.commonpath([src, SRC_DIR]) == SRC_DIR:
        rel_path = os.path.relpath(src, PROJECT_ROOT)
        obj_rel = os.path.splitext(rel_path)[0] + '.obj'
        obj_path = os.path.join(OBJ_DIR, obj_rel)
    else:
        base = os.path.basename(src)
        if src.endswith('.c'):
            obj_name = base.replace('.c', '.obj')
        elif src.endswith('.S'):
            obj_name = base.replace('.S', '.obj')
        else:
            obj_name = base + '.obj'
        obj_path = os.path.join(SDK_OBJ_DIR, obj_name)

    os.makedirs(os.path.dirname(obj_path), exist_ok=True)
    obj_path_str = str(obj_path)
    src_str = str(src)

    if src.endswith('.S'):
        obj_cmd = f"{env['CC']} -x assembler-with-cpp -c -o {obj_path_str} {common_flags} {include_flags} -DIS_ULP_COCPU -DULP_RISCV_REGISTER_OPS {preprocessor_defs} {src_str}"
    else:
        obj_cmd = f"{env['CC']} -c -o {obj_path_str} {common_flags} {include_flags} -DIS_ULP_COCPU -DULP_RISCV_REGISTER_OPS {preprocessor_defs} {src_str}"

    record_compilation(obj_path_str, src_str, obj_cmd)
    obj = env.Command(target=obj_path, source=src, action=Action(obj_cmd, obj_cmd if VERBOSE else f"Compiling {obj_path_str}"))
    objects.append(obj)

# ========== 链接脚本 ==========

def find_ld_file(dirs, ulp_type):
    """在文件夹列表中查找对应 ULP 类型的 .ld 文件"""
    if ulp_type == 'riscv':
        filename = 'ulp_riscv.ld'
    else:  # lp_core
        filename = 'lp_core_riscv.ld'
    for d in dirs:
        resolved = resolve_path(d, chip=TARGET_CHIP, hw_ver=HW_VERSION)
        full = os.path.join(resolved, filename)
        if os.path.exists(full):
            return full
    return None

ld_template_search = config.get('ld_template_search', [])
# 若配置中未定义，使用默认文件夹列表（内置）
if not ld_template_search:
    ld_template_search = [
        os.path.join(PROJECT_ROOT, 'sdk', 'ld'),
        os.path.join(SDK_ROOT, 'ulp', 'ld'),
    ]
# 追加 IDF 路径（如果存在）
if IDF_PATH:
    idf_ld_dir = os.path.join(IDF_PATH, 'components', 'ulp', 'ld')
    if os.path.exists(idf_ld_dir):
        ld_template_search.append(idf_ld_dir)

ld_template = find_ld_file(ld_template_search, ULP_TYPE)
if not ld_template:
    print(f"错误: 在以下文件夹中找不到链接脚本模板: {ld_template_search}")
    sys.exit(1)
print(f"使用链接脚本模板: {ld_template}")

periph_name = f"{TARGET_CHIP}.peripherals.ld"
periph_search = config.get('periph_ld_search', [])
periph_ld = None
for d in periph_search:
    resolved = resolve_path(d, chip=TARGET_CHIP, hw_ver=HW_VERSION)
    full = os.path.join(resolved, periph_name)
    if os.path.exists(full):
        periph_ld = full
        break
if periph_ld:
    print(f"添加外设链接脚本: {periph_ld}")
else:
    print(f"警告: 找不到外设链接脚本 {periph_name}")

extra_lds = []
if ULP_TYPE == 'lp_core':
    if TARGET_CHIP == 'esp32p4':
        rom_base = f"{TARGET_CHIP}lp.rom"
    else:
        rom_base = f"{TARGET_CHIP}.rom"
    rom_files = [f"{rom_base}.ld", f"{rom_base}.newlib.ld", f"{rom_base}.version.ld", f"{rom_base}.api.ld"]
    rom_search = config.get('rom_ld_search', [])
    for fname in rom_files:
        found = None
        for d in rom_search:
            resolved = resolve_path(d, chip=TARGET_CHIP, hw_ver=HW_VERSION)
            full = os.path.join(resolved, fname)
            if os.path.exists(full):
                found = full
                break
        if found:
            extra_lds.append(found)
            print(f"添加 ROM 链接脚本: {found}")
        else:
            print(f"警告: ROM 链接脚本 {fname} 未找到")

preprocessor_defs_for_ld = f"-D__ASSEMBLER__ -E -P -xc {version_def} {config.get('preprocessor_defs', '')}"

ld_include_raw = config.get('ld_include', [])
if isinstance(ld_include_raw, str):
    # 兼容旧配置：直接作为字符串，替换占位符
    ld_include = ld_include_raw
    ld_include = ld_include.replace('{chip}', TARGET_CHIP)
    if HW_VERSION is not None:
        ld_include = ld_include.replace('{hw_ver}', HW_VERSION)
    ld_include = ld_include.replace('{sdk_root}', SDK_ROOT)
    ld_include = ld_include.replace('{project_root}', PROJECT_ROOT)
else:
    # 支持字典（同 include_paths 的解析方式），并额外支持 'last' 键作为最后追加
    ld_paths = []
    # 解析常规部分（default、{chip}、{chip}_add、{chip}_sub）
    base_paths = resolve_list(ld_include_raw, chip=TARGET_CHIP, hw_ver=HW_VERSION)
    ld_paths.extend(base_paths)
    # 如果存在 'last' 键，解析其路径并追加到最后
    if isinstance(ld_include_raw, dict) and 'last' in ld_include_raw:
        last_paths = resolve_list(ld_include_raw['last'], chip=TARGET_CHIP, hw_ver=HW_VERSION)
        ld_paths.extend(last_paths)
    ld_include = ' '.join([f'-I{p}' for p in ld_paths])

preprocessor_defs_for_ld_cmd = f"{env['CC']} {preprocessor_defs_for_ld} -I{PROJECT_ROOT} {ld_include} {ld_template} -o {os.path.join(BUILD_DIR, os.path.basename(ld_template))}"
preprocessed_ld = env.Command(
    target=os.path.join(BUILD_DIR, os.path.basename(ld_template)),
    source=ld_template,
    action=Action(preprocessor_defs_for_ld_cmd, preprocessor_defs_for_ld_cmd if VERBOSE else "Preprocessing linker script")
)

# ========== 链接脚本列表 ==========
ld_scripts = [str(preprocessed_ld[0])]

if periph_ld and os.path.exists(periph_ld):
    ld_scripts.append(periph_ld)

# 添加 ROM 链接脚本（仅检查存在的）
for rom_ld in extra_lds:
    if os.path.exists(rom_ld):
        ld_scripts.append(rom_ld)

ld_args = ' '.join([f'-T {s}' for s in ld_scripts])

if VERBOSE:
    ulp_elf = env.Command(
        target=os.path.join(BUILD_DIR, f"{ULP_APP_NAME}.elf"),
        source=objects,
        action=Action(f"{env['CC']} {link_flags} {ld_args} $SOURCES -Wl,-Map={os.path.join(BUILD_DIR, ULP_APP_NAME)}.map -o $TARGET")
    )
else:
    ulp_elf = env.Command(
        target=os.path.join(BUILD_DIR, f"{ULP_APP_NAME}.elf"),
        source=objects,
        action=Action(f"{env['CC']} {link_flags} {ld_args} $SOURCES -Wl,-Map={os.path.join(BUILD_DIR, ULP_APP_NAME)}.map -o $TARGET", "Linking $TARGET")
    )
env.Depends(ulp_elf, preprocessed_ld)

ulp_bin = env.Command(
    target=os.path.join(BUILD_DIR, f"{ULP_APP_NAME}.bin"),
    source=ulp_elf,
    action=Action(f"{env['OBJCOPY']} -O binary $SOURCE $TARGET", None if VERBOSE else "Generating binary $TARGET")
)

ulp_sym = env.Command(
    target=os.path.join(BUILD_DIR, f"{ULP_APP_NAME}.sym"),
    source=ulp_elf,
    action=f"{env['READELF']} -sW $SOURCE > $TARGET"
)

base_addr = "0x0" if ULP_TYPE == 'lp_core' else "0x50000000"
mapgen_path = config.get('mapgen_path', 'components/ulp/esp32ulp_mapgen.py')
mapgen = None
if IDF_PATH:
    idf_mapgen = os.path.join(IDF_PATH, mapgen_path)
    if os.path.exists(idf_mapgen):
        mapgen = idf_mapgen
if not mapgen:
    local_mapgen = os.path.join(SDK_ROOT, 'ulp', 'esp32ulp_mapgen.py')
    if os.path.exists(local_mapgen):
        mapgen = local_mapgen
if not mapgen:
    print("错误: 找不到 esp32ulp_mapgen.py")
    sys.exit(1)

ulp_export = env.Command(
    target=[os.path.join(BUILD_DIR, f"{ULP_APP_NAME}.h"), os.path.join(BUILD_DIR, f"{ULP_APP_NAME}.ld")],
    source=ulp_sym,
    action=f"{env['PYTHON']} {mapgen} -s $SOURCE -o {os.path.join(BUILD_DIR, ULP_APP_NAME)} --base {base_addr}"
)


# ========== RAM 使用统计 ==========
def print_ram_usage(target, source, env):
    """解析 size -A，累加所有地址不为 0 的段作为 RAM 占用"""
    # import subprocess
    import re
    # import os
    # elf_file = str(source[0])
    # size_exe = env.get('SIZE')
    # if not size_exe or not os.path.exists(size_exe):
    #     print("警告: 找不到 riscv32-esp-elf-size，无法显示 RAM 使用")
    #     return
    # try:
    #     output = subprocess.check_output([size_exe, '-A', elf_file], universal_newlines=True)
    # except Exception as e:
    #     print(f"警告: 无法获取 RAM 大小: {e}")
    #     return

    # total_ram = 0
    # for line in output.splitlines():
    #     parts = line.split()
    #     # 格式: <section> <size> <address>
    #     if len(parts) >= 3:
    #         # 排除 Total 行（它没有地址）
    #         if parts[0] == 'Total':
    #             continue
    #         try:
    #             addr = int(parts[2], 0)   # 支持 0x 前缀
    #             if addr != 0:
    #                 total_ram += int(parts[1])
    #         except ValueError:
    #             pass  # 忽略解析失败的行

    # if total_ram == 0:
    #     print("警告: 未找到有效 RAM 段")
    #     return
    total_ram = os.path.getsize(os.path.join(BUILD_DIR, f"{ULP_APP_NAME}.bin"))

    config_h = os.path.join(env['PROJECT_ROOT'], 'sdkconfig.h')
    reserve = 0
    try:
        with open(config_h, 'r') as f:
            content = f.read()
            match = re.search(r'#define CONFIG_ULP_COPROC_RESERVE_MEM\s+(\d+)', content)
            if match:
                reserve = int(match.group(1))
    except Exception:
        pass
    if reserve == 0:
        print("警告: 未找到 CONFIG_ULP_COPROC_RESERVE_MEM，无法显示 RAM 使用")
        return

    percent = (total_ram / reserve) * 100
    bar_length = 20
    filled = int(bar_length * total_ram // reserve)
    filled = min(filled, bar_length)
    bar = '=' * filled + ' ' * (bar_length - filled)
    print(f"RAM:   [{bar}]  {percent:.1f}% (used {total_ram} bytes from {reserve} bytes)")

ram_print_action = Action(print_ram_usage, "Checking size")
ram_print_target = env.Command(
    target=os.path.join(BUILD_DIR, 'ram_usage.dummy'),
    source=ulp_elf,
    action=ram_print_action
)

Default(ulp_bin, ulp_export, ram_print_target)
Clean(ulp_bin, BUILD_DIR)

def write_compile_commands():
    with open(os.path.join(PROJECT_ROOT, "compile_commands.json"), "w") as f:
        json.dump(compile_entries, f, indent=2)
import atexit
atexit.register(write_compile_commands)
atexit.register(print_elapsed)